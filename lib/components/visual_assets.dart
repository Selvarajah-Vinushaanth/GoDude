import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' as ll;
import '../services/app_config.dart';
import '../types/godude.dart';
import '../theme/app_theme.dart';

class GoDudeBrandLogo extends StatelessWidget {
  final String size; // 'sm' | 'md' | 'lg'
  final bool isDarkBackground;

  const GoDudeBrandLogo({
    super.key,
    this.size = 'md',
    this.isDarkBackground = true,
  });

  @override
  Widget build(BuildContext context) {
    final fontSize = size == 'lg'
        ? 30.0
        : size == 'sm'
            ? 18.0
            : 24.0;

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          'GO',
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.5,
            color: AppTheme.skyBlue,
            shadows: [
              Shadow(
                color: AppTheme.skyBlue.withValues(alpha: 0.45),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ],
          ),
        ),
        const SizedBox(width: 4),
        Text(
          'dUDe',
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.5,
            color: isDarkBackground ? Colors.white : AppTheme.darkNavy,
            shadows: isDarkBackground
                ? [
                    Shadow(
                      color: Colors.white.withValues(alpha: 0.25),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
        ),
      ],
    );
  }
}

class FoodIllustrationConfig {
  final List<Color> bgGradient;
  final Color plateColor;
  final Color accent1;
  final Color accent2;
  final String label;

  const FoodIllustrationConfig({
    required this.bgGradient,
    required this.plateColor,
    required this.accent1,
    required this.accent2,
    required this.label,
  });
}

class FoodIllustration extends StatelessWidget {
  final String type;
  final double? width;
  final double? height;

  const FoodIllustration({
    super.key,
    required this.type,
    this.width,
    this.height,
  });

  static final Map<String, FoodIllustrationConfig> _configs = {
    'kottu': const FoodIllustrationConfig(
      bgGradient: [Color(0xFF78350F), Color(0xFF9A3412), Color(0xFF1C1917)],
      plateColor: Color(0xFFFEF3C7),
      accent1: Color(0xFFEA580C),
      accent2: Color(0xFF16A34A),
      label: 'Griddle Chicken Kottu',
    ),
    'cheese_kottu': const FoodIllustrationConfig(
      bgGradient: [Color(0xFFB45309), Color(0xFFCA8A04), Color(0xFF7C2D12)],
      plateColor: Color(0xFFFFFBEB),
      accent1: Color(0xFFFACC15),
      accent2: Color(0xFFDC2626),
      label: 'Creamy Cheese Kottu',
    ),
    'biriyani': const FoodIllustrationConfig(
      bgGradient: [Color(0xFF7C2D12), Color(0xFF92400E), Color(0xFF450A0A)],
      plateColor: Color(0xFFFDE68A),
      accent1: Color(0xFFF59E0B),
      accent2: Color(0xFFB91C1C),
      label: 'Saffron Dhum Biriyani',
    ),
    'fried_rice': const FoodIllustrationConfig(
      bgGradient: [Color(0xFF064E3B), Color(0xFF115E59), Color(0xFF0F172A)],
      plateColor: Color(0xFFECFDF5),
      accent1: Color(0xFFEF4444),
      accent2: Color(0xFF10B981),
      label: 'Wok Devilled Fried Rice',
    ),
    'burger': const FoodIllustrationConfig(
      bgGradient: [Color(0xFF1C1917), Color(0xFF451A03), Color(0xFF7C2D12)],
      plateColor: Color(0xFFFED7AA),
      accent1: Color(0xFFF97316),
      accent2: Color(0xFFEAB308),
      label: 'Charcoal Smash Burger',
    ),
    'lamprais': const FoodIllustrationConfig(
      bgGradient: [Color(0xFF14532D), Color(0xFF065F46), Color(0xFF1C1917)],
      plateColor: Color(0xFFBBF7D0),
      accent1: Color(0xFF15803D),
      accent2: Color(0xFFB45309),
      label: 'Banana Leaf Lamprais',
    ),
    'hoppers': const FoodIllustrationConfig(
      bgGradient: [Color(0xFF9A3412), Color(0xFF7C2D12), Color(0xFF1C1917)],
      plateColor: Color(0xFFFFF7ED),
      accent1: Color(0xFFFBBF24),
      accent2: Color(0xFFDC2626),
      label: 'Crisp Egg Hoppers',
    ),
    'isso_wade': const FoodIllustrationConfig(
      bgGradient: [Color(0xFF7F1D1D), Color(0xFF9A3412), Color(0xFF451A03)],
      plateColor: Color(0xFFFFEDD5),
      accent1: Color(0xFFEF4444),
      accent2: Color(0xFFF97316),
      label: 'Galle Face Prawn Wade',
    ),
    'wattalappan': const FoodIllustrationConfig(
      bgGradient: [Color(0xFF451A03), Color(0xFF713F12), Color(0xFF1C1917)],
      plateColor: Color(0xFFFEF08A),
      accent1: Color(0xFFA16207),
      accent2: Color(0xFFD97706),
      label: 'Jaggery Wattalappan',
    ),
    'faluda': const FoodIllustrationConfig(
      bgGradient: [Color(0xFF831843), Color(0xFF9D174D), Color(0xFF1E1B4B)],
      plateColor: Color(0xFFFCE7F3),
      accent1: Color(0xFFEC4899),
      accent2: Color(0xFFF43F5E),
      label: 'Rose Sherbet Faluda',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final cfg = _configs[type] ?? _configs['kottu']!;

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: cfg.bgGradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: CustomPaint(
        painter: _FoodPainter(cfg: cfg),
      ),
    );
  }
}

