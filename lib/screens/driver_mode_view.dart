import 'dart:async';
import 'package:flutter/material.dart';
import '../components/glass_ui.dart';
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
  final TextEditingController _vehicleNameController = TextEditingController();
  final TextEditingController _plateController = TextEditingController();
  final TextEditingController _licenseController = TextEditingController();

  bool _isOnline = false;
  bool _isBusy = false;
  String _driverSubTab = 'dashboard'; // 'dashboard' | 'profile'
  String? _statusMessage;
  GpsFix? _lastFix;
  String? _operatingCity;
  GpsFixStatus? _gpsIssue;
  String? _gpsErrorMessage;
  bool _isResolvingGps = false;
  ActivityBooking? _activeTrip;
  List<Map<String, dynamic>> _pendingOffers = [];
  Timer? _pollTimer;
  Timer? _waitTickTimer;
  int _liveWaitSeconds = 0;
  int _walletBalanceLKR = 0;
  int _pendingSavingsDebtLKR = 0;

  @override
  void initState() {
    super.initState();
    final d = widget.profile.driverProfile;
    if (d != null) {
      _vehicleType = d.vehicleType;
      _vehicleNameController.text = d.vehicleName;
      _plateController.text = d.plateNumber;
      _licenseController.text = d.licenseNumber;
      _isOnline = d.isOnline;
      _operatingCity = d.operatingCity;
      _walletBalanceLKR = d.walletBalanceLKR;
      _pendingSavingsDebtLKR = d.pendingSavingsDebtLKR;
      unawaited(_acquireAndSyncGps());
      if (_isOnline) {
        unawaited(_startLiveGpsStream());
      }
      unawaited(_refreshDriverWallet());
    }
    _refreshDriverRequests();
    int tick = 0;
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) return;
      tick++;
      if (_isOnline) {
        _refreshDriverRequests();
        if (tick % 4 == 0) {
          unawaited(_sendPeriodicGpsHeartbeat());
        }
      } else if (tick % 4 == 0 &&
          (!(widget.socketService.isConnected) ||
              !(widget.profile.driverProfile?.isApprovedForWork ?? false))) {
        // Fallback reconciliation every 20s when offline/unapproved or socket disconnected
        widget.onProfileUpdated();
      }
    });
  }

  Future<void> _refreshDriverWallet() async {
    try {
      final w = await widget.apiClient.fetchDriverWallet();
      if (!mounted) return;
      setState(() {
        _walletBalanceLKR =
            (w['walletBalanceLKR'] as num?)?.toInt() ?? _walletBalanceLKR;
        _pendingSavingsDebtLKR =
            (w['pendingSavingsDebtLKR'] as num?)?.toInt() ??
                _pendingSavingsDebtLKR;
      });
    } catch (_) {}
  }

  void _syncWaitTimerTicker() {
    final trip = _activeTrip;
    if (trip != null &&
        trip.isReturnTrip &&
        trip.status == 'Waiting for Return' &&
        trip.waitStartedAt != null) {
      final started = DateTime.tryParse(trip.waitStartedAt!);
      if (started != null) {
        _liveWaitSeconds =
            DateTime.now().difference(started).inSeconds.clamp(0, 86400);
      }
      if (_waitTickTimer == null || !_waitTickTimer!.isActive) {
        _waitTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          final s = DateTime.tryParse(_activeTrip?.waitStartedAt ?? '');
          if (s == null || _activeTrip?.status != 'Waiting for Return') {
            _waitTickTimer?.cancel();
            _waitTickTimer = null;
            return;
          }
          setState(() {
            _liveWaitSeconds =
                DateTime.now().difference(s).inSeconds.clamp(0, 86400);
          });
        });
      }
    } else {
      _waitTickTimer?.cancel();
      _waitTickTimer = null;
      _liveWaitSeconds = trip?.waitSeconds ?? 0;
    }
  }

  Future<void> _acquireAndSyncGps({bool showErrors = false}) async {
    if (_isResolvingGps) return;
    if (mounted) setState(() => _isResolvingGps = true);
    try {
      final res = await widget.locationService.getCurrentFixDetailed();
      if (!mounted) return;
      if (!res.isOk || res.fix == null) {
        setState(() {
          _gpsIssue = res.status;
          _gpsErrorMessage = res.errorMessage;
          if (showErrors) {
            _statusMessage = res.errorMessage;
          }
        });
        return;
      }

      final fix = res.fix!;
      setState(() {
        _lastFix = fix;
        _gpsIssue = null;
        _gpsErrorMessage = null;
      });

      try {
        final geo = await widget.apiClient.reverseGeocode(fix.lat, fix.lng);
        if (mounted) {
          setState(() => _operatingCity = geo.city);
        }
      } catch (_) {}

      if (_isOnline) {
        await _broadcastFix(fix);
      }
    } finally {
      if (mounted) setState(() => _isResolvingGps = false);
    }
  }

  Future<void> _broadcastFix(GpsFix fix) async {
    if (!fix.isValidCoordinate) return;
    if (widget.socketService.isConnected) {
      widget.socketService.emitDriverLocation(
        lat: fix.lat,
        lng: fix.lng,
        heading: fix.heading,
        speedKmh: fix.speedKmh,
        accuracyM: fix.accuracyM,
        bookingId: _activeTrip?.id,
      );
    } else {
      try {
        await widget.apiClient.sendDriverLocation(
          lat: fix.lat,
          lng: fix.lng,
          heading: fix.heading,
          speedKmh: fix.speedKmh,
          accuracyM: fix.accuracyM,
          bookingId: _activeTrip?.id,
        );
      } catch (_) {}
    }
  }

  Future<void> _sendPeriodicGpsHeartbeat() async {
    final res = await widget.locationService.getCurrentFixDetailed();
    if (!mounted || !_isOnline) return;
    if (!res.isOk || res.fix == null) {
      setState(() {
        _gpsIssue = res.status;
        _gpsErrorMessage = res.errorMessage;
      });
      return;
    }
    final fix = res.fix!;
    setState(() {
      _lastFix = fix;
      _gpsIssue = null;
      _gpsErrorMessage = null;
    });
    if (_operatingCity == null || _operatingCity!.isEmpty) {
      try {
        final geo = await widget.apiClient.reverseGeocode(fix.lat, fix.lng);
        if (mounted) setState(() => _operatingCity = geo.city);
      } catch (_) {}
    }
    await _broadcastFix(fix);
  }

  @override
  void didUpdateWidget(covariant DriverModeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldDriver = oldWidget.profile.driverProfile;
    final newDriver = widget.profile.driverProfile;
    final wasApproved = oldDriver?.isApprovedForWork ?? false;
    final isNowApproved = newDriver?.isApprovedForWork ?? false;

    if (newDriver != null &&
        oldDriver?.isOnline != newDriver.isOnline) {
      _isOnline = newDriver.isOnline;
      if (!newDriver.isOnline) {
        widget.locationService.stopLiveStream();
      }
    }
    if (wasApproved != isNowApproved) {
      if (isNowApproved) {
        _statusMessage =
            'Verification approved by GoDude Admin! You can now go online and accept trips.';
      } else {
        _isOnline = false;
        _pendingOffers = [];
        widget.locationService.stopLiveStream();
        _statusMessage =
            'Your driver verification status changed (${newDriver?.driverState == "UNAVAILABLE" ? "Suspended / Rejected" : "Pending Approval"}).';
      }
    }
    if (newDriver?.operatingCity != null && _operatingCity == null) {
      _operatingCity = newDriver!.operatingCity;
    }
    if (widget.liveOfferSignal != oldWidget.liveOfferSignal) {
      _refreshDriverRequests();
    }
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
          bookingId: _activeTrip?.id,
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
    _waitTickTimer?.cancel();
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
      setState(() => _statusMessage =
          'Driver vehicle submitted! Admin approval is required before you can go online.');
    } catch (e) {
      setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _toggleOnline(bool value) async {
    final driverProfile = widget.profile.driverProfile;
    if (value && driverProfile != null && !driverProfile.isApprovedForWork) {
      setState(() {
        _isOnline = false;
        _statusMessage =
            'Your driver & vehicle account is pending GoDude Admin approval. You can go online once approved.';
      });
      return;
    }
    setState(() {
      _isBusy = true;
      _statusMessage = null;
    });
    try {
      final res = await widget.locationService.getCurrentFixDetailed();
      final fix = res.isOk ? res.fix : null;

      if (value && fix == null) {
        if (mounted) {
          setState(() {
            _gpsIssue = res.status;
            _gpsErrorMessage = res.errorMessage ??
                'Enable device GPS and grant location permission to go online.';
            _statusMessage = _gpsErrorMessage;
          });
        }
        return;
      }

      await widget.apiClient.setDriverAvailability(
        isOnline: value,
        lat: fix?.lat,
        lng: fix?.lng,
        accuracyM: fix?.accuracyM,
      );

      if (value && fix != null) {
        setState(() {
          _gpsIssue = null;
          _gpsErrorMessage = null;
          _lastFix = fix;
        });
        try {
          final geo = await widget.apiClient.reverseGeocode(fix.lat, fix.lng);
          if (mounted) setState(() => _operatingCity = geo.city);
        } catch (_) {}
        await _startLiveGpsStream();
        await _refreshDriverRequests();
      } else {
        await widget.locationService.stopLiveStream();
      }

      if (mounted) {
        setState(() {
          _isOnline = value;
          _statusMessage = value
              ? 'You are ONLINE and broadcasting live GPS${_operatingCity != null ? ' ($_operatingCity)' : ''}.'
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
      _syncWaitTimerTicker();
    } catch (_) {}
  }

  Future<void> _acceptOffer(String bookingId) async {
    setState(() => _isBusy = true);
    try {
      final trip = await widget.apiClient.acceptRide(bookingId);
      widget.socketService.subscribeToBooking(trip.id);
      setState(() {
        _activeTrip = trip;
        _pendingOffers.removeWhere((o) => o['id'] == bookingId);
        _statusMessage = 'Accepted ${trip.serviceType} $bookingId! Head to pickup.';
      });
      unawaited(_sendPeriodicGpsHeartbeat());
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
    final isStructuredParcel =
        trip.serviceType == 'Parcel Delivery' && trip.parcelDetails != null;

    if (isStructuredParcel && action == 'start') {
      await _promptAndConfirmParcelPickup(trip);
      return;
    }
    if (isStructuredParcel && action == 'complete') {
      await _promptAndCompleteParcelDelivery(trip);
      return;
    }
    if (isStructuredParcel && action == 'fail') {
      await _promptAndReportParcelFailure(trip);
      return;
    }

    setState(() => _isBusy = true);
    try {
      ActivityBooking updated;
      if (action == 'arrive') {
        updated = await widget.apiClient.arriveRide(trip.id);
      } else if (action == 'arrived_dest') {
        updated = await widget.apiClient.markParcelArrivedDestination(trip.id);
      } else if (action == 'return_complete') {
        updated = await widget.apiClient.completeParcelReturn(trip.id);
      } else if (action == 'start') {
        updated = await widget.apiClient.startRide(trip.id);
      } else if (action == 'complete_outbound') {
        updated = await widget.apiClient.completeOutboundRide(trip.id);
      } else if (action == 'start_wait') {
        updated = await widget.apiClient.startReturnWaitTimer(trip.id);
      } else if (action == 'start_return') {
        updated = await widget.apiClient.startReturnRide(trip.id);
      } else {
        updated = await widget.apiClient.completeRide(trip.id);
      }
      final isDone = updated.status == 'Completed' ||
          updated.status == 'Delivered' ||
          updated.status == 'Return Scheduled' ||
          updated.status == 'Returned to Sender' ||
          updated.status == 'Delivery Failed';
      setState(() {
        _activeTrip = isDone ? null : updated;
        _statusMessage = isDone
            ? '${updated.serviceType} ${updated.id} updated: ${updated.status} · Fare: LKR ${formatLKR(updated.totalPaidLKR)}'
            : 'Status updated: ${updated.status}';
      });
      _syncWaitTimerTicker();
      if (isDone) {
        unawaited(_refreshDriverWallet());
      }
    } catch (e) {
      setState(() => _statusMessage = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _promptAndConfirmParcelPickup(ActivityBooking trip) async {
    final otpCtrl = TextEditingController();
    final condCtrl = TextEditingController(text: 'Good / Sealed');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Parcel Handover Verification'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Enter the 6-digit Pickup OTP provided by the sender.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: otpCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Pickup OTP (6 digits)'),
            ),
            TextField(
              controller: condCtrl,
              decoration: const InputDecoration(labelText: 'Parcel Condition'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Confirm Collected'),
          ),
        ],
      ),
    );
    final otp = otpCtrl.text.trim();
    final cond = condCtrl.text.trim();
    otpCtrl.dispose();
    condCtrl.dispose();
    if (ok != true || otp.isEmpty) return;
    setState(() => _isBusy = true);
    try {
      final updated = await widget.apiClient.confirmParcelPickup(
        trip.id,
        pickupOtp: otp,
        parcelCondition: cond,
        lat: _lastFix?.lat,
        lng: _lastFix?.lng,
      );
      if (mounted) {
        setState(() {
          _activeTrip = updated;
          _statusMessage = 'Parcel ${trip.id} collected & in transit!';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _promptAndCompleteParcelDelivery(ActivityBooking trip) async {
    final otpCtrl = TextEditingController();
    final recCtrl = TextEditingController(
      text: trip.parcelDetails?['recipientName'] as String? ?? '',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Recipient Delivery OTP Verification'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Verify the 6-digit Delivery OTP with the recipient before completing delivery.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: otpCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Delivery OTP (6 digits)'),
            ),
            TextField(
              controller: recCtrl,
              decoration: const InputDecoration(labelText: 'Verified Recipient Name'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Verify & Complete'),
          ),
        ],
      ),
    );
    final otp = otpCtrl.text.trim();
    final recName = recCtrl.text.trim();
    otpCtrl.dispose();
    recCtrl.dispose();
    if (ok != true || otp.isEmpty) return;
    setState(() => _isBusy = true);
    try {
      final updated = await widget.apiClient.completeParcelDelivery(
        trip.id,
        deliveryOtp: otp,
        recipientVerifiedName: recName,
        lat: _lastFix?.lat,
        lng: _lastFix?.lng,
      );
      if (mounted) {
        setState(() {
          _activeTrip = null;
          _statusMessage =
              'Parcel ${updated.id} delivered! Rider earnings: LKR ${formatLKR(updated.riderEarningsLKR)}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _promptAndReportParcelFailure(ActivityBooking trip) async {
    final reasonCtrl = TextEditingController(text: 'Recipient unavailable');
    bool initiateReturn = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Report Delivery Failure'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Failure Reason',
                  hintText: 'e.g. Recipient refused / unreachable',
                ),
              ),
              CheckboxListTile(
                value: initiateReturn,
                onChanged: (v) => setDlgState(() => initiateReturn = v ?? true),
                title: const Text('Initiate Return to Sender',
                    style: TextStyle(fontSize: 12)),
                contentPadding: EdgeInsets.zero,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Submit Report'),
            ),
          ],
        ),
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (ok != true || reason.isEmpty) return;
    setState(() => _isBusy = true);
    try {
      final updated = await widget.apiClient.markParcelDeliveryFailed(
        trip.id,
        reason: reason,
        initiateReturn: initiateReturn,
      );
      if (mounted) {
        setState(() {
          _activeTrip = initiateReturn ? updated : null;
          _statusMessage = 'Parcel ${trip.id} marked: ${updated.status}.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = e.toString().replaceFirst('Exception: ', ''));
      }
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
          GlassHeroHeader(
            glowColor: AppTheme.skyBlue,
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
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.arrow_back,
                                size: 16, color: Colors.white),
                            SizedBox(width: 4),
                            Text('Account',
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
                if (hasDriverProfile) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () =>
                                setState(() => _driverSubTab = 'dashboard'),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: _driverSubTab == 'dashboard'
                                    ? AppTheme.primaryBlue
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.speed_rounded,
                                    size: 15,
                                    color: _driverSubTab == 'dashboard'
                                        ? Colors.white
                                        : Colors.white70,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Dashboard',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: _driverSubTab == 'dashboard'
                                            ? Colors.white
                                            : Colors.white70,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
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
                            onTap: () =>
                                setState(() => _driverSubTab = 'profile'),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: _driverSubTab == 'profile'
                                    ? AppTheme.primaryBlue
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.badge_rounded,
                                    size: 15,
                                    color: _driverSubTab == 'profile'
                                        ? Colors.white
                                        : Colors.white70,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Driver Profile',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: _driverSubTab == 'profile'
                                            ? Colors.white
                                            : Colors.white70,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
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
              ],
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

                if (!hasDriverProfile || _driverSubTab == 'profile') ...[
                  // Dedicated Driver Profile Section (Personal Details, Verification Docs, Vehicle & Licence Info)
                  GlassCard(
                    padding: const EdgeInsets.all(16),
                    borderRadius: 22,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: AppTheme.primaryBlue
                                    .withValues(alpha: 0.14),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.person_pin_rounded,
                                color: AppTheme.primaryBlue,
                                size: 24,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.profile.fullName,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w900,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                  Text(
                                    '${widget.profile.phone.isNotEmpty ? widget.profile.phone : widget.profile.email} · ${widget.profile.accountId}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.secondaryText(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (hasDriverProfile)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFEF3C7),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '${widget.profile.driverProfile!.rating.toStringAsFixed(1)} ★ · ${widget.profile.driverProfile!.totalTrips} trips',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF92400E),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (hasDriverProfile) ...[
                    GlassCard(
                      padding: const EdgeInsets.all(16),
                      borderRadius: 22,
                      child: Builder(builder: (ctx) {
                        final drv = widget.profile.driverProfile!;
                        final hasLicense =
                            _licenseController.text.trim().isNotEmpty;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Verification & Compliance Documents',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Icon(
                                  drv.isVerified
                                      ? Icons.verified_rounded
                                      : Icons.pending_actions_rounded,
                                  size: 18,
                                  color: drv.isVerified
                                      ? AppTheme.foodGreen
                                      : const Color(0xFFD97706),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Driver Identity & Background Check',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                ),
                                GlassStatusPill(
                                  label: drv.isVerified
                                      ? 'VERIFIED'
                                      : 'PENDING ADMIN',
                                  color: drv.isVerified
                                      ? AppTheme.foodGreen
                                      : const Color(0xFFD97706),
                                ),
                              ],
                            ),
                            const Divider(height: 16),
                            Row(
                              children: [
                                Icon(
                                  drv.vehicleApproved
                                      ? Icons.directions_car_filled_rounded
                                      : Icons.car_repair_rounded,
                                  size: 18,
                                  color: drv.vehicleApproved
                                      ? AppTheme.foodGreen
                                      : const Color(0xFFD97706),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Vehicle Registration (${drv.plateNumber})',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                ),
                                GlassStatusPill(
                                  label: drv.vehicleApproved
                                      ? 'APPROVED'
                                      : 'PENDING ADMIN',
                                  color: drv.vehicleApproved
                                      ? AppTheme.foodGreen
                                      : const Color(0xFFD97706),
                                ),
                              ],
                            ),
                            const Divider(height: 16),
                            Row(
                              children: [
                                Icon(
                                  hasLicense
                                      ? Icons.badge_rounded
                                      : Icons.info_outline_rounded,
                                  size: 18,
                                  color: hasLicense
                                      ? AppTheme.primaryBlue
                                      : AppTheme.slate400,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Driving Licence Number',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                ),
                                Text(
                                  hasLicense
                                      ? _licenseController.text.trim()
                                      : 'Not set yet',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: hasLicense
                                        ? AppTheme.primaryBlue
                                        : AppTheme.mutedText(context),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        );
                      }),
                    ),
                    const SizedBox(height: 12),
                  ],
                  GlassCard(
                    padding: const EdgeInsets.all(16),
                    borderRadius: 22,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          hasDriverProfile
                              ? 'Vehicle Information & Driving Licence'
                              : 'Register as Driver Partner',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 12),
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
                            labelText: 'Driving Licence Number',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton(
                          onPressed: _isBusy ? null : _registerDriver,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.darkNavy,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          child: Text(hasDriverProfile
                              ? 'Save Vehicle & Licence Details'
                              : 'Register Driver Account'),
                        ),
                      ],
                    ),
                  ),
                ] else ...[
                  // Simplified PickMe/Uber-inspired Driver Dashboard
                  // Prominent Online/Offline Control + Active Trip + Incoming Requests
                  GlassCard(
                    padding: const EdgeInsets.all(16),
                    borderRadius: 22,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Builder(builder: (ctx) {
                                final drv = widget.profile.driverProfile!;
                                final liveState = _activeTrip != null
                                    ? (drv.driverState == 'OFFLINE'
                                        ? 'ASSIGNED'
                                        : drv.driverState)
                                    : (_isOnline
                                        ? (_pendingOffers.isNotEmpty
                                            ? 'RESERVED'
                                            : (drv.driverState == 'OFFLINE'
                                                ? 'AVAILABLE'
                                                : drv.driverState))
                                        : 'OFFLINE');
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _isOnline && drv.isApprovedForWork
                                          ? 'YOU ARE ONLINE'
                                          : 'YOU ARE OFFLINE',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w900,
                                        color:
                                            _isOnline && drv.isApprovedForWork
                                                ? AppTheme.foodGreen
                                                : AppTheme.primaryText(context),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        GlassStatusPill(
                                          label: GlassStatusPill
                                              .formatDriverStateLabel(
                                                  liveState),
                                          color: GlassStatusPill
                                              .colorForDriverState(liveState),
                                        ),
                                        GlassStatusPill(
                                          label: drv.isApprovedForWork
                                              ? 'Verified Partner'
                                              : 'Pending Approval',
                                          color: drv.isApprovedForWork
                                              ? AppTheme.foodGreen
                                              : const Color(0xFFD97706),
                                        ),
                                      ],
                                    ),
                                  ],
                                );
                              }),
                            ),
                            Switch(
                              value: _isOnline &&
                                  (widget.profile.driverProfile
                                          ?.isApprovedForWork ??
                                      false),
                              activeThumbColor: AppTheme.foodGreen,
                              onChanged: (_isBusy ||
                                      !(widget.profile.driverProfile
                                              ?.isApprovedForWork ??
                                          false))
                                  ? null
                                  : _toggleOnline,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Builder(builder: (ctx) {
                          final drv = widget.profile.driverProfile!;
                          final canToggle = !_isBusy && drv.isApprovedForWork;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!drv.isApprovedForWork)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: drv.driverState == 'UNAVAILABLE'
                                        ? const Color(0xFFFEF2F2)
                                        : const Color(0xFFFFFBEB),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: drv.driverState == 'UNAVAILABLE'
                                          ? const Color(0xFFFCA5A5)
                                          : const Color(0xFFFDE68A),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        drv.driverState == 'UNAVAILABLE'
                                            ? Icons.gpp_bad_rounded
                                            : Icons.hourglass_top_rounded,
                                        size: 16,
                                        color: drv.driverState == 'UNAVAILABLE'
                                            ? const Color(0xFFDC2626)
                                            : const Color(0xFFD97706),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          drv.driverState == 'UNAVAILABLE'
                                              ? 'Driver verification rejected or suspended by Admin. Review Driver Profile details.'
                                              : 'Awaiting GoDude Admin verification. This screen unlocks automatically once approved.',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color:
                                                drv.driverState == 'UNAVAILABLE'
                                                    ? const Color(0xFF991B1B)
                                                    : const Color(0xFF92400E),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ElevatedButton.icon(
                                onPressed: canToggle
                                    ? () => _toggleOnline(!_isOnline)
                                    : null,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor:
                                      _isOnline && drv.isApprovedForWork
                                          ? const Color(0xFFDC2626)
                                          : AppTheme.foodGreen,
                                  foregroundColor: Colors.white,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 12),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                icon: Icon(
                                  _isOnline && drv.isApprovedForWork
                                      ? Icons.power_settings_new_rounded
                                      : Icons.play_circle_fill_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  _isOnline && drv.isApprovedForWork
                                      ? 'GO OFFLINE'
                                      : 'GO ONLINE FOR TRIPS',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ],
                          );
                        }),
                        const SizedBox(height: 10),
                        InkWell(
                          onTap: () =>
                              setState(() => _driverSubTab = 'profile'),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: AppTheme.softSurface(context),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    '${widget.profile.driverProfile!.vehicleName} · ${widget.profile.driverProfile!.plateNumber}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                ),
                                const Text(
                                  'Driver Profile →',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.primaryBlue,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryBlue.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppTheme.primaryBlue.withValues(alpha: 0.2),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.account_balance_wallet,
                                      size: 15, color: AppTheme.primaryBlue),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Rider Wallet: LKR ${formatLKR(_walletBalanceLKR)}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                ],
                              ),
                              if (_pendingSavingsDebtLKR > 0)
                                Text(
                                  'Pending Recovery: LKR ${formatLKR(_pendingSavingsDebtLKR)}',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFFD97706),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (_lastFix != null && _gpsIssue == null)
                          Row(
                            children: [
                              const Icon(Icons.gps_fixed,
                                  size: 14, color: AppTheme.foodGreen),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Live GPS${_operatingCity != null ? ' · $_operatingCity' : ''}: ${_lastFix!.lat.toStringAsFixed(5)}, ${_lastFix!.lng.toStringAsFixed(5)}',
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.foodGreen),
                                ),
                              ),
                              TextButton(
                                onPressed: _isResolvingGps
                                    ? null
                                    : () =>
                                        _acquireAndSyncGps(showErrors: true),
                                style: TextButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 8),
                                  minimumSize: const Size(0, 28),
                                ),
                                child: Text(
                                  _isResolvingGps
                                      ? 'Locating...'
                                      : 'Refresh GPS',
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ),
                            ],
                          )
                        else
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF7ED),
                              borderRadius: BorderRadius.circular(12),
                              border:
                                  Border.all(color: const Color(0xFFFDBA74)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  _gpsErrorMessage ??
                                      (_isResolvingGps
                                          ? 'Acquiring live device GPS coordinates...'
                                          : 'Live device GPS not locked yet.'),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF9A3412),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: _isResolvingGps
                                            ? null
                                            : () => _acquireAndSyncGps(
                                                showErrors: true),
                                        icon: const Icon(Icons.my_location,
                                            size: 14),
                                        label: const Text('Retry GPS',
                                            style: TextStyle(fontSize: 11)),
                                      ),
                                    ),
                                    if (_gpsIssue ==
                                            GpsFixStatus.serviceDisabled ||
                                        _gpsIssue ==
                                            GpsFixStatus
                                                .permissionDeniedForever) ...[
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: ElevatedButton(
                                          onPressed: () {
                                            if (_gpsIssue ==
                                                GpsFixStatus.serviceDisabled) {
                                              widget.locationService
                                                  .openLocationSettings();
                                            } else {
                                              widget.locationService
                                                  .openAppSettings();
                                            }
                                          },
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor:
                                                AppTheme.primaryBlue,
                                            foregroundColor: Colors.white,
                                          ),
                                          child: Text(
                                            _gpsIssue ==
                                                    GpsFixStatus.serviceDisabled
                                                ? 'Enable GPS'
                                                : 'App Settings',
                                            style:
                                                const TextStyle(fontSize: 11),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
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
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  'Active ${_activeTrip!.serviceType} · ${_activeTrip!.id} (${_activeTrip!.status})',
                                  style: const TextStyle(
                                      color: AppTheme.skyBlue,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w900),
                                ),
                              ),
                              if (_activeTrip!.isReturnTrip)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: AppTheme.foodYellow,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    '⇄ RETURN TRIP',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w900,
                                      color: AppTheme.slate950,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Outbound: ${_activeTrip!.pickupAddress} → ${_activeTrip!.destinationAddress}',
                            style: const TextStyle(
                                color: Colors.white, fontSize: 12),
                          ),
                          if (_activeTrip!.isReturnTrip) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Return: ${_activeTrip!.returnPickupAddress ?? _activeTrip!.destinationAddress} → ${_activeTrip!.returnDestinationAddress ?? _activeTrip!.pickupAddress}',
                              style: const TextStyle(
                                color: Color(0xFFBAE6FD),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'Outbound: ${_activeTrip!.outboundDistanceKm.toStringAsFixed(1)} km (LKR ${formatLKR(_activeTrip!.outboundFareLKR)}) · Return: ${_activeTrip!.returnDistanceKm.toStringAsFixed(1)} km (LKR ${formatLKR(_activeTrip!.returnFareLKR)})',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 10,
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Text(
                            'Distance: ${_activeTrip!.distanceKm.toStringAsFixed(2)} km · Fare: LKR ${formatLKR(_activeTrip!.totalPaidLKR)}',
                            style: const TextStyle(
                                color: AppTheme.foodYellow,
                                fontSize: 14,
                                fontWeight: FontWeight.w900),
                          ),
                        if (_activeTrip!.serviceType == 'Parcel Delivery' &&
                            _activeTrip!.parcelDetails != null) ...[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${_activeTrip!.parcelDetails!['parcelCategory']} · ${_activeTrip!.parcelDetails!['parcelCount']}x · ${_activeTrip!.parcelDetails!['weightKg']} kg${_activeTrip!.parcelDetails!['isFragile'] == true ? " · FRAGILE" : ""}',
                                  style: const TextStyle(
                                    color: AppTheme.foodYellow,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Sender: ${_activeTrip!.parcelDetails!['senderName']} (${_activeTrip!.parcelDetails!['senderPhone']})',
                                  style: const TextStyle(
                                      color: Colors.white, fontSize: 11),
                                ),
                                Text(
                                  'Recipient: ${_activeTrip!.parcelDetails!['recipientName']} (${_activeTrip!.parcelDetails!['recipientPhone']})',
                                  style: const TextStyle(
                                      color: Colors.white, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                        ],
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
                            returnPolyline: _activeTrip!.isReturnTrip
                                ? _activeTrip!.returnRoutePolyline
                                : const [],
                            liveDriverPosition: _lastFix?.toCoord(),
                          ),
                        ],
                        if (_activeTrip!.isReturnTrip) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryBlue.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: AppTheme.skyBlue.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'RETURN TRIP · ${_activeTrip!.returnMode == 'scheduled_return' ? 'SCHEDULED' : 'WAIT & RETURN'} · LEG: ${_activeTrip!.currentLeg.toUpperCase()}',
                                  style: const TextStyle(
                                    color: AppTheme.skyBlue,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'Return: ${_activeTrip!.returnPickupAddress ?? _activeTrip!.destinationAddress} → ${_activeTrip!.returnDestinationAddress ?? _activeTrip!.pickupAddress}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                  ),
                                ),
                                if (_activeTrip!.waitSeconds > 0 || _activeTrip!.waitFeeLKR > 0)
                                  Text(
                                    'Wait Charged: ${_activeTrip!.waitSeconds ~/ 60}m ${_activeTrip!.waitSeconds % 60}s (LKR ${formatLKR(_activeTrip!.waitFeeLKR)}) · Rate: LKR ${_activeTrip!.perMinWaitLKR}/min',
                                    style: const TextStyle(
                                      color: AppTheme.foodYellow,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  )
                                else
                                  Text(
                                    'Waiting rate at Stop: LKR ${_activeTrip!.perMinWaitLKR}/min (manual driver timer)',
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 10,
                                    ),
                                  ),
                              ],
                            ),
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
                        else if (_activeTrip!.status == 'On the Way') ...[
                          if (_activeTrip!.serviceType == 'Parcel Delivery' &&
                              _activeTrip!.parcelDetails != null &&
                              _activeTrip!.parcelDetails!['arrivedAtDestAt'] ==
                                  null) ...[
                            ElevatedButton(
                              onPressed: _isBusy
                                  ? null
                                  : () => _advanceTrip('arrived_dest'),
                              style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.primaryBlue,
                                  foregroundColor: Colors.white),
                              child: const Text('Arrived at Destination'),
                            ),
                            const SizedBox(height: 8),
                          ],
                          ElevatedButton(
                            onPressed: _isBusy
                                ? null
                                : () => _advanceTrip(
                                      _activeTrip!.isReturnTrip &&
                                              _activeTrip!.currentLeg == 'outbound'
                                          ? 'complete_outbound'
                                          : 'complete',
                                    ),
                            style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.savingsOrange,
                                foregroundColor: Colors.white),
                            child: Text(
                              _activeTrip!.serviceType == 'Food Delivery'
                                  ? 'Confirm Food Delivered'
                                  : _activeTrip!.serviceType ==
                                          'Parcel Delivery'
                                      ? 'Verify OTP & Confirm Parcel Delivered'
                                      : (_activeTrip!.isReturnTrip &&
                                              _activeTrip!.currentLeg == 'outbound')
                                          ? (_activeTrip!.returnMode ==
                                                  'scheduled_return'
                                              ? 'Complete Outbound Leg (Release Until Return)'
                                              : 'Complete Outbound & Start Return Wait')
                                          : (_activeTrip!.isReturnTrip &&
                                                  _activeTrip!.currentLeg ==
                                                      'return')
                                              ? 'Complete Return Trip & Settle Fare'
                                              : 'Complete Trip & Settle Fare',
                            ),
                          ),
                          if (_activeTrip!.serviceType == 'Parcel Delivery' &&
                              _activeTrip!.parcelDetails != null) ...[
                            const SizedBox(height: 8),
                            OutlinedButton(
                              onPressed:
                                  _isBusy ? null : () => _advanceTrip('fail'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.amberAccent,
                                side:
                                    const BorderSide(color: Colors.amberAccent),
                              ),
                              child: const Text(
                                  'Report Delivery Issue / Return to Sender'),
                            ),
                          ],
                        ] else if (_activeTrip!.status == 'Waiting for Return') ...[
                          Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: _activeTrip!.waitStartedAt != null
                                    ? AppTheme.foodYellow
                                    : AppTheme.skyBlue.withValues(alpha: 0.4),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        _activeTrip!.waitStartedAt == null
                                            ? 'Arrived at Stop Location'
                                            : 'WAIT TIMER RUNNING',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w900,
                                          color: _activeTrip!.waitStartedAt != null
                                              ? AppTheme.foodYellow
                                              : AppTheme.skyBlue,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'LKR ${_activeTrip!.perMinWaitLKR}/min',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white70,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                if (_activeTrip!.waitStartedAt == null)
                                  const Text(
                                    'Tap "Start Waiting Timer" while waiting for the passenger at the Stop location. Charges calculate automatically on Start Return.',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.white70,
                                    ),
                                  )
                                else ...[
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        '${(_liveWaitSeconds ~/ 60).toString().padLeft(2, '0')}:${(_liveWaitSeconds % 60).toString().padLeft(2, '0')}',
                                        style: const TextStyle(
                                          fontSize: 24,
                                          fontWeight: FontWeight.w900,
                                          color: AppTheme.foodYellow,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          'Est. Wait Fee: LKR ${formatLKR(((_liveWaitSeconds / 60.0) * _activeTrip!.perMinWaitLKR).round())}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.right,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w900,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (_activeTrip!.waitStartedAt == null) ...[
                            ElevatedButton.icon(
                              onPressed: _isBusy
                                  ? null
                                  : () => _advanceTrip('start_wait'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.foodYellow,
                                foregroundColor: AppTheme.slate950,
                              ),
                              icon: const Icon(Icons.timer_rounded, size: 18),
                              label: const Text(
                                'Start Waiting Timer',
                                style: TextStyle(fontWeight: FontWeight.w900),
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          ElevatedButton.icon(
                            onPressed: _isBusy
                                ? null
                                : () => _advanceTrip('start_return'),
                            style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.foodGreen,
                                foregroundColor: Colors.white),
                            icon: const Icon(Icons.u_turn_left_rounded, size: 18),
                            label: Text(
                              _activeTrip!.waitStartedAt != null
                                  ? 'Stop Waiting & Start Return Trip'
                                  : 'Start Return Trip (Leg 2)',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w900),
                            ),
                          ),
                        ] else if (_activeTrip!.status == 'Return Initiated' ||
                            _activeTrip!.status == 'Delivery Failed')
                          ElevatedButton(
                            onPressed: _isBusy
                                ? null
                                : () => _advanceTrip('return_complete'),
                            style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryBlue,
                                foregroundColor: Colors.white),
                            child: const Text('Confirm Returned to Sender'),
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
                  GlassCard(
                    padding: const EdgeInsets.all(20),
                    borderRadius: 18,
                    child: Text(
                      _isOnline
                          ? 'Listening for nearby passenger, parcel & food delivery requests...'
                          : 'Go ONLINE above to receive ride requests.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12, color: AppTheme.mutedText(context)),
                    ),
                  )
                else
                  ..._pendingOffers.map((o) {
                    final id = o['id'] as String;
                    final svc = (o['serviceType'] as String? ?? 'Ride').trim();
                    final svcColor = svc == 'Food Delivery'
                        ? AppTheme.foodGreen
                        : svc == 'Parcel Delivery'
                            ? AppTheme.savingsOrange
                            : AppTheme.primaryBlue;
                    final distKm = (o['distanceToPickupKm'] as num?)?.toDouble();
                    final expiresRaw = o['expiresAt'] as String?;
                    DateTime? expiresDt;
                    if (expiresRaw != null) {
                      expiresDt = DateTime.tryParse(expiresRaw);
                    }
                    final remainingSec = expiresDt
                        ?.difference(DateTime.now())
                        .inSeconds
                        .clamp(0, 999);
                    return GlassCard(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      borderRadius: 20,
                      borderColor: svcColor.withValues(alpha: 0.55),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        '${o['serviceType']} · $id',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w900),
                                      ),
                                    ),
                                    if (o['tripType'] == 'return') ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: AppTheme.primaryBlue
                                              .withValues(alpha: 0.14),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: const Text(
                                          '⇄ Return Trip',
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w900,
                                            color: AppTheme.primaryBlue,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (distKm != null || remainingSec != null)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFDBEAFE),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    [
                                      if (distKm != null)
                                        '${distKm.toStringAsFixed(1)} km',
                                      if (remainingSec != null) '${remainingSec}s',
                                    ].join(' · '),
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF1D4ED8),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          Text(
                            '${o['pickupAddress']} → ${o['destinationAddress']}',
                            style: TextStyle(
                                fontSize: 11,
                                color: AppTheme.secondaryText(context)),
                          ),
                          if (o['tripType'] == 'return') ...[
                            const SizedBox(height: 3),
                            Text(
                              'Return: ${o['returnPickupAddress'] ?? o['destinationAddress']} → ${o['returnDestinationAddress'] ?? o['pickupAddress']} (${o['outboundDistanceKm'] ?? o['distanceKm']} km + ${o['returnDistanceKm'] ?? 0} km)',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryBlue,
                              ),
                            ),
                          ],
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
                                      'Accept (LKR ${formatLKR((o['totalPaidLKR'] as num?) ?? (o['estimatedFareLKR'] as num?) ?? 0)})'),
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
              ],
            ),
          ),
        ],
      ),
    );
  }
}
