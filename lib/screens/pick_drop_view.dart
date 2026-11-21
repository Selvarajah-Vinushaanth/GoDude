import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show Factory, TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart'
    show EagerGestureRecognizer, OneSequenceGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmap;
import 'package:shared_preferences/shared_preferences.dart';

import '../components/booking_confirmation_screen.dart';
import '../components/glass_ui.dart';
import '../components/visual_assets.dart';
import '../services/api_client.dart';
import '../services/location_service.dart';
import '../services/socket_service.dart';
import '../theme/app_theme.dart';
import '../types/godude.dart';
import '../utils/calculations.dart';

enum _RideLocationField { pickup, stop, drop }

class PickDropView extends StatefulWidget {
  final String initialMode; // 'p2p' | 'flexible'
  final bool initialIsParcel;
  final List<SriLankaLocation> locations;
  final SriLankaLocation currentLocation;
  final List<VehicleOption> vehicles;
  final ApiClient? apiClient;
  final SocketService? socketService;
  final LocationService? locationService;
  final ActivityBooking? activeRide;
  final CustomerProfile? profile;
  final ActivityBooking? initialRebookParcel;
  final List<ActivityBooking> recentBookings;
  final double savingsPct;
  final ValueChanged<bool>? onModalVisibilityChanged;
  final ValueChanged<ActivityBooking> onBookingCreated;
  final VoidCallback onBackHome;
  final VoidCallback onGoToActivity;

  const PickDropView({
    super.key,
    this.initialMode = 'p2p',
    this.initialIsParcel = false,
    required this.locations,
    required this.currentLocation,
    required this.vehicles,
    this.apiClient,
    this.socketService,
    this.locationService,
    this.activeRide,
    this.profile,
    this.initialRebookParcel,
    this.recentBookings = const [],
    this.savingsPct = 10.0,
    this.onModalVisibilityChanged,
    required this.onBookingCreated,
    required this.onBackHome,
    required this.onGoToActivity,
  });

  @override
  State<PickDropView> createState() => _PickDropViewState();
}

class _PickDropViewState extends State<PickDropView> {
  static const _recentPrefsKey = 'godude_recent_ride_locations_v1';

  late String _bookingMode; // 'p2p' | 'flexible'
  late bool _isParcel;
  late String _originId;
  late String _destinationId;
  late VehicleTypeId _selectedVehicleId;

  // Stage control for PickMe-style passenger ride flow:
  // true  => First screen: One way / Return trip location search & quick pickers (Screenshots 1, 3, 4)
  // false => Second screen: Map route, Vehicle types, Fare & Payment confirm (Screenshot 2 + Vehicles)
  bool _showLocationStep = true;
  bool _hasSelectedStopOrDrop = false;
  _RideLocationField _activeField = _RideLocationField.drop;

  // Return trip field semantics:
  // In Return trip: PICKUP (_originLoc) -> STOP (_stopLoc) -> DROP (_finalDropLoc, auto-populated from _originLoc!)
  String _tripType = 'one_way'; // 'one_way' | 'return'
  String _returnMode = 'wait_and_return'; // 'wait_and_return' | 'scheduled_return'
  DateTime? _returnScheduledAt;

  LatLngCoord? _gpsOriginOverride;
  LatLngCoord? _customDestPin;
  SriLankaLocation? _customOriginLocation;
  SriLankaLocation? _customDestLocation; // Drop (in One Way) or Stop (in Return Trip)
  SriLankaLocation? _customReturnDestLocation; // Explicit Drop override in Return Trip (null => mirrors Pickup!)
  bool _hasManualOriginOverride = false;
  bool _returnDropOverriddenByUser = false;
  final bool _mapPinSetsOrigin = false;
  int _pickupGeocodeSeq = 0;
  int _destGeocodeSeq = 0;
  int _returnDestGeocodeSeq = 0;

  // Inline search state for PickMe Stage 1
  final TextEditingController _pickupFieldController = TextEditingController();
  final TextEditingController _stopFieldController = TextEditingController();
  final TextEditingController _dropFieldController = TextEditingController();
  final FocusNode _pickupFocus = FocusNode();
  final FocusNode _stopFocus = FocusNode();
  final FocusNode _dropFocus = FocusNode();
  Timer? _inlineSearchDebounce;
  bool _isSearchingInline = false;
  List<SriLankaLocation> _inlineSuggestions = [];
  List<SriLankaLocation> _recentLocations = [];
  bool _showInlineResults = false;

  // Parcel controllers
  final TextEditingController _parcelNoteController = TextEditingController();
  final TextEditingController _senderNameController = TextEditingController();
  final TextEditingController _senderPhoneController = TextEditingController();
  final TextEditingController _pickupInstrController = TextEditingController();
  final TextEditingController _recipientNameController = TextEditingController();
  final TextEditingController _recipientPhoneController = TextEditingController();
  final TextEditingController _deliveryInstrController = TextEditingController();
  final TextEditingController _parcelDescController =
      TextEditingController(text: 'General Parcel Package');
  final TextEditingController _parcelWeightController =
      TextEditingController(text: '2.0');
  final TextEditingController _parcelCountController =
      TextEditingController(text: '1');
  final TextEditingController _parcelLengthController = TextEditingController();
  final TextEditingController _parcelWidthController = TextEditingController();
  final TextEditingController _parcelHeightController = TextEditingController();
  String _parcelCategory = 'Small Packages';
  bool _isFragile = false;
  Map<String, dynamic>? _parcelServerQuote;
  String? _receiptPickupOtp;
  String? _receiptDeliveryOtp;
  String _paymentMethod = 'Card (PayHere)';

  static const List<String> _parcelCategories = [
    'Documents',
    'Small Packages',
    'Electronics',
    'Clothing',
    'Food Packages',
    'Household Items',
    'Other Eligible Packages',
  ];

  RideEstimateResponse? _serverEstimate;
  List<NearbyDriver> _nearbyDrivers = [];
  bool _isEstimating = false;
  bool _isConfirmingPayment = false;
  bool _showBookingConfirmation = false;
  bool _lastModalOpenNotified = false;
  String? _errorMsg;
  ActivityBooking? _completedBookingReceipt;
  String? _activeBookingIdempotencyKey;

  // Real-time pickup GPS tracking state
  StreamSubscription<GpsFix>? _pickupStreamSub;
  bool _isDetectingPickupGps = false;
  GpsFixStatus _pickupGpsStatus = GpsFixStatus.ok;
  String? _pickupGpsNotice;
  GpsFix? _lastGeocodedPickupFix;

