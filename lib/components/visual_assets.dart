import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart'
    show Factory, TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart'
    show EagerGestureRecognizer, OneSequenceGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmap;
import 'package:http/http.dart' as http;
import '../services/app_config.dart';
import '../types/godude.dart';
import '../theme/app_theme.dart';
import 'map_theme.dart';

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
            color: isDarkBackground
                ? AppTheme.brandSunshine
                : AppTheme.brandTeal,
            shadows: [
              Shadow(
                color: (isDarkBackground
                        ? AppTheme.brandSunshine
                        : AppTheme.brandTeal)
                    .withValues(alpha: 0.35),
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
            color: isDarkBackground ? Colors.white : AppTheme.brandDeepTeal,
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

/// Network picture served by the backend (relative `/api/media/...` URLs are
/// resolved against the API host). Fades in over whatever is behind it and
/// shows nothing if the URL is empty, unreachable or running under tests.
class AppNetworkImage extends StatelessWidget {
  final String url;
  final BoxFit fit;

  const AppNetworkImage({super.key, required this.url, this.fit = BoxFit.cover});

  @override
  Widget build(BuildContext context) {
    final resolved = FoodIllustration.resolveImageUrl(url);
    final automatedTest = WidgetsBinding.instance.runtimeType
        .toString()
        .contains('AutomatedTest');
    if (resolved == null || automatedTest) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final w = constraints.hasBoundedWidth ? constraints.maxWidth : 400.0;
        return Image.network(
          resolved,
          fit: fit,
          cacheWidth: (w * dpr).clamp(64, 1200).round(),
          gaplessPlayback: true,
          frameBuilder: (context, child, frame, sync) {
            if (sync) return child;
            return AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: const Duration(milliseconds: 220),
              child: child,
            );
          },
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
      },
    );
  }
}

/// Food / restaurant picture. When [imageUrl] (served by the backend from the
/// database-registered media) is available it is shown, fading in over the
/// illustration; the vector illustration remains the placeholder while loading
/// and the fallback if the image is missing or fails to load.
class FoodIllustration extends StatelessWidget {
  final String type;
  final String imageUrl;
  final double? width;
  final double? height;

  const FoodIllustration({
    super.key,
    required this.type,
    this.imageUrl = '',
    this.width,
    this.height,
  });

  /// Relative `/api/media/...` URLs are resolved against the configured API host.
  static String? resolveImageUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('/')) {
      try {
        return '${AppConfig.apiBaseUrl}$trimmed';
      } on StateError {
        return null; // API host not configured: keep the illustration.
      }
    }
    if (trimmed.startsWith('https://') || trimmed.startsWith('http://')) {
      return trimmed;
    }
    return null;
  }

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
    final resolved = resolveImageUrl(imageUrl);
    final automatedTest = WidgetsBinding.instance.runtimeType
        .toString()
        .contains('AutomatedTest');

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
      // passthrough keeps the painter's sizing identical to the old widget.
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          CustomPaint(painter: _FoodPainter(cfg: cfg)),
          if (resolved != null && !automatedTest)
            Positioned.fill(
              child: LayoutBuilder(
              builder: (context, constraints) {
                // Decode near display size to keep memory low on long menus.
                final dpr = MediaQuery.devicePixelRatioOf(context);
                final w = constraints.hasBoundedWidth ? constraints.maxWidth : 400;
                final cacheWidth = (w * dpr).clamp(64, 1200).round();
                return Image.network(
                  resolved,
                  fit: BoxFit.cover,
                  cacheWidth: cacheWidth,
                  gaplessPlayback: true,
                  frameBuilder: (context, child, frame, sync) {
                    if (sync) return child;
                    return AnimatedOpacity(
                      opacity: frame == null ? 0 : 1,
                      duration: const Duration(milliseconds: 220),
                      child: child,
                    );
                  },
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                );
              },
              ),
            ),
        ],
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
        ..color = AppTheme.slate800
        ..style = PaintingStyle.fill;
      final rimPaint = Paint()
        ..color = AppTheme.brandTeal
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5;

      canvas.drawCircle(const Offset(15, 33), 7, wheelPaint);
      canvas.drawCircle(const Offset(15, 33), 7, rimPaint);
      canvas.drawCircle(const Offset(49, 33), 7, wheelPaint);
      canvas.drawCircle(const Offset(49, 33), 7, rimPaint);

      final bodyPaint = Paint()..color = AppTheme.skyBlue;
      final bodyPath = Path()
        ..moveTo(15, 33)
        ..lineTo(26, 20)
        ..lineTo(38, 20)
        ..lineTo(45, 31)
        ..lineTo(24, 31)
        ..close();
      canvas.drawPath(bodyPath, bodyPaint);

      final barPaint = Paint()
        ..color = AppTheme.brandTeal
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
      final wheelPaint = Paint()..color = AppTheme.slate800;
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
      final bodyPaint = Paint()..color = AppTheme.brandTeal;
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
  final SriLankaLocation? returnDestination;
  final bool isReturnTrip;
  final VehicleTypeId vehicleType;
  final double distanceKm;
  final int etaMins;
  final bool isFlexibleMode;
  final bool isTripActive;
  final double progressPercent;
  final List<LatLngCoord> routePolyline;
  final List<LatLngCoord> returnPolyline;
  final List<NearbyDriver> nearbyDrivers;
  final List<Map<String, dynamic>> demandZones;
  final LatLngCoord? liveDriverPosition;
  final LatLngCoord? focusPosition;
  final int focusSignal;
  final void Function(LatLngCoord coord)? onTapMap;
  final double height;
  final double borderRadius;
  final bool showOverlays;
  final bool showZoomControls;
  final int recenterSignal;
  final bool? forceVectorFallback;

  const LiveRouteMap({
    super.key,
    required this.origin,
    this.destination,
    this.returnDestination,
    this.isReturnTrip = false,
    required this.vehicleType,
    required this.distanceKm,
    required this.etaMins,
    this.isFlexibleMode = false,
    this.isTripActive = false,
    this.progressPercent = 45.0,
    this.routePolyline = const [],
    this.returnPolyline = const [],
    this.nearbyDrivers = const [],
    this.demandZones = const [],
    this.liveDriverPosition,
    this.focusPosition,
    this.focusSignal = 0,
    this.onTapMap,
    this.height = 220,
    this.borderRadius = 20,
    this.showOverlays = true,
    this.showZoomControls = true,
    this.recenterSignal = 0,
    this.forceVectorFallback,
  });

  @override
  State<LiveRouteMap> createState() => _LiveRouteMapState();
}

