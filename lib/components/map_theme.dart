import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmap;

import '../theme/app_theme.dart';

/// Single source of truth for how every Google Map in the apps looks:
/// a calm Soft Mint / Teal base map with the visual clutter (shops, transit,
/// icons) removed, plus brand-coloured pins and route lines.
class GodudeMapTheme {
  GodudeMapTheme._();

  /// Style string for `GoogleMap(style: ...)` following the current theme.
  static String styleOf(BuildContext context) =>
      AppTheme.isDark(context) ? darkStyle : lightStyle;

  // ---------------------------------------------------------------------------
  // Light: Soft Mint land, pale teal water, white roads, Sunshine highways.
  // ---------------------------------------------------------------------------
  static const String lightStyle = '''
[
  {"elementType":"geometry","stylers":[{"color":"#F1F9FA"}]},
  {"elementType":"labels.icon","stylers":[{"visibility":"off"}]},
  {"elementType":"labels.text.fill","stylers":[{"color":"#4D777B"}]},
  {"elementType":"labels.text.stroke","stylers":[{"color":"#FFFFFF"},{"weight":3}]},
  {"featureType":"administrative","elementType":"geometry","stylers":[{"visibility":"off"}]},
  {"featureType":"administrative.land_parcel","stylers":[{"visibility":"off"}]},
  {"featureType":"administrative.locality","elementType":"labels.text.fill","stylers":[{"color":"#18494E"}]},
  {"featureType":"landscape.man_made","elementType":"geometry","stylers":[{"color":"#EAF5F6"}]},
  {"featureType":"landscape.natural","elementType":"geometry","stylers":[{"color":"#E6F4F3"}]},
  {"featureType":"poi","stylers":[{"visibility":"off"}]},
  {"featureType":"poi.park","elementType":"geometry","stylers":[{"visibility":"on"},{"color":"#D3EFE2"}]},
  {"featureType":"road","elementType":"geometry","stylers":[{"color":"#FFFFFF"}]},
  {"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#DCEDEF"}]},
  {"featureType":"road","elementType":"labels.text.fill","stylers":[{"color":"#6B9A9E"}]},
  {"featureType":"road.arterial","elementType":"geometry.stroke","stylers":[{"color":"#CFE6E9"}]},
  {"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#FFF0BF"}]},
  {"featureType":"road.highway","elementType":"geometry.stroke","stylers":[{"color":"#F6DC8C"}]},
  {"featureType":"transit","stylers":[{"visibility":"off"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#BFE5EA"}]},
  {"featureType":"water","elementType":"labels.text.fill","stylers":[{"color":"#5FA2AA"}]}
]''';

  // ---------------------------------------------------------------------------
  // Dark: Deep Teal land and water with softly lit roads.
  // ---------------------------------------------------------------------------
  static const String darkStyle = '''
[
  {"elementType":"geometry","stylers":[{"color":"#0B2A2E"}]},
  {"elementType":"labels.icon","stylers":[{"visibility":"off"}]},
  {"elementType":"labels.text.fill","stylers":[{"color":"#8CC5C9"}]},
  {"elementType":"labels.text.stroke","stylers":[{"color":"#031D21"},{"weight":3}]},
  {"featureType":"administrative","elementType":"geometry","stylers":[{"visibility":"off"}]},
  {"featureType":"administrative.land_parcel","stylers":[{"visibility":"off"}]},
  {"featureType":"administrative.locality","elementType":"labels.text.fill","stylers":[{"color":"#BCE6E8"}]},
  {"featureType":"landscape.man_made","elementType":"geometry","stylers":[{"color":"#0E3236"}]},
  {"featureType":"poi","stylers":[{"visibility":"off"}]},
  {"featureType":"poi.park","elementType":"geometry","stylers":[{"visibility":"on"},{"color":"#0F3B3A"}]},
  {"featureType":"road","elementType":"geometry","stylers":[{"color":"#14464C"}]},
  {"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#0B2A2E"}]},
  {"featureType":"road","elementType":"labels.text.fill","stylers":[{"color":"#9FD3D6"}]},
  {"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#1F6A70"}]},
  {"featureType":"road.highway","elementType":"geometry.stroke","stylers":[{"color":"#14464C"}]},
  {"featureType":"transit","stylers":[{"visibility":"off"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#052E34"}]},
  {"featureType":"water","elementType":"labels.text.fill","stylers":[{"color":"#4D9BA3"}]}
]''';

