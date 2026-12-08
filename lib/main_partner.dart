import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';

import 'components/glass_ui.dart';
import 'components/map_theme.dart';
import 'components/visual_assets.dart';
import 'l10n/app_localizations.dart';
import 'screens/activity_view.dart';
import 'screens/auth_view.dart';
import 'screens/driver_mode_view.dart';
import 'screens/restaurant_mode_view.dart';
import 'services/api_client.dart';
import 'services/app_config.dart';
import 'services/location_service.dart';
import 'services/socket_service.dart';
import 'theme/app_theme.dart';
import 'types/godude.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppConfig.load();
  await LocaleController.instance.load();
  await ThemeController.instance.load();
  // Brand map pins are drawn once up-front so maps never wait on them.
  unawaited(GodudeMapMarkers.preload());
  runApp(const GoDudePartnerApp());
}

class GoDudePartnerApp extends StatelessWidget {
  final ApiClient? apiClient;

  const GoDudePartnerApp({super.key, this.apiClient});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        LocaleController.instance,
        ThemeController.instance,
      ]),
      builder: (context, _) {
        return MaterialApp(
          title: 'GO dUDe Partner – Driver & Restaurant Console',
          debugShowCheckedModeBanner: false,
          scrollBehavior: const MaterialScrollBehavior().copyWith(
            dragDevices: {
              PointerDeviceKind.touch,
              PointerDeviceKind.mouse,
              PointerDeviceKind.trackpad,
            },
          ),
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeController.instance.mode,
          home: PartnerRootShell(apiClient: apiClient),
        );
      },
    );
  }
}

enum PartnerTab {
  driverHome,
  driverDiscover,
  driverEarnings,
  driverInbox,
  driverMenu,
  restaurantOrders,
  restaurantMenu,
  restaurantEarnings,
  restaurantAccount,
}

class PartnerRootShell extends StatefulWidget {
  final ApiClient? apiClient;

  const PartnerRootShell({super.key, this.apiClient});

  @override
  State<PartnerRootShell> createState() => _PartnerRootShellState();
}

