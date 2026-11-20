import 'dart:async';
import 'package:flutter/material.dart';
import '../components/glass_ui.dart';
import '../components/visual_assets.dart';
import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../services/location_service.dart';
import '../services/socket_service.dart';
import '../theme/app_theme.dart';
import '../types/godude.dart';
import '../utils/calculations.dart';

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
  final double savingsPct;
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
    this.savingsPct = 10.0,
    required this.onBookingCreated,
    required this.onBackHome,
    required this.onGoToActivity,
  });

  @override
  State<PickDropView> createState() => _PickDropViewState();
}

class _PickDropViewState extends State<PickDropView> {
  late String _bookingMode; // 'p2p' | 'flexible'
  late bool _isParcel;
  late String _originId;
  late String _destinationId;
  late VehicleTypeId _selectedVehicleId;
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

  LatLngCoord? _gpsOriginOverride;
  LatLngCoord? _customDestPin;
  SriLankaLocation? _customOriginLocation;
  SriLankaLocation? _customDestLocation;
  bool _hasManualOriginOverride = false;
  String _tripType = 'one_way'; // 'one_way' | 'return'
  String _returnMode = 'wait_and_return'; // 'wait_and_return' | 'scheduled_return'
  int _waitMinutes = 15;
  SriLankaLocation? _customReturnPickupLocation;
  SriLankaLocation? _customReturnDestLocation;
  DateTime? _returnScheduledAt;
  bool _mapPinSetsOrigin = false;
  RideEstimateResponse? _serverEstimate;
  List<NearbyDriver> _nearbyDrivers = [];
  bool _isEstimating = false;
  bool _isConfirmingPayment = false;
  String? _errorMsg;
  ActivityBooking? _completedBookingReceipt;
  String? _activeBookingIdempotencyKey;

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
    final rebook = widget.initialRebookParcel;
    if (rebook != null && rebook.parcelDetails != null) {
      final pd = rebook.parcelDetails!;
      _isParcel = true;
      _bookingMode = 'p2p';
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
    _refreshEstimateAndNearby();
  }

