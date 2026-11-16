import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:godude_app/main.dart';
import 'package:godude_app/types/godude.dart';
import 'package:godude_app/components/visual_assets.dart';
import 'package:godude_app/data/sri_lanka_data.dart';

void main() {
  testWidgets('GoDudeApp unauthenticated launch displays OTP Sign-In screen',
      (WidgetTester tester) async {
    await tester.pumpWidget(const GoDudeApp());
    await tester.pump();
    expect(find.text('GO'), findsWidgets);
    expect(find.text('dUDe'), findsWidgets);
  });

  testWidgets('Homepage renders 4 core services: Food Delivery, Pick & Drop, Ride Booking, Savings & Deals',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const GoDudeApp(bypassAuthForTest: true));
    await tester.pumpAndSettle();

    expect(find.text('Food\nDelivery'), findsWidgets);
    expect(find.text('Pick &\nDrop'), findsWidgets);
    expect(find.text('Ride\nBooking'), findsWidgets);
    expect(find.text('Savings &\nDeals'), findsWidgets);
  });

  testWidgets('LiveRouteMap renders Live GPS badge and route summary without Demo GPS',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiveRouteMap(
            origin: SRI_LANKA_LOCATIONS[0],
            destination: SRI_LANKA_LOCATIONS[1],
            vehicleType: VehicleTypeId.car,
            distanceKm: 8.5,
            etaMins: 22,
            forceVectorFallback: true,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(LiveRouteMap), findsOneWidget);
    expect(find.text('Live GPS'), findsOneWidget);
    expect(find.text('Demo GPS'), findsNothing);
    expect(find.text('8.5 km · 22 min'), findsOneWidget);
  });

  testWidgets('Navigating to Pick & Drop displays vehicle options and payment selector',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(500, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const GoDudeApp(bypassAuthForTest: true));
    await tester.pumpAndSettle();

    final rideBookingCard = find.text('Ride\nBooking');
    expect(rideBookingCard, findsWidgets);
    await tester.tap(rideBookingCard.first);
    await tester.pumpAndSettle();

    expect(find.byType(LiveRouteMap), findsWidgets);
    expect(find.text('Point to Point'), findsWidgets);
    expect(find.text('Flexible Ride'), findsWidgets);

    final phoneScrollable = find.byType(SingleChildScrollView).first;
    await tester.drag(phoneScrollable, const Offset(0, -500));
    await tester.pumpAndSettle();

    expect(find.text('Three-Wheeler (Tuk-Tuk)'), findsWidgets);
    expect(find.text('Car (AC Sedan)'), findsWidgets);

    expect(find.text('Select Payment Method'), findsWidgets);
    expect(find.text('Visa •••• 4242'), findsWidgets);
    expect(find.text('LankaPay QR'), findsWidgets);
  });

  testWidgets('Offers tab renders Browse Offers and Merchant Portal without errors',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const GoDudeApp(bypassAuthForTest: true));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Offers'));
    await tester.pumpAndSettle();

    expect(find.text('Exclusive Offers & Deals'), findsOneWidget);
    expect(find.text('Browse Offers'), findsOneWidget);
    expect(find.text('Claim Voucher'), findsWidgets);

    await tester.tap(find.text('Merchant Portal & Ad Plans'));
    await tester.pumpAndSettle();

    expect(find.text('GO DUDE Merchant Advertising Plans'), findsOneWidget);
    expect(find.text('Publish Offer Live to App'), findsOneWidget);
  });
}
