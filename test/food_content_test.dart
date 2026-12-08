import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:godude_app/components/visual_assets.dart';
import 'package:godude_app/screens/foods_view.dart';
import 'package:godude_app/types/godude.dart';
import 'package:godude_app/utils/calculations.dart';

const _loc = SriLankaLocation(
  id: 'loc-kollupitiya',
  name: 'Kollupitiya Junction',
  area: 'Colombo 03',
  city: 'Colombo',
  address: 'Galle Rd, Colombo 03',
  lat: 6.9147,
  lng: 79.8501,
);

CustomerProfile _profile() => CustomerProfile(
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
);

Widget _foods(List<FoodCategory> categories) => MaterialApp(
  home: Scaffold(
    body: FoodsView(
      restaurants: const [],
      foodItems: const [],
      foodCategories: categories,
      cart: const [],
      offers: const [],
      currentLocation: _loc,
      profile: _profile(),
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
);

void main() {
  group('FoodCategory', () {
    test('parses API json and falls back to the name for the search query', () {
      final c = FoodCategory.fromJson({
        'id': 'cat-pizza',
        'name': 'Pizza',
        'query': '',
        'imageUrl': '/api/media/sample/foods/pizza/a.jpg',
      });
      expect(c.query, 'Pizza');
      expect(c.illustrationType, 'kottu');
      expect(c.imageUrl, startsWith('/api/media/'));
    });
  });

  group('Image URLs', () {
    setUp(() {
      dotenv.loadFromString(envString: 'API_BASE_URL=https://api.example.test');
    });
    tearDown(dotenv.clean);

    test('relative media URLs resolve against the API host', () {
      expect(
        FoodIllustration.resolveImageUrl('/api/media/a/b.jpg'),
        endsWith('/api/media/a/b.jpg'),
      );
      expect(
        FoodIllustration.resolveImageUrl('https://cdn.example.com/x.jpg'),
        'https://cdn.example.com/x.jpg',
      );
      expect(FoodIllustration.resolveImageUrl(''), isNull);
      expect(FoodIllustration.resolveImageUrl('not a url'), isNull);
    });

    test('Restaurant and FoodItem keep the URLs sent by the backend', () {
      final r = Restaurant.fromJson({
        'id': 'r1',
        'name': 'R',
        'tagline': 't',
        'city': 'c',
        'address': 'a',
        'rating': 4.5,
        'reviewCount': 1,
        'deliveryTimeMins': 20,
        'deliveryFeeLKR': 100,
        'distanceKm': 1.0,
        'coverUrl': '/api/media/c.jpg',
      });
      expect(r.coverUrl, '/api/media/c.jpg');
      expect(r.logoUrl, '');
    });
  });

  test('local coverage filter keeps restaurant image URLs', () {
    final r = Restaurant.fromJson({
      'id': 'r1',
      'name': 'R',
      'tagline': 't',
      'city': 'c',
      'address': 'a',
      'lat': 9.66,
      'lng': 80.02,
      'rating': 4.5,
      'reviewCount': 1,
      'deliveryTimeMins': 20,
      'deliveryFeeLKR': 100,
      'distanceKm': 1.0,
      'coverUrl': '/api/media/c.jpg',
      'logoUrl': '/api/media/l.jpg',
    });
    final out = filterRestaurantsByLocationCoverage([r], 9.6615, 80.0255);
    expect(out.single.coverUrl, '/api/media/c.jpg');
    expect(out.single.logoUrl, '/api/media/l.jpg');
  });

  test('restaurantImageUrl falls back to a menu item photo', () {
    const r = Restaurant(
      id: 'r1',
      name: 'R',
      tagline: '',
      city: '',
      address: '',
      rating: 4,
      reviewCount: 1,
      deliveryTimeMins: 20,
      deliveryFeeLKR: 100,
      distanceKm: 1,
      isOpen: true,
      cuisineTags: [],
      bannerColor: '#000',
      illustrationType: 'kottu',
    );
    const item = FoodItem(
      id: 'f1',
      restaurantId: 'r1',
      name: 'x',
      category: 'c',
      description: '',
      priceLKR: 1,
      largePriceDeltaLKR: 0,
      prepTimeMins: 1,
      calories: 1,
      illustrationType: 'kottu',
      imageUrl: '/api/media/dish.jpg',
      availableAddons: [],
    );
    expect(restaurantImageUrl(r, const [item]), '/api/media/dish.jpg');
    expect(restaurantImageUrl(r, const []), '');
  });

  testWidgets('FoodIllustration falls back to the painter without crashing', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 80,
          height: 80,
          child: FoodIllustration(
            type: 'burger',
            imageUrl: '/api/media/missing.jpg',
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(FoodIllustration), findsOneWidget);
  });

  testWidgets('FoodsView shows the categories delivered by the backend', (
    tester,
  ) async {
    await tester.pumpWidget(
      _foods(const [
        FoodCategory(id: 'c1', name: 'Pizza', query: 'Pizza'),
        FoodCategory(id: 'c2', name: 'Fried Chicken', query: 'Fried Chicken'),
      ]),
    );
    await tester.pump();
    expect(find.text('Popular Categories'), findsWidgets);
    expect(find.text('Pizza'), findsOneWidget);
    expect(find.text('Fried Chicken'), findsOneWidget);
    // Nothing is hard-coded in the app any more.
    expect(find.text('Rice & Curry'), findsNothing);
  });

  testWidgets('FoodsView hides the category strip when there are none', (
    tester,
  ) async {
    await tester.pumpWidget(_foods(const []));
    await tester.pump();
    expect(find.text('Popular Categories'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