class _FoodPainter extends CustomPainter {
  final FoodIllustrationConfig cfg;
  _FoodPainter({required this.cfg});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;

    final steamPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    final pathSteam1 = Path()
      ..moveTo(cx - 15, cy - 20)
      ..quadraticBezierTo(cx - 20, cy - 35, cx - 12, cy - 42);
    canvas.drawPath(pathSteam1, steamPaint);

    final pathSteam2 = Path()
      ..moveTo(cx + 8, cy - 22)
      ..quadraticBezierTo(cx + 15, cy - 36, cx + 5, cy - 44);
    canvas.drawPath(pathSteam2, steamPaint);

    final shadowPaint = Paint()..color = Colors.black.withValues(alpha: 0.35);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, cy + 8),
        width: size.width * 0.72,
        height: size.height * 0.42,
      ),
      shadowPaint,
    );

    final platePaint = Paint()..color = cfg.plateColor;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, cy + 4),
        width: size.width * 0.68,
        height: size.height * 0.38,
      ),
      platePaint,
    );

    final foodMoundPaint = Paint()..color = cfg.accent1;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, cy + 2),
        width: size.width * 0.52,
        height: size.height * 0.28,
      ),
      foodMoundPaint,
    );

    final eggWhitePaint = Paint()..color = Colors.white.withValues(alpha: 0.95);
    canvas.drawCircle(Offset(cx, cy - 2), size.width * 0.12, eggWhitePaint);

    final yolkPaint = Paint()..color = const Color(0xFFF59E0B);
    canvas.drawCircle(Offset(cx, cy - 2), size.width * 0.06, yolkPaint);

    final herbGreen = Paint()..color = const Color(0xFF22C55E);
    final chiliRed = Paint()..color = const Color(0xFFEF4444);
    final goldCorn = Paint()..color = const Color(0xFFFBBF24);

    canvas.drawCircle(Offset(cx - 14, cy + 8), 3, herbGreen);
    canvas.drawCircle(Offset(cx + 16, cy + 6), 3, herbGreen);
    canvas.drawCircle(Offset(cx - 8, cy + 12), 2.5, chiliRed);
    canvas.drawCircle(Offset(cx + 10, cy - 10), 3, goldCorn);
  }

  @override
  bool shouldRepaint(covariant _FoodPainter oldDelegate) => false;
}

class VehicleIllustration extends StatelessWidget {
  final VehicleTypeId type;
  final double width;
  final double height;

  const VehicleIllustration({
    super.key,
    required this.type,
    this.width = 48,
    this.height = 36,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _VehiclePainter(type: type),
      ),
    );
  }
}

class _VehiclePainter extends CustomPainter {
  final VehicleTypeId type;
  _VehiclePainter({required this.type});

