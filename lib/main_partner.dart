import 'dart:async';

import 'package:flutter/material.dart';

import 'components/glass_ui.dart';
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
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeController.instance.mode,
          home: PartnerRootShell(apiClient: apiClient),
        );
      },
    );
  }
}

enum PartnerTab { driver, restaurant, history, account }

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
  bool _upgradingDualRole = false;
  PartnerTab _activeTab = PartnerTab.driver;

  bool get _canAccessDriver {
    final role = _profile?.role;
    return role == 'driver' || role == 'partner' || role == 'admin';
  }

  bool get _canAccessRestaurant {
    final role = _profile?.role;
    return role == 'merchant' || role == 'partner' || role == 'admin';
  }

  bool get _isDualPartner {
    final role = _profile?.role;
    return role == 'partner' || role == 'admin';
  }

  String _roleBadgeLabel(String role) {
    switch (role) {
      case 'merchant':
        return 'Restaurant Partner';
      case 'partner':
      case 'admin':
        return 'Dual Partner · Driver + Restaurant';
      default:
        return 'Driver Partner';
    }
  }

  List<SriLankaLocation> _locations = [];
  CustomerProfile? _profile;
  List<ActivityBooking> _bookings = [];
  final List<ActivityBooking> _incomingRestaurantOrders = [];
  int _driverOfferSignal = 0;
  int _restaurantSignal = 0;
  Map<String, dynamic>? _latestRestaurantEvent;
  String? _toastMessage;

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
        setState(() => _locations = boot.locations);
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
      ]);
      final profile = results[0] as CustomerProfile;
      final bookings = results[1] as List<ActivityBooking>;
      final boot = results[2] as BootstrapPayload?;
      final effectiveRole = profile.role;

      final wasAlreadyAuthed = _authenticated;
      if (!mounted) return;
      setState(() {
        if (boot != null) _locations = boot.locations;
        _profile = profile;
        _bookings = bookings;
        _authenticated = true;
        if (!wasAlreadyAuthed || preferredRole != null) {
          if (effectiveRole == 'merchant') {
            _activeTab = PartnerTab.restaurant;
          } else if (effectiveRole == 'driver') {
            _activeTab = PartnerTab.driver;
          } else if (preferredRole == 'merchant') {
            _activeTab = PartnerTab.restaurant;
          } else if (effectiveRole == 'partner' || effectiveRole == 'admin') {
            _activeTab = PartnerTab.driver;
          } else {
            _activeTab = PartnerTab.account;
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
      ]);
      if (!mounted) return;
      final freshProfile = results[0] as CustomerProfile;
      final freshBookings = results[1] as List<ActivityBooking>;
      setState(() {
        _profile = freshProfile;
        _bookings = freshBookings;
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
        isPartnerApp: true,
        onPartnerRoleSelected: (r) => selectedRole = r,
        onAuthenticated: () => _loadPartnerWorkspace(selectedRole),
      );
    }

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

  Future<void> _confirmAndEnableDualPartner() async {
    final role = _profile?.role ?? 'driver';
    final missingRoleLabel = role == 'driver'
        ? 'Restaurant Partner'
        : 'Driver Partner';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Enable Dual Partner Mode?'),
        content: Text(
          'Unlock $missingRoleLabel tools on this same account so you can manage both driving rides/deliveries and a restaurant from one login.\n\nIf a separate staff member runs your restaurant, we recommend creating a separate Restaurant Partner login instead.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Unlock Both'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _upgradingDualRole = true);
    try {
      final updated = await _apiClient.enableDualPartnerRole();
      if (!mounted) return;
      setState(() {
        _profile = updated;
        _upgradingDualRole = false;
      });
      _showToast(
        'Dual Partner Mode enabled! Both Driver & Restaurant tools are unlocked.',
      );
    } catch (e) {
      if (mounted) {
        setState(() => _upgradingDualRole = false);
        _showToast(e.toString());
      }
    }
  }

  Future<void> _openAdminDashboardSheet() async {
    try {
      final data = await _apiClient.fetchAdminOverview();
      if (!mounted) return;
      final metrics = Map<String, dynamic>.from(
        data['metrics'] as Map? ?? const {},
      );
      final drivers = Map<String, dynamic>.from(
        metrics['drivers'] as Map? ?? const {},
      );
      final restaurants = Map<String, dynamic>.from(
        metrics['restaurants'] as Map? ?? const {},
      );
      final revenue = Map<String, dynamic>.from(
        metrics['revenue'] as Map? ?? const {},
      );
      final savings = Map<String, dynamic>.from(
        metrics['savings'] as Map? ?? const {},
      );

      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => Container(
          decoration: BoxDecoration(
            color: AppTheme.isDark(ctx) ? AppTheme.navySurface : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border(
              top: BorderSide(color: AppTheme.glassBorder(ctx), width: 1.2),
            ),
          ),
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppTheme.slate300,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'GO dUDe Admin Operations',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.3,
                              color: AppTheme.primaryText(ctx),
                            ),
                          ),
                          Text(
                            'Unified Ride, Food & Parcel Real-Time Command',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.mutedText(ctx),
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    childAspectRatio: 1.7,
                    children: [
                      GlassCard(
                        padding: const EdgeInsets.all(12),
                        borderRadius: 18,
                        borderColor: AppTheme.primaryBlue.withValues(
                          alpha: 0.28,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'ACTIVE FLEET',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.primaryBlue,
                              ),
                            ),
                            Text(
                              '${drivers['online'] ?? 0} / ${drivers['total'] ?? 0}',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.primaryText(ctx),
                              ),
                            ),
                            Text(
                              '${drivers['available'] ?? 0} available now',
                              style: TextStyle(
                                fontSize: 10,
                                color: AppTheme.mutedText(ctx),
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassCard(
                        padding: const EdgeInsets.all(12),
                        borderRadius: 18,
                        borderColor: AppTheme.foodGreen.withValues(alpha: 0.28),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'RESTAURANTS',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.foodGreen,
                              ),
                            ),
                            Text(
                              '${restaurants['open'] ?? 0} / ${restaurants['total'] ?? 0}',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.primaryText(ctx),
                              ),
                            ),
                            Text(
                              'Open vs Registered',
                              style: TextStyle(
                                fontSize: 10,
                                color: AppTheme.mutedText(ctx),
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassCard(
                        padding: const EdgeInsets.all(12),
                        borderRadius: 18,
                        borderColor: AppTheme.foodGreen.withValues(alpha: 0.28),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'COMPLETED REVENUE',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.foodGreen,
                              ),
                            ),
                            Text(
                              'LKR ${revenue['completedRevenueLKR'] ?? 0}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.foodGreen,
                              ),
                            ),
                            Text(
                              'Refunded LKR ${revenue['refundedVolumeLKR'] ?? 0} · ${revenue['cancelledCount'] ?? 0} cancelled',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9.5,
                                color: AppTheme.mutedText(ctx),
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassCard(
                        padding: const EdgeInsets.all(12),
                        borderRadius: 18,
                        borderColor: AppTheme.savingsOrange.withValues(
                          alpha: 0.28,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              '10% SAVINGS POOL',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.savingsOrange,
                              ),
                            ),
                            Text(
                              'LKR ${savings['totalCreditedLKR'] ?? 0}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.savingsOrange,
                              ),
                            ),
                            Text(
                              'Donated LKR ${savings['totalDonatedLKR'] ?? 0}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9.5,
                                color: AppTheme.mutedText(ctx),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  GlassCard(
                    padding: const EdgeInsets.all(14),
                    borderRadius: 18,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Unified Driver & Courier State Breakdown',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.primaryText(ctx),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            GlassStatusPill(
                              label: 'AVAILABLE: ${drivers['available'] ?? 0}',
                              color: AppTheme.foodGreen,
                            ),
                            GlassStatusPill(
                              label: 'RESERVED: ${drivers['reserved'] ?? 0}',
                              color: AppTheme.deepSky,
                            ),
                            GlassStatusPill(
                              label: 'ASSIGNED: ${drivers['assigned'] ?? 0}',
                              color: AppTheme.primaryBlue,
                            ),
                            GlassStatusPill(
                              label: 'ON RIDE: ${drivers['onRide'] ?? 0}',
                              color: AppTheme.rideBlue,
                            ),
                            GlassStatusPill(
                              label: 'FOOD: ${drivers['onFoodDelivery'] ?? 0}',
                              color: AppTheme.foodGreen,
                            ),
                            GlassStatusPill(
                              label:
                                  'PARCEL: ${drivers['onParcelDelivery'] ?? 0}',
                              color: AppTheme.savingsOrange,
                            ),
                            GlassStatusPill(
                              label: 'STALE GPS: ${drivers['staleGps'] ?? 0}',
                              color: Colors.amber.shade700,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } catch (e) {
      _showToast(e.toString());
    }
  }

  Widget _renderTab() {
    final profile = _profile!;
    final resolvedTab = (_activeTab == PartnerTab.driver && !_canAccessDriver)
        ? (_canAccessRestaurant ? PartnerTab.restaurant : PartnerTab.account)
        : (_activeTab == PartnerTab.restaurant && !_canAccessRestaurant)
        ? (_canAccessDriver ? PartnerTab.driver : PartnerTab.account)
        : _activeTab;

    final tabIndex = switch (resolvedTab) {
      PartnerTab.driver => 0,
      PartnerTab.restaurant => 1,
      PartnerTab.history => 2,
      PartnerTab.account => 3,
    };
    final l10n = LocaleController.instance;

    return IndexedStack(
      index: tabIndex,
      children: [
        _canAccessDriver
            ? DriverModeView(
                apiClient: _apiClient,
                socketService: _socketService,
                locationService: _locationService,
                profile: profile,
                locations: _locations,
                liveOfferSignal: _driverOfferSignal,
                onProfileUpdated: _loadPartnerWorkspace,
                onBackHome: () =>
                    setState(() => _activeTab = PartnerTab.account),
              )
            : const SizedBox.shrink(),
        _canAccessRestaurant
            ? RestaurantModeView(
                apiClient: _apiClient,
                locationService: _locationService,
                liveIncomingOrders: _incomingRestaurantOrders,
                liveRestaurantSignal: _restaurantSignal,
                liveRestaurantEvent: _latestRestaurantEvent,
              )
            : const SizedBox.shrink(),
        ActivityView(
          bookings: _bookings,
          currentLocation: _locations.isNotEmpty ? _locations.first : null,
          isPartnerMode: true,
          onCancelBooking: (id) async {
            await _apiClient.cancelBooking(id);
            await _loadPartnerWorkspace();
          },
          onRefreshBookings: _loadPartnerWorkspace,
          onBookNewService: (_) => setState(() {
            _activeTab = _canAccessDriver
                ? PartnerTab.driver
                : PartnerTab.restaurant;
          }),
        ),
        SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Container(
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
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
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
                      style: const TextStyle(
                        color: AppTheme.skyBlue,
                        fontSize: 12,
                      ),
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
              ),
              const SizedBox(height: 16),
              if (_canAccessDriver) ...[
                ListTile(
                  tileColor: AppTheme.cardSurface(context),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  leading: const Icon(
                    Icons.local_taxi,
                    color: AppTheme.primaryBlue,
                  ),
                  title: Text(
                    l10n.tr('driver_console'),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                  subtitle: Text(
                    profile.driverProfile != null
                        ? '${profile.driverProfile!.vehicleName} (${profile.driverProfile!.plateNumber})'
                        : 'Not registered as a driver yet',
                  ),
                  onTap: () => setState(() => _activeTab = PartnerTab.driver),
                ),
                const SizedBox(height: 10),
              ],
              if (_canAccessRestaurant) ...[
                ListTile(
                  tileColor: AppTheme.cardSurface(context),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  leading: const Icon(
                    Icons.storefront,
                    color: AppTheme.foodGreen,
                  ),
                  title: Text(
                    l10n.tr('restaurant_console'),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                  subtitle: const Text('Manage orders, store status & menu'),
                  onTap: () =>
                      setState(() => _activeTab = PartnerTab.restaurant),
                ),
                const SizedBox(height: 10),
              ],
              if (_isDualPartner) ...[
                ListTile(
                  tileColor: AppTheme.cardSurface(context),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  leading: const Icon(
                    Icons.admin_panel_settings,
                    color: AppTheme.savingsOrange,
                  ),
                  title: Text(
                    'Admin Operations Dashboard',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                  subtitle: const Text(
                    'Live platform metrics, revenue, drivers & restaurants',
                  ),
                  onTap: _openAdminDashboardSheet,
                ),
                const SizedBox(height: 10),
              ],
              if (!_isDualPartner &&
                  (profile.role == 'driver' || profile.role == 'merchant')) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.cardSurface(context),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.subtleBorder(context)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Need Both Driver & Restaurant?',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        profile.role == 'driver'
                            ? 'Own a kitchen too? Unlock Restaurant Partner tools on this account, or sign in with a separate business phone for store staff.'
                            : 'Also deliver or drive rides yourself? Unlock Driver Partner tools on this account, or use a separate driver phone.',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.secondaryText(context),
                        ),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _upgradingDualRole
                            ? null
                            : _confirmAndEnableDualPartner,
                        icon: const Icon(Icons.swap_horiz, size: 16),
                        label: Text(
                          _upgradingDualRole
                              ? 'Unlocking...'
                              : (profile.role == 'driver'
                                    ? 'Enable Restaurant + Driver Mode'
                                    : 'Enable Driver + Restaurant Mode'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () async {
                  _socketService.disconnect();
                  await _apiClient.clearSession();
                  if (mounted) {
                    setState(() {
                      _authenticated = false;
                      _profile = null;
                      _bookings = [];
                    });
                  }
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.red,
                  side: const BorderSide(color: Colors.red),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.logout, size: 16),
                label: Text('${l10n.tr('sign_out')} Partner Account'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBottomNav() {
    final l10n = LocaleController.instance;
    final tabs = <PartnerTab>[
      if (_canAccessDriver) PartnerTab.driver,
      if (_canAccessRestaurant) PartnerTab.restaurant,
      PartnerTab.history,
      PartnerTab.account,
    ];
    final currentIndex = tabs.indexOf(_activeTab).clamp(0, tabs.length - 1);

    return GlassFloatingNavBar(
      currentIndex: currentIndex,
      onTap: (idx) {
        final target = tabs[idx];
        setState(() => _activeTab = target);
        if (target == PartnerTab.history) {
          unawaited(_loadPartnerWorkspace());
        }
      },
      items: tabs.map((t) {
        switch (t) {
          case PartnerTab.driver:
            return GlassNavDestination(
              label: l10n.tr('nav_driver'),
              icon: Icons.directions_car_rounded,
              activeColor: AppTheme.primaryBlue,
            );
          case PartnerTab.restaurant:
            return GlassNavDestination(
              label: l10n.tr('nav_restaurant'),
              icon: Icons.storefront_rounded,
              activeColor: AppTheme.foodGreen,
            );
          case PartnerTab.history:
            return GlassNavDestination(
              label: l10n.tr('nav_history'),
              icon: Icons.assignment_rounded,
              activeColor: AppTheme.savingsOrange,
            );
          case PartnerTab.account:
            return GlassNavDestination(
              label: l10n.tr('nav_partner'),
              icon: Icons.person_rounded,
              activeColor: AppTheme.darkNavy,
            );
        }
      }).toList(),
    );
  }
}