class _PartnerRootShellState extends State<PartnerRootShell>
    with WidgetsBindingObserver {
  late final ApiClient _apiClient;
  final SocketService _socketService = SocketService();
  final LocationService _locationService = LocationService();

  bool _initializing = true;
  bool _authenticated = false;
  bool _socketConnected = false;
  PartnerTab _activeTab = PartnerTab.driverHome;
  String _restaurantAccountSubView =
      'overview'; // 'overview' | 'settings' | 'history'

  bool get _canAccessDriver => _profile?.role == 'driver';

  bool get _canAccessRestaurant => _profile?.role == 'merchant';

  String _roleBadgeLabel(String role) {
    switch (role) {
      case 'merchant':
        return 'Restaurant Partner';
      case 'driver':
        return 'Driver Partner';
      default:
        return 'Restricted Account';
    }
  }

  List<SriLankaLocation> _locations = [];
  CustomerProfile? _profile;
  List<ActivityBooking> _bookings = [];
  List<Map<String, dynamic>> _driverNotifications = [];
  final List<ActivityBooking> _incomingRestaurantOrders = [];
  int _driverOfferSignal = 0;
  int _restaurantSignal = 0;
  Map<String, dynamic>? _latestRestaurantEvent;
  String? _toastMessage;
  bool _driverFullScreenOnline = false;
  bool _driverIsOnline = false;
  Map<String, String> _appImages = const {};

  int get _unreadInboxCount =>
      _driverNotifications.where((n) => n['isRead'] != true).length;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _apiClient = widget.apiClient ?? ApiClient(storagePrefix: 'partner_');
    _apiClient.onTokenRefreshed = (_) {
      if (mounted) _connectSocket();
    };
    _bootstrap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _socketService.disconnect();
    _locationService.stopLiveStream();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _authenticated) {
      if (!_socketService.isConnected) {
        _connectSocket();
      } else {
        _socketService.requestPartnerSync();
      }
      unawaited(_syncPartnerStateSilent());
    }
  }

  Future<void> _bootstrap() async {
    await _apiClient.restoreSession();
    try {
      final boot = await _apiClient.fetchBootstrap();
      if (mounted) {
        setState(() {
          _locations = boot.locations;
          _appImages = boot.appImages;
        });
      }
    } catch (_) {}

    if (_apiClient.hasSession) {
      await _loadPartnerWorkspace();
    }
    if (mounted) setState(() => _initializing = false);
  }

  Future<void> _loadPartnerWorkspace([String? preferredRole]) async {
    try {
      final bootFuture = _locations.isEmpty
          ? _apiClient.fetchBootstrap()
          : Future<BootstrapPayload?>.value(null);
      final results = await Future.wait([
        _apiClient.fetchProfile(),
        _apiClient.fetchBookings(),
        bootFuture,
        _apiClient.fetchNotifications().catchError(
          (_) => <Map<String, dynamic>>[],
        ),
      ]);
      final profile = results[0] as CustomerProfile;
      final bookings = results[1] as List<ActivityBooking>;
      final boot = results[2] as BootstrapPayload?;
      final notifications = results[3] as List<Map<String, dynamic>>;
      final effectiveRole = profile.role;

      final wasAlreadyAuthed = _authenticated;
      if (!mounted) return;
      setState(() {
        if (boot != null) _locations = boot.locations;
        _profile = profile;
        _bookings = bookings;
        _driverNotifications = notifications;
        _driverIsOnline = profile.driverProfile?.isOnline ?? false;
        _authenticated = true;
        if (!wasAlreadyAuthed || preferredRole != null) {
          if (effectiveRole == 'merchant') {
            _activeTab = PartnerTab.restaurantOrders;
            _restaurantAccountSubView = 'overview';
          } else if (effectiveRole == 'driver') {
            _activeTab = PartnerTab.driverHome;
          }
        }
      });

      if (!_socketService.isConnected) {
        _connectSocket();
      }
    } catch (e) {
      if (e is ApiException && (e.statusCode == 401 || e.statusCode == 403)) {
        await _apiClient.clearSession();
        if (mounted) {
          setState(() => _authenticated = false);
        }
      } else if (mounted) {
        _showToast(e.toString());
      }
    }
  }

  Future<void> _syncPartnerStateSilent() async {
    if (!_apiClient.hasSession) return;
    try {
      final results = await Future.wait([
        _apiClient.fetchProfile(),
        _apiClient.fetchBookings(),
        _apiClient.fetchNotifications().catchError(
          (_) => <Map<String, dynamic>>[],
        ),
      ]);
      if (!mounted) return;
      final freshProfile = results[0] as CustomerProfile;
      final freshBookings = results[1] as List<ActivityBooking>;
      final freshNotifications = results[2] as List<Map<String, dynamic>>;
      setState(() {
        _profile = freshProfile;
        _bookings = freshBookings;
        _driverNotifications = freshNotifications;
        _driverIsOnline =
            freshProfile.driverProfile?.isOnline ?? _driverIsOnline;
        _restaurantSignal++;
      });
    } catch (_) {}
  }

  void _applyDriverSocketUpdate(
    Map<String, dynamic> event, {
    required bool isApprovalEvent,
  }) {
    if (!mounted) return;
    final currentProfile = _profile;
    final currentDriver = currentProfile?.driverProfile;
    if (currentDriver == null) {
      unawaited(_syncPartnerStateSilent());
      return;
    }

    final wasApproved = currentDriver.isApprovedForWork;
    final updatedDriver = currentDriver.copyWith(
      isVerified: event['isVerified'] as bool? ?? currentDriver.isVerified,
      vehicleApproved:
          event['vehicleApproved'] as bool? ?? currentDriver.vehicleApproved,
      isOnline: event['isOnline'] as bool? ?? currentDriver.isOnline,
      isAvailable: event['isAvailable'] as bool? ?? currentDriver.isAvailable,
      driverState: event['driverState'] as String? ?? currentDriver.driverState,
    );
    final nowApproved = updatedDriver.isApprovedForWork;

    setState(() {
      currentProfile!.driverProfile = updatedDriver;
      _driverOfferSignal++;
    });

    if (isApprovalEvent || wasApproved != nowApproved) {
      final reason = (event['reason'] as String?)?.trim();
      final status = event['approvalStatus'] as String?;
      if (nowApproved) {
        _showToast(
          'Driver Account Approved! You can now go online and accept trips.',
        );
      } else if (status == 'rejected' || !nowApproved) {
        _showToast(
          reason != null && reason.isNotEmpty
              ? 'Driver Verification Updated: $reason'
              : 'Driver verification is ${status ?? "pending"} admin review.',
        );
      }
    }
    unawaited(_syncPartnerStateSilent());
  }

  void _connectSocket() {
    final token = _apiClient.accessToken;
    if (token == null) return;

    _socketService.connect(
      token,
      onConnectionChanged: (c) {
        if (!mounted) return;
        setState(() => _socketConnected = c);
        if (c && _authenticated) {
          unawaited(_syncPartnerStateSilent());
        }
      },
      onDriverApprovalUpdated: (event) =>
          _applyDriverSocketUpdate(event, isApprovalEvent: true),
      onDriverAvailabilityUpdated: (event) =>
          _applyDriverSocketUpdate(event, isApprovalEvent: false),
      onDriverRideOffer: (offer) {
        if (mounted) {
          setState(() => _driverOfferSignal++);
        }
        _showToast(
          'New Ride/Courier Offer ${offer['bookingId']} (${offer['distanceToPickupKm']} km)',
        );
      },
      onDriverRideOfferClosed: (_) {
        if (mounted) {
          setState(() => _driverOfferSignal++);
        }
      },
      onCatalogUpdated: (_) {
        if (mounted) {
          setState(() => _restaurantSignal++);
        }
      },
      onRestaurantAvailabilityUpdated: (event) {
        if (mounted) {
          setState(() {
            _latestRestaurantEvent = event;
            _restaurantSignal++;
          });
        }
      },
      onRestaurantApprovalUpdated: (event) {
        if (!mounted) return;
        final prevStatus =
            (_latestRestaurantEvent?['approvalStatus'] as String?);
        final nextStatus = event['approvalStatus'] as String?;
        final rejReason = (event['rejectionReason'] as String?)?.trim();
        setState(() {
          _latestRestaurantEvent = event;
          _restaurantSignal++;
        });
        if (nextStatus != null &&
            event['reason'] != 'socket_reconnect_sync' &&
            nextStatus != prevStatus) {
          if (nextStatus == 'approved') {
            _showToast(
              'Restaurant Approved! You can now set your store OPEN on GoDude Eats.',
            );
          } else {
            _showToast(
              rejReason != null && rejReason.isNotEmpty
                  ? 'Restaurant ${nextStatus.toUpperCase()}: $rejReason'
                  : 'Restaurant status updated: ${nextStatus.toUpperCase()}',
            );
          }
        }
      },
      onMerchantOrderNew: (raw) {
        final order = ActivityBooking.fromJson(raw);
        if (!mounted) return;
        setState(() {
          _incomingRestaurantOrders.removeWhere((o) => o.id == order.id);
          _incomingRestaurantOrders.insert(0, order);
        });
        _showToast('New GoDude Eats Order ${order.id} received!');
      },
      onMerchantOrderUpdated: (raw) {
        final order = ActivityBooking.fromJson(raw);
        if (!mounted) return;
        setState(() {
          _incomingRestaurantOrders.removeWhere((o) => o.id == order.id);
          _incomingRestaurantOrders.insert(0, order);
        });
      },
      onNotificationNew: (notif) {
        if (!mounted) return;
        setState(() {
          _driverNotifications = [
            Map<String, dynamic>.from(notif),
            ..._driverNotifications,
          ];
        });
        final title = notif['title'] as String?;
        final body = notif['body'] as String?;
        final msg = [
          if (title != null && title.isNotEmpty) title,
          if (body != null && body.isNotEmpty) body,
        ].join(' · ');
        if (msg.isNotEmpty) _showToast(msg);
      },
      onBookingStatusUpdated: (raw) {
        final updated = ActivityBooking.fromJson(raw);
        if (!mounted) return;
        setState(() {
          _driverOfferSignal++;
          final idx = _bookings.indexWhere((b) => b.id == updated.id);
          if (idx >= 0) {
            _bookings[idx] = updated;
            for (int i = _bookings.length - 1; i > idx; i--) {
              if (_bookings[i].id == updated.id) _bookings.removeAt(i);
            }
          } else {
            _bookings.insert(0, updated);
          }
        });
      },
    );
  }

  void _showToast(String msg) {
    setState(() => _toastMessage = msg);
    Future.delayed(const Duration(seconds: 4), () {
      if (mounted && _toastMessage == msg) {
        setState(() => _toastMessage = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_initializing) {
      return const Scaffold(
        backgroundColor: AppTheme.darkNavy,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GoDudeBrandLogo(size: 'lg'),
              SizedBox(height: 16),
              CircularProgressIndicator(color: AppTheme.skyBlue),
            ],
          ),
        ),
      );
    }

    if (!_authenticated || _profile == null) {
      String selectedRole = 'driver';
      return AuthView(
        apiClient: _apiClient,
        appImages: _appImages,
        isPartnerApp: true,
        onPartnerRoleSelected: (r) => selectedRole = r,
        onAuthenticated: () => _loadPartnerWorkspace(selectedRole),
      );
    }

    final hidePartnerBottomNav = _canAccessDriver && _driverFullScreenOnline;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: AppTheme.canvasGradient(context),
              ),
              child: _renderTab(),
            ),
          ),
          if (!hidePartnerBottomNav)
            Positioned(left: 0, right: 0, bottom: 0, child: _buildBottomNav()),
          if (_toastMessage != null)
            Positioned(
              top: 14,
              left: 20,
              right: 20,
              child: SafeArea(
                bottom: false,
                child: Center(
                  child: GlassEntrance(
                    child: GlassToastBanner(
                      message: _toastMessage!,
                      onDismiss: () => setState(() => _toastMessage = null),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _renderTab() {
    final profile = _profile!;
    if (!_canAccessDriver && !_canAccessRestaurant) {
      return SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.lock_outline_rounded,
                  size: 48,
                  color: Colors.redAccent,
                ),
                const SizedBox(height: 12),
                Text(
                  'Portal Access Restricted',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.primaryText(context),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Driver and Restaurant portals are strictly separated. Sign in using a dedicated Driver Partner or Restaurant Partner account.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppTheme.secondaryText(context),
                  ),
                ),
                const SizedBox(height: 18),
                OutlinedButton.icon(
                  onPressed: _signOutPartner,
                  icon: const Icon(Icons.logout, size: 16),
                  label: const Text('Sign Out Partner Account'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_canAccessDriver) {
      final resolvedDriverTab = switch (_activeTab) {
        PartnerTab.driverHome ||
        PartnerTab.driverDiscover ||
        PartnerTab.driverEarnings ||
        PartnerTab.driverInbox ||
        PartnerTab.driverMenu => _activeTab,
        _ => PartnerTab.driverHome,
      };
      final driverSubTab = switch (resolvedDriverTab) {
        PartnerTab.driverHome => 'dashboard',
        PartnerTab.driverDiscover => 'discover',
        PartnerTab.driverEarnings => 'earnings',
        PartnerTab.driverInbox => 'inbox',
        PartnerTab.driverMenu => 'menu',
        _ => 'dashboard',
      };
      return DriverModeView(
        apiClient: _apiClient,
        socketService: _socketService,
        locationService: _locationService,
        profile: profile,
        locations: _locations,
        bookings: _bookings,
        notifications: _driverNotifications,
        liveOfferSignal: _driverOfferSignal,
        controlledSubTab: driverSubTab,
        showTopNavBar: false,
        onFullScreenModeChanged: (full) {
          if (_driverFullScreenOnline != full && mounted) {
            setState(() => _driverFullScreenOnline = full);
          }
        },
        onOnlineStateChanged: (online) {
          if (_driverIsOnline != online && mounted) {
            setState(() => _driverIsOnline = online);
          }
        },
        onNavigateToEarnings: () =>
            setState(() => _activeTab = PartnerTab.driverEarnings),
        onTabChangeRequested: (tabKey) {
          final nextTab = switch (tabKey) {
            'dashboard' || 'home' => PartnerTab.driverHome,
            'discover' => PartnerTab.driverDiscover,
            'earnings' => PartnerTab.driverEarnings,
            'inbox' => PartnerTab.driverInbox,
            'menu' => PartnerTab.driverMenu,
            _ => _activeTab,
          };
          if (mounted) setState(() => _activeTab = nextTab);
        },
        onMarkNotificationsRead: () async {
          if (_driverNotifications.any((n) => n['isRead'] != true)) {
            setState(() {
              _driverNotifications = _driverNotifications
                  .map((n) => {...n, 'isRead': true})
                  .toList();
            });
            await _apiClient.markNotificationsRead().catchError((_) {});
          }
        },
        onCancelBooking: (id) async {
          await _apiClient.cancelBooking(id);
          await _loadPartnerWorkspace();
        },
        onSignOut: _signOutPartner,
        onProfileUpdated: _loadPartnerWorkspace,
        onBackHome: () => setState(() => _activeTab = PartnerTab.driverHome),
      );
    }

    // Strict Restaurant Portal (_canAccessRestaurant)
    final resolvedRestTab = switch (_activeTab) {
      PartnerTab.restaurantOrders ||
      PartnerTab.restaurantMenu ||
      PartnerTab.restaurantEarnings ||
      PartnerTab.restaurantAccount => _activeTab,
      _ => PartnerTab.restaurantOrders,
    };
    final restIdx = switch (resolvedRestTab) {
      PartnerTab.restaurantOrders => 0,
      PartnerTab.restaurantMenu => 1,
      PartnerTab.restaurantEarnings => 2,
      PartnerTab.restaurantAccount => 3,
      _ => 0,
    };
    return IndexedStack(
      index: restIdx,
      children: [
        RestaurantModeView(
          apiClient: _apiClient,
          locationService: _locationService,
          liveIncomingOrders: _incomingRestaurantOrders,
          liveRestaurantSignal: _restaurantSignal,
          liveRestaurantEvent: _latestRestaurantEvent,
          controlledSubTab: 'orders',
          showInternalTabBar: false,
        ),
        RestaurantModeView(
          apiClient: _apiClient,
          locationService: _locationService,
          liveIncomingOrders: _incomingRestaurantOrders,
          liveRestaurantSignal: _restaurantSignal,
          liveRestaurantEvent: _latestRestaurantEvent,
          controlledSubTab: 'menu',
          showInternalTabBar: false,
        ),
        RestaurantModeView(
          apiClient: _apiClient,
          locationService: _locationService,
          liveIncomingOrders: _incomingRestaurantOrders,
          liveRestaurantSignal: _restaurantSignal,
          liveRestaurantEvent: _latestRestaurantEvent,
          controlledSubTab: 'earnings',
          showInternalTabBar: false,
        ),
        _buildRestaurantAccountTab(profile),
      ],
    );
  }

  Future<void> _signOutPartner() async {
    _socketService.disconnect();
    await _apiClient.clearSession();
    if (mounted) {
      setState(() {
        _authenticated = false;
        _profile = null;
        _bookings = [];
      });
    }
  }

  Widget _buildAccountHeaderCard(CustomerProfile profile) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.darkNavy,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: const [
              GoDudeBrandLogo(size: 'sm'),
              LanguageSwitcherChip(darkBackground: true),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppTheme.skyBlue.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              _roleBadgeLabel(profile.role),
              style: const TextStyle(
                color: AppTheme.skyBlue,
                fontSize: 10,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            profile.fullName,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
          Text(
            '${profile.phone.isNotEmpty ? profile.phone : profile.email} · ${profile.accountId}',
            style: const TextStyle(color: AppTheme.skyBlue, fontSize: 12),
          ),
          const SizedBox(height: 6),
          Text(
            _socketConnected
                ? 'Real-Time Partner Stream Connected'
                : 'Reconnecting Partner Stream...',
            style: TextStyle(
              color: _socketConnected
                  ? const Color(0xFF4ADE80)
                  : AppTheme.foodYellow,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRestaurantAccountTab(CustomerProfile profile) {
    final l10n = LocaleController.instance;
    if (_restaurantAccountSubView == 'settings') {
      return Column(
        children: [
          SafeArea(
            bottom: false,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              color: AppTheme.cardSurface(context),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () =>
                        setState(() => _restaurantAccountSubView = 'overview'),
                  ),
                  Text(
                    'Store Profile & Delivery Settings',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: RestaurantModeView(
              apiClient: _apiClient,
              locationService: _locationService,
              liveIncomingOrders: _incomingRestaurantOrders,
              liveRestaurantSignal: _restaurantSignal,
              liveRestaurantEvent: _latestRestaurantEvent,
              controlledSubTab: 'settings',
              showInternalTabBar: false,
            ),
          ),
        ],
      );
    }
    if (_restaurantAccountSubView == 'history') {
      return Column(
        children: [
          SafeArea(
            bottom: false,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              color: AppTheme.cardSurface(context),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () =>
                        setState(() => _restaurantAccountSubView = 'overview'),
                  ),
                  Text(
                    'Order History & Archive',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: ActivityView(
              bookings: _bookings,
              currentLocation: _locations.isNotEmpty ? _locations.first : null,
              isPartnerMode: true,
              onCancelBooking: (id) async {
                await _apiClient.cancelBooking(id);
                await _loadPartnerWorkspace();
              },
              onRefreshBookings: _loadPartnerWorkspace,
              onBookNewService: (_) =>
                  setState(() => _activeTab = PartnerTab.restaurantOrders),
            ),
          ),
        ],
      );
    }

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _buildAccountHeaderCard(profile),
          const SizedBox(height: 16),
          const GlassAppearanceCard(
            margin: EdgeInsets.only(bottom: 12),
          ),
          GlassCard(
            enableBlur: true,
            borderRadius: 16,
            padding: EdgeInsets.zero,
            margin: const EdgeInsets.only(bottom: 10),
            onTap: () => setState(() => _restaurantAccountSubView = 'settings'),
            child: ListTile(
              leading: const Icon(
                Icons.storefront_rounded,
                color: AppTheme.foodGreen,
              ),
              title: Text(
                'Store Profile & Delivery Settings',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: AppTheme.primaryText(context),
                ),
              ),
              subtitle: const Text('Location, prep time, radius & delivery fee'),
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
          ),
          GlassCard(
            enableBlur: true,
            borderRadius: 16,
            padding: EdgeInsets.zero,
            onTap: () => setState(() => _restaurantAccountSubView = 'history'),
            child: ListTile(
              leading: const Icon(
                Icons.history_rounded,
                color: AppTheme.savingsOrange,
              ),
              title: Text(
                'Completed Order History',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: AppTheme.primaryText(context),
                ),
              ),
              subtitle: const Text('Review past orders and payouts'),
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
          ),
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: _signOutPartner,
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.red,
              side: const BorderSide(color: Colors.red),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            icon: const Icon(Icons.logout, size: 16),
            label: Text('${l10n.tr('sign_out')} Restaurant Account'),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomNav() {
    if (!_canAccessDriver && !_canAccessRestaurant) {
      return const SizedBox.shrink();
    }

    final tabs = _canAccessDriver
        ? const <PartnerTab>[
            PartnerTab.driverHome,
            PartnerTab.driverDiscover,
            PartnerTab.driverEarnings,
            PartnerTab.driverInbox,
            PartnerTab.driverMenu,
          ]
        : const <PartnerTab>[
            PartnerTab.restaurantOrders,
            PartnerTab.restaurantMenu,
            PartnerTab.restaurantEarnings,
            PartnerTab.restaurantAccount,
          ];

    final foundIdx = tabs.indexOf(_activeTab);
    final currentIndex = foundIdx >= 0 ? foundIdx : 0;

    return GlassFloatingNavBar(
      currentIndex: currentIndex,
      onTap: (idx) {
        final target = tabs[idx];
        setState(() {
          _activeTab = target;
          if (target == PartnerTab.restaurantAccount) {
            _restaurantAccountSubView = 'overview';
          }
        });
        if (target == PartnerTab.driverInbox ||
            target == PartnerTab.driverMenu ||
            target == PartnerTab.driverHome) {
          unawaited(_syncPartnerStateSilent());
        }
      },
      items: tabs.map((t) {
        switch (t) {
          case PartnerTab.driverHome:
            return const GlassNavDestination(
              label: 'Home',
              icon: Icons.home_rounded,
              activeColor: AppTheme.primaryBlue,
            );
          case PartnerTab.driverDiscover:
            return const GlassNavDestination(
              label: 'Discover',
              icon: Icons.explore_outlined,
              activeColor: AppTheme.primaryBlue,
            );
          case PartnerTab.driverEarnings:
            return const GlassNavDestination(
              label: 'Earnings',
              icon: Icons.payments_outlined,
              activeColor: AppTheme.foodGreen,
            );
          case PartnerTab.driverInbox:
            return GlassNavDestination(
              label: 'Inbox',
              icon: Icons.mail_outline_rounded,
              activeColor: AppTheme.primaryBlue,
              badgeCount: _unreadInboxCount,
            );
          case PartnerTab.driverMenu:
            return const GlassNavDestination(
              label: 'Menu',
              icon: Icons.menu_rounded,
              activeColor: AppTheme.darkNavy,
            );
          case PartnerTab.restaurantOrders:
            return const GlassNavDestination(
              label: 'Orders',
              icon: Icons.receipt_long_rounded,
              activeColor: AppTheme.foodGreen,
            );
          case PartnerTab.restaurantMenu:
            return const GlassNavDestination(
              label: 'Menu',
              icon: Icons.restaurant_menu_rounded,
              activeColor: AppTheme.primaryBlue,
            );
          case PartnerTab.restaurantEarnings:
            return const GlassNavDestination(
              label: 'Earnings',
              icon: Icons.bar_chart_rounded,
              activeColor: AppTheme.savingsOrange,
            );
          case PartnerTab.restaurantAccount:
            return const GlassNavDestination(
              label: 'Account',
              icon: Icons.storefront_rounded,
              activeColor: AppTheme.darkNavy,
            );
        }
      }).toList(),
    );
  }
}