  void _syncModalVisibility() {
    final open = _showBookingConfirmation || _completedBookingReceipt != null;
    if (_lastModalOpenNotified != open) {
      _lastModalOpenNotified = open;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onModalVisibilityChanged?.call(open);
      });
    }
  }

  bool get _isAutomatedTest =>
      WidgetsBinding.instance.runtimeType.toString().contains('AutomatedTest');

  bool get _useDesktopStaticMap =>
      !_isAutomatedTest &&
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);

  @override
  void initState() {
    super.initState();
    _bookingMode = widget.initialMode;
    _isParcel = widget.initialIsParcel;
    _originId = widget.currentLocation.id;
    _destinationId = widget.locations
        .firstWhere((l) => l.id != widget.currentLocation.id,
            orElse: () => widget.locations.last)
        .id;
    _selectedVehicleId = VehicleTypeId.bike;
    _senderNameController.text = widget.profile?.fullName ?? '';
    _senderPhoneController.text = widget.profile?.phone ?? '';

    // Show PickMe Location Selector as Screen 1 for Passenger Rides unless active ride / parcel / flexible
    _showLocationStep =
        !_isParcel && _bookingMode == 'p2p' && widget.activeRide == null;

    _syncPickupTextFromOrigin();

    final rebook = widget.initialRebookParcel;
    if (rebook != null && rebook.parcelDetails != null) {
      final pd = rebook.parcelDetails!;
      _isParcel = true;
      _bookingMode = 'p2p';
      _showLocationStep = false;
      _senderNameController.text = pd['senderName'] as String? ?? '';
      _senderPhoneController.text = pd['senderPhone'] as String? ?? '';
      _pickupInstrController.text = pd['pickupInstructions'] as String? ?? '';
      _recipientNameController.text = pd['recipientName'] as String? ?? '';
      _recipientPhoneController.text = pd['recipientPhone'] as String? ?? '';
      _deliveryInstrController.text = pd['deliveryInstructions'] as String? ?? '';
      _parcelCategory = pd['parcelCategory'] as String? ?? 'Small Packages';
      _parcelDescController.text = pd['parcelDescription'] as String? ?? 'Parcel';
      _parcelCountController.text = '${pd['parcelCount'] ?? 1}';
      _parcelWeightController.text = '${pd['weightKg'] ?? 2.0}';
      _isFragile = pd['isFragile'] as bool? ?? false;
    }

    unawaited(_loadRecentLocations());
    unawaited(_autoDetectInitialGpsPickup());
    unawaited(_startPickupLiveStream());
    _refreshEstimateAndNearby();
  }

  @override
  void dispose() {
    unawaited(_pickupStreamSub?.cancel());
    _inlineSearchDebounce?.cancel();
    _pickupFieldController.dispose();
    _stopFieldController.dispose();
    _dropFieldController.dispose();
    _pickupFocus.dispose();
    _stopFocus.dispose();
    _dropFocus.dispose();
    _parcelNoteController.dispose();
    _senderNameController.dispose();
    _senderPhoneController.dispose();
    _pickupInstrController.dispose();
    _recipientNameController.dispose();
    _recipientPhoneController.dispose();
    _deliveryInstrController.dispose();
    _parcelDescController.dispose();
    _parcelWeightController.dispose();
    _parcelCountController.dispose();
    _parcelLengthController.dispose();
    _parcelWidthController.dispose();
    _parcelHeightController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant PickDropView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldLoc = oldWidget.currentLocation;
    final newLoc = widget.currentLocation;
    final locationChanged = oldLoc.id != newLoc.id ||
        (oldLoc.lat - newLoc.lat).abs() > 0.0001 ||
        (oldLoc.lng - newLoc.lng).abs() > 0.0001;
    if (locationChanged && !_hasManualOriginOverride) {
      setState(() {
        _originId = newLoc.id;
        // Never overwrite an explicitly selected drop-off/stop location when background GPS updates pickup!
        final hasExplicitDrop = _hasSelectedStopOrDrop ||
            _customDestLocation != null ||
            _customDestPin != null;
        if (!hasExplicitDrop &&
            _destinationId == _originId &&
            widget.locations.length > 1) {
          _destinationId = widget.locations
              .firstWhere((l) => l.id != _originId,
                  orElse: () => widget.locations.last)
              .id;
        }
        _syncPickupTextFromOrigin();
      });
      unawaited(_refreshEstimateAndNearby());
    }
  }

  void _syncPickupTextFromOrigin() {
    final loc = _originLoc;
    _pickupFieldController.text = loc.name;
    if (_isReturnTrip && !_returnDropOverriddenByUser) {
      _dropFieldController.text = loc.name;
    }
  }

  Future<void> _startPickupLiveStream() async {
    final locSvc = widget.locationService;
    if (locSvc == null) return;
    await _pickupStreamSub?.cancel();
    _pickupStreamSub = await locSvc.subscribeLiveFixes(
      distanceFilterMeters: 25,
      onStatusIssue: (status) {
        if (mounted && status != GpsFixStatus.pluginUnavailable) {
          setState(() => _pickupGpsStatus = status);
        }
      },
      onFix: (fix) {
        if (!mounted || _hasManualOriginOverride) return;
        const minLat = 5.8, maxLat = 9.95, minLng = 79.4, maxLng = 82.1;
        if (fix.lat < minLat ||
            fix.lat > maxLat ||
            fix.lng < minLng ||
            fix.lng > maxLng) {
          return;
        }
        if (fix.accuracyM > 2500) return;

        // Avoid redundant geocodes when moving within 80m of last geocoded point
        if (_lastGeocodedPickupFix != null &&
            (_lastGeocodedPickupFix!.lat - fix.lat).abs() < 0.0007 &&
            (_lastGeocodedPickupFix!.lng - fix.lng).abs() < 0.0007) {
          return;
        }
        _lastGeocodedPickupFix = fix;

        setState(() {
          _pickupGpsStatus = GpsFixStatus.ok;
          _pickupGpsNotice = null;
          _gpsOriginOverride = fix.toCoord();
          _customOriginLocation = null;
          _syncPickupTextFromOrigin();
        });
        unawaited(_resolveGpsOrPinAddress(fix.lat, fix.lng, isPickup: true));
        unawaited(_refreshEstimateAndNearby());
      },
    );
  }

  Future<void> _autoDetectInitialGpsPickup({bool forceManualReset = false}) async {
    final locSvc = widget.locationService;
    if (locSvc == null) return;
    if (_hasManualOriginOverride && !forceManualReset) return;

    if (mounted) {
      setState(() {
        if (forceManualReset) _hasManualOriginOverride = false;
        _isDetectingPickupGps = true;
      });
    }

    final res = await locSvc.getCurrentFixDetailed();
    if (!mounted) return;

    setState(() {
      _isDetectingPickupGps = false;
      _pickupGpsStatus = res.status;
    });

    if (!res.isOk || res.fix == null) {
      if (mounted) {
        setState(() {
          if (res.status == GpsFixStatus.permissionDenied ||
              res.status == GpsFixStatus.permissionDeniedForever) {
            _pickupGpsNotice =
                'Location permission denied. Search and enter your pickup location above or enable GPS.';
          } else if (res.status == GpsFixStatus.serviceDisabled) {
            _pickupGpsNotice =
                'Device GPS is off. Turn on Location Services or enter your pickup address manually.';
          } else if (forceManualReset) {
            _pickupGpsNotice =
                res.errorMessage ?? 'Unable to lock GPS. Enter pickup manually.';
          }
        });
      }
      if (forceManualReset) {
        if (res.status == GpsFixStatus.permissionDeniedForever) {
          unawaited(locSvc.openAppSettings());
        } else if (res.status == GpsFixStatus.serviceDisabled) {
          unawaited(locSvc.openLocationSettings());
        }
      }
      return;
    }

    if (_hasManualOriginOverride && !forceManualReset) return;
    final fix = res.fix!;
    if (!forceManualReset && fix.accuracyM > 2500) return;

    const minLat = 5.8, maxLat = 9.95, minLng = 79.4, maxLng = 82.1;
    if (fix.lat < minLat ||
        fix.lat > maxLat ||
        fix.lng < minLng ||
        fix.lng > maxLng) {
      return;
    }

    _lastGeocodedPickupFix = fix;
    setState(() {
      _pickupGpsStatus = GpsFixStatus.ok;
      _pickupGpsNotice = null;
      _errorMsg = null;
      _gpsOriginOverride = fix.toCoord();
      _customOriginLocation = null;
      _syncPickupTextFromOrigin();
    });
    await _resolveGpsOrPinAddress(fix.lat, fix.lng, isPickup: true);
    if (mounted) {
      unawaited(_refreshEstimateAndNearby());
    }
    if (forceManualReset && _pickupStreamSub == null) {
      unawaited(_startPickupLiveStream());
    }
  }

  Future<void> _loadRecentLocations() async {
    final collected = <SriLankaLocation>[];
    final seenNames = <String>{};

    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList = prefs.getStringList(_recentPrefsKey) ?? [];
      for (final raw in rawList) {
        try {
          final loc = SriLankaLocation.fromJson(
            Map<String, dynamic>.from(jsonDecode(raw) as Map),
          );
          if (seenNames.add(loc.name.toLowerCase())) {
            collected.add(loc);
          }
        } catch (_) {}
      }
    } catch (_) {}

    for (final b in widget.recentBookings) {
      if (b.destLat != null &&
          b.destLng != null &&
          b.destinationAddress.isNotEmpty &&
          b.destinationAddress != 'Flexible Open Destination') {
        final name = b.destinationAddress.split(',').first.trim();
        if (seenNames.add(name.toLowerCase())) {
          collected.add(
            SriLankaLocation(
              id: 'hist-${b.id}',
              name: name,
              area: b.destinationAddress,
              city: _originLoc.city,
              address: b.destinationAddress,
              lat: b.destLat!,
              lng: b.destLng!,
            ),
          );
        }
      }
    }

    if (mounted && collected.isNotEmpty) {
      setState(() {
        _recentLocations = collected.take(6).toList();
      });
    }
  }

  Future<void> _saveRecentLocation(SriLankaLocation loc) async {
    if (loc.id == 'gps-current' || loc.name.trim().isEmpty) return;
    setState(() {
      _recentLocations.removeWhere(
        (existing) => existing.name.toLowerCase() == loc.name.toLowerCase(),
      );
      _recentLocations.insert(0, loc);
      if (_recentLocations.length > 6) {
        _recentLocations = _recentLocations.sublist(0, 6);
      }
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _recentPrefsKey,
        _recentLocations.map((l) => jsonEncode(l.toJson())).toList(),
      );
    } catch (_) {}
  }

  SriLankaLocation get _originLoc {
    if (_customOriginLocation != null) {
      return _customOriginLocation!;
    }
    if (_gpsOriginOverride != null) {
      final base = widget.currentLocation.id == _originId
          ? widget.currentLocation
          : widget.locations.firstWhere(
              (l) => l.id == _originId,
              orElse: () => widget.currentLocation,
            );
      return SriLankaLocation(
        id: 'gps-current',
        name: 'Current GPS Location',
        area: base.area,
        city: base.city,
        address:
            'GPS (${_gpsOriginOverride!.lat.toStringAsFixed(5)}, ${_gpsOriginOverride!.lng.toStringAsFixed(5)})',
        lat: _gpsOriginOverride!.lat,
        lng: _gpsOriginOverride!.lng,
      );
    }
    if (_originId == widget.currentLocation.id) {
      return widget.currentLocation;
    }
    return widget.locations.firstWhere(
      (l) => l.id == _originId,
      orElse: () => widget.currentLocation,
    );
  }

  // Stop (in Return trip) or Drop (in One way)
  SriLankaLocation get _destLoc {
    if (_customDestLocation != null) {
      return _customDestLocation!;
    }
    if (_customDestPin != null) {
      return SriLankaLocation(
        id: 'map-pin-dest',
        name: _isReturnTrip ? 'Pinned Stop' : 'Pinned Dropoff',
        area: _originLoc.city,
        city: _originLoc.city,
        address:
            'Pinned (${_customDestPin!.lat.toStringAsFixed(5)}, ${_customDestPin!.lng.toStringAsFixed(5)})',
        lat: _customDestPin!.lat,
        lng: _customDestPin!.lng,
      );
    }
    return widget.locations.firstWhere(
      (l) => l.id == _destinationId,
      orElse: () => widget.locations.last,
    );
  }

  bool get _isReturnTrip =>
      _bookingMode == 'p2p' && !_isParcel && _tripType == 'return';

  // Return Leg 2 starts at the Stop location
  SriLankaLocation get _returnOriginLoc => _destLoc;

  // Return Leg 2 ends at Drop (auto-populated with original Pickup location unless explicitly overridden)
  SriLankaLocation get _returnDestLoc =>
      _customReturnDestLocation ?? _originLoc;

  RouteMetricsResult get _outboundRouteMetrics =>
      calculateRouteMetrics(_originLoc, _destLoc);

  RouteMetricsResult get _returnRouteMetrics =>
      calculateRouteMetrics(_returnOriginLoc, _returnDestLoc);

  double get _effectiveOutboundDistanceKm {
    if (_serverEstimate != null && _serverEstimate!.outboundDistanceKm > 0) {
      return _serverEstimate!.outboundDistanceKm;
    }
    return _outboundRouteMetrics.distanceKm;
  }

  double get _effectiveReturnDistanceKm {
    if (!_isReturnTrip) return 0;
    if (_serverEstimate != null && _serverEstimate!.returnDistanceKm > 0) {
      return _serverEstimate!.returnDistanceKm;
    }
    return _returnRouteMetrics.distanceKm;
  }

  PointToPointFareResult _calculateFallbackVehicleFare(VehicleOption vehicle) {
    if (_isReturnTrip) {
      final outLeg = calculatePointToPointFare(
        vehicle,
        _outboundRouteMetrics.distanceKm,
        false,
        widget.savingsPct,
      );
      final retLeg = calculatePointToPointFare(
        vehicle,
        _returnRouteMetrics.distanceKm,
        false,
        widget.savingsPct,
      );
      // Waiting charges start at LKR 0 until the driver manually starts the waiting timer at the Stop
      final totalFare = outLeg.totalFareLKR + retLeg.totalFareLKR;
      final savings = calculateSavingsAllocation(
        totalFare,
        savingsPct: widget.savingsPct,
      );
      return PointToPointFareResult(
        baseFareLKR: outLeg.baseFareLKR + retLeg.baseFareLKR,
        distanceChargeLKR: outLeg.distanceChargeLKR + retLeg.distanceChargeLKR,
        parcelHandlingFeeLKR: 0,
        totalFareLKR: totalFare,
        savingsAllocationLKR: savings.savingsCreditLKR,
      );
    }
    return calculatePointToPointFare(
      vehicle,
      _routeMetrics.distanceKm,
      _isParcel,
      widget.savingsPct,
    );
  }

  int get _effectiveOutboundLegFareLKR {
    final match = _serverEstimate?.estimates
        .where((e) => e.vehicleType == _selectedVehicleId)
        .firstOrNull;
    if (match != null && match.outboundFareLKR > 0) {
      return match.outboundFareLKR;
    }
    return calculatePointToPointFare(
      _selectedVehicle,
      _effectiveOutboundDistanceKm,
      false,
    ).totalFareLKR;
  }

  int get _effectiveReturnLegFareLKR {
    if (!_isReturnTrip) return 0;
    final match = _serverEstimate?.estimates
        .where((e) => e.vehicleType == _selectedVehicleId)
        .firstOrNull;
    if (match != null && match.returnFareLKR > 0) {
      return match.returnFareLKR;
    }
    return calculatePointToPointFare(
      _selectedVehicle,
      _effectiveReturnDistanceKm,
      false,
    ).totalFareLKR;
  }

  VehicleOption get _selectedVehicle => widget.vehicles.firstWhere(
        (v) => v.id == _selectedVehicleId,
        orElse: () => widget.vehicles.first,
      );

  RouteMetricsResult get _routeMetrics {
    if (_serverEstimate != null) {
      return RouteMetricsResult(
        distanceKm: _serverEstimate!.distanceKm,
        estimatedMinutes: _serverEstimate!.estimatedMinutes,
      );
    }
    if (_isReturnTrip) {
      final outM = _outboundRouteMetrics;
      final retM = _returnRouteMetrics;
      return RouteMetricsResult(
        distanceKm: double.parse(
          (outM.distanceKm + retM.distanceKm).toStringAsFixed(2),
        ),
        estimatedMinutes: outM.estimatedMinutes + retM.estimatedMinutes,
      );
    }
    return calculateRouteMetrics(_originLoc, _destLoc);
  }

  Map<String, dynamic>? _parcelEstForVehicle(VehicleTypeId id) {
    final list = _parcelServerQuote?['estimates'] as List<dynamic>?;
    if (list == null) return null;
    for (final raw in list) {
      if (raw is Map && raw['vehicleType'] == id.name) {
        return Map<String, dynamic>.from(raw);
      }
    }
    return null;
  }

  PointToPointFareResult get _p2pFare {
    if (_isParcel && _parcelServerQuote != null) {
      final pEst = _parcelEstForVehicle(_selectedVehicleId);
      if (pEst != null) {
        final handling = (pEst['parcelHandlingFeeLKR'] as num?)?.toInt() ?? 0;
        final extra = ((pEst['weightSurchargeLKR'] as num?)?.toInt() ?? 0) +
            ((pEst['fragileSurchargeLKR'] as num?)?.toInt() ?? 0) +
            ((pEst['extraParcelFeeLKR'] as num?)?.toInt() ?? 0);
        return PointToPointFareResult(
          baseFareLKR: (pEst['baseFareLKR'] as num?)?.toInt() ?? 0,
          distanceChargeLKR: (pEst['distanceChargeLKR'] as num?)?.toInt() ?? 0,
          parcelHandlingFeeLKR: handling + extra,
          totalFareLKR: (pEst['totalFareLKR'] as num?)?.toInt() ?? 0,
          savingsAllocationLKR: (pEst['savingsCreditLKR'] as num?)?.toInt() ?? 0,
        );
      }
    }
    final match = _serverEstimate?.estimates
        .where((e) => e.vehicleType == _selectedVehicleId)
        .toList();
    if (match != null && match.isNotEmpty) {
      final e = match.first;
      return PointToPointFareResult(
        baseFareLKR: e.baseFareLKR,
        distanceChargeLKR: e.distanceChargeLKR,
        parcelHandlingFeeLKR: e.parcelHandlingFeeLKR,
        totalFareLKR: e.totalFareLKR,
        savingsAllocationLKR: e.savingsAllocationLKR,
      );
    }
    return _calculateFallbackVehicleFare(_selectedVehicle);
  }

  Future<void> _pickReturnDateTime() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _returnScheduledAt ?? now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 30)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(
        _returnScheduledAt ?? now.add(const Duration(hours: 2)),
      ),
    );
    if (time == null || !mounted) return;
    setState(() {
      _returnMode = 'scheduled_return';
      _returnScheduledAt = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
    unawaited(_refreshEstimateAndNearby());
  }

  Future<void> _useCurrentGps() async {
    await _autoDetectInitialGpsPickup(forceManualReset: true);
    if (_pickupGpsNotice != null && mounted) {
      setState(() => _errorMsg = _pickupGpsNotice);
    }
  }

  Future<void> _resolveGpsOrPinAddress(
    double lat,
    double lng, {
    required bool isPickup,
    bool isReturnDrop = false,
  }) async {
    final api = widget.apiClient;
    if (api == null) return;
    final int seq = isReturnDrop
        ? ++_returnDestGeocodeSeq
        : (isPickup ? ++_pickupGeocodeSeq : ++_destGeocodeSeq);
    try {
      final resolvedRaw = await api.reverseGeocode(lat, lng);
      if (!mounted) return;
      // Guard against stale out-of-order async reverse-geocode responses overwriting a newer selection!
      final isStillLatest = isReturnDrop
          ? seq == _returnDestGeocodeSeq
          : (isPickup ? seq == _pickupGeocodeSeq : seq == _destGeocodeSeq);
      if (!isStillLatest) return;

      // Always preserve the exact tapped/pinned coordinates so reverse geocoding never jumps the marker!
      final pinnedResolved = SriLankaLocation(
        id: 'pin-${lat.toStringAsFixed(5)}-${lng.toStringAsFixed(5)}',
        name: resolvedRaw.name,
        area: resolvedRaw.area,
        city: resolvedRaw.city,
        address: resolvedRaw.address,
        lat: lat,
        lng: lng,
      );

      setState(() {
        if (isReturnDrop) {
          _customReturnDestLocation = pinnedResolved;
          _returnDropOverriddenByUser = true;
          _dropFieldController.text = pinnedResolved.name;
        } else if (isPickup) {
          _customOriginLocation = pinnedResolved;
          _syncPickupTextFromOrigin();
        } else {
          _customDestPin = LatLngCoord(lat: lat, lng: lng);
          _customDestLocation = pinnedResolved;
          _hasSelectedStopOrDrop = true;
          if (_isReturnTrip) {
            _stopFieldController.text = pinnedResolved.name;
          } else {
            _dropFieldController.text = pinnedResolved.name;
          }
        }
      });
    } catch (_) {}
  }

  void _onSwitchTripType(String nextType) {
    if (_tripType == nextType) return;
    setState(() {
      _tripType = nextType;
      _showInlineResults = false;
      _inlineSuggestions = [];
      if (nextType == 'return') {
        // Auto-populate Drop with original Pickup location; focus Stop!
        _customReturnDestLocation = null;
        _returnDropOverriddenByUser = false;
        _dropFieldController.text = _originLoc.name;
        _stopFieldController.text =
            _hasSelectedStopOrDrop ? _destLoc.name : '';
        _activeField = _RideLocationField.stop;
        if (_showLocationStep) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _stopFocus.requestFocus();
          });
        }
      } else {
        _customReturnDestLocation = null;
        _returnDropOverriddenByUser = false;
        _dropFieldController.text =
            _hasSelectedStopOrDrop ? _destLoc.name : '';
        _activeField = _RideLocationField.drop;
        if (_showLocationStep) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _dropFocus.requestFocus();
          });
        }
      }
    });
    unawaited(_refreshEstimateAndNearby());
  }

  void _onInlineQueryChanged(_RideLocationField field, String raw) {
    _inlineSearchDebounce?.cancel();
    _activeField = field;
    final q = raw.trim();
    if (q.isEmpty) {
      setState(() {
        _inlineSuggestions = [];
        _isSearchingInline = false;
        _showInlineResults = false;
      });
      return;
    }

    final lower = q.toLowerCase();
    final localMatches = widget.locations.where((l) {
      return l.name.toLowerCase().contains(lower) ||
          l.area.toLowerCase().contains(lower) ||
          l.city.toLowerCase().contains(lower) ||
          l.address.toLowerCase().contains(lower);
    }).toList();

    setState(() {
      _inlineSuggestions = localMatches;
      _isSearchingInline = widget.apiClient != null;
      _showInlineResults = true;
    });

    if (widget.apiClient != null) {
      _inlineSearchDebounce = Timer(const Duration(milliseconds: 220), () async {
        try {
          final remote = await widget.apiClient!.searchLocations(q);
          if (!mounted) return;
          final seenIds = <String>{};
          final merged = <SriLankaLocation>[];
          for (final item in [...remote, ...localMatches]) {
            if (seenIds.add(item.id)) merged.add(item);
          }
          setState(() {
            _inlineSuggestions = merged;
            _isSearchingInline = false;
          });
        } catch (_) {
          if (mounted) setState(() => _isSearchingInline = false);
        }
      });
    }
  }

  Future<void> _applySelectedLocation(
    SriLankaLocation picked, {
    required _RideLocationField field,
    bool autoAdvanceToMap = true,
  }) async {
    unawaited(_saveRecentLocation(picked));
    // Only bind to a catalog hub ID if BOTH the ID AND coordinates match;
    // otherwise keep the user's exact coordinates in _customOriginLocation / _customDestLocation
    // so pinned points near a catalog hub never jump/snap away.
    SriLankaLocation? catalogMatch;
    for (final l in widget.locations) {
      if (l.id == picked.id) {
        catalogMatch = l;
        break;
      }
    }
    final matchesExactCatalogCoords = catalogMatch != null &&
        (catalogMatch.lat - picked.lat).abs() < 0.00015 &&
        (catalogMatch.lng - picked.lng).abs() < 0.00015;

    setState(() {
      _showInlineResults = false;
      _inlineSuggestions = [];

      if (field == _RideLocationField.pickup) {
        _pickupGeocodeSeq++; // Cancel any in-flight pickup reverse-geocode
        _hasManualOriginOverride = true;
        _gpsOriginOverride = null;
        if (matchesExactCatalogCoords) {
          _originId = picked.id;
          _customOriginLocation = null;
        } else {
          _customOriginLocation = picked;
        }
        _syncPickupTextFromOrigin();
        // If user just updated pickup during Return trip and Stop isn't set yet, move focus to Stop
        if (_isReturnTrip && !_hasSelectedStopOrDrop) {
          _activeField = _RideLocationField.stop;
        }
      } else if (field == _RideLocationField.stop ||
          (field == _RideLocationField.drop && !_isReturnTrip)) {
        _destGeocodeSeq++; // Cancel any in-flight drop-off reverse-geocode so it cannot overwrite this choice!
        _customDestPin = null;
        if (matchesExactCatalogCoords) {
          _destinationId = picked.id;
          _customDestLocation = null;
        } else {
          _customDestLocation = picked;
        }
        _hasSelectedStopOrDrop = true;
        if (_isReturnTrip) {
          _stopFieldController.text = picked.name;
        } else {
          _dropFieldController.text = picked.name;
        }
        if (autoAdvanceToMap) {
          _showLocationStep = false;
        }
      } else {
        // Explicit Drop override in Return trip
        _returnDestGeocodeSeq++; // Cancel any in-flight return-drop reverse-geocode
        _customReturnDestLocation = picked;
        _returnDropOverriddenByUser = true;
        _dropFieldController.text = picked.name;
        if (autoAdvanceToMap && _hasSelectedStopOrDrop) {
          _showLocationStep = false;
        }
      }
    });

    await _refreshEstimateAndNearby();
  }

  Future<SriLankaLocation> _resolveSavedAddressToLocation(
    SavedAddress sa,
  ) async {
    if (sa.lat != null && sa.lng != null) {
      return SriLankaLocation(
        id: 'saved-${sa.id}',
        name: '${sa.label} · ${sa.addressLine}',
        area: sa.city,
        city: sa.city,
        address: '${sa.addressLine}, ${sa.city}',
        lat: sa.lat!,
        lng: sa.lng!,
      );
    }
    if (widget.apiClient != null) {
      try {
        final found = await widget.apiClient!.searchLocations(
          '${sa.addressLine}, ${sa.city}',
        );
        if (found.isNotEmpty) {
          final first = found.first;
          return SriLankaLocation(
            id: 'saved-${sa.id}',
            name: '${sa.label} · ${sa.addressLine}',
            area: first.area,
            city: first.city,
            address: '${sa.addressLine}, ${sa.city}',
            lat: first.lat,
            lng: first.lng,
          );
        }
      } catch (_) {}
    }
    return SriLankaLocation(
      id: 'saved-${sa.id}',
      name: '${sa.label} · ${sa.addressLine}',
      area: sa.city,
      city: sa.city,
      address: '${sa.addressLine}, ${sa.city}',
      lat: _originLoc.lat,
      lng: _originLoc.lng,
    );
  }

  Future<void> _handleHomeOrWorkTap(String label) async {
    final existing = (widget.profile?.savedAddresses ?? [])
        .where((a) => a.label.toLowerCase() == label.toLowerCase())
        .firstOrNull;
    if (existing != null) {
      final loc = await _resolveSavedAddressToLocation(existing);
      final target = _isReturnTrip && _activeField == _RideLocationField.drop
          ? _RideLocationField.drop
          : (_isReturnTrip
              ? (_activeField == _RideLocationField.pickup
                  ? _RideLocationField.pickup
                  : _RideLocationField.stop)
              : _activeField);
      await _applySelectedLocation(loc, field: target);
      return;
    }

    // Open Add Home / Add Work quick search modal
    final searchCtrl = TextEditingController();
    List<SriLankaLocation> matches = [];
    bool busy = false;
    if (!mounted) return;
    final selected = await showModalBottomSheet<SriLankaLocation>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          Future<void> runSearch(String raw) async {
            final q = raw.trim();
            if (q.isEmpty) {
              setModalState(() => matches = []);
              return;
            }
            setModalState(() => busy = true);
            try {
              final res = widget.apiClient != null
                  ? await widget.apiClient!.searchLocations(q)
                  : widget.locations
                      .where((l) =>
                          l.name.toLowerCase().contains(q.toLowerCase()) ||
                          l.city.toLowerCase().contains(q.toLowerCase()))
                      .toList();
              if (ctx.mounted) {
                setModalState(() {
                  matches = res;
                  busy = false;
                });
              }
            } catch (_) {
              if (ctx.mounted) setModalState(() => busy = false);
            }
          }

          return Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 16,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: SizedBox(
              height: 380,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Set $label Address',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.primaryText(ctx),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: searchCtrl,
                    autofocus: true,
                    onChanged: runSearch,
                    decoration: InputDecoration(
                      hintText: 'Search your $label location...',
                      prefixIcon: const Icon(Icons.search_rounded),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (busy)
                    const Center(child: CircularProgressIndicator())
                  else
                    Expanded(
                      child: ListView.separated(
                        itemCount: matches.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final m = matches[i];
                          return ListTile(
                            dense: true,
                            leading: Icon(
                              label == 'Home' ? Icons.home : Icons.work,
                              color: AppTheme.primaryBlue,
                            ),
                            title: Text(m.name,
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 13)),
                            subtitle: Text('${m.address} · ${m.city}',
                                style: const TextStyle(fontSize: 11)),
                            onTap: () => Navigator.of(ctx).pop(m),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
    searchCtrl.dispose();
    if (selected != null && widget.apiClient != null) {
      try {
        final saved = await widget.apiClient!.addSavedAddress(
          label: label,
          addressLine: selected.name,
          city: selected.city,
          landmark: selected.area,
          lat: selected.lat,
          lng: selected.lng,
        );
        widget.profile?.savedAddresses.insert(0, saved);
      } catch (_) {}
      final target = _isReturnTrip
          ? _RideLocationField.stop
          : (_activeField == _RideLocationField.pickup
              ? _RideLocationField.pickup
              : _RideLocationField.drop);
      await _applySelectedLocation(selected, field: target);
    }
  }

  Future<void> _openSavedAddressesPicker() async {
    final list = widget.profile?.savedAddresses ?? [];
    if (!mounted) return;
    final pickedSa = await showModalBottomSheet<SavedAddress>(
      context: context,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Saved Addresses',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.primaryText(ctx),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  'No saved addresses yet. Use Add Home or Add Work below to save your frequent places.',
                  style: TextStyle(fontSize: 12, color: AppTheme.slate500),
                ),
              )
            else
              ...list.map(
                (sa) => ListTile(
                  leading: Icon(
                    sa.label == 'Home'
                        ? Icons.home_outlined
                        : sa.label == 'Work'
                            ? Icons.work_outline
                            : Icons.favorite_border,
                    color: AppTheme.primaryBlue,
                  ),
                  title: Text(sa.label,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: Text('${sa.addressLine}, ${sa.city}',
                      style: const TextStyle(fontSize: 11)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(ctx).pop(sa),
                ),
              ),
          ],
        ),
      ),
    );
    if (pickedSa != null) {
      final loc = await _resolveSavedAddressToLocation(pickedSa);
      final target = _isReturnTrip && _activeField == _RideLocationField.drop
          ? _RideLocationField.drop
          : (_isReturnTrip && _activeField != _RideLocationField.pickup
              ? _RideLocationField.stop
              : _activeField);
      await _applySelectedLocation(loc, field: target);
    }
  }

  /// PickMe Screenshot 2-inspired full interactive Google Map location picker
  Future<void> _openSetLocationOnMapPicker({
    _RideLocationField? initialField,
  }) async {
    _RideLocationField targetField = initialField ??
        (_isReturnTrip
            ? (_activeField == _RideLocationField.pickup
                ? _RideLocationField.pickup
                : _activeField == _RideLocationField.drop
                    ? _RideLocationField.drop
                    : _RideLocationField.stop)
            : _activeField);

    SriLankaLocation currentSeed() {
      return switch (targetField) {
        _RideLocationField.pickup => _originLoc,
        _RideLocationField.stop => _hasSelectedStopOrDrop ? _destLoc : _originLoc,
        _RideLocationField.drop => _isReturnTrip
            ? _returnDestLoc
            : (_hasSelectedStopOrDrop ? _destLoc : _originLoc),
      };
    }

    var pinCoord = LatLngCoord(
      lat: currentSeed().lat,
      lng: currentSeed().lng,
    );
    var resolvedPlace = currentSeed();
    bool resolving = false;
    bool isDraggingMap = false;
    bool skipNextCameraIdle = false;
    int modalGeocodeSeq = 0;
    Timer? geocodeDebounce;
    gmap.GoogleMapController? modalMapCtrl;

    if (!mounted) return;
    final confirmed = await showModalBottomSheet<
        ({SriLankaLocation location, _RideLocationField field})>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      useSafeArea: true,
      backgroundColor: AppTheme.cardSurface(context),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            void updatePin(double lat, double lng) {
              final seq = ++modalGeocodeSeq;
              setModalState(() {
                pinCoord = LatLngCoord(lat: lat, lng: lng);
                isDraggingMap = false;
                resolving = widget.apiClient != null;
              });
              geocodeDebounce?.cancel();
              if (widget.apiClient != null) {
                geocodeDebounce =
                    Timer(const Duration(milliseconds: 280), () async {
                  try {
                    final geo =
                        await widget.apiClient!.reverseGeocode(lat, lng);
                    if (ctx.mounted && seq == modalGeocodeSeq) {
                      setModalState(() {
                        // Lock coordinates to exact pinCoord so marker & address never jump
                        resolvedPlace = SriLankaLocation(
                          id: 'pin-${lat.toStringAsFixed(5)}-${lng.toStringAsFixed(5)}',
                          name: geo.name,
                          area: geo.area,
                          city: geo.city,
                          address: geo.address,
                          lat: lat,
                          lng: lng,
                        );
                        resolving = false;
                      });
                    }
                  } catch (_) {
                    if (ctx.mounted && seq == modalGeocodeSeq) {
                      setModalState(() {
                        resolvedPlace = SriLankaLocation(
                          id: 'pin-${lat.toStringAsFixed(5)}-${lng.toStringAsFixed(5)}',
                          name:
                              'Pinned (${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)})',
                          area: _originLoc.area,
                          city: _originLoc.city,
                          address:
                              'GPS (${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)})',
                          lat: lat,
                          lng: lng,
                        );
                        resolving = false;
                      });
                    }
                  }
                });
              } else {
                resolvedPlace = SriLankaLocation(
                  id: 'pin-${lat.toStringAsFixed(5)}-${lng.toStringAsFixed(5)}',
                  name:
                      'Pinned (${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)})',
                  area: _originLoc.area,
                  city: _originLoc.city,
                  address:
                      'GPS (${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)})',
                  lat: lat,
                  lng: lng,
                );
              }
            }

            final pillText = switch (targetField) {
              _RideLocationField.pickup => 'Meet your driver here',
              _RideLocationField.stop => 'Set Stop location here',
              _RideLocationField.drop => 'Set Drop location here',
            };

            return SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.88,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Stack(
                      children: [
                        if (_isAutomatedTest || _useDesktopStaticMap)
                          Positioned.fill(
                            child: LiveRouteMap(
                              height: double.infinity,
                              borderRadius: 0,
                              showOverlays: false,
                              origin: SriLankaLocation(
                                id: 'map-picker-origin',
                                name: resolvedPlace.name,
                                area: resolvedPlace.area,
                                city: resolvedPlace.city,
                                address: resolvedPlace.address,
                                lat: pinCoord.lat,
                                lng: pinCoord.lng,
                              ),
                              vehicleType: _selectedVehicleId,
                              distanceKm: 0,
                              etaMins: 0,
                              isFlexibleMode: true,
                              onTapMap: (coord) =>
                                  updatePin(coord.lat, coord.lng),
                            ),
                          )
                        else
                          Positioned.fill(
                            child: gmap.GoogleMap(
                              initialCameraPosition: gmap.CameraPosition(
                                target:
                                    gmap.LatLng(pinCoord.lat, pinCoord.lng),
                                zoom: 16.2,
                              ),
                              gestureRecognizers: <Factory<
                                  OneSequenceGestureRecognizer>>{
                                Factory<OneSequenceGestureRecognizer>(
                                  EagerGestureRecognizer.new,
                                ),
                              },
                              scrollGesturesEnabled: true,
                              zoomGesturesEnabled: true,
                              rotateGesturesEnabled: true,
                              tiltGesturesEnabled: true,
                              myLocationButtonEnabled: false,
                              zoomControlsEnabled: false,
                              compassEnabled: true,
                              onMapCreated: (c) => modalMapCtrl = c,
                              onCameraMoveStarted: () {
                                geocodeDebounce?.cancel();
                                modalGeocodeSeq++;
                                if (!isDraggingMap) {
                                  setModalState(() => isDraggingMap = true);
                                }
                              },
                              onCameraMove: (pos) {
                                pinCoord = LatLngCoord(
                                  lat: pos.target.latitude,
                                  lng: pos.target.longitude,
                                );
                              },
                              onCameraIdle: () {
                                if (skipNextCameraIdle) {
                                  skipNextCameraIdle = false;
                                  if (isDraggingMap) {
                                    setModalState(() => isDraggingMap = false);
                                  }
                                  return;
                                }
                                updatePin(pinCoord.lat, pinCoord.lng);
                              },
                              onTap: (pt) {
                                skipNextCameraIdle = true;
                                modalMapCtrl?.animateCamera(
                                  gmap.CameraUpdate.newLatLng(pt),
                                );
                                updatePin(pt.latitude, pt.longitude);
                              },
                            ),
                          ),

                        // Center crosshair pin & blue pill ("Meet your driver here") with smooth lift while dragging
                        Center(
                          child: IgnorePointer(
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              curve: Curves.easeOut,
                              transform: Matrix4.translationValues(
                                0,
                                isDraggingMap ? -12 : 0,
                                0,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primaryBlue,
                                      borderRadius: BorderRadius.circular(20),
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Color(0x33000000),
                                          blurRadius: 8,
                                          offset: Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    child: Text(
                                      isDraggingMap
                                          ? 'Release to pin here'
                                          : pillText,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    width: 2.5,
                                    height: 14,
                                    color: Colors.black,
                                  ),
                                  Container(
                                    width: 14,
                                    height: 14,
                                    decoration: BoxDecoration(
                                      color: Colors.black,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                          color: Colors.white, width: 3),
                                    ),
                                  ),
                                  const SizedBox(height: 36),
                                ],
                              ),
                            ),
                          ),
                        ),

                        // Top Back button + Target field selector chips
                        Positioned(
                          top: 12,
                          left: 12,
                          right: 12,
                          child: Row(
                            children: [
                              CircleAvatar(
                                backgroundColor: Colors.white,
                                child: IconButton(
                                  icon: const Icon(Icons.arrow_back,
                                      color: AppTheme.slate900),
                                  onPressed: () => Navigator.of(ctx).pop(),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      _mapTargetChip(
                                        label: 'Pickup',
                                        selected: targetField ==
                                            _RideLocationField.pickup,
                                        onTap: () {
                                          modalGeocodeSeq++;
                                          skipNextCameraIdle = true;
                                          setModalState(() {
                                            targetField =
                                                _RideLocationField.pickup;
                                            final seed = currentSeed();
                                            pinCoord = LatLngCoord(
                                                lat: seed.lat, lng: seed.lng);
                                            resolvedPlace = seed;
                                            resolving = false;
                                          });
                                          modalMapCtrl?.animateCamera(
                                            gmap.CameraUpdate.newLatLng(
                                              gmap.LatLng(
                                                  pinCoord.lat, pinCoord.lng),
                                            ),
                                          );
                                        },
                                      ),
                                      if (_isReturnTrip) ...[
                                        const SizedBox(width: 6),
                                        _mapTargetChip(
                                          label: 'Stop',
                                          selected: targetField ==
                                              _RideLocationField.stop,
                                          onTap: () {
                                            modalGeocodeSeq++;
                                            skipNextCameraIdle = true;
                                            setModalState(() {
                                              targetField =
                                                  _RideLocationField.stop;
                                              final seed = currentSeed();
                                              pinCoord = LatLngCoord(
                                                  lat: seed.lat,
                                                  lng: seed.lng);
                                              resolvedPlace = seed;
                                              resolving = false;
                                            });
                                            modalMapCtrl?.animateCamera(
                                              gmap.CameraUpdate.newLatLng(
                                                gmap.LatLng(pinCoord.lat,
                                                    pinCoord.lng),
                                              ),
                                            );
                                          },
                                        ),
                                      ],
                                      const SizedBox(width: 6),
                                      _mapTargetChip(
                                        label: 'Drop',
                                        selected: targetField ==
                                            _RideLocationField.drop,
                                        onTap: () {
                                          modalGeocodeSeq++;
                                          skipNextCameraIdle = true;
                                          setModalState(() {
                                            targetField =
                                                _RideLocationField.drop;
                                            final seed = currentSeed();
                                            pinCoord = LatLngCoord(
                                                lat: seed.lat, lng: seed.lng);
                                            resolvedPlace = seed;
                                            resolving = false;
                                          });
                                          modalMapCtrl?.animateCamera(
                                            gmap.CameraUpdate.newLatLng(
                                              gmap.LatLng(
                                                  pinCoord.lat, pinCoord.lng),
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        // Bottom-right zoom + GPS recenter controls
                        Positioned(
                          right: 14,
                          bottom: 14,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!_isAutomatedTest && !_useDesktopStaticMap) ...[
                                Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(14),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x22000000),
                                        blurRadius: 8,
                                      ),
                                    ],
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'Zoom In',
                                        constraints: const BoxConstraints(
                                          minWidth: 40,
                                          minHeight: 40,
                                        ),
                                        icon: const Icon(Icons.add,
                                            size: 20, color: AppTheme.slate900),
                                        onPressed: () {
                                          skipNextCameraIdle = true;
                                          modalMapCtrl?.animateCamera(
                                            gmap.CameraUpdate.zoomIn(),
                                          );
                                        },
                                      ),
                                      const Divider(height: 1, thickness: 1),
                                      IconButton(
                                        tooltip: 'Zoom Out',
                                        constraints: const BoxConstraints(
                                          minWidth: 40,
                                          minHeight: 40,
                                        ),
                                        icon: const Icon(Icons.remove,
                                            size: 20, color: AppTheme.slate900),
                                        onPressed: () {
                                          skipNextCameraIdle = true;
                                          modalMapCtrl?.animateCamera(
                                            gmap.CameraUpdate.zoomOut(),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 10),
                              ],
                              if (widget.locationService != null)
                                CircleAvatar(
                                  backgroundColor: Colors.white,
                                  child: IconButton(
                                    tooltip: 'Use Live GPS',
                                    icon: const Icon(Icons.my_location_rounded,
                                        color: AppTheme.primaryBlue),
                                    onPressed: () async {
                                      final fix = await widget.locationService!
                                          .getCurrentFix();
                                      if (fix != null) {
                                        skipNextCameraIdle = true;
                                        modalMapCtrl?.animateCamera(
                                          gmap.CameraUpdate.newLatLngZoom(
                                            gmap.LatLng(fix.lat, fix.lng),
                                            16.2,
                                          ),
                                        );
                                        updatePin(fix.lat, fix.lng);
                                      }
                                    },
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Bottom Confirmation Sheet
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(ctx),
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(22)),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x18000000),
                          blurRadius: 12,
                          offset: Offset(0, -4),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              targetField == _RideLocationField.pickup
                                  ? Icons.trip_origin
                                  : Icons.place,
                              color: targetField == _RideLocationField.pickup
                                  ? AppTheme.primaryBlue
                                  : AppTheme.savingsOrange,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    resolving
                                        ? 'Resolving Sri Lankan address...'
                                        : resolvedPlace.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w900,
                                      color: AppTheme.primaryText(ctx),
                                    ),
                                  ),
                                  Text(
                                    '${resolvedPlace.address} · ${resolvedPlace.city}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.mutedText(ctx),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton(
                          onPressed: (resolving || isDraggingMap)
                              ? null
                              : () {
                                  final exactConfirmed = SriLankaLocation(
                                    id: resolvedPlace.id,
                                    name: resolvedPlace.name,
                                    area: resolvedPlace.area,
                                    city: resolvedPlace.city,
                                    address: resolvedPlace.address,
                                    lat: pinCoord.lat,
                                    lng: pinCoord.lng,
                                  );
                                  Navigator.of(ctx).pop((
                                    location: exactConfirmed,
                                    field: targetField,
                                  ));
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryBlue,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: Text(
                            'Confirm ${targetField.name[0].toUpperCase()}${targetField.name.substring(1)} Location',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    geocodeDebounce?.cancel();

    if (confirmed != null) {
      await _applySelectedLocation(
        confirmed.location,
        field: confirmed.field,
      );
    }
  }

  Widget _mapTargetChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primaryBlue : Colors.white,
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [
            BoxShadow(color: Color(0x18000000), blurRadius: 6),
          ],
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: selected ? Colors.white : AppTheme.slate900,
          ),
        ),
      ),
    );
  }

  Future<void> _openLocationSearchModal({
    required bool isPickup,
    bool isReturnDropOverride = false,
  }) async {
    final controller = TextEditingController();
    List<SriLankaLocation> suggestions = [];
    bool searching = false;

    final picked = await showModalBottomSheet<SriLankaLocation>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            Future<void> runSearch(String raw) async {
              final q = raw.trim().toLowerCase();
              if (q.isEmpty) {
                setModalState(() {
                  suggestions = [];
                  searching = false;
                });
                return;
              }
              final localMatches = widget.locations.where((l) {
                return l.name.toLowerCase().contains(q) ||
                    l.area.toLowerCase().contains(q) ||
                    l.city.toLowerCase().contains(q) ||
                    l.address.toLowerCase().contains(q);
              }).toList();

              setModalState(() {
                suggestions = localMatches;
                searching = widget.apiClient != null;
              });

              if (widget.apiClient != null) {
                try {
                  final remote =
                      await widget.apiClient!.searchLocations(raw.trim());
                  if (!ctx.mounted) return;
                  final seenIds = <String>{};
                  final merged = <SriLankaLocation>[];
                  for (final item in [...remote, ...localMatches]) {
                    if (seenIds.add(item.id)) merged.add(item);
                  }
                  setModalState(() {
                    suggestions = merged;
                    searching = false;
                  });
                } catch (_) {
                  if (ctx.mounted) {
                    setModalState(() => searching = false);
                  }
                }
              }
            }

            final baseLoc = isReturnDropOverride
                ? _returnDestLoc
                : (isPickup ? _originLoc : _destLoc);

            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: SizedBox(
                height: 420,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.search_rounded,
                              size: 18,
                              color: AppTheme.primaryBlue,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              isReturnDropOverride
                                  ? 'Search Return Drop Location'
                                  : (isPickup
                                      ? 'Search Pickup Location'
                                      : (_isReturnTrip
                                          ? 'Search Stop Destination'
                                          : 'Search Drop-off Destination')),
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                          ],
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                    TextField(
                      controller: controller,
                      autofocus: true,
                      onChanged: runSearch,
                      decoration: InputDecoration(
                        hintText:
                            'Type address, street, landmark, or business name...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        suffixIcon: searching
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 14,
                                  height: 14,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                ),
                              )
                            : null,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: suggestions.isEmpty
                          ? Center(
                              child: Text(
                                controller.text.trim().isEmpty
                                    ? 'Type a location above to view real-time Google Maps suggestions.'
                                    : 'No matching locations found.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.mutedText(ctx),
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: suggestions.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (_, idx) {
                                final loc = suggestions[idx];
                                return ListTile(
                                  dense: true,
                                  leading: Icon(
                                    isPickup ? Icons.trip_origin : Icons.place,
                                    color: isPickup
                                        ? AppTheme.foodGreen
                                        : AppTheme.savingsOrange,
                                    size: 18,
                                  ),
                                  title: Text(
                                    loc.name,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${loc.address} · ${loc.city}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  onTap: () => Navigator.of(ctx).pop(loc),
                                );
                              },
                            ),
                    ),
                    if (suggestions.isEmpty && controller.text.trim().length >= 3)
                      OutlinedButton.icon(
                        onPressed: () {
                          final typed = controller.text.trim();
                          Navigator.of(ctx).pop(
                            SriLankaLocation(
                              id: 'custom-${DateTime.now().millisecondsSinceEpoch}',
                              name: typed,
                              area: baseLoc.area,
                              city: baseLoc.city,
                              address: '$typed, ${baseLoc.city}',
                              lat: baseLoc.lat + (isPickup ? 0.0008 : 0.0045),
                              lng: baseLoc.lng + (isPickup ? 0.0008 : -0.0035),
                            ),
                          );
                        },
                        icon: const Icon(Icons.edit_location_alt, size: 16),
                        label: Text(
                          'Use "${controller.text.trim()}" (${baseLoc.city})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (picked != null && mounted) {
      final field = isReturnDropOverride
          ? _RideLocationField.drop
          : (isPickup
              ? _RideLocationField.pickup
              : (_isReturnTrip
                  ? _RideLocationField.stop
                  : _RideLocationField.drop));
      await _applySelectedLocation(picked, field: field, autoAdvanceToMap: false);
    }
  }

  Future<void> _refreshEstimateAndNearby() async {
    final api = widget.apiClient;
    if (api == null || !api.hasSession) return;

    setState(() => _isEstimating = true);
    try {
      final nearbyFuture = api.fetchNearbyDrivers(
        lat: _originLoc.lat,
        lng: _originLoc.lng,
        radiusKm: 10,
      );

      RideEstimateResponse? est;
      Map<String, dynamic>? parcelQuote;
      String? parcelErr;
      if (_bookingMode == 'p2p') {
        est = await api.estimateRide(
          originLat: _originLoc.lat,
          originLng: _originLoc.lng,
          destLat: _destLoc.lat,
          destLng: _destLoc.lng,
          isParcel: _isParcel,
          tripType: _isReturnTrip ? 'return' : 'one_way',
          returnMode: _returnMode,
          waitMinutes: 0,
          returnOriginLat: _isReturnTrip ? _returnOriginLoc.lat : null,
          returnOriginLng: _isReturnTrip ? _returnOriginLoc.lng : null,
          returnDestLat: _isReturnTrip ? _returnDestLoc.lat : null,
          returnDestLng: _isReturnTrip ? _returnDestLoc.lng : null,
        );
        if (_isParcel) {
          final weightKg =
              double.tryParse(_parcelWeightController.text.trim()) ?? 2.0;
          final count = int.tryParse(_parcelCountController.text.trim()) ?? 1;
          try {
            parcelQuote = await api.estimateParcelDelivery(
              pickupLat: _originLoc.lat,
              pickupLng: _originLoc.lng,
              destLat: _destLoc.lat,
              destLng: _destLoc.lng,
              parcelCategory: _parcelCategory,
              parcelDescription: _parcelDescController.text.trim().isEmpty
                  ? 'Parcel Package'
                  : _parcelDescController.text.trim(),
              parcelCount: count < 1 ? 1 : count,
              weightKg: weightKg <= 0 ? 1.0 : weightKg,
              lengthCm: int.tryParse(_parcelLengthController.text.trim()),
              widthCm: int.tryParse(_parcelWidthController.text.trim()),
              heightCm: int.tryParse(_parcelHeightController.text.trim()),
              isFragile: _isFragile,
            );
          } catch (e) {
            parcelErr = e.toString().replaceFirst('Exception: ', '');
          }
        }
      }

      final drivers = await nearbyFuture;
      if (!mounted) return;
      setState(() {
        _serverEstimate = est;
        _parcelServerQuote = parcelQuote;
        if (parcelErr != null) _errorMsg = parcelErr;
        _nearbyDrivers = drivers;
        _isEstimating = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isEstimating = false);
    }
  }

  void _openBookingConfirmation() {
    if (_bookingMode == 'p2p' && _isParcel) {
      if (_senderNameController.text.trim().length < 2 ||
          _senderPhoneController.text.trim().length < 9) {
        setState(() => _errorMsg =
            'Please enter a valid sender name and Sri Lankan phone number.');
        return;
      }
      if (_recipientNameController.text.trim().length < 2 ||
          _recipientPhoneController.text.trim().length < 9) {
        setState(() => _errorMsg =
            'Please enter a valid recipient name and Sri Lankan phone number.');
        return;
      }
      final weight = double.tryParse(_parcelWeightController.text.trim()) ?? 0;
      if (weight <= 0) {
        setState(() => _errorMsg = 'Enter a valid parcel weight (kg).');
        return;
      }
    }

    setState(() {
      _errorMsg = null;
      _activeBookingIdempotencyKey ??=
          '${_isParcel ? 'parcel' : 'ride'}-${DateTime.now().microsecondsSinceEpoch}-${_selectedVehicle.id.name}';
      _showBookingConfirmation = true;
    });
  }

  Future<void> _handleBookRide() async {
    if (_isConfirmingPayment) return;
    final api = widget.apiClient;
    if (api == null) return;

    if (_bookingMode == 'p2p' && _isParcel) {
      if (_senderNameController.text.trim().length < 2 ||
          _senderPhoneController.text.trim().length < 9) {
        setState(() => _errorMsg =
            'Please enter a valid sender name and Sri Lankan phone number.');
        return;
      }
      if (_recipientNameController.text.trim().length < 2 ||
          _recipientPhoneController.text.trim().length < 9) {
        setState(() => _errorMsg =
            'Please enter a valid recipient name and Sri Lankan phone number.');
        return;
      }
      final weight = double.tryParse(_parcelWeightController.text.trim()) ?? 0;
      if (weight <= 0) {
        setState(() => _errorMsg = 'Enter a valid parcel weight (kg).');
        return;
      }
    }

    setState(() {
      _isConfirmingPayment = true;
      _errorMsg = null;
      _receiptPickupOtp = null;
      _receiptDeliveryOtp = null;
      _activeBookingIdempotencyKey ??=
          'ride-${DateTime.now().microsecondsSinceEpoch}-${_selectedVehicle.id.name}';
    });

    try {
      ActivityBooking booking;
      String? pickupOtp;
      String? deliveryOtp;
      if (_bookingMode == 'p2p' && _isParcel) {
        final res = await api.createParcelBooking(
          vehicleType: _selectedVehicle.id,
          senderName: _senderNameController.text.trim(),
          senderPhone: _senderPhoneController.text.trim(),
          pickupAddress: _originLoc.address,
          pickupLat: _originLoc.lat,
          pickupLng: _originLoc.lng,
          pickupInstructions: _pickupInstrController.text.trim(),
          recipientName: _recipientNameController.text.trim(),
          recipientPhone: _recipientPhoneController.text.trim(),
          destinationAddress: _destLoc.address,
          destLat: _destLoc.lat,
          destLng: _destLoc.lng,
          deliveryInstructions: _deliveryInstrController.text.trim(),
          parcelCategory: _parcelCategory,
          parcelDescription: _parcelDescController.text.trim().isEmpty
              ? 'Parcel Package'
              : _parcelDescController.text.trim(),
          parcelCount: int.tryParse(_parcelCountController.text.trim()) ?? 1,
          weightKg: double.tryParse(_parcelWeightController.text.trim()) ?? 1.0,
          lengthCm: int.tryParse(_parcelLengthController.text.trim()),
          widthCm: int.tryParse(_parcelWidthController.text.trim()),
          heightCm: int.tryParse(_parcelHeightController.text.trim()),
          isFragile: _isFragile,
          handlingPrecautions: _parcelNoteController.text.trim(),
          paymentMethod: _paymentMethod,
          idempotencyKey: _activeBookingIdempotencyKey,
        );
        booking = ActivityBooking.fromJson(
          Map<String, dynamic>.from(res['booking'] as Map),
        );
        pickupOtp = res['pickupOtp'] as String?;
        deliveryOtp = res['deliveryOtp'] as String?;
      } else {
        booking = await api.createRideBooking(
          bookingMode: _bookingMode,
          isParcel: false,
          tripType: _isReturnTrip ? 'return' : 'one_way',
          returnMode: _returnMode,
          waitMinutes: 0,
          vehicleType: _selectedVehicle.id,
          pickupAddress: _originLoc.address,
          pickupLat: _originLoc.lat,
          pickupLng: _originLoc.lng,
          destinationAddress: _bookingMode == 'p2p' ? _destLoc.address : null,
          destLat: _bookingMode == 'p2p' ? _destLoc.lat : null,
          destLng: _bookingMode == 'p2p' ? _destLoc.lng : null,
          returnPickupAddress:
              _isReturnTrip ? _returnOriginLoc.address : null,
          returnPickupLat: _isReturnTrip ? _returnOriginLoc.lat : null,
          returnPickupLng: _isReturnTrip ? _returnOriginLoc.lng : null,
          returnDestinationAddress:
              _isReturnTrip ? _returnDestLoc.address : null,
          returnDestLat: _isReturnTrip ? _returnDestLoc.lat : null,
          returnDestLng: _isReturnTrip ? _returnDestLoc.lng : null,
          returnScheduledAt:
              _isReturnTrip && _returnScheduledAt != null
                  ? _returnScheduledAt!.toIso8601String()
                  : null,
          parcelNote: null,
          paymentMethod: _paymentMethod,
          idempotencyKey: _activeBookingIdempotencyKey,
        );
      }

      widget.socketService?.subscribeToBooking(booking.id);
      widget.onBookingCreated(booking);

      if (!mounted) return;
      setState(() {
        _isConfirmingPayment = false;
        _showBookingConfirmation = false;
        _activeBookingIdempotencyKey = null;
        _completedBookingReceipt = booking;
        _receiptPickupOtp = pickupOtp;
        _receiptDeliveryOtp = deliveryOtp;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isConfirmingPayment = false;
        _errorMsg = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncModalVisibility();
    if (_showLocationStep && _bookingMode == 'p2p' && !_isParcel) {
      return _buildPickMeLocationStep(context);
    }
    return _buildConfirmBookingStep(context);
  }

  // ===========================================================================
  // STAGE 1: PICKME-STYLE RIDE LOCATION SELECTION (SCREENSHOTS 1, 3, 4)
  // ===========================================================================
  Widget _buildPickMeLocationStep(BuildContext context) {
    final savedHome = (widget.profile?.savedAddresses ?? [])
        .where((a) => a.label.toLowerCase() == 'home')
        .firstOrNull;
    final savedWork = (widget.profile?.savedAddresses ?? [])
        .where((a) => a.label.toLowerCase() == 'work')
        .firstOrNull;

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top PickMe-styled Bar with GoDude branding + Skip
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(
                      Icons.arrow_back_rounded,
                      color: AppTheme.primaryText(context),
                    ),
                    onPressed: widget.onBackHome,
                  ),
                  Expanded(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryBlue,
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color:
                                  AppTheme.primaryBlue.withValues(alpha: 0.25),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.directions_car_rounded,
                                color: Colors.white, size: 16),
                            SizedBox(width: 6),
                            Text(
                              'GO dUDe Ride',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() => _showLocationStep = false);
                      unawaited(_refreshEstimateAndNearby());
                    },
                    child: Text(
                      'Skip',
                      style: TextStyle(
                        color: AppTheme.mutedText(context),
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // One way | Return trip* Segmented Tabs (Screenshot 1 & 4)
          Container(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: AppTheme.subtleBorder(context)),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => _onSwitchTripType('one_way'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      color: !_isReturnTrip
                          ? (AppTheme.isDark(context)
                              ? Colors.white.withValues(alpha: 0.08)
                              : const Color(0xFFF3F4F6))
                          : Colors.transparent,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            !_isReturnTrip
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked,
                            size: 18,
                            color: !_isReturnTrip
                                ? AppTheme.primaryText(context)
                                : AppTheme.mutedText(context),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'One way',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: !_isReturnTrip
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: InkWell(
                    onTap: () => _onSwitchTripType('return'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      color: _isReturnTrip
                          ? (AppTheme.isDark(context)
                              ? Colors.white.withValues(alpha: 0.08)
                              : const Color(0xFFF3F4F6))
                          : Colors.transparent,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            _isReturnTrip
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked,
                            size: 18,
                            color: _isReturnTrip
                                ? AppTheme.primaryText(context)
                                : AppTheme.mutedText(context),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Return trip*',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: _isReturnTrip
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Route Input Fields:
          // One way     -> PICKUP, DROP (2 fields)
          // Return trip -> PICKUP, STOP, DROP (3 fields, DROP auto-populated from PICKUP!)
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            decoration: BoxDecoration(
              color: AppTheme.cardSurface(context),
              border: Border(
                bottom: BorderSide(color: AppTheme.subtleBorder(context)),
              ),
            ),
            child: Column(
              children: [
                // PICKUP FIELD
                _buildPickMeFieldRow(
                  label: 'PICKUP',
                  labelColor: AppTheme.primaryBlue,
                  controller: _pickupFieldController,
                  focusNode: _pickupFocus,
                  hint: 'Enter pickup location...',
                  showDottedBelow: true,
                  onTap: () {
                    setState(() => _activeField = _RideLocationField.pickup);
                    _pickupFocus.requestFocus();
                  },
                  onChanged: (val) =>
                      _onInlineQueryChanged(_RideLocationField.pickup, val),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Detect Live GPS',
                        constraints: const BoxConstraints(),
                        padding: const EdgeInsets.all(6),
                        icon: const Icon(Icons.my_location_rounded,
                            size: 17, color: AppTheme.primaryBlue),
                        onPressed: _useCurrentGps,
                      ),
                      IconButton(
                        tooltip: 'Clear Pickup',
                        constraints: const BoxConstraints(),
                        padding: const EdgeInsets.all(6),
                        icon: Icon(Icons.close,
                            size: 18, color: AppTheme.primaryText(context)),
                        onPressed: () {
                          _pickupFieldController.clear();
                          _onInlineQueryChanged(_RideLocationField.pickup, '');
                          _pickupFocus.requestFocus();
                        },
                      ),
                    ],
                  ),
                ),

                if (_isReturnTrip) ...[
                  // STOP FIELD (Return trip turnaround destination)
                  _buildPickMeFieldRow(
                    label: 'STOP',
                    labelColor: const Color(0xFFB45309),
                    controller: _stopFieldController,
                    focusNode: _stopFocus,
                    hint: 'Where are you going?',
                    showDottedBelow: true,
                    onTap: () {
                      setState(() => _activeField = _RideLocationField.stop);
                      _stopFocus.requestFocus();
                    },
                    onChanged: (val) =>
                        _onInlineQueryChanged(_RideLocationField.stop, val),
                    trailing: _stopFieldController.text.isNotEmpty
                        ? IconButton(
                            constraints: const BoxConstraints(),
                            padding: const EdgeInsets.all(6),
                            icon: Icon(Icons.close,
                                size: 18, color: AppTheme.primaryText(context)),
                            onPressed: () {
                              setState(() {
                                _stopFieldController.clear();
                                _hasSelectedStopOrDrop = false;
                                _customDestLocation = null;
                                _customDestPin = null;
                              });
                              _onInlineQueryChanged(_RideLocationField.stop, '');
                              _stopFocus.requestFocus();
                            },
                          )
                        : null,
                  ),
                ],

                // DROP FIELD
                // In One Way: searchable destination ("Where are you going?")
                // In Return Trip: auto-populated with original PICKUP location!
                _buildPickMeFieldRow(
                  label: 'DROP',
                  labelColor: const Color(0xFFB45309),
                  controller: _dropFieldController,
                  focusNode: _dropFocus,
                  hint: 'Where are you going?',
                  showDottedBelow: false,
                  onTap: () {
                    setState(() => _activeField = _RideLocationField.drop);
                    _dropFocus.requestFocus();
                  },
                  onChanged: (val) =>
                      _onInlineQueryChanged(_RideLocationField.drop, val),
                  trailing: _isReturnTrip
                      ? (_returnDropOverriddenByUser
                          ? IconButton(
                              tooltip: 'Reset to Pickup Location',
                              constraints: const BoxConstraints(),
                              padding: const EdgeInsets.all(6),
                              icon: const Icon(Icons.restart_alt_rounded,
                                  size: 18, color: AppTheme.primaryBlue),
                              onPressed: () {
                                setState(() {
                                  _customReturnDestLocation = null;
                                  _returnDropOverriddenByUser = false;
                                  _dropFieldController.text = _originLoc.name;
                                });
                                unawaited(_refreshEstimateAndNearby());
                              },
                            )
                          : null)
                      : (_dropFieldController.text.isNotEmpty
                          ? IconButton(
                              constraints: const BoxConstraints(),
                              padding: const EdgeInsets.all(6),
                              icon: Icon(Icons.close,
                                  size: 18,
                                  color: AppTheme.primaryText(context)),
                              onPressed: () {
                                setState(() {
                                  _dropFieldController.clear();
                                  _hasSelectedStopOrDrop = false;
                                  _customDestLocation = null;
                                  _customDestPin = null;
                                });
                                _onInlineQueryChanged(
                                    _RideLocationField.drop, '');
                                _dropFocus.requestFocus();
                              },
                            )
                          : IconButton(
                              tooltip: 'Select on Map',
                              constraints: const BoxConstraints(),
                              padding: const EdgeInsets.all(6),
                              icon: Icon(Icons.add,
                                  size: 22,
                                  color: AppTheme.primaryText(context)),
                              onPressed: () => _openSetLocationOnMapPicker(
                                initialField: _RideLocationField.drop,
                              ),
                            )),
                ),
              ],
            ),
          ),

          if (_pickupGpsNotice != null || _isDetectingPickupGps)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: _isDetectingPickupGps
                  ? const Color(0xFFEFF6FF)
                  : const Color(0xFFFFFBEB),
              child: Row(
                children: [
                  if (_isDetectingPickupGps)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    const Icon(Icons.location_off_rounded,
                        size: 16, color: Color(0xFFB45309)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _isDetectingPickupGps
                          ? 'Detecting your current GPS location...'
                          : _pickupGpsNotice!,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _isDetectingPickupGps
                            ? AppTheme.primaryBlue
                            : const Color(0xFF92400E),
                      ),
                    ),
                  ),
                  if (!_isDetectingPickupGps) ...[
                    if (_pickupGpsStatus ==
                            GpsFixStatus.permissionDeniedForever ||
                        _pickupGpsStatus == GpsFixStatus.serviceDisabled)
                      TextButton(
                        onPressed: () {
                          if (_pickupGpsStatus ==
                              GpsFixStatus.permissionDeniedForever) {
                            unawaited(widget.locationService?.openAppSettings());
                          } else {
                            unawaited(
                                widget.locationService?.openLocationSettings());
                          }
                        },
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text(
                          'Settings',
                          style: TextStyle(
                              fontSize: 11.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                    TextButton(
                      onPressed: () =>
                          _autoDetectInitialGpsPickup(forceManualReset: true),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        'Retry GPS',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ],
              ),
            ),

          // Live Autocomplete Results (when user types in Pickup / Stop / Drop)
          if (_showInlineResults) ...[
            if (_isSearchingInline)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (_inlineSuggestions.isEmpty)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'No matching Sri Lankan locations found. Try another street or town, or choose "Set location on map" below.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: AppTheme.mutedText(context)),
                ),
              )
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _inlineSuggestions.length,
                separatorBuilder: (_, _) =>
                    Divider(height: 1, color: AppTheme.subtleBorder(context)),
                itemBuilder: (ctx, i) {
                  final loc = _inlineSuggestions[i];
                  return ListTile(
                    leading: CircleAvatar(
                      radius: 17,
                      backgroundColor: AppTheme.primaryBlue.withValues(alpha: 0.1),
                      child: const Icon(Icons.place_rounded,
                          size: 18, color: AppTheme.primaryBlue),
                    ),
                    title: Text(
                      loc.name,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                    subtitle: Text(
                      '${loc.address} · ${loc.city}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.mutedText(context),
                      ),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () =>
                        _applySelectedLocation(loc, field: _activeField),
                  );
                },
              ),
          ] else ...[
            // PickMe Action Rows: Saved Addresses | Set location on map | Home | Work | Recent Locations
            InkWell(
              onTap: _openSavedAddressesPicker,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: AppTheme.subtleBorder(context)),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.favorite_border_rounded,
                        size: 20, color: AppTheme.primaryText(context)),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        'Saved Addresses',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded,
                        size: 20, color: AppTheme.mutedText(context)),
                  ],
                ),
              ),
            ),

            InkWell(
              onTap: () => _openSetLocationOnMapPicker(
                initialField: _activeField,
              ),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: AppTheme.subtleBorder(context)),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.pin_drop_outlined,
                        size: 20, color: AppTheme.primaryText(context)),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        'Set location on map',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded,
                        size: 20, color: AppTheme.mutedText(context)),
                  ],
                ),
              ),
            ),

            // Add Home / Home
            InkWell(
              onTap: () => _handleHomeOrWorkTap('Home'),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 17,
                      backgroundColor: const Color(0xFFFEF3C7),
                      child: const Icon(Icons.home_outlined,
                          size: 18, color: Color(0xFFD97706)),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            savedHome != null ? 'Home' : 'Add Home',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                          if (savedHome != null)
                            Text(
                              '${savedHome.addressLine}, ${savedHome.city}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.mutedText(context),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Icon(
                      savedHome != null
                          ? Icons.chevron_right_rounded
                          : Icons.add,
                      size: 20,
                      color: AppTheme.mutedText(context),
                    ),
                  ],
                ),
              ),
            ),

            // Add Work / Work
            InkWell(
              onTap: () => _handleHomeOrWorkTap('Work'),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 17,
                      backgroundColor: const Color(0xFFFEF3C7),
                      child: const Icon(Icons.work_outline_rounded,
                          size: 18, color: Color(0xFFD97706)),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            savedWork != null ? 'Work' : 'Add Work',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                          if (savedWork != null)
                            Text(
                              '${savedWork.addressLine}, ${savedWork.city}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.mutedText(context),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Icon(
                      savedWork != null
                          ? Icons.chevron_right_rounded
                          : Icons.add,
                      size: 20,
                      color: AppTheme.mutedText(context),
                    ),
                  ],
                ),
              ),
            ),

            // Recent Locations (Real user history / saved recents - zero hardcoded entries)
            for (final recent in _recentLocations)
              InkWell(
                onTap: () {
                  final target = _isReturnTrip &&
                          _activeField == _RideLocationField.drop
                      ? _RideLocationField.drop
                      : (_isReturnTrip &&
                              _activeField != _RideLocationField.pickup
                          ? _RideLocationField.stop
                          : _activeField);
                  _applySelectedLocation(recent, field: target);
                },
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 17,
                        backgroundColor: const Color(0xFFFEF3C7),
                        child: const Icon(Icons.history_rounded,
                            size: 18, color: Color(0xFFD97706)),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              recent.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            if (recent.address.isNotEmpty)
                              Text(
                                recent.address,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: AppTheme.mutedText(context),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded,
                          size: 20, color: AppTheme.mutedText(context)),
                    ],
                  ),
                ),
              ),

            if (_hasSelectedStopOrDrop)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: ElevatedButton.icon(
                  onPressed: () {
                    setState(() => _showLocationStep = false);
                    unawaited(_refreshEstimateAndNearby());
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryBlue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.map_rounded, size: 18),
                  label: const Text(
                    'View Route & Vehicle Fares',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildPickMeFieldRow({
    required String label,
    required Color labelColor,
    required TextEditingController controller,
    required FocusNode focusNode,
    required String hint,
    required bool showDottedBelow,
    required VoidCallback onTap,
    required ValueChanged<String> onChanged,
    Widget? trailing,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 58,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.4,
                  color: labelColor,
                ),
              ),
              if (showDottedBelow) ...[
                const SizedBox(height: 5),
                for (int i = 0; i < 3; i++)
                  Container(
                    width: 2.5,
                    height: 3.5,
                    margin: const EdgeInsets.symmetric(vertical: 1.5),
                    decoration: BoxDecoration(
                      color: AppTheme.mutedText(context).withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 2),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: showDottedBelow
                      ? AppTheme.subtleBorder(context)
                      : Colors.transparent,
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    onTap: onTap,
                    onChanged: onChanged,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.primaryText(context),
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      filled: false,
                      hintText: hint,
                      hintStyle: TextStyle(
                        color: AppTheme.mutedText(context),
                        fontSize: 14,
                        fontWeight: FontWeight.w400,
                      ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // STAGE 2: ROUTE MAP + VEHICLE OPTIONS + PAYMENT + BOOKING (SCREENSHOT 2+)
  // ===========================================================================
  Widget _buildConfirmBookingStep(BuildContext context) {
    final activeTrip = widget.activeRide;
    final liveDriverCoord = activeTrip?.driverOrRider?.lat != null &&
            activeTrip?.driverOrRider?.lng != null
        ? LatLngCoord(
            lat: activeTrip!.driverOrRider!.lat!,
            lng: activeTrip.driverOrRider!.lng!,
          )
        : null;

    return Stack(
      children: [
        SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // HEADER
              GlassHeroHeader(
                glowColor:
                    _isParcel ? AppTheme.savingsOrange : AppTheme.skyBlue,
                gradientColors: _isParcel
                    ? const [
                        Color(0xFF091426),
                        Color(0xFF191F3A),
                        Color(0xFF421F08),
                      ]
                    : const [
                        Color(0xFF061224),
                        Color(0xFF0C2042),
                        Color(0xFF102A54),
                      ],
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        InkWell(
                          onTap: () {
                            if (!_isParcel && _bookingMode == 'p2p') {
                              setState(() => _showLocationStep = true);
                            } else {
                              widget.onBackHome();
                            }
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.arrow_back,
                                    size: 16, color: Colors.white),
                                const SizedBox(width: 4),
                                Text(
                                  !_isParcel && _bookingMode == 'p2p'
                                      ? 'Locations'
                                      : 'Home',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                'GO DUDE Pick & Drop',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: AppTheme.skyBlue,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Text(
                                'Live GPS Ride-Hailing & Logistics',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Color(0xFFBAE6FD),
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _buildModeTab(
                              id: 'p2p',
                              title: 'Point to Point',
                              sub: 'Fixed Drop Location',
                            ),
                          ),
                          Expanded(
                            child: _buildModeTab(
                              id: 'flexible',
                              title: 'Flexible Ride',
                              sub: 'GPS Metered · Open Drop',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (activeTrip != null) ...[
                      _buildActiveRideLiveBanner(activeTrip),
                      const SizedBox(height: 14),
                    ],

                    if (_bookingMode == 'p2p') ...[
                      Row(
                        children: [
                          Expanded(
                            child: _buildP2PSubTab(
                              isParcel: false,
                              title: 'Passenger Ride',
                              icon: Icons.person,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _buildP2PSubTab(
                              isParcel: true,
                              title: 'Courier / Parcel',
                              icon: Icons.local_shipping,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                    ],

                    // PickMe Screenshot 2-inspired Route Card (with One way / Return trip toggle + Pickup / Stop / Drop)
                    GlassCard(
                      padding: const EdgeInsets.all(14),
                      borderRadius: 22,
                      child: Column(
                        children: [
                          if (_bookingMode == 'p2p' && !_isParcel) ...[
                            Container(
                              margin: const EdgeInsets.only(bottom: 12),
                              decoration: BoxDecoration(
                                color: AppTheme.softSurface(context),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: InkWell(
                                      onTap: () => _onSwitchTripType('one_way'),
                                      borderRadius: BorderRadius.circular(12),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 9),
                                        decoration: BoxDecoration(
                                          color: !_isReturnTrip
                                              ? AppTheme.primaryBlue
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              !_isReturnTrip
                                                  ? Icons.check_circle_rounded
                                                  : Icons.radio_button_unchecked,
                                              size: 15,
                                              color: !_isReturnTrip
                                                  ? Colors.white
                                                  : AppTheme.secondaryText(
                                                      context),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              'One way',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                                color: !_isReturnTrip
                                                    ? Colors.white
                                                    : AppTheme.secondaryText(
                                                        context),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: InkWell(
                                      onTap: () => _onSwitchTripType('return'),
                                      borderRadius: BorderRadius.circular(12),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 9),
                                        decoration: BoxDecoration(
                                          color: _isReturnTrip
                                              ? AppTheme.primaryBlue
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              _isReturnTrip
                                                  ? Icons.check_circle_rounded
                                                  : Icons.radio_button_unchecked,
                                              size: 15,
                                              color: _isReturnTrip
                                                  ? Colors.white
                                                  : AppTheme.secondaryText(
                                                      context),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              'Return trip',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                                color: _isReturnTrip
                                                    ? Colors.white
                                                    : AppTheme.secondaryText(
                                                        context),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],

                          // PICKUP ROW
                          _buildConfirmRouteRow(
                            label: 'PICKUP',
                            labelColor: AppTheme.primaryBlue,
                            title: _originLoc.name,
                            subtitle:
                                '${_originLoc.address} · ${_originLoc.city}',
                            onTap: () {
                              if (!_isParcel && _bookingMode == 'p2p') {
                                setState(() {
                                  _activeField = _RideLocationField.pickup;
                                  _showLocationStep = true;
                                });
                              } else {
                                _openLocationSearchModal(isPickup: true);
                              }
                            },
                            trailing: IconButton(
                              tooltip: 'Use Live GPS',
                              constraints: const BoxConstraints(),
                              padding: const EdgeInsets.all(4),
                              icon: const Icon(Icons.my_location_rounded,
                                  size: 17, color: AppTheme.primaryBlue),
                              onPressed: _useCurrentGps,
                            ),
                          ),

                          if (_bookingMode == 'p2p') ...[
                            const Divider(height: 12),
                            if (_isReturnTrip) ...[
                              // STOP ROW
                              _buildConfirmRouteRow(
                                label: 'STOP',
                                labelColor: AppTheme.savingsOrange,
                                title: _destLoc.name,
                                subtitle:
                                    '${_destLoc.address} · ${_destLoc.city}',
                                onTap: () {
                                  setState(() {
                                    _activeField = _RideLocationField.stop;
                                    _showLocationStep = true;
                                  });
                                },
                                trailing: IconButton(
                                  tooltip: 'Set Stop on Map',
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(4),
                                  icon: const Icon(Icons.pin_drop_outlined,
                                      size: 17, color: AppTheme.savingsOrange),
                                  onPressed: () => _openSetLocationOnMapPicker(
                                    initialField: _RideLocationField.stop,
                                  ),
                                ),
                              ),
                              const Divider(height: 12),
                              // DROP ROW (Auto-populated from Pickup, editable)
                              _buildConfirmRouteRow(
                                label: 'DROP',
                                labelColor: AppTheme.foodGreen,
                                title: _returnDestLoc.name,
                                subtitle: _returnDropOverriddenByUser
                                    ? '${_returnDestLoc.address} · ${_returnDestLoc.city}'
                                    : 'Auto-populated from Pickup location',
                                onTap: () {
                                  setState(() {
                                    _activeField = _RideLocationField.drop;
                                    _showLocationStep = true;
                                  });
                                },
                                trailing: IconButton(
                                  tooltip: 'Set Drop on Map',
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(4),
                                  icon: const Icon(Icons.pin_drop_outlined,
                                      size: 17, color: AppTheme.foodGreen),
                                  onPressed: () => _openSetLocationOnMapPicker(
                                    initialField: _RideLocationField.drop,
                                  ),
                                ),
                              ),
                            ] else ...[
                              // ONE WAY DROP ROW
                              _buildConfirmRouteRow(
                                label: 'DROP',
                                labelColor: AppTheme.savingsOrange,
                                title: _destLoc.name,
                                subtitle:
                                    '${_destLoc.address} · ${_destLoc.city}',
                                onTap: () {
                                  if (!_isParcel) {
                                    setState(() {
                                      _activeField = _RideLocationField.drop;
                                      _showLocationStep = true;
                                    });
                                  } else {
                                    _openLocationSearchModal(isPickup: false);
                                  }
                                },
                                trailing: IconButton(
                                  tooltip: 'Set Drop on Map',
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(4),
                                  icon: const Icon(Icons.pin_drop_outlined,
                                      size: 17, color: AppTheme.savingsOrange),
                                  onPressed: () => _openSetLocationOnMapPicker(
                                    initialField: _RideLocationField.drop,
                                  ),
                                ),
                              ),
                            ],
                          ],

                          // Optional "Later" Schedule Bar for Return Trip (Screenshot 2 style, zero customer wait timer)
                          if (_isReturnTrip) ...[
                            const Divider(height: 16),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryBlue
                                    .withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.timer_outlined,
                                      size: 16, color: AppTheme.primaryBlue),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _returnMode == 'scheduled_return' &&
                                              _returnScheduledAt != null
                                          ? 'Return scheduled: ${_returnScheduledAt!.day}/${_returnScheduledAt!.month} ${_returnScheduledAt!.hour.toString().padLeft(2, "0")}:${_returnScheduledAt!.minute.toString().padLeft(2, "0")}'
                                          : 'Driver starts waiting timer on arrival at Stop (LKR ${_selectedVehicle.perMinWaitLKR}/min billed in final fare)',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: AppTheme.secondaryText(context),
                                      ),
                                    ),
                                  ),
                                  TextButton.icon(
                                    onPressed: () {
                                      if (_returnMode == 'scheduled_return') {
                                        setState(() {
                                          _returnMode = 'wait_and_return';
                                          _returnScheduledAt = null;
                                        });
                                        unawaited(_refreshEstimateAndNearby());
                                      } else {
                                        _pickReturnDateTime();
                                      }
                                    },
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                      minimumSize: Size.zero,
                                    ),
                                    icon: const Icon(Icons.schedule_rounded,
                                        size: 14),
                                    label: Text(
                                      _returnMode == 'scheduled_return'
                                          ? 'Wait Mode'
                                          : 'Later',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),

                    if (_bookingMode == 'p2p' && _isParcel) ...[
                      const SizedBox(height: 12),
                      _buildParcelFormSection(context),
                    ],

                    const SizedBox(height: 14),

                    LiveRouteMap(
                      origin: _originLoc,
                      destination: _bookingMode == 'p2p' ? _destLoc : null,
                      returnDestination: _isReturnTrip ? _returnDestLoc : null,
                      isReturnTrip: _isReturnTrip,
                      vehicleType: _selectedVehicleId,
                      distanceKm: activeTrip != null
                          ? activeTrip.distanceKm
                          : (_bookingMode == 'p2p'
                              ? _routeMetrics.distanceKm
                              : 0.0),
                      etaMins: activeTrip != null
                          ? activeTrip.etaMins
                          : (_bookingMode == 'p2p'
                              ? _routeMetrics.estimatedMinutes
                              : 0),
                      isFlexibleMode: _bookingMode == 'flexible',
                      isTripActive: activeTrip?.status == 'On the Way',
                      routePolyline: activeTrip?.routePolyline.isNotEmpty == true
                          ? activeTrip!.routePolyline
                          : (_serverEstimate?.polyline ?? const []),
                      returnPolyline: activeTrip != null
                          ? (activeTrip.isReturnTrip
                              ? activeTrip.returnRoutePolyline
                              : const [])
                          : (_isReturnTrip
                              ? (_serverEstimate?.returnPolyline ?? const [])
                              : const []),
                      nearbyDrivers: _nearbyDrivers,
                      liveDriverPosition: liveDriverCoord,
                      onTapMap: (coord) {
                        if (_mapPinSetsOrigin || _bookingMode == 'flexible') {
                          setState(() {
                            _hasManualOriginOverride = true;
                            _gpsOriginOverride = coord;
                            _customOriginLocation = null;
                          });
                          unawaited(_resolveGpsOrPinAddress(
                            coord.lat,
                            coord.lng,
                            isPickup: true,
                          ));
                        } else {
                          setState(() {
                            _customDestPin = coord;
                            _customDestLocation = null;
                            _hasSelectedStopOrDrop = true;
                          });
                          unawaited(_resolveGpsOrPinAddress(
                            coord.lat,
                            coord.lng,
                            isPickup: false,
                          ));
                        }
                        _refreshEstimateAndNearby();
                      },
                    ),

                    const SizedBox(height: 16),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            'Select Vehicle Type',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (_isEstimating)
                          const Flexible(
                            child: Text(
                              'Updating route...',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 11, color: AppTheme.primaryBlue),
                            ),
                          )
                        else
                          Flexible(
                            child: Text(
                              '${_nearbyDrivers.length} nearby drivers',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.foodGreen),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    Column(
                      children: widget.vehicles.map((v) {
                        final isSel = _selectedVehicleId == v.id;
                        final pEst =
                            _isParcel ? _parcelEstForVehicle(v.id) : null;
                        final isCompat =
                            pEst == null || (pEst['compatible'] as bool? ?? true);
                        final incompatReason =
                            pEst?['incompatibilityReason'] as String?;
                        final est = _serverEstimate?.estimates
                            .where((e) => e.vehicleType == v.id)
                            .firstOrNull;
                        final fallbackFare = _bookingMode == 'p2p'
                            ? _calculateFallbackVehicleFare(v)
                            : null;
                        final totalLkr =
                            (pEst?['totalFareLKR'] as num?)?.toInt() ??
                                est?.totalFareLKR ??
                                fallbackFare?.totalFareLKR ??
                                0;
                        final savLkr =
                            (pEst?['savingsCreditLKR'] as num?)?.toInt() ??
                                est?.savingsAllocationLKR ??
                                fallbackFare?.savingsAllocationLKR ??
                                0;
                        final eta = (pEst?['etaMins'] as num?)?.toInt() ??
                            est?.etaMins ??
                            v.etaMins;

                        return InkWell(
                          onTap: isCompat
                              ? () => setState(() => _selectedVehicleId = v.id)
                              : null,
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: !isCompat
                                  ? AppTheme.chipSurface(context)
                                  : isSel
                                      ? AppTheme.primaryBlue.withValues(
                                          alpha: AppTheme.isDark(context)
                                              ? 0.22
                                              : 0.08)
                                      : AppTheme.cardSurface(context),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: isSel
                                    ? AppTheme.primaryBlue
                                    : AppTheme.subtleBorder(context),
                                width: isSel ? 2 : 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                VehicleIllustration(
                                    type: v.id, width: 44, height: 32),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 6,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            v.name,
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold,
                                              color: AppTheme.primaryText(
                                                  context),
                                            ),
                                          ),
                                          Text(
                                            '($eta min)',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: AppTheme.foodGreen,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ],
                                      ),
                                      Text(
                                        v.sinhalaTamilSub,
                                        style: const TextStyle(
                                          fontSize: 10,
                                          color: AppTheme.slate500,
                                        ),
                                      ),
                                      Text(
                                        incompatReason ?? v.capacity,
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: incompatReason != null
                                              ? Colors.red
                                              : AppTheme.slate600,
                                          fontWeight: incompatReason != null
                                              ? FontWeight.bold
                                              : FontWeight.normal,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    if (_bookingMode == 'p2p') ...[
                                      Text(
                                        'LKR ${formatLKR(totalLkr)}',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w900,
                                          color: AppTheme.primaryBlue,
                                        ),
                                      ),
                                      Text(
                                        '+LKR $savLkr Saved',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.savingsOrange,
                                        ),
                                      ),
                                    ] else ...[
                                      Text(
                                        'LKR ${v.baseFareLKR}',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w900,
                                          color: AppTheme.primaryBlue,
                                        ),
                                      ),
                                      Text(
                                        '+LKR ${v.perKmRateLKR}/km',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          color: AppTheme.slate600,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),

                    if (_errorMsg != null) ...[
                      const SizedBox(height: 8),
                      Text(_errorMsg!,
                          style: const TextStyle(
                              color: Colors.red,
                              fontSize: 12,
                              fontWeight: FontWeight.bold)),
                    ],

                    const SizedBox(height: 12),

                    // Fare & Payment Action Box
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.cardSurface(context),
                        borderRadius: BorderRadius.circular(20),
                        border:
                            Border.all(color: AppTheme.subtleBorder(context)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_bookingMode == 'p2p') ...[
                            if (_isReturnTrip) ...[
                              Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppTheme.softSurface(context),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                      color: AppTheme.subtleBorder(context)),
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            'Outbound: ${_originLoc.name} → ${_destLoc.name} (${_effectiveOutboundDistanceKm.toStringAsFixed(1)} km)',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          'LKR ${formatLKR(_effectiveOutboundLegFareLKR)}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            'Return: ${_returnOriginLoc.name} → ${_returnDestLoc.name} (${_effectiveReturnDistanceKm.toStringAsFixed(1)} km)',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          'LKR ${formatLKR(_effectiveReturnLegFareLKR)}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Text(
                                      _isReturnTrip
                                          ? 'Estimated Return Trip Fare (${_routeMetrics.distanceKm.toStringAsFixed(1)} km)'
                                          : 'Total Estimated Fare',
                                      style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold)),
                                ),
                                Text(
                                  'LKR ${formatLKR(_p2pFare.totalFareLKR)}',
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w900,
                                      color: AppTheme.primaryBlue),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF7ED),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '+10% Savings: LKR ${_p2pFare.savingsAllocationLKR} will be credited to your Savings Wallet on trip completion.',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF7C2D12),
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ] else ...[
                            const Text(
                              'Mode Two: Flexible GPS-Metered Ride',
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w900),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Real-time GPS tracks distance travelled and waiting time via WebSocket. 10% Savings credited automatically upon completion.',
                              style: TextStyle(
                                  fontSize: 11, color: AppTheme.slate600),
                            ),
                          ],
                          const SizedBox(height: 12),
                          Text(
                            'Select Payment Method',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              'Card (PayHere)',
                              'LankaPay QR',
                              'Cash',
                            ].map((pm) {
                              final isSel = _paymentMethod == pm;
                              return Expanded(
                                child: InkWell(
                                  onTap: () =>
                                      setState(() => _paymentMethod = pm),
                                  child: Container(
                                    margin: const EdgeInsets.symmetric(
                                        horizontal: 2),
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 8),
                                    decoration: BoxDecoration(
                                      color: isSel
                                          ? AppTheme.primaryBlue.withValues(
                                              alpha: AppTheme.isDark(context)
                                                  ? 0.25
                                                  : 0.1)
                                          : AppTheme.cardSurface(context),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: isSel
                                            ? AppTheme.primaryBlue
                                            : AppTheme.subtleBorder(context),
                                        width: isSel ? 1.5 : 1,
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      pm,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: isSel
                                            ? AppTheme.primaryBlue
                                            : AppTheme.secondaryText(context),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 14),
                          ElevatedButton(
                            key: const ValueKey('pickdrop_review_booking_btn'),
                            onPressed: _isConfirmingPayment
                                ? null
                                : _openBookingConfirmation,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primaryBlue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _isConfirmingPayment
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                        color: Colors.white, strokeWidth: 2),
                                  )
                                : Text(
                                    _bookingMode == 'flexible'
                                        ? 'Request Flexible Open Ride'
                                        : _isParcel
                                            ? 'Book Courier (LKR ${formatLKR(_p2pFare.totalFareLKR)})'
                                            : _isReturnTrip
                                                ? 'Book Return Ride (LKR ${formatLKR(_p2pFare.totalFareLKR)})'
                                                : 'Book Ride (LKR ${formatLKR(_p2pFare.totalFareLKR)})',
                                    style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w900),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_showBookingConfirmation) _buildRideParcelConfirmationStep(),
        if (_completedBookingReceipt != null) _buildReceiptModal(),
      ],
    );
  }

  Widget _buildRideParcelConfirmationStep() {
    final isFlexible = _bookingMode == 'flexible';
    final parcelWeight =
        double.tryParse(_parcelWeightController.text.trim()) ?? 1.0;
    final parcelCount =
        int.tryParse(_parcelCountController.text.trim()) ?? 1;

    if (_isParcel) {
      return BookingConfirmationScreen(
        serviceLabel: 'Parcel Delivery',
        accentColor: AppTheme.primaryBlue,
        serviceIcon: Icons.inventory_2_rounded,
        headline: '$_parcelCategory · ${_selectedVehicle.name}',
        subheadline:
            '${_routeMetrics.distanceKm.toStringAsFixed(1)} km · $parcelCount pkg · ${parcelWeight.toStringAsFixed(1)} kg${_isFragile ? ' · Fragile' : ''}',
        routeAndDetailRows: [
          ConfirmationDetailRow(
            icon: Icons.radio_button_checked_rounded,
            iconColor: AppTheme.foodGreen,
            label: 'PICKUP LOCATION & SENDER',
            value: _originLoc.address,
            subtitle:
                '${_senderNameController.text.trim()} · ${_senderPhoneController.text.trim()}${_pickupInstrController.text.trim().isNotEmpty ? '\nNote: ${_pickupInstrController.text.trim()}' : ''}',
          ),
          ConfirmationDetailRow(
            icon: Icons.location_on_rounded,
            iconColor: Colors.redAccent,
            label: 'DROP-OFF LOCATION & RECIPIENT',
            value: _destLoc.address,
            subtitle:
                '${_recipientNameController.text.trim()} · ${_recipientPhoneController.text.trim()}${_deliveryInstrController.text.trim().isNotEmpty ? '\nNote: ${_deliveryInstrController.text.trim()}' : ''}',
          ),
          ConfirmationDetailRow(
            icon: Icons.local_shipping_rounded,
            iconColor: AppTheme.primaryBlue,
            label: 'PARCEL & COURIER',
            value: _parcelDescController.text.trim().isEmpty
                ? _parcelCategory
                : '$_parcelCategory — ${_parcelDescController.text.trim()}',
            subtitle:
                'Vehicle: ${_selectedVehicle.name} · ETA ${_selectedVehicle.etaMins} mins${_parcelNoteController.text.trim().isNotEmpty ? '\nHandling: ${_parcelNoteController.text.trim()}' : ''}',
          ),
        ],
        fareRows: [
          ConfirmationLineItem(
            title: 'Base Courier Fare (${_selectedVehicle.name})',
            amountText: 'LKR ${formatLKR(_p2pFare.baseFareLKR)}',
          ),
          ConfirmationLineItem(
            title:
                'Distance Charge (${_routeMetrics.distanceKm.toStringAsFixed(1)} km)',
            amountText: 'LKR ${formatLKR(_p2pFare.distanceChargeLKR)}',
          ),
          if (_p2pFare.parcelHandlingFeeLKR > 0)
            ConfirmationLineItem(
              title: 'Parcel Handling & Protection',
              amountText: 'LKR ${formatLKR(_p2pFare.parcelHandlingFeeLKR)}',
            ),
        ],
        totalLabel: 'Total Estimated Courier Fare',
        totalAmountText: 'LKR ${formatLKR(_p2pFare.totalFareLKR)}',
        paymentMethod: _paymentMethod,
        savingsPreviewText:
            '+${widget.savingsPct.round()}% Savings: LKR ${_p2pFare.savingsAllocationLKR} credited upon delivery.',
        errorText: _errorMsg,
        isSubmitting: _isConfirmingPayment,
        onGoBack: () {
          if (!_isConfirmingPayment) {
            setState(() => _showBookingConfirmation = false);
          }
        },
        onConfirmBooking: _handleBookRide,
      );
    }

    // Ride Booking (Point-to-Point, Return Trip, or Flexible Metered Ride)
    final routeRows = <ConfirmationDetailRow>[
      ConfirmationDetailRow(
        icon: Icons.radio_button_checked_rounded,
        iconColor: AppTheme.foodGreen,
        label: 'PICKUP LOCATION',
        value: _originLoc.address,
      ),
      if (!isFlexible)
        ConfirmationDetailRow(
          icon: _isReturnTrip
              ? Icons.flag_rounded
              : Icons.location_on_rounded,
          iconColor: _isReturnTrip ? AppTheme.savingsOrange : Colors.redAccent,
          label: _isReturnTrip ? 'STOP / TURNAROUND POINT' : 'DROP-OFF LOCATION',
          value: _destLoc.address,
        ),
      if (!isFlexible && _isReturnTrip)
        ConfirmationDetailRow(
          icon: Icons.replay_rounded,
          iconColor: AppTheme.primaryBlue,
          label: 'RETURN DROP-OFF',
          value: _returnDestLoc.address,
          subtitle: _returnMode == 'scheduled_return' &&
                  _returnScheduledAt != null
              ? 'Scheduled return at ${_returnScheduledAt!.toLocal().toString().substring(0, 16)}'
              : 'Wait & Return · ${_effectiveReturnDistanceKm.toStringAsFixed(1)} km',
        ),
      ConfirmationDetailRow(
        icon: Icons.directions_car_rounded,
        iconColor: AppTheme.primaryBlue,
        label: 'VEHICLE & TRIP TYPE',
        value: _selectedVehicle.name,
        subtitle: isFlexible
            ? 'Flexible Open GPS-Metered Ride'
            : '${_isReturnTrip ? 'Round Trip' : 'One-Way'} · ${_routeMetrics.distanceKm.toStringAsFixed(1)} km · ~${_routeMetrics.estimatedMinutes} mins',
      ),
    ];

    final fareRows = isFlexible
        ? [
            ConfirmationLineItem(
              title: 'Flagfall / Base Fare',
              amountText: 'LKR ${formatLKR(_selectedVehicle.baseFareLKR)}',
            ),
            ConfirmationLineItem(
              title: 'Per-km Meter Rate',
              amountText: 'LKR ${_selectedVehicle.perKmRateLKR}/km',
            ),
            ConfirmationLineItem(
              title: 'Waiting Charge',
              amountText: 'LKR ${_selectedVehicle.perMinWaitLKR}/min',
            ),
          ]
        : _isReturnTrip
            ? [
                ConfirmationLineItem(
                  title:
                      'Outbound (${_effectiveOutboundDistanceKm.toStringAsFixed(1)} km)',
                  amountText: 'LKR ${formatLKR(_effectiveOutboundLegFareLKR)}',
                ),
                ConfirmationLineItem(
                  title:
                      'Return (${_effectiveReturnDistanceKm.toStringAsFixed(1)} km)',
                  amountText: 'LKR ${formatLKR(_effectiveReturnLegFareLKR)}',
                ),
              ]
            : [
                ConfirmationLineItem(
                  title: 'Base Fare (${_selectedVehicle.name})',
                  amountText: 'LKR ${formatLKR(_p2pFare.baseFareLKR)}',
                ),
                ConfirmationLineItem(
                  title:
                      'Distance Fare (${_routeMetrics.distanceKm.toStringAsFixed(1)} km)',
                  amountText: 'LKR ${formatLKR(_p2pFare.distanceChargeLKR)}',
                ),
              ];

    return BookingConfirmationScreen(
      serviceLabel: 'Ride Booking',
      accentColor: AppTheme.primaryBlue,
      serviceIcon: Icons.local_taxi_rounded,
      headline: isFlexible
          ? '${_selectedVehicle.name} · Flexible Open Ride'
          : '${_selectedVehicle.name} · ${_isReturnTrip ? 'Return Trip' : 'Point-to-Point'}',
      subheadline: isFlexible
          ? 'Pickup ${_originLoc.name} · Live GPS meter'
          : '${_originLoc.name} → ${_destLoc.name} (${_routeMetrics.distanceKm.toStringAsFixed(1)} km)',
      routeAndDetailRows: routeRows,
      fareRows: fareRows,
      totalLabel: isFlexible ? 'Minimum Base Fare' : 'Total Estimated Fare',
      totalAmountText: isFlexible
          ? 'LKR ${formatLKR(_selectedVehicle.baseFareLKR)}+'
          : 'LKR ${formatLKR(_p2pFare.totalFareLKR)}',
      paymentMethod: _paymentMethod,
      savingsPreviewText: isFlexible
          ? '+${widget.savingsPct.round()}% Savings credited to your Savings Wallet on trip completion.'
          : '+${widget.savingsPct.round()}% Savings: LKR ${_p2pFare.savingsAllocationLKR} credited on trip completion.',
      errorText: _errorMsg,
      isSubmitting: _isConfirmingPayment,
      onGoBack: () {
        if (!_isConfirmingPayment) {
          setState(() => _showBookingConfirmation = false);
        }
      },
      onConfirmBooking: _handleBookRide,
    );
  }

  Widget _buildConfirmRouteRow({
    required String label,
    required Color labelColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    Widget? trailing,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Row(
        children: [
          SizedBox(
            width: 52,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                color: labelColor,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.primaryText(context),
                  ),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: AppTheme.mutedText(context),
                  ),
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }

  Widget _buildParcelFormSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if ((widget.profile?.savedAddresses ?? []).isNotEmpty) ...[
          SizedBox(
            height: 30,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: widget.profile!.savedAddresses.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, idx) {
                final sa = widget.profile!.savedAddresses[idx];
                return ActionChip(
                  label: Text(
                    '${_mapPinSetsOrigin ? "Pickup" : "Drop"}: ${sa.label}',
                    style: const TextStyle(fontSize: 10),
                  ),
                  onPressed: () {
                    if (sa.lat == null || sa.lng == null) return;
                    final loc = SriLankaLocation(
                      id: 'saved-${sa.id}',
                      name: sa.label,
                      area: sa.city,
                      city: sa.city,
                      address: '${sa.addressLine}, ${sa.city}',
                      lat: sa.lat!,
                      lng: sa.lng!,
                    );
                    setState(() {
                      if (_mapPinSetsOrigin) {
                        _hasManualOriginOverride = true;
                        _gpsOriginOverride = null;
                        _customOriginLocation = loc;
                        _syncPickupTextFromOrigin();
                      } else {
                        _customDestPin = null;
                        _customDestLocation = loc;
                      }
                    });
                    unawaited(_refreshEstimateAndNearby());
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 10),
        ],
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.cardSurface(context),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppTheme.subtleBorder(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Parcel, Sender & Recipient Details',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: AppTheme.primaryText(context),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 32,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _parcelCategories.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, idx) {
                    final cat = _parcelCategories[idx];
                    final sel = _parcelCategory == cat;
                    return ChoiceChip(
                      label: Text(cat, style: const TextStyle(fontSize: 10)),
                      selected: sel,
                      onSelected: (_) {
                        setState(() => _parcelCategory = cat);
                        unawaited(_refreshEstimateAndNearby());
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _parcelDescController,
                style: const TextStyle(fontSize: 12),
                decoration: const InputDecoration(
                  labelText: 'Parcel Description (required)',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _parcelWeightController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => unawaited(_refreshEstimateAndNearby()),
                      style: const TextStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: 'Weight (kg)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _parcelCountController,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => unawaited(_refreshEstimateAndNearby()),
                      style: const TextStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: 'Parcels',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label:
                        const Text('Fragile', style: TextStyle(fontSize: 10)),
                    selected: _isFragile,
                    onSelected: (v) {
                      setState(() => _isFragile = v);
                      unawaited(_refreshEstimateAndNearby());
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _senderNameController,
                      style: const TextStyle(fontSize: 11),
                      decoration: const InputDecoration(
                        labelText: 'Sender Name',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _senderPhoneController,
                      keyboardType: TextInputType.phone,
                      style: const TextStyle(fontSize: 11),
                      decoration: const InputDecoration(
                        labelText: 'Sender Phone',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _recipientNameController,
                      style: const TextStyle(fontSize: 11),
                      decoration: const InputDecoration(
                        labelText: 'Recipient Name',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _recipientPhoneController,
                      keyboardType: TextInputType.phone,
                      style: const TextStyle(fontSize: 11),
                      decoration: const InputDecoration(
                        labelText: 'Recipient Phone',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _pickupInstrController,
                      style: const TextStyle(fontSize: 11),
                      decoration: const InputDecoration(
                        labelText: 'Pickup Instructions',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _deliveryInstrController,
                      style: const TextStyle(fontSize: 11),
                      decoration: const InputDecoration(
                        labelText: 'Delivery Instructions',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _parcelNoteController,
                style: const TextStyle(fontSize: 11),
                decoration: const InputDecoration(
                  labelText: 'Handling Precautions / Notes',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildActiveRideLiveBanner(ActivityBooking trip) {
    final step = switch (trip.status) {
      'Searching' => 1,
      'Confirmed' || 'Preparing' || 'Ready for Pickup' => 2,
      'Rider Assigned' || 'Arrived' => 3,
      'On the Way' || 'Waiting for Return' || 'Return Scheduled' => 4,
      'Completed' || 'Delivered' => 5,
      _ => trip.progressStep,
    };
    const labels = ['Searching', 'Preparing', 'Assigned', 'On the Way', 'Done'];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.darkNavy,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.skyBlue.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'LIVE TRIP · ${trip.status}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: AppTheme.skyBlue,
                      fontSize: 12,
                      fontWeight: FontWeight.w900),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${trip.distanceKm.toStringAsFixed(2)} km · LKR ${formatLKR(trip.totalPaidLKR)}',
                style: const TextStyle(
                    color: AppTheme.foodYellow,
                    fontSize: 12,
                    fontWeight: FontWeight.w900),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            trip.driverOrRider != null
                ? '${trip.driverOrRider!.name} (${trip.driverOrRider!.rating} ★) · ${trip.driverOrRider!.vehicleName} (${trip.driverOrRider!.plateNumber})'
                : 'Dispatching request to nearby online drivers...',
            style: const TextStyle(color: Colors.white, fontSize: 11),
          ),
          if (trip.isReturnTrip && trip.waitFeeLKR > 0) ...[
            const SizedBox(height: 4),
            Text(
              'Waiting Charge: LKR ${formatLKR(trip.waitFeeLKR)} (${trip.waitSeconds ~/ 60}m ${trip.waitSeconds % 60}s)',
              style: const TextStyle(
                  color: AppTheme.foodYellow,
                  fontSize: 11,
                  fontWeight: FontWeight.bold),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: List.generate(5, (idx) {
              final passed = (idx + 1) <= step;
              return Expanded(
                child: Column(
                  children: [
                    Container(
                      height: 4,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: passed ? AppTheme.skyBlue : Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      labels[idx],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 8,
                        fontWeight:
                            passed ? FontWeight.bold : FontWeight.normal,
                        color: passed ? AppTheme.skyBlue : Colors.white54,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildModeTab({
    required String id,
    required String title,
    required String sub,
  }) {
    final isSel = _bookingMode == id;
    return InkWell(
      onTap: () {
        setState(() {
          _bookingMode = id;
          if (id == 'flexible') {
            _showLocationStep = false;
          }
        });
        _refreshEstimateAndNearby();
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: isSel ? AppTheme.primaryBlue : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        alignment: Alignment.center,
        child: Column(
          children: [
            Text(
              title,
              style: TextStyle(
                color: isSel ? Colors.white : AppTheme.slate300,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              sub,
              style: TextStyle(
                color: isSel ? Colors.white70 : AppTheme.slate400,
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildP2PSubTab({
    required bool isParcel,
    required String title,
    required IconData icon,
  }) {
    final isSel = _isParcel == isParcel;
    return InkWell(
      onTap: () {
        setState(() => _isParcel = isParcel);
        _refreshEstimateAndNearby();
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: isSel ? AppTheme.primaryBlue : AppTheme.cardSurface(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: isSel
                  ? AppTheme.primaryBlue
                  : AppTheme.subtleBorder(context)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 16,
                color: isSel ? Colors.white : AppTheme.secondaryText(context)),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isSel ? Colors.white : AppTheme.primaryText(context),
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReceiptModal() {
    final b = widget.activeRide?.id == _completedBookingReceipt?.id
        ? widget.activeRide!
        : _completedBookingReceipt!;
    return Container(
      color: Colors.black54,
      alignment: Alignment.center,
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 88),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.78,
        ),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppTheme.cardSurface(context),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppTheme.subtleBorder(context)),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle,
                            size: 22, color: AppTheme.foodGreen),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Booking Dispatched!',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () =>
                        setState(() => _completedBookingReceipt = null),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('ID: ${b.id} (${b.status})',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryBlue)),
              Text('Service: ${b.title}',
                  style: TextStyle(
                      fontSize: 12, color: AppTheme.secondaryText(context))),
              Text('Route: ${b.subtitle}',
                  style: TextStyle(
                      fontSize: 11, color: AppTheme.mutedText(context))),
              if (_receiptPickupOtp != null || _receiptDeliveryOtp != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_receiptPickupOtp != null)
                        Text(
                          'Pickup Handover OTP: $_receiptPickupOtp',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.primaryBlue,
                          ),
                        ),
                      if (_receiptDeliveryOtp != null)
                        Text(
                          'Recipient Delivery OTP: $_receiptDeliveryOtp',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.foodGreen,
                          ),
                        ),
                      const SizedBox(height: 4),
                      const Text(
                        'Keep these verification OTPs safe. Share Pickup OTP with the rider on arrival and Delivery OTP with your recipient.',
                        style:
                            TextStyle(fontSize: 10, color: AppTheme.slate600),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              ElevatedButton(
                onPressed: () {
                  setState(() => _completedBookingReceipt = null);
                  widget.onGoToActivity();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Track Live in Activity'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
