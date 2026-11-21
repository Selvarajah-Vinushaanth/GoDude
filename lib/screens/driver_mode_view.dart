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
  final String? controlledSubTab;
  final bool showTopNavBar;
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
    this.controlledSubTab,
    this.showTopNavBar = true,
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
  String _driverSubTab = 'dashboard'; // 'dashboard' | 'earnings' | 'preferences' | 'profile'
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
  int _netBalanceLKR = 0;
  bool _acceptsRides = true;
  bool _acceptsParcels = true;
  bool _acceptsDeliveries = true;
  bool _savingPreferences = false;
  String? _preferenceWarning;
  String _weekLabel = '';
  int _weeklyTotalLKR = 0;
  int _weeklyTripsCount = 0;
  int _todayTripsCount = 0;
  int _todayEarningsLKR = 0;
  int _onlineSecondsToday = 0;
  List<Map<String, dynamic>> _dailyBars = const [];
  List<Map<String, dynamic>> _tripBreakdown = const [];
  List<Map<String, dynamic>> _walletTransactions = const [];

  @override
  void initState() {
    super.initState();
    _weekLabel = _computeCurrentWeekLabel();
    if (widget.controlledSubTab != null && widget.controlledSubTab!.isNotEmpty) {
      _driverSubTab = widget.controlledSubTab!;
    }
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
      _netBalanceLKR = d.netWalletBalanceLKR;
      _acceptsRides = d.acceptsRides;
      _acceptsParcels = d.acceptsParcels;
      _acceptsDeliveries = d.acceptsDeliveries;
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
          unawaited(_refreshDriverWallet());
        }
      } else if (tick % 4 == 0 &&
          (!(widget.socketService.isConnected) ||
              !(widget.profile.driverProfile?.isApprovedForWork ?? false))) {
        // Fallback reconciliation every 20s when offline/unapproved or socket disconnected
        widget.onProfileUpdated();
      }
    });
  }

  String _computeCurrentWeekLabel() {
    final now = DateTime.now();
    final monday = now.subtract(Duration(days: (now.weekday - 1) % 7));
    final sunday = monday.add(const Duration(days: 6));
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[monday.month - 1]} ${monday.day} - ${months[sunday.month - 1]} ${sunday.day}';
  }

  String _formatOnlineDuration(int totalSeconds) {
    if (totalSeconds <= 0) return '0 s';
    if (totalSeconds < 60) return '$totalSeconds s';
    final mins = totalSeconds ~/ 60;
    if (mins < 60) return '$mins m';
    final hrs = mins ~/ 60;
    final remMins = mins % 60;
    return '${hrs}h ${remMins}m';
  }

  String _formatSignedCurrency(int netLkr) {
    final absFormatted = formatLKR(netLkr.abs());
    return netLkr < 0 ? '-LKR $absFormatted.00' : 'LKR $absFormatted.00';
  }

  Future<void> _refreshDriverWallet() async {
    try {
      final w = await widget.apiClient.fetchDriverWallet();
      if (!mounted) return;
      final bal = (w['walletBalanceLKR'] as num?)?.toInt() ?? _walletBalanceLKR;
      final debt = (w['pendingSavingsDebtLKR'] as num?)?.toInt() ??
          _pendingSavingsDebtLKR;
      final weekly = w['weeklyEarnings'] is Map
          ? Map<String, dynamic>.from(w['weeklyEarnings'] as Map)
          : const <String, dynamic>{};
      setState(() {
        _walletBalanceLKR = bal;
        _pendingSavingsDebtLKR = debt;
        _netBalanceLKR = (w['netBalanceLKR'] as num?)?.toInt() ?? (bal - debt);
        _acceptsRides = w['acceptsRides'] as bool? ?? _acceptsRides;
        _acceptsParcels = w['acceptsParcels'] as bool? ?? _acceptsParcels;
        _acceptsDeliveries =
            w['acceptsDeliveries'] as bool? ?? _acceptsDeliveries;
        _onlineSecondsToday =
            (w['onlineSecondsToday'] as num?)?.toInt() ?? _onlineSecondsToday;
        if (weekly.isNotEmpty) {
          _weekLabel =
              (weekly['weekLabel'] as String?) ?? _computeCurrentWeekLabel();
          _weeklyTotalLKR = (weekly['totalLKR'] as num?)?.toInt() ?? 0;
          _weeklyTripsCount = (weekly['tripsCount'] as num?)?.toInt() ?? 0;
          _todayTripsCount = (weekly['todayTripsCount'] as num?)?.toInt() ?? 0;
          _todayEarningsLKR =
              (weekly['todayEarningsLKR'] as num?)?.toInt() ?? 0;
          _dailyBars = (weekly['dailyBars'] as List<dynamic>? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        }
        _tripBreakdown = (w['tripBreakdown'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _walletTransactions = (w['transactions'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      });
    } catch (_) {}
  }

  Future<void> _updateServicePreferences({
    required bool rides,
    required bool parcels,
    required bool deliveries,
  }) async {
    if (!rides && !parcels && !deliveries) {
      setState(() {
        _preferenceWarning = 'This service cannot be turned off';
      });
      return;
    }
    setState(() {
      _savingPreferences = true;
      _preferenceWarning = null;
      _acceptsRides = rides;
      _acceptsParcels = parcels;
      _acceptsDeliveries = deliveries;
    });
    try {
      await widget.apiClient.updateDriverPreferences(
        acceptsRides: rides,
        acceptsParcels: parcels,
        acceptsDeliveries: deliveries,
      );
      widget.onProfileUpdated();
    } catch (e) {
      if (mounted) {
        setState(() {
          _preferenceWarning = e.toString().replaceFirst('Exception: ', '');
        });
      }
      await _refreshDriverWallet();
    } finally {
      if (mounted) setState(() => _savingPreferences = false);
    }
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
    }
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

  Future<void> _sendPeriodicGpsHeartbeat() async {
    final res = await widget.locationService.getCurrentFixDetailed();
    if (!mounted || !_isOnline) return;
    GpsFix? fix = res.isOk ? res.fix : null;
    if (fix == null) {
      // If a single indoor GPS poll times out, keep broadcasting our recent valid fix
      // so the online driver does not drop into stale-GPS exclusion.
      final cachedFix = _lastFix ?? widget.locationService.lastValidFix;
      if (cachedFix != null && cachedFix.isValidCoordinate) {
        fix = cachedFix;
      } else {
        setState(() {
          _gpsIssue = res.status;
          _gpsErrorMessage = res.errorMessage;
        });
        return;
      }
    }
    setState(() {
      _lastFix = fix;
      if (res.isOk) {
        _gpsIssue = null;
        _gpsErrorMessage = null;
      }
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
    if (widget.controlledSubTab != null &&
        widget.controlledSubTab != oldWidget.controlledSubTab &&
        widget.controlledSubTab != _driverSubTab) {
      setState(() => _driverSubTab = widget.controlledSubTab!);
      if (widget.controlledSubTab == 'earnings') {
        unawaited(_refreshDriverWallet());
      }
    }
    final oldDriver = oldWidget.profile.driverProfile;
    final newDriver = widget.profile.driverProfile;
    final wasApproved = oldDriver?.isApprovedForWork ?? false;
    final isNowApproved = newDriver?.isApprovedForWork ?? false;

    if (newDriver != null) {
      if (oldDriver?.isOnline != newDriver.isOnline) {
        _isOnline = newDriver.isOnline;
        if (!newDriver.isOnline) {
          widget.locationService.stopLiveStream();
        }
      }
      _walletBalanceLKR = newDriver.walletBalanceLKR;
      _pendingSavingsDebtLKR = newDriver.pendingSavingsDebtLKR;
      _netBalanceLKR = newDriver.netWalletBalanceLKR;
      _acceptsRides = newDriver.acceptsRides;
      _acceptsParcels = newDriver.acceptsParcels;
      _acceptsDeliveries = newDriver.acceptsDeliveries;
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
      unawaited(_refreshDriverWallet());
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
      final fix = _lastFix ?? widget.locationService.lastValidFix;
      final res = await widget.apiClient.fetchDriverRequests(
        lat: _isOnline && fix != null && fix.isValidCoordinate ? fix.lat : null,
        lng: _isOnline && fix != null && fix.isValidCoordinate ? fix.lng : null,
      );
      if (!mounted) return;
      final fresh = res['isLocationFresh'] as bool?;
      if (_isOnline && fresh == false) {
        unawaited(_sendPeriodicGpsHeartbeat());
      }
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
      unawaited(_refreshDriverWallet());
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

  void _openDriverMenuSheet(BuildContext context) {
    unawaited(_refreshDriverWallet());
    final drv = widget.profile.driverProfile;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: AppTheme.primaryBlue.withValues(alpha: 0.14),
                      child: const Icon(Icons.person_rounded,
                          size: 28, color: AppTheme.primaryBlue),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.profile.fullName.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryText(ctx),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '★ ${(drv?.rating ?? widget.profile.rating).toStringAsFixed(2)} · ${drv?.totalTrips ?? 0} trips',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.secondaryText(ctx),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                _uberMenuTile(
                  ctx,
                  label: 'Home',
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _driverSubTab = 'dashboard');
                  },
                ),
                _uberMenuTile(
                  ctx,
                  label: 'Earnings',
                  trailing: 'LKR ${formatLKR(_weeklyTotalLKR)}.00',
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _driverSubTab = 'earnings');
                    unawaited(_refreshDriverWallet());
                  },
                ),
                _uberMenuTile(
                  ctx,
                  label: 'Wallet',
                  trailing: _formatSignedCurrency(_netBalanceLKR),
                  isAlertTrailing: _netBalanceLKR < 0,
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _driverSubTab = 'earnings');
                    unawaited(_refreshDriverWallet());
                  },
                ),
                _uberMenuTile(
                  ctx,
                  label: 'Preferences',
                  trailing: (_acceptsRides && _acceptsParcels && _acceptsDeliveries)
                      ? 'All'
                      : 'Filtered',
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _driverSubTab = 'preferences');
                  },
                ),
                _uberMenuTile(
                  ctx,
                  label: 'Account',
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _driverSubTab = 'profile');
                  },
                ),
                const Divider(height: 20),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Partner Console Menu',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.secondaryText(ctx),
                    ),
                  ),
                  trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                  onTap: () {
                    Navigator.pop(ctx);
                    widget.onBackHome();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _uberMenuTile(
    BuildContext context, {
    required String label,
    String? trailing,
    bool isAlertTrailing = false,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        label,
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w900,
          color: AppTheme.primaryText(context),
        ),
      ),
      trailing: trailing == null
          ? null
          : Text(
              trailing,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: isAlertTrailing
                    ? const Color(0xFFDC2626)
                    : AppTheme.secondaryText(context),
              ),
            ),
      onTap: onTap,
    );
  }

  void _openTripBreakdownSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (ctx, sc) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Trip Earnings Breakdown',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'LKR ${formatLKR(_weeklyTotalLKR)}.00',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.primaryBlue,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _tripBreakdown.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'No completed trips yet.',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    )
                  : ListView.separated(
                      controller: sc,
                      padding: const EdgeInsets.all(16),
                      itemCount: _tripBreakdown.length,
                      separatorBuilder: (_, _) => const Divider(height: 16),
                      itemBuilder: (ctx, i) {
                        final t = _tripBreakdown[i];
                        final earn =
                            (t['driverEarningsLKR'] as num?)?.toInt() ?? 0;
                        final payMethod =
                            t['paymentMethod'] as String? ?? 'Cash';
                        return Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${t['serviceType']} · ${t['id']}',
                                    style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800),
                                  ),
                                  Text(
                                    '$payMethod · Fare LKR ${formatLKR((t['totalPaidLKR'] as num?) ?? 0)}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: AppTheme.secondaryText(ctx),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              'LKR ${formatLKR(earn)}.00',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.foodGreen,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _openWalletDetailsSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        maxChildSize: 0.9,
        builder: (ctx, sc) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Rider Wallet Ledger',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _formatSignedCurrency(_netBalanceLKR),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      color: _netBalanceLKR < 0
                          ? const Color(0xFFDC2626)
                          : AppTheme.foodGreen,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _walletTransactions.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'No wallet deductions or credits yet.',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    )
                  : ListView.separated(
                      controller: sc,
                      padding: const EdgeInsets.all(16),
                      itemCount: _walletTransactions.length,
                      separatorBuilder: (_, _) => const Divider(height: 16),
                      itemBuilder: (ctx, i) {
                        final tx = _walletTransactions[i];
                        final amt = (tx['amountLKR'] as num?)?.toInt() ?? 0;
                        final shortfall =
                            (tx['shortfallLKR'] as num?)?.toInt() ?? 0;
                        final status = tx['status'] as String? ?? 'Completed';
                        final isDebit =
                            (tx['txType'] as String?) == 'cash_savings_deduction' ||
                                amt < 0;
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${tx['bookingId'] ?? 'Adjustment'} · $status',
                                    style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    tx['note'] as String? ?? '',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.secondaryText(ctx),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  isDebit
                                      ? '-LKR ${formatLKR(amt.abs())}'
                                      : '+LKR ${formatLKR(amt)}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w900,
                                    color: isDebit
                                        ? const Color(0xFFDC2626)
                                        : AppTheme.foodGreen,
                                  ),
                                ),
                                if (shortfall > 0)
                                  Text(
                                    'Due: LKR ${formatLKR(shortfall)}',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFFD97706),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _driverTopPillButton({
    required String id,
    required String label,
    required IconData icon,
  }) {
    final selected = _driverSubTab == id;
    return Expanded(
      child: InkWell(
        onTap: () {
          setState(() => _driverSubTab = id);
          if (id == 'earnings' || id == 'dashboard') {
            unawaited(_refreshDriverWallet());
          }
        },
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          decoration: BoxDecoration(
            color: selected ? AppTheme.primaryBlue : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 14,
                color: selected ? Colors.white : AppTheme.secondaryText(context),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? Colors.white : AppTheme.primaryText(context),
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEarningsAndWalletSection(BuildContext context) {
    final drv = widget.profile.driverProfile!;
    final bars = _dailyBars.isNotEmpty
        ? _dailyBars
        : ['M', 'T', 'W', 'T', 'F', 'S', 'S']
            .map((d) => <String, dynamic>{'label': d, 'amountLKR': 0})
            .toList();
    final maxBar = bars.fold<int>(
      1,
      (prev, item) {
        final v = (item['amountLKR'] as num?)?.toInt() ?? 0;
        return v > prev ? v : prev;
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Earnings Header (Uber Driver style)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Earnings',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
                color: AppTheme.primaryText(context),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => _openTripBreakdownSheet(context),
              icon: const Icon(Icons.help_outline_rounded, size: 15),
              label: const Text('Details'),
              style: OutlinedButton.styleFrom(
                shape: const StadiumBorder(),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          _weekLabel,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.secondaryText(context),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'LKR ${formatLKR(_weeklyTotalLKR)}.00',
          style: TextStyle(
            fontSize: 32,
            fontWeight: FontWeight.w900,
            color: AppTheme.primaryText(context),
          ),
        ),
        const SizedBox(height: 16),
        // M T W T F S S weekly bar chart
        SizedBox(
          height: 84,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: bars.map((bar) {
              final amt = (bar['amountLKR'] as num?)?.toInt() ?? 0;
              final ratio = amt > 0 ? (amt / maxBar).clamp(0.14, 1.0) : 0.08;
              return Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      width: 14,
                      height: 54 * ratio,
                      decoration: BoxDecoration(
                        color: amt > 0
                            ? AppTheme.primaryBlue
                            : AppTheme.subtleBorder(context),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      bar['label'] as String? ?? '',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.secondaryText(context),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 16),
        _earningsStatRow(
          context,
          'Online',
          _formatOnlineDuration(_onlineSecondsToday),
        ),
        const Divider(height: 22),
        _earningsStatRow(
          context,
          'Trips',
          '$_weeklyTripsCount (Total ${drv.totalTrips})',
        ),
        const Divider(height: 22),
        _earningsStatRow(
          context,
          'Today',
          'LKR ${formatLKR(_todayEarningsLKR)}.00 ($_todayTripsCount trips)',
        ),
        const SizedBox(height: 16),
        ElevatedButton(
          onPressed: () => _openTripBreakdownSheet(context),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.softSurface(context),
            foregroundColor: AppTheme.primaryText(context),
            elevation: 0,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: const StadiumBorder(),
          ),
          child: const Text(
            'See details',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(height: 24),

        // Wallet Card (Uber Driver Screenshot 4 style with negative balance explanation)
        Text(
          'Wallet',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w900,
            color: AppTheme.primaryText(context),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: AppTheme.cardSurface(context),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _netBalanceLKR < 0
                  ? const Color(0xFFFCA5A5)
                  : AppTheme.subtleBorder(context),
              width: 1.4,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Balance',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.secondaryText(context),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _formatSignedCurrency(_netBalanceLKR),
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w900,
                  color: _netBalanceLKR < 0
                      ? const Color(0xFFDC2626)
                      : AppTheme.primaryText(context),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _netBalanceLKR < 0
                    ? 'Your balance is negative because of your recent cash trips'
                    : 'Card trip earnings & cash trip 10% savings deductions settle automatically here.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.secondaryText(context),
                ),
              ),
              const SizedBox(height: 14),
              ElevatedButton(
                onPressed: () => _openWalletDetailsSheet(context),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.softSurface(context),
                  foregroundColor: AppTheme.primaryText(context),
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: const StadiumBorder(),
                ),
                child: const Text(
                  'View details',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _earningsStatRow(BuildContext context, String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: AppTheme.primaryText(context),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: AppTheme.primaryText(context),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPreferencesSection(BuildContext context) {
    final allEnabled =
        _acceptsRides && _acceptsParcels && _acceptsDeliveries;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_preferenceWarning != null)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF1F2937),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _preferenceWarning!,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        Row(
          children: [
            IconButton(
              onPressed: () => setState(() => _driverSubTab = 'dashboard'),
              icon: const Icon(Icons.arrow_back_rounded),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
            const SizedBox(width: 12),
            Text(
              'Preferences',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: AppTheme.primaryText(context),
              ),
            ),
            if (_savingPreferences) ...[
              const Spacer(),
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFFDCFCE7),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            allEnabled
                ? 'Open to all trips'
                : 'Filtered to selected trip services',
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF166534),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Services',
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w900,
            color: AppTheme.primaryText(context),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _servicePreferenceTile(
                context,
                title: 'GoDude Rides',
                icon: Icons.directions_car_rounded,
                selected: _acceptsRides,
                onTap: () => _updateServicePreferences(
                  rides: !_acceptsRides,
                  parcels: _acceptsParcels,
                  deliveries: _acceptsDeliveries,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _servicePreferenceTile(
                context,
                title: 'Package',
                icon: Icons.inventory_2_rounded,
                selected: _acceptsParcels,
                onTap: () => _updateServicePreferences(
                  rides: _acceptsRides,
                  parcels: !_acceptsParcels,
                  deliveries: _acceptsDeliveries,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _servicePreferenceTile(
                context,
                title: 'Deliveries',
                icon: Icons.shopping_bag_rounded,
                selected: _acceptsDeliveries,
                onTap: () => _updateServicePreferences(
                  rides: _acceptsRides,
                  parcels: _acceptsParcels,
                  deliveries: !_acceptsDeliveries,
                ),
              ),
            ),
            const Expanded(child: SizedBox()),
          ],
        ),
        const SizedBox(height: 28),
        Center(
          child: ElevatedButton(
            onPressed: _savingPreferences
                ? null
                : () => _updateServicePreferences(
                      rides: true,
                      parcels: true,
                      deliveries: true,
                    ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.softSurface(context),
              foregroundColor: AppTheme.primaryText(context),
              elevation: 0,
              padding:
                  const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
              shape: const StadiumBorder(),
            ),
            child: const Text(
              'Reset',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ],
    );
  }

  Widget _servicePreferenceTile(
    BuildContext context, {
    required String title,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: _savingPreferences ? null : onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.cardSurface(context),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? AppTheme.primaryText(context)
                : AppTheme.subtleBorder(context),
            width: selected ? 1.8 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Align(
              alignment: Alignment.topRight,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: selected
                      ? AppTheme.primaryText(context)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: selected
                        ? AppTheme.primaryText(context)
                        : AppTheme.mutedText(context),
                    width: 1.6,
                  ),
                ),
                child: selected
                    ? const Icon(Icons.check, size: 15, color: Colors.white)
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            Icon(icon, size: 30, color: AppTheme.primaryText(context)),
            const SizedBox(height: 10),
            Text(
              title,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: AppTheme.primaryText(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasDriverProfile = widget.profile.driverProfile != null;
    final isOnlineEffective =
        _isOnline && (widget.profile.driverProfile?.isApprovedForWork ?? false);

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            decoration: BoxDecoration(
              color: AppTheme.cardSurface(context),
              border: Border(
                bottom: BorderSide(color: AppTheme.subtleBorder(context)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (widget.showTopNavBar) ...[
                      InkWell(
                        onTap: () => _openDriverMenuSheet(context),
                        borderRadius: BorderRadius.circular(24),
                        child: Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: AppTheme.softSurface(context),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.menu_rounded,
                            size: 20,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            !hasDriverProfile
                                ? 'Driver Partner'
                                : !widget.showTopNavBar &&
                                        _driverSubTab == 'earnings'
                                    ? 'Earnings & Wallet'
                                    : !widget.showTopNavBar &&
                                            _driverSubTab == 'preferences'
                                        ? 'Trip Preferences'
                                        : !widget.showTopNavBar &&
                                                _driverSubTab == 'profile'
                                            ? 'Driver Account & Vehicle'
                                            : isOnlineEffective
                                                ? "You're online"
                                                : "You're offline",
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                              color: (_driverSubTab == 'dashboard' &&
                                      isOnlineEffective)
                                  ? AppTheme.foodGreen
                                  : AppTheme.primaryText(context),
                            ),
                          ),
                          Text(
                            !hasDriverProfile
                                ? 'Complete vehicle & licence setup'
                                : !widget.showTopNavBar &&
                                        _driverSubTab == 'earnings'
                                    ? 'Live weekly earnings & commission wallet'
                                    : !widget.showTopNavBar &&
                                            _driverSubTab == 'preferences'
                                        ? 'Select rides, parcel & food deliveries'
                                        : !widget.showTopNavBar &&
                                                _driverSubTab == 'profile'
                                            ? 'Documents, vehicle & compliance'
                                            : isOnlineEffective
                                                ? 'Looking for nearby trips'
                                                : 'Ready to go?',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.secondaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (hasDriverProfile) ...[
                      if (widget.showTopNavBar) ...[
                        InkWell(
                          onTap: () {
                            setState(() => _driverSubTab = 'earnings');
                            unawaited(_refreshDriverWallet());
                          },
                          borderRadius: BorderRadius.circular(24),
                          child: Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: AppTheme.softSurface(context),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.account_balance_wallet_outlined,
                              size: 19,
                              color: _netBalanceLKR < 0
                                  ? const Color(0xFFDC2626)
                                  : AppTheme.primaryBlue,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      if (_driverSubTab != 'preferences')
                        InkWell(
                          onTap: () =>
                              setState(() => _driverSubTab = 'preferences'),
                          borderRadius: BorderRadius.circular(24),
                          child: Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: AppTheme.softSurface(context),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.tune_rounded,
                              size: 19,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
                if (hasDriverProfile && widget.showTopNavBar) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: AppTheme.softSurface(context),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        _driverTopPillButton(
                          id: 'dashboard',
                          label: 'Dashboard',
                          icon: Icons.map_rounded,
                        ),
                        _driverTopPillButton(
                          id: 'earnings',
                          label: 'Earnings',
                          icon: Icons.bar_chart_rounded,
                        ),
                        _driverTopPillButton(
                          id: 'preferences',
                          label: 'Preferences',
                          icon: Icons.tune_rounded,
                        ),
                        _driverTopPillButton(
                          id: 'profile',
                          label: 'Driver Profile',
                          icon: Icons.badge_rounded,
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
                if (hasDriverProfile && _driverSubTab == 'earnings') ...[
                  _buildEarningsAndWalletSection(context),
                ] else if (hasDriverProfile && _driverSubTab == 'preferences') ...[
                  _buildPreferencesSection(context),
                ] else if (!hasDriverProfile || _driverSubTab == 'profile') ...[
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
                  // Uber-Driver-inspired Map-First Dashboard + Cash Wallet & Online Toggle
                  GlassCard(
                    padding: const EdgeInsets.all(14),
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
                                return Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    GlassStatusPill(
                                      label: GlassStatusPill
                                          .formatDriverStateLabel(liveState),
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
                        const SizedBox(height: 10),
                        // Live Map Canvas (Uber Driver Dashboard style)
                        Builder(builder: (ctx) {
                          final fallbackLoc = widget.locations.isNotEmpty
                              ? widget.locations.first
                              : const SriLankaLocation(
                                  id: 'driver-default',
                                  name: 'Colombo City Center',
                                  area: 'Colombo',
                                  city: 'Colombo',
                                  address: 'Colombo, Sri Lanka',
                                  lat: 6.9271,
                                  lng: 79.8612,
                                );
                          final driverLoc = _lastFix != null && _gpsIssue == null
                              ? SriLankaLocation(
                                  id: 'driver-live',
                                  name: _operatingCity ?? 'Live GPS Position',
                                  area: _operatingCity ?? 'Sri Lanka',
                                  city: _operatingCity ?? 'Colombo',
                                  address:
                                      'GPS: ${_lastFix!.lat.toStringAsFixed(4)}, ${_lastFix!.lng.toStringAsFixed(4)}',
                                  lat: _lastFix!.lat,
                                  lng: _lastFix!.lng,
                                )
                              : fallbackLoc;
                          final mapOrigin = _activeTrip?.pickupLat != null &&
                                  _activeTrip?.pickupLng != null
                              ? SriLankaLocation(
                                  id: 'trip-pickup',
                                  name: _activeTrip!.pickupAddress,
                                  area: _operatingCity ?? 'Pickup',
                                  city: _operatingCity ?? 'Sri Lanka',
                                  address: _activeTrip!.pickupAddress,
                                  lat: _activeTrip!.pickupLat!,
                                  lng: _activeTrip!.pickupLng!,
                                )
                              : driverLoc;
                          final mapDest = _activeTrip?.destLat != null &&
                                  _activeTrip?.destLng != null
                              ? SriLankaLocation(
                                  id: 'trip-dest',
                                  name: _activeTrip!.destinationAddress,
                                  area: 'Drop-off',
                                  city: _operatingCity ?? 'Sri Lanka',
                                  address: _activeTrip!.destinationAddress,
                                  lat: _activeTrip!.destLat!,
                                  lng: _activeTrip!.destLng!,
                                )
                              : null;
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: LiveRouteMap(
                              height: 190,
                              origin: mapOrigin,
                              destination: mapDest,
                              liveDriverPosition: _lastFix != null
                                  ? LatLngCoord(
                                      lat: _lastFix!.lat,
                                      lng: _lastFix!.lng,
                                    )
                                  : null,
                              isTripActive: _activeTrip != null,
                              vehicleType: _vehicleType,
                              distanceKm: _activeTrip?.distanceKm ?? 0,
                              etaMins: _activeTrip?.etaMins ?? 0,
                              isFlexibleMode: _activeTrip == null,
                            ),
                          );
                        }),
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
                                          : AppTheme.primaryBlue,
                                  foregroundColor: Colors.white,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  shape: const StadiumBorder(),
                                ),
                                icon: Icon(
                                  _isOnline && drv.isApprovedForWork
                                      ? Icons.power_settings_new_rounded
                                      : Icons.adjust_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  _isOnline && drv.isApprovedForWork
                                      ? 'Go Offline'
                                      : 'Go Online',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ],
                          );
                        }),
                        const SizedBox(height: 10),
                        // Net Wallet Balance & Today's Earnings Strip (Screenshot 4 integration)
                        InkWell(
                          onTap: () {
                            setState(() => _driverSubTab = 'earnings');
                            unawaited(_refreshDriverWallet());
                          },
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: _netBalanceLKR < 0
                                  ? const Color(0xFFFEF2F2)
                                  : AppTheme.softSurface(context),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: _netBalanceLKR < 0
                                    ? const Color(0xFFFCA5A5)
                                    : AppTheme.subtleBorder(context),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.account_balance_wallet_rounded,
                                  size: 18,
                                  color: _netBalanceLKR < 0
                                      ? const Color(0xFFDC2626)
                                      : AppTheme.primaryBlue,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Wallet: ${_formatSignedCurrency(_netBalanceLKR)} · Today: LKR ${formatLKR(_todayEarningsLKR)}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          color: _netBalanceLKR < 0
                                              ? const Color(0xFF991B1B)
                                              : AppTheme.primaryText(context),
                                        ),
                                      ),
                                      if (_netBalanceLKR < 0)
                                        const Text(
                                          'Negative from recent cash trips · Tap for ledger',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFFDC2626),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.chevron_right_rounded,
                                    size: 18),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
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
