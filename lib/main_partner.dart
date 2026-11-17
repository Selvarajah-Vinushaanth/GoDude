import 'package:flutter/material.dart';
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
  runApp(const GoDudePartnerApp());
}

class GoDudePartnerApp extends StatelessWidget {
  final ApiClient? apiClient;

  const GoDudePartnerApp({
    super.key,
    this.apiClient,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: LocaleController.instance,
      builder: (context, _) {
        return MaterialApp(
          title: 'GO dUDe Partner – Driver & Restaurant Console',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: PartnerRootShell(
            apiClient: apiClient,
          ),
        );
      },
    );
  }
}

enum PartnerTab { driver, restaurant, history, account }

class PartnerRootShell extends StatefulWidget {
  final ApiClient? apiClient;

  const PartnerRootShell({
    super.key,
    this.apiClient,
  });

  @override
  State<PartnerRootShell> createState() => _PartnerRootShellState();
}

class _PartnerRootShellState extends State<PartnerRootShell> {
  late final ApiClient _apiClient;
  final SocketService _socketService = SocketService();
  final LocationService _locationService = LocationService();

  bool _initializing = true;
  bool _authenticated = false;
  bool _socketConnected = false;
  PartnerTab _activeTab = PartnerTab.driver;

  List<SriLankaLocation> _locations = [];
  CustomerProfile? _profile;
  List<ActivityBooking> _bookings = [];
  final List<ActivityBooking> _incomingRestaurantOrders = [];
  String? _toastMessage;

  @override
  void initState() {
    super.initState();
    _apiClient = widget.apiClient ?? ApiClient();
    _bootstrap();
  }

  @override
  void dispose() {
    _socketService.disconnect();
    _locationService.stopLiveStream();
    super.dispose();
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
      final role = preferredRole ?? profile.role;

      if (!mounted) return;
      setState(() {
        if (boot != null) _locations = boot.locations;
        _profile = profile;
        _bookings = bookings;
        _authenticated = true;
        if (role == 'merchant') {
          _activeTab = PartnerTab.restaurant;
        } else {
          _activeTab = PartnerTab.driver;
        }
      });

      _connectSocket();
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

  void _connectSocket() {
    final token = _apiClient.accessToken;
    if (token == null) return;

    _socketService.connect(
      token,
      onConnectionChanged: (c) {
        if (mounted) setState(() => _socketConnected = c);
      },
      onDriverRideOffer: (offer) {
        _showToast(
            'New Ride/Courier Offer ${offer['bookingId']} (${offer['distanceToPickupKm']} km)');
      },
      onMerchantOrderNew: (raw) {
        final order = ActivityBooking.fromJson(raw);
        if (!mounted) return;
        setState(() => _incomingRestaurantOrders.insert(0, order));
        _showToast('New GoDude Eats Order ${order.id} received!');
      },
      onBookingStatusUpdated: (raw) {
        final updated = ActivityBooking.fromJson(raw);
        if (!mounted) return;
        setState(() {
          final idx = _bookings.indexWhere((b) => b.id == updated.id);
          if (idx >= 0) {
            _bookings[idx] = updated;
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
      backgroundColor: AppTheme.mobilePhoneBg,
      body: Stack(
        children: [
          Column(
            children: [
              Expanded(child: _renderTab()),
              _buildBottomNav(),
            ],
          ),
          if (_toastMessage != null)
            Positioned(
              top: 14,
              left: 20,
              right: 20,
              child: Material(
                elevation: 8,
                borderRadius: BorderRadius.circular(14),
                color: AppTheme.darkNavy,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _toastMessage!,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                      InkWell(
                        onTap: () => setState(() => _toastMessage = null),
                        child: const Text('OK',
                            style: TextStyle(
                                color: AppTheme.skyBlue,
                                fontWeight: FontWeight.w900)),
                      ),
                    ],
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
    switch (_activeTab) {
      case PartnerTab.driver:
        return DriverModeView(
          apiClient: _apiClient,
          socketService: _socketService,
          locationService: _locationService,
          profile: profile,
          locations: _locations,
          onProfileUpdated: _loadPartnerWorkspace,
          onBackHome: () => setState(() => _activeTab = PartnerTab.account),
        );
      case PartnerTab.restaurant:
        return RestaurantModeView(
          apiClient: _apiClient,
          liveIncomingOrders: _incomingRestaurantOrders,
        );
      case PartnerTab.history:
        return ActivityView(
          bookings: _bookings,
          currentLocation: _locations.isNotEmpty ? _locations.first : null,
          onCancelBooking: (id) async {
            await _apiClient.cancelBooking(id);
            await _loadPartnerWorkspace();
          },
          onBookNewService: (_) =>
              setState(() => _activeTab = PartnerTab.driver),
        );
      case PartnerTab.account:
        final l10n = LocaleController.instance;
        return SafeArea(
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
                    Text(
                      profile.fullName,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w900),
                    ),
                    Text(
                      '${profile.phone} · ${profile.accountId}',
                      style: const TextStyle(
                          color: AppTheme.skyBlue, fontSize: 12),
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
              ListTile(
                tileColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                leading:
                    const Icon(Icons.local_taxi, color: AppTheme.primaryBlue),
                title: Text(l10n.tr('driver_console'),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(profile.driverProfile != null
                    ? '${profile.driverProfile!.vehicleName} (${profile.driverProfile!.plateNumber})'
                    : 'Not registered as a driver yet'),
                onTap: () => setState(() => _activeTab = PartnerTab.driver),
              ),
              const SizedBox(height: 10),
              ListTile(
                tileColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                leading:
                    const Icon(Icons.storefront, color: AppTheme.foodGreen),
                title: Text(l10n.tr('restaurant_console'),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: const Text('Manage orders, store status & menu'),
                onTap: () => setState(() => _activeTab = PartnerTab.restaurant),
              ),
              const SizedBox(height: 24),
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
        );
    }
  }

  Widget _buildBottomNav() {
    final l10n = LocaleController.instance;
    return Container(
      height: 64,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppTheme.slate200)),
      ),
      child: Row(
        children: [
          _navBtn(PartnerTab.driver, l10n.tr('nav_driver'), Icons.directions_car),
          _navBtn(PartnerTab.restaurant, l10n.tr('nav_restaurant'), Icons.storefront),
          _navBtn(PartnerTab.history, l10n.tr('nav_history'), Icons.assignment),
          _navBtn(PartnerTab.account, l10n.tr('nav_partner'), Icons.person),
        ],
      ),
    );
  }

  Widget _navBtn(PartnerTab tab, String label, IconData icon) {
    final sel = _activeTab == tab;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _activeTab = tab),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 22,
                color: sel ? AppTheme.darkNavy : AppTheme.slate500),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: 10,
                fontWeight: sel ? FontWeight.w900 : FontWeight.w600,
                color: sel ? AppTheme.darkNavy : AppTheme.slate500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
