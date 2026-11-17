import 'dart:async';
import 'package:flutter/material.dart';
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
  String _paymentMethod = 'Card (PayHere)';

  LatLngCoord? _gpsOriginOverride;
  LatLngCoord? _customDestPin;
  RideEstimateResponse? _serverEstimate;
  List<NearbyDriver> _nearbyDrivers = [];
  bool _isEstimating = false;
  bool _isConfirmingPayment = false;
  String? _errorMsg;
  ActivityBooking? _completedBookingReceipt;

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
    _refreshEstimateAndNearby();
  }

  @override
  void dispose() {
    _parcelNoteController.dispose();
    super.dispose();
  }

  SriLankaLocation get _originLoc {
    final base = widget.locations.firstWhere(
      (l) => l.id == _originId,
      orElse: () => widget.currentLocation,
    );
    if (_gpsOriginOverride != null) {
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
    return base;
  }

  SriLankaLocation get _destLoc {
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
    return calculateRouteMetrics(_originLoc, _destLoc);
  }

  PointToPointFareResult get _p2pFare {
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
    return calculatePointToPointFare(
      _selectedVehicle,
      _routeMetrics.distanceKm,
      _isParcel,
    );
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
      _gpsOriginOverride = fix.toCoord();
      _errorMsg = null;
    });
    await _refreshEstimateAndNearby();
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
      if (_bookingMode == 'p2p') {
        est = await api.estimateRide(
          originLat: _originLoc.lat,
          originLng: _originLoc.lng,
          destLat: _destLoc.lat,
          destLng: _destLoc.lng,
          isParcel: _isParcel,
        );
      }

      final drivers = await nearbyFuture;
      if (!mounted) return;
      setState(() {
        _serverEstimate = est;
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

    setState(() {
      _isConfirmingPayment = true;
      _errorMsg = null;
    });

    try {
      final booking = await api.createRideBooking(
        bookingMode: _bookingMode,
        isParcel: _bookingMode == 'p2p' ? _isParcel : false,
        vehicleType: _selectedVehicle.id,
        pickupAddress: _originLoc.address,
        pickupLat: _originLoc.lat,
        pickupLng: _originLoc.lng,
        destinationAddress: _bookingMode == 'p2p' ? _destLoc.address : null,
        destLat: _bookingMode == 'p2p' ? _destLoc.lat : null,
        destLng: _bookingMode == 'p2p' ? _destLoc.lng : null,
        parcelNote: _isParcel ? _parcelNoteController.text.trim() : null,
        paymentMethod: _paymentMethod,
      );

      widget.socketService?.subscribeToBooking(booking.id);
      widget.onBookingCreated(booking);

      if (!mounted) return;
      setState(() {
        _isConfirmingPayment = false;
        _completedBookingReceipt = booking;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isConfirmingPayment = false;
        _errorMsg = e.toString();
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
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                decoration: const BoxDecoration(
                  color: AppTheme.darkNavy,
                  borderRadius:
                      BorderRadius.vertical(bottom: Radius.circular(26)),
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 16,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: SafeArea(
                  bottom: false,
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
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppTheme.slate200),
                      ),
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
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                            LocaleController.instance
                                                .tr('pickup_point'),
                                            style: const TextStyle(
                                                fontSize: 10,
                                                color: AppTheme.slate500)),
                                        InkWell(
                                          onTap: _useCurrentGps,
                                          child: const Text(
                                            'Use My GPS',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: AppTheme.primaryBlue,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (_gpsOriginOverride != null)
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              _originLoc.address,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.foodGreen,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.close,
                                                size: 14),
                                            onPressed: () {
                                              setState(() =>
                                                  _gpsOriginOverride = null);
                                              _refreshEstimateAndNearby();
                                            },
                                          )
                                        ],
                                      )
                                    else
                                      DropdownButtonHideUnderline(
                                        child: DropdownButton<String>(
                                          value: _originId,
                                          isDense: true,
                                          isExpanded: true,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                            color: AppTheme.slate900,
                                          ),
                                          items: widget.locations.map((loc) {
                                            return DropdownMenuItem<String>(
                                              value: loc.id,
                                              child: Text(
                                                '${loc.name} (${loc.city})',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            );
                                          }).toList(),
                                          onChanged: (val) {
                                            if (val != null) {
                                              setState(() => _originId = val);
                                              _refreshEstimateAndNearby();
                                            }
                                          },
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
                                      Text(
                                          '${LocaleController.instance.tr('dropoff_point')} (or tap map)',
                                          style: const TextStyle(
                                              fontSize: 10,
                                              color: AppTheme.slate500)),
                                      if (_customDestPin != null)
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                _destLoc.address,
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: AppTheme.savingsOrange,
                                                ),
                                              ),
                                            ),
                                            IconButton(
                                              icon: const Icon(Icons.close,
                                                  size: 14),
                                              onPressed: () {
                                                setState(() =>
                                                    _customDestPin = null);
                                                _refreshEstimateAndNearby();
                                              },
                                            ),
                                          ],
                                        )
                                      else
                                        DropdownButtonHideUnderline(
                                          child: DropdownButton<String>(
                                            value: _destinationId,
                                            isDense: true,
                                            isExpanded: true,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                              color: AppTheme.slate900,
                                            ),
                                            items: widget.locations.map((loc) {
                                              return DropdownMenuItem<String>(
                                                value: loc.id,
                                                child: Text(
                                                  '${loc.name} (${loc.city})',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              );
                                            }).toList(),
                                            onChanged: (val) {
                                              if (val != null) {
                                                setState(
                                                    () => _destinationId = val);
                                                _refreshEstimateAndNearby();
                                              }
                                            },
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),

                    if (_bookingMode == 'p2p' && _isParcel) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _parcelNoteController,
                        style: const TextStyle(fontSize: 12),
                        decoration: InputDecoration(
                          labelText:
                              'Parcel Delivery Instructions (recipient phone, fragile)',
                          labelStyle: const TextStyle(fontSize: 11),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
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
                      nearbyDrivers: _nearbyDrivers,
                      liveDriverPosition: liveDriverCoord,
                      onTapMap: _bookingMode == 'p2p'
                          ? (coord) {
                              setState(() => _customDestPin = coord);
                              _refreshEstimateAndNearby();
                            }
                          : null,
                    ),

                    const SizedBox(height: 16),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Flexible(
                          child: Text(
                            'Select Vehicle Type',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.slate900,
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
                        final est = _serverEstimate?.estimates
                            .where((e) => e.vehicleType == v.id)
                            .firstOrNull;
                        final fallbackFare = _bookingMode == 'p2p'
                            ? calculatePointToPointFare(
                                v, _routeMetrics.distanceKm, _isParcel)
                            : null;
                        final totalLkr =
                            est?.totalFareLKR ?? fallbackFare?.totalFareLKR ?? 0;
                        final savLkr = est?.savingsAllocationLKR ??
                            fallbackFare?.savingsAllocationLKR ??
                            0;
                        final eta = est?.etaMins ?? v.etaMins;

                        return InkWell(
                          onTap: () => setState(() => _selectedVehicleId = v.id),
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isSel
                                  ? const Color(0xFFEFF6FF)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: isSel
                                    ? AppTheme.primaryBlue
                                    : AppTheme.slate200,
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
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              v.name,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.slate900,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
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
                                        v.capacity,
                                        style: const TextStyle(
                                          fontSize: 10,
                                          color: AppTheme.slate600,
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
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppTheme.slate200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_bookingMode == 'p2p') ...[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Flexible(
                                  child: Text('Total Estimated Fare',
                                      style: TextStyle(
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
                          const Text(
                            'Select Payment Method',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.slate800,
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
                                          ? const Color(0xFFEFF6FF)
                                          : Colors.white,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: isSel
                                            ? AppTheme.primaryBlue
                                            : AppTheme.slate200,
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
                                            : AppTheme.slate700,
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
          const SizedBox(height: 4),
          Text(
            trip.driverOrRider != null
                ? '${trip.driverOrRider!.name} · ${trip.driverOrRider!.vehicleName} (${trip.driverOrRider!.plateNumber})'
                : 'Dispatching request to nearby online drivers...',
            style: const TextStyle(color: Colors.white, fontSize: 11),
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
          color: isSel ? AppTheme.primaryBlue : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: isSel ? AppTheme.primaryBlue : AppTheme.slate200),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: isSel ? Colors.white : AppTheme.slate700),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isSel ? Colors.white : AppTheme.slate800,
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
    final b = _completedBookingReceipt!;
    return Container(
      color: Colors.black54,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(20),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.8,
        ),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.check_circle,
                          size: 22, color: AppTheme.foodGreen),
                      SizedBox(width: 8),
                      Text(
                        'Booking Dispatched!',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.slate900,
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
                  style:
                      const TextStyle(fontSize: 12, color: AppTheme.slate800)),
              Text('Route: ${b.subtitle}',
                  style:
                      const TextStyle(fontSize: 11, color: AppTheme.slate500)),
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
