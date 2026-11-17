import 'dart:async';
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

enum GpsFixStatus { ok, serviceDisabled, permissionDenied, permissionDeniedForever, timeout }

class GpsFixResult {
  final GpsFix? fix;
  final GpsFixStatus status;
  final String? errorMessage;

  const GpsFixResult({
    this.fix,
    required this.status,
    this.errorMessage,
  });

  bool get isOk => fix != null && fix!.isValidCoordinate && status == GpsFixStatus.ok;
}

class LocationService {
  StreamSubscription<Position>? _sub;

  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();

  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  Future<bool> ensurePermission() async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return false;

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      return permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse;
    } catch (_) {
      return false;
    }
  }

  Future<GpsFixResult> getCurrentFixDetailed() async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        return const GpsFixResult(
          status: GpsFixStatus.serviceDisabled,
          errorMessage: 'Device GPS / Location Services are turned off. Please enable GPS to continue.',
        );
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        return const GpsFixResult(
          status: GpsFixStatus.permissionDeniedForever,
          errorMessage: 'Location permission is permanently denied. Open App Settings to allow GPS.',
        );
      }
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return const GpsFixResult(
          status: GpsFixStatus.permissionDenied,
          errorMessage: 'Location permission is required for live GPS dispatch.',
        );
      }

      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 12),
          ),
        );
      } catch (_) {
        pos = await Geolocator.getLastKnownPosition();
      }

      if (pos == null) {
        return const GpsFixResult(
          status: GpsFixStatus.timeout,
          errorMessage: 'Unable to acquire a GPS lock yet. Move outdoors or retry GPS.',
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

      return GpsFixResult(fix: fix, status: GpsFixStatus.ok);
    } catch (e) {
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

    _sub = Geolocator.getPositionStream(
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
    });
  }

  Future<void> stopLiveStream() async {
    await _sub?.cancel();
    _sub = null;
  }
}
