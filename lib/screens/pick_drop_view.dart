import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show Factory, TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart'
    show EagerGestureRecognizer, OneSequenceGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmap;
import 'package:shared_preferences/shared_preferences.dart';

import '../components/booking_confirmation_screen.dart';
import '../components/glass_ui.dart';
import '../components/shimmer_skeleton.dart';
import '../components/map_theme.dart';
import '../components/visual_assets.dart';
import '../services/api_client.dart';
import '../services/location_service.dart';
import '../services/socket_service.dart';
import '../theme/app_theme.dart';
import '../types/godude.dart';
import '../utils/calculations.dart';

part 'parcel_pickme_flows.dart';

enum _RideLocationField { pickup, stop, drop }

enum _RideFlowStep {
  mapHome,
  locationSearch,
  routeAndVehicles,
  confirmPickup,
  searchingDrivers,
  cancelReasons,
}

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
  final int catalogRevision;
  final double rideSavingsPct;
  final double parcelSavingsPct;
  final ValueChanged<bool>? onModalVisibilityChanged;
  final ValueChanged<ActivityBooking> onBookingCreated;
  final ValueChanged<ActivityBooking>? onBookingUpdated;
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
    this.catalogRevision = 0,
    this.rideSavingsPct = 10.0,
    this.parcelSavingsPct = 10.0,
    this.onModalVisibilityChanged,
    required this.onBookingCreated,
    this.onBookingUpdated,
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
  double get _activeSavingsPct =>
      _isParcel ? widget.parcelSavingsPct : widget.rideSavingsPct;
  late String _originId;
  late String _destinationId;
  late VehicleTypeId _selectedVehicleId;

  // Sequential Ride Booking flow: Step 1 (Map) -> Step 2 (Location Search) -> Step 3 (Route & Vehicles) -> Step 4 (Confirm)
  _RideFlowStep _rideStep = _RideFlowStep.mapHome;
  bool get _showLocationStep =>
      !_isParcel && _rideStep == _RideFlowStep.locationSearch;
  bool _hasSelectedStopOrDrop = false;
  _RideLocationField _activeField = _RideLocationField.drop;

  // Step 1 Map drag / reverse-geocode state
  gmap.GoogleMapController? _step1MapCtrl;
  bool _step1DraggingMap = false;
  LatLngCoord? _step1MapCenter;
  Timer? _step1GeocodeDebounce;
  bool _step1SkipNextCameraIdle = false;

  // Step 4 Confirm Pickup map state
  gmap.GoogleMapController? _confirmMapCtrl;
  bool _confirmDraggingMap = false;
  LatLngCoord? _confirmMapCenter;
  Timer? _confirmGeocodeDebounce;
  bool _confirmSkipNextCameraIdle = false;

  // Step 5 Searching Nearby Drivers radar state
  ActivityBooking? _searchingBooking;
  int _searchingProgressIdx = 0;
  int _searchingPulseStep = 0;
  Timer? _searchingAnimTimer;
  Timer? _searchingPollTimer;
  bool _showSearchingTipCard = true;
  int _searchingTipIdx = 0;
  Set<VehicleTypeId> _selectedMultiVehicles = {};
  bool _isExpandingVehicles = false;
  bool _isRetryingDispatch = false;
  bool _isCopyingShareLink = false;
  String? _searchingFeedbackMsg;

  // Step 6 Cancellation Reasons state
  static const List<String> _cancelReasonOptions = [
    'Changed my mind',
    'Selected the wrong vehicle type',
    'Wait time was too long',
    'Booked by mistake',
    'Other',
  ];
  String? _selectedCancelReason;
  final TextEditingController _otherCancelReasonController =
      TextEditingController();
  bool _isCancellingRide = false;
  bool _showCancelSuccessBanner = false;
  String? _cancelErrorMsg;

  // Step 3 Note, Promo, Friend & Savings Banner UI state
  final TextEditingController _rideNoteController = TextEditingController();
  final TextEditingController _ridePromoController = TextEditingController();
  bool _hideSavingsBanner = false;
  String _friendName = '';
  String _friendPhone = '';
  DateTime? _rideScheduledAt;

  // Return trip field semantics:
  // In Return trip: PICKUP (_originLoc) -> STOP (_stopLoc) -> DROP (_finalDropLoc, auto-populated from _originLoc!)
  String _tripType = 'one_way'; // 'one_way' | 'return'
  String _returnMode =
      'wait_and_return'; // 'wait_and_return' | 'scheduled_return'
  DateTime? _returnScheduledAt;

  LatLngCoord? _gpsOriginOverride;
  LatLngCoord? _customDestPin;
  SriLankaLocation? _customOriginLocation;
  SriLankaLocation?
  _customDestLocation; // Drop (in One Way) or Stop (in Return Trip)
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

  // Parcel PickMe flow state (Delivery Type -> Send/Receive -> Hub -> Stop Details -> Vehicles -> Confirm -> Searching -> Cancel)
  _ParcelFlowStep _parcelStep = _ParcelFlowStep.deliveryType;
  String _parcelDeliveryType = 'instant'; // 'instant' | 'courier'
  String? _parcelDirection; // 'send' | 'receive'
  bool _showParcelDirectionModal = false;
  List<_ParcelDropEntry> _parcelDrops = [_ParcelDropEntry()];
  int _editingParcelStopIdx = 0; // -1 = Pickup, 0..2 = Drop 1..3
  Set<String> _selectedParcelItemTypes = {};
  String _parcelPayerSide = 'sender'; // 'sender' | 'recipient'
  String _parcelPickupNote = '';
  bool _parcelTermsAccepted = true;
  final TextEditingController _parcelStopSearchController =
      TextEditingController();
  final TextEditingController _parcelContactNameCtrl = TextEditingController();
  final TextEditingController _parcelContactPhoneCtrl = TextEditingController();
  final TextEditingController _parcelNoteModalCtrl = TextEditingController();
  final TextEditingController _parcelWeightModalCtrl = TextEditingController();
  final TextEditingController _parcelCountModalCtrl = TextEditingController();
  List<SriLankaLocation> _parcelStopSearchResults = [];
  bool _isSearchingParcelStop = false;
  Timer? _parcelStopSearchDebounce;
  SriLankaLocation? _parcelPendingConfirmLocation;
  bool _parcelConfirmDragging = false;
  bool _parcelConfirmResolving = false;
  Timer? _parcelConfirmDebounce;
  final List<Map<String, String>> _recentParcelContacts = [];

  // Parcel controllers (weight, count & contacts)
  final TextEditingController _senderNameController = TextEditingController();
  final TextEditingController _senderPhoneController = TextEditingController();
  final TextEditingController _recipientNameController =
      TextEditingController();
  final TextEditingController _recipientPhoneController =
      TextEditingController();
  final TextEditingController _parcelWeightController = TextEditingController(
    text: '2.0',
  );
  final TextEditingController _parcelCountController = TextEditingController(
    text: '1',
  );
  Map<String, dynamic>? _parcelServerQuote;
  String? _receiptPickupOtp;
  String? _receiptDeliveryOtp;
  String _paymentMethod = 'Card (PayHere)';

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

  void _updateState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  void _syncModalVisibility() {
    final open =
        _isParcel ||
        _bookingMode == 'p2p' ||
        _showBookingConfirmation ||
        _completedBookingReceipt != null;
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
        .firstWhere(
          (l) => l.id != widget.currentLocation.id,
          orElse: () => widget.locations.last,
        )
        .id;
    _selectedVehicleId =
        (!_isParcel && widget.vehicles.any((v) => v.id == VehicleTypeId.tuktuk))
        ? VehicleTypeId.tuktuk
        : (widget.vehicles.isNotEmpty
              ? widget.vehicles.first.id
              : VehicleTypeId.bike);
    _paymentMethod = 'Cash';
    _senderNameController.text = widget.profile?.fullName ?? '';
    _senderPhoneController.text = widget.profile?.phone ?? '';

    // Start Ride Booking on Step 1 (Full Map + Pickup/Drop Card); Flexible opens Route & Vehicles directly
    _rideStep = (!_isParcel && _bookingMode == 'flexible')
        ? _RideFlowStep.routeAndVehicles
        : _RideFlowStep.mapHome;

    _syncPickupTextFromOrigin();

    final rebook = widget.initialRebookParcel;
    if (rebook != null && rebook.parcelDetails != null) {
      final pd = rebook.parcelDetails!;
      _isParcel = true;
      _bookingMode = 'p2p';
      _rideStep = _RideFlowStep.routeAndVehicles;
      _parcelDeliveryType = 'instant';
      _parcelDirection = 'send';
      _showParcelDirectionModal = false;
      _senderNameController.text = pd['senderName'] as String? ?? '';
      _senderPhoneController.text = pd['senderPhone'] as String? ?? '';
      _recipientNameController.text = pd['recipientName'] as String? ?? '';
      _recipientPhoneController.text = pd['recipientPhone'] as String? ?? '';
      _parcelCountController.text = '${pd['parcelCount'] ?? 1}';
      _parcelWeightController.text = '${pd['weightKg'] ?? 2.0}';
      _selectedParcelItemTypes = {'Other'};
      _parcelDrops = [
        _ParcelDropEntry(
          location: _destLoc,
          contactName: _recipientNameController.text,
          contactPhone: _recipientPhoneController.text,
        ),
      ];
      _parcelStep = _ParcelFlowStep.parcelHub;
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
    _step1GeocodeDebounce?.cancel();
    _confirmGeocodeDebounce?.cancel();
    _parcelStopSearchDebounce?.cancel();
    _parcelConfirmDebounce?.cancel();
    _stopSearchingTimers();
    _parcelStopSearchController.dispose();
    _parcelContactNameCtrl.dispose();
    _parcelContactPhoneCtrl.dispose();
    _parcelNoteModalCtrl.dispose();
    _parcelWeightModalCtrl.dispose();
    _parcelCountModalCtrl.dispose();
    _otherCancelReasonController.dispose();
    _pickupFieldController.dispose();
    _stopFieldController.dispose();
    _dropFieldController.dispose();
    _pickupFocus.dispose();
    _stopFocus.dispose();
    _dropFocus.dispose();
    _rideNoteController.dispose();
    _ridePromoController.dispose();
    _senderNameController.dispose();
    _senderPhoneController.dispose();
    _recipientNameController.dispose();
    _recipientPhoneController.dispose();
    _parcelWeightController.dispose();
    _parcelCountController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant PickDropView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep live searching/assigned booking synced with parent WebSocket updates
    if (_searchingBooking != null) {
      final liveMatch = (widget.activeRide?.id == _searchingBooking!.id)
          ? widget.activeRide
          : widget.recentBookings
                .where((b) => b.id == _searchingBooking!.id)
                .firstOrNull;
      if (liveMatch != null &&
          (liveMatch.status != _searchingBooking!.status ||
              liveMatch.noDriverReason != _searchingBooking!.noDriverReason ||
              liveMatch.driverOrRider?.name !=
                  _searchingBooking!.driverOrRider?.name ||
              liveMatch.vehicleType != _searchingBooking!.vehicleType ||
              liveMatch.totalPaidLKR != _searchingBooking!.totalPaidLKR)) {
        setState(() => _searchingBooking = liveMatch);
        if (liveMatch.status != 'Searching') {
          _stopSearchingTimers();
        }
      }
    }
    if (widget.catalogRevision != oldWidget.catalogRevision ||
        widget.rideSavingsPct != oldWidget.rideSavingsPct ||
        widget.parcelSavingsPct != oldWidget.parcelSavingsPct) {
      // Admin changed settings: drop cached quotes' staleness by re-requesting.
      unawaited(_refreshEstimateAndNearby());
    }
    final oldLoc = oldWidget.currentLocation;
    final newLoc = widget.currentLocation;
    final locationChanged =
        oldLoc.id != newLoc.id ||
        (oldLoc.lat - newLoc.lat).abs() > 0.0001 ||
        (oldLoc.lng - newLoc.lng).abs() > 0.0001;
    if (locationChanged && !_hasManualOriginOverride) {
      setState(() {
        _originId = newLoc.id;
        // Never overwrite an explicitly selected drop-off/stop location when background GPS updates pickup!
        final hasExplicitDrop =
            _hasSelectedStopOrDrop ||
            _customDestLocation != null ||
            _customDestPin != null;
        if (!hasExplicitDrop &&
            _destinationId == _originId &&
            widget.locations.length > 1) {
          _destinationId = widget.locations
              .firstWhere(
                (l) => l.id != _originId,
                orElse: () => widget.locations.last,
              )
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

  Future<void> _autoDetectInitialGpsPickup({
    bool forceManualReset = false,
  }) async {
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
            _pickupGpsNotice = 'Location permission denied. Search and enter your pickup location above or enable GPS.';
          } else if (res.status == GpsFixStatus.serviceDisabled) {
            _pickupGpsNotice = 'Device GPS is off. Turn on Location Services or enter your pickup address manually.';
          } else if (forceManualReset) {
            _pickupGpsNotice =
                res.errorMessage ??
                'Unable to lock GPS. Enter pickup manually.';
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
        _activeSavingsPct,
      );
      final retLeg = calculatePointToPointFare(
        vehicle,
        _returnRouteMetrics.distanceKm,
        false,
        _activeSavingsPct,
      );
      // Waiting charges start at LKR 0 until the driver manually starts the waiting timer at the Stop
      final totalFare = outLeg.totalFareLKR + retLeg.totalFareLKR;
      final savings = calculateSavingsAllocation(
        totalFare,
        savingsPct: _activeSavingsPct,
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
      _activeSavingsPct,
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
        final extra =
            ((pEst['weightSurchargeLKR'] as num?)?.toInt() ?? 0) +
            ((pEst['extraParcelFeeLKR'] as num?)?.toInt() ?? 0);
        return PointToPointFareResult(
          baseFareLKR: (pEst['baseFareLKR'] as num?)?.toInt() ?? 0,
          distanceChargeLKR: (pEst['distanceChargeLKR'] as num?)?.toInt() ?? 0,
          parcelHandlingFeeLKR: handling + extra,
          totalFareLKR: (pEst['totalFareLKR'] as num?)?.toInt() ?? 0,
          savingsAllocationLKR:
              (pEst['savingsCreditLKR'] as num?)?.toInt() ?? 0,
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
        _stopFieldController.text = _hasSelectedStopOrDrop ? _destLoc.name : '';
        _activeField = _RideLocationField.stop;
        if (_showLocationStep) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _stopFocus.requestFocus();
          });
        }
      } else {
        _customReturnDestLocation = null;
        _returnDropOverriddenByUser = false;
        _dropFieldController.text = _hasSelectedStopOrDrop ? _destLoc.name : '';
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
      _inlineSearchDebounce = Timer(
        const Duration(milliseconds: 220),
        () async {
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
        },
      );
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
    final matchesExactCatalogCoords =
        catalogMatch != null &&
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
          _rideStep = _RideFlowStep.routeAndVehicles;
        }
      } else {
        // Explicit Drop override in Return trip
        _returnDestGeocodeSeq++; // Cancel any in-flight return-drop reverse-geocode
        _customReturnDestLocation = picked;
        _returnDropOverriddenByUser = true;
        _dropFieldController.text = picked.name;
        if (autoAdvanceToMap && _hasSelectedStopOrDrop) {
          _rideStep = _RideFlowStep.routeAndVehicles;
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
                        .where(
                          (l) =>
                              l.name.toLowerCase().contains(q.toLowerCase()) ||
                              l.city.toLowerCase().contains(q.toLowerCase()),
                        )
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
                            title: Text(
                              m.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                            subtitle: Text(
                              '${m.address} · ${m.city}',
                              style: const TextStyle(fontSize: 11),
                            ),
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
                  title: Text(
                    sa.label,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  subtitle: Text(
                    '${sa.addressLine}, ${sa.city}',
                    style: const TextStyle(fontSize: 11),
                  ),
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
    _RideLocationField targetField =
        initialField ??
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
        _RideLocationField.stop =>
          _hasSelectedStopOrDrop ? _destLoc : _originLoc,
        _RideLocationField.drop =>
          _isReturnTrip
              ? _returnDestLoc
              : (_hasSelectedStopOrDrop ? _destLoc : _originLoc),
      };
    }

    var pinCoord = LatLngCoord(lat: currentSeed().lat, lng: currentSeed().lng);
    var resolvedPlace = currentSeed();
    bool resolving = false;
    bool isDraggingMap = false;
    bool skipNextCameraIdle = false;
    int modalGeocodeSeq = 0;
    Timer? geocodeDebounce;
    gmap.GoogleMapController? modalMapCtrl;

    if (!mounted) return;
    final confirmed = await showModalBottomSheet<({SriLankaLocation location, _RideLocationField field})>(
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
                geocodeDebounce = Timer(const Duration(milliseconds: 280), () async {
                  try {
                    final geo = await widget.apiClient!.reverseGeocode(
                      lat,
                      lng,
                    );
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
                              style: GodudeMapTheme.styleOf(context),
                              buildingsEnabled: false,
                              initialCameraPosition: gmap.CameraPosition(
                                target: gmap.LatLng(pinCoord.lat, pinCoord.lng),
                                zoom: 16.2,
                              ),
                              gestureRecognizers:
                                  <Factory<OneSequenceGestureRecognizer>>{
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
                                      horizontal: 14,
                                      vertical: 7,
                                    ),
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
                                        color: Colors.white,
                                        width: 3,
                                      ),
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
                                  icon: const Icon(
                                    Icons.arrow_back,
                                    color: AppTheme.slate900,
                                  ),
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
                                        selected:
                                            targetField ==
                                            _RideLocationField.pickup,
                                        onTap: () {
                                          modalGeocodeSeq++;
                                          skipNextCameraIdle = true;
                                          setModalState(() {
                                            targetField =
                                                _RideLocationField.pickup;
                                            final seed = currentSeed();
                                            pinCoord = LatLngCoord(
                                              lat: seed.lat,
                                              lng: seed.lng,
                                            );
                                            resolvedPlace = seed;
                                            resolving = false;
                                          });
                                          modalMapCtrl?.animateCamera(
                                            gmap.CameraUpdate.newLatLng(
                                              gmap.LatLng(
                                                pinCoord.lat,
                                                pinCoord.lng,
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                      if (_isReturnTrip) ...[
                                        const SizedBox(width: 6),
                                        _mapTargetChip(
                                          label: 'Stop',
                                          selected:
                                              targetField ==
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
                                                lng: seed.lng,
                                              );
                                              resolvedPlace = seed;
                                              resolving = false;
                                            });
                                            modalMapCtrl?.animateCamera(
                                              gmap.CameraUpdate.newLatLng(
                                                gmap.LatLng(
                                                  pinCoord.lat,
                                                  pinCoord.lng,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ],
                                      const SizedBox(width: 6),
                                      _mapTargetChip(
                                        label: 'Drop',
                                        selected:
                                            targetField ==
                                            _RideLocationField.drop,
                                        onTap: () {
                                          modalGeocodeSeq++;
                                          skipNextCameraIdle = true;
                                          setModalState(() {
                                            targetField =
                                                _RideLocationField.drop;
                                            final seed = currentSeed();
                                            pinCoord = LatLngCoord(
                                              lat: seed.lat,
                                              lng: seed.lng,
                                            );
                                            resolvedPlace = seed;
                                            resolving = false;
                                          });
                                          modalMapCtrl?.animateCamera(
                                            gmap.CameraUpdate.newLatLng(
                                              gmap.LatLng(
                                                pinCoord.lat,
                                                pinCoord.lng,
                                              ),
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
                              if (!_isAutomatedTest &&
                                  !_useDesktopStaticMap) ...[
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
                                        icon: const Icon(
                                          Icons.add,
                                          size: 20,
                                          color: AppTheme.slate900,
                                        ),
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
                                        icon: const Icon(
                                          Icons.remove,
                                          size: 20,
                                          color: AppTheme.slate900,
                                        ),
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
                                    icon: const Icon(
                                      Icons.my_location_rounded,
                                      color: AppTheme.primaryBlue,
                                    ),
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
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(22),
                      ),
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
      await _applySelectedLocation(confirmed.location, field: confirmed.field);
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
          boxShadow: const [BoxShadow(color: Color(0x18000000), blurRadius: 6)],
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
                  final remote = await widget.apiClient!.searchLocations(
                    raw.trim(),
                  );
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
                        hintText: 'Type address, street, landmark, or business name...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        suffixIcon: searching
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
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
                    if (suggestions.isEmpty &&
                        controller.text.trim().length >= 3)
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
      await _applySelectedLocation(
        picked,
        field: field,
        autoAdvanceToMap: false,
      );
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
              parcelCount: count < 1 ? 1 : count,
              weightKg: weightKg <= 0 ? 1.0 : weightKg,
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

  String? _validateParcelForm() {
    final weight = double.tryParse(_parcelWeightController.text.trim()) ?? 0;
    if (weight <= 0) {
      return 'Enter a valid parcel weight (kg).';
    }
    final count = int.tryParse(_parcelCountController.text.trim()) ?? 0;
    if (count < 1) {
      return 'Enter a valid number of parcels (at least 1).';
    }
    if (_senderNameController.text.trim().length < 2 ||
        _senderPhoneController.text.trim().length < 9) {
      return 'Please enter a valid sender name and Sri Lankan phone number.';
    }
    if (_recipientNameController.text.trim().length < 2 ||
        _recipientPhoneController.text.trim().length < 9) {
      return 'Please enter a valid recipient name and Sri Lankan phone number.';
    }
    return null;
  }

  void _openBookingConfirmation() {
    if (_bookingMode == 'p2p' && _isParcel) {
      final err = _validateParcelForm();
      if (err != null) {
        setState(() => _errorMsg = err);
        return;
      }
    }

    setState(() {
      _errorMsg = null;
      _activeBookingIdempotencyKey ??=
          '${_isParcel ? 'parcel' : 'ride'}-${DateTime.now().microsecondsSinceEpoch}-${_selectedVehicle.id.name}';
      if (!_isParcel && _bookingMode == 'p2p') {
        _rideStep = _RideFlowStep.confirmPickup;
      } else {
        _showBookingConfirmation = true;
      }
    });
  }

  void _startSearchingTimers() {
    _stopSearchingTimers();
    if (_isAutomatedTest) return;
    _searchingAnimTimer = Timer.periodic(const Duration(milliseconds: 900), (
      t,
    ) {
      if (!mounted || _rideStep != _RideFlowStep.searchingDrivers) {
        t.cancel();
        return;
      }
      setState(() {
        _searchingPulseStep = (_searchingPulseStep + 1) % 3;
        _searchingProgressIdx = (_searchingProgressIdx + 1) % 4;
        if (t.tick % 8 == 0) {
          _searchingTipIdx = (_searchingTipIdx + 1) % 2;
        }
      });
    });
    _searchingPollTimer = Timer.periodic(const Duration(seconds: 4), (t) {
      if (!mounted || _rideStep != _RideFlowStep.searchingDrivers) {
        t.cancel();
        return;
      }
      final current = _searchingBooking;
      final api = widget.apiClient;
      if (current == null || api == null || current.status != 'Searching') {
        t.cancel();
        return;
      }
      unawaited(_pollSearchingBooking(current.id));
    });
  }

  void _stopSearchingTimers() {
    _searchingAnimTimer?.cancel();
    _searchingAnimTimer = null;
    _searchingPollTimer?.cancel();
    _searchingPollTimer = null;
  }

  Future<void> _pollSearchingBooking(String bookingId) async {
    final api = widget.apiClient;
    if (api == null) return;
    try {
      final list = await api.fetchBookings();
      if (!mounted) return;
      final fresh = list.where((b) => b.id == bookingId).firstOrNull;
      if (fresh != null) {
        setState(() => _searchingBooking = fresh);
        widget.onBookingUpdated?.call(fresh);
        if (fresh.status != 'Searching') {
          _stopSearchingTimers();
        }
      }
    } catch (_) {}
  }

  Future<void> _retrySearchingDispatch() async {
    final api = widget.apiClient;
    final b = _searchingBooking;
    if (api == null || b == null || _isRetryingDispatch) return;
    setState(() {
      _isRetryingDispatch = true;
      _searchingFeedbackMsg = null;
    });
    try {
      final updated = await api.retryRideDispatch(b.id);
      if (!mounted) return;
      setState(() {
        _isRetryingDispatch = false;
        _searchingBooking = updated;
        _searchingFeedbackMsg =
            updated.noDriverReason ??
            'Re-broadcasting ride request to nearby drivers...';
      });
      widget.onBookingUpdated?.call(updated);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRetryingDispatch = false;
        _searchingFeedbackMsg = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _openSelectMultipleVehiclesSheet() async {
    final b = _searchingBooking;
    final api = widget.apiClient;
    if (b == null || api == null) return;
    final tempSelected = Set<VehicleTypeId>.from(
      _selectedMultiVehicles.isNotEmpty
          ? _selectedMultiVehicles
          : {_selectedVehicleId},
    );
    final ordered = _orderedRideVehicles();

    final confirmed = await showModalBottomSheet<Set<VehicleTypeId>>(
      context: context,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTheme.subtleBorder(ctx),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Select multiple vehicles',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.primaryText(ctx),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Get a ride faster by matching with the nearest available driver across your selected vehicles.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppTheme.mutedText(ctx),
                  ),
                ),
                const SizedBox(height: 12),
                ...ordered.map((v) {
                  final checked = tempSelected.contains(v.id);
                  final est = _serverEstimate?.estimates
                      .where((e) => e.vehicleType == v.id)
                      .firstOrNull;
                  final fare =
                      est?.totalFareLKR ??
                      _calculateFallbackVehicleFare(v).totalFareLKR;
                  final eta = est?.etaMins ?? v.etaMins;
                  return CheckboxListTile(
                    value: checked,
                    activeColor: AppTheme.brandDeepTeal,
                    contentPadding: EdgeInsets.zero,
                    secondary: VehicleIllustration(
                      type: v.id,
                      width: 46,
                      height: 30,
                    ),
                    title: Text(
                      '${_shortVehicleName(v)} · In $eta min',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryText(ctx),
                      ),
                    ),
                    subtitle: Text(
                      'Est. LKR ${formatLKR(fare)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.mutedText(ctx),
                      ),
                    ),
                    onChanged: (val) {
                      setModalState(() {
                        if (val == true) {
                          tempSelected.add(v.id);
                        } else if (tempSelected.length > 1) {
                          tempSelected.remove(v.id);
                        }
                      });
                    },
                  );
                }),
                const SizedBox(height: 12),
                SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    onPressed: tempSelected.isEmpty
                        ? null
                        : () => Navigator.pop(ctx, tempSelected),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.brandDeepTeal,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    child: Text(
                      'Search ${tempSelected.length} Vehicle${tempSelected.length > 1 ? 's' : ''}',
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (confirmed == null || confirmed.isEmpty || !mounted) return;
    setState(() {
      _selectedMultiVehicles = confirmed;
      _isExpandingVehicles = true;
      _searchingFeedbackMsg = null;
    });
    try {
      final updated = await api.expandRideSearchVehicles(
        b.id,
        confirmed.toList(),
      );
      if (!mounted) return;
      setState(() {
        _isExpandingVehicles = false;
        _searchingBooking = updated;
        _searchingFeedbackMsg =
            updated.noDriverReason ??
            'Expanded search across ${confirmed.map((v) => _shortVehicleName(widget.vehicles.firstWhere((o) => o.id == v, orElse: () => widget.vehicles.first))).join(', ')}.';
      });
      widget.onBookingUpdated?.call(updated);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isExpandingVehicles = false;
        _searchingFeedbackMsg = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _copySearchingRideShareLink(ActivityBooking b) async {
    final api = widget.apiClient;
    if (api == null || _isCopyingShareLink) return;
    setState(() => _isCopyingShareLink = true);
    try {
      final res = await api.createBookingShareLink(b.id);
      final url = res['shareUrl'] as String? ?? '';
      if (url.isNotEmpty) {
        await Clipboard.setData(ClipboardData(text: url));
      }
      if (!mounted) return;
      setState(() {
        _isCopyingShareLink = false;
        _searchingFeedbackMsg = 'Share link copied to clipboard!';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isCopyingShareLink = false;
        _searchingFeedbackMsg = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _submitRideCancellation() async {
    final api = widget.apiClient;
    final b = _searchingBooking;
    if (api == null || b == null || _isCancellingRide) return;
    final baseReason = _selectedCancelReason;
    if (baseReason == null || baseReason.isEmpty) return;
    final extra = _otherCancelReasonController.text.trim();
    final finalReason = baseReason == 'Other' && extra.isNotEmpty
        ? 'Other: $extra'
        : baseReason;

    setState(() {
      _isCancellingRide = true;
      _cancelErrorMsg = null;
    });
    try {
      final cancelled = await api.cancelBooking(b.id, reason: finalReason);
      widget.onBookingUpdated?.call(cancelled);
      _stopSearchingTimers();
      if (!mounted) return;
      setState(() {
        _isCancellingRide = false;
        _showCancelSuccessBanner = true;
      });
      if (!_isAutomatedTest) {
        await Future<void>.delayed(const Duration(milliseconds: 900));
      }
      if (!mounted) return;
      setState(() {
        _showCancelSuccessBanner = false;
        _searchingBooking = null;
        _selectedCancelReason = null;
        _otherCancelReasonController.clear();
        _rideStep = _RideFlowStep.routeAndVehicles;
        if (_isParcel) _parcelStep = _ParcelFlowStep.routeAndVehicles;
      });
      unawaited(_refreshEstimateAndNearby());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isCancellingRide = false;
        _cancelErrorMsg = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _handleBookRide() async {
    if (_isConfirmingPayment) return;
    final api = widget.apiClient;
    if (api == null) return;

    if (_bookingMode == 'p2p' && _isParcel) {
      final err = _validateParcelForm();
      if (err != null) {
        setState(() => _errorMsg = err);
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
        final primaryDrop = _parcelDrops.isNotEmpty ? _parcelDrops.first : null;
        final extraDrops = _parcelDrops.length > 1
            ? _parcelDrops
                  .skip(1)
                  .where((d) => d.isComplete)
                  .map(
                    (d) => {
                      'address': d.location!.address,
                      'lat': d.location!.lat,
                      'lng': d.location!.lng,
                      'contactName': d.contactName.trim(),
                      'contactPhone': d.contactPhone.trim(),
                      if (d.note.trim().isNotEmpty) 'note': d.note.trim(),
                      'proofOfDelivery': d.proofOfDelivery,
                    },
                  )
                  .toList()
            : null;
        final composedNote = [
          if (_parcelPickupNote.trim().isNotEmpty)
            'Pickup: ${_parcelPickupNote.trim()}',
          if (primaryDrop != null && primaryDrop.note.trim().isNotEmpty)
            'Drop: ${primaryDrop.note.trim()}',
        ].join(' | ');
        final res = await api.createParcelBooking(
          vehicleType: _selectedVehicle.id,
          senderName: _senderNameController.text.trim(),
          senderPhone: _senderPhoneController.text.trim(),
          pickupAddress: _originLoc.address,
          pickupLat: _originLoc.lat,
          pickupLng: _originLoc.lng,
          recipientName: _recipientNameController.text.trim(),
          recipientPhone: _recipientPhoneController.text.trim(),
          destinationAddress: _destLoc.address,
          destLat: _destLoc.lat,
          destLng: _destLoc.lng,
          parcelCount: int.tryParse(_parcelCountController.text.trim()) ?? 1,
          weightKg: double.tryParse(_parcelWeightController.text.trim()) ?? 2.0,
          paymentMethod: _paymentMethod,
          promoCode: _ridePromoController.text.trim().isNotEmpty
              ? _ridePromoController.text.trim()
              : null,
          idempotencyKey: _activeBookingIdempotencyKey,
          deliveryType: _parcelDeliveryType,
          parcelDirection: _parcelDirection ?? 'send',
          itemTypes: _selectedParcelItemTypes.toList(),
          payerSide: _parcelPayerSide,
          proofOfDeliveryRequired: primaryDrop?.proofOfDelivery ?? false,
          parcelNote: composedNote.isNotEmpty ? composedNote : null,
          additionalDrops: extraDrops,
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
          returnPickupAddress: _isReturnTrip ? _returnOriginLoc.address : null,
          returnPickupLat: _isReturnTrip ? _returnOriginLoc.lat : null,
          returnPickupLng: _isReturnTrip ? _returnOriginLoc.lng : null,
          returnDestinationAddress: _isReturnTrip
              ? _returnDestLoc.address
              : null,
          returnDestLat: _isReturnTrip ? _returnDestLoc.lat : null,
          returnDestLng: _isReturnTrip ? _returnDestLoc.lng : null,
          returnScheduledAt: _isReturnTrip && _returnScheduledAt != null
              ? _returnScheduledAt!.toIso8601String()
              : null,
          parcelNote: _composedRideNote(),
          paymentMethod: _paymentMethod,
          promoCode: _ridePromoController.text.trim().isNotEmpty
              ? _ridePromoController.text.trim()
              : null,
          idempotencyKey: _activeBookingIdempotencyKey,
        );
      }

      widget.socketService?.subscribeToBooking(booking.id);
      widget.onBookingCreated(booking);

      if (!mounted) return;
      final useRadarTracking = _bookingMode == 'p2p';
      setState(() {
        _isConfirmingPayment = false;
        _showBookingConfirmation = false;
        _activeBookingIdempotencyKey = null;
        if (useRadarTracking) {
          _searchingBooking = booking;
          _receiptPickupOtp = pickupOtp;
          _receiptDeliveryOtp = deliveryOtp;
          _selectedMultiVehicles = {_selectedVehicleId};
          _showSearchingTipCard = true;
          _searchingFeedbackMsg = null;
          _searchingProgressIdx = 0;
          if (_isParcel) {
            _parcelStep = _ParcelFlowStep.searchingDrivers;
          } else {
            _rideStep = _RideFlowStep.searchingDrivers;
          }
        } else {
          _completedBookingReceipt = booking;
          _receiptPickupOtp = pickupOtp;
          _receiptDeliveryOtp = deliveryOtp;
        }
      });
      if (useRadarTracking &&
          (booking.status == 'Searching' ||
              booking.status == 'Searching Driver')) {
        _startSearchingTimers();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isConfirmingPayment = false;
        _errorMsg = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  String? _composedRideNote() {
    final parts = <String>[];
    if (_friendName.trim().isNotEmpty) {
      final phone = _friendPhone.trim();
      parts.add(
        phone.isNotEmpty
            ? 'Book for friend: ${_friendName.trim()} ($phone)'
            : 'Book for friend: ${_friendName.trim()}',
      );
    }
    if (_rideScheduledAt != null) {
      parts.add(
        'Scheduled pickup: ${_rideScheduledAt!.toLocal().toString().substring(0, 16)}',
      );
    }
    if (_rideNoteController.text.trim().isNotEmpty) {
      parts.add(_rideNoteController.text.trim());
    }
    return parts.isEmpty ? null : parts.join(' | ');
  }

  String _formatSavingsPct(double pct) {
    return pct == pct.roundToDouble()
        ? pct.round().toString()
        : pct.toStringAsFixed(1);
  }

  String _shortVehicleName(VehicleOption v) {
    switch (v.id) {
      case VehicleTypeId.tuktuk:
        return 'Tuk';
      case VehicleTypeId.bike:
        return 'Bike';
      case VehicleTypeId.car:
        return 'Flex';
    }
  }

  String _vehicleSeatCount(VehicleOption v) {
    switch (v.id) {
      case VehicleTypeId.tuktuk:
        return '2';
      case VehicleTypeId.bike:
        return '1';
      case VehicleTypeId.car:
        return '3';
    }
  }

  String _parcelMaxWeightShort(VehicleOption v) {
    switch (v.id) {
      case VehicleTypeId.bike:
        return '10kg';
      case VehicleTypeId.tuktuk:
        return '35kg';
      case VehicleTypeId.car:
        return '150kg';
    }
  }

  List<VehicleOption> _orderedRideVehicles() {
    final list = List<VehicleOption>.from(widget.vehicles);
    const rank = {
      VehicleTypeId.tuktuk: 0,
      VehicleTypeId.bike: 1,
      VehicleTypeId.car: 2,
    };
    list.sort((a, b) => (rank[a.id] ?? 9).compareTo(rank[b.id] ?? 9));
    return list;
  }

  String _shortPaymentLabel() {
    if (_paymentMethod == 'Cash') return 'Cash';
    if (_paymentMethod.toLowerCase().contains('lankapay')) return 'LankaPay';
    return 'Card';
  }

  void _openLocationSearchStep(_RideLocationField field) {
    setState(() {
      _activeField = field;
      _rideStep = _RideFlowStep.locationSearch;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (field == _RideLocationField.pickup) {
        _pickupFocus.requestFocus();
      } else if (field == _RideLocationField.stop) {
        _stopFocus.requestFocus();
      } else {
        _dropFocus.requestFocus();
      }
    });
  }

  Future<void> _pickRideScheduleTime() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _rideScheduledAt ?? now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 30)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(
        _rideScheduledAt ?? now.add(const Duration(minutes: 30)),
      ),
    );
    if (time == null || !mounted) return;
    setState(() {
      _rideScheduledAt = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  Future<void> _openBookForFriendModal() async {
    final nameCtrl = TextEditingController(text: _friendName);
    final phoneCtrl = TextEditingController(text: _friendPhone);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppTheme.subtleBorder(ctx),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Book for a friend',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: AppTheme.primaryText(ctx),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Share rider name and contact number with the assigned driver.',
              style: TextStyle(fontSize: 12.5, color: AppTheme.mutedText(ctx)),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: nameCtrl,
              decoration: InputDecoration(
                labelText: 'Friend Name',
                hintText: 'e.g. Kasun Perera',
                prefixIcon: const Icon(Icons.person_outline_rounded),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: 'Friend Mobile Number',
                hintText: '07X XXX XXXX',
                prefixIcon: const Icon(Icons.phone_outlined),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                if (_friendName.isNotEmpty)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        setState(() {
                          _friendName = '';
                          _friendPhone = '';
                        });
                        Navigator.pop(ctx);
                      },
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text('Book for Myself'),
                    ),
                  ),
                if (_friendName.isNotEmpty) const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () {
                      setState(() {
                        _friendName = nameCtrl.text.trim();
                        _friendPhone = phoneCtrl.text.trim();
                      });
                      Navigator.pop(ctx);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.brandTeal,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text(
                      'Save Rider',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    phoneCtrl.dispose();
  }

  Future<void> _openQuickRideOptionsSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.subtleBorder(ctx),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Ride Options',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primaryText(ctx),
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: AppTheme.brandSoftMint,
                  child: Icon(
                    Icons.person_outline_rounded,
                    color: AppTheme.brandTeal,
                  ),
                ),
                title: Text(
                  _friendName.isNotEmpty
                      ? 'Booking for $_friendName'
                      : 'Book for a friend',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text('Add passenger name & contact number'),
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_openBookForFriendModal());
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFFEF3C7),
                  child: Icon(Icons.speed_rounded, color: Color(0xFFD97706)),
                ),
                title: const Text(
                  'Flexible Open Ride',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text('GPS metered ride without fixed drop-off'),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() {
                    _bookingMode = 'flexible';
                    _rideStep = _RideFlowStep.routeAndVehicles;
                  });
                  unawaited(_refreshEstimateAndNearby());
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: AppTheme.brandSoftMint,
                  child: Icon(
                    Icons.favorite_border_rounded,
                    color: AppTheme.brandTeal,
                  ),
                ),
                title: const Text(
                  'Saved Addresses',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text('Choose from Home, Work & saved places'),
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_openSavedAddressesPicker());
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openPaymentMethodSheet() async {
    const methods = [
      (
        'Cash',
        Icons.payments_outlined,
        AppTheme.brandTeal,
        'Pay driver directly in cash',
      ),
      (
        'Card (PayHere)',
        Icons.credit_card_rounded,
        AppTheme.brandTeal,
        'Visa / Mastercard via PayHere',
      ),
      (
        'LankaPay QR',
        Icons.qr_code_2_rounded,
        AppTheme.brandTeal,
        'Instant Sri Lanka QR payment',
      ),
    ];
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.subtleBorder(ctx),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Select Payment Method',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primaryText(ctx),
                ),
              ),
              const SizedBox(height: 8),
              ...methods.map((m) {
                final isSelected = _paymentMethod == m.$1;
                return ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  selected: isSelected,
                  selectedTileColor: AppTheme.brandTeal.withValues(alpha: 0.08),
                  leading: Icon(m.$2, color: m.$3),
                  title: Text(
                    m.$1,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(m.$4, style: const TextStyle(fontSize: 12)),
                  trailing: Icon(
                    isSelected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked,
                    color: isSelected
                        ? AppTheme.brandTeal
                        : AppTheme.mutedText(ctx),
                  ),
                  onTap: () {
                    setState(() => _paymentMethod = m.$1);
                    Navigator.pop(ctx);
                  },
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openRideNoteSheet() async {
    final ctrl = TextEditingController(text: _rideNoteController.text);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Add note for driver',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppTheme.primaryText(ctx),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              maxLines: 3,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Landmark, gate number, luggage info...',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            const SizedBox(height: 14),
            ElevatedButton(
              onPressed: () {
                setState(() => _rideNoteController.text = ctrl.text.trim());
                Navigator.pop(ctx);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.brandSunshine,
                foregroundColor: AppTheme.brandDeepTeal,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              child: const Text(
                'Save Note',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
  }

  Future<void> _openRidePromoSheet() async {
    final ctrl = TextEditingController(text: _ridePromoController.text);
    String? promoError;
    bool validating = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Add Promo Code',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primaryText(ctx),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                textCapitalization: TextCapitalization.characters,
                autofocus: true,
                onChanged: (_) {
                  if (promoError != null) {
                    setModalState(() => promoError = null);
                  }
                },
                decoration: InputDecoration(
                  hintText: 'Enter promo code (e.g. GODUDE10)',
                  prefixIcon: const Icon(Icons.confirmation_number_outlined),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              if (promoError != null) ...[
                const SizedBox(height: 8),
                Text(
                  promoError!,
                  style: const TextStyle(
                    color: Colors.redAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  if (_ridePromoController.text.isNotEmpty)
                    Expanded(
                      child: OutlinedButton(
                        onPressed: validating
                            ? null
                            : () {
                                setState(() => _ridePromoController.clear());
                                Navigator.pop(ctx);
                                _refreshEstimateAndNearby();
                              },
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                        ),
                        child: const Text('Remove'),
                      ),
                    ),
                  if (_ridePromoController.text.isNotEmpty)
                    const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: validating
                          ? null
                          : () async {
                              final code = ctrl.text.trim().toUpperCase();
                              if (code.isEmpty) {
                                setState(() => _ridePromoController.clear());
                                Navigator.pop(ctx);
                                _refreshEstimateAndNearby();
                                return;
                              }
                              final api = widget.apiClient;
                              if (api != null) {
                                setModalState(() {
                                  validating = true;
                                  promoError = null;
                                });
                                try {
                                  final estFare = _p2pFare.totalFareLKR
                                      .toDouble();
                                  await api.validateOfferCode(
                                    promoCode: code,
                                    subtotalLKR: estFare,
                                    lat: _originLoc.lat,
                                    lng: _originLoc.lng,
                                  );
                                } catch (e) {
                                  if (ctx.mounted) {
                                    setModalState(() {
                                      validating = false;
                                      promoError = e.toString().replaceFirst(
                                        'Exception: ',
                                        '',
                                      );
                                    });
                                  }
                                  return;
                                }
                              }
                              if (!ctx.mounted) return;
                              setState(() => _ridePromoController.text = code);
                              Navigator.pop(ctx);
                              _refreshEstimateAndNearby();
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.brandTeal,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      child: validating
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text(
                              'Apply Promo',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    ctrl.dispose();
  }

  void _showVehicleFareInfoDialog(VehicleOption v, int totalLkr, int savLkr) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            VehicleIllustration(type: v.id, width: 42, height: 28),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                v.name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _fareInfoRow('Base Fare', 'LKR ${formatLKR(v.baseFareLKR)}'),
            _fareInfoRow('Per km Rate', 'LKR ${v.perKmRateLKR}/km'),
            _fareInfoRow('Waiting Fee', 'LKR ${v.perMinWaitLKR}/min'),
            if (v.surgeMultiplier > 1.0)
              _fareInfoRow(
                'Surge Multiplier',
                '${v.surgeMultiplier.toStringAsFixed(2)}x',
              ),
            const Divider(height: 18),
            _fareInfoRow(
              'Estimated Fare (${_routeMetrics.distanceKm.toStringAsFixed(1)} km)',
              'LKR ${formatLKR(totalLkr)}',
              bold: true,
            ),
            if (_isParcel)
              _fareInfoRow(
                'GoDude Savings (${_formatSavingsPct(_activeSavingsPct)}%)',
                '+LKR ${formatLKR(savLkr)}',
                valueColor: AppTheme.brandTeal,
                bold: true,
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _fareInfoRow(
    String label,
    String value, {
    bool bold = false,
    Color? valueColor,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFloatingCircleButton({
    required IconData icon,
    required VoidCallback onTap,
    String? tooltip,
    Color? iconColor,
  }) {
    final dark = AppTheme.isDark(context);
    return Material(
      color: dark ? AppTheme.cardSurface(context) : Colors.white,
      shape: const CircleBorder(),
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: 0.18),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: tooltip ?? '',
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(
              icon,
              size: 22,
              color: iconColor ?? AppTheme.primaryText(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopRightRideAvatarButton() {
    final dark = AppTheme.isDark(context);
    return Material(
      color: dark ? AppTheme.cardSurface(context) : Colors.white,
      shape: const CircleBorder(),
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: 0.18),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: _openQuickRideOptionsSheet,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Stack(
            alignment: Alignment.center,
            children: [
              const Icon(
                Icons.emoji_people_rounded,
                size: 24,
                color: AppTheme.brandTeal,
              ),
              Positioned(
                left: 8,
                top: 10,
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    color: AppTheme.brandTeal,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Positioned(
                right: 8,
                bottom: 10,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: AppTheme.brandTeal,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _syncModalVisibility();
    // PickMe-style Full Parcel Delivery Flow
    if (_isParcel) {
      return Stack(
        children: [
          _buildParcelPickMeFlow(context),
          if (_completedBookingReceipt != null) _buildReceiptModal(),
        ],
      );
    }
    // Flexible Open Ride continues using its existing booking screen
    if (_bookingMode == 'flexible') {
      return _buildConfirmBookingStep(context);
    }
    // Complete PickMe-style Sequential Ride Booking Flow:
    // 1 (Map Home) -> 2 (Location Search) -> 3 (Route & Vehicles) ->
    // 4 (Confirm Pickup) -> 5 (Searching Nearby Drivers Radar) -> 6 (Cancellation Reasons)
    return Stack(
      children: [
        if (_rideStep == _RideFlowStep.mapHome)
          _buildRideMapHomeStep(context)
        else if (_rideStep == _RideFlowStep.locationSearch)
          _buildPickMeLocationStep(context)
        else if (_rideStep == _RideFlowStep.confirmPickup)
          _buildRideConfirmPickupStep(context)
        else if (_rideStep == _RideFlowStep.searchingDrivers)
          _buildRideSearchingDriversStep(context)
        else if (_rideStep == _RideFlowStep.cancelReasons)
          _buildRideCancelReasonsStep(context)
        else
          _buildRideRouteAndVehiclesStep(context),
        if (_showBookingConfirmation) _buildRideParcelConfirmationStep(),
        if (_completedBookingReceipt != null) _buildReceiptModal(),
      ],
    );
  }

  /// PickMe-style blue "Meet your driver here" pill + dark stem + target ring dot
  Widget _buildMeetDriverPinOverlay({
    required bool dragging,
    String label = 'Meet your driver here',
    double bottomPadding = 120,
  }) {
    return Positioned.fill(
      child: IgnorePointer(
        child: Center(
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomPadding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  transform: Matrix4.translationValues(0, dragging ? -8 : 0, 0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.brandTeal,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white, width: 2.2),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.22),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Text(
                          label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.1,
                          ),
                        ),
                      ),
                      Container(
                        width: 2.8,
                        height: 12,
                        color: AppTheme.brandDeepTeal,
                      ),
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: AppTheme.brandDeepTeal,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 3),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.28),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Center(
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Container(
                  width: dragging ? 16 : 10,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // SCREEN 1: FULL-SCREEN MAP + LATER / GPS + PICKUP / DROP BOTTOM CARD
  // ===========================================================================
  Widget _buildRideMapHomeStep(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final activeTrip = widget.activeRide;
    final pickupLabel = _originLoc.name;
    final dropPlaceholder = !_hasSelectedStopOrDrop;
    final dropLabel = _isReturnTrip
        ? _returnDestLoc.name
        : (dropPlaceholder ? 'Where are you going?' : _destLoc.name);

    return Stack(
      children: [
        // Full-screen interactive map
        Positioned.fill(
          child: (_isAutomatedTest || _useDesktopStaticMap)
              ? LiveRouteMap(
                  height: double.infinity,
                  borderRadius: 0,
                  showOverlays: false,
                  origin: _originLoc,
                  destination: null,
                  vehicleType: _selectedVehicleId,
                  distanceKm: 0.0,
                  etaMins: 0,
                  nearbyDrivers: _nearbyDrivers,
                  onTapMap: (coord) {
                    setState(() {
                      _hasManualOriginOverride = true;
                      _gpsOriginOverride = coord;
                      _customOriginLocation = null;
                    });
                    unawaited(
                      _resolveGpsOrPinAddress(
                        coord.lat,
                        coord.lng,
                        isPickup: true,
                      ),
                    );
                    unawaited(_refreshEstimateAndNearby());
                  },
                )
              : gmap.GoogleMap(
                  style: GodudeMapTheme.styleOf(context),
                  buildingsEnabled: false,
                  initialCameraPosition: gmap.CameraPosition(
                    target: gmap.LatLng(_originLoc.lat, _originLoc.lng),
                    zoom: 16.0,
                  ),
                  myLocationEnabled: _pickupGpsStatus == GpsFixStatus.ok,
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: false,
                  mapToolbarEnabled: false,
                  compassEnabled: false,
                  onMapCreated: (ctrl) => _step1MapCtrl = ctrl,
                  onCameraMoveStarted: () {
                    if (!_step1SkipNextCameraIdle && mounted) {
                      setState(() => _step1DraggingMap = true);
                    }
                  },
                  onCameraMove: (pos) {
                    _step1MapCenter = LatLngCoord(
                      lat: pos.target.latitude,
                      lng: pos.target.longitude,
                    );
                  },
                  onCameraIdle: () {
                    if (_step1SkipNextCameraIdle) {
                      _step1SkipNextCameraIdle = false;
                      return;
                    }
                    if (mounted) {
                      setState(() => _step1DraggingMap = false);
                    }
                    final center = _step1MapCenter;
                    if (center == null) return;
                    _step1GeocodeDebounce?.cancel();
                    _step1GeocodeDebounce = Timer(
                      const Duration(milliseconds: 350),
                      () {
                        if (!mounted) return;
                        setState(() {
                          _hasManualOriginOverride = true;
                          _gpsOriginOverride = center;
                          _customOriginLocation = null;
                        });
                        unawaited(
                          _resolveGpsOrPinAddress(
                            center.lat,
                            center.lng,
                            isPickup: true,
                          ),
                        );
                        unawaited(_refreshEstimateAndNearby());
                      },
                    );
                  },
                ),
        ),

        // Center PickMe "Meet your driver here" pin (matching Screenshot 1)
        _buildMeetDriverPinOverlay(
          dragging: _step1DraggingMap,
          label: 'Meet your driver here',
          bottomPadding: 140,
        ),

        // Top floating Back button + Right ride avatar button
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _buildFloatingCircleButton(
                        icon: Icons.arrow_back_rounded,
                        tooltip: 'Back to Home',
                        onTap: widget.onBackHome,
                      ),
                      _buildTopRightRideAvatarButton(),
                    ],
                  ),
                  if (activeTrip != null) ...[
                    const SizedBox(height: 10),
                    _buildActiveRideLiveBanner(activeTrip),
                  ],
                  if (_pickupGpsNotice != null || _isDetectingPickupGps) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: _buildPickupGpsBanner(context),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),

        // Bottom floating Later pill, GPS recenter button & One way / Return trip Route Card
        Positioned(
          left: 14,
          right: 14,
          bottom: 14,
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // "Later" pill button (bottom-left above card)
                    Material(
                      color: dark
                          ? AppTheme.cardSurface(context)
                          : Colors.white,
                      borderRadius: BorderRadius.circular(24),
                      elevation: 4,
                      shadowColor: Colors.black.withValues(alpha: 0.16),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(24),
                        onTap: _pickRideScheduleTime,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.schedule_rounded,
                                size: 18,
                                color: dark
                                    ? AppTheme.brandSunshine
                                    : const Color(0xFF4B3621),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _rideScheduledAt != null
                                    ? _rideScheduledAt!
                                          .toLocal()
                                          .toString()
                                          .substring(5, 16)
                                    : 'Later',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // GPS Recenter button (bottom-right above card)
                    _buildFloatingCircleButton(
                      icon: Icons.my_location_rounded,
                      tooltip: 'Use Current GPS Location',
                      onTap: () {
                        unawaited(_useCurrentGps());
                        if (_step1MapCtrl != null) {
                          _step1SkipNextCameraIdle = true;
                          unawaited(
                            _step1MapCtrl!.animateCamera(
                              gmap.CameraUpdate.newLatLngZoom(
                                gmap.LatLng(_originLoc.lat, _originLoc.lng),
                                16.0,
                              ),
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Main bottom rounded card (matching Screenshot 1)
                Container(
                  decoration: BoxDecoration(
                    color: dark ? AppTheme.cardSurface(context) : Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.14),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // One way | Return trip* split tabs
                      ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(20),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () => _onSwitchTripType('one_way'),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  color: !_isReturnTrip
                                      ? (dark
                                            ? Colors.white.withValues(
                                                alpha: 0.08,
                                              )
                                            : const Color(0xFFF2F3F5))
                                      : Colors.transparent,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        !_isReturnTrip
                                            ? Icons.check_circle_rounded
                                            : Icons.radio_button_unchecked,
                                        size: 19,
                                        color: !_isReturnTrip
                                            ? AppTheme.primaryText(context)
                                            : AppTheme.mutedText(context),
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          'One way',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: !_isReturnTrip
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: AppTheme.primaryText(
                                              context,
                                            ),
                                          ),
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
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  color: _isReturnTrip
                                      ? (dark
                                            ? Colors.white.withValues(
                                                alpha: 0.08,
                                              )
                                            : const Color(0xFFF2F3F5))
                                      : Colors.transparent,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        _isReturnTrip
                                            ? Icons.check_circle_rounded
                                            : Icons.radio_button_unchecked,
                                        size: 19,
                                        color: _isReturnTrip
                                            ? AppTheme.primaryText(context)
                                            : AppTheme.mutedText(context),
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          'Return trip*',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: _isReturnTrip
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: AppTheme.primaryText(
                                              context,
                                            ),
                                          ),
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

                      // PICKUP / (STOP) / DROP rows
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 10, 12),
                        child: Column(
                          children: [
                            // PICKUP ROW
                            InkWell(
                              key: const ValueKey('ride_step1_pickup_row'),
                              onTap: () => _openLocationSearchStep(
                                _RideLocationField.pickup,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                                child: Row(
                                  children: [
                                    const SizedBox(
                                      width: 56,
                                      child: Text(
                                        'PICKUP',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0095F6),
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        pickupLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w600,
                                          color: AppTheme.primaryText(context),
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Saved Addresses',
                                      constraints: const BoxConstraints(),
                                      padding: const EdgeInsets.all(6),
                                      icon: Icon(
                                        Icons.favorite_border_rounded,
                                        size: 22,
                                        color: AppTheme.primaryText(context),
                                      ),
                                      onPressed: _openSavedAddressesPicker,
                                    ),
                                  ],
                                ),
                              ),
                            ),

                            // Vertical 3 dots + subtle horizontal divider
                            Row(
                              children: [
                                SizedBox(
                                  width: 56,
                                  child: Column(
                                    children: List.generate(
                                      3,
                                      (_) => Container(
                                        margin: const EdgeInsets.symmetric(
                                          vertical: 1.5,
                                        ),
                                        width: 3,
                                        height: 3,
                                        decoration: BoxDecoration(
                                          color: AppTheme.mutedText(context)
                                              .withValues(alpha: 0.5),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Divider(
                                    height: 1,
                                    color: AppTheme.subtleBorder(context),
                                  ),
                                ),
                              ],
                            ),

                            if (_isReturnTrip) ...[
                              InkWell(
                                key: const ValueKey('ride_step1_stop_row'),
                                onTap: () => _openLocationSearchStep(
                                  _RideLocationField.stop,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  child: Row(
                                    children: [
                                      const SizedBox(
                                        width: 56,
                                        child: Text(
                                          'STOP',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFFE59838),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: Text(
                                          _hasSelectedStopOrDrop
                                              ? _destLoc.name
                                              : 'Where are you going?',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w500,
                                            color: _hasSelectedStopOrDrop
                                                ? AppTheme.primaryText(context)
                                                : AppTheme.mutedText(context),
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        constraints: const BoxConstraints(),
                                        padding: const EdgeInsets.all(6),
                                        icon: Icon(
                                          Icons.add_rounded,
                                          size: 24,
                                          color: AppTheme.primaryText(context),
                                        ),
                                        onPressed: () =>
                                            _openLocationSearchStep(
                                              _RideLocationField.stop,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              Row(
                                children: [
                                  SizedBox(
                                    width: 56,
                                    child: Column(
                                      children: List.generate(
                                        3,
                                        (_) => Container(
                                          margin: const EdgeInsets.symmetric(
                                            vertical: 1.5,
                                          ),
                                          width: 3,
                                          height: 3,
                                          decoration: BoxDecoration(
                                            color: AppTheme.mutedText(context)
                                                .withValues(alpha: 0.5),
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Divider(
                                      height: 1,
                                      color: AppTheme.subtleBorder(context),
                                    ),
                                  ),
                                ],
                              ),
                            ],

                            // DROP ROW
                            InkWell(
                              key: const ValueKey('ride_step1_drop_row'),
                              onTap: () => _openLocationSearchStep(
                                _isReturnTrip
                                    ? _RideLocationField.stop
                                    : _RideLocationField.drop,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                                child: Row(
                                  children: [
                                    const SizedBox(
                                      width: 56,
                                      child: Text(
                                        'DROP',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFFE59838),
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        dropLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w500,
                                          color:
                                              (!_isReturnTrip &&
                                                  dropPlaceholder)
                                              ? AppTheme.mutedText(context)
                                              : AppTheme.primaryText(context),
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Enter Drop-off',
                                      constraints: const BoxConstraints(),
                                      padding: const EdgeInsets.all(6),
                                      icon: Icon(
                                        Icons.add_rounded,
                                        size: 24,
                                        color: AppTheme.primaryText(context),
                                      ),
                                      onPressed: () => _openLocationSearchStep(
                                        _isReturnTrip
                                            ? _RideLocationField.stop
                                            : _RideLocationField.drop,
                                      ),
                                    ),
                                  ],
                                ),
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
        ),
      ],
    );
  }

  // ===========================================================================
  // SCREEN 3: ROUTE POLYLINE MAP + SAVINGS BANNER + HORIZONTAL VEHICLES + BOOK NOW
  // ===========================================================================
  Widget _buildRideRouteAndVehiclesStep(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final activeTrip = widget.activeRide;
    final liveDriverCoord =
        activeTrip?.driverOrRider?.lat != null &&
            activeTrip?.driverOrRider?.lng != null
        ? LatLngCoord(
            lat: activeTrip!.driverOrRider!.lat!,
            lng: activeTrip.driverOrRider!.lng!,
          )
        : null;
    final orderedVehicles = _orderedRideVehicles();

    return Container(
      color: dark ? AppTheme.cardSurface(context) : Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Route Map Section with Floating Pickup / Drop Pills
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: LiveRouteMap(
                    height: double.infinity,
                    borderRadius: 0,
                    showOverlays: false,
                    origin: _originLoc,
                    destination: _destLoc,
                    returnDestination: _isReturnTrip ? _returnDestLoc : null,
                    isReturnTrip: _isReturnTrip,
                    vehicleType: _selectedVehicleId,
                    distanceKm: activeTrip != null
                        ? activeTrip.distanceKm
                        : _routeMetrics.distanceKm,
                    etaMins: activeTrip != null
                        ? activeTrip.etaMins
                        : _routeMetrics.estimatedMinutes,
                    isFlexibleMode: false,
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
                  ),
                ),

                // Top floating back & avatar buttons
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _buildFloatingCircleButton(
                                icon: Icons.arrow_back_rounded,
                                tooltip: 'Edit Locations',
                                onTap: () => setState(
                                  () =>
                                      _rideStep = _RideFlowStep.locationSearch,
                                ),
                              ),
                              _buildTopRightRideAvatarButton(),
                            ],
                          ),
                          if (activeTrip != null) ...[
                            const SizedBox(height: 8),
                            _buildActiveRideLiveBanner(activeTrip),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),

                // Floating Drop & Pickup pills over the map (matching Screenshot 3)
                Positioned(
                  left: 12,
                  right: 12,
                  top: 112,
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildMapRoutePill(
                          badgeLabel: 'Drop',
                          badgeColor: AppTheme.brandTeal,
                          locationName: _destLoc.name,
                          onTap: () => _openLocationSearchStep(
                            _isReturnTrip
                                ? _RideLocationField.stop
                                : _RideLocationField.drop,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildMapRoutePill(
                          badgeLabel: 'Pickup',
                          badgeColor: AppTheme.brandTeal,
                          locationName: _originLoc.name,
                          onTap: () => _openLocationSearchStep(
                            _RideLocationField.pickup,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Bottom-right GPS recenter button on map
                Positioned(
                  right: 14,
                  bottom: 14,
                  child: _buildFloatingCircleButton(
                    icon: Icons.my_location_rounded,
                    tooltip: 'Detect Live GPS',
                    onTap: _useCurrentGps,
                  ),
                ),
              ],
            ),
          ),

          // Bottom Vehicle Selection + Payment/Note/Promo Bar + Yellow Book Now Button
          Container(
            color: dark ? AppTheme.cardSurface(context) : Colors.white,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_isReturnTrip)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.softSurface(context),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppTheme.subtleBorder(context),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),

                    // Horizontal Vehicle Cards (Tuk, Bike, Flex — matching Screenshot 3 & Video)
                    if (_isEstimating && _serverEstimate == null)
                      SizedBox(
                        height: 158,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: 3,
                          separatorBuilder: (_, _) => const SizedBox(width: 10),
                          itemBuilder: (_, _) => Container(
                            width: 126,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: dark
                                  ? AppTheme.softSurface(context)
                                  : AppTheme.slate100,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: const [
                                ShimmerBox(
                                  width: 52,
                                  height: 12,
                                  borderRadius: 6,
                                ),
                                ShimmerBox(
                                  width: 64,
                                  height: 38,
                                  borderRadius: 10,
                                ),
                                ShimmerBox(
                                  width: 68,
                                  height: 12,
                                  borderRadius: 6,
                                ),
                                ShimmerBox(
                                  width: 82,
                                  height: 14,
                                  borderRadius: 6,
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    else
                      SizedBox(
                        height: 158,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: orderedVehicles.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 10),
                          itemBuilder: (ctx, i) {
                            final v = orderedVehicles[i];
                            final isSel = _selectedVehicleId == v.id;
                            final est = _serverEstimate?.estimates
                                .where((e) => e.vehicleType == v.id)
                                .firstOrNull;
                            final fallbackFare = _calculateFallbackVehicleFare(
                              v,
                            );
                            final totalLkr =
                                est?.totalFareLKR ?? fallbackFare.totalFareLKR;
                            final savLkr =
                                est?.savingsAllocationLKR ??
                                fallbackFare.savingsAllocationLKR;
                            final eta = est?.etaMins ?? v.etaMins;

                            return InkWell(
                              onTap: () =>
                                  setState(() => _selectedVehicleId = v.id),
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                width: 126,
                                padding: const EdgeInsets.fromLTRB(
                                  8,
                                  10,
                                  8,
                                  10,
                                ),
                                decoration: BoxDecoration(
                                  color: isSel
                                      ? (dark
                                            ? Colors.white.withValues(
                                                alpha: 0.08,
                                              )
                                            : const Color(0xFFF6F7F9))
                                      : (dark
                                            ? AppTheme.cardSurface(context)
                                            : Colors.white),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: isSel
                                        ? (dark
                                              ? Colors.white
                                              : AppTheme.brandDeepTeal)
                                        : AppTheme.subtleBorder(context),
                                    width: isSel ? 1.5 : 1,
                                  ),
                                ),
                                child: Column(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      'In $eta min',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: AppTheme.mutedText(context),
                                      ),
                                    ),
                                    VehicleIllustration(
                                      type: v.id,
                                      width: 64,
                                      height: 38,
                                    ),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          _shortVehicleName(v),
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: AppTheme.primaryText(
                                              context,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        Icon(
                                          Icons.person_outline_rounded,
                                          size: 13,
                                          color: AppTheme.mutedText(context),
                                        ),
                                        Text(
                                          _vehicleSeatCount(v),
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: AppTheme.mutedText(context),
                                          ),
                                        ),
                                      ],
                                    ),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            'LKR ${formatLKR(totalLkr)}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.primaryText(
                                                context,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 3),
                                        InkWell(
                                          onTap: () =>
                                              _showVehicleFareInfoDialog(
                                                v,
                                                totalLkr,
                                                savLkr,
                                              ),
                                          child: const Icon(
                                            Icons.info_outline_rounded,
                                            size: 13,
                                            color: AppTheme.brandTeal,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),

                    const SizedBox(height: 14),

                    // 3-Segment Options Bar: Cash | Add note | Add Promo
                    Container(
                      decoration: BoxDecoration(
                        color: dark
                            ? AppTheme.softSurface(context)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.subtleBorder(context),
                        ),
                      ),
                      child: IntrinsicHeight(
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: _openPaymentMethodSheet,
                                borderRadius: const BorderRadius.horizontal(
                                  left: Radius.circular(12),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 13,
                                    horizontal: 8,
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const Icon(
                                        Icons.payments_outlined,
                                        size: 20,
                                        color: Color(0xFF22C55E),
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          _shortPaymentLabel(),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.primaryText(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            VerticalDivider(
                              width: 1,
                              color: AppTheme.subtleBorder(context),
                            ),
                            Expanded(
                              child: InkWell(
                                onTap: _openRideNoteSheet,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 13,
                                    horizontal: 8,
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.edit_note_rounded,
                                        size: 20,
                                        color: AppTheme.primaryText(context),
                                      ),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: Text(
                                          _rideNoteController.text
                                                  .trim()
                                                  .isNotEmpty
                                              ? 'Note added'
                                              : 'Add note',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: AppTheme.primaryText(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            VerticalDivider(
                              width: 1,
                              color: AppTheme.subtleBorder(context),
                            ),
                            Expanded(
                              child: InkWell(
                                onTap: _openRidePromoSheet,
                                borderRadius: const BorderRadius.horizontal(
                                  right: Radius.circular(12),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 13,
                                    horizontal: 8,
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.confirmation_number_outlined,
                                        size: 18,
                                        color: AppTheme.mutedText(context),
                                      ),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: Text(
                                          _ridePromoController.text
                                                  .trim()
                                                  .isNotEmpty
                                              ? _ridePromoController.text.trim()
                                              : 'Add Promo',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.brandTeal,
                                          ),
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
                    ),

                    const SizedBox(height: 14),

                    // Yellow Book Now CTA -> Opens Confirm Screen (Step 4)
                    SizedBox(
                      height: 52,
                      child: ElevatedButton(
                        key: const ValueKey('pickdrop_review_booking_btn'),
                        onPressed: _isConfirmingPayment
                            ? null
                            : _openBookingConfirmation,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.brandSunshine,
                          foregroundColor: AppTheme.brandDeepTeal,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(28),
                          ),
                        ),
                        child: _isConfirmingPayment
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  color: AppTheme.brandDeepTeal,
                                  strokeWidth: 2.2,
                                ),
                              )
                            : const Text(
                                'Book Now',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                      ),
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

  // ===========================================================================
  // SCREEN 4: CONFIRM YOUR PICKUP (Screenshot 4 & Video 00:29-00:35)
  // ===========================================================================
  Widget _buildRideConfirmPickupStep(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final pickupTitle = _originLoc.name.trim().isNotEmpty
        ? _originLoc.name.trim()
        : _originLoc.address;
    final pickupCity = _originLoc.city.trim().isNotEmpty
        ? _originLoc.city.trim()
        : _originLoc.area;

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Zoomed-in draggable pickup pin map
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: (_isAutomatedTest || _useDesktopStaticMap)
                        ? LiveRouteMap(
                            height: double.infinity,
                            borderRadius: 0,
                            showOverlays: false,
                            origin: _originLoc,
                            destination: null,
                            vehicleType: _selectedVehicleId,
                            distanceKm: 0,
                            etaMins: 0,
                            nearbyDrivers: _nearbyDrivers,
                            onTapMap: (coord) {
                              setState(() {
                                _hasManualOriginOverride = true;
                                _gpsOriginOverride = coord;
                                _customOriginLocation = null;
                              });
                              unawaited(
                                _resolveGpsOrPinAddress(
                                  coord.lat,
                                  coord.lng,
                                  isPickup: true,
                                ),
                              );
                            },
                          )
                        : gmap.GoogleMap(
                            style: GodudeMapTheme.styleOf(context),
                            buildingsEnabled: false,
                            initialCameraPosition: gmap.CameraPosition(
                              target: gmap.LatLng(
                                _originLoc.lat,
                                _originLoc.lng,
                              ),
                              zoom: 17.5,
                            ),
                            myLocationEnabled:
                                _pickupGpsStatus == GpsFixStatus.ok,
                            myLocationButtonEnabled: false,
                            zoomControlsEnabled: false,
                            mapToolbarEnabled: false,
                            compassEnabled: false,
                            onMapCreated: (ctrl) => _confirmMapCtrl = ctrl,
                            onCameraMoveStarted: () {
                              if (!_confirmSkipNextCameraIdle && mounted) {
                                setState(() => _confirmDraggingMap = true);
                              }
                            },
                            onCameraMove: (pos) {
                              _confirmMapCenter = LatLngCoord(
                                lat: pos.target.latitude,
                                lng: pos.target.longitude,
                              );
                            },
                            onCameraIdle: () {
                              if (_confirmSkipNextCameraIdle) {
                                _confirmSkipNextCameraIdle = false;
                                return;
                              }
                              if (mounted) {
                                setState(() => _confirmDraggingMap = false);
                              }
                              final center = _confirmMapCenter;
                              if (center == null) return;
                              _confirmGeocodeDebounce?.cancel();
                              _confirmGeocodeDebounce = Timer(
                                const Duration(milliseconds: 350),
                                () {
                                  if (!mounted) return;
                                  setState(() {
                                    _hasManualOriginOverride = true;
                                    _gpsOriginOverride = center;
                                    _customOriginLocation = null;
                                  });
                                  unawaited(
                                    _resolveGpsOrPinAddress(
                                      center.lat,
                                      center.lng,
                                      isPickup: true,
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                  ),

                  // Center "Meet your driver here" blue pill + pin
                  _buildMeetDriverPinOverlay(
                    dragging: _confirmDraggingMap,
                    label: 'Meet your driver here',
                    bottomPadding: 24,
                  ),

                  // Bottom-left Back + Bottom-right GPS Recenter floating circle buttons
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 16,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Material(
                          key: const ValueKey('confirm_screen_go_back_btn'),
                          color: dark
                              ? AppTheme.cardSurface(context)
                              : Colors.white,
                          shape: const CircleBorder(),
                          elevation: 4,
                          shadowColor: Colors.black.withValues(alpha: 0.18),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: _isConfirmingPayment
                                ? null
                                : () => setState(() {
                                    _errorMsg = null;
                                    if (_isParcel) {
                                      _parcelStep =
                                          _ParcelFlowStep.routeAndVehicles;
                                    } else {
                                      _rideStep =
                                          _RideFlowStep.routeAndVehicles;
                                    }
                                  }),
                            child: SizedBox(
                              width: 44,
                              height: 44,
                              child: Icon(
                                Icons.arrow_back_rounded,
                                size: 22,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                          ),
                        ),
                        _buildFloatingCircleButton(
                          icon: Icons.my_location_rounded,
                          tooltip: 'Recenter Pickup GPS',
                          onTap: () {
                            unawaited(_useCurrentGps());
                            if (_confirmMapCtrl != null) {
                              _confirmSkipNextCameraIdle = true;
                              unawaited(
                                _confirmMapCtrl!.animateCamera(
                                  gmap.CameraUpdate.newLatLngZoom(
                                    gmap.LatLng(_originLoc.lat, _originLoc.lng),
                                    17.5,
                                  ),
                                ),
                              );
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Bottom "Confirm your pickup" sheet (matching Screenshot 4)
            Container(
              decoration: BoxDecoration(
                color: dark ? AppTheme.cardSurface(context) : Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.10),
                    blurRadius: 16,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Confirm your pickup',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.softSurface(context),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: AppTheme.subtleBorder(context),
                              ),
                            ),
                            child: Text(
                              '${_shortVehicleName(_selectedVehicle)} · LKR ${formatLKR(_p2pFare.totalFareLKR)} · ${_shortPaymentLabel()}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: AppTheme.brandTeal.withValues(
                                alpha: dark ? 0.22 : 0.12,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.location_on_rounded,
                              color: AppTheme.brandTeal,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  pickupTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.primaryText(context),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  pickupCity,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: AppTheme.mutedText(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (_errorMsg != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.red.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: Colors.red.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Text(
                            _errorMsg!,
                            style: const TextStyle(
                              color: Colors.redAccent,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 52,
                        child: ElevatedButton(
                          key: const ValueKey('confirm_booking_submit_btn'),
                          onPressed: _isConfirmingPayment
                              ? null
                              : _handleBookRide,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.brandTeal,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor: AppTheme.brandTeal
                                .withValues(alpha: 0.55),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(28),
                            ),
                          ),
                          child: const Text(
                            'CONFIRM PICKUP',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),

        // Centered PickMe loading spinner card while dispatching (Video 00:35)
        if (_isConfirmingPayment)
          Positioned.fill(
            child: Container(
              color: Colors.black.withValues(alpha: 0.28),
              alignment: Alignment.center,
              child: Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  color: dark ? AppTheme.cardSurface(context) : Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.2),
                      blurRadius: 18,
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: const SizedBox(
                  width: 30,
                  height: 30,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.8,
                    color: AppTheme.brandDeepTeal,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  // ===========================================================================
  // SCREEN 5: SEARCHING NEARBY DRIVERS RADAR (Screenshot 5 & Video 00:36-00:55)
  // ===========================================================================
  Widget _buildRideSearchingDriversStep(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final booking = _searchingBooking;
    final pickupCoord =
        (booking?.pickupLat != null && booking?.pickupLng != null)
        ? LatLngCoord(lat: booking!.pickupLat!, lng: booking.pickupLng!)
        : LatLngCoord(lat: _originLoc.lat, lng: _originLoc.lng);
    final pickupLoc = SriLankaLocation(
      id: 'searching_pickup',
      name: booking?.pickupAddress ?? _originLoc.name,
      area: _originLoc.area,
      city: _originLoc.city,
      address: booking?.pickupAddress ?? _originLoc.address,
      lat: pickupCoord.lat,
      lng: pickupCoord.lng,
    );
    final isStillSearching =
        booking == null ||
        booking.status == 'Searching' ||
        booking.status == 'Searching Driver';
    final outerScale = [1.0, 1.18, 1.34][_searchingPulseStep % 3];
    final outerRadiusMeters = [850.0, 1150.0, 1450.0][_searchingPulseStep % 3];

    final tipMessages = [
      'Hassle-free payments! Pay cleanly via Cash, Card, or LankaPay QR on GoDude.',
      'Verified Sri Lankan drivers with live GPS tracking and instant shareable trip links.',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top Radar Map Section
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: (_isAutomatedTest || _useDesktopStaticMap)
                    ? LiveRouteMap(
                        height: double.infinity,
                        borderRadius: 0,
                        showOverlays: false,
                        origin: pickupLoc,
                        destination: null,
                        vehicleType: _selectedVehicleId,
                        distanceKm: 0,
                        etaMins: 0,
                        nearbyDrivers: _nearbyDrivers,
                        liveDriverPosition:
                            booking?.driverOrRider?.lat != null &&
                                booking?.driverOrRider?.lng != null
                            ? LatLngCoord(
                                lat: booking!.driverOrRider!.lat!,
                                lng: booking.driverOrRider!.lng!,
                              )
                            : null,
                      )
                    : gmap.GoogleMap(
                        style: GodudeMapTheme.styleOf(context),
                        buildingsEnabled: false,
                        initialCameraPosition: gmap.CameraPosition(
                          target: gmap.LatLng(pickupCoord.lat, pickupCoord.lng),
                          zoom: 14.2,
                        ),
                        myLocationEnabled: false,
                        myLocationButtonEnabled: false,
                        zoomControlsEnabled: false,
                        mapToolbarEnabled: false,
                        compassEnabled: false,
                        circles: isStillSearching
                            ? {
                                gmap.Circle(
                                  circleId: const gmap.CircleId('radar_outer'),
                                  center: gmap.LatLng(
                                    pickupCoord.lat,
                                    pickupCoord.lng,
                                  ),
                                  radius: outerRadiusMeters,
                                  fillColor: const Color(0xFFF59E0B)
                                      .withValues(alpha: 0.16),
                                  strokeWidth: 0,
                                ),
                                gmap.Circle(
                                  circleId: const gmap.CircleId('radar_inner'),
                                  center: gmap.LatLng(
                                    pickupCoord.lat,
                                    pickupCoord.lng,
                                  ),
                                  radius: 380,
                                  fillColor: const Color(0xFFF59E0B)
                                      .withValues(alpha: 0.36),
                                  strokeWidth: 0,
                                ),
                              }
                            : const {},
                      ),
              ),

              // Visual concentric radar rings & Pickup pill overlay (matches Screenshot 5)
              if (isStillSearching)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Center(
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (_isAutomatedTest || _useDesktopStaticMap) ...[
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 700),
                              width: 220 * outerScale,
                              height: 220 * outerScale,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFFF59E0B)
                                    .withValues(alpha: 0.17),
                              ),
                            ),
                            Container(
                              width: 96,
                              height: 96,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFFF59E0B)
                                    .withValues(alpha: 0.38),
                              ),
                            ),
                          ],
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.brandTeal,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.2,
                                      ),
                                      blurRadius: 8,
                                      offset: const Offset(0, 3),
                                    ),
                                  ],
                                ),
                                child: const Text(
                                  'Pickup',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                width: 14,
                                height: 14,
                                decoration: BoxDecoration(
                                  color: AppTheme.brandTeal,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // Top Floating Bar: Back | Book Another Ride | Cancel (Video 00:37-00:55)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _buildFloatingCircleButton(
                          icon: Icons.arrow_back_rounded,
                          tooltip: 'View Activity',
                          onTap: () {
                            _stopSearchingTimers();
                            widget.onGoToActivity();
                          },
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Material(
                            color: AppTheme.brandDeepTeal,
                            borderRadius: BorderRadius.circular(22),
                            elevation: 4,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(22),
                              onTap: () {
                                _stopSearchingTimers();
                                setState(() {
                                  _searchingBooking = null;
                                  _hasSelectedStopOrDrop = false;
                                  _customDestLocation = null;
                                  _customDestPin = null;
                                  _dropFieldController.clear();
                                  if (_isParcel) {
                                    _parcelStep = _ParcelFlowStep.deliveryType;
                                  } else {
                                    _rideStep = _RideFlowStep.mapHome;
                                  }
                                });
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                child: Text(
                                  _isParcel
                                      ? 'Book Another Parcel'
                                      : 'Book Another Ride',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (isStillSearching)
                          Material(
                            key: const ValueKey('ride_searching_cancel_btn'),
                            color: dark
                                ? AppTheme.cardSurface(context)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(22),
                            elevation: 4,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(22),
                              onTap: () {
                                setState(() {
                                  _selectedCancelReason = null;
                                  _cancelErrorMsg = null;
                                  if (_isParcel) {
                                    _parcelStep = _ParcelFlowStep.cancelReasons;
                                  } else {
                                    _rideStep = _RideFlowStep.cancelReasons;
                                  }
                                });
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                child: Text(
                                  'Cancel',
                                  style: TextStyle(
                                    color: AppTheme.primaryText(context),
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          )
                        else
                          const SizedBox(width: 44),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Bottom Searching / Driver Found Card
        Container(
          decoration: BoxDecoration(
            color: dark ? AppTheme.cardSurface(context) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 18,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
              child: isStillSearching
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Optional dismissible tip card (Video 00:41-00:49)
                        if (_showSearchingTipCard) ...[
                          Container(
                            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: dark
                                  ? const Color(0xFF14532D)
                                        .withValues(alpha: 0.32)
                                  : AppTheme.brandSoftMint,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: AppTheme.brandTeal.withValues(
                                  alpha: 0.25,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                VehicleIllustration(
                                  type: _selectedVehicleId,
                                  width: 44,
                                  height: 28,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    tipMessages[_searchingTipIdx %
                                        tipMessages.length],
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: dark
                                          ? const Color(0xFFD1FAE5)
                                          : const Color(0xFF065F46),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(4),
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: AppTheme.mutedText(context),
                                  ),
                                  onPressed: () => setState(
                                    () => _showSearchingTipCard = false,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        // Headline + circular search avatar badge (Screenshot 5)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Searching nearby\ndrivers...',
                                    style: TextStyle(
                                      fontSize: 20,
                                      height: 1.2,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                  if (booking != null) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      '${booking.id} · ${_shortVehicleName(_selectedVehicle)} · LKR ${formatLKR(booking.totalPaidLKR)}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: AppTheme.mutedText(context),
                                      ),
                                    ),
                                  ],
                                  if (_isParcel &&
                                      (_receiptPickupOtp != null ||
                                          _receiptDeliveryOtp != null)) ...[
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        if (_receiptPickupOtp != null)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFD5F1F3),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              'Pickup OTP: $_receiptPickupOtp',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w800,
                                                color: AppTheme.brandTealDark,
                                              ),
                                            ),
                                          ),
                                        if (_receiptDeliveryOtp != null)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: AppTheme.brandSoftMint,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              'Delivery OTP: $_receiptDeliveryOtp',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w800,
                                                color: AppTheme.brandTealDark,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Container(
                                  width: 52,
                                  height: 52,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: AppTheme.subtleBorder(context),
                                      width: 2,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.person_outline_rounded,
                                    size: 28,
                                    color: AppTheme.mutedText(context),
                                  ),
                                ),
                                Positioned(
                                  right: -2,
                                  bottom: -2,
                                  child: Container(
                                    width: 22,
                                    height: 22,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFEF3C7),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: dark
                                            ? AppTheme.cardSurface(context)
                                            : Colors.white,
                                        width: 2,
                                      ),
                                    ),
                                    child: const Icon(
                                      Icons.search_rounded,
                                      size: 13,
                                      color: Color(0xFFD97706),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),

                        const SizedBox(height: 14),

                        // 4-segment search progress: each bar fills in turn (PickMe style)
                        _SequentialSegmentBar(
                          segments: 4,
                          dark: dark,
                          animate: !_isAutomatedTest,
                        ),

                        if (booking?.noDriverReason != null ||
                            _searchingFeedbackMsg != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: booking?.noDriverReason != null
                                  ? const Color(0xFFFFF7ED)
                                  : AppTheme.softSurface(context),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: booking?.noDriverReason != null
                                    ? const Color(0xFFFDBA74)
                                    : AppTheme.subtleBorder(context),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    booking?.noDriverReason ??
                                        _searchingFeedbackMsg!,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: booking?.noDriverReason != null
                                          ? const Color(0xFF9A3412)
                                          : AppTheme.primaryText(context),
                                    ),
                                  ),
                                ),
                                if (booking?.noDriverReason != null) ...[
                                  const SizedBox(width: 8),
                                  TextButton(
                                    onPressed: _isRetryingDispatch
                                        ? null
                                        : _retrySearchingDispatch,
                                    child: Text(
                                      _isRetryingDispatch
                                          ? 'Retrying...'
                                          : 'Retry',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],

                        const SizedBox(height: 14),

                        // "Get a ride 2x faster · Select multiple vehicles" bar (Video 00:41-00:55)
                        Container(
                          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                          decoration: BoxDecoration(
                            color: dark
                                ? const Color(0xFF422006)
                                      .withValues(alpha: 0.45)
                                : const Color(0xFFFFF8E7),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: const Color(0xFFF59E0B)
                                  .withValues(alpha: 0.28),
                            ),
                          ),
                          child: Row(
                            children: [
                              VehicleIllustration(
                                type: VehicleTypeId.tuktuk,
                                width: 38,
                                height: 24,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _isParcel
                                          ? 'Get a delivery 2x faster'
                                          : 'Get a ride 2x faster',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.primaryText(context),
                                      ),
                                    ),
                                    Text(
                                      'Select multiple vehicles',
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
                              const SizedBox(width: 8),
                              ElevatedButton(
                                key: const ValueKey(
                                  'ride_select_multiple_vehicles_btn',
                                ),
                                onPressed: _isExpandingVehicles
                                    ? null
                                    : _openSelectMultipleVehiclesSheet,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.brandDeepTeal,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: _isExpandingVehicles
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Text(
                                        'Select vehicles',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    booking.status == 'Rider Assigned'
                                        ? 'Driver is on the way!'
                                        : booking.status,
                                    style: TextStyle(
                                      fontSize: 19,
                                      fontWeight: FontWeight.w900,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    booking.driverOrRider != null
                                        ? '${booking.driverOrRider!.name} ★ ${booking.driverOrRider!.rating.toStringAsFixed(1)} · ${booking.driverOrRider!.plateNumber}'
                                        : booking.id,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.mutedText(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.brandTeal.withValues(
                                  alpha: 0.14,
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                'LKR ${formatLKR(booking.totalPaidLKR)}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w900,
                                  color: AppTheme.brandTealDark,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (_searchingFeedbackMsg != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            _searchingFeedbackMsg!,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryBlue,
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _isCopyingShareLink
                                    ? null
                                    : () =>
                                          _copySearchingRideShareLink(booking),
                                icon: const Icon(Icons.copy_rounded, size: 16),
                                label: const Text(
                                  'Copy Share Link',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppTheme.primaryBlue,
                                  side: const BorderSide(
                                    color: AppTheme.primaryBlue,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(24),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: ElevatedButton(
                                onPressed: () {
                                  _stopSearchingTimers();
                                  widget.onGoToActivity();
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.brandTeal,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(24),
                                  ),
                                ),
                                child: const Text(
                                  'Track Live Trip',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // SCREEN 6: CANCELLATION REASONS (Video 00:56-01:09)
  // ===========================================================================
  Widget _buildRideCancelReasonsStep(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final canSubmit = _selectedCancelReason != null && !_isCancellingRide;

    return Container(
      color: dark ? AppTheme.cardSurface(context) : Colors.white,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Green top toast bar on successful cancellation (Video 01:03-01:05)
            if (_showCancelSuccessBanner)
              Container(
                color: const Color(0xFF1E8E3E),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Successfully cancelled!',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // Header AppBar
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(
                      Icons.arrow_back_rounded,
                      color: AppTheme.primaryText(context),
                    ),
                    onPressed: _isCancellingRide
                        ? null
                        : () => setState(() {
                            if (_isParcel) {
                              _parcelStep = _ParcelFlowStep.searchingDrivers;
                            } else {
                              _rideStep = _RideFlowStep.searchingDrivers;
                            }
                          }),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Cancellation reasons',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
              child: Text(
                'Tell us why you are cancelling this trip so we can improve our service',
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.4,
                  color: AppTheme.mutedText(context),
                ),
              ),
            ),

            Expanded(
              child: ListView(
                children: [
                  ..._cancelReasonOptions.map((reason) {
                    final selected = _selectedCancelReason == reason;
                    return Column(
                      children: [
                        InkWell(
                          onTap: _isCancellingRide
                              ? null
                              : () => setState(
                                  () => _selectedCancelReason = reason,
                                ),
                          child: Container(
                            color: selected
                                ? (dark
                                      ? Colors.white.withValues(alpha: 0.10)
                                      : AppTheme.slate100)
                                : Colors.transparent,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 17,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    reason,
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                ),
                                if (selected)
                                  Icon(
                                    Icons.check_rounded,
                                    size: 20,
                                    color: AppTheme.mutedText(context),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        Divider(
                          height: 1,
                          indent: 20,
                          endIndent: 20,
                          color: AppTheme.subtleBorder(context),
                        ),
                      ],
                    );
                  }),
                  if (_selectedCancelReason == 'Other')
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                      child: TextField(
                        controller: _otherCancelReasonController,
                        maxLines: 2,
                        decoration: InputDecoration(
                          hintText: 'Optional: tell us more...',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  if (_cancelErrorMsg != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                      child: Text(
                        _cancelErrorMsg!,
                        style: const TextStyle(
                          color: Colors.redAccent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: SizedBox(
                height: 52,
                child: ElevatedButton(
                  key: const ValueKey('ride_cancel_submit_btn'),
                  onPressed: canSubmit ? _submitRideCancellation : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.brandSunshine,
                    foregroundColor: AppTheme.brandDeepTeal,
                    disabledBackgroundColor: dark
                        ? Colors.white.withValues(alpha: 0.12)
                        : AppTheme.slate200,
                    disabledForegroundColor: AppTheme.mutedText(context),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(28),
                    ),
                  ),
                  child: _isCancellingRide
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: AppTheme.brandDeepTeal,
                          ),
                        )
                      : const Text(
                          'Submit',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMapRoutePill({
    required String badgeLabel,
    required Color badgeColor,
    required String locationName,
    required VoidCallback onTap,
  }) {
    final dark = AppTheme.isDark(context);
    return Material(
      color: dark ? AppTheme.cardSurface(context) : Colors.white,
      borderRadius: BorderRadius.circular(24),
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: 0.16),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(5, 5, 12, 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: badgeColor,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  badgeLabel,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  locationName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.primaryText(context),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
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

    return Material(
      color: AppTheme.cardSurface(context),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 60),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top PickMe-styled Bar with "Book for a friend" pill + Skip (Screenshot 2)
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
                      onPressed: () {
                        setState(() => _rideStep = _RideFlowStep.mapHome);
                      },
                    ),
                    Expanded(
                      child: Center(
                        child: InkWell(
                          onTap: _openBookForFriendModal,
                          borderRadius: BorderRadius.circular(24),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.brandTeal,
                              borderRadius: BorderRadius.circular(24),
                              boxShadow: [
                                BoxShadow(
                                  color: AppTheme.brandTeal.withValues(
                                    alpha: 0.25,
                                  ),
                                  blurRadius: 8,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.person_outline_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                                const SizedBox(width: 7),
                                Flexible(
                                  child: Text(
                                    _friendName.isNotEmpty
                                        ? 'For $_friendName'
                                        : 'Book for a friend',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('ride_step2_skip_btn'),
                      onPressed: () {
                        setState(
                          () => _rideStep = _RideFlowStep.routeAndVehicles,
                        );
                        unawaited(_refreshEstimateAndNearby());
                      },
                      child: Text(
                        'Skip',
                        style: TextStyle(
                          color: AppTheme.mutedText(context),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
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
                                  : AppTheme.slate100)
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
                                  : AppTheme.slate100)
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
                          icon: const Icon(
                            Icons.my_location_rounded,
                            size: 17,
                            color: AppTheme.primaryBlue,
                          ),
                          onPressed: _useCurrentGps,
                        ),
                        IconButton(
                          tooltip: 'Clear Pickup',
                          constraints: const BoxConstraints(),
                          padding: const EdgeInsets.all(6),
                          icon: Icon(
                            Icons.close,
                            size: 18,
                            color: AppTheme.primaryText(context),
                          ),
                          onPressed: () {
                            _pickupFieldController.clear();
                            _onInlineQueryChanged(
                              _RideLocationField.pickup,
                              '',
                            );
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
                              icon: Icon(
                                Icons.close,
                                size: 18,
                                color: AppTheme.primaryText(context),
                              ),
                              onPressed: () {
                                setState(() {
                                  _stopFieldController.clear();
                                  _hasSelectedStopOrDrop = false;
                                  _customDestLocation = null;
                                  _customDestPin = null;
                                });
                                _onInlineQueryChanged(
                                  _RideLocationField.stop,
                                  '',
                                );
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
                                  icon: const Icon(
                                    Icons.restart_alt_rounded,
                                    size: 18,
                                    color: AppTheme.primaryBlue,
                                  ),
                                  onPressed: () {
                                    setState(() {
                                      _customReturnDestLocation = null;
                                      _returnDropOverriddenByUser = false;
                                      _dropFieldController.text =
                                          _originLoc.name;
                                    });
                                    unawaited(_refreshEstimateAndNearby());
                                  },
                                )
                              : null)
                        : (_dropFieldController.text.isNotEmpty
                              ? IconButton(
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(6),
                                  icon: Icon(
                                    Icons.close,
                                    size: 18,
                                    color: AppTheme.primaryText(context),
                                  ),
                                  onPressed: () {
                                    setState(() {
                                      _dropFieldController.clear();
                                      _hasSelectedStopOrDrop = false;
                                      _customDestLocation = null;
                                      _customDestPin = null;
                                    });
                                    _onInlineQueryChanged(
                                      _RideLocationField.drop,
                                      '',
                                    );
                                    _dropFocus.requestFocus();
                                  },
                                )
                              : IconButton(
                                  tooltip: 'Select on Map',
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(6),
                                  icon: Icon(
                                    Icons.add,
                                    size: 22,
                                    color: AppTheme.primaryText(context),
                                  ),
                                  onPressed: () => _openSetLocationOnMapPicker(
                                    initialField: _RideLocationField.drop,
                                  ),
                                )),
                  ),
                ],
              ),
            ),

            if (_pickupGpsNotice != null || _isDetectingPickupGps)
              _buildPickupGpsBanner(context),

            // Live Autocomplete Results (when user types in Pickup / Stop / Drop)
            if (_showInlineResults) ...[
              if (_isSearchingInline)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: CardListSkeleton(count: 3),
                )
              else if (_inlineSuggestions.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'No matching Sri Lankan locations found. Try another street or town, or choose "Set location on map" below.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.mutedText(context),
                    ),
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
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      leading: const CircleAvatar(
                        radius: 18,
                        backgroundColor: AppTheme.brandSoftMint,
                        child: Icon(
                          Icons.location_on_rounded,
                          size: 20,
                          color: AppTheme.brandTeal,
                        ),
                      ),
                      title: Text(
                        loc.name,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      subtitle:
                          loc.address.isNotEmpty && loc.address != loc.name
                          ? Text(
                              loc.address.contains(loc.city)
                                  ? loc.address
                                  : '${loc.address}, ${loc.city}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.mutedText(context),
                              ),
                            )
                          : null,
                      trailing: Icon(
                        Icons.person_pin_circle_outlined,
                        size: 22,
                        color: AppTheme.primaryText(context),
                      ),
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 15,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: AppTheme.subtleBorder(context)),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.favorite_border_rounded,
                        size: 20,
                        color: AppTheme.primaryText(context),
                      ),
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
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: AppTheme.mutedText(context),
                      ),
                    ],
                  ),
                ),
              ),

              InkWell(
                onTap: () =>
                    _openSetLocationOnMapPicker(initialField: _activeField),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 15,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: AppTheme.subtleBorder(context)),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.pin_drop_outlined,
                        size: 20,
                        color: AppTheme.primaryText(context),
                      ),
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
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: AppTheme.mutedText(context),
                      ),
                    ],
                  ),
                ),
              ),

              // Add Home / Home
              InkWell(
                onTap: () => _handleHomeOrWorkTap('Home'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 17,
                        backgroundColor: const Color(0xFFFEF3C7),
                        child: const Icon(
                          Icons.home_outlined,
                          size: 18,
                          color: Color(0xFFD97706),
                        ),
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 17,
                        backgroundColor: const Color(0xFFFEF3C7),
                        child: const Icon(
                          Icons.work_outline_rounded,
                          size: 18,
                          color: Color(0xFFD97706),
                        ),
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
                    final target =
                        _isReturnTrip && _activeField == _RideLocationField.drop
                        ? _RideLocationField.drop
                        : (_isReturnTrip &&
                                  _activeField != _RideLocationField.pickup
                              ? _RideLocationField.stop
                              : _activeField);
                    _applySelectedLocation(recent, field: target);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 17,
                          backgroundColor: const Color(0xFFFEF3C7),
                          child: const Icon(
                            Icons.history_rounded,
                            size: 18,
                            color: Color(0xFFD97706),
                          ),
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
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: AppTheme.mutedText(context),
                        ),
                      ],
                    ),
                  ),
                ),

              // Popular Sri Lankan Destinations (orange pin style matching Screenshot 2)
              for (final loc
                  in widget.locations
                      .where((l) => l.id != _originLoc.id)
                      .take(6))
                Column(
                  children: [
                    Divider(height: 1, color: AppTheme.subtleBorder(context)),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 2,
                      ),
                      leading: const CircleAvatar(
                        radius: 18,
                        backgroundColor: AppTheme.brandSoftMint,
                        child: Icon(
                          Icons.location_on_rounded,
                          size: 20,
                          color: AppTheme.brandTeal,
                        ),
                      ),
                      title: Text(
                        loc.name,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      subtitle: Text(
                        loc.address.isNotEmpty ? loc.address : loc.city,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.mutedText(context),
                        ),
                      ),
                      trailing: Icon(
                        Icons.person_pin_circle_outlined,
                        size: 21,
                        color: AppTheme.primaryText(context),
                      ),
                      onTap: () {
                        final target =
                            _isReturnTrip &&
                                _activeField == _RideLocationField.drop
                            ? _RideLocationField.drop
                            : (_isReturnTrip &&
                                      _activeField != _RideLocationField.pickup
                                  ? _RideLocationField.stop
                                  : _activeField);
                        _applySelectedLocation(loc, field: target);
                      },
                    ),
                  ],
                ),

              if (_hasSelectedStopOrDrop)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: ElevatedButton.icon(
                    onPressed: () {
                      setState(
                        () => _rideStep = _RideFlowStep.routeAndVehicles,
                      );
                      unawaited(_refreshEstimateAndNearby());
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.brandSunshine,
                      foregroundColor: AppTheme.brandDeepTeal,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    icon: const Icon(Icons.map_rounded, size: 18),
                    label: const Text(
                      'View Route & Vehicle Fares',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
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
    final liveDriverCoord =
        activeTrip?.driverOrRider?.lat != null &&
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
                glowColor: _isParcel
                    ? AppTheme.brandSunshine
                    : AppTheme.skyBlue,
                gradientColors: const [
                  AppTheme.brandTeal,
                  AppTheme.brandTealDark,
                  AppTheme.brandDeepTeal,
                ],
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        InkWell(
                          onTap: widget.onBackHome,
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Row(
                              children: [
                                Icon(
                                  Icons.arrow_back,
                                  size: 16,
                                  color: Colors.white,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  'Home',
                                  style: TextStyle(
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
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                _isParcel
                                    ? 'GO DUDE Parcel Delivery'
                                    : 'GO DUDE Ride Booking',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.skyBlue,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Text(
                                _isParcel
                                    ? 'Islandwide Express Courier'
                                    : 'Live GPS Ride-Hailing',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFFBDEBEF),
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (!_isParcel) ...[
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
                                title: 'Flexible',
                                sub: 'GPS Metered · Open Drop',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_pickupGpsNotice != null || _isDetectingPickupGps) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: _buildPickupGpsBanner(context),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (activeTrip != null) ...[
                      _buildActiveRideLiveBanner(activeTrip),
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
                                          vertical: 9,
                                        ),
                                        decoration: BoxDecoration(
                                          color: !_isReturnTrip
                                              ? AppTheme.primaryBlue
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              !_isReturnTrip
                                                  ? Icons.check_circle_rounded
                                                  : Icons
                                                        .radio_button_unchecked,
                                              size: 15,
                                              color: !_isReturnTrip
                                                  ? Colors.white
                                                  : AppTheme.secondaryText(
                                                      context,
                                                    ),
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
                                                        context,
                                                      ),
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
                                          vertical: 9,
                                        ),
                                        decoration: BoxDecoration(
                                          color: _isReturnTrip
                                              ? AppTheme.primaryBlue
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              _isReturnTrip
                                                  ? Icons.check_circle_rounded
                                                  : Icons
                                                        .radio_button_unchecked,
                                              size: 15,
                                              color: _isReturnTrip
                                                  ? Colors.white
                                                  : AppTheme.secondaryText(
                                                      context,
                                                    ),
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
                                                        context,
                                                      ),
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
                                  _rideStep = _RideFlowStep.locationSearch;
                                });
                              } else {
                                _openLocationSearchModal(isPickup: true);
                              }
                            },
                            trailing: IconButton(
                              tooltip: 'Use Live GPS',
                              constraints: const BoxConstraints(),
                              padding: const EdgeInsets.all(4),
                              icon: const Icon(
                                Icons.my_location_rounded,
                                size: 17,
                                color: AppTheme.primaryBlue,
                              ),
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
                                    _rideStep = _RideFlowStep.locationSearch;
                                  });
                                },
                                trailing: IconButton(
                                  tooltip: 'Set Stop on Map',
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(4),
                                  icon: const Icon(
                                    Icons.pin_drop_outlined,
                                    size: 17,
                                    color: AppTheme.savingsOrange,
                                  ),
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
                                    _rideStep = _RideFlowStep.locationSearch;
                                  });
                                },
                                trailing: IconButton(
                                  tooltip: 'Set Drop on Map',
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(4),
                                  icon: const Icon(
                                    Icons.pin_drop_outlined,
                                    size: 17,
                                    color: AppTheme.foodGreen,
                                  ),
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
                                      _rideStep = _RideFlowStep.locationSearch;
                                    });
                                  } else {
                                    _openLocationSearchModal(isPickup: false);
                                  }
                                },
                                trailing: IconButton(
                                  tooltip: 'Set Drop on Map',
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(4),
                                  icon: const Icon(
                                    Icons.pin_drop_outlined,
                                    size: 17,
                                    color: AppTheme.savingsOrange,
                                  ),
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
                                horizontal: 10,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryBlue.withValues(
                                  alpha: 0.06,
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.timer_outlined,
                                    size: 16,
                                    color: AppTheme.primaryBlue,
                                  ),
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
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      minimumSize: Size.zero,
                                    ),
                                    icon: const Icon(
                                      Icons.schedule_rounded,
                                      size: 14,
                                    ),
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
                      routePolyline:
                          activeTrip?.routePolyline.isNotEmpty == true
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
                          unawaited(
                            _resolveGpsOrPinAddress(
                              coord.lat,
                              coord.lng,
                              isPickup: true,
                            ),
                          );
                        } else {
                          setState(() {
                            _customDestPin = coord;
                            _customDestLocation = null;
                            _hasSelectedStopOrDrop = true;
                          });
                          unawaited(
                            _resolveGpsOrPinAddress(
                              coord.lat,
                              coord.lng,
                              isPickup: false,
                            ),
                          );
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
                                fontSize: 11,
                                color: AppTheme.primaryBlue,
                              ),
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
                                color: AppTheme.foodGreen,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // Savings Highlight Banner (Parcel Delivery only; Ride Booking displays clean actual fare)
                    if (_isParcel &&
                        _bookingMode == 'p2p' &&
                        !_hideSavingsBanner)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.isDark(context)
                              ? const Color(0xFF14532D).withValues(alpha: 0.45)
                              : const Color(0xFFEFF8F1),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF2E9E47),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: const Text(
                                '%',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'You are saving ${_formatSavingsPct(_activeSavingsPct)}% more on ${_shortVehicleName(_selectedVehicle)}.',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.isDark(context)
                                      ? Colors.white
                                      : const Color(0xFF1E293B),
                                ),
                              ),
                            ),
                            InkWell(
                              onTap: () =>
                                  setState(() => _hideSavingsBanner = true),
                              child: const Padding(
                                padding: EdgeInsets.all(4),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: Color(0xFF4CAF50),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                    // Horizontal Vehicle Cards (Tuk, Bike, Flex — exact Ride Booking arrangement)
                    Builder(
                      builder: (context) {
                        final dark = AppTheme.isDark(context);
                        final orderedVehicles = _orderedRideVehicles();
                        final incompatNotes = <String>[];
                        for (final v in orderedVehicles) {
                          if (_isParcel) {
                            final pe = _parcelEstForVehicle(v.id);
                            final compat =
                                pe == null ||
                                (pe['compatible'] as bool? ?? true);
                            final reason =
                                pe?['incompatibilityReason'] as String?;
                            if (!compat &&
                                reason != null &&
                                reason.isNotEmpty) {
                              incompatNotes.add(
                                '${_shortVehicleName(v)}: $reason',
                              );
                            }
                          }
                        }

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              height: 158,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: orderedVehicles.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(width: 10),
                                itemBuilder: (ctx, i) {
                                  final v = orderedVehicles[i];
                                  final isSel = _selectedVehicleId == v.id;
                                  final pEst = _isParcel
                                      ? _parcelEstForVehicle(v.id)
                                      : null;
                                  final isCompat =
                                      pEst == null ||
                                      (pEst['compatible'] as bool? ?? true);
                                  final est = _serverEstimate?.estimates
                                      .where((e) => e.vehicleType == v.id)
                                      .firstOrNull;
                                  final fallbackFare = _bookingMode == 'p2p'
                                      ? _calculateFallbackVehicleFare(v)
                                      : null;
                                  final totalLkr =
                                      (pEst?['totalFareLKR'] as num?)
                                          ?.toInt() ??
                                      est?.totalFareLKR ??
                                      fallbackFare?.totalFareLKR ??
                                      0;
                                  final savLkr =
                                      (pEst?['savingsCreditLKR'] as num?)
                                          ?.toInt() ??
                                      est?.savingsAllocationLKR ??
                                      fallbackFare?.savingsAllocationLKR ??
                                      0;
                                  final refOriginalLkr = totalLkr + savLkr;
                                  final eta =
                                      (pEst?['etaMins'] as num?)?.toInt() ??
                                      est?.etaMins ??
                                      v.etaMins;

                                  return Opacity(
                                    opacity: isCompat ? 1.0 : 0.55,
                                    child: InkWell(
                                      onTap: isCompat
                                          ? () => setState(
                                              () => _selectedVehicleId = v.id,
                                            )
                                          : null,
                                      borderRadius: BorderRadius.circular(14),
                                      child: Container(
                                        width: 126,
                                        padding: const EdgeInsets.fromLTRB(
                                          8,
                                          12,
                                          8,
                                          10,
                                        ),
                                        decoration: BoxDecoration(
                                          color: !isCompat
                                              ? AppTheme.chipSurface(context)
                                              : isSel
                                              ? (dark
                                                    ? Colors.white.withValues(
                                                        alpha: 0.08,
                                                      )
                                                    : const Color(0xFFF6F7F9))
                                              : (dark
                                                    ? AppTheme.cardSurface(
                                                        context,
                                                      )
                                                    : Colors.white),
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                          border: Border.all(
                                            color: !isCompat
                                                ? Colors.redAccent.withValues(
                                                    alpha: 0.45,
                                                  )
                                                : isSel
                                                ? (dark
                                                      ? Colors.white
                                                      : AppTheme.brandDeepTeal)
                                                : AppTheme.subtleBorder(
                                                    context,
                                                  ),
                                            width: isSel && isCompat ? 1.5 : 1,
                                          ),
                                        ),
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            VehicleIllustration(
                                              type: v.id,
                                              width: 64,
                                              height: 40,
                                            ),
                                            FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  Text(
                                                    _shortVehicleName(v),
                                                    style: TextStyle(
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color:
                                                          AppTheme.primaryText(
                                                            context,
                                                          ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Icon(
                                                    _isParcel
                                                        ? Icons
                                                              .inventory_2_outlined
                                                        : Icons
                                                              .person_outline_rounded,
                                                    size: 12,
                                                    color: AppTheme.mutedText(
                                                      context,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 2),
                                                  Text(
                                                    _isParcel
                                                        ? _parcelMaxWeightShort(
                                                            v,
                                                          )
                                                        : _vehicleSeatCount(v),
                                                    style: TextStyle(
                                                      fontSize: 11.5,
                                                      color: AppTheme.mutedText(
                                                        context,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            if (_bookingMode == 'p2p')
                                              Column(
                                                children: [
                                                  Row(
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .center,
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Flexible(
                                                        child: Text(
                                                          'LKR ${formatLKR(totalLkr)}',
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 13.5,
                                                            fontWeight:
                                                                FontWeight.w800,
                                                            color:
                                                                AppTheme.primaryText(
                                                                  context,
                                                                ),
                                                          ),
                                                        ),
                                                      ),
                                                      const SizedBox(width: 3),
                                                      InkWell(
                                                        onTap: () =>
                                                            _showVehicleFareInfoDialog(
                                                              v,
                                                              totalLkr,
                                                              savLkr,
                                                            ),
                                                        child: const Icon(
                                                          Icons
                                                              .info_outline_rounded,
                                                          size: 13,
                                                          color: AppTheme
                                                              .brandTeal,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  if (_isParcel && savLkr > 0)
                                                    Text(
                                                      'LKR ${formatLKR(refOriginalLkr)}',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 11.5,
                                                        color:
                                                            AppTheme.mutedText(
                                                              context,
                                                            ),
                                                        decoration:
                                                            TextDecoration
                                                                .lineThrough,
                                                      ),
                                                    ),
                                                ],
                                              )
                                            else
                                              Column(
                                                children: [
                                                  Text(
                                                    'LKR ${formatLKR(v.baseFareLKR)}',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color:
                                                          AppTheme.primaryText(
                                                            context,
                                                          ),
                                                    ),
                                                  ),
                                                  Text(
                                                    '+LKR ${v.perKmRateLKR}/km',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      color: AppTheme.mutedText(
                                                        context,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            if (!isCompat)
                                              const Row(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  Icon(
                                                    Icons.block_rounded,
                                                    size: 13,
                                                    color: Colors.redAccent,
                                                  ),
                                                  SizedBox(width: 3),
                                                  Flexible(
                                                    child: Text(
                                                      'Over limit',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: Colors.redAccent,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              )
                                            else if (_isParcel &&
                                                _bookingMode == 'p2p')
                                              Row(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  const Icon(
                                                    Icons.star_rounded,
                                                    size: 14,
                                                    color: Color(0xFFFACC15),
                                                  ),
                                                  const SizedBox(width: 3),
                                                  Flexible(
                                                    child: Text(
                                                      'Save LKR ${formatLKR(savLkr)}',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color:
                                                            AppTheme.mutedText(
                                                              context,
                                                            ),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              )
                                            else
                                              Text(
                                                '~$eta min away',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: AppTheme.foodGreen,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            if (incompatNotes.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.red.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: Colors.red.withValues(alpha: 0.28),
                                  ),
                                ),
                                child: Text(
                                  incompatNotes.join(' • '),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.redAccent,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        );
                      },
                    ),

                    if (_errorMsg != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _errorMsg!,
                        style: const TextStyle(
                          color: Colors.red,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),

                    // Fare & Payment Action Box
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.cardSurface(context),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: AppTheme.subtleBorder(context),
                        ),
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
                                    color: AppTheme.subtleBorder(context),
                                  ),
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
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                Text(
                                  'LKR ${formatLKR(_p2pFare.totalFareLKR)}',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                    color: AppTheme.primaryBlue,
                                  ),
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
                                '+${_activeSavingsPct.round()}% Savings: LKR ${_p2pFare.savingsAllocationLKR} will be credited to your Savings Wallet on trip completion.',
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
                                fontSize: 13,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Real-time GPS tracks distance travelled and waiting time via WebSocket. ${_activeSavingsPct.round()}% Savings credited automatically upon completion.',
                              style: TextStyle(
                                fontSize: 11,
                                color: AppTheme.slate600,
                              ),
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
                            children: ['Card (PayHere)', 'LankaPay QR', 'Cash']
                                .map((pm) {
                                  final isSel = _paymentMethod == pm;
                                  return Expanded(
                                    child: InkWell(
                                      onTap: () =>
                                          setState(() => _paymentMethod = pm),
                                      child: Container(
                                        margin: const EdgeInsets.symmetric(
                                          horizontal: 2,
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 8,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isSel
                                              ? AppTheme.primaryBlue.withValues(
                                                  alpha:
                                                      AppTheme.isDark(context)
                                                      ? 0.25
                                                      : 0.1,
                                                )
                                              : AppTheme.cardSurface(context),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                          border: Border.all(
                                            color: isSel
                                                ? AppTheme.primaryBlue
                                                : AppTheme.subtleBorder(
                                                    context,
                                                  ),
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
                                                : AppTheme.secondaryText(
                                                    context,
                                                  ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                })
                                .toList(),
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
                                      color: Colors.white,
                                      strokeWidth: 2,
                                    ),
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
                                      fontWeight: FontWeight.w900,
                                    ),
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
    final parcelCount = int.tryParse(_parcelCountController.text.trim()) ?? 1;

    if (_isParcel) {
      return BookingConfirmationScreen(
        serviceLabel: 'Parcel Delivery',
        accentColor: AppTheme.primaryBlue,
        serviceIcon: Icons.inventory_2_rounded,
        headline: 'Parcel Delivery · ${_selectedVehicle.name}',
        subheadline:
            '${_routeMetrics.distanceKm.toStringAsFixed(1)} km · $parcelCount parcel${parcelCount > 1 ? 's' : ''} · ${parcelWeight.toStringAsFixed(1)} kg',
        routeAndDetailRows: [
          ConfirmationDetailRow(
            icon: Icons.radio_button_checked_rounded,
            iconColor: AppTheme.foodGreen,
            label: 'PICKUP LOCATION & SENDER',
            value: _originLoc.address,
            subtitle:
                '${_senderNameController.text.trim()} · ${_senderPhoneController.text.trim()}',
          ),
          ConfirmationDetailRow(
            icon: Icons.location_on_rounded,
            iconColor: Colors.redAccent,
            label: 'DROP-OFF LOCATION & RECIPIENT',
            value: _destLoc.address,
            subtitle:
                '${_recipientNameController.text.trim()} · ${_recipientPhoneController.text.trim()}',
          ),
          ConfirmationDetailRow(
            icon: Icons.local_shipping_rounded,
            iconColor: AppTheme.primaryBlue,
            label: 'PARCEL & COURIER',
            value:
                '$parcelCount parcel${parcelCount > 1 ? 's' : ''} · ${parcelWeight.toStringAsFixed(1)} kg',
            subtitle:
                'Vehicle: ${_selectedVehicle.name} · ETA ${_selectedVehicle.etaMins} mins',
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
            '+${_activeSavingsPct.round()}% Savings: LKR ${_p2pFare.savingsAllocationLKR} credited upon delivery.',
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
          icon: _isReturnTrip ? Icons.flag_rounded : Icons.location_on_rounded,
          iconColor: _isReturnTrip ? AppTheme.savingsOrange : Colors.redAccent,
          label: _isReturnTrip
              ? 'STOP / TURNAROUND POINT'
              : 'DROP-OFF LOCATION',
          value: _destLoc.address,
        ),
      if (!isFlexible && _isReturnTrip)
        ConfirmationDetailRow(
          icon: Icons.replay_rounded,
          iconColor: AppTheme.primaryBlue,
          label: 'RETURN DROP-OFF',
          value: _returnDestLoc.address,
          subtitle:
              _returnMode == 'scheduled_return' && _returnScheduledAt != null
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
      if (_composedRideNote() != null)
        ConfirmationDetailRow(
          icon: Icons.edit_note_rounded,
          iconColor: AppTheme.savingsOrange,
          label: 'DRIVER NOTE & RIDER INFO',
          value: _composedRideNote()!,
        ),
      if (_ridePromoController.text.trim().isNotEmpty)
        ConfirmationDetailRow(
          icon: Icons.confirmation_number_outlined,
          iconColor: AppTheme.brandTeal,
          label: 'PROMO CODE',
          value: _ridePromoController.text.trim(),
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
      savingsPreviewText: null,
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
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _parcelWeightController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (_) => unawaited(_refreshEstimateAndNearby()),
                      style: const TextStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: 'Parcel Weight (kg)',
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
                        labelText: 'Number of Parcels',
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
                        labelText: 'Sender Phone Number',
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
                        labelText: 'Recipient Phone Number',
                        isDense: true,
                        border: OutlineInputBorder(),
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
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${trip.distanceKm.toStringAsFixed(2)} km · LKR ${formatLKR(trip.totalPaidLKR)}',
                style: const TextStyle(
                  color: AppTheme.foodYellow,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                ),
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
                fontWeight: FontWeight.bold,
              ),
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
                        fontWeight: passed
                            ? FontWeight.bold
                            : FontWeight.normal,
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

  Widget _buildPickupGpsBanner(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      color: _isDetectingPickupGps
          ? AppTheme.brandSoftMint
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
            const Icon(
              Icons.location_off_rounded,
              size: 16,
              color: Color(0xFFB45309),
            ),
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
            if (_pickupGpsStatus == GpsFixStatus.permissionDeniedForever ||
                _pickupGpsStatus == GpsFixStatus.serviceDisabled)
              TextButton(
                onPressed: () {
                  if (_pickupGpsStatus ==
                      GpsFixStatus.permissionDeniedForever) {
                    unawaited(widget.locationService?.openAppSettings());
                  } else {
                    unawaited(widget.locationService?.openLocationSettings());
                  }
                },
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Settings',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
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
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
              ),
            ),
          ],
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
            _rideStep = _RideFlowStep.routeAndVehicles;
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
                        const Icon(
                          Icons.check_circle,
                          size: 22,
                          color: AppTheme.foodGreen,
                        ),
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
              Text(
                'ID: ${b.id} (${b.status})',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.primaryBlue,
                ),
              ),
              Text(
                'Service: ${b.title}',
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.secondaryText(context),
                ),
              ),
              Text(
                'Route: ${b.subtitle}',
                style: TextStyle(
                  fontSize: 11,
                  color: AppTheme.mutedText(context),
                ),
              ),
              if (_receiptPickupOtp != null || _receiptDeliveryOtp != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.brandSoftMint,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFC6E5E7)),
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
                        style: TextStyle(
                          fontSize: 10,
                          color: AppTheme.slate600,
                        ),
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

/// Segmented progress bar whose segments fill one after another, left to right,
/// then start over. Used while searching for a driver.
class _SequentialSegmentBar extends StatefulWidget {
  final int segments;
  final bool dark;
  final bool animate;

  const _SequentialSegmentBar({
    required this.segments,
    required this.dark,
    this.animate = true,
  });

  @override
  State<_SequentialSegmentBar> createState() => _SequentialSegmentBarState();
}

class _SequentialSegmentBarState extends State<_SequentialSegmentBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 1500 * widget.segments),
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _ctrl.repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.dark
        ? Colors.white.withValues(alpha: 0.14)
        : const Color(0xFFD5F1F3);
    final fill = widget.dark ? Colors.white : AppTheme.brandTeal;
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        // Static preview (tests / reduced motion): first segment filled.
        final progress = widget.animate ? _ctrl.value * widget.segments : 1.0;
        return Row(
          children: List.generate(widget.segments, (i) {
            final f = (progress - i).clamp(0.0, 1.0);
            return Expanded(
              child: Container(
                height: 6,
                margin: EdgeInsets.only(right: i < widget.segments - 1 ? 6 : 0),
                decoration: BoxDecoration(
                  color: track,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: f,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: fill,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
            );
          }),
        );
      },
    );
  }
}
