import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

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

  Future<GpsFix?> _desktopHostGeoFallback() async {
    if (!_isDesktopHost || _isFlutterTest) return null;
    try {
      final resp = await http
          .get(Uri.parse('https://ipwho.is/'))
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final success = data['success'] == true;
        final lat = (data['latitude'] as num?)?.toDouble();
        final lng = (data['longitude'] as num?)?.toDouble();
        if (success && lat != null && lng != null) {
          // GeoIP lookup has ~15 km city accuracy; never treat it as high-precision GPS.
          final fix = GpsFix(lat: lat, lng: lng, accuracyM: 15000);
          if (fix.isValidCoordinate) return fix;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<GpsFixResult> getCurrentFixDetailed() async {
    if (_isFlutterTest) {
      return const GpsFixResult(
        status: GpsFixStatus.pluginUnavailable,
        errorMessage: 'GPS unavailable in test environment.',
      );
    }
    try {
      bool? serviceEnabled;
      try {
        serviceEnabled = await Geolocator.isLocationServiceEnabled().timeout(
          const Duration(seconds: 3),
        );
      } on MissingPluginException {
        final hostFix = await _desktopHostGeoFallback();
        if (hostFix != null) {
          return GpsFixResult(fix: hostFix, status: GpsFixStatus.ok);
        }
        return const GpsFixResult(
          status: GpsFixStatus.pluginUnavailable,
          errorMessage: 'Native GPS plugin is not loaded in this desktop build. Run a full app restart (stop and run `flutter run`), or install the Android Partner APK on your phone.',
        );
      } on UnimplementedError {
        serviceEnabled = true;
      }

      if (serviceEnabled == false) {
        return const GpsFixResult(
          status: GpsFixStatus.serviceDisabled,
          errorMessage: 'Device GPS / Location Services are turned off. Please enable GPS to continue.',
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
            errorMessage: 'Location permission is permanently denied. Open App Settings to allow GPS.',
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
                'Location permission is required for live GPS dispatch.',
          );
        }
      } on MissingPluginException {
        final hostFix = await _desktopHostGeoFallback();
        if (hostFix != null) {
          return GpsFixResult(fix: hostFix, status: GpsFixStatus.ok);
        }
        return const GpsFixResult(
          status: GpsFixStatus.pluginUnavailable,
          errorMessage: 'Native GPS plugin is not loaded in this desktop build. Stop and rebuild with `flutter run`, or test on the Android Partner APK.',
        );
      } on UnimplementedError {
        // Proceed to getCurrentPosition on platforms without runtime permission API
      }

      Position? pos;
      try {
        final lookupTimeout = Duration(seconds: _isDesktopHost ? 4 : 10);
        pos = await Geolocator.getCurrentPosition(
          locationSettings: LocationSettings(
            accuracy: _isDesktopHost
                ? LocationAccuracy.medium
                : LocationAccuracy.high,
            timeLimit: lookupTimeout,
          ),
        ).timeout(lookupTimeout);
      } on MissingPluginException {
        final hostFix = await _desktopHostGeoFallback();
        if (hostFix != null) {
          return GpsFixResult(fix: hostFix, status: GpsFixStatus.ok);
        }
        return const GpsFixResult(
          status: GpsFixStatus.pluginUnavailable,
          errorMessage: 'Native GPS plugin is unavailable on this desktop session. Rebuild cleanly (`flutter clean && flutter run`) or use the Android Partner APK.',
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
        if (pos == null) {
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
        final hostFix = await _desktopHostGeoFallback();
        if (hostFix != null) {
          return GpsFixResult(fix: hostFix, status: GpsFixStatus.ok);
        }
        return const GpsFixResult(
          status: GpsFixStatus.timeout,
          errorMessage:
              'Unable to acquire a GPS lock yet. Move outdoors or retry GPS.',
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
          errorMessage: 'Received invalid (0,0) GPS reading. Please retry.',
        );
      }

      if (fix.accuracyM <= 2500) {
        _lastValidFix = fix;
        _lastValidFixAt = DateTime.now();
      }
      return GpsFixResult(fix: fix, status: GpsFixStatus.ok);
    } catch (e) {
      if (_isDesktopHost) {
        final hostFix = await _desktopHostGeoFallback();
        if (hostFix != null) {
          return GpsFixResult(fix: hostFix, status: GpsFixStatus.ok);
        }
        return const GpsFixResult(
          status: GpsFixStatus.pluginUnavailable,
          errorMessage: 'Desktop GPS service is unavailable. Rebuild cleanly with `flutter clean && flutter run` or install the Android Partner APK.',
        );
      }
      return GpsFixResult(
        status: GpsFixStatus.timeout,
        errorMessage: 'GPS lookup failed: $e',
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
  }) async {
    await stopLiveStream();
    final ok = await ensurePermission();
    if (!ok) return;

    try {
      _sub =
          Geolocator.getPositionStream(
            locationSettings: LocationSettings(
              accuracy: LocationAccuracy.bestForNavigation,
              distanceFilter: distanceFilterMeters,
            ),
          ).listen((pos) {
            onFix(
              GpsFix(
                lat: pos.latitude,
                lng: pos.longitude,
                heading: pos.heading.isNaN ? 0 : pos.heading,
                speedKmh: pos.speed.isNaN ? 0 : (pos.speed * 3.6).clamp(0, 180),
                accuracyM: pos.accuracy,
              ),
            );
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