class _LiveRouteMapState extends State<LiveRouteMap> {
  static final Map<String, List<gmap.LatLng>> _googleRoadCache = {};

  gmap.GoogleMapController? _mapController;
  List<gmap.LatLng>? _fetchedMainRoad;
  List<gmap.LatLng>? _fetchedDriverRoad;

  double _desktopZoomOffset = 0;
  bool _userInteractedWithCamera = false;
  bool _programmaticCameraMove = false;
  Timer? _programmaticMoveResetTimer;

  bool get _isAutomatedTest {
    if (widget.forceVectorFallback != null) return widget.forceVectorFallback!;
    return WidgetsBinding.instance.runtimeType
        .toString()
        .contains('AutomatedTest');
  }

  bool get _useDesktopStaticMap =>
      !_isAutomatedTest &&
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);

  @override
  void initState() {
    super.initState();
    _syncLiveRoadGeometry();
  }

  @override
  void didUpdateWidget(covariant LiveRouteMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final originChanged =
        (oldWidget.origin.lat - widget.origin.lat).abs() > 0.00005 ||
            (oldWidget.origin.lng - widget.origin.lng).abs() > 0.00005;
    final destChanged =
        ((oldWidget.destination?.lat ?? -999) - (widget.destination?.lat ?? -999))
                .abs() >
            0.00005 ||
            ((oldWidget.destination?.lng ?? -999) -
                    (widget.destination?.lng ?? -999))
                .abs() >
                0.00005;
    final returnDestChanged = ((oldWidget.returnDestination?.lat ?? -999) -
                (widget.returnDestination?.lat ?? -999))
            .abs() >
        0.00005 ||
        ((oldWidget.returnDestination?.lng ?? -999) -
                (widget.returnDestination?.lng ?? -999))
            .abs() >
            0.00005;
    final endpointsChanged = originChanged || destChanged || returnDestChanged;
    final polyChanged =
        oldWidget.routePolyline.length != widget.routePolyline.length ||
            oldWidget.returnPolyline.length != widget.returnPolyline.length;
    final driverChanged =
        oldWidget.liveDriverPosition?.lat != widget.liveDriverPosition?.lat ||
            oldWidget.liveDriverPosition?.lng != widget.liveDriverPosition?.lng;
    final recenterRequested = widget.recenterSignal != oldWidget.recenterSignal;
    final focusRequested = widget.focusSignal != oldWidget.focusSignal &&
        widget.focusPosition != null;

    if (endpointsChanged || polyChanged || driverChanged) {
      _syncLiveRoadGeometry();
    }
    if (focusRequested) {
      final fp = widget.focusPosition!;
      _userInteractedWithCamera = true;
      _markProgrammaticCameraMove();
      unawaited(
        _mapController
                ?.animateCamera(
                  gmap.CameraUpdate.newLatLngZoom(
                    gmap.LatLng(fp.lat, fp.lng),
                    14.8,
                  ),
                )
                .catchError((_) {}) ??
            Future.value(),
      );
    } else if (endpointsChanged || recenterRequested) {
      _userInteractedWithCamera = false;
      _fitCameraBounds();
    } else if (polyChanged && !_userInteractedWithCamera) {
      _fitCameraBounds();
    }
  }

  static String _encodeGooglePolyline(List<gmap.LatLng> pts) {
    if (pts.isEmpty) return '';
    // Subsample evenly if very dense so Static Maps URL stays well below length caps
    final List<gmap.LatLng> sampled;
    if (pts.length > 48) {
      sampled = <gmap.LatLng>[];
      final step = (pts.length - 1) / 47.0;
      for (int i = 0; i < 47; i++) {
        sampled.add(pts[(i * step).round()]);
      }
      sampled.add(pts.last);
    } else {
      sampled = pts;
    }

    final buf = StringBuffer();
    int prevLat = 0;
    int prevLng = 0;
    void writeSigned(int v) {
      var val = v < 0 ? ~(v << 1) : (v << 1);
      while (val >= 0x20) {
        buf.writeCharCode((0x20 | (val & 0x1f)) + 63);
        val >>= 5;
      }
      buf.writeCharCode(val + 63);
    }

    for (final p in sampled) {
      final latE5 = (p.latitude * 1e5).round();
      final lngE5 = (p.longitude * 1e5).round();
      writeSigned(latE5 - prevLat);
      writeSigned(lngE5 - prevLng);
      prevLat = latE5;
      prevLng = lngE5;
    }
    return buf.toString();
  }

  ({double centerLat, double centerLng, int zoom}) _computeStaticViewport(
    List<gmap.LatLng> allPoints,
  ) {
    if (allPoints.isEmpty) {
      return (centerLat: 6.9271, centerLng: 79.8612, zoom: 14);
    }
    double minLat = allPoints.first.latitude;
    double maxLat = allPoints.first.latitude;
    double minLng = allPoints.first.longitude;
    double maxLng = allPoints.first.longitude;
    for (final p in allPoints) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    final centerLat = (minLat + maxLat) / 2;
    final centerLng = (minLng + maxLng) / 2;
    final spanLat = (maxLat - minLat).abs();
    final spanLng = (maxLng - minLng).abs();
    final maxSpan = math.max(spanLat, spanLng);

    int baseZoom;
    if (allPoints.length == 1 || maxSpan < 0.002) {
      baseZoom = 14;
    } else if (maxSpan < 0.015) {
      baseZoom = 13;
    } else if (maxSpan < 0.04) {
      baseZoom = 12;
    } else if (maxSpan < 0.09) {
      baseZoom = 11;
    } else if (maxSpan < 0.2) {
      baseZoom = 10;
    } else if (maxSpan < 0.45) {
      baseZoom = 9;
    } else if (maxSpan < 1.0) {
      baseZoom = 8;
    } else {
      baseZoom = 7;
    }
    final clampedZoom = (baseZoom + _desktopZoomOffset.round()).clamp(6, 18);
    return (centerLat: centerLat, centerLng: centerLng, zoom: clampedZoom);
  }

  Widget _buildDesktopGoogleStaticMap({
    required gmap.LatLng originLatLng,
    required gmap.LatLng? destLatLng,
    required List<gmap.LatLng> polyPoints,
    required List<gmap.LatLng> returnPolyPoints,
    required List<gmap.LatLng> driverLegPoints,
    required List<NearbyDriver> nearbyDrivers,
    required LatLngCoord? liveDriverPosition,
    required bool isFlexibleMode,
    required bool isTripActive,
    required double progressPercent,
    required void Function(LatLngCoord coord)? onTapMap,
  }) {
    final key = AppConfig.googleMapsApiKey;
    if (key.isEmpty) {
      return CustomPaint(
        painter: _VectorFallbackPainter(
          isFlexibleMode: isFlexibleMode,
          isTripActive: isTripActive,
          progressPercent: progressPercent,
        ),
      );
    }

    final viewportPts = <gmap.LatLng>[
      originLatLng,
      if (destLatLng != null && !isFlexibleMode) destLatLng,
      if (liveDriverPosition != null)
        gmap.LatLng(liveDriverPosition.lat, liveDriverPosition.lng),
      ...polyPoints,
      ...returnPolyPoints,
    ];
    final vp = _computeStaticViewport(viewportPts);

    // Built per layout size so the image is requested at the size it is shown
    // (sharp, and tap-to-coordinate maths stays exact).
    String buildMapUrl(int imgW, int imgH) {
      final queryBuf = StringBuffer()
        ..write(
          'https://maps.googleapis.com/maps/api/staticmap'
          '?center=${vp.centerLat.toStringAsFixed(5)},${vp.centerLng.toStringAsFixed(5)}'
          '&zoom=${vp.zoom}&size=${imgW}x$imgH&scale=2&maptype=roadmap'
          '${GodudeMapTheme.staticStyleQuery(dark: AppTheme.isDark(context))}',
        )
        ..write(
          '&markers=${Uri.encodeComponent('color:0x008C95|label:P|${originLatLng.latitude.toStringAsFixed(5)},${originLatLng.longitude.toStringAsFixed(5)}')}',
        );

      if (destLatLng != null && !isFlexibleMode) {
        queryBuf.write(
          '&markers=${Uri.encodeComponent('color:0xFFC107|label:D|${destLatLng.latitude.toStringAsFixed(5)},${destLatLng.longitude.toStringAsFixed(5)}')}',
        );
      }
      if (liveDriverPosition != null) {
        queryBuf.write(
          '&markers=${Uri.encodeComponent('color:0x003B40|label:R|${liveDriverPosition.lat.toStringAsFixed(5)},${liveDriverPosition.lng.toStringAsFixed(5)}')}',
        );
      } else if (nearbyDrivers.isNotEmpty) {
        final drvCoords = nearbyDrivers
            .take(6)
            .map((d) => '${d.lat.toStringAsFixed(5)},${d.lng.toStringAsFixed(5)}')
            .join('|');
        queryBuf.write(
          '&markers=${Uri.encodeComponent('size:small|color:0x008C95|$drvCoords')}',
        );
      }

      if (polyPoints.length >= 2) {
        final enc = _encodeGooglePolyline(polyPoints);
        queryBuf.write(
          '&path=${Uri.encodeComponent('color:0x008C95FF|weight:5|enc:$enc')}',
        );
      }
      if (returnPolyPoints.length >= 2) {
        final enc = _encodeGooglePolyline(returnPolyPoints);
        queryBuf.write(
          '&path=${Uri.encodeComponent('color:0x10B981DD|weight:4|enc:$enc')}',
        );
      }
      if (driverLegPoints.length >= 2) {
        final enc = _encodeGooglePolyline(driverLegPoints);
        queryBuf.write(
          '&path=${Uri.encodeComponent('color:0x003B40FF|weight:4|enc:$enc')}',
        );
      }
      queryBuf.write('&key=${Uri.encodeComponent(key)}');
      return queryBuf.toString();
    }

    return LayoutBuilder(
      builder: (ctx, constraints) {
        final w = constraints.maxWidth > 0 ? constraints.maxWidth : 380.0;
        final h = constraints.maxHeight > 0 ? constraints.maxHeight : 220.0;
        // Static Maps allows at most 640x640 (x2 with scale=2). Round to 40px
        // steps so resizing does not trigger a new request on every pixel.
        final imgW = ((w / 40).ceil() * 40).clamp(120, 640);
        final imgH = ((h / 40).ceil() * 40).clamp(120, 640);
        final mapUrl = buildMapUrl(imgW, imgH);
        // BoxFit.cover scale between the requested image and the widget.
        final coverScale = math.max(w / imgW, h / imgH);

        LatLngCoord pixelToCoord(Offset localPos) {
          // Reverse Web Mercator projection around static map center & zoom
          final scale = 256.0 * math.pow(2, vp.zoom);
          final latRad = vp.centerLat * math.pi / 180.0;
          final sinLat = math.sin(latRad);
          final worldCenterX = (vp.centerLng + 180.0) / 360.0 * scale;
          final worldCenterY = (0.5 -
                  math.log((1 + sinLat) / (1 - sinLat)) / (4 * math.pi)) *
              scale;

          final dx = (localPos.dx - (w / 2)) / coverScale;
          final dy = (localPos.dy - (h / 2)) / coverScale;
          final worldX = worldCenterX + dx;
          final worldY = worldCenterY + dy;

          final lng = (worldX / scale) * 360.0 - 180.0;
          final n = math.pi - (2.0 * math.pi * worldY) / scale;
          final lat =
              180.0 / math.pi * math.atan(0.5 * (math.exp(n) - math.exp(-n)));
          return LatLngCoord(lat: lat, lng: lng);
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onTapUp: onTapMap == null
                  ? null
                  : (details) => onTapMap(pixelToCoord(details.localPosition)),
              child: Image.network(
                mapUrl,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => CustomPaint(
                  painter: _VectorFallbackPainter(
                    isFlexibleMode: isFlexibleMode,
                    isTripActive: isTripActive,
                    progressPercent: progressPercent,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 10,
              top: 44,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: const [
                    BoxShadow(color: Color(0x1F000000), blurRadius: 6),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      onTap: () => setState(
                        () => _desktopZoomOffset =
                            (_desktopZoomOffset + 1).clamp(-4, 4),
                      ),
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(Icons.add, size: 16, color: AppTheme.darkNavy),
                      ),
                    ),
                    const Divider(height: 1, thickness: 1),
                    InkWell(
                      onTap: () => setState(
                        () => _desktopZoomOffset =
                            (_desktopZoomOffset - 1).clamp(-4, 4),
                      ),
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(Icons.remove, size: 16, color: AppTheme.darkNavy),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  static String _pairKey(double lat1, double lng1, double lat2, double lng2) =>
      '${lat1.toStringAsFixed(4)},${lng1.toStringAsFixed(4)}->'
      '${lat2.toStringAsFixed(4)},${lng2.toStringAsFixed(4)}';

  static List<gmap.LatLng> _decodeGooglePolyline(String encoded) {
    final points = <gmap.LatLng>[];
    if (encoded.isEmpty) return points;
    int index = 0;
    int lat = 0;
    int lng = 0;
    while (index < encoded.length) {
      int shift = 0;
      int result = 0;
      int byte = 0;
      do {
        byte = encoded.codeUnitAt(index++) - 63;
        result |= (byte & 0x1f) << shift;
        shift += 5;
      } while (byte >= 0x20 && index < encoded.length);
      final dLat = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      lat += dLat;

      shift = 0;
      result = 0;
      do {
        byte = encoded.codeUnitAt(index++) - 63;
        result |= (byte & 0x1f) << shift;
        shift += 5;
      } while (byte >= 0x20 && index < encoded.length);
      final dLng = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      lng += dLng;

      points.add(gmap.LatLng(lat / 1e5, lng / 1e5));
    }
    return points;
  }

  Future<List<gmap.LatLng>?> _fetchGoogleRoutePolyline(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) async {
    final key = _pairKey(lat1, lng1, lat2, lng2);
    if (_googleRoadCache.containsKey(key)) {
      return _googleRoadCache[key];
    }

    final apiKey = AppConfig.googleMapsApiKey;
    if (apiKey.isEmpty) return null;

    try {
      final resp = await http
          .post(
            Uri.parse(
              'https://routes.googleapis.com/directions/v2:computeRoutes',
            ),
            headers: {
              'Content-Type': 'application/json',
              'X-Goog-Api-Key': apiKey,
              'X-Goog-FieldMask': 'routes.polyline.encodedPolyline',
            },
            body: jsonEncode({
              'origin': {
                'location': {
                  'latLng': {'latitude': lat1, 'longitude': lng1},
                },
              },
              'destination': {
                'location': {
                  'latLng': {'latitude': lat2, 'longitude': lng2},
                },
              },
              'travelMode': 'DRIVE',
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final json = jsonDecode(resp.body) as Map<String, dynamic>;
        final routes = json['routes'] as List<dynamic>?;
        if (routes != null && routes.isNotEmpty) {
          final poly = (routes.first as Map<String, dynamic>)['polyline']
              as Map<String, dynamic>?;
          final encoded = poly?['encodedPolyline'] as String? ?? '';
          final pts = _decodeGooglePolyline(encoded);
          if (pts.length >= 2) {
            _googleRoadCache[key] = pts;
            return pts;
          }
        }
      }
    } catch (_) {}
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
      if (_googleRoadCache.containsKey(key)) {
        _fetchedMainRoad = _googleRoadCache[key];
      } else {
        _fetchGoogleRoutePolyline(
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
      // Online with no trip, the driver *is* the origin: there is no leg to
      // route, so do not spend a Routes API call on every GPS fix.
      final legIsNegligible =
          (drv.lat - targetLat).abs() < 0.0003 &&
          (drv.lng - targetLng).abs() < 0.0003;
      if (legIsNegligible) {
        _fetchedDriverRoad = null;
      } else if (_googleRoadCache.containsKey(dKey)) {
        _fetchedDriverRoad = _googleRoadCache[dKey];
      } else {
        _fetchGoogleRoutePolyline(drv.lat, drv.lng, targetLat, targetLng).then((
          pts,
        ) {
          if (pts != null && mounted) {
            setState(() => _fetchedDriverRoad = pts);
          }
        });
      }
    } else {
      _fetchedDriverRoad = null;
    }
  }

  static List<gmap.LatLng> _buildRoadCorridorFallback(
    gmap.LatLng start,
    gmap.LatLng end, {
    int segments = 16,
  }) {
    final dLat = end.latitude - start.latitude;
    final dLng = end.longitude - start.longitude;
    final len = math.sqrt(dLat * dLat + dLng * dLng);
    if (len < 1e-5) return [start, end];

    final perpLat = -dLng / len;
    final perpLng = dLat / len;
    final maxOffset = math.min(0.008, len * 0.12);

    final pts = <gmap.LatLng>[];
    for (int i = 0; i <= segments; i++) {
      final t = i / segments;
      final wave =
          math.sin(t * math.pi) * 0.65 + math.sin(t * math.pi * 2) * 0.35;
      final offset = (i == 0 || i == segments) ? 0.0 : maxOffset * wave;
      pts.add(
        gmap.LatLng(
          start.latitude + dLat * t + perpLat * offset,
          start.longitude + dLng * t + perpLng * offset,
        ),
      );
    }
    return pts;
  }

  void _fitCameraBounds() {
    final ctrl = _mapController;
    final dest = widget.destination;
    if (ctrl == null || _isAutomatedTest) return;

    final coords = <gmap.LatLng>[
      gmap.LatLng(widget.origin.lat, widget.origin.lng),
      if (dest != null && !widget.isFlexibleMode)
        gmap.LatLng(dest.lat, dest.lng),
      if (widget.isReturnTrip && widget.returnDestination != null)
        gmap.LatLng(
          widget.returnDestination!.lat,
          widget.returnDestination!.lng,
        ),
      if (widget.liveDriverPosition != null)
        gmap.LatLng(
          widget.liveDriverPosition!.lat,
          widget.liveDriverPosition!.lng,
        ),
    ];

    _markProgrammaticCameraMove();
    if (coords.length < 2) {
      unawaited(
        ctrl
            .animateCamera(gmap.CameraUpdate.newLatLngZoom(coords.first, 15.0))
            .catchError((_) {}),
      );
      return;
    }

    double minLat = coords.first.latitude;
    double maxLat = coords.first.latitude;
    double minLng = coords.first.longitude;
    double maxLng = coords.first.longitude;
    for (final p in coords) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }

    if ((maxLat - minLat).abs() < 0.0005 && (maxLng - minLng).abs() < 0.0005) {
      unawaited(
        ctrl
            .animateCamera(gmap.CameraUpdate.newLatLngZoom(coords.first, 15.0))
            .catchError((_) {}),
      );
      return;
    }

    final bounds = gmap.LatLngBounds(
      southwest: gmap.LatLng(minLat, minLng),
      northeast: gmap.LatLng(maxLat, maxLng),
    );
    unawaited(
      ctrl
          .animateCamera(gmap.CameraUpdate.newLatLngBounds(bounds, 48))
          .catchError((_) {}),
    );
  }

  void _markProgrammaticCameraMove() {
    _programmaticCameraMove = true;
    _programmaticMoveResetTimer?.cancel();
    _programmaticMoveResetTimer = Timer(const Duration(milliseconds: 650), () {
      _programmaticCameraMove = false;
    });
  }

  @override
  void dispose() {
    _programmaticMoveResetTimer?.cancel();
    _mapController?.dispose();
    super.dispose();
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
    final returnPolyline = widget.returnPolyline;
    final nearbyDrivers = widget.nearbyDrivers;
    final liveDriverPosition = widget.liveDriverPosition;
    final onTapMap = widget.onTapMap;
    final height = widget.height;

    final originLatLng = gmap.LatLng(origin.lat, origin.lng);
    final destLatLng = destination != null
        ? gmap.LatLng(destination.lat, destination.lng)
        : null;

    final polyPoints = routePolyline.length >= 4
        ? routePolyline.map((p) => gmap.LatLng(p.lat, p.lng)).toList()
        : (_fetchedMainRoad != null && _fetchedMainRoad!.length >= 2
            ? _fetchedMainRoad!
            : (routePolyline.length >= 2
                ? routePolyline.map((p) => gmap.LatLng(p.lat, p.lng)).toList()
                : (destLatLng != null && !isFlexibleMode
                    ? _buildRoadCorridorFallback(originLatLng, destLatLng)
                    : <gmap.LatLng>[])));

    final returnPolyPoints = returnPolyline.length >= 2
        ? returnPolyline.map((p) => gmap.LatLng(p.lat, p.lng)).toList()
        : const <gmap.LatLng>[];

    final driverLegPoints = (liveDriverPosition != null)
        ? (_fetchedDriverRoad != null && _fetchedDriverRoad!.length >= 2
            ? _fetchedDriverRoad!
            : _buildRoadCorridorFallback(
                gmap.LatLng(liveDriverPosition.lat, liveDriverPosition.lng),
                isTripActive && destLatLng != null ? destLatLng : originLatLng,
                segments: 10,
              ))
        : const <gmap.LatLng>[];

    final centerLatLng = liveDriverPosition != null
        ? gmap.LatLng(liveDriverPosition.lat, liveDriverPosition.lng)
        : (destLatLng != null && !isFlexibleMode
            ? gmap.LatLng(
                (originLatLng.latitude + destLatLng.latitude) / 2,
                (originLatLng.longitude + destLatLng.longitude) / 2,
              )
            : originLatLng);

    final mapPolylines = <gmap.Polyline>{
      ...GodudeMapTheme.routeLine(
        id: 'outbound_route',
        points: polyPoints,
        color: AppTheme.brandTeal,
        width: 5,
      ),
      ...GodudeMapTheme.routeLine(
        id: 'return_route',
        points: returnPolyPoints,
        color: AppTheme.foodGreen,
        width: 4,
        patterns: [gmap.PatternItem.dash(18), gmap.PatternItem.gap(10)],
      ),
      ...GodudeMapTheme.routeLine(
        id: 'driver_leg',
        points: driverLegPoints,
        color: AppTheme.brandDeepTeal,
        width: 4,
      ),
    };

    final mapCircles = <gmap.Circle>{
      for (int i = 0; i < widget.demandZones.length; i++)
        if (widget.demandZones[i]['lat'] is num &&
            widget.demandZones[i]['lng'] is num)
          gmap.Circle(
            circleId: gmap.CircleId(
              'heat-${widget.demandZones[i]['id'] ?? i}',
            ),
            center: gmap.LatLng(
              (widget.demandZones[i]['lat'] as num).toDouble(),
              (widget.demandZones[i]['lng'] as num).toDouble(),
            ),
            radius: 1400,
            fillColor: AppTheme.brandSunshine.withValues(
              alpha: ((widget.demandZones[i]['intensity'] as num?)
                          ?.toDouble() ??
                      0.5)
                  .clamp(0.14, 0.32),
            ),
            strokeColor: AppTheme.brandSunshine.withValues(alpha: 0.75),
            strokeWidth: 1,
          ),
    };

    final mapMarkers = <gmap.Marker>{
      for (int i = 0; i < widget.demandZones.length; i++)
        if (widget.demandZones[i]['lat'] is num &&
            widget.demandZones[i]['lng'] is num)
          gmap.Marker(
            markerId: gmap.MarkerId(
              'demand-${widget.demandZones[i]['id'] ?? i}',
            ),
            position: gmap.LatLng(
              (widget.demandZones[i]['lat'] as num).toDouble(),
              (widget.demandZones[i]['lng'] as num).toDouble(),
            ),
            icon: GodudeMapMarkers.demand,
            anchor: kMapCenterAnchor,
            infoWindow: gmap.InfoWindow(
              title:
                  '${widget.demandZones[i]['waitRangeLabel'] ?? 'Demand'} · ${widget.demandZones[i]['area'] ?? ''}',
              snippet:
                  '${widget.demandZones[i]['activeRequestsCount'] ?? 1} active requests nearby',
            ),
          ),
      gmap.Marker(
        markerId: const gmap.MarkerId('pickup'),
        position: originLatLng,
        icon: GodudeMapMarkers.pickup,
        infoWindow: gmap.InfoWindow(title: 'Pickup · ${origin.name}'),
      ),
      if (destLatLng != null && !isFlexibleMode)
        gmap.Marker(
          markerId: const gmap.MarkerId('dropoff'),
          position: destLatLng,
          icon: GodudeMapMarkers.drop,
          infoWindow: gmap.InfoWindow(
            title: '${widget.isReturnTrip ? 'Stop' : 'Destination'} · ${destination?.name ?? ""}',
          ),
        ),
      if (widget.isReturnTrip &&
          widget.returnDestination != null &&
          (widget.returnDestination!.lat != origin.lat ||
              widget.returnDestination!.lng != origin.lng))
        gmap.Marker(
          markerId: const gmap.MarkerId('return_dropoff'),
          position: gmap.LatLng(
            widget.returnDestination!.lat,
            widget.returnDestination!.lng,
          ),
          icon: GodudeMapMarkers.returnDrop,
          infoWindow: gmap.InfoWindow(
            title: 'Final Drop · ${widget.returnDestination!.name}',
          ),
        ),
      for (final d in nearbyDrivers)
        gmap.Marker(
          markerId: gmap.MarkerId('drv-${d.driverId}'),
          position: gmap.LatLng(d.lat, d.lng),
          rotation: d.heading,
          icon: GodudeMapMarkers.driver,
          anchor: kMapCenterAnchor,
          flat: true,
          infoWindow: gmap.InfoWindow(
            title: '${d.vehicleName} (${d.etaMins} min)',
          ),
        ),
      if (liveDriverPosition != null)
        gmap.Marker(
          markerId: const gmap.MarkerId('live_driver'),
          position: gmap.LatLng(
            liveDriverPosition.lat,
            liveDriverPosition.lng,
          ),
          icon: GodudeMapMarkers.driver,
          anchor: kMapCenterAnchor,
          flat: true,
          infoWindow: gmap.InfoWindow(title: 'Live ${vehicleType.name}'),
        ),
    };

    final radius = widget.borderRadius;
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: AppTheme.softSurface(context),
        borderRadius: BorderRadius.circular(radius),
        border: radius > 0
            ? Border.all(color: AppTheme.subtleBorder(context))
            : null,
        boxShadow: radius > 0
            ? const [
                BoxShadow(
                  color: Color(0x0A000000),
                  blurRadius: 10,
                  offset: Offset(0, 4),
                ),
              ]
            : null,
      ),
      clipBehavior: radius > 0 ? Clip.antiAlias : Clip.none,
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
          else if (_useDesktopStaticMap)
            Positioned.fill(
              child: _buildDesktopGoogleStaticMap(
                originLatLng: originLatLng,
                destLatLng: destLatLng,
                polyPoints: polyPoints,
                returnPolyPoints: returnPolyPoints,
                driverLegPoints: driverLegPoints,
                nearbyDrivers: nearbyDrivers,
                liveDriverPosition: liveDriverPosition,
                isFlexibleMode: isFlexibleMode,
                isTripActive: isTripActive,
                progressPercent: progressPercent,
                onTapMap: onTapMap,
              ),
            )
          else
            Positioned.fill(
              child: gmap.GoogleMap(
                style: GodudeMapTheme.styleOf(context),
                buildingsEnabled: false,
                indoorViewEnabled: false,
                initialCameraPosition: gmap.CameraPosition(
                  target: centerLatLng,
                  zoom: destLatLng != null && !isFlexibleMode ? 13.6 : 15.0,
                ),
                gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                  Factory<OneSequenceGestureRecognizer>(
                    EagerGestureRecognizer.new,
                  ),
                },
                scrollGesturesEnabled: true,
                zoomGesturesEnabled: true,
                rotateGesturesEnabled: true,
                tiltGesturesEnabled: true,
                polylines: mapPolylines,
                markers: mapMarkers,
                circles: mapCircles,
                myLocationButtonEnabled: false,
                zoomControlsEnabled: false,
                mapToolbarEnabled: false,
                compassEnabled: false,
                onCameraMoveStarted: () {
                  if (!_programmaticCameraMove) {
                    _userInteractedWithCamera = true;
                  }
                },
                onMapCreated: (ctrl) {
                  _mapController = ctrl;
                  _fitCameraBounds();
                },
                onTap: onTapMap == null
                    ? null
                    : (point) => onTapMap(
                          LatLngCoord(
                            lat: point.latitude,
                            lng: point.longitude,
                          ),
                        ),
              ),
            ),

          // Smooth floating zoom & recenter controls on native GoogleMap
          if (!_isAutomatedTest &&
              !_useDesktopStaticMap &&
              widget.showOverlays &&
              widget.showZoomControls)
            Positioned(
              right: 10,
              top: onTapMap != null ? 44 : 10,
              child: Container(
                decoration: BoxDecoration(
                  color: AppTheme.cardSurface(context).withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: const [
                    BoxShadow(color: Color(0x1F000000), blurRadius: 8),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      onTap: () {
                        _markProgrammaticCameraMove();
                        _mapController
                            ?.animateCamera(gmap.CameraUpdate.zoomIn())
                            .catchError((_) {});
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(7),
                        child: Icon(Icons.add,
                            size: 17, color: AppTheme.primaryText(context)),
                      ),
                    ),
                    const Divider(height: 1, thickness: 1),
                    InkWell(
                      onTap: () {
                        _markProgrammaticCameraMove();
                        _mapController
                            ?.animateCamera(gmap.CameraUpdate.zoomOut())
                            .catchError((_) {});
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(7),
                        child: Icon(Icons.remove,
                            size: 17, color: AppTheme.primaryText(context)),
                      ),
                    ),
                    const Divider(height: 1, thickness: 1),
                    InkWell(
                      onTap: () {
                        _userInteractedWithCamera = false;
                        _fitCameraBounds();
                      },
                      child: const Padding(
                        padding: EdgeInsets.all(7),
                        child: Icon(Icons.my_location_rounded,
                            size: 16, color: AppTheme.primaryBlue),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          if (widget.showOverlays) ...[
            // Top left Live GPS badge
            Positioned(
              top: 10,
              left: 10,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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
                    color:
                        AppTheme.cardSurface(context).withValues(alpha: 0.92),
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
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
                        widget.isReturnTrip && !isFlexibleMode
                            ? '${origin.name.split('·')[0].trim()} → ${destination?.name.split('·')[0].trim() ?? "Stop"} → ${(widget.returnDestination ?? origin).name.split('·')[0].trim()}'
                            : '${origin.name.split('·')[0].trim()} → ${isFlexibleMode ? (isTripActive ? "GPS Metered Trip" : "Flexible Open Destination") : (destination?.name.split('·')[0].trim() ?? "Destination")}',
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
      ..color = AppTheme.brandTeal
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final routePath = Path()
      ..moveTo(96, 128)
      ..lineTo(180, 78)
      ..lineTo(308, 115);
    canvas.drawPath(routePath, routePaint);

    canvas.drawCircle(
        const Offset(96, 128), 8, Paint()..color = AppTheme.brandTeal);
    if (!isFlexibleMode) {
      canvas.drawCircle(
          const Offset(308, 115), 8, Paint()..color = AppTheme.brandSunshine);
    }
    final clamped = math.max(10.0, math.min(92.0, progressPercent));
    final riderX = 96.0 + (clamped / 100.0) * 200.0;
    final riderY = 115.0 - math.sin((clamped / 100.0) * math.pi) * 48.0;
    canvas.drawCircle(
        Offset(riderX, riderY), 7, Paint()..color = AppTheme.brandDeepTeal);
  }

  @override
  bool shouldRepaint(covariant _VectorFallbackPainter oldDelegate) =>
      oldDelegate.progressPercent != progressPercent ||
      oldDelegate.isTripActive != isTripActive ||
      oldDelegate.isFlexibleMode != isFlexibleMode;
}