  /// Same look for the Static Maps API (desktop fallback), as `&style=` query
  /// parameters (already percent-encoded where needed).
  static String staticStyleQuery({required bool dark}) {
    final rules = dark
        ? const [
            'element:geometry|color:0x0B2A2E',
            'element:labels.icon|visibility:off',
            'element:labels.text.fill|color:0x8CC5C9',
            'element:labels.text.stroke|color:0x031D21',
            'feature:poi|visibility:off',
            'feature:transit|visibility:off',
            'feature:road|element:geometry|color:0x14464C',
            'feature:road.highway|element:geometry|color:0x1F6A70',
            'feature:water|element:geometry|color:0x052E34',
          ]
        : const [
            'element:geometry|color:0xF1F9FA',
            'element:labels.icon|visibility:off',
            'element:labels.text.fill|color:0x4D777B',
            'element:labels.text.stroke|color:0xFFFFFF',
            'feature:poi|visibility:off',
            'feature:poi.park|element:geometry|visibility:on|color:0xD3EFE2',
            'feature:transit|visibility:off',
            'feature:road|element:geometry|color:0xFFFFFF',
            'feature:road|element:geometry.stroke|color:0xDCEDEF',
            'feature:road.highway|element:geometry|color:0xFFF0BF',
            'feature:water|element:geometry|color:0xBFE5EA',
          ];
    return rules.map((r) => '&style=${Uri.encodeComponent(r)}').join();
  }

  // ---------------------------------------------------------------------------
  // Route lines
  // ---------------------------------------------------------------------------

  /// A white "casing" under a coloured line gives routes a crisp, premium look
  /// on both light and dark maps.
  static Set<gmap.Polyline> routeLine({
    required String id,
    required List<gmap.LatLng> points,
    Color color = AppTheme.brandTeal,
    int width = 5,
    List<gmap.PatternItem> patterns = const [],
  }) {
    if (points.length < 2) return const {};
    return {
      gmap.Polyline(
        polylineId: gmap.PolylineId('${id}_casing'),
        points: points,
        width: width + 4,
        color: Colors.white.withValues(alpha: 0.92),
        startCap: gmap.Cap.roundCap,
        endCap: gmap.Cap.roundCap,
        jointType: gmap.JointType.round,
        patterns: patterns,
      ),
      gmap.Polyline(
        polylineId: gmap.PolylineId(id),
        points: points,
        width: width,
        color: color,
        startCap: gmap.Cap.roundCap,
        endCap: gmap.Cap.roundCap,
        jointType: gmap.JointType.round,
        patterns: patterns,
      ),
    };
  }
}

/// Brand-coloured marker icons drawn once at start-up. Until they are ready
/// (or where image rendering is unavailable, e.g. widget tests) the getters
/// fall back to the closest built-in coloured pin, so maps never wait on them.
class GodudeMapMarkers {
  GodudeMapMarkers._();

  static gmap.BitmapDescriptor? _pickup;
  static gmap.BitmapDescriptor? _drop;
  static gmap.BitmapDescriptor? _returnDrop;
  static gmap.BitmapDescriptor? _driver;
  static gmap.BitmapDescriptor? _demand;

  static gmap.BitmapDescriptor get pickup =>
      _pickup ??
      gmap.BitmapDescriptor.defaultMarkerWithHue(gmap.BitmapDescriptor.hueCyan);
  static gmap.BitmapDescriptor get drop =>
      _drop ??
      gmap.BitmapDescriptor.defaultMarkerWithHue(
        gmap.BitmapDescriptor.hueYellow,
      );
  static gmap.BitmapDescriptor get returnDrop =>
      _returnDrop ??
      gmap.BitmapDescriptor.defaultMarkerWithHue(
        gmap.BitmapDescriptor.hueGreen,
      );
  static gmap.BitmapDescriptor get driver =>
      _driver ??
      gmap.BitmapDescriptor.defaultMarkerWithHue(gmap.BitmapDescriptor.hueCyan);
  static gmap.BitmapDescriptor get demand =>
      _demand ??
      gmap.BitmapDescriptor.defaultMarkerWithHue(
        gmap.BitmapDescriptor.hueYellow,
      );

