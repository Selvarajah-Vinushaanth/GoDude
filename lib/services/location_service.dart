import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:geolocator/geolocator.dart';

import '../types/godude.dart';

class GpsFix {
  final double lat;
  final double lng;
  final double heading;
  final double speedKmh;
  final double accuracyM;

  const GpsFix({
    required this.lat,
    required this.lng,
    this.heading = 0,
    this.speedKmh = 0,
    this.accuracyM = 10,
  });

  bool get isValidCoordinate =>
      lat >= -90 &&
      lat <= 90 &&
      lng >= -180 &&
      lng <= 180 &&
      !(lat.abs() < 0.001 && lng.abs() < 0.001);

  LatLngCoord toCoord() => LatLngCoord(lat: lat, lng: lng);
}

enum GpsFixStatus {
  ok,
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
  pluginUnavailable,
  timeout,
}

class GpsFixResult {
  final GpsFix? fix;
  final GpsFixStatus status;
  final String? errorMessage;

  const GpsFixResult({this.fix, required this.status, this.errorMessage});

  bool get isOk =>
      fix != null && fix!.isValidCoordinate && status == GpsFixStatus.ok;
}

class LocationService {
  StreamSubscription<Position>? _sub;
  StreamSubscription<Position>? _sharedSub;
  StreamController<GpsFix>? _broadcastCtrl;
  int _activeListeners = 0;
  GpsFix? _lastValidFix;
  DateTime? _lastValidFixAt;

  GpsFix? get lastValidFix => _lastValidFix;

  bool get _isDesktopHost =>
      !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  bool get _isFlutterTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  /// Opens a shared broadcast live GPS subscription that never cancels other
  /// active screens (Home, Ride Booking, Driver Dashboard) listening concurrently.
  Future<StreamSubscription<GpsFix>?> subscribeLiveFixes({
    required void Function(GpsFix fix) onFix,
    int distanceFilterMeters = 25,
    void Function(GpsFixStatus status)? onStatusIssue,
  }) async {
    if (_isFlutterTest) return null;
    final res = await getCurrentFixDetailed();
    if (!res.isOk) {
      onStatusIssue?.call(res.status);
      if (res.status == GpsFixStatus.serviceDisabled ||
          res.status == GpsFixStatus.permissionDenied ||
          res.status == GpsFixStatus.permissionDeniedForever ||
          res.status == GpsFixStatus.pluginUnavailable) {
        return null;
      }
    } else if (res.fix != null) {
      onFix(res.fix!);
    }

    _broadcastCtrl ??= StreamController<GpsFix>.broadcast();
    _activeListeners++;
    if (_sharedSub == null) {
      try {
        _sharedSub = Geolocator.getPositionStream(
          locationSettings: LocationSettings(
            accuracy: _isDesktopHost
                ? LocationAccuracy.medium
                : LocationAccuracy.high,
            distanceFilter: distanceFilterMeters,
          ),
        ).listen((pos) {
          final fix = GpsFix(
            lat: pos.latitude,
            lng: pos.longitude,
            heading: pos.heading.isNaN ? 0 : pos.heading,
            speedKmh: pos.speed.isNaN ? 0 : (pos.speed * 3.6).clamp(0, 180),
            accuracyM: pos.accuracy.isNaN ? 20 : pos.accuracy,
          );
          if (!fix.isValidCoordinate) return;
          if (fix.accuracyM <= 2500) {
            _lastValidFix = fix;
            _lastValidFixAt = DateTime.now();
          }
          _broadcastCtrl?.add(fix);
        }, onError: (_) {});
      } catch (_) {}
    }

    late final StreamSubscription<GpsFix> clientSub;
    clientSub = _broadcastCtrl!.stream.listen(onFix);
    return _ManagedFixSubscription(clientSub, () async {
      await clientSub.cancel();
      _activeListeners = (_activeListeners - 1).clamp(0, 1000);
      if (_activeListeners == 0) {
        await _sharedSub?.cancel();
        _sharedSub = null;
      }
    });
  }

