import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:godude_app/l10n/app_localizations.dart';
import 'package:godude_app/main.dart';
import 'package:godude_app/main_partner.dart';
import 'package:godude_app/screens/activity_view.dart';
import 'package:godude_app/screens/auth_view.dart';
import 'package:godude_app/screens/driver_mode_view.dart';
import 'package:godude_app/screens/foods_view.dart';
import 'package:godude_app/screens/home_view.dart';
import 'package:godude_app/screens/pick_drop_view.dart';
import 'package:godude_app/screens/profile_view.dart';
import 'package:godude_app/screens/restaurant_mode_view.dart';
import 'package:godude_app/services/api_client.dart';
import 'package:godude_app/services/app_config.dart';
import 'package:godude_app/services/location_service.dart';
import 'package:godude_app/services/socket_service.dart';
import 'package:godude_app/types/godude.dart';
import 'package:godude_app/theme/app_theme.dart';
import 'package:godude_app/utils/calculations.dart';
import 'package:godude_app/components/glass_ui.dart';
import 'package:godude_app/components/visual_assets.dart';

const _testLocations = [
  SriLankaLocation(
    id: 'loc-kollupitiya',
    name: 'Kollupitiya Junction',
    area: 'Colombo 03',
    city: 'Colombo',
    address: 'Galle Rd, Colombo 03',
    lat: 6.9147,
    lng: 79.8501,
  ),
  SriLankaLocation(
    id: 'loc-kandy',
    name: 'Kandy City Centre',
    area: 'Dalada Veediya',
    city: 'Kandy',
    address: 'Dalada Veediya, Kandy',
    lat: 7.2931,
    lng: 80.6371,
  ),
];

const _testVehicles = [
  VehicleOption(
    id: VehicleTypeId.bike,
    name: 'Bike',
    sinhalaTamilSub: 'බයික් · பைக்',
    description: 'Quick Solo',
    capacity: '1 Rider',
    baseFareLKR: 120,
    perKmRateLKR: 55,
    perMinWaitLKR: 5,
    etaMins: 3,
  ),
  VehicleOption(
    id: VehicleTypeId.tuktuk,
    name: 'Three-Wheeler (Tuk-Tuk)',
    sinhalaTamilSub: 'ත්‍රීවීල් · ஆட்டோ',
    description: 'Everyday Ride',
    capacity: '3 Passengers',
    baseFareLKR: 150,
    perKmRateLKR: 85,
    perMinWaitLKR: 8,
    etaMins: 4,
  ),
  VehicleOption(
    id: VehicleTypeId.car,
    name: 'Car (AC Sedan)',
    sinhalaTamilSub: 'කාර් · கார்',
    description: 'Comfort',
    capacity: '4 Passengers',
    baseFareLKR: 280,
    perKmRateLKR: 135,
    perMinWaitLKR: 12,
    etaMins: 6,
  ),
];

const _testOffers = [
  PromotionalOffer(
    id: 'off-1',
    title: 'Colombo Eats Deal',
    businessName: 'Partner Kitchen',
    category: 'Restaurants',
    city: 'Colombo',
    discountLabel: '20% OFF',
    promoCode: 'DEAL20',
    validUntil: '2026-12-31',
    minSpendLKR: 1000,
    maxDiscountLKR: 500,
    description: '20% off orders above LKR 1,000',
    accentColor: '#16A34A',
  ),
];

const _testPlans = [
  BusinessMembershipPlan(
    id: 'plan-std',
    name: 'Growth Plan',
    monthlyPriceLKR: 4900,
    adSlotsPerMonth: 5,
    reachEstimate: '10k+ users',
    features: ['Featured placement', 'Promo code analytics'],
    recommended: true,
  ),
];

class _FakeApiClient extends ApiClient {
  final bool authenticated;
  final String role;
  final List<Restaurant> restaurants;
  final List<FoodItem> foodItems;
  int rideBookingCalls = 0;
  int parcelBookingCalls = 0;
  int foodOrderCalls = 0;

  _FakeApiClient({
    this.authenticated = true,
    this.role = 'customer',
    this.restaurants = const [],
    this.foodItems = const [],
  });

  @override
  bool get hasSession => authenticated;

  @override
  String? get accessToken => null;

  @override
  Future<void> restoreSession() async {}

  @override
  Future<void> clearSession() async {}

  @override
  Future<BootstrapPayload> fetchBootstrap() async => BootstrapPayload(
    locations: _testLocations,
    vehicles: _testVehicles,
    restaurants: restaurants,
    foodItems: foodItems,
    charities: const [],
    offers: _testOffers,
    membershipPlans: _testPlans,
  );

  @override
  Future<List<FoodItem>> fetchFoodItems({String? restaurantId}) async =>
      restaurantId == null
      ? foodItems
      : foodItems.where((f) => f.restaurantId == restaurantId).toList();

  @override
  Future<List<Restaurant>> fetchDiscoverableRestaurants({
    double? lat,
    double? lng,
    String? sortBy,
    bool includeClosed = false,
  }) async {
    final approved = restaurants.where((r) => r.approvalStatus == 'approved');
    final filtered = approved.where((r) => includeClosed || r.isOpen);
    if (lat == null ||
        lng == null ||
        filtered.any((r) => r.lat == null || r.lng == null)) {
      return filtered.toList();
    }
    return filterRestaurantsByLocationCoverage(filtered.toList(), lat, lng);
  }

  @override
  Future<SriLankaLocation> reverseGeocode(double lat, double lng) async {
    if ((lat - 7.29).abs() < 0.2) {
      return SriLankaLocation(
        id: 'gps-kandy-peradeniya',
        name: 'Peradeniya Rd, Kandy',
        area: 'Peradeniya',
        city: 'Kandy',
        address: 'Peradeniya Rd, Kandy 20000',
        lat: lat,
        lng: lng,
      );
    }
    return SriLankaLocation(
      id: 'gps-bambalapitiya',
      name: 'Bambalapitiya Station',
      area: 'Colombo 04',
      city: 'Colombo',
      address: 'Marine Dr, Bambalapitiya, Colombo 04',
      lat: lat,
      lng: lng,
    );
  }

  @override
  Future<List<SriLankaLocation>> searchLocations(String query) async {
    final q = query.toLowerCase();
    return _testLocations
        .where(
          (l) =>
              l.name.toLowerCase().contains(q) ||
              l.city.toLowerCase().contains(q) ||
              l.address.toLowerCase().contains(q),
        )
        .toList();
  }

  @override
  Future<CustomerProfile> updateProfile({
    String? fullName,
    String? email,
    String? selectedLocationId,
  }) async {
    final base = await fetchProfile();
    base.selectedLocationId = selectedLocationId ?? base.selectedLocationId;
    return base;
  }

  @override
  Future<ActivityBooking> placeFoodOrder({
    required String restaurantId,
    required String deliveryAddress,
    double? deliveryLat,
    double? deliveryLng,
    required String paymentMethod,
    String? promoCode,
    String? idempotencyKey,
    String fulfillmentType = 'delivery',
    String? deliveryOption,
    String? driverInstructions,
    String? alternativeContact,
    String? treatForFriendName,
    String? treatForFriendPhone,
    required List<CartItem> cartItems,
  }) async {
    foodOrderCalls++;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    return ActivityBooking(
      id: 'ORD-SHELL-$foodOrderCalls',
      serviceType: 'Food Delivery',
      bookingMode: 'food',
      title: 'Order Placed',
      subtitle: '${cartItems.length} items',
      createdAt: 'Now',
      status: 'Confirmed',
      paymentMethod: paymentMethod,
      paymentStatus: 'Paid',
      pickupAddress: 'Restaurant',
      destinationAddress: deliveryAddress,
      subtotalLKR: 1200,
      deliveryOrServiceFeeLKR: 150,
      discountLKR: 0,
      totalPaidLKR: 1350,
      savingsEarnedLKR: 15,
      etaMins: 25,
      distanceKm: 2.0,
      progressStep: 1,
    );
  }

  @override
  Future<CustomerProfile> fetchProfile() async => CustomerProfile(
    accountId: 'ACCT-1',
    fullName: 'Fixture User',
    phone: '+94771234567',
    email: 'user@example.com',
    role: role,
    memberSince: '2026',
    monthsActive: 1,
    rating: 5.0,
    selectedLocationId: _testLocations.first.id,
    savedAddresses: [],
    bankAccounts: [],
    driverProfile: role == 'driver'
        ? DriverProfileInfo(
            id: 'drv-fixture',
            vehicleType: VehicleTypeId.tuktuk,
            vehicleName: 'Bajaj RE',
            plateNumber: 'WP ABC-1234',
            licenseNumber: 'DL-12345',
            isVerified: true,
            vehicleApproved: true,
            isOnline: false,
            isAvailable: true,
            operatingCity: 'Colombo',
            rating: 4.9,
            totalTrips: 12,
          )
        : null,
  );

  @override
  Future<Map<String, dynamic>> fetchDriverWallet() async => {
    'walletBalanceLKR': 1500,
    'pendingSavingsDebtLKR': 0,
    'netBalanceLKR': 1500,
    'weeklyEarnings': {
      'weekLabel': 'Nov 16 - Nov 22',
      'totalLKR': 4500,
      'tripsCount': 5,
      'todayTripsCount': 2,
      'todayEarningsLKR': 1800,
      'onlineSecondsToday': 600,
      'dailyBars': const [
        {'label': 'M', 'amountLKR': 1200},
        {'label': 'T', 'amountLKR': 1500},
        {'label': 'W', 'amountLKR': 0},
        {'label': 'T', 'amountLKR': 0},
        {'label': 'F', 'amountLKR': 1800},
        {'label': 'S', 'amountLKR': 0},
        {'label': 'S', 'amountLKR': 0},
      ],
    },
    'tripBreakdown': const [],
    'transactions': const [],
  };

  @override
  Future<Map<String, dynamic>> fetchMerchantRestaurant() async => {
    'restaurant': {
      'id': 'rest-fixture',
      'name': 'Fixture Colombo Kitchen',
      'tagline': 'Fresh Sri Lankan Meals',
      'city': 'Colombo',
      'address': 'Colombo 03',
      'lat': 6.9147,
      'lng': 79.8501,
      'rating': 4.8,
      'reviewCount': 42,
      'deliveryTimeMins': 25,
      'deliveryFeeLKR': 200,
      'distanceKm': 1.8,
      'isOpen': true,
      'storeStatus': 'OPEN',
      'approvalStatus': 'approved',
      'deliveryRadiusKm': 8.0,
      'minOrderLKR': 500,
      'prepTimeMins': 20,
      'contactPhone': '+94771234567',
      'featuredPromo': '',
      'cuisineTags': const ['Sri Lankan'],
      'bannerColor': '#16A34A',
      'illustrationType': 'kottu',
    },
  };

  @override
  Future<List<ActivityBooking>> fetchMerchantOrders({String? status}) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> fetchMerchantMenu() async => const [];

  @override
  Future<Map<String, dynamic>> fetchMerchantEarnings() async => {
    'restaurantId': 'rest-fixture',
    'restaurantName': 'Fixture Colombo Kitchen',
    'commissionPct': 15.0,
    'weeklyEarnings': {
      'weekLabel': 'Nov 16 - Nov 22',
      'totalLKR': 8500,
      'grossSalesLKR': 10000,
      'commissionLKR': 1500,
      'ordersCount': 4,
      'todayOrdersCount': 1,
      'todayEarningsLKR': 2125,
      'totalOrdersAllTime': 12,
      'rating': 4.8,
      'dailyBars': const [
        {'label': 'M', 'amountLKR': 2125},
        {'label': 'T', 'amountLKR': 2125},
        {'label': 'W', 'amountLKR': 2125},
        {'label': 'T', 'amountLKR': 2125},
        {'label': 'F', 'amountLKR': 0},
        {'label': 'S', 'amountLKR': 0},
        {'label': 'S', 'amountLKR': 0},
      ],
    },
    'orderBreakdown': const [
      {
        'id': 'ORD-GD-7001',
        'title': 'Fixture Colombo Kitchen',
        'paymentMethod': 'Card (PayHere)',
        'grossFoodLKR': 2500,
        'commissionLKR': 375,
        'netEarningsLKR': 2125,
      },
    ],
  };

  @override
  Future<ActivityBooking> createRideBooking({
    required String bookingMode,
    required bool isParcel,
    String tripType = 'one_way',
    String returnMode = 'wait_and_return',
    int waitMinutes = 0,
    required VehicleTypeId vehicleType,
    required String pickupAddress,
    required double pickupLat,
    required double pickupLng,
    String? destinationAddress,
    double? destLat,
    double? destLng,
    String? returnPickupAddress,
    double? returnPickupLat,
    double? returnPickupLng,
    String? returnDestinationAddress,
    double? returnDestLat,
    double? returnDestLng,
    String? returnScheduledAt,
    String? parcelNote,
    required String paymentMethod,
    String? promoCode,
    String? idempotencyKey,
  }) async {
    rideBookingCalls++;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return ActivityBooking(
      id: 'RID-CONF-$rideBookingCalls',
      serviceType: 'Ride Booking',
      bookingMode: bookingMode,
      title: 'Confirmed Ride',
      subtitle: '$pickupAddress -> ${destinationAddress ?? 'Flexible'}',
      createdAt: 'Now',
      status: 'Searching Driver',
      paymentMethod: paymentMethod,
      paymentStatus: 'Pending',
      pickupAddress: pickupAddress,
      destinationAddress: destinationAddress ?? 'Flexible Open Destination',
      subtotalLKR: 450,
      deliveryOrServiceFeeLKR: 0,
      discountLKR: 0,
      totalPaidLKR: 450,
      savingsEarnedLKR: 45,
      etaMins: 5,
      distanceKm: 5.0,
      progressStep: 1,
    );
  }

  @override
  Future<ActivityBooking> cancelBooking(
    String bookingId, {
    String? reason,
  }) async {
    return ActivityBooking(
      id: bookingId,
      serviceType: 'Ride Booking',
      bookingMode: 'p2p',
      title: 'Cancelled Ride',
      subtitle: reason ?? 'Cancelled',
      createdAt: 'Now',
      status: 'Cancelled',
      paymentMethod: 'Cash',
      paymentStatus: 'Cancelled',
      pickupAddress: 'Pickup',
      destinationAddress: 'Drop',
      subtotalLKR: 450,
      deliveryOrServiceFeeLKR: 0,
      discountLKR: 0,
      totalPaidLKR: 450,
      savingsEarnedLKR: 0,
      etaMins: 0,
      distanceKm: 5.0,
      progressStep: 0,
    );
  }

  @override
  Future<ActivityBooking> expandRideSearchVehicles(
    String bookingId,
    List<VehicleTypeId> vehicleTypes,
  ) async {
    return ActivityBooking(
      id: bookingId,
      serviceType: 'Ride Booking',
      bookingMode: 'p2p',
      title: 'Confirmed Ride',
      subtitle: 'Expanded search',
      createdAt: 'Now',
      status: 'Searching',
      paymentMethod: 'Cash',
      paymentStatus: 'Pending',
      pickupAddress: 'Pickup',
      destinationAddress: 'Drop',
      subtotalLKR: 450,
      deliveryOrServiceFeeLKR: 0,
      discountLKR: 0,
      totalPaidLKR: 450,
      savingsEarnedLKR: 45,
      etaMins: 5,
      distanceKm: 5.0,
      progressStep: 1,
    );
  }

  @override
  Future<Map<String, dynamic>> createParcelBooking({
    required VehicleTypeId vehicleType,
    required String senderName,
    required String senderPhone,
    required String pickupAddress,
    required double pickupLat,
    required double pickupLng,
    required String recipientName,
    required String recipientPhone,
    required String destinationAddress,
    required double destLat,
    required double destLng,
    required int parcelCount,
    required double weightKg,
    required String paymentMethod,
    String? promoCode,
    String? idempotencyKey,
    String deliveryType = 'instant',
    String parcelDirection = 'send',
    List<String>? itemTypes,
    String payerSide = 'sender',
    bool proofOfDeliveryRequired = false,
    String? parcelNote,
    List<Map<String, dynamic>>? additionalDrops,
  }) async {
    parcelBookingCalls++;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return {
      'booking': {
        'id': 'PCL-CONF-$parcelBookingCalls',
        'serviceType': 'Parcel Delivery',
        'bookingMode': 'p2p',
        'title': 'Courier · ${vehicleType.name}',
        'subtitle': '$pickupAddress -> $destinationAddress',
        'createdAt': 'Now',
        'status': 'Searching Driver',
        'paymentMethod': paymentMethod,
        'paymentStatus': 'Pending',
        'pickupAddress': pickupAddress,
        'destinationAddress': destinationAddress,
        'subtotalLKR': 500,
        'deliveryOrServiceFeeLKR': 80,
        'discountLKR': 0,
        'totalPaidLKR': 580,
        'savingsEarnedLKR': 58,
        'etaMins': 6,
        'distanceKm': 5.0,
        'progressStep': 1,
        'parcelDetails': {
          'parcelCount': parcelCount,
          'weightKg': weightKg,
          'senderName': senderName,
          'senderPhone': senderPhone,
          'recipientName': recipientName,
          'recipientPhone': recipientPhone,
        },
      },
      'pickupOtp': '1122',
      'deliveryOtp': '3344',
    };
  }

