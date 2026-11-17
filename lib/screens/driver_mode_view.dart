import 'dart:async';
import 'package:flutter/material.dart';
import '../components/visual_assets.dart';
import '../services/api_client.dart';
import '../services/location_service.dart';
import '../services/socket_service.dart';
import '../theme/app_theme.dart';
import '../types/godude.dart';
import '../utils/calculations.dart';

class DriverModeView extends StatefulWidget {
  final ApiClient apiClient;
  final SocketService socketService;
  final LocationService locationService;
  final CustomerProfile profile;
  final List<SriLankaLocation> locations;
  final int liveOfferSignal;
  final VoidCallback onProfileUpdated;
  final VoidCallback onBackHome;

  const DriverModeView({
    super.key,
    required this.apiClient,
    required this.socketService,
    required this.locationService,
    required this.profile,
    required this.locations,
    this.liveOfferSignal = 0,
    required this.onProfileUpdated,
    required this.onBackHome,
  });

  @override
  State<DriverModeView> createState() => _DriverModeViewState();
}

class _DriverModeViewState extends State<DriverModeView> {
  VehicleTypeId _vehicleType = VehicleTypeId.tuktuk;
  String? _selectedHubId;
  final TextEditingController _vehicleNameController = TextEditingController();
  final TextEditingController _plateController = TextEditingController();
  final TextEditingController _licenseController = TextEditingController();