  Future<bool> openLocationSettings() async {
    try {
      return await Geolocator.openLocationSettings();
    } catch (_) {
      return false;
    }
  }

  Future<bool> openAppSettings() async {
    try {
      return await Geolocator.openAppSettings();
    } catch (_) {
      return false;
    }
  }

  Future<bool> ensurePermission() async {
    if (_isFlutterTest) return false;
    try {
      try {
        final enabled = await Geolocator.isLocationServiceEnabled().timeout(
          const Duration(seconds: 3),
        );
        if (!enabled) return false;
      } on MissingPluginException {
        return false;
      } on UnimplementedError {
        // Proceed to permission check on platforms where service check is omitted
      }

      var permission = await Geolocator.checkPermission().timeout(
        const Duration(seconds: 3),
      );
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission().timeout(
          const Duration(seconds: 5),
        );
      }
      return permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse ||
          (_isDesktopHost &&
              permission == LocationPermission.unableToDetermine);
    } catch (_) {
      return false;
    }
  }

  /// Returns a usable fix without waiting for a fresh satellite lock whenever a
  /// recent one is already known (shared cache, then the OS last-known
  /// position). Use this on latency-sensitive paths such as going online; the
  /// live stream or a background refresh corrects the position right after.
  /// Falls back to [getCurrentFixDetailed] when service/permission checks fail
  /// or nothing recent exists, so error reporting is unchanged.
  Future<GpsFixResult> getFastFix({
    Duration maxCachedAge = const Duration(minutes: 3),
    Duration maxLastKnownAge = const Duration(minutes: 10),
  }) async {
    if (_isFlutterTest) return getCurrentFixDetailed();
    try {
      final results = await Future.wait<Object?>([
        Geolocator.isLocationServiceEnabled(),
        Geolocator.checkPermission(),
      ]).timeout(const Duration(seconds: 2));
      final enabled = results[0] as bool;
      final permission = results[1] as LocationPermission;
      final granted = permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse;
      if (enabled && granted) {
        final cached = _lastValidFix;
        final cachedAt = _lastValidFixAt;
        if (cached != null &&
            cachedAt != null &&
            DateTime.now().difference(cachedAt) <= maxCachedAge) {
          return GpsFixResult(fix: cached, status: GpsFixStatus.ok);
        }
        final lastKnown = await Geolocator.getLastKnownPosition().timeout(
          const Duration(seconds: 2),
        );
        if (lastKnown != null &&
            DateTime.now().toUtc().difference(lastKnown.timestamp.toUtc()) <=
                maxLastKnownAge &&
            (lastKnown.accuracy.isNaN || lastKnown.accuracy <= 2500)) {
          final fix = GpsFix(
            lat: lastKnown.latitude,
            lng: lastKnown.longitude,
            heading: lastKnown.heading.isNaN ? 0 : lastKnown.heading,
            speedKmh: lastKnown.speed.isNaN
                ? 0
                : (lastKnown.speed * 3.6).clamp(0, 180),
            accuracyM: lastKnown.accuracy.isNaN ? 20 : lastKnown.accuracy,
          );
          if (fix.isValidCoordinate) {
            _lastValidFix = fix;
            _lastValidFixAt = DateTime.now();
            return GpsFixResult(fix: fix, status: GpsFixStatus.ok);
          }
        }
      }
    } catch (_) {
      // Any plugin/timeout problem: use the full lookup below.
    }
    return getCurrentFixDetailed();
  }

  // Desktop computers usually have no GPS and GeoClue/Windows/macOS can take
  // seconds to give up. Remember a recent failure so every screen does not
  // show a "Detecting GPS..." spinner again and again.
  GpsFixResult? _desktopFailure;
  DateTime? _desktopFailureAt;
  static const Duration _desktopFailureMemory = Duration(seconds: 45);

  GpsFixResult _desktopUnavailable() {
    const res = GpsFixResult(
      status: GpsFixStatus.pluginUnavailable,
      errorMessage:
          'Location is not available on this computer. Please choose your location manually.',
    );
    _desktopFailure = res;
    _desktopFailureAt = DateTime.now();
    return res;
  }

  Future<GpsFixResult> getCurrentFixDetailed() async {
    if (_isFlutterTest) {
      return const GpsFixResult(
        status: GpsFixStatus.pluginUnavailable,
        errorMessage: 'Location is unavailable right now.',
      );
    }
    if (_isDesktopHost &&
        _desktopFailure != null &&
        _desktopFailureAt != null &&
        DateTime.now().difference(_desktopFailureAt!) < _desktopFailureMemory) {
      return _desktopFailure!;
    }
    try {
      bool? serviceEnabled;
      try {
        serviceEnabled = await Geolocator.isLocationServiceEnabled().timeout(
          Duration(seconds: _isDesktopHost ? 2 : 3),
        );
      } on MissingPluginException {
        return const GpsFixResult(
          status: GpsFixStatus.pluginUnavailable,
          errorMessage: 'Location services are not available on this device. Please choose your location manually.',
        );
      } on UnimplementedError {
        serviceEnabled = true;
      }

      if (serviceEnabled == false) {
        return const GpsFixResult(
          status: GpsFixStatus.serviceDisabled,
          errorMessage: 'Location services are turned off. Please turn on GPS to continue.',
        );
      }

      try {
        var permission = await Geolocator.checkPermission().timeout(
          const Duration(seconds: 3),
        );
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission().timeout(
            const Duration(seconds: 5),
          );
        }
        if (permission == LocationPermission.deniedForever) {
          return const GpsFixResult(
            status: GpsFixStatus.permissionDeniedForever,
            errorMessage: 'Location access is turned off for this app. Allow it in App Settings to continue.',
          );
        }
        final bool permissionGranted =
            permission == LocationPermission.always ||
            permission == LocationPermission.whileInUse ||
            (_isDesktopHost &&
                permission == LocationPermission.unableToDetermine);
        if (!permissionGranted) {
          return const GpsFixResult(
            status: GpsFixStatus.permissionDenied,
            errorMessage:
                'Location permission is required to continue.',
          );
        }
      } on MissingPluginException {
        return const GpsFixResult(
          status: GpsFixStatus.pluginUnavailable,
          errorMessage: 'Location services are not available on this device. Please choose your location manually.',
        );
      } on UnimplementedError {
        // Proceed to getCurrentPosition on platforms without runtime permission API
      }

      Position? pos;
      try {
        final lookupTimeout = Duration(seconds: _isDesktopHost ? 3 : 10);
        pos = await Geolocator.getCurrentPosition(
          locationSettings: LocationSettings(
            accuracy: _isDesktopHost
                ? LocationAccuracy.medium
                : LocationAccuracy.high,
            timeLimit: lookupTimeout,
          ),
        ).timeout(lookupTimeout);
      } on MissingPluginException {
        return const GpsFixResult(
          status: GpsFixStatus.pluginUnavailable,
          errorMessage: 'Location services are not available on this device. Please choose your location manually.',
        );
      } catch (_) {
        // Fallback to fused network/Wi-Fi medium accuracy if indoor GPS timed out
        if (!_isDesktopHost) {
          try {
            pos = await Geolocator.getCurrentPosition(
              locationSettings: const LocationSettings(
                accuracy: LocationAccuracy.medium,
                timeLimit: Duration(seconds: 6),
              ),
            ).timeout(const Duration(seconds: 6));
          } catch (_) {
            pos = null;
          }
        }
        if (pos == null && !_isDesktopHost) {
          try {
            final lastKnown = await Geolocator.getLastKnownPosition()
                .timeout(const Duration(seconds: 3));
            if (lastKnown != null) {
              final age = DateTime.now()
                  .toUtc()
                  .difference(lastKnown.timestamp.toUtc());
              if (age <= const Duration(minutes: 30) &&
                  (lastKnown.accuracy.isNaN || lastKnown.accuracy <= 2500)) {
                pos = lastKnown;
              }
            }
          } catch (_) {
            pos = null;
          }
        }
      }

      if (pos == null) {
        if (_lastValidFix != null &&
            _lastValidFixAt != null &&
            DateTime.now().difference(_lastValidFixAt!) <=
                const Duration(minutes: 2)) {
          return GpsFixResult(fix: _lastValidFix, status: GpsFixStatus.ok);
        }
        if (_isDesktopHost) return _desktopUnavailable();
        return const GpsFixResult(
          status: GpsFixStatus.timeout,
          errorMessage:
              'We could not get your location yet. Move to an open area and try again.',
        );
      }

      final fix = GpsFix(
        lat: pos.latitude,
        lng: pos.longitude,
        heading: pos.heading.isNaN ? 0 : pos.heading,
        speedKmh: pos.speed.isNaN ? 0 : (pos.speed * 3.6).clamp(0, 180),
        accuracyM: pos.accuracy.isNaN ? 10 : pos.accuracy,
      );

      if (!fix.isValidCoordinate) {
        return const GpsFixResult(
          status: GpsFixStatus.timeout,
          errorMessage: 'We could not read your location. Please try again.',
        );
      }

      if (fix.accuracyM <= 2500) {
        _lastValidFix = fix;
        _lastValidFixAt = DateTime.now();
      }
      _desktopFailure = null;
      return GpsFixResult(fix: fix, status: GpsFixStatus.ok);
    } catch (e) {
      if (_isDesktopHost) return _desktopUnavailable();
      return GpsFixResult(
        status: GpsFixStatus.timeout,
        errorMessage: 'We could not get your location. Please try again.',
      );
    }
  }

  Future<GpsFix?> getCurrentFix() async {
    final res = await getCurrentFixDetailed();
    return res.fix;
  }

  Future<void> startLiveStream({
    required void Function(GpsFix fix) onFix,
    int distanceFilterMeters = 8,
    bool permissionAlreadyVerified = false,
  }) async {
    await stopLiveStream();
    if (!permissionAlreadyVerified) {
      final ok = await ensurePermission();
      if (!ok) return;
    }

    try {
      _sub =
          Geolocator.getPositionStream(
            locationSettings: LocationSettings(
              accuracy: LocationAccuracy.bestForNavigation,
              distanceFilter: distanceFilterMeters,
            ),
          ).listen((pos) {
            final fix = GpsFix(
              lat: pos.latitude,
              lng: pos.longitude,
              heading: pos.heading.isNaN ? 0 : pos.heading,
              speedKmh: pos.speed.isNaN ? 0 : (pos.speed * 3.6).clamp(0, 180),
              accuracyM: pos.accuracy,
            );
            if (fix.isValidCoordinate && fix.accuracyM <= 2500) {
              _lastValidFix = fix;
              _lastValidFixAt = DateTime.now();
            }
            onFix(fix);
          }, onError: (_) {});
    } catch (_) {}
  }

  Future<void> stopLiveStream() async {
    await _sub?.cancel();
    _sub = null;
  }
}

class _ManagedFixSubscription implements StreamSubscription<GpsFix> {
  final StreamSubscription<GpsFix> _inner;
  final Future<void> Function() _onCancel;

  _ManagedFixSubscription(this._inner, this._onCancel);

  @override
  Future<void> cancel() => _onCancel();

  @override
  Future<E> asFuture<E>([E? futureValue]) => _inner.asFuture(futureValue);

  @override
  bool get isPaused => _inner.isPaused;

  @override
  void onData(void Function(GpsFix data)? handleData) =>
      _inner.onData(handleData);

  @override
  void onDone(void Function()? handleDone) => _inner.onDone(handleDone);

  @override
  void onError(Function? handleError) => _inner.onError(handleError);

  @override
  void pause([Future<void>? resumeSignal]) => _inner.pause(resumeSignal);

  @override
  void resume() => _inner.resume();
}