  @override
  Future<List<ActivityBooking>> fetchBookings({String? status}) async => [];

  @override
  Future<SavingsSummaryResponse> fetchSavingsSummary() async =>
      const SavingsSummaryResponse(
        currentYearMonth: '2026-11',
        totalBalanceLKR: 0,
        currentMonthSavedLKR: 0,
        totalWithdrawnLKR: 0,
        totalDonatedLKR: 0,
        transactions: [],
      );

  @override
  Future<List<NearbyDriver>> fetchNearbyDrivers({
    required double lat,
    required double lng,
    double radiusKm = 5,
    String? vehicleType,
  }) async => [];

  @override
  Future<RideEstimateResponse> estimateRide({
    required double originLat,
    required double originLng,
    required double destLat,
    required double destLng,
    bool isParcel = false,
    String tripType = 'one_way',
    String returnMode = 'wait_and_return',
    int waitMinutes = 0,
    double? returnOriginLat,
    double? returnOriginLng,
    double? returnDestLat,
    double? returnDestLng,
  }) async => RideEstimateResponse(
    tripType: tripType,
    distanceKm: tripType == 'return' ? 10.0 : 5.0,
    outboundDistanceKm: 5.0,
    returnDistanceKm: tripType == 'return' ? 5.0 : 0.0,
    estimatedMinutes: tripType == 'return' ? 30 : 15,
    routeSource: 'fixture',
    polyline: const [],
    estimates: const [],
  );

  @override
  Future<Map<String, dynamic>> fetchDriverRequests({
    double? lat,
    double? lng,
  }) async => {'offers': []};
}

class _CountingEstimateApiClient extends _FakeApiClient {
  int estimateCalls = 0;

  @override
  Future<RideEstimateResponse> estimateRide({
    required double originLat,
    required double originLng,
    required double destLat,
    required double destLng,
    bool isParcel = false,
    String tripType = 'one_way',
    String returnMode = 'wait_and_return',
    int waitMinutes = 0,
    double? returnOriginLat,
    double? returnOriginLng,
    double? returnDestLat,
    double? returnDestLng,
  }) {
    estimateCalls++;
    return super.estimateRide(
      originLat: originLat,
      originLng: originLng,
      destLat: destLat,
      destLng: destLng,
      isParcel: isParcel,
      tripType: tripType,
      returnMode: returnMode,
      waitMinutes: waitMinutes,
    );
  }
}