  @override
  void paint(Canvas canvas, Size size) {
    final scaleX = size.width / 64.0;
    final scaleY = size.height / 44.0;
    canvas.scale(scaleX, scaleY);

    if (type == VehicleTypeId.bike) {
      final wheelPaint = Paint()
        ..color = const Color(0xFF1E293B)
        ..style = PaintingStyle.fill;
      final rimPaint = Paint()
        ..color = const Color(0xFF0284C7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5;

      canvas.drawCircle(const Offset(15, 33), 7, wheelPaint);
      canvas.drawCircle(const Offset(15, 33), 7, rimPaint);
      canvas.drawCircle(const Offset(49, 33), 7, wheelPaint);
      canvas.drawCircle(const Offset(49, 33), 7, rimPaint);

      final bodyPaint = Paint()..color = const Color(0xFF0EA5E9);
      final bodyPath = Path()
        ..moveTo(15, 33)
        ..lineTo(26, 20)
        ..lineTo(38, 20)
        ..lineTo(45, 31)
        ..lineTo(24, 31)
        ..close();
      canvas.drawPath(bodyPath, bodyPaint);

      final barPaint = Paint()
        ..color = const Color(0xFF0284C7)
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final barPath = Path()
        ..moveTo(40, 12)
        ..lineTo(46, 12)
        ..lineTo(49, 33);
      canvas.drawPath(barPath, barPaint);

      final seatPaint = Paint()..color = const Color(0xFF0F172A);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(20, 16, 14, 5),
          const Radius.circular(2.5),
        ),
        seatPaint,
      );
    } else if (type == VehicleTypeId.tuktuk) {
      final wheelPaint = Paint()..color = const Color(0xFF1E293B);
      final rimPaint = Paint()
        ..color = const Color(0xFFF59E0B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5;

      canvas.drawCircle(const Offset(15, 34), 6.5, wheelPaint);
      canvas.drawCircle(const Offset(15, 34), 6.5, rimPaint);
      canvas.drawCircle(const Offset(49, 34), 6.5, wheelPaint);
      canvas.drawCircle(const Offset(49, 34), 6.5, rimPaint);

      final canopyPaint = Paint()..color = const Color(0xFFEAB308);
      final canopyPath = Path()
        ..moveTo(12, 12)
        ..quadraticBezierTo(32, 6, 48, 13)
        ..lineTo(52, 24)
        ..lineTo(12, 24)
        ..close();
      canvas.drawPath(canopyPath, canopyPaint);

      final bodyPaint = Paint()..color = const Color(0xFF16A34A);
      final bodyPath = Path()
        ..moveTo(10, 22)
        ..lineTo(53, 22)
        ..lineTo(55, 32)
        ..lineTo(10, 32)
        ..close();
      canvas.drawPath(bodyPath, bodyPaint);

      final windPaint = Paint()
        ..color = const Color(0xFFBAE6FD).withValues(alpha: 0.9);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(33, 14, 12, 8),
          const Radius.circular(2),
        ),
        windPaint,
      );
    } else {
      final bodyPaint = Paint()..color = const Color(0xFF2563EB);
      final bodyPath = Path()
        ..moveTo(8, 26)
        ..lineTo(16, 14)
        ..lineTo(44, 14)
        ..lineTo(54, 25)
        ..lineTo(58, 26)
        ..lineTo(58, 34)
        ..lineTo(6, 34)
        ..close();
      canvas.drawPath(bodyPath, bodyPaint);

      final glassPaint = Paint()..color = const Color(0xFFBAE6FD);
      final glassPath1 = Path()
        ..moveTo(18, 16)
        ..lineTo(30, 16)
        ..lineTo(30, 24)
        ..lineTo(14, 24)
        ..close();
      canvas.drawPath(glassPath1, glassPaint);

      final glassPath2 = Path()
        ..moveTo(33, 16)
        ..lineTo(43, 16)
        ..lineTo(49, 24)
        ..lineTo(33, 24)
        ..close();
      canvas.drawPath(glassPath2, glassPaint);

      final wheelPaint = Paint()..color = const Color(0xFF0F172A);
      final rimPaint = Paint()
        ..color = const Color(0xFF93C5FD)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5;

      canvas.drawCircle(const Offset(17, 34), 6.5, wheelPaint);
      canvas.drawCircle(const Offset(17, 34), 6.5, rimPaint);
      canvas.drawCircle(const Offset(47, 34), 6.5, wheelPaint);
      canvas.drawCircle(const Offset(47, 34), 6.5, rimPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _VehiclePainter oldDelegate) =>
      oldDelegate.type != type;
}

