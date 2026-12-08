import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'components/glass_ui.dart';
import 'components/map_theme.dart';
import 'components/shimmer_skeleton.dart';
import 'components/visual_assets.dart';
import 'l10n/app_localizations.dart';
import 'screens/activity_view.dart';
import 'screens/auth_view.dart';
import 'screens/foods_view.dart';
import 'screens/home_view.dart';
import 'screens/offers_view.dart';
import 'screens/pick_drop_view.dart';
import 'screens/profile_view.dart';
import 'screens/savings_view.dart';
import 'services/api_client.dart';
import 'services/app_config.dart';
import 'services/location_service.dart';
import 'services/socket_service.dart';
import 'theme/app_theme.dart';
import 'types/godude.dart';
import 'utils/calculations.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppConfig.load();
  await LocaleController.instance.load();
  await ThemeController.instance.load();
  // Brand map pins are drawn once up-front so maps never wait on them.
  unawaited(GodudeMapMarkers.preload());
  runApp(const GoDudeApp());
}

class GoDudeApp extends StatelessWidget {
  final ApiClient? apiClient;
  final LocationService? locationService;

  const GoDudeApp({super.key, this.apiClient, this.locationService});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        LocaleController.instance,
        ThemeController.instance,
      ]),
      builder: (context, _) {
        return MaterialApp(
          title: 'GO dUDe – Sri Lanka Super App',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeController.instance.mode,
          home: GoDudeRootShell(
            apiClient: apiClient,
            locationService: locationService,
          ),
        );
      },
    );
  }
}

class GoDudeRootShell extends StatefulWidget {
  final ApiClient? apiClient;
  final LocationService? locationService;

  const GoDudeRootShell({super.key, this.apiClient, this.locationService});

  @override
  State<GoDudeRootShell> createState() => _GoDudeRootShellState();
}