  bool _isOnline = false;
  bool _isBusy = false;
  String? _statusMessage;
  GpsFix? _lastFix;
  ActivityBooking? _activeTrip;
  List<Map<String, dynamic>> _pendingOffers = [];
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _selectedHubId = widget.profile.selectedLocationId;
    final d = widget.profile.driverProfile;
    if (d != null) {
      _vehicleType = d.vehicleType;
      _vehicleNameController.text = d.vehicleName;
      _plateController.text = d.plateNumber;
      _isOnline = d.isOnline;
      _lastFix = _resolveFallbackFix();
      if (_isOnline) {
        unawaited(_startLiveGpsStream());
      }
    }
    _refreshDriverRequests();
    int tick = 0;
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_isOnline && mounted) {
        _refreshDriverRequests();
        tick++;
        if (tick % 4 == 0) {
          unawaited(_sendPeriodicGpsHeartbeat());
        }
      }
    });
  }

  Future<void> _sendPeriodicGpsHeartbeat() async {
    final fix = await widget.locationService.getCurrentFix() ??
        _lastFix ??
        _resolveFallbackFix();
    if (fix == null || !mounted || !_isOnline) return;
    setState(() => _lastFix = fix);
    widget.socketService.emitDriverLocation(
      lat: fix.lat,
      lng: fix.lng,
      heading: fix.heading,
      speedKmh: fix.speedKmh,
      accuracyM: fix.accuracyM,
      bookingId: _activeTrip?.status == 'On the Way' ? _activeTrip!.id : null,
    );
  }

  @override
  void didUpdateWidget(covariant DriverModeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newDriver = widget.profile.driverProfile;
    if (newDriver != null &&
        oldWidget.profile.driverProfile?.isOnline != newDriver.isOnline) {
      _isOnline = newDriver.isOnline;
    }
    if (widget.liveOfferSignal != oldWidget.liveOfferSignal) {
      _refreshDriverRequests();
    }
  }

  GpsFix? _resolveFallbackFix() {
    if (widget.locations.isEmpty) return null;
    final selectedId = _selectedHubId ?? widget.profile.selectedLocationId;
    final match = widget.locations.firstWhere(
      (l) => l.id == selectedId,
      orElse: () => widget.locations.firstWhere(
        (l) => l.city.toLowerCase() == 'jaffna',
        orElse: () => widget.locations.first,
      ),
    );
    return GpsFix(lat: match.lat, lng: match.lng);
  }

  Future<void> _selectOperatingHub(String locId) async {
    final loc = widget.locations.where((l) => l.id == locId).firstOrNull;
    if (loc == null) return;
    final newFix = GpsFix(lat: loc.lat, lng: loc.lng);
    setState(() {
      _selectedHubId = locId;
      _lastFix = newFix;
      _statusMessage =
          'Operating location set to ${loc.name} (${loc.city}: ${loc.lat.toStringAsFixed(4)}, ${loc.lng.toStringAsFixed(4)})';
    });
    try {
      await widget.apiClient.updateProfile(selectedLocationId: locId);
      if (_isOnline) {
        await widget.apiClient.setDriverAvailability(
          isOnline: true,
          lat: loc.lat,
          lng: loc.lng,
        );
        await _refreshDriverRequests();
      }
      widget.onProfileUpdated();
    } catch (_) {}
  }

  Future<void> _startLiveGpsStream() async {
    await widget.locationService.startLiveStream(
      distanceFilterMeters: 8,
      onFix: (liveFix) {
        if (!mounted) return;
        setState(() => _lastFix = liveFix);
        widget.socketService.emitDriverLocation(
          lat: liveFix.lat,
          lng: liveFix.lng,
          heading: liveFix.heading,
          speedKmh: liveFix.speedKmh,
          accuracyM: liveFix.accuracyM,
          bookingId:
              _activeTrip?.status == 'On the Way' ? _activeTrip!.id : null,
          onAck: (ack) {
            if (ack is Map && ack['tripTelemetry'] is Map && mounted) {
              final t = Map<String, dynamic>.from(ack['tripTelemetry'] as Map);
              if (_activeTrip != null) {
                setState(() {
                  _activeTrip!.actualDistanceKm =
                      (t['actualDistanceKm'] as num?)?.toDouble() ??
                          _activeTrip!.actualDistanceKm;
                  _activeTrip!.elapsedSeconds =
                      (t['elapsedSeconds'] as num?)?.toInt() ??
                          _activeTrip!.elapsedSeconds;
                  _activeTrip!.totalPaidLKR =
                      (t['runningTotalLKR'] as num?)?.toInt() ??
                          _activeTrip!.totalPaidLKR;
                });
              }
            }
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    widget.locationService.stopLiveStream();
    _vehicleNameController.dispose();
    _plateController.dispose();
    _licenseController.dispose();
    super.dispose();
  }

  Future<void> _registerDriver() async {
    if (_vehicleNameController.text.trim().length < 2) {
      setState(() => _statusMessage =
          'Please enter vehicle model & color (min 2 characters).');
      return;
    }
    if (_plateController.text.trim().length < 4) {
      setState(() => _statusMessage = 'Please enter a valid plate number.');
      return;
    }
    setState(() {
      _isBusy = true;
      _statusMessage = null;
    });
    try {
      await widget.apiClient.registerDriver(
        vehicleType: _vehicleType,
        vehicleName: _vehicleNameController.text.trim(),
        plateNumber: _plateController.text.trim(),
        licenseNumber: _licenseController.text.trim(),
      );
      widget.onProfileUpdated();
      setState(() => _statusMessage = 'Driver vehicle profile saved!');
    } catch (e) {
      setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _toggleOnline(bool value) async {
    setState(() {
      _isBusy = true;
      _statusMessage = null;
    });
    try {
      GpsFix? fix = await widget.locationService.getCurrentFix();
      fix ??= _resolveFallbackFix();
      if (fix == null) {
        setState(() {
          _statusMessage =
              'Enable device GPS or load locations before going online.';
        });
        return;
      }

      await widget.apiClient.setDriverAvailability(
        isOnline: value,
        lat: fix.lat,
        lng: fix.lng,
      );

      if (value) {
        await _startLiveGpsStream();
        await _refreshDriverRequests();
      } else {
        await widget.locationService.stopLiveStream();
      }

      if (mounted) {
        setState(() {
          _isOnline = value;
          _lastFix = fix;
          _statusMessage = value
              ? 'You are ONLINE and broadcasting GPS.'
              : 'You are OFFLINE.';
        });
      }
      widget.onProfileUpdated();
    } catch (e) {
      if (mounted) setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _refreshDriverRequests() async {
    if (widget.profile.driverProfile == null) return;
    try {
      final res = await widget.apiClient.fetchDriverRequests();
      if (!mounted) return;
      setState(() {
        _pendingOffers = (res['offers'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _activeTrip = res['activeTrip'] != null
            ? ActivityBooking.fromJson(
                Map<String, dynamic>.from(res['activeTrip'] as Map))
            : null;
      });
    } catch (_) {}
  }

  Future<void> _acceptOffer(String bookingId) async {
    setState(() => _isBusy = true);
    try {
      final trip = await widget.apiClient.acceptRide(bookingId);
      setState(() {
        _activeTrip = trip;
        _pendingOffers.removeWhere((o) => o['id'] == bookingId);
        _statusMessage = 'Accepted ${trip.serviceType} $bookingId! Head to pickup.';
      });
    } catch (e) {
      setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _rejectOffer(String bookingId) async {
    setState(() => _isBusy = true);
    try {
      await widget.apiClient.rejectRide(bookingId);
      setState(() {
        _pendingOffers.removeWhere((o) => o['id'] == bookingId);
        _statusMessage = 'Declined request $bookingId.';
      });
    } catch (e) {
      setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _cancelAssignedTrip() async {
    final trip = _activeTrip;
    if (trip == null) return;
    setState(() => _isBusy = true);
    try {
      await widget.apiClient.cancelBooking(
        trip.id,
        reason: 'Driver released assignment for re-dispatch',
      );
      setState(() {
        _activeTrip = null;
        _statusMessage =
            'Assignment ${trip.id} released and re-queued for other nearby drivers.';
      });
      await _refreshDriverRequests();
    } catch (e) {
      setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _advanceTrip(String action) async {
    final trip = _activeTrip;
    if (trip == null) return;
    setState(() => _isBusy = true);
    try {
      ActivityBooking updated;
      if (action == 'arrive') {
        updated = await widget.apiClient.arriveRide(trip.id);
      } else if (action == 'start') {
        updated = await widget.apiClient.startRide(trip.id);
      } else {
        updated = await widget.apiClient.completeRide(trip.id);
      }
      final isDone =
          updated.status == 'Completed' || updated.status == 'Delivered';
      setState(() {
        _activeTrip = isDone ? null : updated;
        _statusMessage = isDone
            ? '${updated.serviceType} ${updated.id} completed! Fare: LKR ${formatLKR(updated.totalPaidLKR)}'
            : 'Status updated: ${updated.status}';
      });
    } catch (e) {
      setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasDriverProfile = widget.profile.driverProfile != null;

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            decoration: const BoxDecoration(
              color: AppTheme.darkNavy,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(26)),
            ),
            child: SafeArea(
              bottom: false,
              child: Row(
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
                          Icon(Icons.arrow_back, size: 16, color: Colors.white),
                          SizedBox(width: 4),
                          Text('Home',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'Driver Partner Console',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                              color: AppTheme.skyBlue,
                              fontSize: 15,
                              fontWeight: FontWeight.w900),
                        ),
                        Text(
                          'Real-Time Dispatch & GPS Meter',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                              color: Color(0xFFBAE6FD),
                              fontSize: 10,
                              fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_statusMessage != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: AppTheme.primaryBlue.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      _statusMessage!,
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.darkNavy),
                    ),
                  ),

                // Vehicle Registration / Status Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppTheme.slate200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              hasDriverProfile
                                  ? 'Vehicle & Online Status'
                                  : 'Register as Driver Partner',
                              style: const TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w900),
                            ),
                          ),
                          if (hasDriverProfile)
                            Switch(
                              value: _isOnline,
                              activeThumbColor: AppTheme.foodGreen,
                              onChanged: _isBusy ? null : _toggleOnline,
                            ),
                        ],
                      ),
                      if (hasDriverProfile && _lastFix != null)
                        Text(
                          'GPS Lock: ${_lastFix!.lat.toStringAsFixed(5)}, ${_lastFix!.lng.toStringAsFixed(5)}',
                          style: const TextStyle(
                              fontSize: 11, color: AppTheme.foodGreen),
                        ),
                      if (widget.locations.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          key: ValueKey(_selectedHubId),
                          initialValue: widget.locations.any(
                                  (l) => l.id == _selectedHubId)
                              ? _selectedHubId
                              : widget.locations.first.id,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Operating City / GPS Hub',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: widget.locations
                              .map(
                                (loc) => DropdownMenuItem<String>(
                                  value: loc.id,
                                  child: Text(
                                    '${loc.city} · ${loc.name}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) _selectOperatingHub(v);
                          },
                        ),
                      ],
                      const SizedBox(height: 10),
                      DropdownButtonFormField<VehicleTypeId>(
                        initialValue: _vehicleType,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Vehicle Category',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: const [
                          DropdownMenuItem(
                              value: VehicleTypeId.bike,
                              child: Text('Scooter / Bike')),
                          DropdownMenuItem(
                              value: VehicleTypeId.tuktuk,
                              child: Text('Three-Wheeler (Tuk-Tuk)')),
                          DropdownMenuItem(
                              value: VehicleTypeId.car,
                              child: Text('Car (AC Sedan)')),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _vehicleType = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _vehicleNameController,
                        decoration: const InputDecoration(
                          labelText: 'Vehicle Model & Color',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _plateController,
                        decoration: const InputDecoration(
                          labelText: 'Plate Number (e.g. WP ABG-9124)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _licenseController,
                        decoration: const InputDecoration(
                          labelText: 'Driving License Number (Optional)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ElevatedButton(
                        onPressed: _isBusy ? null : _registerDriver,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.darkNavy,
                          foregroundColor: Colors.white,
                        ),
                        child: Text(hasDriverProfile
                            ? 'Update Vehicle Info'
                            : 'Register Driver Account'),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // Active Trip Card
                if (_activeTrip != null) ...[
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppTheme.darkNavy,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Active ${_activeTrip!.serviceType} · ${_activeTrip!.id} (${_activeTrip!.status})',
                          style: const TextStyle(
                              color: AppTheme.skyBlue,
                              fontSize: 13,
                              fontWeight: FontWeight.w900),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${_activeTrip!.pickupAddress} → ${_activeTrip!.destinationAddress}',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Distance: ${_activeTrip!.distanceKm.toStringAsFixed(2)} km · Fare: LKR ${formatLKR(_activeTrip!.totalPaidLKR)}',
                          style: const TextStyle(
                              color: AppTheme.foodYellow,
                              fontSize: 14,
                              fontWeight: FontWeight.w900),
                        ),
                        if (_activeTrip!.pickupLat != null &&
                            _activeTrip!.pickupLng != null) ...[
                          const SizedBox(height: 10),
                          LiveRouteMap(
                            height: 180,
                            origin: SriLankaLocation(
                              id: 'drv-pickup-${_activeTrip!.id}',
                              name: _activeTrip!.pickupAddress,
                              area: '',
                              city: 'Sri Lanka',
                              address: _activeTrip!.pickupAddress,
                              lat: _activeTrip!.pickupLat!,
                              lng: _activeTrip!.pickupLng!,
                            ),
                            destination: _activeTrip!.destLat != null &&
                                    _activeTrip!.destLng != null
                                ? SriLankaLocation(
                                    id: 'drv-dest-${_activeTrip!.id}',
                                    name: _activeTrip!.destinationAddress,
                                    area: '',
                                    city: 'Sri Lanka',
                                    address: _activeTrip!.destinationAddress,
                                    lat: _activeTrip!.destLat!,
                                    lng: _activeTrip!.destLng!,
                                  )
                                : null,
                            vehicleType: _vehicleType,
                            distanceKm: _activeTrip!.distanceKm,
                            etaMins: _activeTrip!.etaMins,
                            isFlexibleMode:
                                _activeTrip!.bookingMode == 'flexible',
                            isTripActive: _activeTrip!.status == 'On the Way',
                            routePolyline: _activeTrip!.routePolyline,
                            liveDriverPosition: _lastFix?.toCoord(),
                          ),
                        ],
                        const SizedBox(height: 12),
                        if (_activeTrip!.status == 'Rider Assigned')
                          ElevatedButton(
                            onPressed:
                                _isBusy ? null : () => _advanceTrip('arrive'),
                            style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryBlue,
                                foregroundColor: Colors.white),
                            child: Text(
                              _activeTrip!.serviceType == 'Food Delivery'
                                  ? 'Arrived at Restaurant'
                                  : 'Arrived at Pickup',
                            ),
                          )
                        else if (_activeTrip!.status == 'Arrived')
                          ElevatedButton(
                            onPressed:
                                _isBusy ? null : () => _advanceTrip('start'),
                            style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.foodGreen,
                                foregroundColor: Colors.white),
                            child: Text(
                              _activeTrip!.serviceType == 'Food Delivery'
                                  ? 'Confirm Food Collected (Out for Delivery)'
                                  : _activeTrip!.serviceType ==
                                          'Parcel Delivery'
                                      ? 'Confirm Parcel Collected (In Transit)'
                                      : 'Start Trip (Begin GPS Meter)',
                            ),
                          )
                        else if (_activeTrip!.status == 'On the Way')
                          ElevatedButton(
                            onPressed:
                                _isBusy ? null : () => _advanceTrip('complete'),
                            style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.savingsOrange,
                                foregroundColor: Colors.white),
                            child: Text(
                              _activeTrip!.serviceType == 'Food Delivery'
                                  ? 'Confirm Food Delivered'
                                  : _activeTrip!.serviceType ==
                                          'Parcel Delivery'
                                      ? 'Confirm Parcel Delivered'
                                      : 'Complete Trip & Settle Fare',
                            ),
                          ),
                        if (_activeTrip!.status == 'Rider Assigned' ||
                            _activeTrip!.status == 'Arrived') ...[
                          const SizedBox(height: 8),
                          OutlinedButton(
                            onPressed: _isBusy ? null : _cancelAssignedTrip,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.redAccent,
                              side: const BorderSide(color: Colors.redAccent),
                            ),
                            child: const Text('Release & Reassign to Another Driver'),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // Incoming Ride Requests
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        'Incoming Ride Requests',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w900),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _refreshDriverRequests,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Refresh'),
                    ),
                  ],
                ),
                if (_pendingOffers.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppTheme.slate200),
                    ),
                    child: Text(
                      _isOnline
                          ? 'Listening for nearby passenger, parcel & food delivery requests...'
                          : 'Go ONLINE above to receive ride requests.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.slate500),
                    ),
                  )
                else
                  ..._pendingOffers.map((o) {
                    final id = o['id'] as String;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppTheme.primaryBlue),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${o['serviceType']} · $id',
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w900),
                          ),
                          Text(
                            '${o['pickupAddress']} → ${o['destinationAddress']}',
                            style: const TextStyle(
                                fontSize: 11, color: AppTheme.slate600),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: ElevatedButton(
                                  onPressed:
                                      _isBusy ? null : () => _acceptOffer(id),
                                  style: ElevatedButton.styleFrom(
                                      backgroundColor: AppTheme.foodGreen,
                                      foregroundColor: Colors.white),
                                  child: Text(
                                      'Accept (LKR ${formatLKR((o['totalPaidLKR'] as num?) ?? 0)})'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed:
                                      _isBusy ? null : () => _rejectOffer(id),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.red,
                                    side: const BorderSide(color: Colors.red),
                                  ),
                                  child: const Text('Decline'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