class LiveRouteMap extends StatefulWidget {
  final SriLankaLocation origin;
  final SriLankaLocation? destination;
  final VehicleTypeId vehicleType;
  final double distanceKm;
  final int etaMins;
  final bool isFlexibleMode;
  final bool isTripActive;
  final double progressPercent;
  final List<LatLngCoord> routePolyline;
  final List<NearbyDriver> nearbyDrivers;
  final LatLngCoord? liveDriverPosition;
  final void Function(LatLngCoord coord)? onTapMap;
  final double height;
  final bool? forceVectorFallback;

  const LiveRouteMap({
    super.key,
    required this.origin,
    this.destination,
    required this.vehicleType,
    required this.distanceKm,
    required this.etaMins,
    this.isFlexibleMode = false,
    this.isTripActive = false,
    this.progressPercent = 45.0,
    this.routePolyline = const [],
    this.nearbyDrivers = const [],
    this.liveDriverPosition,
    this.onTapMap,
    this.height = 220,
    this.forceVectorFallback,
  });

  @override
  State<LiveRouteMap> createState() => _LiveRouteMapState();
}

class _LiveRouteMapState extends State<LiveRouteMap> {
  static final Map<String, List<ll.LatLng>> _osrmRoadCache = {};

  List<ll.LatLng>? _fetchedMainRoad;
  List<ll.LatLng>? _fetchedDriverRoad;

  bool get _isAutomatedTest {
    if (widget.forceVectorFallback != null) return widget.forceVectorFallback!;
    return WidgetsBinding.instance.runtimeType
        .toString()
        .contains('AutomatedTest');
  }

  @override
  void initState() {
    super.initState();
    _syncLiveRoadGeometry();
  }