class _GoDudeRootShellState extends State<GoDudeRootShell>
    with WidgetsBindingObserver {
  late final ApiClient _apiClient;
  final SocketService _socketService = SocketService();
  late final LocationService _locationService;
  StreamSubscription<GpsFix>? _homeLocationSub;

  bool _initializing = true;
  bool _authenticated = false;
  bool _socketConnected = false;
  String? _loadError;

  // Catalog loaded strictly from PostgreSQL /api/bootstrap
  List<SriLankaLocation> _locations = [];
  List<VehicleOption> _vehicles = [];
  List<Restaurant> _restaurants = [];
  List<FoodItem> _foodItems = [];
  List<FoodCategory> _foodCategories = [];
  Map<String, String> _appImages = const {};
  List<CharityOrganization> _charities = [];
  List<PromotionalOffer> _offers = [];
  List<BusinessMembershipPlan> _membershipPlans = [];
  double _savingsPct = 10.0;
  int _catalogRevision = 0;
  double _rideSavingsPct = 10.0;
  double _parcelSavingsPct = 10.0;

  /// Highest configured savings rate; used for generic (non-service-specific) labels.
  double get _headlineSavingsPct =>
      [_savingsPct, _rideSavingsPct, _parcelSavingsPct]
          .reduce((a, b) => a > b ? a : b);

  void _applyBootSavings(BootstrapPayload boot) {
    _savingsPct = boot.savingsPct;
    _rideSavingsPct = boot.rideSavingsPct;
    _parcelSavingsPct = boot.parcelSavingsPct;
    LocaleController.instance.setSavingsPct(_headlineSavingsPct);
  }

  // User State loaded from PostgreSQL
  CustomerProfile? _profile;
  List<ActivityBooking> _bookings = [];
  List<SavingsTransaction> _savingsTransactions = [];

  // Navigation & UI state
  MainTab _activeTab = MainTab.home;
  ActiveServiceView _activeService = ActiveServiceView.none;
  String _foodSearchSeed = '';
  String? _foodRestaurantSeed;
  String _pickDropModeSeed = 'p2p';
  bool _pickDropParcelSeed = false;
  ActivityBooking? _rebookParcelSeed;

  final List<CartItem> _cart = [];
  final List<String> _bookmarkedIds = [];
  PromotionalOffer? _appliedOffer;
  String? _toastMessage;
  Timer? _bookingSyncTimer;
  Timer? _toastTimer;

  // Bottom bar visibility & real-time home GPS state
  DateTime? _lastCatalogRefreshAt;
  bool _suppressBottomNav = false;
  bool _hasManualHomeLocationOverride = false;
  bool _isDetectingHomeGps = false;
  GpsFixStatus _homeGpsStatus = GpsFixStatus.ok;
  GpsFix? _lastGeocodedHomeFix;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _apiClient = widget.apiClient ?? ApiClient();
    _locationService = widget.locationService ?? LocationService();
    _apiClient.onTokenRefreshed = (_) {
      if (mounted) _connectSocket();
    };
    _bootstrap();
    _bookingSyncTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !_authenticated) return;
      if (!_socketService.isConnected && _apiClient.accessToken != null) {
        _connectSocket();
      }
      if (_activeBookings.isNotEmpty ||
          _activeTab == MainTab.activity ||
          _activeService == ActiveServiceView.pickdrop) {
        unawaited(_syncBookingsFromServer());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshCatalog());
    }
    if (state == AppLifecycleState.resumed && _authenticated) {
      if (!_hasManualHomeLocationOverride) {
        unawaited(_detectLiveGps(silent: true));
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bookingSyncTimer?.cancel();
    _toastTimer?.cancel();
    unawaited(_homeLocationSub?.cancel());
    _socketService.disconnect();
    _locationService.stopLiveStream();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    if (mounted) {
      setState(() {
        _initializing = true;
        _loadError = null;
      });
    }

    await _apiClient.restoreSession();

    try {
      final boot = await _apiClient.fetchBootstrap();
      if (mounted) {
        setState(() {
          _locations = List<SriLankaLocation>.from(boot.locations);
          _vehicles = List<VehicleOption>.from(boot.vehicles);
          _restaurants = List<Restaurant>.from(boot.restaurants);
          _foodItems = List<FoodItem>.from(boot.foodItems);
          _foodCategories = List<FoodCategory>.from(boot.foodCategories);
          _appImages = Map<String, String>.from(boot.appImages);
          _charities = List<CharityOrganization>.from(boot.charities);
          _offers = List<PromotionalOffer>.from(boot.offers);
          _membershipPlans = List<BusinessMembershipPlan>.from(boot.membershipPlans);
          _applyBootSavings(boot);
        });
      }
    } catch (e) {
      _loadError = 'Unable to reach GO dUDe API: $e';
    }

    if (_apiClient.hasSession) {
      await _loadAuthenticatedWorkspace();
    }

    if (mounted) {
      setState(() => _initializing = false);
    }
  }

  Future<void> _loadAuthenticatedWorkspace() async {
    try {
      final bootFuture = _apiClient.fetchBootstrap();
      final results = await Future.wait([
        _apiClient.fetchProfile(),
        _apiClient.fetchBookings(),
        _apiClient.fetchSavingsSummary(),
      ]);

      final boot = await bootFuture;

      final profile = results[0] as CustomerProfile;
      final bookings = results[1] as List<ActivityBooking>;
      final savings = results[2] as SavingsSummaryResponse;

      if (!mounted) return;
      final selectedId = _profile?.selectedLocationId;
      final currentSelected = (selectedId != null && selectedId.isNotEmpty)
          ? _locations.where((l) => l.id == selectedId).firstOrNull
          : null;
      final nextLocs = List<SriLankaLocation>.from(boot.locations);
      if (currentSelected != null &&
          !nextLocs.any((l) => l.id == currentSelected.id)) {
        nextLocs.insert(0, currentSelected);
      }
      setState(() {
        _locations = nextLocs;
        _vehicles = List<VehicleOption>.from(boot.vehicles);
        _restaurants = List<Restaurant>.from(boot.restaurants);
        _foodItems = List<FoodItem>.from(boot.foodItems);
        _foodCategories = List<FoodCategory>.from(boot.foodCategories);
        _appImages = Map<String, String>.from(boot.appImages);
        _charities = List<CharityOrganization>.from(boot.charities);
        _offers = List<PromotionalOffer>.from(boot.offers);
        if (_appliedOffer != null &&
            !_offers.any((o) =>
                o.id == _appliedOffer!.id &&
                isOfferEligibleForCustomer(o, userLocation: _currentLocation))) {
          _appliedOffer = null;
        }
        _membershipPlans = List<BusinessMembershipPlan>.from(boot.membershipPlans);
        _applyBootSavings(boot);
        if (_appliedOffer != null &&
            !_offers.any((o) => o.id == _appliedOffer!.id)) {
          _appliedOffer = null;
        }
        _profile = profile;
        _bookmarkedIds
          ..clear()
          ..addAll(profile.favoriteRestaurantIds);
        _bookings = bookings;
        _savingsTransactions = savings.transactions;
        _authenticated = true;
        _loadError = null;
      });

      _connectSocket();
      await _restoreSavedLocationPreference();
      await _hydrateCustomSelectedLocation();
      if (!_hasManualHomeLocationOverride) {
        unawaited(_detectLiveGps(silent: true));
      }
      unawaited(_startHomeLiveLocationStream());
    } catch (e) {
      if (e is ApiException && (e.statusCode == 401 || e.statusCode == 403)) {
        await _apiClient.clearSession();
        if (mounted) {
          setState(() {
            _authenticated = false;
            _loadError = e.toString();
          });
        }
      } else if (mounted) {
        setState(() {
          _loadError = e.toString();
        });
      }
    }
  }

  double _rawHaversineKm(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLng = (lng2 - lng1) * math.pi / 180.0;
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  Future<void> _startHomeLiveLocationStream() async {
    await _homeLocationSub?.cancel();
    _homeLocationSub = await _locationService.subscribeLiveFixes(
      distanceFilterMeters: 35,
      onStatusIssue: (status) {
        if (mounted) {
          setState(() => _homeGpsStatus = status);
        }
      },
      onFix: (fix) {
        if (!mounted || _hasManualHomeLocationOverride) return;
        unawaited(_applyHomeGpsFix(fix, silent: true));
      },
    );
  }

  Future<void> _detectLiveGps({
    bool silent = false,
    bool forceOverride = false,
  }) async {
    if (forceOverride && mounted) {
      setState(() {
        _hasManualHomeLocationOverride = false;
        _isDetectingHomeGps = true;
      });
    } else if (mounted) {
      setState(() => _isDetectingHomeGps = true);
    }

    final res = await _locationService.getCurrentFixDetailed();
    if (!mounted) return;

    setState(() {
      _isDetectingHomeGps = false;
      _homeGpsStatus = res.status;
    });

    if (!res.isOk || res.fix == null) {
      if (!silent) {
        if (res.status == GpsFixStatus.permissionDeniedForever) {
          _showToast(
            'Location access is turned off. Allow it in App Settings, or choose your location manually.',
          );
          unawaited(_locationService.openAppSettings());
        } else if (res.status == GpsFixStatus.serviceDisabled) {
          _showToast(
            'Location services are turned off. Turn them on, or choose your location manually.',
          );
          unawaited(_locationService.openLocationSettings());
        } else {
          _showToast(
            res.errorMessage ??
                'We could not detect your location. Please search for it manually.',
          );
        }
      }
      return;
    }

    if (_hasManualHomeLocationOverride && !forceOverride) return;

    await _applyHomeGpsFix(
      res.fix!,
      silent: silent,
      forceOverride: forceOverride,
    );

    if (forceOverride && _homeLocationSub == null) {
      unawaited(_startHomeLiveLocationStream());
    }
  }

  Future<void> _applyHomeGpsFix(
    GpsFix fix, {
    required bool silent,
    bool forceOverride = false,
  }) async {
    if (_hasManualHomeLocationOverride && !forceOverride) return;
    if (silent && fix.accuracyM > 2500) return;

    const minLat = 5.8, maxLat = 9.95, minLng = 79.4, maxLng = 82.1;
    if (fix.lat < minLat ||
        fix.lat > maxLat ||
        fix.lng < minLng ||
        fix.lng > maxLng) {
      if (!silent) {
        _showToast(
          'Location (${fix.lat.toStringAsFixed(2)}, ${fix.lng.toStringAsFixed(2)}) is outside Sri Lanka. Pick your city manually.',
        );
      }
      return;
    }

    // Throttle redundant reverse-geocode calls during continuous walking/driving
    if (_lastGeocodedHomeFix != null && !forceOverride) {
      final movedKm = _rawHaversineKm(
        _lastGeocodedHomeFix!.lat,
        _lastGeocodedHomeFix!.lng,
        fix.lat,
        fix.lng,
      );
      if (movedKm < 0.08) return;
    }
    _lastGeocodedHomeFix = fix;

    if (!mounted) return;
    try {
      final geo = await _apiClient.reverseGeocode(fix.lat, fix.lng);
      if (!mounted || (_hasManualHomeLocationOverride && !forceOverride)) {
        return;
      }
      setState(() {
        _homeGpsStatus = GpsFixStatus.ok;
        final nextLocs = List<SriLankaLocation>.from(_locations);
        final existingIdx = nextLocs.indexWhere((l) => l.id == geo.id);
        if (existingIdx >= 0) {
          nextLocs[existingIdx] = geo;
        } else {
          nextLocs.insert(0, geo);
        }
        _locations = nextLocs;
        _profile?.selectedLocationId = geo.id;
      });
      if (!silent) {
        _showToast('Location set to ${geo.name}');
      }
      if (_profile != null) {
        unawaited(_persistSelectedLocation(geo, isManual: false));
        unawaited(
          _apiClient
              .updateProfile(selectedLocationId: geo.id)
              .catchError((_) => _profile!),
        );
      }
      return;
    } catch (_) {}

    if (_locations.isEmpty) return;

    SriLankaLocation nearest = _locations.first;
    double bestKm = double.infinity;
    for (final loc in _locations) {
      final km = _rawHaversineKm(fix.lat, fix.lng, loc.lat, loc.lng);
      if (km < bestKm) {
        bestKm = km;
        nearest = loc;
      }
    }

    if (!silent && fix.accuracyM > 2500) {
      _showToast(
        'Coarse network location detected (${nearest.city}, ±${(fix.accuracyM / 1000).toStringAsFixed(1)} km). Pick your exact city if needed.',
      );
    } else if (!silent) {
      _showToast('Location set to ${nearest.name}');
    }

    setState(() {
      _profile?.selectedLocationId = nearest.id;
    });
    if (_profile != null) {
      unawaited(
        _apiClient
            .updateProfile(selectedLocationId: nearest.id)
            .catchError((_) => _profile!),
      );
    }
  }

  void _connectSocket() {
    final token = _apiClient.accessToken;
    if (token == null) return;

    for (final b in _activeBookings) {
      _socketService.subscribeToBooking(b.id);
    }

    _socketService.connect(
      token,
      onConnectionChanged: (connected) {
        if (mounted) setState(() => _socketConnected = connected);
        if (connected && mounted) {
          for (final b in _activeBookings) {
            _socketService.subscribeToBooking(b.id);
          }
          unawaited(_syncBookingsFromServer());
          unawaited(_refreshCatalog());
        }
      },
      onCatalogUpdated: (event) {
        _handleRealtimeCatalogEvent(event);
      },
      onRestaurantAvailabilityUpdated: (event) {
        _handleRealtimeCatalogEvent(event);
      },
      onBookingDriverRequested: (requested) {
        final bookingId = requested['bookingId'] as String?;
        final radiusKm = (requested['radiusKm'] as num?)?.toDouble();
        if (bookingId == null || !mounted) return;
        setState(() {
          final idx = _bookings.indexWhere((b) => b.id == bookingId);
          if (idx >= 0) {
            _bookings[idx].searchRadiusKm = radiusKm;
            _bookings[idx].noDriverReason = null;
          }
        });
      },
      onDriverUnavailable: (unavailable) {
        final bookingId = unavailable['bookingId'] as String?;
        final reason = unavailable['reason'] as String?;
        if (bookingId == null || !mounted) return;
        setState(() {
          final idx = _bookings.indexWhere((b) => b.id == bookingId);
          if (idx >= 0) {
            _bookings[idx].noDriverReason =
                reason ?? 'No eligible drivers available right now.';
          }
        });
        if (reason != null && reason.isNotEmpty) {
          _showToast(reason);
        }
      },
      onBookingStatusUpdated: (raw) {
        final updated = ActivityBooking.fromJson(raw);
        if (!mounted) return;
        final prevStatus = _bookings
            .where((b) => b.id == updated.id)
            .map((b) => b.status)
            .firstOrNull;
        setState(() {
          _upsertBooking(updated);
        });
        if (updated.status != 'Completed' &&
            updated.status != 'Delivered' &&
            updated.status != 'Cancelled') {
          _socketService.subscribeToBooking(updated.id);
        }
        if (updated.status == 'Completed' || updated.status == 'Delivered') {
          _refreshSavingsAndProfile();
        }
        if (prevStatus != updated.status) {
          _showToast('${updated.id}: ${updated.status}');
        }
      },
      onBookingLocationUpdated: (telemetry) {
        final bookingId = telemetry['bookingId'] as String?;
        if (bookingId == null || !mounted) return;
        setState(() {
          final idx = _bookings.indexWhere((b) => b.id == bookingId);
          if (idx >= 0) {
            final b = _bookings[idx];
            final actualKm = (telemetry['actualDistanceKm'] as num?)
                ?.toDouble();
            if (actualKm != null && actualKm > 0) {
              b.actualDistanceKm = actualKm;
              b.distanceKm = double.parse(actualKm.toStringAsFixed(2));
            }
            b.elapsedSeconds =
                (telemetry['elapsedSeconds'] as num?)?.toInt() ??
                b.elapsedSeconds;
            b.totalPaidLKR =
                (telemetry['runningTotalLKR'] as num?)?.toInt() ??
                b.totalPaidLKR;
            b.savingsEarnedLKR =
                (telemetry['estimatedSavingsLKR'] as num?)?.toInt() ??
                b.savingsEarnedLKR;
            b.etaMins = (telemetry['etaMins'] as num?)?.toInt() ?? b.etaMins;

            final dLat = (telemetry['lat'] as num?)?.toDouble();
            final dLng = (telemetry['lng'] as num?)?.toDouble();
            if (b.driverOrRider != null && dLat != null && dLng != null) {
              b.driverOrRider = DriverOrRider(
                id: b.driverOrRider!.id,
                name: b.driverOrRider!.name,
                phone: b.driverOrRider!.phone,
                vehicleName: b.driverOrRider!.vehicleName,
                plateNumber: b.driverOrRider!.plateNumber,
                rating: b.driverOrRider!.rating,
                lat: dLat,
                lng: dLng,
                heading: (telemetry['heading'] as num?)?.toDouble() ?? 0,
              );
            }
          }
        });
      },
      onNotificationNew: (notif) {
        if (!mounted) return;
        final title = notif['title'] as String?;
        final body = notif['body'] as String?;
        final message = [
          if (title != null && title.isNotEmpty) title,
          if (body != null && body.isNotEmpty) body,
        ].join(' · ');
        if (message.isNotEmpty) {
          _showToast(message);
        }
        final bookingId = notif['bookingId'] as String?;
        if (bookingId != null && bookingId.isNotEmpty) {
          unawaited(_syncBookingsFromServer());
        }
      },
    );
  }

  Future<void> _syncBookingsFromServer() async {
    try {
      final latest = await _apiClient.fetchBookings();
      if (!mounted || latest.isEmpty && _bookings.isEmpty) return;
      bool completedJustNow = false;
      String? statusToast;
      setState(() {
        for (final incoming in latest.reversed) {
          final prev = _bookings.where((b) => b.id == incoming.id).firstOrNull;
          if (prev != null && prev.status != incoming.status) {
            statusToast = '${incoming.id}: ${incoming.status}';
            if (incoming.status == 'Completed' ||
                incoming.status == 'Delivered') {
              completedJustNow = true;
            }
          }
          _upsertBooking(incoming);
        }
      });
      for (final b in _activeBookings) {
        _socketService.subscribeToBooking(b.id);
      }
      if (completedJustNow) {
        unawaited(_refreshSavingsAndProfile());
      }
      if (statusToast != null) {
        _showToast(statusToast!);
      }
    } catch (_) {}
  }

  void _handleRealtimeCatalogEvent(Map<String, dynamic> event) {
    if (mounted && event.isNotEmpty) {
      final reason = event['reason'] as String?;
      if (reason == 'ride_config_updated' && event['savingsPct'] is num) {
        setState(() {
          _rideSavingsPct = (event['savingsPct'] as num).toDouble();
          LocaleController.instance.setSavingsPct(_headlineSavingsPct);
          _catalogRevision++;
        });
      } else if (reason == 'parcel_config_updated' &&
          event['parcelSavingsPct'] is num) {
        setState(() {
          _parcelSavingsPct = (event['parcelSavingsPct'] as num).toDouble();
          LocaleController.instance.setSavingsPct(_headlineSavingsPct);
          _catalogRevision++;
        });
      } else if (reason == 'delivery_config_updated' &&
          event['savingsPct'] is num) {
        setState(() {
          _savingsPct = (event['savingsPct'] as num).toDouble();
          LocaleController.instance.setSavingsPct(_headlineSavingsPct);
          _catalogRevision++;
        });
      }
      final restRaw = event['restaurant'];
      if (restRaw is Map) {
        try {
          final updated = Restaurant.fromJson(
            Map<String, dynamic>.from(restRaw),
          );
          setState(() {
            final idx = _restaurants.indexWhere((r) => r.id == updated.id);
            if (idx >= 0) {
              _restaurants[idx] = updated;
            } else {
              _restaurants = [updated, ..._restaurants];
            }
          });
        } catch (_) {}
      } else if (event['restaurantId'] is String && event['isOpen'] is bool) {
        final targetId = event['restaurantId'] as String;
        final nextOpen = event['isOpen'] as bool;
        setState(() {
          _restaurants = _restaurants.map((r) {
            if (r.id != targetId) return r;
            return Restaurant(
              id: r.id,
              name: r.name,
              tagline: r.tagline,
              city: r.city,
              address: r.address,
              lat: r.lat,
              lng: r.lng,
              rating: r.rating,
              reviewCount: r.reviewCount,
              deliveryTimeMins: r.deliveryTimeMins,
              deliveryFeeLKR: r.deliveryFeeLKR,
              distanceKm: r.distanceKm,
              isOpen: nextOpen,
              storeStatus:
                  event['storeStatus'] as String? ?? (nextOpen ? 'OPEN' : 'CLOSED'),
              approvalStatus:
                  event['approvalStatus'] as String? ?? r.approvalStatus,
              deliveryRadiusKm: r.deliveryRadiusKm,
              minOrderLKR: r.minOrderLKR,
              prepTimeMins: r.prepTimeMins,
              contactPhone: r.contactPhone,
              featuredPromo: r.featuredPromo,
              cuisineTags: r.cuisineTags,
              bannerColor: r.bannerColor,
              illustrationType: r.illustrationType,
              logoUrl: r.logoUrl,
              coverUrl: r.coverUrl,
            );
          }).toList();
        });
      }
    }
    unawaited(_refreshCatalog());
  }

  Future<void> _refreshCatalog() async {
    try {
      final boot = await _apiClient.fetchBootstrap();
      if (!mounted) return;
      final selectedId = _profile?.selectedLocationId;
      final currentSelected = (selectedId != null && selectedId.isNotEmpty)
          ? _locations.where((l) => l.id == selectedId).firstOrNull
          : null;
      final nextLocs = List<SriLankaLocation>.from(boot.locations);
      if (currentSelected != null &&
          !nextLocs.any((l) => l.id == currentSelected.id)) {
        nextLocs.insert(0, currentSelected);
      }
      setState(() {
        _locations = nextLocs;
        _vehicles = List<VehicleOption>.from(boot.vehicles);
        _restaurants = List<Restaurant>.from(boot.restaurants);
        _foodItems = List<FoodItem>.from(boot.foodItems);
        _foodCategories = List<FoodCategory>.from(boot.foodCategories);
        _appImages = Map<String, String>.from(boot.appImages);
        _charities = List<CharityOrganization>.from(boot.charities);
        _offers = List<PromotionalOffer>.from(boot.offers);
        if (_appliedOffer != null &&
            !_offers.any((o) =>
                o.id == _appliedOffer!.id &&
                isOfferEligibleForCustomer(o, userLocation: _currentLocation))) {
          _appliedOffer = null;
        }
        _membershipPlans = List<BusinessMembershipPlan>.from(boot.membershipPlans);
        _applyBootSavings(boot);
        // Tell open quote screens to re-request server quotes so LKR amounts
        // (savings, fees, commission-driven fares) match the new settings.
        _catalogRevision++;
      });
    } catch (_) {}
  }

  Future<void> _refreshSavingsAndProfile() async {
    try {
      final results = await Future.wait([
        _apiClient.fetchProfile(),
        _apiClient.fetchSavingsSummary(),
      ]);
      if (!mounted) return;
      final refreshedProfile = results[0] as CustomerProfile;
      final savRes = results[1] as SavingsSummaryResponse;
      setState(() {
        _profile = refreshedProfile;
        _bookmarkedIds
          ..clear()
          ..addAll(refreshedProfile.favoriteRestaurantIds);
        _savingsTransactions = savRes.transactions;
        _savingsPct = savRes.savingsPct;
        if (savRes.rideSavingsPct != null) {
          _rideSavingsPct = savRes.rideSavingsPct!;
        }
        if (savRes.parcelSavingsPct != null) {
          _parcelSavingsPct = savRes.parcelSavingsPct!;
        }
        LocaleController.instance.setSavingsPct(_headlineSavingsPct);
      });
    } catch (_) {}
  }

  Future<void> _handleToggleFavoriteRestaurant(String restaurantId) async {
    final isCurrentlyFav = _bookmarkedIds.contains(restaurantId);
    setState(() {
      if (isCurrentlyFav) {
        _bookmarkedIds.remove(restaurantId);
      } else {
        _bookmarkedIds.insert(0, restaurantId);
      }
    });
    try {
      final updatedIds = isCurrentlyFav
          ? await _apiClient.removeFavoriteRestaurant(restaurantId)
          : await _apiClient.addFavoriteRestaurant(restaurantId);
      if (!mounted) return;
      setState(() {
        _bookmarkedIds
          ..clear()
          ..addAll(updatedIds);
        if (_profile != null) {
          _profile!.favoriteRestaurantIds = List<String>.from(updatedIds);
        }
      });
      _showToast(
        isCurrentlyFav
            ? 'Removed from Favourite Restaurants'
            : 'Added to Favourite Restaurants ♥',
      );
    } catch (_) {
      // Keep optimistic update in session if offline
    }
  }

  void _showToast(String msg) {
    _toastTimer?.cancel();
    setState(() => _toastMessage = msg);
    _toastTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _toastMessage == msg) {
        setState(() => _toastMessage = null);
      }
    });
  }

  static const String _prefSelectedLocKey = 'godude_selected_location_v1';
  static const String _prefManualOverrideKey = 'godude_manual_location_override_v1';

  Future<void> _persistSelectedLocation(
    SriLankaLocation loc, {
    required bool isManual,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefSelectedLocKey, jsonEncode(loc.toJson()));
      await prefs.setBool(_prefManualOverrideKey, isManual);
    } catch (_) {}
  }

  Future<void> _restoreSavedLocationPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefSelectedLocKey);
      final isManual = prefs.getBool(_prefManualOverrideKey) ?? false;
      if (raw == null || raw.isEmpty) return;
      final savedLoc = SriLankaLocation.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
      if (!mounted) return;
      setState(() {
        _hasManualHomeLocationOverride = isManual;
        if (!_locations.any((l) => l.id == savedLoc.id)) {
          _locations.insert(0, savedLoc);
        }
        if (isManual || (_profile?.selectedLocationId.isEmpty ?? true)) {
          _profile?.selectedLocationId = savedLoc.id;
        }
      });
    } catch (_) {}
  }

  Future<void> _hydrateCustomSelectedLocation() async {
    final selectedId = _profile?.selectedLocationId ?? '';
    if (selectedId.isEmpty ||
        _locations.any((l) => l.id == selectedId)) {
      return;
    }
    final m = RegExp(r'^(?:gpin|pin)-(-?\d+(?:\.\d+)?)-(-?\d+(?:\.\d+)?)$')
        .firstMatch(selectedId);
    if (m == null) return;
    final lat = double.tryParse(m.group(1) ?? '');
    final lng = double.tryParse(m.group(2) ?? '');
    if (lat == null || lng == null) return;
    try {
      final resolved = await _apiClient.reverseGeocode(lat, lng);
      if (!mounted) return;
      setState(() {
        if (!_locations.any((l) => l.id == resolved.id)) {
          _locations.insert(0, resolved);
        }
        _profile?.selectedLocationId = resolved.id;
      });
    } catch (_) {}
  }

  SriLankaLocation get _currentLocation {
    final selectedId = _profile?.selectedLocationId;
    if (selectedId != null && selectedId.isNotEmpty) {
      final exact = _locations.where((l) => l.id == selectedId).firstOrNull;
      if (exact != null) return exact;
    }
    final colomboDefault = _locations
        .where((l) =>
            l.id == 'loc-kollupitiya' || l.city.toLowerCase() == 'colombo')
        .firstOrNull;
    return colomboDefault ?? _locations.first;
  }

  SavingsLedgerSummary get _savingsSummary =>
      summarizeSavingsLedger(_savingsTransactions);

  List<ActivityBooking> get _activeBookings {
    return _bookings
        .where(
          (b) =>
              b.status != 'Delivered' &&
              b.status != 'Completed' &&
              b.status != 'Cancelled',
        )
        .toList();
  }

  void _handleOpenService(
    ActiveServiceView service, {
    String? foodQuery,
    String? restaurantId,
    String? pickDropMode,
    bool? isParcel,
  }) {
    setState(() {
      _suppressBottomNav = false;
      _activeTab = MainTab.home;
      if (service == ActiveServiceView.foods) {
        _foodSearchSeed = foodQuery ?? '';
        _foodRestaurantSeed = restaurantId;
      } else if (service == ActiveServiceView.pickdrop) {
        _pickDropModeSeed = pickDropMode ?? 'p2p';
        _pickDropParcelSeed = isParcel ?? false;
      }
      final shouldRefresh = _lastCatalogRefreshAt == null ||
          DateTime.now().difference(_lastCatalogRefreshAt!) >
              const Duration(seconds: 10);
      if (shouldRefresh || service == ActiveServiceView.savings) {
        _lastCatalogRefreshAt = DateTime.now();
        unawaited(_refreshCatalog());
      }
      if (service == ActiveServiceView.savings) {
        unawaited(_refreshSavingsAndProfile());
      }
      _activeService = service;
    });
  }

  void _handleNavigateMainTab(MainTab tab) {
    setState(() {
      _suppressBottomNav = false;
      _activeService = ActiveServiceView.none;
      _activeTab = tab;
    });
    if (tab == MainTab.activity) {
      unawaited(_syncBookingsFromServer());
    }
  }

  void _applyCartItem(CartItem newItem) {
    setState(() {
      final existingIdx = _cart.indexWhere(
        (i) => i.cartItemId == newItem.cartItemId,
      );
      if (existingIdx > -1) {
        _cart[existingIdx].quantity += newItem.quantity;
      } else {
        _cart.add(newItem);
      }
    });
    _showToast('Added ${newItem.foodItem.name} (${newItem.portion}) to cart');
  }

  void _handleAddToCart(CartItem newItem) {
    if (_cart.isNotEmpty && _cart.first.restaurantId != newItem.restaurantId) {
      final existingRestaurant = _cart.first.restaurantName;
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Replace Cart Items?'),
          content: Text(
            'Your cart currently has items from $existingRestaurant. Clear cart and add ${newItem.foodItem.name} from ${newItem.restaurantName}?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Keep Existing'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                setState(() => _cart.clear());
                _applyCartItem(newItem);
              },
              child: const Text('Replace Cart'),
            ),
          ],
        ),
      );
      return;
    }
    _applyCartItem(newItem);
  }

  void _handleUpdateCartQuantity(String cartItemId, int delta) {
    setState(() {
      final idx = _cart.indexWhere((i) => i.cartItemId == cartItemId);
      if (idx > -1) {
        _cart[idx].quantity += delta;
        if (_cart[idx].quantity <= 0) {
          _cart.removeAt(idx);
        }
      }
    });
  }

  void _upsertBooking(ActivityBooking booking) {
    final existingIdx = _bookings.indexWhere((b) => b.id == booking.id);
    if (existingIdx >= 0) {
      _bookings[existingIdx] = booking;
      // Remove any accidental extra copies of the same booking ID
      for (int i = _bookings.length - 1; i > existingIdx; i--) {
        if (_bookings[i].id == booking.id) {
          _bookings.removeAt(i);
        }
      }
    } else {
      _bookings.insert(0, booking);
    }
  }

  Future<ActivityBooking> _handlePlaceFoodOrder({
    required String restaurantId,
    required String deliveryAddress,
    required String paymentMethod,
    required List<CartItem> cartItems,
    double? deliveryLat,
    double? deliveryLng,
    String? promoCode,
    String? idempotencyKey,
    String? fulfillmentType,
    String? deliveryOption,
    String? driverInstructions,
    String? alternativeContact,
    String? treatForFriendName,
    String? treatForFriendPhone,
  }) async {
    final order = await _apiClient.placeFoodOrder(
      restaurantId: restaurantId,
      deliveryAddress: deliveryAddress,
      deliveryLat: deliveryLat ?? _currentLocation.lat,
      deliveryLng: deliveryLng ?? _currentLocation.lng,
      paymentMethod: paymentMethod,
      promoCode: promoCode,
      cartItems: cartItems,
      idempotencyKey: idempotencyKey,
      fulfillmentType: fulfillmentType ?? 'delivery',
      deliveryOption: deliveryOption,
      driverInstructions: driverInstructions,
      alternativeContact: alternativeContact,
      treatForFriendName: treatForFriendName,
      treatForFriendPhone: treatForFriendPhone,
    );
    setState(() {
      _upsertBooking(order);
      _cart.clear();
    });
    _socketService.subscribeToBooking(order.id);
    await _refreshSavingsAndProfile();
    return order;
  }

  Future<void> _handleReorderFood(ActivityBooking booking) async {
    final rest = _restaurants
        .where((r) => r.name == booking.title.split('(').first.trim())
        .firstOrNull;
    if (booking.foodLineItems.isEmpty) {
      _handleOpenService(ActiveServiceView.foods, restaurantId: rest?.id);
      return;
    }
    String? targetRestaurantId = rest?.id;
    String targetRestaurantName =
        rest?.name ?? booking.title.split('(').first.trim();
    final rebuiltItems = <CartItem>[];
    for (final line in booking.foodLineItems) {
      final foodItemId = line['foodItemId'] as String?;
      if (foodItemId == null) continue;
      final match = _foodItems
          .where((item) => item.id == foodItemId && item.isAvailable)
          .firstOrNull;
      if (match == null) continue;
      targetRestaurantId ??= match.restaurantId;
      final itemRest = _restaurants
          .where((r) => r.id == match.restaurantId)
          .firstOrNull;
      if (itemRest != null) {
        targetRestaurantName = itemRest.name;
      }
      final lineAddonNames = (line['addonNames'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList();
      final addons = match.availableAddons
          .where((a) => lineAddonNames.contains(a.label))
          .toList();
      final addonSum = addons.fold<int>(0, (s, a) => s + a.priceLKR);
      final portion = line['portion'] as String? ?? 'Regular';
      final qty = (line['quantity'] as num?)?.toInt() ?? 1;
      final base = portion == 'Large'
          ? match.effectivePriceLKR + match.largePriceDeltaLKR
          : match.effectivePriceLKR;
      rebuiltItems.add(
        CartItem(
          cartItemId:
              '${match.id}-$portion-Medium Spicy-${addons.map((a) => a.id).join(",")}',
          foodItem: match,
          restaurantId: match.restaurantId,
          restaurantName: targetRestaurantName,
          quantity: qty,
          portion: portion,
          spiceLevel: 'Medium Spicy',
          selectedAddons: addons,
          specialInstructions: '',
          unitTotalLKR: base + addonSum,
        ),
      );
    }
    if (rebuiltItems.isNotEmpty) {
      setState(() {
        _cart
          ..clear()
          ..addAll(rebuiltItems);
      });
      _showToast('Added ${rebuiltItems.length} previous item(s) to cart.');
    } else {
      _showToast('Some previous items are currently unavailable.');
    }
    _handleOpenService(
      ActiveServiceView.foods,
      restaurantId: targetRestaurantId,
    );
  }

  Future<void> _handleCancelBooking(String bookingId) async {
    try {
      final cancelled = await _apiClient.cancelBooking(bookingId);
      setState(() {
        _upsertBooking(cancelled);
      });
      final msg = switch (cancelled.paymentStatus) {
        'Authorization Voided' =>
          'Booking $bookingId cancelled & payment hold released.',
        'Cancellation Fee Captured' =>
          'Booking $bookingId cancelled (arrival fee captured; remaining hold released).',
        'Cancelled (Unpaid)' => 'Booking $bookingId cancelled.',
        _ => 'Booking $bookingId cancelled (${cancelled.paymentStatus}).',
      };
      _showToast(msg);
    } catch (e) {
      unawaited(_syncBookingsFromServer());
      _showToast(e.toString());
    }
  }

  Future<void> _handleRateBooking(
    String bookingId,
    int rating, {
    int? restaurantRating,
  }) async {
    try {
      final rated = await _apiClient.rateBooking(
        bookingId,
        rating,
        restaurantRating: restaurantRating,
      );
      setState(() {
        _upsertBooking(rated);
      });
      _showToast('Thank you for rating $rating ★!');
    } catch (e) {
      _showToast(e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_initializing) {
      return const Scaffold(
        body: AppBootstrapSkeleton(),
      );
    }

    if (!_authenticated || _profile == null) {
      if (_apiClient.hasSession && _loadError != null) {
        return Scaffold(
          backgroundColor: AppTheme.darkNavy,
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const GoDudeBrandLogo(size: 'lg'),
                  const SizedBox(height: 16),
                  Text(
                    _loadError!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: _bootstrap,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.skyBlue,
                      foregroundColor: AppTheme.darkNavy,
                    ),
                    child: Text(
                      LocaleController.instance.tr('retry_connection'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      return AuthView(
        apiClient: _apiClient,
        appImages: _appImages,
        onAuthenticated: _loadAuthenticatedWorkspace,
      );
    }

    if (_locations.isEmpty) {
      return Scaffold(
        backgroundColor: AppTheme.darkNavy,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const GoDudeBrandLogo(size: 'lg'),
                const SizedBox(height: 16),
                Text(
                  _loadError ??
                      'Waiting for catalog data from GO dUDe database...',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: _bootstrap,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.skyBlue,
                    foregroundColor: AppTheme.darkNavy,
                  ),
                  child: const Text('Retry Connection'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 1024;

    return Scaffold(
      backgroundColor: isDesktop ? AppTheme.pageBg : AppTheme.mobilePhoneBg,
      body: Stack(
        children: [
          if (isDesktop) _buildDesktopLayout() else _buildPhoneAppInner(),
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

  Widget _buildDesktopLayout() {
    return Column(
      children: [
        Container(
          height: 60,
          padding: const EdgeInsets.symmetric(horizontal: 32),
          color: AppTheme.darkNavy,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              InkWell(
                onTap: () => _handleNavigateMainTab(MainTab.home),
                child: const GoDudeBrandLogo(size: 'md'),
              ),
              Row(
                children: [
                  _navLink('Home', () => _handleNavigateMainTab(MainTab.home)),
                  const SizedBox(width: 24),
                  _navLink(
                    'Foods',
                    () => _handleOpenService(ActiveServiceView.foods),
                  ),
                  const SizedBox(width: 24),
                  _navLink(
                    'Pick & Drop',
                    () => _handleOpenService(
                      ActiveServiceView.pickdrop,
                      pickDropMode: 'p2p',
                    ),
                  ),
                  const SizedBox(width: 24),
                  _navLink(
                    'Savings Wallet',
                    () => _handleOpenService(ActiveServiceView.savings),
                  ),
                  const SizedBox(width: 24),
                  _navLink(
                    'Activity (${_activeBookings.length})',
                    () => _handleNavigateMainTab(MainTab.activity),
                  ),
                ],
              ),
              ElevatedButton(
                onPressed: () => _handleOpenService(
                  ActiveServiceView.pickdrop,
                  pickDropMode: 'p2p',
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.skyBlue,
                  foregroundColor: AppTheme.darkNavy,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Book Ride',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Center(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 1280),
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 7,
                    child: Center(
                      child: Container(
                        width: 440,
                        height: 840,
                        decoration: BoxDecoration(
                          color: AppTheme.mobilePhoneBg,
                          borderRadius: BorderRadius.circular(38),
                          border: Border.all(
                            color: AppTheme.slate900,
                            width: 8,
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x25000000),
                              blurRadius: 30,
                              offset: Offset(0, 15),
                            ),
                          ],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: _buildPhoneAppInner(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 32),
                  Expanded(
                    flex: 5,
                    child: SingleChildScrollView(
                      child: _buildDesktopCompanionDeck(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPhoneAppInner() {
    final l10n = LocaleController.instance;
    final currentTabIndex = switch (_activeTab) {
      MainTab.home => 0,
      MainTab.activity => 1,
      MainTab.offers => 2,
      MainTab.profile => 3,
    };
    final activeNavColor = _activeService == ActiveServiceView.foods
        ? AppTheme.brandTeal
        : _activeService == ActiveServiceView.pickdrop
        ? AppTheme.brandTeal
        : AppTheme.brandTeal;

    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: AppTheme.canvasGradient(context),
            ),
            child: _renderActiveScreen(),
          ),
        ),
      if (!_suppressBottomNav)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: GlassFloatingNavBar(
              currentIndex: currentTabIndex,
              onTap: (idx) => _handleNavigateMainTab(MainTab.values[idx]),
              items: [
                GlassNavDestination(
                  label: l10n.tr('nav_home'),
                  icon: Icons.home_rounded,
                  activeColor: activeNavColor,
                ),
                GlassNavDestination(
                  label: _activeBookings.isEmpty
                      ? l10n.tr('nav_activity')
                      : '${l10n.tr('nav_activity')} (${_activeBookings.length})',
                  icon: Icons.receipt_long_rounded,
                  activeColor: AppTheme.primaryBlue,
                  badgeCount: _activeBookings.length,
                ),
                GlassNavDestination(
                  label: l10n.tr('nav_offers'),
                  icon: Icons.local_offer_rounded,
                  activeColor: AppTheme.brandTeal,
                ),
                GlassNavDestination(
                  label: l10n.tr('nav_profile'),
                  icon: Icons.person_rounded,
                  activeColor: AppTheme.primaryBlue,
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _renderActiveScreen() {
    final profile = _profile!;

    if (_activeService == ActiveServiceView.foods) {
      final activeFood = _activeBookings
          .where((b) => b.serviceType == 'Food Delivery')
          .firstOrNull;
      return FoodsView(
        initialQuery: _foodSearchSeed,
        initialRestaurantId: _foodRestaurantSeed,
        restaurants: _restaurants,
        foodItems: _foodItems,
        foodCategories: _foodCategories,
        cart: _cart,
        appliedOffer: _appliedOffer,
        offers: _offers,
        currentLocation: _currentLocation,
        locations: _locations,
        isManualLocation: _hasManualHomeLocationOverride,
        activeFoodBooking: activeFood,
        onBookingUpdated: (updated) {
          if (!mounted) return;
          setState(() => _upsertBooking(updated));
        },
        onDeliveryLocationChanged: (loc) async {
          setState(() {
            _hasManualHomeLocationOverride = true;
            final nextLocs = List<SriLankaLocation>.from(_locations);
            final existingIdx = nextLocs.indexWhere((l) => l.id == loc.id);
            if (existingIdx >= 0) {
              nextLocs[existingIdx] = loc;
            } else {
              nextLocs.insert(0, loc);
            }
            _locations = nextLocs;
            _profile?.selectedLocationId = loc.id;
          });
          unawaited(_persistSelectedLocation(loc, isManual: true));
          await _apiClient
              .updateProfile(selectedLocationId: loc.id)
              .catchError((_) => _profile!);
        },
        onDetectLiveGps: () => _detectLiveGps(silent: false, forceOverride: true),
        profile: profile,
        apiClient: _apiClient,
        locationService: _locationService,
        favoriteRestaurantIds: _bookmarkedIds,
        onToggleFavorite: _handleToggleFavoriteRestaurant,
        onAddToCart: _handleAddToCart,
        onUpdateCartQuantity: _handleUpdateCartQuantity,
        onClearCart: () => setState(() => _cart.clear()),
        onApplyOffer: (off) => setState(() => _appliedOffer = off),
        onPlaceFoodOrder: _handlePlaceFoodOrder,
        onPlaceFoodOrderExtended: _handlePlaceFoodOrder,
        onModalVisibilityChanged: (hidden) {
          if (mounted && _suppressBottomNav != hidden) {
            setState(() {
              _suppressBottomNav = hidden;
              if (hidden) _toastMessage = null;
            });
          }
        },
        onBackHome: () => setState(() {
          _suppressBottomNav = false;
          _activeService = ActiveServiceView.none;
        }),
        onGoToActivity: () => _handleNavigateMainTab(MainTab.activity),
        savingsPct: _savingsPct,
        catalogRevision: _catalogRevision,
      );
    }

    if (_activeService == ActiveServiceView.pickdrop) {
      final activeRide = _activeBookings
          .where((b) => b.serviceType != 'Food Delivery')
          .firstOrNull;
      return PickDropView(
        initialMode: _pickDropModeSeed,
        initialIsParcel: _pickDropParcelSeed,
        locations: _locations,
        currentLocation: _currentLocation,
        vehicles: _vehicles,
        apiClient: _apiClient,
        socketService: _socketService,
        locationService: _locationService,
        activeRide: activeRide,
        profile: profile,
        recentBookings: _bookings,
        initialRebookParcel: _rebookParcelSeed,
        rideSavingsPct: _rideSavingsPct,
        parcelSavingsPct: _parcelSavingsPct,
        catalogRevision: _catalogRevision,
        onModalVisibilityChanged: (hidden) {
          if (mounted && _suppressBottomNav != hidden) {
            setState(() {
              _suppressBottomNav = hidden;
              if (hidden) _toastMessage = null;
            });
          }
        },
        onBookingCreated: (booking) {
          setState(() {
            _rebookParcelSeed = null;
            _upsertBooking(booking);
          });
          if (booking.serviceType != 'Ride Booking' &&
              booking.serviceType != 'Parcel Delivery') {
            _showToast('${booking.serviceType} ${booking.id} dispatched!');
          }
        },
        onBookingUpdated: (booking) {
          if (!mounted) return;
          setState(() => _upsertBooking(booking));
        },
        onBackHome: () => setState(() {
          _suppressBottomNav = false;
          _rebookParcelSeed = null;
          _activeService = ActiveServiceView.none;
        }),
        onGoToActivity: () {
          _rebookParcelSeed = null;
          _handleNavigateMainTab(MainTab.activity);
        },
      );
    }

    if (_activeService == ActiveServiceView.savings) {
      return SavingsView(
        transactions: _savingsTransactions,
        charities: _charities,
        profile: profile,
        onWithdrawToBank: (amountLKR, bankAccount) async {
          final res = await _apiClient.withdrawSavings(
            amountLKR: amountLKR,
            bankAccountId: bankAccount.id,
          );
          await _refreshSavingsAndProfile();
          _showToast(
            'Transferred LKR ${formatLKR(amountLKR)} to ${bankAccount.bankName}',
          );
          return res;
        },
        onDonateToCharity: (amountLKR, charity) async {
          final res = await _apiClient.donateToCharity(
            amountLKR: amountLKR,
            charityId: charity.id,
          );
          await _refreshSavingsAndProfile();
          _showToast('Donated LKR ${formatLKR(amountLKR)} to ${charity.name}!');
          return res;
        },
        onBackHome: () =>
            setState(() => _activeService = ActiveServiceView.none),
        savingsPct: _headlineSavingsPct,
        rideSavingsPct: _rideSavingsPct,
        foodSavingsPct: _savingsPct,
        parcelSavingsPct: _parcelSavingsPct,
      );
    }

    switch (_activeTab) {
      case MainTab.home:
        return HomeView(
          appImages: _appImages,
          savingsPct: _headlineSavingsPct,
          currentLocation: _currentLocation,
          locations: _locations,
          apiClient: _apiClient,
          isManualLocation: _hasManualHomeLocationOverride,
          gpsStatus: _homeGpsStatus,
          isDetectingGps: _isDetectingHomeGps,
          onSelectLocation: (locId) async {
            final chosen = _locations.where((l) => l.id == locId).firstOrNull;
            setState(() {
              _hasManualHomeLocationOverride = true;
              _profile!.selectedLocationId = locId;
            });
            if (chosen != null) {
              unawaited(_persistSelectedLocation(chosen, isManual: true));
            }
            await _apiClient
                .updateProfile(selectedLocationId: locId)
                .catchError((_) => _profile!);
          },
          onSelectSearchedLocation: (loc) async {
            setState(() {
              _hasManualHomeLocationOverride = true;
              final nextLocs = List<SriLankaLocation>.from(_locations);
              final existingIdx = nextLocs.indexWhere((l) => l.id == loc.id);
              if (existingIdx >= 0) {
                nextLocs[existingIdx] = loc;
              } else {
                nextLocs.insert(0, loc);
              }
              _locations = nextLocs;
              _profile!.selectedLocationId = loc.id;
            });
            unawaited(_persistSelectedLocation(loc, isManual: true));
            await _apiClient
                .updateProfile(selectedLocationId: loc.id)
                .catchError((_) => _profile!);
          },
          onDetectLiveGps: () =>
              _detectLiveGps(silent: false, forceOverride: true),
          restaurants: _restaurants,
          foodItems: _foodItems,
          activeBookings: _activeBookings,
          totalBalanceLKR: _savingsSummary.totalBalanceLKR,
          currentMonthSavedLKR: _savingsSummary.currentMonthSavedLKR,
          offers: _offers,
          bookmarkedIds: _bookmarkedIds,
          onToggleBookmark: _handleToggleFavoriteRestaurant,
          onOpenService: _handleOpenService,
          onNavigateTab: _handleNavigateMainTab,
          onApplyOfferCode: (off) {
            if (!isOfferEligibleForCustomer(off, userLocation: _currentLocation)) {
              _showToast('This offer is not eligible in your area or awaits admin approval.');
              return;
            }
            setState(() => _appliedOffer = off);
            _showToast(
              'Promo voucher ${off.promoCode} (${off.discountLabel}) applied!',
            );
          },
        );
      case MainTab.activity:
        return ActivityView(
          bookings: _bookings,
          currentLocation: _currentLocation,
          apiClient: _apiClient,
          onCancelBooking: _handleCancelBooking,
          onRetryDispatch: (bookingId) async {
            try {
              final updated = await _apiClient.retryRideDispatch(bookingId);
              if (!mounted) return;
              setState(() => _upsertBooking(updated));
              if (updated.noDriverReason != null) {
                _showToast(updated.noDriverReason!);
              } else {
                _showToast('Searching nearby drivers for $bookingId...');
              }
            } catch (e) {
              if (mounted) _showToast(e.toString());
            }
          },
          onRateBooking: _handleRateBooking,
          onRateFoodBooking: _handleRateBooking,
          onReorderFoodOrder: _handleReorderFood,
          onRebookParcelOrder: (parcel) {
            setState(() {
              _rebookParcelSeed = parcel;
              _pickDropModeSeed = 'p2p';
              _pickDropParcelSeed = true;
              _activeTab = MainTab.home;
              _activeService = ActiveServiceView.pickdrop;
            });
          },
          onRefreshBookings: _syncBookingsFromServer,
          onOrderCreated: (created) {
            setState(() => _upsertBooking(created));
            _socketService.subscribeToBooking(created.id);
            _refreshSavingsAndProfile();
            _showToast('${created.serviceType} ${created.id} placed!');
          },
          onBookNewService: (srv) => _handleOpenService(srv),
        );
      case MainTab.offers:
        return OffersView(
          offers: _offers,
          membershipPlans: _membershipPlans,
          locations: _locations,
          currentLocation: _currentLocation,
          appliedOffer: _appliedOffer,
          onClaimOffer: (off) {
            if (!isOfferEligibleForCustomer(off, userLocation: _currentLocation)) {
              _showToast('This offer is not eligible in your area or awaits admin approval.');
              return;
            }
            setState(() => _appliedOffer = off);
            _showToast(
              'Applied ${off.promoCode} (${off.discountLabel}) to checkout!',
            );
          },
          onPublishOffer:
              ({
                required String title,
                required String businessName,
                required String category,
                required String city,
                required String discountLabel,
                required String promoCode,
                required String description,
              }) async {
                final created = await _apiClient.publishOffer(
                  title: title,
                  businessName: businessName,
                  category: category,
                  city: city,
                  discountLabel: discountLabel,
                  promoCode: promoCode,
                  description: description,
                );
                if (created.approvalStatus == 'approved') {
                  setState(() => _offers.insert(0, created));
                  _showToast('Published offer "${created.title}" live.');
                } else {
                  _showToast(
                    'Offer "${created.title}" submitted for Admin approval.',
                  );
                }
                return created;
              },
        );
      case MainTab.profile:
        return ProfileView(
          savingsPct: _headlineSavingsPct,
          profile: profile,
          bookings: _bookings,
          transactions: _savingsTransactions,
          onOpenSavings: () => _handleOpenService(ActiveServiceView.savings),
          onOpenOffers: () => _handleNavigateMainTab(MainTab.offers),
          onUpdateProfile: (fullName, email) async {
            final updated = await _apiClient.updateProfile(
              fullName: fullName,
              email: email,
            );
            setState(() => _profile = updated);
            _showToast('Profile saved to PostgreSQL');
          },
          onAddAddress: (label, addressLine, city, landmark) async {
            final added = await _apiClient.addSavedAddress(
              label: label,
              addressLine: addressLine,
              city: city,
              landmark: landmark,
            );
            setState(() => _profile!.savedAddresses.insert(0, added));
          },
          onAddBankAccount:
              (bankName, branchName, accountHolder, accountNumber) async {
                final added = await _apiClient.addBankAccount(
                  bankName: bankName,
                  branchName: branchName,
                  accountHolder: accountHolder,
                  accountNumber: accountNumber,
                );
                setState(() => _profile!.bankAccounts.insert(0, added));
              },
          onSignOut: () async {
            _socketService.disconnect();
            await _apiClient.clearSession();
            if (mounted) {
              setState(() {
                _authenticated = false;
                _profile = null;
                _bookings = [];
                _savingsTransactions = [];
                _activeService = ActiveServiceView.none;
              });
            }
          },
        );
    }
  }

  Widget _buildDesktopCompanionDeck() {
    final totalCartItems = _cart.fold<int>(0, (sum, i) => sum + i.quantity);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassCard(
          enableBlur: true,
          padding: const EdgeInsets.all(20),
          borderRadius: 24,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'GO dUDe Sri Lanka · Production Command Deck',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.slate900,
                          ),
                        ),
                        Text(
                          'PostgreSQL + PostGIS + Redis + Socket.IO Real-Time Telemetry',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.slate500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: 8),
                  Icon(Icons.explore, color: AppTheme.primaryBlue, size: 20),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _companionServiceBtn(
                      title: 'Foods',
                      sub: 'GoDude Eats',
                      icon: Icons.restaurant,
                      isActive: _activeService == ActiveServiceView.foods,
                      activeColor: AppTheme.foodGreen,
                      onTap: () => _handleOpenService(ActiveServiceView.foods),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _companionServiceBtn(
                      title: 'Pick & Drop',
                      sub: 'Rides & Parcels',
                      icon: Icons.navigation,
                      isActive: _activeService == ActiveServiceView.pickdrop,
                      activeColor: AppTheme.primaryBlue,
                      onTap: () =>
                          _handleOpenService(ActiveServiceView.pickdrop),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _companionServiceBtn(
                      title: '${_headlineSavingsPct.round()}% Savings',
                      sub: 'Bank & Charity',
                      icon: Icons.savings,
                      isActive: _activeService == ActiveServiceView.savings,
                      activeColor: AppTheme.savingsOrange,
                      onTap: () =>
                          _handleOpenService(ActiveServiceView.savings),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.slate50,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppTheme.slate200),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          const Icon(
                            Icons.shopping_bag,
                            size: 18,
                            color: AppTheme.foodGreen,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Shopping Cart ($totalCartItems items)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  'Active Voucher: ${_appliedOffer != null ? _appliedOffer!.promoCode : 'None'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: AppTheme.slate500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () =>
                          _handleOpenService(ActiveServiceView.foods),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.foodGreen,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: const Text(
                        'Open Cart',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [
                AppTheme.brandTeal,
                AppTheme.brandTealDark,
                AppTheme.brandDeepTeal,
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(24),
            boxShadow: const [
              BoxShadow(
                color: Color(0x25000000),
                blurRadius: 16,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const GoDudeBrandLogo(size: 'sm'),
                  Text(
                    'Account ${_profile?.accountId ?? ""}',
                    style: const TextStyle(
                      color: AppTheme.skyBlue,
                      fontSize: 11,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${_headlineSavingsPct.round()}% Savings Balance',
                            style: const TextStyle(
                              color: AppTheme.brandSoftMint,
                              fontSize: 10,
                            ),
                          ),
                          Text(
                            'LKR ${formatLKR(_savingsSummary.totalBalanceLKR)}',
                            style: const TextStyle(
                              color: AppTheme.brandSunshine,
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            '+LKR ${formatLKR(_savingsSummary.currentMonthSavedLKR)} this month',
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 9,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Social Donations',
                            style: TextStyle(
                              color: AppTheme.brandSoftMint,
                              fontSize: 10,
                            ),
                          ),
                          Text(
                            'LKR ${formatLKR(_savingsSummary.totalDonatedLKR)}',
                            style: const TextStyle(
                              color: Color(0xFF86EFAC),
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            '${_charities.length} Verified SL Charities',
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 9,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      'Active Bookings (${_activeBookings.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: () => _handleNavigateMainTab(MainTab.activity),
                    child: const Text(
                      'Manage All →',
                      style: TextStyle(
                        color: AppTheme.skyBlue,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ..._activeBookings.take(3).map((b) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.darkNavy.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              b.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              '${b.id} · ${b.status}',
                              style: const TextStyle(
                                color: Color(0xFFBDEBEF),
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        '${b.distanceKm.toStringAsFixed(1)} km',
                        style: const TextStyle(
                          color: AppTheme.skyBlue,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 12),
              const Divider(color: Colors.white12),
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(
                    _socketConnected ? Icons.wifi : Icons.wifi_off,
                    size: 14,
                    color: _socketConnected
                        ? const Color(0xFF4ADE80)
                        : AppTheme.foodYellow,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _loadError ??
                          (_socketConnected
                              ? 'WebSocket Real-Time Connected'
                              : 'Connecting Real-Time Stream...'),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _companionServiceBtn({
    required String title,
    required String sub,
    required IconData icon,
    required bool isActive,
    required Color activeColor,
    required VoidCallback onTap,
  }) {
    final isDark = AppTheme.isDark(context);
    return GlassPressScale(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppTheme.fastDuration,
        curve: AppTheme.smoothCurve,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isActive
                ? [
                    activeColor.withValues(alpha: 0.22),
                    activeColor.withValues(alpha: 0.10),
                  ]
                : isDark
                ? [
                    AppTheme.navySurface.withValues(alpha: 0.85),
                    AppTheme.darkNavy.withValues(alpha: 0.8),
                  ]
                : [
                    Colors.white.withValues(alpha: 0.94),
                    AppTheme.slate50.withValues(alpha: 0.88),
                  ],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isActive ? activeColor : AppTheme.subtleBorder(context),
            width: isActive ? 1.8 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: (isActive ? activeColor : Colors.black).withValues(
                alpha: isActive ? 0.16 : 0.04,
              ),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              icon,
              size: 18,
              color: isActive ? activeColor : AppTheme.secondaryText(context),
            ),
            const SizedBox(height: 6),
            Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: isActive ? activeColor : AppTheme.primaryText(context),
              ),
            ),
            Text(
              sub,
              style: TextStyle(
                fontSize: 9.5,
                color: AppTheme.mutedText(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _navLink(String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Text(
        label,
        style: const TextStyle(
          color: AppTheme.slate300,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