  /// True once custom icons exist (round icons then need a centre anchor).
  static bool get hasCustomIcons => _driver != null;

  static Future<void>? _loading;

  /// Safe to call repeatedly; renders the icons once.
  static Future<void> preload() => _loading ??= _render();

  static const double _ratio = 3.0;

  static Future<void> _render() async {
    try {
      _pickup = await _pin(AppTheme.brandTeal, Colors.white);
      _drop = await _pin(AppTheme.brandSunshine, AppTheme.brandDeepTeal);
      _returnDrop = await _pin(AppTheme.foodGreen, Colors.white);
      _driver = await _driverDisc();
      _demand = await _dot(AppTheme.brandSunshine);
    } catch (_) {
      // Keep the built-in fallbacks.
    }
  }

  static Future<gmap.BitmapDescriptor> _toDescriptor(
    ui.PictureRecorder recorder,
    double w,
    double h,
  ) async {
    final image = await recorder.endRecording().toImage(
      (w * _ratio).round(),
      (h * _ratio).round(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return gmap.BitmapDescriptor.bytes(
      data!.buffer.asUint8List(),
      imagePixelRatio: _ratio,
    );
  }

  /// Teardrop pin, 44 x 56 logical px, tip at the bottom centre.
  static Future<gmap.BitmapDescriptor> _pin(Color fill, Color dot) async {
    const w = 44.0, h = 56.0, r = 17.0;
    const c = Offset(w / 2, 22);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(_ratio);

    final body = Path.combine(
      PathOperation.union,
      Path()..addOval(Rect.fromCircle(center: c, radius: r)),
      Path()
        ..moveTo(c.dx - r * 0.82, c.dy + r * 0.52)
        ..lineTo(c.dx, h - 3)
        ..lineTo(c.dx + r * 0.82, c.dy + r * 0.52)
        ..close(),
    );
    canvas.drawShadow(body, const Color(0xFF000000), 3, true);
    canvas.drawPath(body, Paint()..color = fill);
    canvas.drawPath(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..color = Colors.white,
    );
    canvas.drawCircle(c, 6.2, Paint()..color = dot);
    return _toDescriptor(recorder, w, h);
  }

  /// Round navigation disc (rotates with heading), 40 x 40 logical px.
  static Future<gmap.BitmapDescriptor> _driverDisc() async {
    const s = 40.0;
    const c = Offset(s / 2, s / 2);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(_ratio);

    canvas.drawShadow(
      Path()..addOval(Rect.fromCircle(center: c, radius: 17)),
      const Color(0xFF000000),
      3,
      true,
    );
    canvas.drawCircle(c, 17, Paint()..color = Colors.white);
    canvas.drawCircle(c, 14, Paint()..color = AppTheme.brandTeal);
    final arrow = Path()
      ..moveTo(c.dx, c.dy - 8.5)
      ..lineTo(c.dx + 6.5, c.dy + 7)
      ..lineTo(c.dx, c.dy + 3.2)
      ..lineTo(c.dx - 6.5, c.dy + 7)
      ..close();
    canvas.drawPath(arrow, Paint()..color = Colors.white);
    return _toDescriptor(recorder, s, s);
  }

  /// Small round marker for demand zones, 24 x 24 logical px.
  static Future<gmap.BitmapDescriptor> _dot(Color fill) async {
    const s = 24.0;
    const c = Offset(s / 2, s / 2);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(_ratio);
    canvas.drawCircle(c, 9.5, Paint()..color = Colors.white);
    canvas.drawCircle(c, 7, Paint()..color = fill);
    canvas.drawCircle(
      c,
      2.6,
      Paint()..color = AppTheme.brandDeepTeal.withValues(alpha: 0.85),
    );
    return _toDescriptor(recorder, s, s);
  }
}

/// Convenience so callers read naturally.
const Offset kMapCenterAnchor = Offset(0.5, 0.5);