  @override
  void didUpdateWidget(covariant LiveRouteMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.origin.lat != widget.origin.lat ||
        oldWidget.origin.lng != widget.origin.lng ||
        oldWidget.destination?.lat != widget.destination?.lat ||
        oldWidget.destination?.lng != widget.destination?.lng ||
        oldWidget.routePolyline.length != widget.routePolyline.length ||
        oldWidget.liveDriverPosition?.lat != widget.liveDriverPosition?.lat ||
        oldWidget.liveDriverPosition?.lng != widget.liveDriverPosition?.lng) {
      _syncLiveRoadGeometry();
    }
  }

  static String _pairKey(double lat1, double lng1, double lat2, double lng2) =>
      '${lat1.toStringAsFixed(4)},${lng1.toStringAsFixed(4)}->'
      '${lat2.toStringAsFixed(4)},${lng2.toStringAsFixed(4)}';

  Future<List<ll.LatLng>?> _fetchOsrmPolyline(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) async {
    final key = _pairKey(lat1, lng1, lat2, lng2);
    if (_osrmRoadCache.containsKey(key)) {
      return _osrmRoadCache[key];
    }

    final urls = [
      'https://router.project-osrm.org/route/v1/driving/$lng1,$lat1;$lng2,$lat2?overview=full&geometries=geojson',
      'https://routing.openstreetmap.de/routed-car/route/v1/driving/$lng1,$lat1;$lng2,$lat2?overview=full&geometries=geojson',
    ];

    for (final url in urls) {
      try {
        final resp = await http
            .get(
              Uri.parse(url),
              headers: const {'User-Agent': 'GoDude-SriLanka-App/1.0'},
            )
            .timeout(const Duration(seconds: 4));
        if (resp.statusCode == 200) {
          final json = jsonDecode(resp.body) as Map<String, dynamic>;
          final routes = json['routes'] as List<dynamic>?;
          if (json['code'] == 'Ok' && routes != null && routes.isNotEmpty) {
            final geom = (routes.first as Map<String, dynamic>)['geometry']
                as Map<String, dynamic>?;
            final coords = geom?['coordinates'] as List<dynamic>?;
            if (coords != null && coords.length >= 2) {
              final pts = coords.map((c) {
                final pair = c as List<dynamic>;
                return ll.LatLng(
                  (pair[1] as num).toDouble(),
                  (pair[0] as num).toDouble(),
                );
              }).toList();
              _osrmRoadCache[key] = pts;
              return pts;
            }
          }
        }
      } catch (_) {}
    }
    return null;
  }

  void _syncLiveRoadGeometry() {
    if (_isAutomatedTest) return;

    final dest = widget.destination;
    if (widget.routePolyline.length < 4 &&
        dest != null &&
        !widget.isFlexibleMode) {
      final key = _pairKey(
        widget.origin.lat,
        widget.origin.lng,
        dest.lat,
        dest.lng,
      );
      if (_osrmRoadCache.containsKey(key)) {
        _fetchedMainRoad = _osrmRoadCache[key];
      } else {
        _fetchOsrmPolyline(
          widget.origin.lat,
          widget.origin.lng,
          dest.lat,
          dest.lng,
        ).then((pts) {
          if (pts != null && mounted) {
            setState(() => _fetchedMainRoad = pts);
          }
        });
      }
    } else {
      _fetchedMainRoad = null;
    }

    final drv = widget.liveDriverPosition;
    if (drv != null) {
      final targetLat =
          widget.isTripActive && dest != null ? dest.lat : widget.origin.lat;
      final targetLng =
          widget.isTripActive && dest != null ? dest.lng : widget.origin.lng;
      final dKey = _pairKey(drv.lat, drv.lng, targetLat, targetLng);
      if (_osrmRoadCache.containsKey(dKey)) {
        _fetchedDriverRoad = _osrmRoadCache[dKey];
      } else {
        _fetchOsrmPolyline(drv.lat, drv.lng, targetLat, targetLng).then((pts) {
          if (pts != null && mounted) {
            setState(() => _fetchedDriverRoad = pts);
          }
        });
      }
    } else {
      _fetchedDriverRoad = null;
    }
  }

  static List<ll.LatLng> _buildRoadCorridorFallback(
    ll.LatLng start,
    ll.LatLng end, {
    int segments = 16,
  }) {
    final dLat = end.latitude - start.latitude;
    final dLng = end.longitude - start.longitude;
    final len = math.sqrt(dLat * dLat + dLng * dLng);
    if (len < 1e-5) return [start, end];

    final perpLat = -dLng / len;
    final perpLng = dLat / len;
    final maxOffset = math.min(0.008, len * 0.12);

    final pts = <ll.LatLng>[];
    for (int i = 0; i <= segments; i++) {
      final t = i / segments;
      final wave =
          math.sin(t * math.pi) * 0.65 + math.sin(t * math.pi * 2) * 0.35;
      final offset = (i == 0 || i == segments) ? 0.0 : maxOffset * wave;
      pts.add(
        ll.LatLng(
          start.latitude + dLat * t + perpLat * offset,
          start.longitude + dLng * t + perpLng * offset,
        ),
      );
    }
    return pts;
  }

  @override
  Widget build(BuildContext context) {
    final origin = widget.origin;
    final destination = widget.destination;
    final vehicleType = widget.vehicleType;
    final distanceKm = widget.distanceKm;
    final etaMins = widget.etaMins;
    final isFlexibleMode = widget.isFlexibleMode;
    final isTripActive = widget.isTripActive;
    final progressPercent = widget.progressPercent;
    final routePolyline = widget.routePolyline;
    final nearbyDrivers = widget.nearbyDrivers;
    final liveDriverPosition = widget.liveDriverPosition;
    final onTapMap = widget.onTapMap;
    final height = widget.height;

    final originLatLng = ll.LatLng(origin.lat, origin.lng);
    final destLatLng = destination != null
        ? ll.LatLng(destination.lat, destination.lng)
        : null;

    final polyPoints = routePolyline.length >= 4
        ? routePolyline.map((p) => ll.LatLng(p.lat, p.lng)).toList()
        : (_fetchedMainRoad != null && _fetchedMainRoad!.length >= 2
            ? _fetchedMainRoad!
            : (routePolyline.length >= 2
                ? routePolyline.map((p) => ll.LatLng(p.lat, p.lng)).toList()
                : (destLatLng != null && !isFlexibleMode
                    ? _buildRoadCorridorFallback(originLatLng, destLatLng)
                    : <ll.LatLng>[])));

    final driverLegPoints = (liveDriverPosition != null)
        ? (_fetchedDriverRoad != null && _fetchedDriverRoad!.length >= 2
            ? _fetchedDriverRoad!
            : _buildRoadCorridorFallback(
                ll.LatLng(liveDriverPosition.lat, liveDriverPosition.lng),
                isTripActive && destLatLng != null ? destLatLng : originLatLng,
                segments: 10,
              ))
        : const <ll.LatLng>[];

    final centerLatLng = liveDriverPosition != null
        ? ll.LatLng(liveDriverPosition.lat, liveDriverPosition.lng)
        : (destLatLng != null && !isFlexibleMode
            ? ll.LatLng(
                (originLatLng.latitude + destLatLng.latitude) / 2,
                (originLatLng.longitude + destLatLng.longitude) / 2,
              )
            : originLatLng);

    final hasDistinctBounds = destLatLng != null &&
        !isFlexibleMode &&
        ((originLatLng.latitude - destLatLng.latitude).abs() > 0.0005 ||
            (originLatLng.longitude - destLatLng.longitude).abs() > 0.0005);

    final mapKey = ValueKey(
      '${origin.lat.toStringAsFixed(4)},${origin.lng.toStringAsFixed(4)}-'
      '${destination?.lat.toStringAsFixed(4) ?? "none"},${destination?.lng.toStringAsFixed(4) ?? "none"}-'
      '${polyPoints.length}-${driverLegPoints.length}',
    );

    return Container(
      height: height,
      decoration: BoxDecoration(
        color: AppTheme.softSurface(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.subtleBorder(context)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (_isAutomatedTest)
            Positioned.fill(
              child: CustomPaint(
                painter: _VectorFallbackPainter(
                  isFlexibleMode: isFlexibleMode,
                  isTripActive: isTripActive,
                  progressPercent: progressPercent,
                ),
              ),
            )
          else
            Positioned.fill(
              child: FlutterMap(
                key: mapKey,
                options: MapOptions(
                  initialCenter: centerLatLng,
                  initialZoom: destLatLng != null && !isFlexibleMode ? 13.4 : 14.4,
                  initialCameraFit: hasDistinctBounds
                      ? CameraFit.coordinates(
                          coordinates: [
                            originLatLng,
                            destLatLng,
                            if (liveDriverPosition != null)
                              ll.LatLng(
                                liveDriverPosition.lat,
                                liveDriverPosition.lng,
                              ),
                          ],
                          padding: const EdgeInsets.all(36),
                          maxZoom: 15.5,
                        )
                      : null,
                  onTap: onTapMap == null
                      ? null
                      : (_, point) => onTapMap(
                            LatLngCoord(
                                lat: point.latitude, lng: point.longitude),
                          ),
                ),
                children: [
                  TileLayer(
                    urlTemplate: AppConfig.mapTileUrl,
                    userAgentPackageName: 'lk.godude.app',
                  ),
                  if (polyPoints.length >= 2 || driverLegPoints.length >= 2)
                    PolylineLayer(
                      polylines: [
                        if (polyPoints.length >= 2)
                          Polyline(
                            points: polyPoints,
                            strokeWidth: 7.0,
                            color: AppTheme.darkNavy.withValues(alpha: 0.45),
                          ),
                        if (polyPoints.length >= 2)
                          Polyline(
                            points: polyPoints,
                            strokeWidth: 4.5,
                            color: AppTheme.primaryBlue,
                          ),
                        if (driverLegPoints.length >= 2)
                          Polyline(
                            points: driverLegPoints,
                            strokeWidth: 3.5,
                            color: AppTheme.foodGreen,
                          ),
                      ],
                    ),
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: originLatLng,
                        width: 34,
                        height: 34,
                        child: const Icon(
                          Icons.my_location,
                          color: AppTheme.deepSky,
                          size: 26,
                        ),
                      ),
                      if (destLatLng != null && !isFlexibleMode)
                        Marker(
                          point: destLatLng,
                          width: 36,
                          height: 36,
                          child: const Icon(
                            Icons.location_on,
                            color: AppTheme.savingsOrange,
                            size: 32,
                          ),
                        ),
                      ...nearbyDrivers.map(
                        (d) => Marker(
                          point: ll.LatLng(d.lat, d.lng),
                          width: 34,
                          height: 34,
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(
                                  color: AppTheme.primaryBlue, width: 1.5),
                              boxShadow: const [
                                BoxShadow(
                                    color: Color(0x33000000), blurRadius: 4)
                              ],
                            ),
                            padding: const EdgeInsets.all(4),
                            child: VehicleIllustration(
                              type: d.vehicleType,
                              width: 22,
                              height: 18,
                            ),
                          ),
                        ),
                      ),
                      if (liveDriverPosition != null)
                        Marker(
                          point: ll.LatLng(liveDriverPosition.lat,
                              liveDriverPosition.lng),
                          width: 40,
                          height: 40,
                          child: Container(
                            decoration: BoxDecoration(
                              color: AppTheme.darkNavy,
                              shape: BoxShape.circle,
                              border: Border.all(
                                  color: AppTheme.skyBlue, width: 2.5),
                            ),
                            padding: const EdgeInsets.all(5),
                            child: VehicleIllustration(
                              type: vehicleType,
                              width: 26,
                              height: 20,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),

          // Top left Live GPS badge
          Positioned(
            top: 10,
            left: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppTheme.darkNavy.withValues(alpha: 0.88),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: isTripActive
                          ? const Color(0xFF4ADE80)
                          : AppTheme.skyBlue,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    'Live GPS',
                    style: TextStyle(
                      color: AppTheme.skyBlue,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Text(
                    ' · ',
                    style: TextStyle(color: Colors.white, fontSize: 11),
                  ),
                  Text(
                    '${origin.city} Map',
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ],
              ),
            ),
          ),

          if (onTapMap != null)
            Positioned(
              top: 10,
              right: 10,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.cardSurface(context).withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.subtleBorder(context)),
                ),
                child: Text(
                  'Tap map to pin',
                  style: TextStyle(
                    color: AppTheme.primaryText(context),
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),

          // Bottom Route Summary Bar
          Positioned(
            left: 10,
            right: 10,
            bottom: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.cardSurface(context).withValues(alpha: 0.95),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.subtleBorder(context)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x10000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${origin.name.split('·')[0].trim()} → ${isFlexibleMode ? (isTripActive ? "GPS Metered Trip" : "Flexible Open Destination") : (destination?.name.split('·')[0].trim() ?? "Destination")}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${distanceKm.toStringAsFixed(1)} km · $etaMins min',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primaryBlue,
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
}

class _VectorFallbackPainter extends CustomPainter {
  final bool isFlexibleMode;
  final bool isTripActive;
  final double progressPercent;

  _VectorFallbackPainter({
    required this.isFlexibleMode,
    required this.isTripActive,
    required this.progressPercent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final scaleX = size.width / 400.0;
    final scaleY = size.height / 180.0;
    canvas.scale(scaleX, scaleY);

    final roadPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.95)
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    canvas.drawLine(const Offset(0, 60), const Offset(400, 60), roadPaint);
    canvas.drawLine(const Offset(0, 120), const Offset(400, 120), roadPaint);
    canvas.drawLine(const Offset(140, 0), const Offset(220, 180), roadPaint);

    final routePaint = Paint()
      ..color = const Color(0xFF0284C7)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final routePath = Path()
      ..moveTo(96, 128)
      ..lineTo(180, 78)
      ..lineTo(308, 115);
    canvas.drawPath(routePath, routePaint);

    canvas.drawCircle(
        const Offset(96, 128), 8, Paint()..color = const Color(0xFF0284C7));
    if (!isFlexibleMode) {
      canvas.drawCircle(
          const Offset(308, 115), 8, Paint()..color = const Color(0xFFEA580C));
    }
    final clamped = math.max(10.0, math.min(92.0, progressPercent));
    final riderX = 96.0 + (clamped / 100.0) * 200.0;
    final riderY = 115.0 - math.sin((clamped / 100.0) * math.pi) * 48.0;
    canvas.drawCircle(
        Offset(riderX, riderY), 7, Paint()..color = const Color(0xFF0F172A));
  }

  @override
  bool shouldRepaint(covariant _VectorFallbackPainter oldDelegate) =>
      oldDelegate.progressPercent != progressPercent ||
      oldDelegate.isTripActive != isTripActive ||
      oldDelegate.isFlexibleMode != isFlexibleMode;
}