void main() {
  SharedPreferences.setMockInitialValues({});

  testWidgets(
    'PickDropView re-requests its server quote when admin settings change (catalogRevision / savings %)',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final api = _CountingEstimateApiClient();
      Widget build({required int revision, required double ridePct}) =>
          MaterialApp(
            home: Scaffold(
              body: PickDropView(
                initialMode: 'p2p',
                initialIsParcel: false,
                locations: _testLocations,
                currentLocation: _testLocations.first,
                vehicles: _testVehicles,
                apiClient: api,
                catalogRevision: revision,
                rideSavingsPct: ridePct,
                onBookingCreated: (_) {},
                onBackHome: () {},
                onGoToActivity: () {},
              ),
            ),
          );
      await tester.pumpWidget(build(revision: 0, ridePct: 10));
      await tester.pumpAndSettle();
      final before = api.estimateCalls;

      await tester.pumpWidget(build(revision: 1, ridePct: 20));
      await tester.pumpAndSettle();
      expect(api.estimateCalls, greaterThan(before));

      final afterChange = api.estimateCalls;
      await tester.pumpWidget(build(revision: 1, ridePct: 20));
      await tester.pumpAndSettle();
      expect(api.estimateCalls, afterChange);
    },
  );

  testWidgets('GoDudeApp unauthenticated launch displays OTP Sign-In screen', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      GoDudeApp(apiClient: _FakeApiClient(authenticated: false)),
    );
    await tester.pumpAndSettle();
    expect(find.text('GO'), findsWidgets);
    expect(find.text('dUDe'), findsWidgets);
    expect(find.text('Driver Partner'), findsNothing);
  });

  testWidgets(
    'Homepage renders 4 core services: Food Delivery, Pick & Drop, Ride Booking, Savings & Deals',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(GoDudeApp(apiClient: _FakeApiClient()));
      await tester.pumpAndSettle();

      expect(find.text('Food\nDelivery'), findsWidgets);
      expect(find.text('Pick &\nDrop'), findsWidgets);
      expect(find.text('Ride\nBooking'), findsWidgets);
      expect(find.text('Savings &\nDeals'), findsWidgets);
    },
  );

  testWidgets(
    'LiveRouteMap renders Live GPS badge and route summary without Demo GPS',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LiveRouteMap(
              origin: _testLocations[0],
              destination: _testLocations[1],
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
    },
  );

  testWidgets(
    'Navigating to Pick & Drop displays vehicle options and payment selector',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(500, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(GoDudeApp(apiClient: _FakeApiClient()));
      await tester.pumpAndSettle();

      final rideBookingCard = find.text('Ride\nBooking');
      expect(rideBookingCard, findsWidgets);
      await tester.tap(rideBookingCard.first);
      await tester.pumpAndSettle();

      // Step 1: Full-screen Map Home with Later, One way / Return trip*, PICKUP & DROP
      expect(find.byType(LiveRouteMap), findsWidgets);
      expect(find.text('Later'), findsOneWidget);
      expect(find.text('One way'), findsOneWidget);
      expect(find.text('Return trip*'), findsOneWidget);
      expect(find.text('PICKUP'), findsOneWidget);
      expect(find.text('DROP'), findsOneWidget);
      expect(find.text('Where are you going?'), findsOneWidget);
      expect(find.text('Passenger Ride'), findsNothing);
      expect(find.text('Courier / Parcel'), findsNothing);

      // Step 2: Tapping DROP opens Location Search with "Book for a friend" & Skip
      await tester.tap(find.byKey(const ValueKey('ride_step1_drop_row')));
      await tester.pumpAndSettle();
      expect(find.text('Book for a friend'), findsOneWidget);
      expect(find.text('Skip'), findsOneWidget);

      // Step 3: Tapping Skip (or selecting a place) opens Route & Vehicle Selection
      await tester.tap(find.byKey(const ValueKey('ride_step2_skip_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Tuk'), findsWidgets);
      expect(find.text('Bike'), findsWidgets);
      expect(find.text('Flex'), findsWidgets);
      // Ride Booking shows clean actual fare only (no strikethrough or savings banner)
      expect(find.textContaining('You are saving'), findsNothing);
      expect(find.textContaining('Save LKR'), findsNothing);
      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('Add note'), findsOneWidget);
      expect(find.text('Add Promo'), findsOneWidget);
      expect(find.text('Book Now'), findsOneWidget);

      // Tapping Cash opens payment method selector (Cash, Card (PayHere), LankaPay QR)
      await tester.tap(find.text('Cash'));
      await tester.pumpAndSettle();
      expect(find.text('Select Payment Method'), findsOneWidget);
      expect(find.text('Card (PayHere)'), findsOneWidget);
      expect(find.text('LankaPay QR'), findsOneWidget);
    },
  );

  testWidgets(
    'Offers tab renders Browse Offers and Merchant Portal without errors',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(GoDudeApp(apiClient: _FakeApiClient()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Offers'));
      await tester.pumpAndSettle();

      expect(find.text('Exclusive Offers & Deals'), findsOneWidget);
      expect(find.text('Browse Offers'), findsOneWidget);
      expect(find.text('Claim Voucher'), findsWidgets);

      await tester.tap(find.text('Merchant Portal & Ad Plans'));
      await tester.pumpAndSettle();

      expect(find.text('GO DUDE Merchant Advertising Plans'), findsOneWidget);
      expect(find.text('Submit Offer for Admin Approval'), findsOneWidget);
    },
  );

  testWidgets(
    'Customer App hides Driver Partner option on auth and profile screens',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AuthView(
            apiClient: ApiClient(),
            onAuthenticated: () {},
            isPartnerApp: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Driver Partner'), findsNothing);
      expect(find.text('Restaurant Partner'), findsNothing);

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        GoDudeApp(
          key: const ValueKey('customer-authed'),
          apiClient: _FakeApiClient(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();

      expect(find.text('Switch to Driver Partner Mode'), findsNothing);
    },
  );

  testWidgets(
    'Partner App enforces strict Driver vs Restaurant portal isolation with dedicated tabs',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AuthView(
            apiClient: ApiClient(),
            onAuthenticated: () {},
            isPartnerApp: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Step 1: Language -> Step 2: Welcome -> Step 3: Your number (shows Driver & Restaurant Partner roles)
      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auth_get_started_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Driver Partner'), findsOneWidget);
      expect(find.text('Restaurant Partner'), findsOneWidget);

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Driver login: sees PickMe/Uber video 5 Driver tabs ONLY (Home, Discover, Earnings, Inbox, Menu; NO Restaurant controls)
      await tester.pumpWidget(
        GoDudePartnerApp(
          key: const ValueKey('partner-driver-only'),
          apiClient: _FakeApiClient(role: 'driver'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Discover'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(GlassFloatingNavBar),
          matching: find.text('Earnings'),
        ),
        findsOneWidget,
      );
      expect(find.text('Inbox'), findsOneWidget);
      expect(find.text('Menu'), findsOneWidget);
      expect(find.text('Orders'), findsNothing);

      // Tapping Driver Discover tab opens Discover empty/opportunities view
      await tester.tap(find.text('Discover'));
      await tester.pumpAndSettle();
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text('Promotions'), findsOneWidget);

      // Tapping Driver Earnings tab opens dedicated Earnings & Wallet view
      await tester.tap(
        find.descendant(
          of: find.byType(GlassFloatingNavBar),
          matching: find.text('Earnings'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Earnings & Wallet'), findsOneWidget);

      // Driver Menu tab opens structured Menu (and MUST NOT expose Restaurant switching)
      await tester.tap(find.text('Menu'));
      await tester.pumpAndSettle();
      expect(find.text('Need Both Driver & Restaurant?'), findsNothing);
      expect(find.text('Vehicle, Licence & Verification'), findsOneWidget);
      expect(find.text('Trip & Delivery Preferences'), findsOneWidget);
      expect(find.text('Trip History'), findsOneWidget);

      // Merchant login: sees Restaurant tabs ONLY (Orders, Menu, Earnings, Account; NO Driver controls)
      await tester.pumpWidget(
        GoDudePartnerApp(
          key: const ValueKey('partner-merchant-only'),
          apiClient: _FakeApiClient(role: 'merchant'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Orders'), findsOneWidget);
      expect(find.text('Menu'), findsOneWidget);
      expect(find.text('Earnings'), findsOneWidget);
      expect(find.text('Account'), findsOneWidget);
      expect(find.text('Drive'), findsNothing);
      expect(find.text('Trips'), findsNothing);

      await tester.tap(find.text('Earnings'));
      await tester.pumpAndSettle();
      expect(find.text('Restaurant Earnings'), findsOneWidget);
      expect(find.text('LKR 8,500.00'), findsOneWidget);

      await tester.tap(find.text('Account'));
      await tester.pumpAndSettle();
      expect(find.text('Need Both Driver & Restaurant?'), findsNothing);
      expect(find.text('Store Profile & Delivery Settings'), findsOneWidget);

      // Legacy 'partner' role cannot unlock cross-portal access
      await tester.pumpWidget(
        GoDudePartnerApp(
          key: const ValueKey('partner-restricted-legacy'),
          apiClient: _FakeApiClient(role: 'partner'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Portal Access Restricted'), findsOneWidget);
    },
  );

  testWidgets(
    'Customer App hides closed restaurants (isOpen: false) and shows open ones',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const openRest = Restaurant(
        id: 'rest-open',
        name: 'Open Kitchen Colombo',
        tagline: 'Fresh Kottu',
        city: 'Colombo',
        address: 'Galle Rd',
        rating: 4.8,
        reviewCount: 40,
        deliveryTimeMins: 20,
        deliveryFeeLKR: 120,
        distanceKm: 1.5,
        isOpen: true,
        cuisineTags: ['Sri Lankan'],
        bannerColor: '#16A34A',
        illustrationType: 'kottu',
      );
      const closedRest = Restaurant(
        id: 'rest-closed',
        name: 'Closed Night Kitchen',
        tagline: 'Closed Now',
        city: 'Colombo',
        address: 'Duplication Rd',
        rating: 4.9,
        reviewCount: 99,
        deliveryTimeMins: 25,
        deliveryFeeLKR: 150,
        distanceKm: 2.0,
        isOpen: false,
        cuisineTags: ['Seafood'],
        bannerColor: '#0F172A',
        illustrationType: 'seafood',
      );

      await tester.pumpWidget(
        GoDudeApp(
          key: const ValueKey('customer-open-filter'),
          apiClient: _FakeApiClient(restaurants: const [openRest, closedRest]),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Open Kitchen Colombo'), findsOneWidget);
      expect(find.text('Closed Night Kitchen'), findsOneWidget);
      expect(find.text('Closed'), findsWidgets);
      expect(find.text('See All (2)'), findsOneWidget);
    },
  );

  test('AppConfig loads API_BASE_URL and GOOGLE_MAPS_API_KEY strictly from app.env', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await AppConfig.load();
    expect(AppConfig.apiBaseUrl, startsWith('http'));
    expect(AppConfig.googleMapsApiKey, startsWith('AIza'));
  });

  testWidgets(
    'AuthView renders Google sign-in and switches EN / Tamil / Sinhala live',
    (WidgetTester tester) async {
      await LocaleController.instance.setLanguage(AppLanguage.en);
      addTearDown(() {
        LocaleController.instance.setLanguage(AppLanguage.en);
      });

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: AnimatedBuilder(
            animation: LocaleController.instance,
            builder: (_, _) =>
                AuthView(apiClient: ApiClient(), onAuthenticated: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1: Select Language splash screen
      expect(find.text('Select your language'), findsOneWidget);
      expect(find.text('English'), findsOneWidget);
      expect(find.text('සිංහල'), findsOneWidget);
      expect(find.text('தமிழ்'), findsOneWidget);

      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();

      // Step 2: Welcome screen with Get started
      expect(find.text('Get started'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('auth_get_started_btn')));
      await tester.pumpAndSettle();

      // Step 3: Your number + Google sign-in + live language switching
      expect(find.text('Your number'), findsWidgets);
      expect(find.text('Continue with Google'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('auth_lang_pill_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('தமிழ்'));
      await tester.pumpAndSettle();
      expect(find.text('Google மூலம் தொடரவும்'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('auth_lang_pill_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('සිංහල'));
      await tester.pumpAndSettle();
      expect(find.text('Google ගිණුමෙන් පිවිසෙන්න'), findsOneWidget);
    },
  );

  testWidgets(
    'ActivityView renders Passenger Ride Rider Assigned, Arrived, and On the Way banners',
    (WidgetTester tester) async {
      final assignedRide = ActivityBooking(
        id: 'RID-GD-189208',
        serviceType: 'Ride Booking',
        bookingMode: 'p2p',
        title: 'Ride · Scooter / Bike',
        subtitle: '128 Hospital Rd → Manipay',
        createdAt: 'Nov 17, 2:35 PM',
        status: 'Rider Assigned',
        paymentMethod: 'Cash',
        paymentStatus: 'Paid (Verified)',
        pickupAddress: '128 Hospital Rd, Jaffna 40000',
        pickupLat: 9.6615,
        pickupLng: 80.0255,
        destinationAddress: 'Manipay, Jaffna',
        destLat: 9.7294,
        destLng: 79.9922,
        vehicleType: 'bike',
        subtotalLKR: 642,
        deliveryOrServiceFeeLKR: 0,
        discountLKR: 0,
        totalPaidLKR: 642,
        savingsEarnedLKR: 64,
        etaMins: 4,
        distanceKm: 9.18,
        driverOrRider: const DriverOrRider(
          id: 'drv-1',
          name: 'Suresh Kumar',
          phone: '+94765546793',
          vehicleName: 'Blue Scooter',
          plateNumber: 'NP ABG-9234',
          rating: 4.9,
          lat: 9.6742,
          lng: 80.0294,
        ),
        itemsSummary: const ['Mode: Point-to-Point (9.18 km, ~15 mins)'],
        progressStep: 3,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ActivityView(
              bookings: [assignedRide],
              currentLocation: _testLocations.first,
              onCancelBooking: (_) {},
              onBookNewService: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('RID-GD-189208'), findsOneWidget);
      expect(find.text('Rider Assigned'), findsOneWidget);
      expect(
        find.textContaining('Driver Assigned · Heading to pickup'),
        findsOneWidget,
      );
      expect(find.textContaining('Suresh Kumar'), findsOneWidget);
    },
  );

  testWidgets(
    'Partner History (isPartnerMode) hides Active customer Cancel & Refund card and hides Order Food / Book Ride buttons',
    (WidgetTester tester) async {
      final activeRide = ActivityBooking(
        id: 'RID-GD-ACTIVE1',
        serviceType: 'Ride Booking',
        bookingMode: 'p2p',
        title: 'Ride · Scooter / Bike',
        subtitle: 'Jaffna → Nallur',
        createdAt: 'Nov 17, 7:30 PM',
        status: 'On the Way',
        paymentMethod: 'Cash',
        paymentStatus: 'Paid (Verified)',
        pickupAddress: 'Jaffna Town',
        pickupLat: 9.6615,
        pickupLng: 80.0255,
        destinationAddress: 'Nallur Kovil',
        destLat: 9.6744,
        destLng: 80.0294,
        vehicleType: 'bike',
        subtotalLKR: 320,
        deliveryOrServiceFeeLKR: 0,
        discountLKR: 0,
        totalPaidLKR: 320,
        savingsEarnedLKR: 32,
        etaMins: 4,
        distanceKm: 2.2,
        itemsSummary: const ['Mode: Point-to-Point'],
        progressStep: 4,
      );

      final completedRide = ActivityBooking(
        id: 'RID-GD-DONE1',
        serviceType: 'Ride Booking',
        bookingMode: 'p2p',
        title: 'Ride · Tuk-Tuk',
        subtitle: 'Jaffna → Manipay',
        createdAt: 'Nov 17, 6:00 PM',
        status: 'Completed',
        paymentMethod: 'Cash',
        paymentStatus: 'Paid (Verified)',
        pickupAddress: 'Jaffna Town',
        destinationAddress: 'Manipay',
        vehicleType: 'tuktuk',
        subtotalLKR: 642,
        deliveryOrServiceFeeLKR: 0,
        discountLKR: 0,
        totalPaidLKR: 642,
        savingsEarnedLKR: 64,
        etaMins: 0,
        distanceKm: 9.2,
        itemsSummary: const ['Mode: Point-to-Point'],
        progressStep: 5,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ActivityView(
              bookings: [activeRide, completedRide],
              currentLocation: _testLocations.first,
              isPartnerMode: true,
              onCancelBooking: (_) {},
              onBookNewService: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Active ride card and Cancel & Refund must NOT appear in Partner History
      expect(find.text('RID-GD-ACTIVE1'), findsNothing);
      expect(find.text('Cancel & Refund'), findsNothing);
      expect(find.text('Active (0)'), findsNothing);
      expect(find.text('Partner Trip History'), findsOneWidget);
      expect(find.text('RID-GD-DONE1'), findsOneWidget);

      // Switch to Cancelled (empty) -> Order Food & Book Ride must NOT appear
      await tester.tap(find.text('Cancelled'));
      await tester.pumpAndSettle();
      expect(find.text('No bookings found under this filter'), findsOneWidget);
      expect(find.text('Order Food'), findsNothing);
      expect(find.text('Book Ride'), findsNothing);
    },
  );

  testWidgets(
    'DriverModeView uses automatic GPS status without manual Operating City dropdown',
    (WidgetTester tester) async {
      final profile = CustomerProfile(
        id: 'u-drv',
        accountId: 'GD-DRV-01',
        fullName: 'Kugan Jaffna',
        phone: '+94771234567',
        email: 'kugan@godude.lk',
        memberSince: '2026-11',
        monthsActive: 1,
        rating: 4.9,
        ridesAndCourierCount: 5,
        selectedLocationId: 'loc-kollupitiya',
        savedAddresses: const [],
        bankAccounts: const [],
        notificationsEnabled: true,
        locationConsentEnabled: true,
        role: 'driver',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DriverModeView(
              apiClient: ApiClient(),
              socketService: SocketService(),
              locationService: LocationService(),
              profile: profile,
              locations: _testLocations,
              onProfileUpdated: () {},
              onBackHome: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Operating City / GPS Hub'), findsNothing);
      expect(find.text('Vehicle Category'), findsOneWidget);
    },
  );

  testWidgets(
    'ActivityView shows noDriverReason banner and Retry Driver Search button',
    (WidgetTester tester) async {
      final searchingRide = ActivityBooking(
        id: 'RID-GD-NODRV',
        serviceType: 'Ride Booking',
        bookingMode: 'p2p',
        title: 'Ride · Scooter / Bike',
        subtitle: 'Jaffna → Nallur',
        createdAt: 'Nov 17, 8:00 PM',
        status: 'Searching',
        paymentMethod: 'Cash',
        paymentStatus: 'Pending Collection',
        pickupAddress: 'Jaffna Town',
        destinationAddress: 'Nallur',
        vehicleType: 'bike',
        subtotalLKR: 180,
        deliveryOrServiceFeeLKR: 0,
        discountLKR: 0,
        totalPaidLKR: 180,
        savingsEarnedLKR: 18,
        etaMins: 4,
        distanceKm: 2.0,
        progressStep: 1,
        searchRadiusKm: 20,
        noDriverReason: 'No eligible bike drivers found within 20 km.',
      );

      String? retriedId;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ActivityView(
              bookings: [searchingRide],
              currentLocation: _testLocations.first,
              onCancelBooking: (_) {},
              onRetryDispatch: (id) async => retriedId = id,
              onBookNewService: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.text('No eligible bike drivers found within 20 km.'),
        findsOneWidget,
      );
      expect(find.text('Retry Driver Search'), findsOneWidget);

      await tester.ensureVisible(find.text('Retry Driver Search'));
      await tester.tap(find.text('Retry Driver Search'));
      await tester.pump();
      expect(retriedId, 'RID-GD-NODRV');
    },
  );

  testWidgets(
    'FoodsView renders promo price & surfaces checkout errors clearly',
    (WidgetTester tester) async {
      const rest = Restaurant(
        id: 'rest-ui-1',
        name: 'Nallur Heritage Kitchen',
        tagline: 'Northern Sri Lankan Flavors',
        city: 'Jaffna',
        address: 'Temple Rd, Nallur',
        lat: 9.6742,
        lng: 80.0294,
        rating: 4.8,
        reviewCount: 42,
        deliveryTimeMins: 25,
        deliveryFeeLKR: 180,
        distanceKm: 1.5,
        isOpen: true,
        cuisineTags: ['Rice', 'Kottu'],
        bannerColor: '#16A34A',
        illustrationType: 'kottu',
      );
      const dish = FoodItem(
        id: 'dish-ui-1',
        restaurantId: 'rest-ui-1',
        name: 'Nallur Promo Kottu',
        category: 'Kottu',
        description: 'Spicy mutton kottu',
        priceLKR: 1600,
        promoPriceLKR: 1300,
        largePriceDeltaLKR: 300,
        prepTimeMins: 15,
        calories: 700,
        illustrationType: 'kottu',
        availableAddons: [],
      );
      final cartItem = CartItem(
        cartItemId: 'dish-ui-1-Regular-Medium Spicy-',
        foodItem: dish,
        restaurantId: rest.id,
        restaurantName: rest.name,
        quantity: 1,
        portion: 'Regular',
        spiceLevel: 'Medium Spicy',
        selectedAddons: const [],
        specialInstructions: '',
        unitTotalLKR: 1300,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FoodsView(
              initialRestaurantId: rest.id,
              restaurants: const [rest],
              foodItems: const [dish],
              cart: [cartItem],
              offers: _testOffers,
              currentLocation: _testLocations.first,
              profile: CustomerProfile(
                id: 'u1',
                accountId: 'GD-1',
                fullName: 'Kavi',
                phone: '+94770000001',
                email: 'kavi@godude.lk',
                role: 'customer',
                memberSince: '2026-11',
                monthsActive: 1,
                rating: 4.9,
                selectedLocationId: 'loc-kollupitiya',
                savedAddresses: const [],
                bankAccounts: const [],
                notificationsEnabled: true,
                locationConsentEnabled: true,
                foodOrdersCount: 0,
                ridesAndCourierCount: 0,
              ),
              onAddToCart: (_) {},
              onUpdateCartQuantity: (_, _) {},
              onClearCart: () {},
              onApplyOffer: (_) {},
              onPlaceFoodOrder:
                  ({
                    required String restaurantId,
                    required String deliveryAddress,
                    required String paymentMethod,
                    required List<CartItem> cartItems,
                    double? deliveryLat,
                    double? deliveryLng,
                    String? promoCode,
                    String? idempotencyKey,
                  }) async {
                    throw Exception('Minimum order is LKR 1500');
                  },
              onBackHome: () {},
              onGoToActivity: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      // Strike-through & promo price shown on menu dish
      expect(find.text('LKR 1,300'), findsWidgets);
      expect(find.text('LKR 1,600'), findsOneWidget);

      // Open My Cart via floating two-tone PickMe cart bar
      await tester.tap(find.textContaining('View Cart'));
      await tester.pump();
      expect(find.text('My Cart'), findsOneWidget);

      // Step 1: Confirm delivery location map -> Confirm -> Skip Save Address
      await tester.tap(find.byKey(const ValueKey('food_checkout_review_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Confirm your location'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('food_confirm_pin_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Save your address details'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('food_save_address_skip_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
      );
      await tester.pump();
      expect(find.text('Minimum order is LKR 1500'), findsWidgets);
    },
  );

  testWidgets(
    'ActivityView hides Cancel after Food Delivery pickup and shows dual rating & Order Again on delivery',
    (WidgetTester tester) async {
      final onTheWayFood = ActivityBooking(
        id: 'ORD-GD-OTW',
        serviceType: 'Food Delivery',
        bookingMode: 'food',
        title: 'Jaffna Kitchen',
        subtitle: '2x Mutton Kottu',
        createdAt: 'Nov 18, 12:00 PM',
        status: 'On the Way',
        paymentMethod: 'Card (PayHere)',
        paymentStatus: 'Paid (Verified)',
        pickupAddress: 'Hospital Rd, Jaffna',
        destinationAddress: 'Nallur',
        subtotalLKR: 2400,
        deliveryOrServiceFeeLKR: 150,
        discountLKR: 0,
        totalPaidLKR: 2550,
        savingsEarnedLKR: 255,
        etaMins: 12,
        distanceKm: 2.5,
        progressStep: 4,
        foodLineItems: const [
          {
            'foodItemId': 'f1',
            'name': 'Mutton Kottu',
            'portion': 'Regular',
            'quantity': 2,
            'addonNames': ['Extra Gravy'],
            'lineTotalLKR': 2400,
          },
        ],
      );

      final deliveredFood = ActivityBooking(
        id: 'ORD-GD-DONE',
        serviceType: 'Food Delivery',
        bookingMode: 'food',
        title: 'Galle Eats',
        subtitle: '1x Lamprais',
        createdAt: 'Nov 18, 1:00 PM',
        status: 'Delivered',
        paymentMethod: 'Cash',
        paymentStatus: 'Collected',
        pickupAddress: 'Galle Fort',
        destinationAddress: 'Unawatuna',
        subtotalLKR: 1200,
        deliveryOrServiceFeeLKR: 120,
        discountLKR: 0,
        totalPaidLKR: 1320,
        savingsEarnedLKR: 132,
        etaMins: 0,
        distanceKm: 3.1,
        progressStep: 5,
      );

      String? reorderedId;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ActivityView(
              bookings: [onTheWayFood, deliveredFood],
              currentLocation: _testLocations.first,
              onCancelBooking: (_) {},
              onRateFoodBooking: (_, _, {int? restaurantRating}) {},
              onReorderFoodOrder: (b) => reorderedId = b.id,
              onBookNewService: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Cancel & Refund'), findsNothing);
      expect(
        find.textContaining('2x Mutton Kottu (Regular) + Extra Gravy'),
        findsOneWidget,
      );
      expect(find.text('Rate Food & Kitchen:'), findsOneWidget);
      expect(find.text('Rate Delivery Rider:'), findsOneWidget);
      expect(find.text('Order Again'), findsOneWidget);

      await tester.ensureVisible(find.text('Order Again'));
      await tester.tap(find.text('Order Again'));
      await tester.pump();
      expect(reorderedId, 'ORD-GD-DONE');
    },
  );

  testWidgets(
    'PickDropView renders PickMe-style Parcel Delivery flow (Delivery Type -> Send/Receive -> Hub -> Stop Details -> Item Type)',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PickDropView(
              key: const ValueKey('parcel-booking-test-view'),
              initialMode: 'p2p',
              initialIsParcel: true,
              locations: _testLocations,
              currentLocation: _testLocations.first,
              vehicles: _testVehicles,
              profile: CustomerProfile(
                accountId: 'CUST-P1',
                fullName: 'Kasun Perera',
                phone: '+94771234567',
                email: 'kasun@godude.lk',
                role: 'customer',
                memberSince: '2026',
                monthsActive: 1,
                rating: 5.0,
                selectedLocationId: 'loc-kollupitiya',
                savedAddresses: const [],
                bankAccounts: const [],
              ),
              onBookingCreated: (_) {},
              onBackHome: () {},
              onGoToActivity: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Screen 1: Pick a delivery type
      expect(find.text('Pick a delivery type'), findsOneWidget);
      expect(find.text('Express'), findsOneWidget);
      expect(find.text('Courier'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('parcel_type_instant_btn')));
      await tester.pumpAndSettle();

      // Screen 2: "I want to: Send | Receive" modal
      expect(find.text('I want to'), findsOneWidget);
      expect(find.text('Send'), findsWidgets);
      expect(find.text('Receive'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('parcel_dir_send_btn')));
      await tester.pumpAndSettle();

      // Screen 3: Parcel Hub
      expect(
        find.text('Where to pick up and drop your parcel?'),
        findsOneWidget,
      );
      expect(find.text('Maximum of 3 drop points per order'), findsOneWidget);
      expect(find.text('Item type'), findsOneWidget);
      expect(find.text('Who pays for the delivery?'), findsOneWidget);

      // Screen 4: Drop 1 details -> Location -> Confirm Address -> Contact -> POD -> Done
      await tester.tap(find.byKey(const ValueKey('parcel_hub_drop_0_row')));
      await tester.pumpAndSettle();
      expect(find.text('Drop 1 details'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('parcel_stop_set_location_btn')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Location'), findsOneWidget);
      await tester.tap(find.text(_testLocations.last.name).first);
      await tester.pumpAndSettle();
      expect(find.text('Confirm Address'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('parcel_confirm_address_btn')));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('parcel_stop_set_contact_btn')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_contact_create_new')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('parcel_contact_name_input')),
        'Kamal Perera',
      );
      await tester.enterText(
        find.byKey(const ValueKey('parcel_contact_phone_input')),
        '0777654321',
      );
      await tester.tap(find.byKey(const ValueKey('parcel_contact_done_btn')));
      await tester.pumpAndSettle();

      // Proof of Delivery popup
      await tester.tap(find.byKey(const ValueKey('parcel_stop_pod_tile')));
      await tester.pumpAndSettle();
      expect(find.textContaining('proof of delivery (POD)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('parcel_pod_okay_btn')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('parcel_stop_done_btn')));
      await tester.pumpAndSettle();

      // Screen 5: Select item type (Groceries)
      await tester.tap(find.byKey(const ValueKey('parcel_hub_item_type_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Select item type'), findsOneWidget);
      await tester.tap(find.text('Groceries'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_item_type_next_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Groceries'), findsOneWidget);
      expect(find.text('Kamal Perera'), findsWidgets);
    },
  );

  testWidgets(
      'ActivityView renders structured parcelDetails, hides Cancel after pickup, and offers Rebook Parcel',
      (WidgetTester tester) async {
    final inTransitParcel = ActivityBooking(
      id: 'PAR-GD-TRANSIT',
      serviceType: 'Parcel Delivery',
      bookingMode: 'p2p',
      title: 'Courier · Three-Wheeler',
      subtitle: 'Jaffna → Nallur',
      createdAt: 'Nov 18, 2:00 PM',
      status: 'On the Way',
      paymentMethod: 'Card (PayHere)',
      paymentStatus: 'Paid (Verified)',
      pickupAddress: 'Hospital Rd, Jaffna',
      destinationAddress: 'Nallur Temple Rd',
      subtotalLKR: 300,
      deliveryOrServiceFeeLKR: 120,
      discountLKR: 0,
      totalPaidLKR: 420,
      savingsEarnedLKR: 42,
      etaMins: 8,
      distanceKm: 2.3,
      progressStep: 4,
      parcelDetails: const {
        'parcelCount': 1,
        'weightKg': 4.5,
        'senderName': 'Kasun',
        'senderPhone': '+94771234567',
        'recipientName': 'Nimal',
        'recipientPhone': '+94719876543',
      },
    );

      final doneParcel = ActivityBooking(
        id: 'PAR-GD-DONE',
        serviceType: 'Parcel Delivery',
        bookingMode: 'p2p',
        title: 'Courier · Bike',
        subtitle: 'Kollupitiya → Bambalapitiya',
        createdAt: 'Nov 18, 1:00 PM',
        status: 'Delivered',
        paymentMethod: 'Cash',
        paymentStatus: 'Paid (Verified)',
        pickupAddress: 'Kollupitiya',
        destinationAddress: 'Bambalapitiya',
        subtotalLKR: 200,
        deliveryOrServiceFeeLKR: 80,
        discountLKR: 0,
        totalPaidLKR: 280,
        savingsEarnedLKR: 28,
        etaMins: 0,
        distanceKm: 1.8,
        progressStep: 5,
      );

      String? rebookedId;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ActivityView(
              bookings: [inTransitParcel, doneParcel],
              currentLocation: _testLocations.first,
              onCancelBooking: (_) {},
              onRebookParcelOrder: (b) => rebookedId = b.id,
              onBookNewService: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

    expect(find.text('Cancel & Refund'), findsNothing);
    expect(find.textContaining('Parcel: 1x · 4.5 kg'), findsOneWidget);
    expect(find.text('Rebook Parcel'), findsOneWidget);

      await tester.ensureVisible(find.text('Rebook Parcel'));
      await tester.tap(find.text('Rebook Parcel'));
      await tester.pump();
      expect(rebookedId, 'PAR-GD-DONE');
    },
  );

  testWidgets(
    'Glassmorphism theme toggle switches Light/Dark Frost Mode & renders cleanly on narrow 320px phones',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({'godude_access_token': 'tok-ui'});
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await ThemeController.instance.setMode(ThemeMode.light);
      });

      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;

      final client = _FakeApiClient(role: 'customer');
      await tester.pumpWidget(GoDudeApp(apiClient: client));
      await tester.pumpAndSettle();

      expect(find.byType(GlassFloatingNavBar), findsOneWidget);
      expect(find.byType(GlassHeroHeader), findsOneWidget);

      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();

      final appearanceFinder = find.text('Glass Appearance');
      await tester.scrollUntilVisible(
        appearanceFinder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(appearanceFinder, findsOneWidget);
      expect(ThemeController.instance.isDarkMode, isFalse);

      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();

      expect(ThemeController.instance.isDarkMode, isTrue);

      // Navigate back Home, open Pick & Drop -> Courier/Parcel, and enter Profile Edit Mode in Dark Frost Mode
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(find.byType(GlassHeroHeader), findsOneWidget);

    await tester.tap(find.text('Pick &\nDrop'));
    await tester.pumpAndSettle();
    expect(find.text('Courier / Parcel'), findsNothing);
    expect(find.text('Pick a delivery type'), findsOneWidget);
    await tester.tap(find.byTooltip('Back to Home'));
    await tester.pumpAndSettle();

      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Save Profile Changes'), findsOneWidget);

      // Full Name & Email inputs in dark hero header must not use opaque white fill
      final textFields = tester
          .widgetList<TextField>(find.byType(TextField))
          .toList();
      expect(textFields.length, greaterThanOrEqualTo(2));
      for (final tf in textFields.take(2)) {
        final fill = tf.decoration?.fillColor;
        expect(fill, isNotNull);
        expect((fill!.a * 255).round(), lessThan(80));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'FoodsView customization modal scrolls cleanly and keeps Add to Cart clear of GlassFloatingNavBar',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await ThemeController.instance.setMode(ThemeMode.light);
      });
      await ThemeController.instance.setMode(ThemeMode.dark);

      const rest = Restaurant(
        id: 'rest-modal-1',
        name: 'Colombo Spice House',
        tagline: 'Fresh Kottu & Hoppers',
        city: 'Colombo',
        address: 'Galle Rd, Colombo 03',
        lat: 6.9147,
        lng: 79.8501,
        rating: 4.8,
        reviewCount: 64,
        deliveryTimeMins: 22,
        deliveryFeeLKR: 150,
        distanceKm: 1.8,
        isOpen: true,
        cuisineTags: ['Kottu'],
        bannerColor: '#16A34A',
        illustrationType: 'kottu',
      );
      const dish = FoodItem(
        id: 'dish-modal-1',
        restaurantId: 'rest-modal-1',
        name: 'Cheese Chicken Kottu',
        category: 'Kottu',
        description: 'Roast chicken kottu with melted cheese & chillie paste',
        priceLKR: 1450,
        largePriceDeltaLKR: 400,
        prepTimeMins: 15,
        calories: 780,
        illustrationType: 'kottu',
        availableAddons: [
          FoodCustomizationOption(
            id: 'a1',
            label: 'Extra Roast Chicken',
            priceLKR: 350,
          ),
          FoodCustomizationOption(id: 'a2', label: 'Fried Egg', priceLKR: 180),
          FoodCustomizationOption(
            id: 'a3',
            label: 'Extra Cheese Sauce',
            priceLKR: 250,
          ),
        ],
      );

      CartItem? addedItem;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.dark,
          home: Scaffold(
            body: Stack(
              children: [
                Positioned.fill(
                  child: FoodsView(
                    initialRestaurantId: rest.id,
                    restaurants: const [rest],
                    foodItems: const [dish],
                    cart: const [],
                    offers: _testOffers,
                    currentLocation: _testLocations.first,
                    profile: CustomerProfile(
                      id: 'u1',
                      accountId: 'GD-1',
                      fullName: 'Kavi',
                      phone: '+94770000001',
                      email: 'kavi@godude.lk',
                      role: 'customer',
                      memberSince: '2026-11',
                      monthsActive: 1,
                      rating: 4.9,
                      selectedLocationId: 'loc-kollupitiya',
                      savedAddresses: const [],
                      bankAccounts: const [],
                      notificationsEnabled: true,
                      locationConsentEnabled: true,
                      foodOrdersCount: 0,
                      ridesAndCourierCount: 0,
                    ),
                    onAddToCart: (item) => addedItem = item,
                    onUpdateCartQuantity: (_, _) {},
                    onClearCart: () {},
                    onApplyOffer: (_) {},
                    onPlaceFoodOrder:
                        ({
                          required String restaurantId,
                          required String deliveryAddress,
                          required String paymentMethod,
                          required List<CartItem> cartItems,
                          double? deliveryLat,
                          double? deliveryLng,
                          String? promoCode,
                          String? idempotencyKey,
                        }) async {
                          throw UnimplementedError();
                        },
                    onBackHome: () {},
                    onGoToActivity: () {},
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: GlassFloatingNavBar(
                    currentIndex: 0,
                    onTap: (_) {},
                    items: const [
                      GlassNavDestination(icon: Icons.home, label: 'Home'),
                      GlassNavDestination(
                        icon: Icons.receipt_long,
                        label: 'Activity',
                      ),
                      GlassNavDestination(
                        icon: Icons.local_offer,
                        label: 'Offers',
                      ),
                      GlassNavDestination(icon: Icons.person, label: 'Profile'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Customize'));
      await tester.pumpAndSettle();

      expect(find.text('1. Choose Portion Size'), findsOneWidget);
      expect(find.text('Add to Cart · LKR 1,450'), findsOneWidget);

      // Pinned Add to Cart button must stay above the floating bottom nav bar
      final addButtonRect = tester.getRect(
        find.text('Add to Cart · LKR 1,450'),
      );
      final navBarRect = tester.getRect(find.byType(GlassFloatingNavBar));
      expect(addButtonRect.bottom, lessThan(navBarRect.top));

      // Scroll inside the customization modal to reach Special Kitchen Instructions
      await tester.drag(
        find.text('1. Choose Portion Size'),
        const Offset(0, -240),
      );
      await tester.pumpAndSettle();
      expect(find.text('Special Kitchen Instructions'), findsOneWidget);

      await tester.tap(find.text('Add to Cart · LKR 1,450'));
      await tester.pumpAndSettle();

      expect(addedItem, isNotNull);
      expect(addedItem!.foodItem.id, 'dish-modal-1');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PickDropView removes predefined location dropdowns and supports One-way & Return Trip with leg breakdown',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: PickDropView(
              initialMode: 'p2p',
              initialIsParcel: false,
              locations: _testLocations,
              currentLocation: _testLocations.first,
              vehicles: _testVehicles,
              apiClient: _FakeApiClient(),
              socketService: SocketService(),
              locationService: LocationService(),
              onBookingCreated: (_) {},
              onBackHome: () {},
              onGoToActivity: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // No predefined DropdownButton<String> for location selection
      expect(find.byType(DropdownButton<String>), findsNothing);
      // Search icons are rendered instead of "Search / Type" text
      expect(find.text('Search / Type'), findsNothing);
      // Opens Ride Booking Step 1: One way / Return trip* + PICKUP & DROP
      expect(find.text('One way'), findsOneWidget);
      expect(find.text('Return trip*'), findsOneWidget);
      expect(find.text('PICKUP'), findsOneWidget);
      expect(find.text('DROP'), findsOneWidget);
      expect(find.text('STOP'), findsNothing);

      // Switch to Return trip* -> reveals STOP field and auto-fills DROP with Pickup
      await tester.tap(find.text('Return trip*'));
      await tester.pumpAndSettle();
      expect(find.text('PICKUP'), findsOneWidget);
      expect(find.text('STOP'), findsOneWidget);
      expect(find.text('DROP'), findsOneWidget);
      // Original Pickup name appears in both PICKUP and auto-populated DROP
      expect(find.text(_testLocations.first.name), findsNWidgets(2));
      // Customer-facing wait timer chips are removed
      expect(find.text('0m'), findsNothing);
      expect(find.text('15m'), findsNothing);
      expect(find.byType(LiveRouteMap), findsWidgets);

      // Advance to Step 2 -> Step 3 to verify Outbound & Return leg breakdown
      await tester.tap(find.byKey(const ValueKey('ride_step1_stop_row')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ride_step2_skip_btn')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Outbound:'), findsOneWidget);
      expect(find.textContaining('Return:'), findsOneWidget);
      expect(find.text('Book Now'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DriverModeView hides home controls and separates Dashboard from Driver Profile',
    (WidgetTester tester) async {
      final driverProfile = CustomerProfile(
        id: 'usr-drv-1',
        accountId: 'GD-DRV-01',
        fullName: 'Kasun Perera',
        phone: '+94771234567',
        email: 'kasun@godude.lk',
        role: 'driver',
        memberSince: 'Nov 2026',
        monthsActive: 1,
        rating: 4.9,
        selectedLocationId: 'loc-kollupitiya',
        savedAddresses: const [],
        bankAccounts: const [],
        driverProfile: DriverProfileInfo(
          id: 'drv-1',
          vehicleType: VehicleTypeId.tuktuk,
          vehicleName: 'Bajaj RE Red',
          plateNumber: 'WP ABG-1122',
          licenseNumber: 'B-9988776',
          isOnline: false,
          isAvailable: false,
          isVerified: true,
          vehicleApproved: true,
          rating: 4.9,
          totalTrips: 42,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: DriverModeView(
              apiClient: _FakeApiClient(),
              socketService: SocketService(),
              locationService: LocationService(),
              profile: driverProfile,
              locations: _testLocations,
              onProfileUpdated: () {},
              onBackHome: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The home dashboard shows online controls and hides request/wallet cards.
      expect(find.text("You're offline"), findsOneWidget);
      expect(find.text('Go Online'), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
      expect(find.text('Incoming Ride Requests'), findsNothing);
      expect(find.textContaining('Wallet:'), findsNothing);
      expect(find.text('Vehicle Information & Driving Licence'), findsNothing);

      // Switch to Driver Profile tab to view personal details, verification documents & vehicle/licence form
      await tester.tap(find.text('Driver Profile'));
      await tester.pumpAndSettle();

      expect(find.text('Verification & Compliance Documents'), findsOneWidget);
      expect(
        find.text('Vehicle Information & Driving Licence'),
        findsOneWidget,
      );
      expect(find.text('B-9988776'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'FoodsView keeps closed restaurants browsable with Closed notice, supports Favourites & 10% of Delivery Fee service fee',
    (WidgetTester tester) async {
      const closedRest = Restaurant(
        id: 'rest-closed-menu',
        name: 'Galle Face Night Hoppers',
        tagline: 'Late Night Hoppers',
        city: 'Colombo',
        address: 'Galle Face',
        rating: 4.7,
        reviewCount: 55,
        deliveryTimeMins: 25,
        deliveryFeeLKR: 300,
        distanceKm: 2.1,
        isOpen: false,
        storeStatus: 'CLOSED',
        cuisineTags: ['Hoppers'],
        bannerColor: '#0F172A',
        illustrationType: 'hoppers',
      );
      const closedDish = FoodItem(
        id: 'dish-closed-1',
        restaurantId: 'rest-closed-menu',
        name: 'Egg Hopper Platter',
        category: 'Hoppers',
        description: 'Crispy hoppers with lunu miris',
        priceLKR: 950,
        largePriceDeltaLKR: 250,
        isPopular: true,
        isSpicy: true,
        calories: 480,
        prepTimeMins: 15,
        illustrationType: 'hoppers',
        availableAddons: [],
      );

      final toggledFavs = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: FoodsView(
              restaurants: const [closedRest],
              foodItems: const [closedDish],
              cart: const [],
              offers: _testOffers,
              currentLocation: _testLocations.first,
              profile: CustomerProfile(
                id: 'u-fav-1',
                accountId: 'GD-FAV-1',
                fullName: 'Nimal',
                phone: '+94770001122',
                email: 'nimal@godude.lk',
                memberSince: '2026',
                monthsActive: 1,
                rating: 5.0,
                selectedLocationId: 'loc-kollupitiya',
                savedAddresses: const [],
                bankAccounts: const [],
              ),
              favoriteRestaurantIds: const ['rest-closed-menu'],
              onToggleFavorite: (id) => toggledFavs.add(id),
              onAddToCart: (_) {},
              onUpdateCartQuantity: (_, _) {},
              onClearCart: () {},
              onApplyOffer: (_) {},
              onPlaceFoodOrder:
                  ({
                    required String restaurantId,
                    required String deliveryAddress,
                    required String paymentMethod,
                    required List<CartItem> cartItems,
                    double? deliveryLat,
                    double? deliveryLng,
                    String? promoCode,
                    String? idempotencyKey,
                  }) async {
                    throw UnimplementedError();
                  },
              onBackHome: () {},
              onGoToActivity: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Closed restaurant is visible in discovery with Closed badge & Favourites (1)
      expect(find.textContaining('Galle Face Night Hoppers'), findsOneWidget);
      expect(find.text('Closed'), findsWidgets);
      expect(find.text('Favourites (1)'), findsOneWidget);

      // Customer can open the closed restaurant's Menu to view details and dishes
      await tester.ensureVisible(find.text('Menu'));
      await tester.tap(find.text('Menu'));
      await tester.pumpAndSettle();

      expect(find.text('Egg Hopper Platter'), findsOneWidget);
      expect(
        find.textContaining(
          'Currently Closed — You can view restaurant details and browse the menu',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PickDropView stays synchronized with updated currentLocation from Home without stale override',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final gmapLoc = const SriLankaLocation(
        id: 'gpin-6.92710-79.86120',
        name: 'Viharamahadevi Park',
        area: 'Cinnamon Gardens',
        city: 'Colombo',
        address: 'Colombo 07, Sri Lanka',
        lat: 6.9135,
        lng: 79.8612,
      );

      Widget buildHarness(SriLankaLocation currentLoc) {
        return MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: PickDropView(
              initialMode: 'p2p',
              initialIsParcel: false,
              locations: _testLocations,
              currentLocation: currentLoc,
              vehicles: _testVehicles,
              onBookingCreated: (_) {},
              onBackHome: () {},
              onGoToActivity: () {},
            ),
          ),
        );
      }

      await tester.pumpWidget(buildHarness(_testLocations.first));
      await tester.pumpAndSettle();
      expect(find.text(_testLocations.first.name), findsWidgets);

      // Async GPS finishes resolving after opening Ride Booking -> pickup syncs to resolved GPS
      await tester.pumpWidget(buildHarness(gmapLoc));
      await tester.pumpAndSettle();
      expect(find.text('Viharamahadevi Park'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HomeView renders Favorites and single Trending Near You section without redundant Nearby Restaurants section',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: HomeView(
              currentLocation: _testLocations.first,
              locations: _testLocations,
              onSelectLocation: (_) {},
              restaurants: const [
                Restaurant(
                  id: 'rest-1',
                  name: 'Colombo Curry House',
                  tagline: 'Authentic rice and curry',
                  city: 'Colombo',
                  address: '10 Galle Rd, Colombo 03',
                  lat: 6.915,
                  lng: 79.85,
                  rating: 4.8,
                  reviewCount: 40,
                  deliveryTimeMins: 20,
                  deliveryFeeLKR: 250,
                  distanceKm: 1.2,
                  isOpen: true,
                  storeStatus: 'OPEN',
                  cuisineTags: ['Rice & Curry'],
                  bannerColor: '#0F172A',
                  illustrationType: 'kottu',
                ),
                Restaurant(
                  id: 'rest-2',
                  name: 'Hopper Stop',
                  tagline: 'Crispy Colombo hoppers',
                  city: 'Colombo',
                  address: '22 Duplication Rd, Colombo 04',
                  lat: 6.90,
                  lng: 79.855,
                  rating: 4.5,
                  reviewCount: 15,
                  deliveryTimeMins: 25,
                  deliveryFeeLKR: 250,
                  distanceKm: 1.8,
                  isOpen: true,
                  storeStatus: 'OPEN',
                  cuisineTags: ['Hoppers'],
                  bannerColor: '#0F172A',
                  illustrationType: 'hoppers',
                ),
              ],
              activeBookings: const [],
              totalBalanceLKR: 1200,
              currentMonthSavedLKR: 400,
              offers: _testOffers,
              bookmarkedIds: const ['rest-1'],
              onToggleBookmark: (_) {},
              onOpenService: (
                _, {
                String? foodQuery,
                String? restaurantId,
                String? pickDropMode,
                bool? isParcel,
              }) {},
              onNavigateTab: (_) {},
              onApplyOfferCode: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Favorites'), findsOneWidget);
      expect(find.text('Trending Near You'), findsOneWidget);
      expect(find.text('Nearby Restaurants'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DriverModeView updates approval status and online access in real time when profile flips without restart',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final pendingProfile = CustomerProfile(
        id: 'drv-user-1',
        accountId: 'GD-DRV-SYNC',
        fullName: 'Kasun Perera',
        phone: '+94771234567',
        email: 'kasun@godude.lk',
        role: 'driver',
        memberSince: '2026',
        monthsActive: 1,
        rating: 5.0,
        selectedLocationId: 'loc-kollupitiya',
        savedAddresses: const [],
        bankAccounts: const [],
        driverProfile: DriverProfileInfo(
          id: 'drv-1',
          vehicleType: VehicleTypeId.tuktuk,
          vehicleName: 'Bajaj RE',
          plateNumber: 'WP ABC-1234',
          isOnline: false,
          isAvailable: false,
          driverState: 'OFFLINE',
          isVerified: false,
          vehicleApproved: false,
          rating: 5.0,
          totalTrips: 0,
        ),
      );

      final approvedProfile = CustomerProfile(
        id: 'drv-user-1',
        accountId: 'GD-DRV-SYNC',
        fullName: 'Kasun Perera',
        phone: '+94771234567',
        email: 'kasun@godude.lk',
        role: 'driver',
        memberSince: '2026',
        monthsActive: 1,
        rating: 5.0,
        selectedLocationId: 'loc-kollupitiya',
        savedAddresses: const [],
        bankAccounts: const [],
        driverProfile: pendingProfile.driverProfile!.copyWith(
          isVerified: true,
          vehicleApproved: true,
          driverState: 'OFFLINE',
        ),
      );

      final rejectedProfile = CustomerProfile(
        id: 'drv-user-1',
        accountId: 'GD-DRV-SYNC',
        fullName: 'Kasun Perera',
        phone: '+94771234567',
        email: 'kasun@godude.lk',
        role: 'driver',
        memberSince: '2026',
        monthsActive: 1,
        rating: 5.0,
        selectedLocationId: 'loc-kollupitiya',
        savedAddresses: const [],
        bankAccounts: const [],
        driverProfile: pendingProfile.driverProfile!.copyWith(
          isVerified: false,
          vehicleApproved: false,
          driverState: 'UNAVAILABLE',
          isOnline: false,
        ),
      );

      Widget wrap(CustomerProfile p) => MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: DriverModeView(
            apiClient: _FakeApiClient(),
            socketService: SocketService(),
            locationService: LocationService(),
            profile: p,
            locations: _testLocations,
            onProfileUpdated: () {},
            onBackHome: () {},
          ),
        ),
      );

      await tester.pumpWidget(wrap(pendingProfile));
      await tester.pumpAndSettle();
      expect(find.text('Pending Approval'), findsOneWidget);
      expect(
        find.textContaining('Awaiting GoDude Admin verification'),
        findsOneWidget,
      );

      // Real-time approval event updates profile in memory
      await tester.pumpWidget(wrap(approvedProfile));
      await tester.pumpAndSettle();
      expect(find.text('Verified Partner'), findsOneWidget);
      expect(
        find.textContaining('Verification approved by GoDude Admin'),
        findsOneWidget,
      );

      // Real-time rejection/suspension immediately revokes access
      await tester.pumpWidget(wrap(rejectedProfile));
      await tester.pumpAndSettle();
      expect(find.text('Pending Approval'), findsOneWidget);
      expect(
        find.textContaining(
          'Driver verification rejected or suspended by Admin',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'RestaurantModeView updates approval status cleanly in real time on liveRestaurantEvent',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final restMap = {
        'id': 'rest-sync-1',
        'name': 'Colombo Spice',
        'tagline': 'Fresh rice & curry',
        'city': 'Colombo',
        'address': '10 Galle Rd',
        'rating': 4.8,
        'reviewCount': 0,
        'deliveryTimeMins': 20,
        'deliveryFeeLKR': 250,
        'distanceKm': 1.0,
        'isOpen': false,
        'storeStatus': 'CLOSED',
        'approvalStatus': 'pending',
        'cuisineTags': ['Curry'],
        'bannerColor': '#0F172A',
        'illustrationType': 'kottu',
      };

      Widget wrap(Map<String, dynamic> ev) => MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: RestaurantModeView(
            apiClient: ApiClient(),
            liveRestaurantEvent: ev,
          ),
        ),
      );

      await tester.pumpWidget(wrap({'restaurant': restMap}));
      await tester.pump();
      // Apply pending event explicitly via update
      await tester.pumpWidget(
        wrap({
          'reason': 'admin_restaurant_approval',
          'approvalStatus': 'pending',
          'restaurant': restMap,
        }),
      );
      await tester.pump();
      expect(find.text('Approval: PENDING'), findsOneWidget);
      expect(find.text('Awaiting Admin Approval'), findsOneWidget);

      // Live approval flips UI immediately without reload
      await tester.pumpWidget(
        wrap({
          'reason': 'admin_restaurant_approval',
          'approvalStatus': 'approved',
          'restaurant': {...restMap, 'approvalStatus': 'approved'},
        }),
      );
      await tester.pump();
      expect(find.text('Approval: APPROVED'), findsOneWidget);
      expect(find.textContaining('APPROVED! You can now open'), findsOneWidget);

      // Live rejection immediately displays Admin reason & locks Open
      await tester.pumpWidget(
        wrap({
          'reason': 'admin_restaurant_approval',
          'approvalStatus': 'rejected',
          'restaurant': {
            ...restMap,
            'approvalStatus': 'rejected',
            'rejectionReason': 'Incomplete BR certificate',
          },
        }),
      );
      await tester.pump();
      expect(find.text('Approval: REJECTED'), findsOneWidget);
      expect(find.text('Application Rejected by Admin'), findsOneWidget);
      expect(find.textContaining('Incomplete BR certificate'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home screen has no search bar while Ride Booking & Food Delivery retain category search',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(GoDudeApp(apiClient: _FakeApiClient()));
      await tester.pumpAndSettle();

      // Home screen search option removed completely
      expect(find.byKey(const ValueKey('home_ride_search_bar')), findsNothing);
      expect(find.text('Where are you going?'), findsNothing);

      // Selecting Ride Booking opens Step 1 Map Home, and tapping DROP opens Step 2 Search & Map picker
      await tester.tap(find.text('Ride\nBooking').first);
      await tester.pumpAndSettle();

      expect(find.text('Later'), findsOneWidget);
      expect(find.text('One way'), findsOneWidget);
      expect(find.text('Return trip*'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('ride_step1_drop_row')));
      await tester.pumpAndSettle();
      expect(find.text('Book for a friend'), findsOneWidget);
      expect(find.text('Saved Addresses'), findsOneWidget);
      expect(find.text('Set location on map'), findsOneWidget);

      // Open interactive Set location on map picker (defaults to DROP field, can switch to PICKUP)
      await tester.tap(find.text('Set location on map'));
      await tester.pumpAndSettle();
      expect(find.text('Set Drop location here'), findsOneWidget);
      expect(find.text('Confirm Drop Location'), findsOneWidget);

      await tester.tap(find.text('Pickup').last);
      await tester.pumpAndSettle();
      expect(find.text('Meet your driver here'), findsOneWidget);
      expect(find.text('Confirm Pickup Location'), findsOneWidget);

      await tester.tap(find.text('Confirm Pickup Location'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProfileView renders PickMe Account layout with GoDude branding and hides Driver Partner',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final profile = CustomerProfile(
        id: 'usr-cust-1',
        accountId: 'GD-CUST-01',
        fullName: 'Nimali Silva',
        phone: '+94771112233',
        email: 'nimali@godude.lk',
        role: 'customer',
        memberSince: 'Nov 2026',
        monthsActive: 1,
        rating: 4.9,
        selectedLocationId: 'loc-kollupitiya',
        savedAddresses: const [],
        bankAccounts: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: ProfileView(
              profile: profile,
              bookings: const [],
              transactions: const [],
              onUpdateProfile: (fullName, email) async {},
              onAddAddress: (label, addressLine, city, landmark) async {},
              onAddBankAccount: (
                bankName,
                branchName,
                accountHolder,
                accountNumber,
              ) async {},
              onOpenSavings: () {},
              onOpenOffers: () {},
              onSignOut: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Start saving'), findsOneWidget);
      expect(find.text('Membership'), findsOneWidget);
      expect(find.text('Help and Support'), findsOneWidget);
      expect(find.text('Saved Addresses'), findsOneWidget);
      expect(find.text('Payments'), findsOneWidget);
      expect(find.text('Redeem Vouchers'), findsOneWidget);
      expect(find.text('About Us'), findsOneWidget);
      expect(find.text('Driver Partner'), findsNothing);
      expect(find.text('Restaurant Partner'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DriverModeView Waiting for Return displays manual Start Waiting Timer and Stop Waiting CTA',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final driverProfile = CustomerProfile(
        id: 'usr-drv-wait',
        accountId: 'GD-DRV-09',
        fullName: 'Saman Fernando',
        phone: '+94779998877',
        email: 'saman@godude.lk',
        role: 'driver',
        memberSince: 'Nov 2026',
        monthsActive: 1,
        rating: 4.95,
        selectedLocationId: 'loc-kollupitiya',
        savedAddresses: const [],
        bankAccounts: const [],
        driverProfile: DriverProfileInfo(
          id: 'drv-wait-1',
          vehicleType: VehicleTypeId.tuktuk,
          vehicleName: 'Bajaj RE',
          plateNumber: 'WP ABC-9090',
          licenseNumber: 'B-1122334',
          isOnline: true,
          isAvailable: false,
          isVerified: true,
          vehicleApproved: true,
          rating: 4.95,
          totalTrips: 120,
          walletBalanceLKR: 1200,
          pendingSavingsDebtLKR: 0,
        ),
      );

      final fakeDriverApi = _WaitingTripFakeApiClient();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: DriverModeView(
              apiClient: fakeDriverApi,
              socketService: SocketService(),
              locationService: LocationService(),
              profile: driverProfile,
              locations: _testLocations,
              onProfileUpdated: () {},
              onBackHome: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Start Waiting Timer'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Start Waiting Timer'), findsOneWidget);
      expect(find.text('Start Return Trip (Leg 2)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DriverModeView Earnings & Wallet shows weekly bars, negative Cash balance notice, and Preferences guard',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final driverProfile = CustomerProfile(
        id: 'usr-drv-uber',
        accountId: 'GD-DRV-88',
        fullName: 'Arudselvam Silamparasan',
        phone: '+94775554433',
        email: 'arud@godude.lk',
        role: 'driver',
        memberSince: 'Nov 2026',
        monthsActive: 1,
        rating: 4.98,
        selectedLocationId: 'loc-kollupitiya',
        savedAddresses: const [],
        bankAccounts: const [],
        driverProfile: DriverProfileInfo(
          id: 'drv-uber-1',
          vehicleType: VehicleTypeId.bike,
          vehicleName: 'Honda Dio',
          plateNumber: 'WP BGH-4411',
          licenseNumber: 'B-5544332',
          isOnline: false,
          isAvailable: false,
          isVerified: true,
          vehicleApproved: true,
          rating: 4.98,
          totalTrips: 42,
          walletBalanceLKR: 0,
          pendingSavingsDebtLKR: 93,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: DriverModeView(
              apiClient: _UberDriverFakeApiClient(),
              socketService: SocketService(),
              locationService: LocationService(),
              profile: driverProfile,
              locations: _testLocations,
              onProfileUpdated: () {},
              onBackHome: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The wallet balance remains available in Earnings, not on the dashboard.
      expect(find.text("You're offline"), findsOneWidget);
      expect(find.text('Ready to go?'), findsOneWidget);
      expect(find.text('Go Online'), findsOneWidget);
      expect(find.textContaining('Wallet:'), findsNothing);
      expect(find.textContaining('-LKR 93.00'), findsNothing);

      // Open Hamburger Menu and verify Earnings shows weekly total (LKR 930.00) while Wallet shows net balance (-LKR 93.00)
      await tester.tap(find.byIcon(Icons.menu_rounded));
      await tester.pumpAndSettle();
      expect(find.text('LKR 930.00'), findsOneWidget);
      expect(find.text('-LKR 93.00'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Switch to Earnings & Wallet
      await tester.tap(find.text('Earnings').first);
      await tester.pumpAndSettle();
      expect(find.text('LKR 930.00'), findsOneWidget);
      expect(find.text('7 m'), findsOneWidget);
      expect(find.text('Wallet'), findsOneWidget);
      expect(find.text('-LKR 93.00'), findsOneWidget);
      expect(
        find.text('Your balance is negative because of your recent cash trips'),
        findsOneWidget,
      );

      // Open Wallet Ledger via View details
      await tester.tap(find.text('View details'));
      await tester.pumpAndSettle();
      expect(find.text('Rider Wallet Ledger'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Switch to Preferences & test service filters + min-one guard + Reset
      await tester.tap(find.text('Preferences'));
      await tester.pumpAndSettle();
      expect(find.text('Open to all trips'), findsOneWidget);
      expect(find.text('GoDude Rides'), findsOneWidget);
      expect(find.text('Package'), findsOneWidget);
      expect(find.text('Deliveries'), findsOneWidget);

      await tester.tap(find.text('Package'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Deliveries'));
      await tester.pumpAndSettle();
      expect(find.text('Filtered to selected trip services'), findsOneWidget);

      // Turning off the last enabled service triggers guard notice
      await tester.tap(find.text('GoDude Rides'));
      await tester.pumpAndSettle();
      expect(find.text('This service cannot be turned off'), findsOneWidget);

      // Reset restores all services
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(find.text('Open to all trips'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Food Delivery requires explicit Confirmation Screen before creating order and guards against duplicate taps',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      int placeOrderCount = 0;
      const rest = Restaurant(
        id: 'rest-conf',
        name: 'Colombo Spice House',
        tagline: 'Authentic Spice Kitchen',
        city: 'Colombo',
        address: 'Colombo 03',
        lat: 6.9147,
        lng: 79.8501,
        rating: 4.8,
        reviewCount: 64,
        deliveryTimeMins: 25,
        deliveryFeeLKR: 200,
        distanceKm: 2.0,
        isOpen: true,
        storeStatus: 'OPEN',
        approvalStatus: 'approved',
        deliveryRadiusKm: 8,
        minOrderLKR: 500,
        prepTimeMins: 15,
        contactPhone: '+94771234567',
        featuredPromo: '',
        cuisineTags: ['Sri Lankan'],
        bannerColor: '#16A34A',
        illustrationType: 'kottu',
      );
      const dish = FoodItem(
        id: 'food-conf',
        restaurantId: 'rest-conf',
        name: 'Chicken Kottu',
        category: 'Kottu',
        description: 'Hot spicy kottu',
        priceLKR: 1200,
        largePriceDeltaLKR: 300,
        prepTimeMins: 15,
        calories: 650,
        illustrationType: 'kottu',
        availableAddons: [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FoodsView(
              initialRestaurantId: rest.id,
              restaurants: const [rest],
              foodItems: const [dish],
              cart: [
                CartItem(
                  cartItemId: 'c-1',
                  foodItem: dish,
                  restaurantId: 'rest-conf',
                  restaurantName: 'Colombo Spice House',
                  quantity: 2,
                  portion: 'Large',
                  spiceLevel: 'Spicy',
                  selectedAddons: const [],
                  specialInstructions: '',
                  unitTotalLKR: 1200,
                ),
              ],
              offers: const [],
              currentLocation: _testLocations.first,
              profile: CustomerProfile(
                accountId: 'CUST-1',
                fullName: 'Kasun Perera',
                phone: '+94770001122',
                email: 'kasun@example.com',
                role: 'customer',
                memberSince: '2026',
                monthsActive: 1,
                rating: 5.0,
                selectedLocationId: 'loc-kollupitiya',
                savedAddresses: [],
                bankAccounts: [],
              ),
              onAddToCart: (_) {},
              onUpdateCartQuantity: (_, _) {},
              onClearCart: () {},
              onApplyOffer: (_) {},
              onPlaceFoodOrder:
                  ({
                    required String restaurantId,
                    required String deliveryAddress,
                    required String paymentMethod,
                    required List<CartItem> cartItems,
                    double? deliveryLat,
                    double? deliveryLng,
                    String? promoCode,
                    String? idempotencyKey,
                  }) async {
                    placeOrderCount++;
                    await Future<void>.delayed(
                      const Duration(milliseconds: 50),
                    );
                    return ActivityBooking(
                      id: 'ORD-CONF-$placeOrderCount',
                      serviceType: 'Food Delivery',
                      bookingMode: 'food',
                      title: 'Colombo Spice House',
                      subtitle: '2x Chicken Kottu',
                      createdAt: 'Now',
                      status: 'Confirmed',
                      paymentMethod: paymentMethod,
                      paymentStatus: 'Pending',
                      pickupAddress: 'Colombo 03',
                      destinationAddress: deliveryAddress,
                      subtotalLKR: 2400,
                      deliveryOrServiceFeeLKR: 200,
                      discountLKR: 0,
                      totalPaidLKR: 2600,
                      savingsEarnedLKR: 20,
                      etaMins: 25,
                      distanceKm: 2.0,
                      progressStep: 1,
                    );
                  },
              onBackHome: () {},
              onGoToActivity: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1: Open PickMe My Cart & tap Confirm delivery location
      await tester.tap(find.textContaining('View Cart'));
      await tester.pumpAndSettle();
      expect(find.text('My Cart'), findsOneWidget);
      expect(find.text('Chicken Kottu'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('food_checkout_review_btn')));
      await tester.pumpAndSettle();

      // Must be on Confirm your location map with zero orders created yet
      expect(find.text('Confirm your location'), findsOneWidget);
      expect(placeOrderCount, 0);

      // Go Back from Confirm Location map does NOT submit order
      await tester.tap(
        find.byKey(const ValueKey('confirm_screen_go_back_btn')),
      );
      await tester.pumpAndSettle();
      expect(placeOrderCount, 0);

      // Re-open Confirm Location -> Confirm -> Skip Save Address -> tap Place the Order twice quickly -> only 1 submission
      await tester.tap(find.byKey(const ValueKey('food_checkout_review_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('food_confirm_pin_btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('food_save_address_skip_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
      );
      await tester.tap(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
      );
      await tester.pumpAndSettle();
      expect(placeOrderCount, 1);

      // Lands on Live Food Order Tracking & supports PickMe Cancellation Reasons
      expect(
        find.text('Waiting for the Merchant Partner to accept your order.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('food_order_cancel_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Order cancellation'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('food_cancel_confirm_yes_btn')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cancellation reasons'), findsOneWidget);
      await tester.tap(find.text('Changed my mind'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('food_cancel_submit_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Order Cancelled Successfully'), findsOneWidget);
    },
  );

  testWidgets(
    'Ride Booking & Parcel Delivery show Confirmation Screen before booking creation and prevent duplicate submits',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // 1. Ride Booking (Stage 2 via flexible/stage2)
      final rideApi = _FakeApiClient();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PickDropView(
              initialMode: 'p2p',
              initialIsParcel: false,
              locations: _testLocations,
              currentLocation: _testLocations.first,
              vehicles: _testVehicles,
              apiClient: rideApi,
              onBookingCreated: (_) {},
              onBackHome: () {},
              onGoToActivity: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1 -> Step 2 (Search) -> Step 3 (Route & Vehicles) -> Step 4 (Confirm Screen)
      await tester.tap(find.byKey(const ValueKey('ride_step1_drop_row')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ride_step2_skip_btn')));
      await tester.pumpAndSettle();

      // Tapping Book Now opens Confirmation Screen directly with 0 API calls
      await tester.ensureVisible(
        find.byKey(const ValueKey('pickdrop_review_booking_btn')),
      );
      await tester.tap(
        find.byKey(const ValueKey('pickdrop_review_booking_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
        findsOneWidget,
      );
      expect(rideApi.rideBookingCalls, 0);

      // Go Back / Edit returns to Stage 2 with 0 API calls
      await tester.tap(
        find.byKey(const ValueKey('confirm_screen_go_back_btn')),
      );
      await tester.pumpAndSettle();
      expect(rideApi.rideBookingCalls, 0);

      // Rapid double-tap on Confirm Booking invokes createRideBooking once
      await tester.ensureVisible(
        find.byKey(const ValueKey('pickdrop_review_booking_btn')),
      );
      await tester.tap(
        find.byKey(const ValueKey('pickdrop_review_booking_btn')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
      );
      await tester.tap(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
      );
      await tester.pumpAndSettle();
      expect(rideApi.rideBookingCalls, 1);

      // 2. Parcel Delivery PickMe Flow -> Route & Vehicles -> Confirm Pickup -> Searching Drivers
      final parcelApi = _FakeApiClient();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PickDropView(
              key: const ValueKey('parcel-booking-test-view'),
              initialMode: 'p2p',
              initialIsParcel: true,
              locations: _testLocations,
              currentLocation: _testLocations.first,
              vehicles: _testVehicles,
              profile: CustomerProfile(
                accountId: 'CUST-P2',
                fullName: 'Nimal Silva',
                phone: '0771234567',
                email: 'nimal@godude.lk',
                role: 'customer',
                memberSince: '2026',
                monthsActive: 1,
                rating: 5.0,
                selectedLocationId: 'loc-kollupitiya',
                savedAddresses: const [],
                bankAccounts: const [],
              ),
              apiClient: parcelApi,
              onBookingCreated: (_) {},
              onBackHome: () {},
              onGoToActivity: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1: Delivery Type -> Send -> Drop 1 location & contact -> Item type -> Next
      await tester.tap(find.byKey(const ValueKey('parcel_type_instant_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_dir_send_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_hub_drop_0_row')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('parcel_stop_set_location_btn')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(_testLocations.last.name).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_confirm_address_btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('parcel_stop_set_contact_btn')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_contact_create_new')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('parcel_contact_name_input')),
        'Kamal Perera',
      );
      await tester.enterText(
        find.byKey(const ValueKey('parcel_contact_phone_input')),
        '0777654321',
      );
      await tester.tap(find.byKey(const ValueKey('parcel_contact_done_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_stop_done_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_hub_item_type_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Groceries'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_item_type_next_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_hub_next_btn')));
      await tester.pumpAndSettle();

      // On PickMe Route & Vehicles screen -> tap Book now
      await tester.tap(
        find.byKey(const ValueKey('pickdrop_review_booking_btn')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
        findsOneWidget,
      );
      expect(parcelApi.parcelBookingCalls, 0);

      await tester.tap(
        find.byKey(const ValueKey('confirm_screen_go_back_btn')),
      );
      await tester.pumpAndSettle();
      expect(parcelApi.parcelBookingCalls, 0);

      await tester.tap(
        find.byKey(const ValueKey('pickdrop_review_booking_btn')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
      );
      await tester.tap(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
      );
      await tester.pumpAndSettle();
      expect(parcelApi.parcelBookingCalls, 1);
      expect(find.textContaining('Searching nearby'), findsOneWidget);
    },
  );

  testWidgets(
    'GoDudeApp hides GlassFloatingNavBar during Confirmation Screen so Confirm Booking is never obscured (Ride, Parcel & Food)',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const rest = Restaurant(
        id: 'rest-shell-1',
        name: 'Colombo Kitchen',
        tagline: 'Hot Sri Lankan Dishes',
        city: 'Colombo',
        address: 'Colombo 03',
        lat: 6.9147,
        lng: 79.8501,
        rating: 4.9,
        reviewCount: 40,
        deliveryTimeMins: 20,
        deliveryFeeLKR: 150,
        distanceKm: 1.5,
        isOpen: true,
        cuisineTags: ['Rice'],
        bannerColor: '#16A34A',
        illustrationType: 'kottu',
      );
      const dish = FoodItem(
        id: 'food-shell-1',
        restaurantId: 'rest-shell-1',
        name: 'Lamprais Special',
        category: 'Rice',
        description: 'Wrapped in banana leaf',
        priceLKR: 1500,
        largePriceDeltaLKR: 300,
        prepTimeMins: 15,
        calories: 700,
        illustrationType: 'rice',
        availableAddons: [],
      );

      final api = _FakeApiClient(
        restaurants: const [rest],
        foodItems: const [dish],
      );
      final loc = _FakeLocationService(
        initialResult: const GpsFixResult(
          fix: GpsFix(lat: 6.9147, lng: 79.8501, accuracyM: 12),
          status: GpsFixStatus.ok,
        ),
      );
      addTearDown(loc.disposeFake);

      await tester.pumpWidget(GoDudeApp(apiClient: api, locationService: loc));
      await tester.pumpAndSettle();
      expect(find.byType(GlassFloatingNavBar), findsOneWidget);

      // 1. Ride Booking inside full GoDudeApp shell follows Step 1 -> Step 2 -> Step 3 -> Confirm Screen
      await tester.tap(find.text('Ride\nBooking').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ride_step1_drop_row')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ride_step2_skip_btn')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('pickdrop_review_booking_btn')),
      );
      await tester.tap(
        find.byKey(const ValueKey('pickdrop_review_booking_btn')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(GlassFloatingNavBar), findsNothing);
      expect(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('confirm_screen_go_back_btn')),
        findsOneWidget,
      );
      expect(find.text('Confirm your pickup'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
      );
      await tester.pumpAndSettle();
      expect(api.rideBookingCalls, 1);

      // Step 5: Searching nearby drivers radar screen -> Step 6: Cancellation reasons -> Submit -> returns to Route & Vehicles
      expect(find.textContaining('Searching nearby'), findsOneWidget);
      expect(find.text('Book Another Ride'), findsOneWidget);
      expect(find.text('Select vehicles'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('ride_searching_cancel_btn')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cancellation reasons'), findsOneWidget);
      await tester.tap(find.text('Booked by mistake'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('ride_cancel_submit_btn')),
      );
      await tester.pumpAndSettle();

      // Returned to Step 3 (Route & Vehicles) -> return back to Home -> verify GlassFloatingNavBar reappears
      await tester.tap(find.byTooltip('Edit Locations'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back to Home'));
      await tester.pumpAndSettle();
      expect(find.byType(GlassFloatingNavBar), findsOneWidget);

      // 2. Parcel Delivery inside full GoDudeApp shell (PickMe full flow)
      await tester.tap(find.text('Pick &\nDrop').first);
      await tester.pumpAndSettle();
      expect(find.byType(GlassFloatingNavBar), findsNothing);
      await tester.tap(find.byKey(const ValueKey('parcel_type_instant_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_dir_send_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_hub_drop_0_row')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('parcel_stop_set_location_btn')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kandy City Centre').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_confirm_address_btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('parcel_stop_set_contact_btn')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_contact_create_new')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('parcel_contact_name_input')),
        'Amal Perera',
      );
      await tester.enterText(
        find.byKey(const ValueKey('parcel_contact_phone_input')),
        '0774445566',
      );
      await tester.tap(find.byKey(const ValueKey('parcel_contact_done_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_stop_done_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_hub_item_type_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Documents'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_item_type_next_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('parcel_hub_next_btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('pickdrop_review_booking_btn')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(GlassFloatingNavBar), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
      );
      await tester.pumpAndSettle();
      expect(api.parcelBookingCalls, 1);

      // Return from Searching Nearby Drivers screen -> Activity with GlassFloatingNavBar -> Home
      await tester.tap(find.byTooltip('View Activity'));
      await tester.pumpAndSettle();
      expect(find.byType(GlassFloatingNavBar), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(GlassFloatingNavBar),
          matching: find.text('Home'),
        ),
      );
      await tester.pumpAndSettle();

      // 3. Food Delivery inside full GoDudeApp shell
      await tester.tap(find.text('Food\nDelivery').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.textContaining('From LKR').first);
      await tester.tap(find.textContaining('From LKR').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Customize').first);
      await tester.tap(find.text('Customize').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.textContaining('Add to Cart'));
      await tester.tap(find.textContaining('Add to Cart'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('View Cart'));
      await tester.pumpAndSettle();

      // Even My Cart & Confirm Location suppress bottom bar so actions are unobstructed
      expect(find.byType(GlassFloatingNavBar), findsNothing);
      await tester.tap(find.byKey(const ValueKey('food_checkout_review_btn')));
      await tester.pumpAndSettle();
      expect(find.byType(GlassFloatingNavBar), findsNothing);
      await tester.tap(find.byKey(const ValueKey('food_confirm_pin_btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('food_save_address_skip_btn')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(GlassFloatingNavBar), findsNothing);
      expect(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('confirm_booking_submit_btn')),
      );
      await tester.pumpAndSettle();
      expect(api.foodOrderCalls, 1);
    },
  );

  testWidgets(
    'Real-time GPS auto-detects Home & Ride Booking pickup, streams movement updates, preserves manual picks, and handles permission denial',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final liveLoc = _FakeLocationService(
        initialResult: const GpsFixResult(
          fix: GpsFix(lat: 7.2931, lng: 80.6371, accuracyM: 15),
          status: GpsFixStatus.ok,
        ),
      );
      addTearDown(liveLoc.disposeFake);
      final api = _FakeApiClient();

      await tester.pumpWidget(
        GoDudeApp(apiClient: api, locationService: liveLoc),
      );
      await tester.pumpAndSettle();

      // Home header displays auto-detected reverse-geocoded GPS address & Live GPS pill
      expect(find.text('Peradeniya Rd, Kandy'), findsOneWidget);
      expect(find.text('Live GPS'), findsOneWidget);

      // Moving user updates Home location automatically via live stream
      liveLoc.emitFix(const GpsFix(lat: 6.8935, lng: 79.8551, accuracyM: 12));
      await tester.pumpAndSettle();
      expect(find.text('Bambalapitiya Station'), findsOneWidget);

      // User manually selects Kandy City Centre on Home -> subsequent stream updates must NOT overwrite it
      await tester.tap(find.text('Bambalapitiya Station'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Kandy');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kandy City Centre').first);
      await tester.pumpAndSettle();

      expect(find.text('Kandy City Centre'), findsOneWidget);
      expect(find.text('Manual · Use GPS'), findsOneWidget);

      liveLoc.emitFix(const GpsFix(lat: 7.2931, lng: 80.6371, accuracyM: 12));
      await tester.pumpAndSettle();
      expect(find.text('Kandy City Centre'), findsOneWidget);

      // Ride Booking Stage 1 auto-detects live GPS pickup and preserves manual pickup change
      final rideLoc = _FakeLocationService(
        initialResult: const GpsFixResult(
          fix: GpsFix(lat: 7.2931, lng: 80.6371, accuracyM: 12),
          status: GpsFixStatus.ok,
        ),
      );
      addTearDown(rideLoc.disposeFake);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PickDropView(
              key: const ValueKey('pickdrop-live-gps-test'),
              initialMode: 'p2p',
              initialIsParcel: false,
              locations: _testLocations,
              currentLocation: _testLocations.first,
              vehicles: _testVehicles,
              apiClient: api,
              locationService: rideLoc,
              onBookingCreated: (_) {},
              onBackHome: () {},
              onGoToActivity: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Peradeniya Rd, Kandy'), findsOneWidget);

      // Manually select Kollupitiya Junction for Pickup -> stream move must NOT overwrite it
      await tester.tap(find.text('PICKUP').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Kollupitiya');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kollupitiya Junction').first);
      await tester.pumpAndSettle();
      rideLoc.emitFix(const GpsFix(lat: 6.8935, lng: 79.8551, accuracyM: 10));
      await tester.pumpAndSettle();
      expect(find.text('Kollupitiya Junction'), findsWidgets);

      // Denied GPS permission in PickDropView displays clear manual fallback
      final deniedLoc = _FakeLocationService(
        initialResult: const GpsFixResult(
          status: GpsFixStatus.permissionDenied,
          errorMessage: 'Permission denied',
        ),
      );
      addTearDown(deniedLoc.disposeFake);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PickDropView(
              key: const ValueKey('pickdrop-denied-gps-test'),
              initialMode: 'p2p',
              initialIsParcel: false,
              locations: _testLocations,
              currentLocation: _testLocations.first,
              vehicles: _testVehicles,
              apiClient: api,
              locationService: deniedLoc,
              onBookingCreated: (_) {},
              onBackHome: () {},
              onGoToActivity: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Retry GPS'), findsOneWidget);
      expect(find.textContaining('Location permission denied'), findsOneWidget);
    },
  );

  test('cleanDisplayCityName normalizes CO5, slash, and postal codes', () {
    expect(
      cleanDisplayCityName('CO5', fallbackArea: 'Colombo 05'),
      equals('Colombo'),
    );
    expect(
      cleanDisplayCityName('/', fallbackAddress: '8/5, Colombo 00900'),
      equals('Colombo'),
    );
    expect(
      cleanDisplayCityName('40000', fallbackArea: 'Jaffna Central'),
      equals('Jaffna Central'),
    );
    expect(
      cleanDisplayCityName('', fallbackAddress: 'M2RF+X8C, Jaffna, Sri Lanka'),
      equals('Jaffna'),
    );
  });

  testWidgets(
    'HomeView Trending Near You sanitizes CO5 city and respects location-filtered kitchens without flashing out-of-area restaurants',
    (WidgetTester tester) async {
      final jaffnaKitchen = Restaurant(
        id: 'rest-jaffna-1',
        name: 'Nallur Spicy Curry',
        tagline: 'Jaffna Authentic',
        city: 'Jaffna',
        address: '12 Kovil Rd, Jaffna',
        lat: 9.6742,
        lng: 80.0294,
        rating: 4.9,
        reviewCount: 40,
        deliveryTimeMins: 25,
        deliveryFeeLKR: 150,
        distanceKm: 1.4,
        isOpen: true,
        cuisineTags: const ['Sri Lankan'],
        bannerColor: '#15803D',
        illustrationType: 'kottu',
      );
      final colomboKitchen = Restaurant(
        id: 'rest-colombo-1',
        name: 'Galle Face Grill',
        tagline: 'Colombo Seafood',
        city: 'Colombo',
        address: 'Galle Rd, Colombo 05',
        lat: 6.8923,
        lng: 79.8770,
        rating: 4.8,
        reviewCount: 25,
        deliveryTimeMins: 22,
        deliveryFeeLKR: 180,
        distanceKm: 0.9,
        isOpen: true,
        cuisineTags: const ['Sri Lankan'],
        bannerColor: '#0284C7',
        illustrationType: 'biriyani',
      );

      final co5Location = const SriLankaLocation(
        id: 'gplace-co5',
        name: 'Havelock Town',
        area: 'CO5',
        city: 'CO5',
        address: '51 Park Rd, CO5, Sri Lanka',
        lat: 6.8923,
        lng: 79.8770,
      );

      final completer = Completer<List<Restaurant>>();
      final api = _DiscoveryFakeApiClient(completer: completer);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeView(
              currentLocation: co5Location,
              locations: [co5Location],
              apiClient: api,
              onSelectLocation: (_) {},
              restaurants: [jaffnaKitchen, colomboKitchen],
              activeBookings: const [],
              totalBalanceLKR: 0,
              currentMonthSavedLKR: 0,
              offers: const [],
              bookmarkedIds: const [],
              onToggleBookmark: (_) {},
              onOpenService: (
                _, {
                foodQuery,
                restaurantId,
                pickDropMode,
                isParcel,
              }) {},
              onNavigateTab: (_) {},
              onApplyOfferCode: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      // Never displays raw "CO5" and never flashes distant Jaffna kitchen before discovery resolves;
      // Colombo kitchen renders immediately from local coverage pre-filter without blocking!
      expect(find.textContaining('CO5'), findsNothing);
      expect(find.textContaining('Colombo'), findsWidgets);
      expect(find.text('Nallur Spicy Curry'), findsNothing);
      expect(find.text('Galle Face Grill'), findsOneWidget);

      completer.complete([colomboKitchen]);
      await tester.pumpAndSettle();

      expect(find.text('Galle Face Grill'), findsOneWidget);
      expect(find.text('Nallur Spicy Curry'), findsNothing);
      expect(find.text('See All (1)'), findsOneWidget);
    },
  );

  testWidgets(
    'FoodsView prevents unfiltered flash during discovery, preserves manual location, and keeps approved kitchens visible',
    (WidgetTester tester) async {
      final jaffnaKitchen = Restaurant(
        id: 'rest-jaf',
        name: 'Valampuri Kitchen',
        tagline: 'Northern Spice',
        city: 'Jaffna',
        address: 'Jaffna Town',
        lat: 9.6615,
        lng: 80.0255,
        rating: 4.8,
        reviewCount: 15,
        deliveryTimeMins: 25,
        deliveryFeeLKR: 150,
        distanceKm: 1.2,
        isOpen: true,
        cuisineTags: const ['Sri Lankan'],
        bannerColor: '#15803D',
        illustrationType: 'kottu',
      );
      final colomboKitchen = Restaurant(
        id: 'rest-col',
        name: 'Marine Drive Eats',
        tagline: 'Colombo Coast',
        city: 'Colombo',
        address: 'Bambalapitiya, Colombo',
        lat: 6.8935,
        lng: 79.8552,
        rating: 4.7,
        reviewCount: 30,
        deliveryTimeMins: 20,
        deliveryFeeLKR: 160,
        distanceKm: 0.8,
        isOpen: true,
        cuisineTags: const ['Seafood'],
        bannerColor: '#0284C7',
        illustrationType: 'biriyani',
      );

      final manualJaffnaLoc = const SriLankaLocation(
        id: 'loc-jaffna',
        name: 'Jaffna Town · Hospital St',
        area: 'Jaffna Central',
        city: 'Jaffna',
        address: '128 Hospital Rd, Jaffna',
        lat: 9.6615,
        lng: 80.0255,
      );

      final completer = Completer<List<Restaurant>>();
      final api = _DiscoveryFakeApiClient(completer: completer);
      final gpsServiceInColombo = _FakeLocationService(
        initialResult: const GpsFixResult(
          fix: GpsFix(lat: 6.9147, lng: 79.8501, accuracyM: 8),
          status: GpsFixStatus.ok,
        ),
      );
      addTearDown(gpsServiceInColombo.disposeFake);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FoodsView(
              restaurants: [colomboKitchen, jaffnaKitchen],
              foodItems: const [],
              cart: const [],
              offers: const [],
              currentLocation: manualJaffnaLoc,
              locations: [manualJaffnaLoc],
              isManualLocation: true,
              profile: CustomerProfile(
                accountId: 'GD-C-1',
                fullName: 'Cust',
                phone: '+94771112233',
                email: 'c@godude.lk',
                role: 'customer',
                memberSince: '2026-11',
                monthsActive: 1,
                rating: 5.0,
                selectedLocationId: manualJaffnaLoc.id,
                savedAddresses: const [],
                bankAccounts: const [],
              ),
              apiClient: api,
              locationService: gpsServiceInColombo,
              onAddToCart: (_) {},
              onUpdateCartQuantity: (_, _) {},
              onClearCart: () {},
              onApplyOffer: (_) {},
              onPlaceFoodOrder: ({
                required restaurantId,
                required deliveryAddress,
                required paymentMethod,
                required cartItems,
                deliveryLat,
                deliveryLng,
                promoCode,
                idempotencyKey,
              }) => throw UnimplementedError(),
              onBackHome: () {},
              onGoToActivity: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      // Must not flash out-of-range Colombo restaurant before discovery finishes
      expect(find.textContaining('Marine Drive Eats'), findsNothing);
      // Manual location coordinates (Jaffna ~9.66) must NOT be overwritten by Colombo GPS (~6.91)
      expect(api.lastRequestedLat, closeTo(9.6615, 0.01));

      completer.complete([jaffnaKitchen]);
      await tester.pumpAndSettle();

      // Approved eligible restaurant stays visible even if foodItems is empty (when not searching)
      // and tapping the restaurant card/button opens its menu view cleanly
      expect(find.textContaining('Valampuri Kitchen'), findsOneWidget);
      expect(find.textContaining('Marine Drive Eats'), findsNothing);
      expect(find.textContaining('Jaffna Town · Jaffna'), findsOneWidget);
      expect(find.text('View Menu →'), findsOneWidget);

      await tester.ensureVisible(find.textContaining('Valampuri Kitchen'));
      await tester.tap(find.textContaining('Valampuri Kitchen'));
      await tester.pumpAndSettle();
      expect(find.text('All Restaurants'), findsOneWidget);
      expect(find.textContaining('Menu Dishes'), findsOneWidget);
    },
  );

  _registerDriverFullScreenAndDropOffTests();
  _registerDriverOnlineOfflineSpeedTests();
}

class _DiscoveryFakeApiClient extends _FakeApiClient {
  final Completer<List<Restaurant>> completer;
  double? lastRequestedLat;
  double? lastRequestedLng;

  _DiscoveryFakeApiClient({required this.completer});

  @override
  Future<List<FoodItem>> fetchFoodItems({String? restaurantId}) async =>
      restaurantId == null
      ? foodItems
      : foodItems.where((f) => f.restaurantId == restaurantId).toList();

  @override
  Future<List<Restaurant>> fetchDiscoverableRestaurants({
    double? lat,
    double? lng,
    String? sortBy,
    bool includeClosed = false,
  }) {
    lastRequestedLat = lat;
    lastRequestedLng = lng;
    return completer.future;
  }
}

class _FakeLocationService extends LocationService {
  GpsFixResult initialResult;
  final StreamController<GpsFix> _ctrl = StreamController<GpsFix>.broadcast();

  _FakeLocationService({required this.initialResult});

  @override
  Future<GpsFixResult> getCurrentFixDetailed() async => initialResult;

  @override
  Future<GpsFix?> getCurrentFix() async => initialResult.fix;

  @override
  Future<StreamSubscription<GpsFix>?> subscribeLiveFixes({
    required void Function(GpsFix fix) onFix,
    int distanceFilterMeters = 25,
    void Function(GpsFixStatus status)? onStatusIssue,
  }) async {
    if (!initialResult.isOk) {
      onStatusIssue?.call(initialResult.status);
      return null;
    }
    return _ctrl.stream.listen(onFix);
  }

  void emitFix(GpsFix fix) {
    initialResult = GpsFixResult(fix: fix, status: GpsFixStatus.ok);
    _ctrl.add(fix);
  }

  Future<void> disposeFake() async {
    await _ctrl.close();
  }
}

class _UberDriverFakeApiClient extends _FakeApiClient {
  bool acceptsRides = true;
  bool acceptsParcels = true;
  bool acceptsDeliveries = true;

  @override
  Future<Map<String, dynamic>> fetchDriverWallet() async => {
    'walletBalanceLKR': 0,
    'pendingSavingsDebtLKR': 93,
    'netBalanceLKR': -93,
    'acceptsRides': acceptsRides,
    'acceptsParcels': acceptsParcels,
    'acceptsDeliveries': acceptsDeliveries,
    'onlineSecondsToday': 420,
    'weeklyEarnings': {
      'weekLabel': 'Nov 16 - Nov 22',
      'totalLKR': 930,
      'tripsCount': 2,
      'todayTripsCount': 1,
      'todayEarningsLKR': 387,
      'onlineSecondsToday': 420,
      'dailyBars': [
        {'label': 'M', 'amountLKR': 0},
        {'label': 'T', 'amountLKR': 200},
        {'label': 'W', 'amountLKR': 0},
        {'label': 'T', 'amountLKR': 343},
        {'label': 'F', 'amountLKR': 387},
        {'label': 'S', 'amountLKR': 0},
        {'label': 'S', 'amountLKR': 0},
      ],
    },
    'tripBreakdown': [
      {
        'id': 'RID-GD-277960',
        'serviceType': 'Ride Booking',
        'paymentMethod': 'Cash',
        'totalPaidLKR': 930,
        'driverEarningsLKR': 837,
      },
    ],
    'transactions': [
      {
        'id': 'DW-1',
        'bookingId': 'RID-GD-277960',
        'txType': 'cash_savings_deduction',
        'amountLKR': 0,
        'shortfallLKR': 93,
        'status': 'Pending Recovery',
        'note': '10% Cash savings deduction queued.',
      },
    ],
  };

  @override
  Future<void> setDriverAvailability({
    required bool isOnline,
    double? lat,
    double? lng,
    double? accuracyM,
  }) async {}

  @override
  Future<Map<String, dynamic>> fetchDriverDrivingTime() async => {
    'drivingTime': {
      'maxDrivingSeconds': 43200,
      'requiredOfflineSeconds': 21600,
      'drivingSecondsUsed': 0,
      'drivingSecondsRemaining': 43200,
      'offlineSecondsRemaining': 0,
      'isCooldownActive': false,
      'canGoOnline': true,
    },
  };

  @override
  Future<Map<String, dynamic>> fetchDriverDemandHeatmap({
    double? lat,
    double? lng,
  }) async => {
    'city': 'Colombo',
    'activeRequestsTotal': 1,
    'zones': [
      {
        'id': 'zone-1',
        'area': 'Kollupitiya',
        'city': 'Colombo',
        'lat': 6.9147,
        'lng': 79.8501,
        'activeRequestsCount': 1,
        'waitRangeLabel': '1-8 min',
        'intensity': 0.6,
      },
    ],
    'hourlyTrends': [
      {'hour': 8, 'label': '8 AM', 'tripsCount': 2, 'avgEarningsLKR': 450},
      {'hour': 18, 'label': '6 PM', 'tripsCount': 5, 'avgEarningsLKR': 620},
    ],
  };

  @override
  Future<Map<String, dynamic>> fetchDriverOpportunities({
    bool savedOnly = false,
    bool promotionsOnly = false,
    String? dateKey,
  }) async => {'city': 'Colombo', 'opportunities': const []};

  @override
  Future<Map<String, dynamic>> updateDriverPreferences({
    required bool acceptsRides,
    required bool acceptsParcels,
    required bool acceptsDeliveries,
  }) async {
    this.acceptsRides = acceptsRides;
    this.acceptsParcels = acceptsParcels;
    this.acceptsDeliveries = acceptsDeliveries;
    return {
      'acceptsRides': acceptsRides,
      'acceptsParcels': acceptsParcels,
      'acceptsDeliveries': acceptsDeliveries,
    };
  }
}

class _WaitingTripFakeApiClient extends _FakeApiClient {
  @override
  Future<Map<String, dynamic>> fetchDriverRequests({
    double? lat,
    double? lng,
  }) async => {
    'offers': const [],
    'activeTrip': {
      'id': 'ride-wait-1',
      'serviceType': 'Passenger Ride',
      'bookingMode': 'p2p',
      'title': 'Return Trip to Pettah',
      'subtitle': 'Kollupitiya -> Pettah -> Kollupitiya',
      'createdAt': 'Nov 20, 2:00 PM',
      'status': 'Waiting for Return',
      'paymentMethod': 'Cash',
      'paymentStatus': 'Cash on Completion (Pending)',
      'pickupAddress': 'Kollupitiya Junction',
      'pickupLat': 6.9147,
      'pickupLng': 79.8501,
      'destinationAddress': 'Pettah, Colombo',
      'destLat': 6.9355,
      'destLng': 79.8495,
      'tripType': 'return',
      'returnMode': 'wait_and_return',
      'currentLeg': 'outbound',
      'waitMinutes': 0,
      'waitSeconds': 0,
      'waitFeeLKR': 0,
      'perMinWaitLKR': 15,
      'returnPickupAddress': 'Pettah, Colombo',
      'returnDestinationAddress': 'Kollupitiya Junction',
      'outboundDistanceKm': 4.0,
      'returnDistanceKm': 4.0,
      'outboundFareLKR': 400,
      'returnFareLKR': 350,
      'distanceKm': 8.0,
      'subtotalLKR': 750,
      'deliveryOrServiceFeeLKR': 0,
      'discountLKR': 0,
      'totalPaidLKR': 750,
      'savingsEarnedLKR': 75,
      'etaMins': 15,
      'progressStep': 4,
    },
  };

  @override
  Future<Map<String, dynamic>> fetchDriverWallet() async => {
    'walletBalanceLKR': 1200,
    'pendingSavingsDebtLKR': 0,
    'transactions': const [],
  };
}

class _DropOffRaceFakeApiClient extends _FakeApiClient {
  final Completer<SriLankaLocation> firstReverseGeocode =
      Completer<SriLankaLocation>();
  int _revCalls = 0;

  @override
  Future<SriLankaLocation> reverseGeocode(double lat, double lng) async {
    _revCalls++;
    if (_revCalls == 1) {
      return firstReverseGeocode.future;
    }
    // Simulate backend returning a catalog hub id ('loc-kollupitiya') with slightly shifted coords
    return const SriLankaLocation(
      id: 'loc-kollupitiya',
      name: 'Near Kollupitiya Lane',
      area: 'Colombo 03',
      city: 'Colombo',
      address: 'Near Kollupitiya Lane, Colombo',
      lat: 6.9147,
      lng: 79.8501,
    );
  }

  @override
  Future<List<SriLankaLocation>> searchLocations(String query) async {
    if (query.toLowerCase().contains('galle')) {
      return const [
        SriLankaLocation(
          id: 'custom-galle-fort',
          name: 'Galle Face Hotel',
          area: 'Colombo 03',
          city: 'Colombo',
          address: 'Galle Road, Colombo 03',
          lat: 6.9204,
          lng: 79.8465,
        ),
      ];
    }
    return const [];
  }
}


class _CountingLocationService extends _FakeLocationService {
  int detailedCalls = 0;
  int fastCalls = 0;

  _CountingLocationService({required super.initialResult});

  @override
  Future<GpsFixResult> getCurrentFixDetailed() async {
    detailedCalls++;
    return initialResult;
  }

  @override
  Future<GpsFixResult> getFastFix({
    Duration maxCachedAge = const Duration(minutes: 3),
    Duration maxLastKnownAge = const Duration(minutes: 10),
  }) async {
    fastCalls++;
    return initialResult;
  }
}

class _AvailabilityRecordingApiClient extends _UberDriverFakeApiClient {
  final List<({bool isOnline, double? lat, double? lng})> calls = [];
  Completer<void>? gate;
  Object? failWith;

  @override
  Future<void> setDriverAvailability({
    required bool isOnline,
    double? lat,
    double? lng,
    double? accuracyM,
  }) async {
    calls.add((isOnline: isOnline, lat: lat, lng: lng));
    if (gate != null) await gate!.future;
    if (failWith != null) throw failWith!;
  }
}

CustomerProfile _driverToggleProfile() => CustomerProfile(
  id: 'usr-drv-toggle',
  accountId: 'GD-DRV-78',
  fullName: 'Nuwan Silva',
  phone: '+94771112233',
  email: 'nuwan@godude.lk',
  role: 'driver',
  memberSince: 'Nov 2026',
  monthsActive: 1,
  rating: 4.92,
  selectedLocationId: 'loc-kollupitiya',
  savedAddresses: const [],
  bankAccounts: const [],
  driverProfile: DriverProfileInfo(
    id: 'drv-toggle-1',
    vehicleType: VehicleTypeId.bike,
    vehicleName: 'Honda Dio',
    plateNumber: 'WP BGH-1234',
    licenseNumber: 'B-8877665',
    isOnline: false,
    isAvailable: false,
    isVerified: true,
    vehicleApproved: true,
    rating: 4.92,
    totalTrips: 15,
  ),
);

Future<void> _pumpDriverToggleView(
  WidgetTester tester, {
  required _AvailabilityRecordingApiClient api,
  required _CountingLocationService loc,
}) async {
  tester.view.physicalSize = const Size(412, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.lightTheme,
      home: Scaffold(
        body: DriverModeView(
          apiClient: api,
          socketService: SocketService(),
          locationService: loc,
          profile: _driverToggleProfile(),
          locations: _testLocations,
          showTopNavBar: false,
          onProfileUpdated: () {},
          onBackHome: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

_CountingLocationService _toggleLocationService() => _CountingLocationService(
  initialResult: const GpsFixResult(
    fix: GpsFix(lat: 6.9147, lng: 79.8501, accuracyM: 12),
    status: GpsFixStatus.ok,
  ),
);

void _registerDriverOnlineOfflineSpeedTests() {
  testWidgets(
    'Driver goes online instantly (before the server answers) and keeps the same map instance',
    (WidgetTester tester) async {
      final api = _AvailabilityRecordingApiClient()..gate = Completer<void>();
      final loc = _toggleLocationService();
      addTearDown(loc.disposeFake);
      await _pumpDriverToggleView(tester, api: api, loc: loc);

      final mapStateOffline = tester.state(find.byType(LiveRouteMap));
      expect(find.text("You're offline"), findsOneWidget);

      await tester.tap(find.text('Go Online'));
      // Server call is still pending: the UI must already be online.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(api.calls.single.isOnline, isTrue);
      expect(api.calls.single.lat, 6.9147);
      expect(find.text("You're online"), findsOneWidget);
      expect(find.text('TODAY'), findsOneWidget);

      // Only a quick fix lookup was needed; the Online switch used no slow lookup.
      expect(loc.fastCalls, 1);

      // The very same map State object moved into the full-screen layout.
      expect(identical(tester.state(find.byType(LiveRouteMap)), mapStateOffline),
          isTrue);

      api.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text("You're online"), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Driver goes offline instantly with no GPS lookup, no coordinates, and the map is reused',
    (WidgetTester tester) async {
      final api = _AvailabilityRecordingApiClient();
      final loc = _toggleLocationService();
      addTearDown(loc.disposeFake);
      await _pumpDriverToggleView(tester, api: api, loc: loc);

      await tester.tap(find.text('Go Online'));
      await tester.pumpAndSettle();
      expect(find.text("You're online"), findsOneWidget);
      final mapStateOnline = tester.state(find.byType(LiveRouteMap));

      loc.detailedCalls = 0;
      loc.fastCalls = 0;
      api.calls.clear();
      api.gate = Completer<void>();

      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Go Offline'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // UI is offline while the server request is still in flight.
      expect(find.text('Go Online'), findsOneWidget);
      expect(api.calls.single.isOnline, isFalse);
      expect(api.calls.single.lat, isNull);
      expect(api.calls.single.lng, isNull);
      expect(loc.detailedCalls, 0);
      expect(loc.fastCalls, 0);
      expect(identical(tester.state(find.byType(LiveRouteMap)), mapStateOnline),
          isTrue);

      api.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Go Online'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Rejected Go Online rolls back to offline with the server message',
    (WidgetTester tester) async {
      final api = _AvailabilityRecordingApiClient()
        ..failWith = Exception('Rest offline for 2 hr before going back online.');
      final loc = _toggleLocationService();
      addTearDown(loc.disposeFake);
      await _pumpDriverToggleView(tester, api: api, loc: loc);

      await tester.tap(find.text('Go Online'));
      await tester.pumpAndSettle();

      expect(find.text("You're online"), findsNothing);
      expect(find.text('Go Online'), findsOneWidget);
      expect(find.textContaining('Rest offline for 2 hr'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Go Online is blocked with a clear message when GPS is unavailable',
    (WidgetTester tester) async {
      final api = _AvailabilityRecordingApiClient();
      final loc = _CountingLocationService(
        initialResult: const GpsFixResult(
          status: GpsFixStatus.serviceDisabled,
          errorMessage: 'Location services are turned off. Please turn on GPS to continue.',
        ),
      );
      addTearDown(loc.disposeFake);
      await _pumpDriverToggleView(tester, api: api, loc: loc);

      await tester.tap(find.text('Go Online'));
      await tester.pumpAndSettle();

      expect(api.calls, isEmpty);
      expect(find.text("You're online"), findsNothing);
      expect(find.textContaining('turn on GPS'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}

void _registerDriverFullScreenAndDropOffTests() {
  testWidgets(
    'DriverModeView switches to full-screen online map, expands swipe-up panel without commission promo, opens Driving time, and goes offline',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fullScreenStates = <bool>[];
      final fakeLoc = _FakeLocationService(
        initialResult: GpsFixResult(
          fix: const GpsFix(
            lat: 6.9147,
            lng: 79.8501,
            accuracyM: 12,
            speedKmh: 0,
            heading: 0,
          ),
          status: GpsFixStatus.ok,
        ),
      );
      addTearDown(fakeLoc.disposeFake);

      final driverProfile = CustomerProfile(
        id: 'usr-drv-fs',
        accountId: 'GD-DRV-77',
        fullName: 'Nuwan Silva',
        phone: '+94771112233',
        email: 'nuwan@godude.lk',
        role: 'driver',
        memberSince: 'Nov 2026',
        monthsActive: 1,
        rating: 4.92,
        selectedLocationId: 'loc-kollupitiya',
        savedAddresses: const [],
        bankAccounts: const [],
        driverProfile: DriverProfileInfo(
          id: 'drv-fs-1',
          vehicleType: VehicleTypeId.bike,
          vehicleName: 'Honda Dio',
          plateNumber: 'WP BGH-1234',
          licenseNumber: 'B-8877665',
          isOnline: false,
          isAvailable: false,
          isVerified: true,
          vehicleApproved: true,
          rating: 4.92,
          totalTrips: 15,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: DriverModeView(
              apiClient: _UberDriverFakeApiClient(),
              socketService: SocketService(),
              locationService: fakeLoc,
              profile: driverProfile,
              locations: _testLocations,
              showTopNavBar: false,
              onFullScreenModeChanged: fullScreenStates.add,
              onProfileUpdated: () {},
              onBackHome: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text("You're offline"), findsOneWidget);
      expect(find.text('Go Online'), findsOneWidget);
      expect(fullScreenStates.last, isFalse);

      // Tap Go Online -> immediately enters full-screen online mode
      await tester.tap(find.text('Go Online'));
      await tester.pumpAndSettle();

      expect(fullScreenStates.last, isTrue);
      expect(find.text('TODAY'), findsOneWidget);
      expect(find.text("You're online"), findsOneWidget);
      expect(find.text('Incoming Ride Requests'), findsNothing);
      expect(find.textContaining('0% commission'), findsNothing);

      // Tap Safety Shield to verify Safety Toolkit modal
      await tester.tap(find.byIcon(Icons.shield_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Safety Toolkit'), findsOneWidget);
      expect(find.text('Emergency assistance'), findsOneWidget);
      expect(find.text('Proof of trip status'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();

      // Expand the Trip Planner panel without the removed circular GO OFFLINE dock button.
      await tester.tap(find.byIcon(Icons.format_list_bulleted_rounded));
      await tester.pumpAndSettle();

      expect(find.text('Trip Planner'), findsOneWidget);
      expect(find.text('See Earnings Trends'), findsOneWidget);
      expect(find.text('See driving time'), findsOneWidget);
      expect(find.text('Waybill'), findsOneWidget);
      expect(find.text('GO OFFLINE'), findsNothing);
      expect(find.text('Incoming Ride Requests'), findsNothing);
      expect(find.textContaining('Wallet:'), findsNothing);
      expect(find.textContaining('0% commission'), findsNothing);

      // Tap See Earnings Trends inside Trip Planner -> enters full-screen Trends sheet & hides bottom nav
      await tester.tap(find.text('See Earnings Trends'));
      await tester.pumpAndSettle();

      expect(fullScreenStates.last, isTrue);
      expect(find.text('Earnings Trends'), findsOneWidget);
      expect(find.text('Hourly trends'), findsOneWidget);
      expect(find.text('See charts'), findsOneWidget);

      // Toggle See charts pill -> smoothly expands trends sheet & reveals Busiest Hours breakdown
      await tester.tap(find.text('See charts'));
      await tester.pumpAndSettle();
      expect(find.text('See map'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining('Busiest Hours'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('Busiest Hours'), findsOneWidget);

      // Return to Trip Planner -> re-open Driving Time
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.format_list_bulleted_rounded));
      await tester.pumpAndSettle();

      // Open Driving time screen and verify 12-hour & 6-hour policy cards
      await tester.tap(find.text('See driving time'));
      await tester.pumpAndSettle();

      expect(find.text('Driving time'), findsOneWidget);
      expect(find.text('Offline time remaining'), findsOneWidget);
      expect(find.text('Driving time available'), findsOneWidget);
      expect(find.text('0 min'), findsOneWidget);
      expect(find.text('12 hr 0 min'), findsOneWidget);
      expect(find.text('Maximum Driving Time'), findsOneWidget);
      expect(find.text('6 Hours Offline'), findsOneWidget);

      // Return to full-screen online map, open Home Overview & tap Go Offline button
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Go Offline'));
      await tester.pumpAndSettle();

      expect(fullScreenStates.last, isFalse);
      expect(find.text("You're offline"), findsOneWidget);
      expect(find.text('Go Online'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PickDropView locks selected drop-off against stale async reverseGeocode and background GPS updates',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final raceApi = _DropOffRaceFakeApiClient();
      SriLankaLocation currentLoc = _testLocations.first;
      late StateSetter outerSetState;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: StatefulBuilder(
            builder: (ctx, setState) {
              outerSetState = setState;
              return Scaffold(
                body: PickDropView(
                  initialMode: 'p2p',
                  initialIsParcel: false,
                  locations: _testLocations,
                  currentLocation: currentLoc,
                  vehicles: _testVehicles,
                  apiClient: raceApi,
                  onBookingCreated: (_) {},
                  onBackHome: () {},
                  onGoToActivity: () {},
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

    // Tap DROP row to open PickMe location search, then select 'Galle Face Hotel'
    await tester.tap(find.text('DROP').first);
    await tester.pumpAndSettle();

    final dropField = find.widgetWithText(TextField, 'Where are you going?');
    expect(dropField, findsOneWidget);
    await tester.enterText(dropField, 'Galle');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

      await tester.tap(find.text('Galle Face Hotel').first);
      await tester.pumpAndSettle();

      // Advance to route view & confirm 'Galle Face Hotel' is locked as drop-off
      expect(find.textContaining('Galle Face Hotel'), findsWidgets);

      // Even if background GPS updates widget.currentLocation to match another hub,
      // the user's selected drop-off must NEVER change!
      outerSetState(() {
        currentLoc = _testLocations[1];
      });
      await tester.pumpAndSettle();

      expect(find.textContaining('Galle Face Hotel'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
      'Partner App Glass Experience Mode toggle works in Driver Menu and Restaurant Account portals',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'godude_access_token': 'tok-part'});
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await ThemeController.instance.setMode(ThemeMode.light);
    });

    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;

    // 1. Driver Partner Menu -> Glass Appearance toggle switches to Dark Frost Mode
    await tester.pumpWidget(
      GoDudePartnerApp(
        key: const ValueKey('partner-glass-driver'),
        apiClient: _FakeApiClient(role: 'driver'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Menu'));
    await tester.pumpAndSettle();

    expect(find.text('Glass Appearance'), findsOneWidget);
    expect(ThemeController.instance.isDarkMode, isFalse);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(ThemeController.instance.isDarkMode, isTrue);

    // Visit Discover & Inbox in Dark Frost Mode to ensure clean rendering
    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();
    expect(find.text('Discover'), findsWidgets);
    await tester.tap(find.text('Inbox'));
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsWidgets);

    // 2. Restaurant Partner Account -> Glass Appearance toggle switches back to Light Frost Mode
    await tester.pumpWidget(
      GoDudePartnerApp(
        key: const ValueKey('partner-glass-merchant'),
        apiClient: _FakeApiClient(role: 'merchant'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();

    expect(find.text('Glass Appearance'), findsOneWidget);
    expect(ThemeController.instance.isDarkMode, isTrue);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(ThemeController.instance.isDarkMode, isFalse);
    expect(tester.takeException(), isNull);
  });
}
