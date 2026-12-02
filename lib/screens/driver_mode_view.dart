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
import 'activity_view.dart';
import 'driver_video_sections.dart';

class DriverModeView extends StatefulWidget {
  final ApiClient apiClient;
  final SocketService socketService;
  final LocationService locationService;
  final CustomerProfile profile;
  final List<SriLankaLocation> locations;
  final List<ActivityBooking> bookings;
  final List<Map<String, dynamic>> notifications;
  final int liveOfferSignal;
  final String? controlledSubTab;
  final bool showTopNavBar;
  final ValueChanged<bool>? onFullScreenModeChanged;
  final ValueChanged<bool>? onOnlineStateChanged;
  final VoidCallback? onNavigateToEarnings;
  final ValueChanged<String>? onTabChangeRequested;
  final Future<void> Function()? onMarkNotificationsRead;
  final Future<void> Function(String bookingId)? onCancelBooking;
  final VoidCallback? onSignOut;
  final VoidCallback onProfileUpdated;
  final VoidCallback onBackHome;

  const DriverModeView({
    super.key,
    required this.apiClient,
    required this.socketService,
    required this.locationService,
    required this.profile,
    required this.locations,
    this.bookings = const [],
    this.notifications = const [],
    this.liveOfferSignal = 0,
    this.controlledSubTab,
    this.showTopNavBar = true,
    this.onFullScreenModeChanged,
    this.onOnlineStateChanged,
    this.onNavigateToEarnings,
    this.onTabChangeRequested,
    this.onMarkNotificationsRead,
    this.onCancelBooking,
    this.onSignOut,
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
  String _driverSubTab = 'dashboard'; // 'dashboard' | 'earnings' | 'preferences' | 'profile' | 'driving_time'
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
  double _rideCommissionPct = 10.0;
  double _rideSavingsPct = 10.0;
  int _grossRideEarningsLKR = 0;
  int _totalRideCommissionLKR = 0;
  int _totalRideSavingsLKR = 0;
  int _netRideEarningsLKR = 0;

  // 12-hour driving time & 6-hour offline rest policy state (real backend values)
  int _maxDrivingSeconds = 12 * 3600;
  int _requiredOfflineSeconds = 6 * 3600;
  int _drivingSecondsUsed = 0;
  int _drivingSecondsRemaining = 12 * 3600;
  int _offlineSecondsRemaining = 0;
  bool _isDrivingCooldownActive = false;

  // Video reference state: real demand heatmap, hourly trends, top earnings overlay & safety toolkit
  int _tipsLKR = 0;
  int _points = 0;
  Map<String, dynamic>? _lastTrip;
  bool _safetyAudioRecordingEnabled = false;
  String _emergencyContactPhone = '';
  List<Map<String, dynamic>> _demandZones = const [];
  List<Map<String, dynamic>> _hourlyTrends = const [];
  LatLngCoord? _focusMapPosition;
  int _focusMapSignal = 0;
  bool _showTopEarningsCard = false;
  int _topEarningsPage = 0;
  bool _onlineSummaryMode = false;

  // Full-screen online map & swipe-up sheet controller
  final DraggableScrollableController _onlineSheetController =
      DraggableScrollableController();
  bool _onlineSheetExpanded = false;
  int _mapRecenterSignal = 0;
  bool? _lastReportedFullScreen;

  void _syncFullScreenCallback() {
    final isApproved = widget.profile.driverProfile?.isApprovedForWork ?? false;
    final isOnlineFullScreen =
        _isOnline &&
        isApproved &&
        _driverSubTab == 'dashboard' &&
        !_onlineSummaryMode;
    final isTrendsOverlay = _driverSubTab == 'earnings_trends';
    final isFullScreen =
        widget.profile.driverProfile != null &&
        (isOnlineFullScreen || isTrendsOverlay);
    if (_lastReportedFullScreen == isFullScreen) return;
    _lastReportedFullScreen = isFullScreen;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onFullScreenModeChanged?.call(isFullScreen);
      }
    });
  }

  void _returnToDrivingMap() {
    setState(() {
      _driverSubTab = widget.controlledSubTab ?? 'dashboard';
      _onlineSummaryMode = false;
      _onlineSheetExpanded = false;
    });
    _syncFullScreenCallback();
    if (_driverSubTab == 'dashboard') {
      widget.onTabChangeRequested?.call('home');
    }
  }

  @override
  void initState() {
    super.initState();
    _weekLabel = _computeCurrentWeekLabel();
    if (widget.controlledSubTab != null &&
        widget.controlledSubTab!.isNotEmpty) {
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
      unawaited(_refreshDemandHeatmap());
    }
    _syncFullScreenCallback();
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
          unawaited(_refreshDemandHeatmap());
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
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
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

  String _formatDrivingHrMin(int totalSeconds) {
    final safe = totalSeconds < 0 ? 0 : totalSeconds;
    if (safe <= 0) return '0 min';
    final totalMins = (safe / 60).ceil();
    final hrs = totalMins ~/ 60;
    final mins = totalMins % 60;
    if (hrs <= 0) return '$mins min';
    return '$hrs hr $mins min';
  }

  void _applyDrivingTimeMap(Map<String, dynamic> dt) {
    _maxDrivingSeconds =
        (dt['maxDrivingSeconds'] as num?)?.toInt() ?? _maxDrivingSeconds;
    _requiredOfflineSeconds =
        (dt['requiredOfflineSeconds'] as num?)?.toInt() ??
        _requiredOfflineSeconds;
    _drivingSecondsUsed =
        (dt['drivingSecondsUsed'] as num?)?.toInt() ?? _drivingSecondsUsed;
    _drivingSecondsRemaining =
        (dt['drivingSecondsRemaining'] as num?)?.toInt() ??
        (_maxDrivingSeconds - _drivingSecondsUsed).clamp(0, _maxDrivingSeconds);
    _offlineSecondsRemaining =
        (dt['offlineSecondsRemaining'] as num?)?.toInt() ?? 0;
    _isDrivingCooldownActive =
        dt['isCooldownActive'] as bool? ?? (_offlineSecondsRemaining > 0);
  }

  Future<void> _refreshDrivingTime() async {
    try {
      final res = await widget.apiClient.fetchDriverDrivingTime();
      if (!mounted) return;
      final dt = res['drivingTime'];
      if (dt is Map) {
        setState(() => _applyDrivingTimeMap(Map<String, dynamic>.from(dt)));
      }
    } catch (_) {}
  }

  Future<void> _refreshDemandHeatmap() async {
    try {
      final fix = _lastFix ?? widget.locationService.lastValidFix;
      final res = await widget.apiClient.fetchDriverDemandHeatmap(
        lat: fix != null && fix.isValidCoordinate ? fix.lat : null,
        lng: fix != null && fix.isValidCoordinate ? fix.lng : null,
      );
      if (!mounted) return;
      setState(() {
        if ((res['city'] as String?)?.isNotEmpty == true) {
          _operatingCity = res['city'] as String;
        }
        _demandZones = (res['zones'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _hourlyTrends = (res['hourlyTrends'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      });
    } catch (_) {}
  }

  Future<void> _openSearchPlaces() async {
    final picked = await showModalBottomSheet<SriLankaLocation>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => DriverSearchPlacesSheet(apiClient: widget.apiClient),
    );
    if (picked != null && mounted) {
      setState(() {
        _focusMapPosition = LatLngCoord(lat: picked.lat, lng: picked.lng);
        _focusMapSignal++;
        _statusMessage = 'Map focused on ${picked.name}';
      });
    }
  }

  void _openSafetyToolkit() {
    showDriverSafetyToolkitModal(
      context,
      audioRecordingEnabled: _safetyAudioRecordingEnabled,
      emergencyContactPhone: _emergencyContactPhone,
      lastFix: _lastFix,
      activeTrip: _activeTrip,
      onSaveSafetySettings: (enabled, phone) async {
        setState(() {
          _safetyAudioRecordingEnabled = enabled;
          _emergencyContactPhone = phone;
        });
        await widget.apiClient
            .updateDriverSafetySettings(
              audioRecordingEnabled: enabled,
              emergencyContactPhone: phone,
            )
            .catchError((_) {});
      },
      onOpenWaybill: () => _openWaybillSheet(context),
      onOpenDrivingTime: () {
        setState(() => _driverSubTab = 'driving_time');
        unawaited(_refreshDrivingTime());
      },
    );
  }

  Future<void> _refreshDriverWallet() async {
    try {
      final w = await widget.apiClient.fetchDriverWallet();
      if (!mounted) return;
      final bal = (w['walletBalanceLKR'] as num?)?.toInt() ?? _walletBalanceLKR;
      final debt =
          (w['pendingSavingsDebtLKR'] as num?)?.toInt() ??
          _pendingSavingsDebtLKR;
      final weekly = w['weeklyEarnings'] is Map
          ? Map<String, dynamic>.from(w['weeklyEarnings'] as Map)
          : const <String, dynamic>{};
      final drivingTimeRaw = w['drivingTime'] is Map
          ? Map<String, dynamic>.from(w['drivingTime'] as Map)
          : null;
      final lastTripRaw = w['lastTrip'] is Map
          ? Map<String, dynamic>.from(w['lastTrip'] as Map)
          : null;
      final ridePayoutRaw = w['ridePayoutSummary'] is Map
          ? Map<String, dynamic>.from(w['ridePayoutSummary'] as Map)
          : null;
      setState(() {
        _walletBalanceLKR = bal;
        _pendingSavingsDebtLKR = debt;
        _netBalanceLKR = (w['netBalanceLKR'] as num?)?.toInt() ?? (bal - debt);
        if (ridePayoutRaw != null) {
          _rideCommissionPct =
              (ridePayoutRaw['commissionPct'] as num?)?.toDouble() ??
                  _rideCommissionPct;
          _rideSavingsPct =
              (ridePayoutRaw['savingsPct'] as num?)?.toDouble() ??
                  _rideSavingsPct;
          _grossRideEarningsLKR =
              (ridePayoutRaw['grossRideEarningsLKR'] as num?)?.toInt() ?? 0;
          _totalRideCommissionLKR =
              (ridePayoutRaw['totalCommissionDeductedLKR'] as num?)?.toInt() ??
                  0;
          _totalRideSavingsLKR =
              (ridePayoutRaw['totalSavingsAllocatedLKR'] as num?)?.toInt() ?? 0;
          _netRideEarningsLKR =
              (ridePayoutRaw['netRideEarningsLKR'] as num?)?.toInt() ?? 0;
        }
        _tipsLKR = (w['tipsLKR'] as num?)?.toInt() ?? _tipsLKR;
        _points = (w['points'] as num?)?.toInt() ?? _points;
        _lastTrip = lastTripRaw ?? _lastTrip;
        _safetyAudioRecordingEnabled =
            w['safetyAudioRecordingEnabled'] as bool? ??
            _safetyAudioRecordingEnabled;
        _emergencyContactPhone =
            w['emergencyContactPhone'] as String? ?? _emergencyContactPhone;
        _acceptsRides = w['acceptsRides'] as bool? ?? _acceptsRides;
        _acceptsParcels = w['acceptsParcels'] as bool? ?? _acceptsParcels;
        _acceptsDeliveries =
            w['acceptsDeliveries'] as bool? ?? _acceptsDeliveries;
        _onlineSecondsToday =
            (w['onlineSecondsToday'] as num?)?.toInt() ?? _onlineSecondsToday;
        if (drivingTimeRaw != null) {
          _applyDrivingTimeMap(drivingTimeRaw);
        }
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
        _liveWaitSeconds = DateTime.now()
            .difference(started)
            .inSeconds
            .clamp(0, 86400);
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
            _liveWaitSeconds = DateTime.now()
                .difference(s)
                .inSeconds
                .clamp(0, 86400);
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
      setState(() {
        _driverSubTab = widget.controlledSubTab!;
        if (widget.controlledSubTab == 'dashboard') {
          _onlineSummaryMode = false;
        }
      });
      if (widget.controlledSubTab == 'earnings') {
        unawaited(_refreshDriverWallet());
      } else if (widget.controlledSubTab == 'inbox') {
        unawaited(widget.onMarkNotificationsRead?.call() ?? Future.value());
      } else if (widget.controlledSubTab == 'discover' ||
          widget.controlledSubTab == 'dashboard') {
        unawaited(_refreshDemandHeatmap());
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
        _statusMessage = 'Verification approved by GoDude Admin! You can now go online and accept trips.';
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
    _syncFullScreenCallback();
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
    _onlineSheetController.dispose();
    widget.locationService.stopLiveStream();
    _vehicleNameController.dispose();
    _plateController.dispose();
    _licenseController.dispose();
    super.dispose();
  }

  Future<void> _registerDriver() async {
    if (_vehicleNameController.text.trim().length < 2) {
      setState(
        () => _statusMessage =
            'Please enter vehicle model & color (min 2 characters).',
      );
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
      setState(
        () => _statusMessage = 'Driver vehicle submitted! Admin approval is required before you can go online.',
      );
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
        _statusMessage = 'Your driver & vehicle account is pending GoDude Admin approval. You can go online once approved.';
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
            _gpsErrorMessage =
                res.errorMessage ??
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
          if (value) {
            _driverSubTab = 'dashboard';
            _onlineSheetExpanded = false;
            _onlineSummaryMode = false;
            _showTopEarningsCard = false;
          } else {
            _onlineSummaryMode = false;
          }
          _statusMessage = value
              ? 'You are ONLINE and broadcasting live GPS${_operatingCity != null ? ' ($_operatingCity)' : ''}.'
              : 'You are OFFLINE.';
        });
        widget.onOnlineStateChanged?.call(value);
        _syncFullScreenCallback();
      }
      unawaited(_refreshDriverWallet());
      unawaited(_refreshDemandHeatmap());
      widget.onProfileUpdated();
    } catch (e) {
      if (mounted) {
        setState(
          () => _statusMessage = e.toString().replaceFirst('Exception: ', ''),
        );
        unawaited(_refreshDrivingTime());
      }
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
      final hadUrgent = _activeTrip != null || _pendingOffers.isNotEmpty;
      setState(() {
        _pendingOffers = (res['offers'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _activeTrip = res['activeTrip'] != null
            ? ActivityBooking.fromJson(
                Map<String, dynamic>.from(res['activeTrip'] as Map),
              )
            : null;
      });
      final hasUrgentNow = _activeTrip != null || _pendingOffers.isNotEmpty;
      if (hasUrgentNow && !hadUrgent && _isOnline) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _onlineSheetController.isAttached &&
              _onlineSheetController.size < 0.45) {
            unawaited(
              _onlineSheetController.animateTo(
                0.62,
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
              ),
            );
          }
        });
      }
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
        _statusMessage =
            'Accepted ${trip.serviceType} $bookingId! Head to pickup.';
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
      final isDone =
          updated.status == 'Completed' ||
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
      setState(
        () => _statusMessage = e.toString().replaceFirst('Exception: ', ''),
      );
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
              decoration: const InputDecoration(
                labelText: 'Pickup OTP (6 digits)',
              ),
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
        setState(
          () => _statusMessage = e.toString().replaceFirst('Exception: ', ''),
        );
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
              decoration: const InputDecoration(
                labelText: 'Delivery OTP (6 digits)',
              ),
            ),
            TextField(
              controller: recCtrl,
              decoration: const InputDecoration(
                labelText: 'Verified Recipient Name',
              ),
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
        setState(
          () => _statusMessage = e.toString().replaceFirst('Exception: ', ''),
        );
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
                title: const Text(
                  'Initiate Return to Sender',
                  style: TextStyle(fontSize: 12),
                ),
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
        setState(
          () => _statusMessage = e.toString().replaceFirst('Exception: ', ''),
        );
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
                      backgroundColor: AppTheme.primaryBlue.withValues(
                        alpha: 0.14,
                      ),
                      child: const Icon(
                        Icons.person_rounded,
                        size: 28,
                        color: AppTheme.primaryBlue,
                      ),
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
                  trailing:
                      (_acceptsRides && _acceptsParcels && _acceptsDeliveries)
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
                  trailing: const Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 14,
                  ),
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
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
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
                        final serviceType =
                            t['serviceType'] as String? ?? 'Ride Booking';
                        final isRide = serviceType == 'Ride Booking' ||
                            serviceType == 'Flexible Ride';
                        final earn =
                            (t['driverEarningsLKR'] as num?)?.toInt() ?? 0;
                        final netPayout =
                            (t['netDriverPayoutLKR'] as num?)?.toInt() ?? earn;
                        final commLkr =
                            (t['platformCommissionLKR'] as num?)?.toInt() ?? 0;
                        final savLkr =
                            (t['savingsEarnedLKR'] as num?)?.toInt() ?? 0;
                        final payMethod =
                            t['paymentMethod'] as String? ?? 'Cash';
                        return Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '$serviceType · ${t['id']}',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    isRide && (commLkr > 0 || savLkr > 0)
                                        ? '$payMethod · Net LKR ${formatLKR(netPayout)} (Comm ${formatLKR(commLkr)} + Sav ${formatLKR(savLkr)})'
                                        : '$payMethod · Fare LKR ${formatLKR((t['totalPaidLKR'] as num?) ?? 0)}',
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

  String _fmtPctLabel(double pct) {
    return pct == pct.roundToDouble()
        ? pct.toInt().toString()
        : pct.toStringAsFixed(1);
  }

  Future<void> _openWithdrawPayoutSheet(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final amountCtrl = TextEditingController(
      text: _netBalanceLKR > 0 ? '$_netBalanceLKR' : '',
    );
    final bankCtrl = TextEditingController();
    String? errMsg;
    bool submitting = false;
    final totalDeductPct = _rideCommissionPct + _rideSavingsPct;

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
            18,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Withdraw Payout',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.primaryText(ctx),
                    ),
                  ),
                  Text(
                    'Net: LKR ${formatLKR(_netBalanceLKR > 0 ? _netBalanceLKR : 0)}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.foodGreen,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.softSurface(ctx),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.subtleBorder(ctx)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_grossRideEarningsLKR > 0) ...[
                      _earningsStatRow(
                        ctx,
                        'Gross Ride Fares',
                        'LKR ${formatLKR(_grossRideEarningsLKR)}',
                      ),
                      const SizedBox(height: 4),
                      _earningsStatRow(
                        ctx,
                        'Platform Commission (${_fmtPctLabel(_rideCommissionPct)}%)',
                        '-LKR ${formatLKR(_totalRideCommissionLKR)}',
                      ),
                      const SizedBox(height: 4),
                      _earningsStatRow(
                        ctx,
                        'Customer Savings (${_fmtPctLabel(_rideSavingsPct)}%)',
                        '-LKR ${formatLKR(_totalRideSavingsLKR)}',
                      ),
                      const Divider(height: 14),
                    ],
                    Text(
                      'Ride payouts deduct ${_fmtPctLabel(totalDeductPct)}% total (${_fmtPctLabel(_rideCommissionPct)}% platform commission + ${_fmtPctLabel(_rideSavingsPct)}% customer savings) from gross fares.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.secondaryText(ctx),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amountCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Withdrawal Amount (LKR)',
                  prefixText: 'LKR ',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: bankCtrl,
                decoration: InputDecoration(
                  labelText: 'Bank / Account Note (optional)',
                  hintText: 'e.g. Commercial Bank •••• 1234',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              if (errMsg != null) ...[
                const SizedBox(height: 8),
                Text(
                  errMsg!,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFDC2626),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              ElevatedButton(
                onPressed: submitting
                    ? null
                    : () async {
                        final amt = int.tryParse(amountCtrl.text.trim()) ?? 0;
                        if (amt < 100) {
                          setModalState(
                            () => errMsg = 'Minimum withdrawal is LKR 100.',
                          );
                          return;
                        }
                        if (amt > _netBalanceLKR) {
                          setModalState(
                            () => errMsg =
                                'Amount exceeds withdrawable balance (LKR ${formatLKR(_netBalanceLKR)}).',
                          );
                          return;
                        }
                        setModalState(() {
                          submitting = true;
                          errMsg = null;
                        });
                        try {
                          await widget.apiClient.withdrawDriverPayout(
                            amountLKR: amt,
                            bankDetails: bankCtrl.text.trim(),
                          );
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          await _refreshDriverWallet();
                          if (mounted) {
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Payout withdrawal of LKR ${formatLKR(amt)} submitted!',
                                ),
                              ),
                            );
                          }
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setModalState(() {
                            submitting = false;
                            errMsg = e.toString().replaceFirst('Exception: ', '');
                          });
                        }
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: const StadiumBorder(),
                ),
                child: submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text(
                        'Confirm Withdrawal',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
    amountCtrl.dispose();
    bankCtrl.dispose();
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
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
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
                            (tx['txType'] as String?) ==
                                'cash_savings_deduction' ||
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
                                      fontWeight: FontWeight.w800,
                                    ),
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
                color: selected
                    ? Colors.white
                    : AppTheme.secondaryText(context),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected
                        ? Colors.white
                        : AppTheme.primaryText(context),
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
        : [
            'M',
            'T',
            'W',
            'T',
            'F',
            'S',
            'S',
          ].map((d) => <String, dynamic>{'label': d, 'amountLKR': 0}).toList();
    final maxBar = bars.fold<int>(1, (prev, item) {
      final v = (item['amountLKR'] as num?)?.toInt() ?? 0;
      return v > prev ? v : prev;
    });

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
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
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
        _earningsStatRow(context, 'Tips', 'LKR ${formatLKR(_tipsLKR)}.00'),
        const Divider(height: 22),
        _earningsStatRow(context, 'Points', _points > 0 ? '$_points pts' : '—'),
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
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () {
            setState(() => _driverSubTab = 'earnings_trends');
            unawaited(_refreshDemandHeatmap());
          },
          icon: const Icon(Icons.bar_chart_rounded, size: 17),
          label: const Text(
            'View Hourly Earnings Trends',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          style: OutlinedButton.styleFrom(
            shape: const StadiumBorder(),
            padding: const EdgeInsets.symmetric(vertical: 12),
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
                    : 'Withdrawable net payout after ${_fmtPctLabel(_rideCommissionPct)}% platform commission + ${_fmtPctLabel(_rideSavingsPct)}% customer savings (${_fmtPctLabel(_rideCommissionPct + _rideSavingsPct)}% total).',
                style: TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.secondaryText(context),
                ),
              ),
              if (_grossRideEarningsLKR > 0) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.softSurface(context),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      _earningsStatRow(
                        context,
                        'Gross Ride Fares',
                        'LKR ${formatLKR(_grossRideEarningsLKR)}',
                      ),
                      const SizedBox(height: 4),
                      _earningsStatRow(
                        context,
                        'Commission (${_fmtPctLabel(_rideCommissionPct)}%) + Savings (${_fmtPctLabel(_rideSavingsPct)}%)',
                        '-LKR ${formatLKR(_totalRideCommissionLKR + _totalRideSavingsLKR)}',
                      ),
                      const Divider(height: 12),
                      _earningsStatRow(
                        context,
                        'Net Ride Payout (${_fmtPctLabel(100 - _rideCommissionPct - _rideSavingsPct)}%)',
                        'LKR ${formatLKR(_netRideEarningsLKR)}',
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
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
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                  if (_netBalanceLKR >= 100) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => _openWithdrawPayoutSheet(context),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryBlue,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text(
                          'Withdraw',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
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
    final allEnabled = _acceptsRides && _acceptsParcels && _acceptsDeliveries;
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
        if (!_isOnline) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFEDD5),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'You can go online by selecting available services',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF7C2D12),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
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
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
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
    _syncFullScreenCallback();

    if (hasDriverProfile && _driverSubTab == 'driving_time') {
      return _buildDrivingTimeScreen(context);
    }

    if (hasDriverProfile && _driverSubTab == 'earnings_trends') {
      return DriverEarningsTrendsView(
        mapCenter: _currentDriverMapOrigin(),
        demandZones: _demandZones,
        hourlyTrends: _hourlyTrends,
        city: _operatingCity?.isNotEmpty == true ? _operatingCity! : 'Colombo',
        vehicleType: _vehicleType,
        onBack: _returnToDrivingMap,
        onRefresh: () => unawaited(_refreshDemandHeatmap()),
      );
    }

    if (hasDriverProfile && _driverSubTab == 'opportunities') {
      return DriverDiscoverView(
        apiClient: widget.apiClient,
        isOnline: isOnlineEffective,
        isOpportunitiesMode: true,
        onReturnToDriving: _returnToDrivingMap,
        onBack: _returnToDrivingMap,
        onOpenEarningsTrends: () {
          setState(() => _driverSubTab = 'earnings_trends');
          unawaited(_refreshDemandHeatmap());
        },
      );
    }

    if (hasDriverProfile && _driverSubTab == 'discover') {
      return DriverDiscoverView(
        apiClient: widget.apiClient,
        isOnline: isOnlineEffective,
        isOpportunitiesMode: false,
        onReturnToDriving: _returnToDrivingMap,
        onOpenEarningsTrends: () {
          setState(() => _driverSubTab = 'earnings_trends');
          unawaited(_refreshDemandHeatmap());
        },
      );
    }

    if (hasDriverProfile && _driverSubTab == 'inbox') {
      return DriverInboxView(
        isOnline: isOnlineEffective,
        notifications: widget.notifications,
        onReturnToDriving: _returnToDrivingMap,
        onRefresh: widget.onProfileUpdated,
        onMarkAllRead: () =>
            unawaited(widget.onMarkNotificationsRead?.call() ?? Future.value()),
      );
    }

    if (hasDriverProfile && _driverSubTab == 'menu') {
      final unreadCount = widget.notifications
          .where((n) => n['isRead'] != true)
          .length;
      return DriverMenuView(
        profile: widget.profile,
        isOnline: isOnlineEffective,
        unreadInboxCount: unreadCount,
        drivingTimeRemainingLabel: _formatDrivingHrMin(
          _drivingSecondsRemaining,
        ),
        onReturnToDriving: _returnToDrivingMap,
        onOpenInbox: () {
          setState(() => _driverSubTab = 'inbox');
          widget.onTabChangeRequested?.call('inbox');
          unawaited(widget.onMarkNotificationsRead?.call() ?? Future.value());
        },
        onOpenOpportunities: () {
          setState(() => _driverSubTab = 'opportunities');
        },
        onOpenEarningsTrends: () {
          setState(() => _driverSubTab = 'earnings_trends');
          unawaited(_refreshDemandHeatmap());
        },
        onOpenTripHistory: () {
          setState(() => _driverSubTab = 'trips_history');
        },
        onOpenDrivingTime: () {
          setState(() => _driverSubTab = 'driving_time');
          unawaited(_refreshDrivingTime());
        },
        onOpenWaybill: () => _openWaybillSheet(context),
        onOpenPreferences: () => setState(() => _driverSubTab = 'preferences'),
        onOpenVehicleProfile: () => setState(() => _driverSubTab = 'profile'),
        onOpenSafetyToolkit: _openSafetyToolkit,
        onSignOut: widget.onSignOut,
      );
    }

    if (hasDriverProfile && _driverSubTab == 'trips_history') {
      return Material(
        color: AppTheme.cardSurface(context),
        child: Column(
          children: [
            if (isOnlineEffective)
              DriverBlueOnlineBanner(onReturnToDriving: _returnToDrivingMap)
            else
              const SafeArea(bottom: false, child: SizedBox.shrink()),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: AppTheme.cardSurface(context),
                border: Border(
                  bottom: BorderSide(color: AppTheme.subtleBorder(context)),
                ),
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () => setState(() => _driverSubTab = 'menu'),
                  ),
                  Text(
                    'Trip History',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ActivityView(
                bookings: widget.bookings,
                currentLocation: widget.locations.isNotEmpty
                    ? widget.locations.first
                    : null,
                isPartnerMode: true,
                onCancelBooking: (id) async {
                  if (widget.onCancelBooking != null) {
                    await widget.onCancelBooking!(id);
                  } else {
                    await widget.apiClient.cancelBooking(id);
                  }
                },
                onRefreshBookings: () async => widget.onProfileUpdated(),
                onBookNewService: (_) => _returnToDrivingMap(),
              ),
            ),
          ],
        ),
      );
    }

    if (hasDriverProfile &&
        isOnlineEffective &&
        _driverSubTab == 'dashboard' &&
        !_onlineSummaryMode) {
      return _buildOnlineFullScreenView(context);
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.showTopNavBar && isOnlineEffective)
            DriverBlueOnlineBanner(onReturnToDriving: _returnToDrivingMap),
          Container(
            padding: EdgeInsets.fromLTRB(
              16,
              (!widget.showTopNavBar && isOnlineEffective) ? 12 : 14,
              16,
              12,
            ),
            decoration: BoxDecoration(
              color: AppTheme.cardSurface(context),
              border: Border(
                bottom: BorderSide(color: AppTheme.subtleBorder(context)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!widget.showTopNavBar && !isOnlineEffective)
                  const SafeArea(bottom: false, child: SizedBox.shrink()),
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
                    ] else if (_driverSubTab == 'preferences' ||
                        _driverSubTab == 'profile') ...[
                      IconButton(
                        onPressed: () => setState(() => _driverSubTab = 'menu'),
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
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
                              fontSize: !widget.showTopNavBar ? 26 : 20,
                              fontWeight: FontWeight.w900,
                              color:
                                  (_driverSubTab == 'dashboard' &&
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
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.secondaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (hasDriverProfile) ...[
                      if (!widget.showTopNavBar) ...[
                        InkWell(
                          onTap: _openSafetyToolkit,
                          borderRadius: BorderRadius.circular(24),
                          child: Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: AppTheme.softSurface(context),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.shield_rounded,
                              size: 19,
                              color: AppTheme.primaryBlue,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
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
                        color: AppTheme.primaryBlue.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      _statusMessage!,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.darkNavy,
                      ),
                    ),
                  ),
                if (hasDriverProfile && _driverSubTab == 'earnings') ...[
                  _buildEarningsAndWalletSection(context),
                ] else if (hasDriverProfile &&
                    _driverSubTab == 'preferences') ...[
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
                                color: AppTheme.primaryBlue.withValues(
                                  alpha: 0.14,
                                ),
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
                                  horizontal: 10,
                                  vertical: 5,
                                ),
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
                      child: Builder(
                        builder: (ctx) {
                          final drv = widget.profile.driverProfile!;
                          final hasLicense = _licenseController.text
                              .trim()
                              .isNotEmpty;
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
                        },
                      ),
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
                              child: Text('Scooter / Bike'),
                            ),
                            DropdownMenuItem(
                              value: VehicleTypeId.tuktuk,
                              child: Text('Three-Wheeler (Tuk-Tuk)'),
                            ),
                            DropdownMenuItem(
                              value: VehicleTypeId.car,
                              child: Text('Car (AC Sedan)'),
                            ),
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
                          child: Text(
                            hasDriverProfile
                                ? 'Save Vehicle & Licence Details'
                                : 'Register Driver Account',
                          ),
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
                              child: Builder(
                                builder: (ctx) {
                                  final drv = widget.profile.driverProfile!;
                                  final liveState = _activeTrip != null
                                      ? (drv.driverState == 'OFFLINE'
                                            ? 'ASSIGNED'
                                            : drv.driverState)
                                      : (_isOnline
                                            ? (_pendingOffers.isNotEmpty
                                                  ? 'RESERVED'
                                                  : (drv.driverState ==
                                                            'OFFLINE'
                                                        ? 'AVAILABLE'
                                                        : drv.driverState))
                                            : 'OFFLINE');
                                  return Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      GlassStatusPill(
                                        label:
                                            GlassStatusPill.formatDriverStateLabel(
                                              liveState,
                                            ),
                                        color:
                                            GlassStatusPill.colorForDriverState(
                                              liveState,
                                            ),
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
                                },
                              ),
                            ),
                            Switch(
                              value:
                                  _isOnline &&
                                  (widget
                                          .profile
                                          .driverProfile
                                          ?.isApprovedForWork ??
                                      false),
                              activeThumbColor: AppTheme.foodGreen,
                              onChanged:
                                  (_isBusy ||
                                      !(widget
                                              .profile
                                              .driverProfile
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
                            child: Stack(
                              children: [
                                LiveRouteMap(
                                  height: 215,
                                  showOverlays: false,
                                  origin: mapOrigin,
                                  destination: mapDest,
                                  demandZones: _demandZones,
                                  focusPosition: _focusMapPosition,
                                  focusSignal: _focusMapSignal,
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
                                Positioned(
                                  top: 10,
                                  left: 10,
                                  child: Material(
                                    color: AppTheme.cardSurface(context),
                                    elevation: 4,
                                    shape: const CircleBorder(),
                                    child: InkWell(
                                      customBorder: const CircleBorder(),
                                      onTap: () {
                                        if (isOnlineEffective) {
                                          _returnToDrivingMap();
                                        } else {
                                          setState(() =>
                                              _driverSubTab = 'earnings_trends');
                                          unawaited(_refreshDemandHeatmap());
                                        }
                                      },
                                      child: SizedBox(
                                        width: 38,
                                        height: 38,
                                        child: Icon(
                                          Icons.open_in_full_rounded,
                                          size: 18,
                                          color: AppTheme.primaryText(context),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: 10,
                                  right: 10,
                                  child: Material(
                                    color: AppTheme.cardSurface(context),
                                    elevation: 4,
                                    shape: const CircleBorder(),
                                    child: InkWell(
                                      customBorder: const CircleBorder(),
                                      onTap: _openSearchPlaces,
                                      child: SizedBox(
                                        width: 38,
                                        height: 38,
                                        child: Icon(
                                          Icons.search_rounded,
                                          size: 20,
                                          color: AppTheme.primaryText(context),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        Builder(
                          builder: (ctx) {
                            final drv = widget.profile.driverProfile!;
                            final blockedByDrivingRest =
                                !_isOnline && _isDrivingCooldownActive;
                            final canToggle =
                                !_isBusy &&
                                drv.isApprovedForWork &&
                                !blockedByDrivingRest;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (blockedByDrivingRest)
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 10),
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFEF2F2),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: const Color(0xFFFCA5A5),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.hourglass_bottom_rounded,
                                          size: 18,
                                          color: Color(0xFFDC2626),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            '12-hour driving limit reached. Mandatory 6-hour rest remaining: ${_formatDrivingHrMin(_offlineSecondsRemaining)}.',
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF991B1B),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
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
                                          color:
                                              drv.driverState == 'UNAVAILABLE'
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
                                                  drv.driverState ==
                                                      'UNAVAILABLE'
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
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 14,
                                    ),
                                    shape: const StadiumBorder(),
                                  ),
                                  icon: _isOnline && drv.isApprovedForWork
                                      ? const Icon(
                                          Icons.power_settings_new_rounded,
                                          size: 18,
                                        )
                                      : const _SteeringWheelIcon(
                                          size: 18,
                                          color: Colors.white,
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
                          },
                        ),
                        const SizedBox(height: 10),
                        // Driving time shortcut (12h max driving / 6h offline rest)
                        InkWell(
                          onTap: () {
                            setState(() => _driverSubTab = 'driving_time');
                            unawaited(_refreshDrivingTime());
                          },
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.softSurface(context),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: AppTheme.subtleBorder(context),
                              ),
                            ),
                            child: Row(
                              children: [
                                _SteeringWheelIcon(
                                  size: 18,
                                  color: AppTheme.primaryText(context),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    _isDrivingCooldownActive
                                        ? 'See driving time · Rest ${_formatDrivingHrMin(_offlineSecondsRemaining)}'
                                        : 'See driving time · ${_formatDrivingHrMin(_drivingSecondsRemaining)} left',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                ),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                ),
                              ],
                            ),
                          ),
                        ),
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
                              horizontal: 14,
                              vertical: 10,
                            ),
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
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                ),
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
                              horizontal: 12,
                              vertical: 8,
                            ),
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
                              const Icon(
                                Icons.gps_fixed,
                                size: 14,
                                color: AppTheme.foodGreen,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Live GPS${_operatingCity != null ? ' · $_operatingCity' : ''}: ${_lastFix!.lat.toStringAsFixed(5)}, ${_lastFix!.lng.toStringAsFixed(5)}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.foodGreen,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: _isResolvingGps
                                    ? null
                                    : () =>
                                          _acquireAndSyncGps(showErrors: true),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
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
                              border: Border.all(
                                color: const Color(0xFFFDBA74),
                              ),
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
                                                showErrors: true,
                                              ),
                                        icon: const Icon(
                                          Icons.my_location,
                                          size: 14,
                                        ),
                                        label: const Text(
                                          'Retry GPS',
                                          style: TextStyle(fontSize: 11),
                                        ),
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
                                            style: const TextStyle(
                                              fontSize: 11,
                                            ),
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

                  const SizedBox(height: 14),

                  // Opportunities & Real Earnings Trends Card (matches video 68s-76s)
                  GlassCard(
                    padding: const EdgeInsets.all(16),
                    borderRadius: 20,
                    onTap: () {
                      setState(() => _driverSubTab = 'earnings_trends');
                      unawaited(_refreshDemandHeatmap());
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Opportunities',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            const Icon(Icons.arrow_forward_rounded, size: 18),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: const [
                            Icon(
                              Icons.bar_chart_rounded,
                              size: 15,
                              color: AppTheme.primaryBlue,
                            ),
                            SizedBox(width: 6),
                            Text(
                              'Earnings',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryBlue,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Earnings trends in ${_operatingCity?.isNotEmpty == true ? _operatingCity : 'Sri Lanka'}',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _demandZones.isNotEmpty
                              ? '${_demandZones.length} active demand zone(s) nearby · Tap to inspect hourly trends.'
                              : 'Explore live hourly trip & delivery demand trends in your area.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.secondaryText(context),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Active Trip Card
                  if (_activeTrip != null) ...[
                    _buildActiveTripCard(context),
                    const SizedBox(height: 16),
                  ],

                  // Incoming Ride Requests
                  _buildPendingOffersSection(context),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  SriLankaLocation _currentDriverMapOrigin() {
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
    return _activeTrip?.pickupLat != null && _activeTrip?.pickupLng != null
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
  }

  SriLankaLocation? _currentDriverMapDest() {
    if (_activeTrip?.destLat != null && _activeTrip?.destLng != null) {
      return SriLankaLocation(
        id: 'trip-dest',
        name: _activeTrip!.destinationAddress,
        area: 'Drop-off',
        city: _operatingCity ?? 'Sri Lanka',
        address: _activeTrip!.destinationAddress,
        lat: _activeTrip!.destLat!,
        lng: _activeTrip!.destLng!,
      );
    }
    return null;
  }

  void _toggleOnlineSheetExtent() {
    if (!_onlineSheetController.isAttached) return;
    final currentlyExpanded = _onlineSheetController.size > 0.28;
    final target = currentlyExpanded ? 0.14 : 0.62;
    unawaited(
      _onlineSheetController.animateTo(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _openEarningsFromOnlineMap() {
    if (widget.onNavigateToEarnings != null) {
      widget.onNavigateToEarnings!();
    } else {
      setState(() => _driverSubTab = 'earnings');
      unawaited(_refreshDriverWallet());
    }
  }

  void _openWaybillSheet(BuildContext context) {
    final drv = widget.profile.driverProfile;
    final trip = _activeTrip;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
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
                  'GO dUDe Digital Waybill',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.primaryText(ctx),
                  ),
                ),
                const SizedBox(height: 12),
                _earningsStatRow(
                  ctx,
                  'Driver Partner',
                  widget.profile.fullName,
                ),
                const SizedBox(height: 6),
                _earningsStatRow(
                  ctx,
                  'Vehicle',
                  '${drv?.vehicleName ?? ''} (${drv?.plateNumber ?? ''})',
                ),
                const SizedBox(height: 6),
                _earningsStatRow(
                  ctx,
                  'Licence',
                  (drv?.licenseNumber.isNotEmpty ?? false)
                      ? drv!.licenseNumber
                      : 'Verified on File',
                ),
                const Divider(height: 22),
                if (trip != null) ...[
                  _earningsStatRow(ctx, 'Active Trip ID', trip.id),
                  const SizedBox(height: 6),
                  _earningsStatRow(ctx, 'Service', trip.serviceType),
                  const SizedBox(height: 6),
                  _earningsStatRow(ctx, 'Status', trip.status),
                  const SizedBox(height: 6),
                  _earningsStatRow(
                    ctx,
                    'Route',
                    '${trip.pickupAddress} → ${trip.destinationAddress}',
                  ),
                  const SizedBox(height: 6),
                  _earningsStatRow(
                    ctx,
                    'Estimated Fare',
                    'LKR ${formatLKR(trip.totalPaidLKR)}',
                  ),
                ] else ...[
                  _earningsStatRow(ctx, 'Today Trips', '$_todayTripsCount'),
                  const SizedBox(height: 6),
                  _earningsStatRow(
                    ctx,
                    'Today Earnings',
                    'LKR ${formatLKR(_todayEarningsLKR)}.00',
                  ),
                  const SizedBox(height: 6),
                  _earningsStatRow(
                    ctx,
                    'Driving Time Remaining',
                    _formatDrivingHrMin(_drivingSecondsRemaining),
                  ),
                ],
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.darkNavy,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text(
                    'Close Waybill',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildOnlineFullScreenView(BuildContext context) {
    final hasUrgentWork = _activeTrip != null || _pendingOffers.isNotEmpty;
    final initialExtent = hasUrgentWork ? 0.62 : 0.14;

    return Stack(
      children: [
        // 1. Full-Screen Live Google Map with Real Demand Heatmap
        Positioned.fill(
          child: LiveRouteMap(
            height: double.infinity,
            borderRadius: 0,
            showOverlays: false,
            showZoomControls: false,
            recenterSignal: _mapRecenterSignal,
            origin: _currentDriverMapOrigin(),
            destination: _currentDriverMapDest(),
            demandZones: _demandZones,
            focusPosition: _focusMapPosition,
            focusSignal: _focusMapSignal,
            liveDriverPosition: _lastFix != null
                ? LatLngCoord(lat: _lastFix!.lat, lng: _lastFix!.lng)
                : null,
            isTripActive: _activeTrip != null,
            vehicleType: _vehicleType,
            distanceKm: _activeTrip?.distanceKm ?? 0,
            etaMins: _activeTrip?.etaMins ?? 0,
            isFlexibleMode: _activeTrip == null,
            routePolyline: _activeTrip?.routePolyline ?? const [],
            returnPolyline: _activeTrip?.isReturnTrip == true
                ? _activeTrip!.returnRoutePolyline
                : const [],
          ),
        ),

        // 2. Top Floating Overlay Bar (Home, Black LKR Pill + TODAY + 32s Summary Overlay, Search)
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Left Home Circle Button (opens scrollable online summary view matching 68s-76s)
                      _floatingMapCircleButton(
                        tooltip: 'Home Overview',
                        icon: Icons.home_outlined,
                        iconColor: AppTheme.slate900,
                        onTap: () {
                          setState(() => _onlineSummaryMode = true);
                          _syncFullScreenCallback();
                        },
                      ),
                      // Center Black Earnings Pill + TODAY chip (matching video 8s, 24s, 32s, 52s)
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Material(
                            color: Colors.black,
                            elevation: 6,
                            shape: const StadiumBorder(),
                            child: InkWell(
                              onTap: () => setState(
                                () => _showTopEarningsCard =
                                    !_showTopEarningsCard,
                              ),
                              customBorder: const StadiumBorder(),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 9,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'LKR ',
                                      style: TextStyle(
                                        color: Color(0xFF22C55E),
                                        fontSize: 18,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.2,
                                      ),
                                    ),
                                    Text(
                                      '${formatLKR(_todayEarningsLKR)}.00',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      _showTopEarningsCard
                                          ? Icons.keyboard_arrow_up_rounded
                                          : Icons.keyboard_arrow_down_rounded,
                                      color: Colors.white70,
                                      size: 18,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x22000000),
                                  blurRadius: 6,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            child: const Text(
                              'TODAY',
                              style: TextStyle(
                                color: AppTheme.slate900,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                      // Right Search Places Circle Button (matching video 8s, 48s)
                      _floatingMapCircleButton(
                        tooltip: 'Search for places',
                        icon: Icons.search_rounded,
                        iconColor: AppTheme.slate900,
                        onTap: _openSearchPlaces,
                      ),
                    ],
                  ),
                  if (_showTopEarningsCard) ...[
                    const SizedBox(height: 10),
                    _buildTopEarningsSwipeCard(context),
                  ],
                  if (_statusMessage != null &&
                      !_statusMessage!.startsWith('You are ONLINE'))
                    Container(
                      margin: const EdgeInsets.only(top: 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.darkNavy.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _statusMessage!,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: () => setState(() => _statusMessage = null),
                            child: const Icon(
                              Icons.close_rounded,
                              color: Colors.white70,
                              size: 16,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),

        // 3. Floating Bottom-Left Blue Safety Shield (28s Safety Toolkit) & Bottom-Right Trends + Recenter GPS
        if (!_onlineSheetExpanded && !hasUrgentWork) ...[
          Positioned(
            left: 16,
            bottom: 122,
            child: _floatingMapCircleButton(
              tooltip: 'Safety Toolkit',
              icon: Icons.shield_rounded,
              iconColor: AppTheme.primaryBlue,
              onTap: _openSafetyToolkit,
            ),
          ),
          Positioned(
            right: 16,
            bottom: 122,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _floatingMapCircleButton(
                  tooltip: 'Earnings Trends',
                  icon: Icons.bar_chart_rounded,
                  iconColor: AppTheme.slate900,
                  onTap: () {
                    setState(() => _driverSubTab = 'earnings_trends');
                    unawaited(_refreshDemandHeatmap());
                  },
                ),
                const SizedBox(height: 10),
                _floatingMapCircleButton(
                  tooltip: 'Recenter GPS',
                  icon: Icons.my_location_rounded,
                  iconColor: AppTheme.slate900,
                  onTap: () {
                    setState(() {
                      _focusMapPosition = null;
                      _mapRecenterSignal++;
                    });
                    unawaited(_acquireAndSyncGps(showErrors: false));
                    unawaited(_refreshDriverRequests());
                    unawaited(_refreshDemandHeatmap());
                  },
                ),
              ],
            ),
          ),
        ],

        // 4. Smooth Swipe-Up Online Bottom Panel (8s You're online -> 12s Trip Planner)
        NotificationListener<DraggableScrollableNotification>(
          onNotification: (notification) {
            final nowExpanded = notification.extent > 0.28;
            if (nowExpanded != _onlineSheetExpanded && mounted) {
              setState(() => _onlineSheetExpanded = nowExpanded);
            }
            return false;
          },
          child: DraggableScrollableSheet(
            controller: _onlineSheetController,
            initialChildSize: initialExtent,
            minChildSize: 0.14,
            maxChildSize: 0.88,
            snap: true,
            snapSizes: const [0.14, 0.64, 0.88],
            builder: (ctx, scrollController) {
              return Container(
                decoration: BoxDecoration(
                  color: AppTheme.cardSurface(ctx),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x28000000),
                      blurRadius: 18,
                      offset: Offset(0, -4),
                    ),
                  ],
                ),
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(0, 10, 0, 28),
                  children: [
                    // Drag Handle + Top Bar (Preferences | You're online / Trip Planner | List Icon)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _toggleOnlineSheetExtent,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Center(
                            child: Container(
                              width: 42,
                              height: 4.5,
                              decoration: BoxDecoration(
                                color: AppTheme.subtleBorder(ctx),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                            child: Row(
                              children: [
                                IconButton(
                                  tooltip: 'Trip Preferences',
                                  onPressed: () => setState(
                                    () => _driverSubTab = 'preferences',
                                  ),
                                  icon: Icon(
                                    Icons.tune_rounded,
                                    size: 24,
                                    color: AppTheme.primaryText(ctx),
                                  ),
                                ),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        _activeTrip != null
                                            ? 'Active Trip · ${_activeTrip!.status}'
                                            : (_onlineSheetExpanded
                                                  ? 'Trip Planner'
                                                  : "You're online"),
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 19,
                                          fontWeight: FontWeight.w800,
                                          color: AppTheme.primaryText(ctx),
                                        ),
                                      ),
                                      if (!_onlineSheetExpanded &&
                                          !hasUrgentWork)
                                        Text(
                                          'Swipe up for Trip Planner & Go Offline',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: AppTheme.mutedText(ctx),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: _onlineSheetExpanded
                                      ? 'Collapse Panel'
                                      : 'Expand Panel',
                                  onPressed: _toggleOnlineSheetExtent,
                                  icon: Icon(
                                    Icons.format_list_bulleted_rounded,
                                    size: 24,
                                    color: AppTheme.primaryText(ctx),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    const Divider(height: 1),

                    // Active Trip & Incoming Offers (when present)
                    if (_activeTrip != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                        child: _buildActiveTripCard(ctx),
                      ),

                    if (_pendingOffers.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: _buildPendingOffersSection(ctx),
                      ),

                    // "Later Today" Trip Planner section (matching video 12s!)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                      child: Center(
                        child: Text(
                          'Later Today',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.secondaryText(ctx),
                          ),
                        ),
                      ),
                    ),

                    // 1. See Earnings Trends
                    _tripPlannerRow(
                      ctx,
                      leading: Icon(
                        Icons.bar_chart_rounded,
                        size: 23,
                        color: AppTheme.primaryText(ctx),
                      ),
                      label: 'See Earnings Trends',
                      onTap: () {
                        setState(() => _driverSubTab = 'earnings_trends');
                        unawaited(_refreshDemandHeatmap());
                      },
                    ),

                    const Padding(
                      padding: EdgeInsets.only(left: 62),
                      child: Divider(height: 1),
                    ),

                    // 2. See upcoming promotions
                    _tripPlannerRow(
                      ctx,
                      leading: Icon(
                        Icons.stars_rounded,
                        size: 23,
                        color: AppTheme.primaryText(ctx),
                      ),
                      label: 'See upcoming promotions',
                      onTap: () =>
                          setState(() => _driverSubTab = 'opportunities'),
                    ),

                    const Padding(
                      padding: EdgeInsets.only(left: 62),
                      child: Divider(height: 1),
                    ),

                    // 3. See driving time
                    _tripPlannerRow(
                      ctx,
                      leading: _SteeringWheelIcon(
                        size: 23,
                        color: AppTheme.primaryText(ctx),
                      ),
                      label: 'See driving time',
                      trailing: _formatDrivingHrMin(_drivingSecondsRemaining),
                      onTap: () {
                        setState(() => _driverSubTab = 'driving_time');
                        unawaited(_refreshDrivingTime());
                      },
                    ),

                    const Padding(
                      padding: EdgeInsets.only(left: 62),
                      child: Divider(height: 1),
                    ),

                    // Centered Waybill Link (matching video 12s)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Center(
                        child: TextButton(
                          onPressed: () => _openWaybillSheet(ctx),
                          child: const Text(
                            'Waybill',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryBlue,
                            ),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 14),
                    const Divider(height: 1),
                    const SizedBox(height: 18),

                    // Bottom Action Dock: Preferences | Large Circular Red GO OFFLINE Button | Search Places
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          IconButton(
                            tooltip: 'Preferences',
                            onPressed: () =>
                                setState(() => _driverSubTab = 'preferences'),
                            icon: Icon(
                              Icons.tune_rounded,
                              size: 28,
                              color: AppTheme.primaryText(ctx),
                            ),
                          ),
                          Semantics(
                            button: true,
                            label: 'Go Offline',
                            child: InkWell(
                              onTap: _isBusy
                                  ? null
                                  : () => _toggleOnline(false),
                              borderRadius: BorderRadius.circular(56),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 78,
                                    height: 78,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: _isBusy
                                          ? const Color(0xFFD1D5DB)
                                          : const Color(0xFFDC2626),
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Color(0x33DC2626),
                                          blurRadius: 12,
                                          offset: Offset(0, 4),
                                        ),
                                      ],
                                    ),
                                    padding: const EdgeInsets.all(6),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: Colors.white.withValues(
                                            alpha: 0.78,
                                          ),
                                          width: 2.2,
                                        ),
                                      ),
                                      child: const Center(
                                        child: Icon(
                                          Icons.pan_tool_rounded,
                                          color: Colors.white,
                                          size: 32,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'GO OFFLINE',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.8,
                                      color: AppTheme.secondaryText(ctx),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Search for places',
                            onPressed: _openSearchPlaces,
                            icon: Icon(
                              Icons.search_rounded,
                              size: 28,
                              color: AppTheme.primaryText(ctx),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _tripPlannerRow(
    BuildContext context, {
    required Widget leading,
    required String label,
    String? trailing,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 18),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryText(context),
                ),
              ),
            ),
            if (trailing != null) ...[
              Text(
                trailing,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.secondaryText(context),
                ),
              ),
              const SizedBox(width: 4),
            ],
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: AppTheme.mutedText(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopEarningsSwipeCard(BuildContext context) {
    final lastEarn = (_lastTrip?['driverEarningsLKR'] as num?)?.toInt() ?? 0;
    final lastService =
        _lastTrip?['serviceType'] as String? ?? 'No completed trips yet';
    final lastTimeRaw = _lastTrip?['completedAt'] as String?;
    String lastTimeFormatted = 'Ready for trips';
    if (lastTimeRaw != null) {
      final dt = DateTime.tryParse(lastTimeRaw)?.toLocal();
      if (dt != null) {
        const months = [
          'Jan',
          'Feb',
          'Mar',
          'Apr',
          'May',
          'Jun',
          'Jul',
          'Aug',
          'Sep',
          'Oct',
          'Nov',
          'Dec',
        ];
        final hr12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
        final ampm = dt.hour >= 12 ? 'PM' : 'AM';
        final min = dt.minute.toString().padLeft(2, '0');
        lastTimeFormatted =
            '${months[dt.month - 1]} ${dt.day} at $hr12:$min $ampm';
      }
    }

    return Center(
      child: Container(
        width: 280,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        decoration: BoxDecoration(
          color: AppTheme.cardSurface(context),
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 16,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 92,
              child: PageView(
                onPageChanged: (idx) => setState(() => _topEarningsPage = idx),
                children: [
                  // Page 1: TODAY
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        'TODAY',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                          color: AppTheme.mutedText(context),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'LKR ${formatLKR(_todayEarningsLKR)}.00',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '$_todayTripsCount completed trips · ${_formatOnlineDuration(_onlineSecondsToday)} online',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.secondaryText(context),
                        ),
                      ),
                    ],
                  ),
                  // Page 2: LAST TRIP (matching 32s in video)
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        'LAST TRIP',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                          color: AppTheme.mutedText(context),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'LKR ${formatLKR(lastEarn)}.00',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '$lastTimeFormatted · $lastService',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.secondaryText(context),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(2, (i) {
                final active = _topEarningsPage == i;
                return Container(
                  width: 6,
                  height: 6,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: active
                        ? AppTheme.primaryBlue
                        : AppTheme.subtleBorder(context),
                    shape: BoxShape.circle,
                  ),
                );
              }),
            ),
            const Divider(height: 16),
            InkWell(
              onTap: () {
                setState(() => _showTopEarningsCard = false);
                _openEarningsFromOnlineMap();
              },
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  'SEE EARNINGS ACTIVITY',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.primaryBlue,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _floatingMapCircleButton({
    required String tooltip,
    required IconData icon,
    required Color iconColor,
    required VoidCallback onTap,
  }) {
    final effectiveIconColor =
        iconColor == AppTheme.slate900 ? AppTheme.primaryText(context) : iconColor;
    return Material(
      color: AppTheme.cardSurface(context),
      elevation: 5,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(icon, color: effectiveIconColor, size: 24),
          ),
        ),
      ),
    );
  }

  Widget _buildDrivingTimeScreen(BuildContext context) {
    final offlineProgress = _requiredOfflineSeconds > 0
        ? (_offlineSecondsRemaining / _requiredOfflineSeconds).clamp(0.0, 1.0)
        : 0.0;
    final drivingProgress = _maxDrivingSeconds > 0
        ? (_drivingSecondsRemaining / _maxDrivingSeconds).clamp(0.0, 1.0)
        : 1.0;

    return ColoredBox(
      color: AppTheme.cardSurface(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Pure Black Top Header matching Reference Image 4
          Container(
            color: Colors.black,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 10, 16, 14),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () =>
                          setState(() => _driverSubTab = 'dashboard'),
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'Driving time',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    color: AppTheme.softSurface(context),
                    padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Combined Status Card (Offline time remaining + Driving time available)
                        Container(
                          decoration: BoxDecoration(
                            color: AppTheme.cardSurface(context),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppTheme.subtleBorder(context),
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x0E000000),
                                blurRadius: 10,
                                offset: Offset(0, 3),
                              ),
                            ],
                          ),
                          child: Column(
                            children: [
                              // Row 1: Offline time remaining
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  18,
                                  16,
                                  16,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Container(
                                      width: 40,
                                      height: 40,
                                      decoration: const BoxDecoration(
                                        color: AppTheme.primaryBlue,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.history_rounded,
                                        color: Colors.white,
                                        size: 22,
                                      ),
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _formatDrivingHrMin(
                                              _offlineSecondsRemaining,
                                            ),
                                            style: TextStyle(
                                              fontSize: 19,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.primaryText(
                                                context,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            'Offline time remaining',
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w500,
                                              color: AppTheme.secondaryText(
                                                context,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                            child: LinearProgressIndicator(
                                              value: offlineProgress,
                                              minHeight: 3.5,
                                              backgroundColor: const Color(
                                                0xFFE5E7EB,
                                              ),
                                              valueColor:
                                                  const AlwaysStoppedAnimation<
                                                    Color
                                                  >(AppTheme.primaryBlue),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              const Divider(height: 1),

                              // Row 2: Driving time available (12 hr 0 min max)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  18,
                                  16,
                                  18,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: AppTheme.softSurface(context),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Center(
                                        child: _SteeringWheelIcon(
                                          size: 20,
                                          color: AppTheme.secondaryText(
                                            context,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _formatDrivingHrMin(
                                              _drivingSecondsRemaining,
                                            ),
                                            style: TextStyle(
                                              fontSize: 19,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.secondaryText(
                                                context,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            'Driving time available',
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w500,
                                              color: AppTheme.secondaryText(
                                                context,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                            child: LinearProgressIndicator(
                                              value: drivingProgress,
                                              minHeight: 3.5,
                                              backgroundColor: const Color(
                                                0xFFE5E7EB,
                                              ),
                                              valueColor:
                                                  const AlwaysStoppedAnimation<
                                                    Color
                                                  >(AppTheme.foodGreen),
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

                        const SizedBox(height: 18),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            'Driving Time Policy',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.secondaryText(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Policy Copy Sections matching Reference Image 4
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 22, 18, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Maximum Driving Time',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          "In order to ensure your safety, 12 is the upper cap of hours that you can drive using the GO dUDe App. If you're offline, or stopped between trips, the time is not counted toward the 12-hour limit.",
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.5,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 26),
                        Text(
                          '6 Hours Offline',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          "After being offline for 6 hours, you'll be able to go back online to receive new GO dUDe trips.",
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.5,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 26),
                        Text(
                          'Time To Recharge',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Taking time to rest throughout the day is important to your health and safety, and helps keep every ride and delivery safe for everyone on the road.',
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.5,
                            color: AppTheme.primaryText(context),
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
      ),
    );
  }

  Widget _buildActiveTripCard(BuildContext context) {
    final trip = _activeTrip!;
    return Container(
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
                  'Active ${trip.serviceType} · ${trip.id} (${trip.status})',
                  style: const TextStyle(
                    color: AppTheme.skyBlue,
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              if (trip.isReturnTrip)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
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
            'Outbound: ${trip.pickupAddress} → ${trip.destinationAddress}',
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
          if (trip.isReturnTrip) ...[
            const SizedBox(height: 4),
            Text(
              'Return: ${trip.returnPickupAddress ?? trip.destinationAddress} → ${trip.returnDestinationAddress ?? trip.pickupAddress}',
              style: const TextStyle(
                color: Color(0xFFBAE6FD),
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              'Outbound: ${trip.outboundDistanceKm.toStringAsFixed(1)} km (LKR ${formatLKR(trip.outboundFareLKR)}) · Return: ${trip.returnDistanceKm.toStringAsFixed(1)} km (LKR ${formatLKR(trip.returnFareLKR)})',
              style: const TextStyle(color: Colors.white70, fontSize: 10),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            'Distance: ${trip.distanceKm.toStringAsFixed(2)} km · Fare: LKR ${formatLKR(trip.totalPaidLKR)}',
            style: const TextStyle(
              color: AppTheme.foodYellow,
              fontSize: 14,
              fontWeight: FontWeight.w900,
            ),
          ),
          if (trip.serviceType == 'Parcel Delivery' &&
              trip.parcelDetails != null) ...[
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
                    'Parcel: ${trip.parcelDetails!['parcelCount']}x · ${trip.parcelDetails!['weightKg']} kg',
                    style: const TextStyle(
                      color: AppTheme.foodYellow,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Sender: ${trip.parcelDetails!['senderName']} (${trip.parcelDetails!['senderPhone']})',
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                  Text(
                    'Recipient: ${trip.parcelDetails!['recipientName']} (${trip.parcelDetails!['recipientPhone']})',
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
          if (trip.isReturnTrip) ...[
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
                    'RETURN TRIP · ${trip.returnMode == 'scheduled_return' ? 'SCHEDULED' : 'WAIT & RETURN'} · LEG: ${trip.currentLeg.toUpperCase()}',
                    style: const TextStyle(
                      color: AppTheme.skyBlue,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Return: ${trip.returnPickupAddress ?? trip.destinationAddress} → ${trip.returnDestinationAddress ?? trip.pickupAddress}',
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                  if (trip.waitSeconds > 0 || trip.waitFeeLKR > 0)
                    Text(
                      'Wait Charged: ${trip.waitSeconds ~/ 60}m ${trip.waitSeconds % 60}s (LKR ${formatLKR(trip.waitFeeLKR)}) · Rate: LKR ${trip.perMinWaitLKR}/min',
                      style: const TextStyle(
                        color: AppTheme.foodYellow,
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                      ),
                    )
                  else
                    Text(
                      'Waiting rate at Stop: LKR ${trip.perMinWaitLKR}/min (manual driver timer)',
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
          if (trip.status == 'Rider Assigned')
            ElevatedButton(
              onPressed: _isBusy ? null : () => _advanceTrip('arrive'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                foregroundColor: Colors.white,
              ),
              child: Text(
                trip.serviceType == 'Food Delivery'
                    ? 'Arrived at Restaurant'
                    : 'Arrived at Pickup',
              ),
            )
          else if (trip.status == 'Arrived')
            ElevatedButton(
              onPressed: _isBusy ? null : () => _advanceTrip('start'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.foodGreen,
                foregroundColor: Colors.white,
              ),
              child: Text(
                trip.serviceType == 'Food Delivery'
                    ? 'Confirm Food Collected (Out for Delivery)'
                    : trip.serviceType == 'Parcel Delivery'
                    ? 'Confirm Parcel Collected (In Transit)'
                    : 'Start Trip (Begin GPS Meter)',
              ),
            )
          else if (trip.status == 'On the Way') ...[
            if (trip.serviceType == 'Parcel Delivery' &&
                trip.parcelDetails != null &&
                trip.parcelDetails!['arrivedAtDestAt'] == null) ...[
              ElevatedButton(
                onPressed: _isBusy ? null : () => _advanceTrip('arrived_dest'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Arrived at Destination'),
              ),
              const SizedBox(height: 8),
            ],
            ElevatedButton(
              onPressed: _isBusy
                  ? null
                  : () => _advanceTrip(
                      trip.isReturnTrip && trip.currentLeg == 'outbound'
                          ? 'complete_outbound'
                          : 'complete',
                    ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.savingsOrange,
                foregroundColor: Colors.white,
              ),
              child: Text(
                trip.serviceType == 'Food Delivery'
                    ? 'Confirm Food Delivered'
                    : trip.serviceType == 'Parcel Delivery'
                    ? 'Verify OTP & Confirm Parcel Delivered'
                    : (trip.isReturnTrip && trip.currentLeg == 'outbound')
                    ? (trip.returnMode == 'scheduled_return'
                          ? 'Complete Outbound Leg (Release Until Return)'
                          : 'Complete Outbound & Start Return Wait')
                    : (trip.isReturnTrip && trip.currentLeg == 'return')
                    ? 'Complete Return Trip & Settle Fare'
                    : 'Complete Trip & Settle Fare',
              ),
            ),
            if (trip.serviceType == 'Parcel Delivery' &&
                trip.parcelDetails != null) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _isBusy ? null : () => _advanceTrip('fail'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.amberAccent,
                  side: const BorderSide(color: Colors.amberAccent),
                ),
                child: const Text('Report Delivery Issue / Return to Sender'),
              ),
            ],
          ] else if (trip.status == 'Waiting for Return') ...[
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: trip.waitStartedAt != null
                      ? AppTheme.foodYellow
                      : AppTheme.skyBlue.withValues(alpha: 0.4),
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
                          trip.waitStartedAt == null
                              ? 'Arrived at Stop Location'
                              : 'WAIT TIMER RUNNING',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w900,
                            color: trip.waitStartedAt != null
                                ? AppTheme.foodYellow
                                : AppTheme.skyBlue,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'LKR ${trip.perMinWaitLKR}/min',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (trip.waitStartedAt == null)
                    const Text(
                      'Tap "Start Waiting Timer" while waiting for the passenger at the Stop location. Charges calculate automatically on Start Return.',
                      style: TextStyle(fontSize: 11, color: Colors.white70),
                    )
                  else ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
                            'Est. Wait Fee: LKR ${formatLKR(((_liveWaitSeconds / 60.0) * trip.perMinWaitLKR).round())}',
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
            if (trip.waitStartedAt == null) ...[
              ElevatedButton.icon(
                onPressed: _isBusy ? null : () => _advanceTrip('start_wait'),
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
              onPressed: _isBusy ? null : () => _advanceTrip('start_return'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.foodGreen,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.u_turn_left_rounded, size: 18),
              label: Text(
                trip.waitStartedAt != null
                    ? 'Stop Waiting & Start Return Trip'
                    : 'Start Return Trip (Leg 2)',
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
          ] else if (trip.status == 'Return Initiated' ||
              trip.status == 'Delivery Failed')
            ElevatedButton(
              onPressed: _isBusy ? null : () => _advanceTrip('return_complete'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                foregroundColor: Colors.white,
              ),
              child: const Text('Confirm Returned to Sender'),
            ),
          if (trip.status == 'Rider Assigned' || trip.status == 'Arrived') ...[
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
    );
  }

  Widget _buildPendingOffersSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Text(
                'Incoming Ride Requests',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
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
                fontSize: 12,
                color: AppTheme.mutedText(context),
              ),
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
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            if (o['tripType'] == 'return') ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.primaryBlue.withValues(
                                    alpha: 0.14,
                                  ),
                                  borderRadius: BorderRadius.circular(6),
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
                            horizontal: 8,
                            vertical: 3,
                          ),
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
                      color: AppTheme.secondaryText(context),
                    ),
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
                          onPressed: _isBusy ? null : () => _acceptOffer(id),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.foodGreen,
                            foregroundColor: Colors.white,
                          ),
                          child: Text(
                            'Accept (LKR ${formatLKR((o['totalPaidLKR'] as num?) ?? (o['estimatedFareLKR'] as num?) ?? 0)})',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _isBusy ? null : () => _rejectOffer(id),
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
    );
  }
}

class _SteeringWheelIcon extends StatelessWidget {
  final double size;
  final Color color;

  const _SteeringWheelIcon({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _SteeringWheelPainter(color: color)),
    );
  }
}

class _SteeringWheelPainter extends CustomPainter {
  final Color color;

  const _SteeringWheelPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width * 0.44;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.1
      ..strokeCap = StrokeCap.round;

    // Outer wheel ring
    canvas.drawCircle(center, radius, stroke);
    // Center hub
    canvas.drawCircle(center, radius * 0.22, stroke);
    // Left, right, and bottom spokes
    canvas.drawLine(
      Offset(center.dx - radius * 0.94, center.dy - radius * 0.08),
      Offset(center.dx - radius * 0.22, center.dy - radius * 0.02),
      stroke,
    );
    canvas.drawLine(
      Offset(center.dx + radius * 0.22, center.dy - radius * 0.02),
      Offset(center.dx + radius * 0.94, center.dy - radius * 0.08),
      stroke,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy + radius * 0.22),
      Offset(center.dx, center.dy + radius * 0.94),
      stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _SteeringWheelPainter oldDelegate) =>
      oldDelegate.color != color;
}
