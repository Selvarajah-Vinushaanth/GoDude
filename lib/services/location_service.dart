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

  LatLngCoord toCoord() => LatLngCoord(lat: lat, lng: lng);
}

class LocationService {
  StreamSubscription<Position>? _sub;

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

  Future<GpsFix?> getCurrentFix() async {
    try {
      final ok = await ensurePermission();
      if (!ok) return null;
      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 12),
          ),
        );
      } catch (_) {
        // Fallback to cached OS/fused GPS fix if indoor satellite lock times out.
        pos = await Geolocator.getLastKnownPosition();
      }
      if (pos == null) return null;
      return GpsFix(
        lat: pos.latitude,
        lng: pos.longitude,
        heading: pos.heading.isNaN ? 0 : pos.heading,
        speedKmh: pos.speed.isNaN ? 0 : (pos.speed * 3.6).clamp(0, 180),
        accuracyM: pos.accuracy,
      );
    } catch (_) {
      return null;
    }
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
