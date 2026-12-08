import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmap;
import 'package:godude_app/components/map_theme.dart';
import 'package:godude_app/components/visual_assets.dart';
import 'package:godude_app/theme/app_theme.dart';
import 'package:godude_app/types/godude.dart';

void main() {
  group('GodudeMapTheme styles', () {
    for (final entry in {
      'light': GodudeMapTheme.lightStyle,
      'dark': GodudeMapTheme.darkStyle,
    }.entries) {
      test('${entry.key} style is valid Google Maps style JSON', () {
        final decoded = jsonDecode(entry.value);
        expect(decoded, isA<List>());
        expect((decoded as List), isNotEmpty);
        for (final rule in decoded) {
          expect(rule, isA<Map>());
          final stylers = (rule as Map)['stylers'];
          expect(stylers, isA<List>());
          expect((stylers as List), isNotEmpty);
        }
      });

      test('${entry.key} style hides POI and transit clutter', () {
        final rules = (jsonDecode(entry.value) as List).cast<Map>();
        bool hidden(String feature) => rules.any(
          (r) =>
              r['featureType'] == feature &&
              r['elementType'] == null &&
              (r['stylers'] as List).any((s) => (s as Map)['visibility'] == 'off'),
        );
        expect(hidden('poi'), isTrue);
        expect(hidden('transit'), isTrue);
      });
    }

    test('static map fallback carries the same style rules', () {
      final light = GodudeMapTheme.staticStyleQuery(dark: false);
      final dark = GodudeMapTheme.staticStyleQuery(dark: true);
      expect(light, contains('&style='));
      expect(light, contains(Uri.encodeComponent('feature:poi|visibility:off')));
      expect(dark, contains(Uri.encodeComponent('element:geometry|color:0x0B2A2E')));
    });
  });

  testWidgets('brand marker icons render as image bitmaps', (tester) async {
    expect(GodudeMapMarkers.hasCustomIcons, isFalse);
    await tester.runAsync(GodudeMapMarkers.preload);
    expect(GodudeMapMarkers.hasCustomIcons, isTrue);
    for (final icon in [
      GodudeMapMarkers.pickup,
      GodudeMapMarkers.drop,
      GodudeMapMarkers.returnDrop,
      GodudeMapMarkers.driver,
      GodudeMapMarkers.demand,
    ]) {
      expect(icon, isA<gmap.BytesMapBitmap>());
    }
  });

  testWidgets(
    'desktop map requests a styled, brand-coloured Google Static Map sized to its layout',
    (tester) async {
      dotenv.loadFromString(envString: 'GOOGLE_MAPS_API_KEY=TEST_KEY');
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        tester.view.physicalSize = const Size(410, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(
              body: LiveRouteMap(
                origin: SriLankaLocation(
                  id: 'kandy',
                  name: 'Kandy',
                  area: 'Kandy',
                  city: 'Kandy',
                  address: 'Kandy',
                  lat: 7.2906,
                  lng: 80.6337,
                ),
                vehicleType: VehicleTypeId.bike,
                distanceKm: 0,
                etaMins: 0,
                height: double.infinity,
                borderRadius: 0,
                showOverlays: false,
                forceVectorFallback: false,
              ),
            ),
          ),
        );
        final image = tester.widget<Image>(find.byType(Image));
        final url = (image.image as NetworkImage).url;
        final uri = Uri.parse(url);

        expect(uri.host, 'maps.googleapis.com');
        expect(uri.path, '/maps/api/staticmap');
        // Same clean style as the native maps.
        final styles = uri.queryParametersAll['style']!;
        expect(styles, contains('feature:poi|visibility:off'));
        expect(styles, contains('feature:transit|visibility:off'));
        // Requested at the widget's size (410x760 -> 440x640 cap), not a fixed 640x320.
        expect(uri.queryParameters['size'], '440x640');
        // Brand teal marker, never the old blue/orange.
        final markers = uri.queryParametersAll['markers']!.join(' ');
        expect(markers, contains('color:0x008C95'));
        expect(url.toLowerCase(), isNot(contains('0284c7')));
        expect(url.toLowerCase(), isNot(contains('f97316')));
      } finally {
        debugDefaultTargetPlatformOverride = null;
        dotenv.clean();
      }
    },
  );
}