  @override
  void dispose() {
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
        if (_destinationId == _originId && widget.locations.length > 1) {
          _destinationId = widget.locations
              .firstWhere((l) => l.id != _originId,
                  orElse: () => widget.locations.last)
              .id;
        }
      });
      unawaited(_refreshEstimateAndNearby());
    }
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
        name: 'My Current GPS',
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

  SriLankaLocation get _destLoc {
    if (_customDestLocation != null) {
      return _customDestLocation!;
    }
    if (_customDestPin != null) {
      return SriLankaLocation(
        id: 'map-pin-dest',
        name: 'Pinned Dropoff',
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

  SriLankaLocation get _returnOriginLoc =>
      _customReturnPickupLocation ?? _destLoc;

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
      final waitFee = _returnMode == 'wait_and_return'
          ? _waitMinutes * vehicle.perMinWaitLKR
          : 0;
      final totalFare = outLeg.totalFareLKR + retLeg.totalFareLKR + waitFee;
      final savings = calculateSavingsAllocation(
        totalFare,
        savingsPct: widget.savingsPct,
      );
      return PointToPointFareResult(
        baseFareLKR: outLeg.baseFareLKR + retLeg.baseFareLKR + waitFee,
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
      _returnScheduledAt = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  Future<void> _useCurrentGps() async {
    final locSvc = widget.locationService;
    if (locSvc == null) return;
    final fix = await locSvc.getCurrentFix();
    if (fix == null) {
      setState(() => _errorMsg =
          'GPS permission or device location unavailable. Please enable GPS.');
      return;
    }
    setState(() {
      _hasManualOriginOverride = true;
      _gpsOriginOverride = fix.toCoord();
      _customOriginLocation = null;
      _errorMsg = null;
    });
    unawaited(_resolveGpsOrPinAddress(fix.lat, fix.lng, isPickup: true));
    await _refreshEstimateAndNearby();
  }

  Future<void> _resolveGpsOrPinAddress(
    double lat,
    double lng, {
    required bool isPickup,
  }) async {
    final api = widget.apiClient;
    if (api == null) return;
    try {
      final resolved = await api.reverseGeocode(lat, lng);
      if (!mounted) return;
      setState(() {
        if (isPickup) {
          _customOriginLocation = resolved;
        } else {
          _customDestLocation = resolved;
        }
      });
    } catch (_) {}
  }

  Future<void> _openLocationSearchModal({
    required bool isPickup,
    bool isReturnLeg = false,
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

            final baseLoc = isReturnLeg
                ? (isPickup ? _returnOriginLoc : _returnDestLoc)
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
                              isReturnLeg
                                  ? (isPickup
                                      ? 'Search Return Pickup Location'
                                      : 'Search Return Drop-off Location')
                                  : (isPickup
                                      ? 'Search Pickup Location'
                                      : 'Search Drop-off Destination'),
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
                    if (controller.text.trim().length >= 3) ...[
                      const SizedBox(height: 8),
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
                    const SizedBox(height: 8),
                    Expanded(
                      child: suggestions.isEmpty
                          ? Center(
                              child: Text(
                                controller.text.trim().isEmpty
                                    ? 'Type a location above to view real-time suggestions.'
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
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (picked != null && mounted) {
      setState(() {
        if (isReturnLeg) {
          if (isPickup) {
            _customReturnPickupLocation = picked;
          } else {
            _customReturnDestLocation = picked;
          }
        } else {
          final inCatalog = widget.locations.any((l) => l.id == picked.id);
          if (isPickup) {
            _hasManualOriginOverride = true;
            _gpsOriginOverride = null;
            if (inCatalog) {
              _originId = picked.id;
              _customOriginLocation = null;
            } else {
              _customOriginLocation = picked;
            }
          } else {
            _customDestPin = null;
            if (inCatalog) {
              _destinationId = picked.id;
              _customDestLocation = null;
            } else {
              _customDestLocation = picked;
            }
          }
        }
      });
      await _refreshEstimateAndNearby();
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
          waitMinutes: _returnMode == 'wait_and_return' ? _waitMinutes : 0,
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

  Future<void> _handleBookRide() async {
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
          waitMinutes: _returnMode == 'wait_and_return' ? _waitMinutes : 0,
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
                            onTap: widget.onBackHome,
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Row(
                                children: [
                                  Icon(Icons.arrow_back,
                                      size: 16, color: Colors.white),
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

                    // Pickup & Destination Box
                    GlassCard(
                      padding: const EdgeInsets.all(14),
                      borderRadius: 22,
                      child: Column(
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Column(
                                  children: [
                                    const Icon(Icons.trip_origin,
                                        size: 16, color: AppTheme.foodGreen),
                                    if (_bookingMode == 'p2p') ...[
                                      Container(
                                          width: 2,
                                          height: 10,
                                          color: AppTheme.slate300),
                                      const SizedBox(height: 2),
                                      Container(
                                          width: 2,
                                          height: 10,
                                          color: AppTheme.slate300),
                                      const SizedBox(height: 2),
                                      Container(
                                          width: 2,
                                          height: 10,
                                          color: AppTheme.slate300),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      width: double.infinity,
                                      child: Wrap(
                                        alignment: WrapAlignment.spaceBetween,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        spacing: 8,
                                        runSpacing: 2,
                                        children: [
                                          Text(
                                              LocaleController.instance
                                                  .tr('pickup_point'),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                  fontSize: 10,
                                                  color: AppTheme.mutedText(
                                                      context))),
                                          Wrap(
                                            spacing: 8,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              InkWell(
                                                onTap: () =>
                                                    _openLocationSearchModal(
                                                        isPickup: true),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 6,
                                                      vertical: 3),
                                                  decoration: BoxDecoration(
                                                    color: AppTheme.primaryBlue
                                                        .withValues(
                                                            alpha: 0.12),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            8),
                                                  ),
                                                  child: Icon(
                                                    Icons.search_rounded,
                                                    size: 16,
                                                    color: AppTheme.isDark(
                                                            context)
                                                        ? AppTheme.skyBlue
                                                        : AppTheme.primaryBlue,
                                                  ),
                                                ),
                                              ),
                                              InkWell(
                                                onTap: _useCurrentGps,
                                                child: const Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      Icons.my_location_rounded,
                                                      size: 13,
                                                      color:
                                                          AppTheme.primaryBlue,
                                                    ),
                                                    SizedBox(width: 3),
                                                    Text(
                                                      'Live GPS',
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color: AppTheme
                                                            .primaryBlue,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    InkWell(
                                      onTap: () => _openLocationSearchModal(
                                          isPickup: true),
                                      borderRadius: BorderRadius.circular(12),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: AppTheme.softSurface(context),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          border: Border.all(
                                              color: AppTheme.subtleBorder(
                                                  context)),
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.search_rounded,
                                              size: 16,
                                              color: AppTheme.foodGreen,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    _originLoc.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color:
                                                          AppTheme.primaryText(
                                                              context),
                                                    ),
                                                  ),
                                                  Text(
                                                    '${_originLoc.address} · ${_originLoc.city}',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      color: AppTheme.mutedText(
                                                          context),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            if (_gpsOriginOverride != null ||
                                                _customOriginLocation != null)
                                              InkWell(
                                                onTap: () {
                                                  setState(() {
                                                    _hasManualOriginOverride =
                                                        false;
                                                    _gpsOriginOverride = null;
                                                    _customOriginLocation =
                                                        null;
                                                    _originId = widget
                                                        .currentLocation.id;
                                                  });
                                                  _refreshEstimateAndNearby();
                                                },
                                                child: const Icon(Icons.close,
                                                    size: 15),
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
                          if (_bookingMode == 'p2p') ...[
                            const Divider(height: 14),
                            Row(
                              children: [
                                const Icon(Icons.place,
                                    size: 18, color: AppTheme.savingsOrange),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      SizedBox(
                                        width: double.infinity,
                                        child: Wrap(
                                          alignment: WrapAlignment.spaceBetween,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          spacing: 8,
                                          runSpacing: 2,
                                          children: [
                                            Text(
                                                '${LocaleController.instance.tr('dropoff_point')} (tap to search or pin map)',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                    fontSize: 10,
                                                    color: AppTheme.mutedText(
                                                        context))),
                                            Wrap(
                                              spacing: 8,
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              children: [
                                                InkWell(
                                                  onTap: () =>
                                                      _openLocationSearchModal(
                                                          isPickup: false),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  child: Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 6,
                                                        vertical: 3),
                                                    decoration: BoxDecoration(
                                                      color: AppTheme
                                                          .savingsOrange
                                                          .withValues(
                                                              alpha: 0.14),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              8),
                                                    ),
                                                    child: const Icon(
                                                      Icons.search_rounded,
                                                      size: 16,
                                                      color: AppTheme
                                                          .savingsOrange,
                                                    ),
                                                  ),
                                                ),
                                                InkWell(
                                                  onTap: () => setState(() =>
                                                      _mapPinSetsOrigin =
                                                          !_mapPinSetsOrigin),
                                                  child: Text(
                                                    _mapPinSetsOrigin
                                                        ? 'Map Pin: Pickup'
                                                        : 'Map Pin: Drop',
                                                    style: const TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color:
                                                          AppTheme.primaryBlue,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      InkWell(
                                        onTap: () => _openLocationSearchModal(
                                            isPickup: false),
                                        borderRadius: BorderRadius.circular(12),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 12, vertical: 10),
                                          decoration: BoxDecoration(
                                            color:
                                                AppTheme.softSurface(context),
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            border: Border.all(
                                                color: AppTheme.subtleBorder(
                                                    context)),
                                          ),
                                          child: Row(
                                            children: [
                                              const Icon(
                                                Icons.search_rounded,
                                                size: 16,
                                                color: AppTheme.savingsOrange,
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      _destLoc.name,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color: AppTheme
                                                            .primaryText(
                                                                context),
                                                      ),
                                                    ),
                                                    Text(
                                                      '${_destLoc.address} · ${_destLoc.city}',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        color:
                                                            AppTheme.mutedText(
                                                                context),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              if (_customDestPin != null ||
                                                  _customDestLocation != null)
                                                InkWell(
                                                  onTap: () {
                                                    setState(() {
                                                      _customDestPin = null;
                                                      _customDestLocation =
                                                          null;
                                                    });
                                                    _refreshEstimateAndNearby();
                                                  },
                                                  child: const Icon(Icons.close,
                                                      size: 15),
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
                            if (!_isParcel) ...[
                              const Divider(height: 18),
                              Row(
                                children: [
                                  Expanded(
                                    child: InkWell(
                                      onTap: () {
                                        if (_tripType != 'one_way') {
                                          setState(() => _tripType = 'one_way');
                                          unawaited(
                                              _refreshEstimateAndNearby());
                                        }
                                      },
                                      borderRadius: BorderRadius.circular(12),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 9),
                                        decoration: BoxDecoration(
                                          color: _tripType == 'one_way'
                                              ? AppTheme.primaryBlue
                                              : AppTheme.softSurface(context),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.trending_flat_rounded,
                                              size: 16,
                                              color: _tripType == 'one_way'
                                                  ? Colors.white
                                                  : AppTheme.secondaryText(
                                                      context),
                                            ),
                                            const SizedBox(width: 6),
                                            Flexible(
                                              child: Text(
                                                'One-way Trip',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w800,
                                                  color: _tripType == 'one_way'
                                                      ? Colors.white
                                                      : AppTheme.secondaryText(
                                                          context),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: InkWell(
                                      onTap: () {
                                        if (_tripType != 'return') {
                                          setState(() => _tripType = 'return');
                                          unawaited(
                                              _refreshEstimateAndNearby());
                                        }
                                      },
                                      borderRadius: BorderRadius.circular(12),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 9),
                                        decoration: BoxDecoration(
                                          color: _tripType == 'return'
                                              ? AppTheme.primaryBlue
                                              : AppTheme.softSurface(context),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.swap_horiz_rounded,
                                              size: 16,
                                              color: _tripType == 'return'
                                                  ? Colors.white
                                                  : AppTheme.secondaryText(
                                                      context),
                                            ),
                                            const SizedBox(width: 6),
                                            Flexible(
                                              child: Text(
                                                'Return Trip',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w800,
                                                  color: _tripType == 'return'
                                                      ? Colors.white
                                                      : AppTheme.secondaryText(
                                                          context),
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
                              if (_isReturnTrip) ...[
                                const SizedBox(height: 10),
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: AppTheme.primaryBlue
                                        .withValues(alpha: 0.06),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: AppTheme.primaryBlue
                                          .withValues(alpha: 0.25),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Wrap(
                                        alignment: WrapAlignment.spaceBetween,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        spacing: 8,
                                        runSpacing: 4,
                                        children: [
                                          const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.u_turn_left_rounded,
                                                size: 15,
                                                color: AppTheme.primaryBlue,
                                              ),
                                              SizedBox(width: 5),
                                              Flexible(
                                                child: Text(
                                                  'Return Journey Details',
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w900,
                                                    color: AppTheme.primaryBlue,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (_returnMode == 'scheduled_return')
                                            InkWell(
                                              onTap: _pickReturnDateTime,
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Icon(
                                                    Icons.schedule_rounded,
                                                    size: 13,
                                                    color: AppTheme.primaryBlue,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    _returnScheduledAt == null
                                                        ? 'Pick Date & Time'
                                                        : '${_returnScheduledAt!.day}/${_returnScheduledAt!.month} ${_returnScheduledAt!.hour.toString().padLeft(2, "0")}:${_returnScheduledAt!.minute.toString().padLeft(2, "0")}',
                                                    style: const TextStyle(
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.bold,
                                                      color: AppTheme.primaryBlue,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: InkWell(
                                              onTap: () {
                                                setState(() =>
                                                    _returnMode = 'wait_and_return');
                                                unawaited(
                                                    _refreshEstimateAndNearby());
                                              },
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        vertical: 6,
                                                        horizontal: 8),
                                                decoration: BoxDecoration(
                                                  color: _returnMode ==
                                                          'wait_and_return'
                                                      ? AppTheme.primaryBlue
                                                      : AppTheme.cardSurface(
                                                          context),
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                  border: Border.all(
                                                    color: AppTheme.primaryBlue
                                                        .withValues(alpha: 0.35),
                                                  ),
                                                ),
                                                alignment: Alignment.center,
                                                child: Text(
                                                  'Wait & Return (Same Driver)',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w800,
                                                    color: _returnMode ==
                                                            'wait_and_return'
                                                        ? Colors.white
                                                        : AppTheme.primaryText(
                                                            context),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: InkWell(
                                              onTap: () {
                                                setState(() {
                                                  _returnMode =
                                                      'scheduled_return';
                                                  _returnScheduledAt ??=
                                                      DateTime.now().add(
                                                    const Duration(hours: 2),
                                                  );
                                                });
                                                unawaited(
                                                    _refreshEstimateAndNearby());
                                              },
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        vertical: 6,
                                                        horizontal: 8),
                                                decoration: BoxDecoration(
                                                  color: _returnMode ==
                                                          'scheduled_return'
                                                      ? AppTheme.primaryBlue
                                                      : AppTheme.cardSurface(
                                                          context),
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                  border: Border.all(
                                                    color: AppTheme.primaryBlue
                                                        .withValues(alpha: 0.35),
                                                  ),
                                                ),
                                                alignment: Alignment.center,
                                                child: Text(
                                                  'Scheduled Return',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w800,
                                                    color: _returnMode ==
                                                            'scheduled_return'
                                                        ? Colors.white
                                                        : AppTheme.primaryText(
                                                            context),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (_returnMode == 'wait_and_return') ...[
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              'Wait Time:',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.secondaryText(
                                                    context),
                                              ),
                                            ),
                                            for (final mins in [15, 30, 45, 60])
                                              InkWell(
                                                onTap: () {
                                                  setState(
                                                      () => _waitMinutes = mins);
                                                  unawaited(
                                                      _refreshEstimateAndNearby());
                                                },
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 8,
                                                      vertical: 4),
                                                  decoration: BoxDecoration(
                                                    color: _waitMinutes == mins
                                                        ? AppTheme.savingsOrange
                                                        : AppTheme.cardSurface(
                                                            context),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            8),
                                                  ),
                                                  child: Text(
                                                    '${mins}m',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color:
                                                          _waitMinutes == mins
                                                              ? Colors.white
                                                              : AppTheme.primaryText(
                                                                  context),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ] else ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          'Auto-dispatches driver ~15 min before ${_returnScheduledAt != null ? "${_returnScheduledAt!.day}/${_returnScheduledAt!.month} ${_returnScheduledAt!.hour.toString().padLeft(2, "0")}:${_returnScheduledAt!.minute.toString().padLeft(2, "0")}" : "scheduled return time"}',
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: AppTheme.mutedText(context),
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 8),
                                      InkWell(
                                        onTap: () => _openLocationSearchModal(
                                          isPickup: true,
                                          isReturnLeg: true,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 8),
                                          decoration: BoxDecoration(
                                            color: AppTheme.cardSurface(context),
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            border: Border.all(
                                                color: AppTheme.subtleBorder(
                                                    context)),
                                          ),
                                          child: Row(
                                            children: [
                                              const Icon(
                                                Icons.search_rounded,
                                                size: 15,
                                                color: AppTheme.primaryBlue,
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  'Return Pickup: ${_returnOriginLoc.name} (${_returnOriginLoc.city})',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.bold,
                                                    color: AppTheme.primaryText(
                                                        context),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      InkWell(
                                        onTap: () => _openLocationSearchModal(
                                          isPickup: false,
                                          isReturnLeg: true,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 8),
                                          decoration: BoxDecoration(
                                            color: AppTheme.cardSurface(context),
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            border: Border.all(
                                                color: AppTheme.subtleBorder(
                                                    context)),
                                          ),
                                          child: Row(
                                            children: [
                                              const Icon(
                                                Icons.search_rounded,
                                                size: 15,
                                                color: AppTheme.foodGreen,
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  'Return Drop-off: ${_returnDestLoc.name} (${_returnDestLoc.city})',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.bold,
                                                    color: AppTheme.primaryText(
                                                        context),
                                                  ),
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
                            ],
                          ],
                        ],
                      ),
                    ),

                    if (_bookingMode == 'p2p' && _isParcel) ...[
                      const SizedBox(height: 12),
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
                                      _gpsOriginOverride = null;
                                      _customOriginLocation = loc;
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
                                separatorBuilder: (_, _) =>
                                    const SizedBox(width: 6),
                                itemBuilder: (context, idx) {
                                  final cat = _parcelCategories[idx];
                                  final sel = _parcelCategory == cat;
                                  return ChoiceChip(
                                    label: Text(cat,
                                        style: const TextStyle(fontSize: 10)),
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
                                        const TextInputType.numberWithOptions(
                                            decimal: true),
                                    onChanged: (_) =>
                                        unawaited(_refreshEstimateAndNearby()),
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
                                    onChanged: (_) =>
                                        unawaited(_refreshEstimateAndNearby()),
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
                                  label: const Text('Fragile',
                                      style: TextStyle(fontSize: 10)),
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
                                    controller: _parcelLengthController,
                                    keyboardType: TextInputType.number,
                                    onChanged: (_) =>
                                        unawaited(_refreshEstimateAndNearby()),
                                    style: const TextStyle(fontSize: 11),
                                    decoration: const InputDecoration(
                                      labelText: 'Length (cm)',
                                      isDense: true,
                                      border: OutlineInputBorder(),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: TextField(
                                    controller: _parcelWidthController,
                                    keyboardType: TextInputType.number,
                                    onChanged: (_) =>
                                        unawaited(_refreshEstimateAndNearby()),
                                    style: const TextStyle(fontSize: 11),
                                    decoration: const InputDecoration(
                                      labelText: 'Width (cm)',
                                      isDense: true,
                                      border: OutlineInputBorder(),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: TextField(
                                    controller: _parcelHeightController,
                                    keyboardType: TextInputType.number,
                                    onChanged: (_) =>
                                        unawaited(_refreshEstimateAndNearby()),
                                    style: const TextStyle(fontSize: 11),
                                    decoration: const InputDecoration(
                                      labelText: 'Height (cm)',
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
                                      labelText: 'Sender Phone (07X)',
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
                                      labelText: 'Recipient Phone (07X)',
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

                    const SizedBox(height: 14),

                    LiveRouteMap(
                      origin: _originLoc,
                      destination: _bookingMode == 'p2p' ? _destLoc : null,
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
                        final totalLkr = (pEst?['totalFareLKR'] as num?)?.toInt() ??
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
                                          alpha: AppTheme.isDark(context) ? 0.22 : 0.08)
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
                                              color: AppTheme.primaryText(context),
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
                        border: Border.all(color: AppTheme.subtleBorder(context)),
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
                                          ? 'Total Return Trip Fare (${_routeMetrics.distanceKm.toStringAsFixed(1)} km)'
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
                            onPressed:
                                _isConfirmingPayment ? null : _handleBookRide,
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
        if (_completedBookingReceipt != null) _buildReceiptModal(),
      ],
    );
  }

  Widget _buildActiveRideLiveBanner(ActivityBooking trip) {
    final step = switch (trip.status) {
      'Searching' => 1,
      'Confirmed' || 'Preparing' || 'Ready for Pickup' => 2,
      'Rider Assigned' || 'Arrived' => 3,
      'On the Way' => 4,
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
              Text(
                'LIVE TRIP · ${trip.status}',
                style: const TextStyle(
                    color: AppTheme.skyBlue,
                    fontSize: 12,
                    fontWeight: FontWeight.w900),
              ),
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
                        fontWeight: passed ? FontWeight.bold : FontWeight.normal,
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
        setState(() => _bookingMode = id);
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
                  Row(
                    children: [
                      const Icon(Icons.check_circle,
                          size: 22, color: AppTheme.foodGreen),
                      const SizedBox(width: 8),
                      Text(
                        'Booking Dispatched!',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                    ],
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
                        style: TextStyle(fontSize: 10, color: AppTheme.slate600),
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
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text('Track Live in Activity Hub →'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
