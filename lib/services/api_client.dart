import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../types/godude.dart';
import 'app_config.dart';

class ApiException implements Exception {
  final int statusCode;
  final String message;

  const ApiException(this.statusCode, this.message);

  @override
  String toString() => message;
}

class BootstrapPayload {
  final List<SriLankaLocation> locations;
  final List<VehicleOption> vehicles;
  final List<Restaurant> restaurants;
  final List<FoodItem> foodItems;
  final List<FoodCategory> foodCategories;
  final Map<String, String> appImages;
  final List<CharityOrganization> charities;
  final List<PromotionalOffer> offers;
  final List<BusinessMembershipPlan> membershipPlans;
  final double savingsPct;
  final double rideSavingsPct;
  final double parcelSavingsPct;

  const BootstrapPayload({
    required this.locations,
    required this.vehicles,
    required this.restaurants,
    required this.foodItems,
    this.foodCategories = const [],
    this.appImages = const {},
    required this.charities,
    required this.offers,
    required this.membershipPlans,
    this.savingsPct = 10.0,
    this.rideSavingsPct = 10.0,
    this.parcelSavingsPct = 10.0,
  });
}

class RideVehicleEstimate {
  final VehicleTypeId vehicleType;
  final String name;
  final int etaMins;
  final int nearbyCount;
  final int baseFareLKR;
  final int distanceChargeLKR;
  final int parcelHandlingFeeLKR;
  final int outboundFareLKR;
  final int returnFareLKR;
  final int waitMinutes;
  final int waitFeeLKR;
  final int totalFareLKR;
  final int savingsAllocationLKR;

  const RideVehicleEstimate({
    required this.vehicleType,
    required this.name,
    required this.etaMins,
    required this.nearbyCount,
    required this.baseFareLKR,
    required this.distanceChargeLKR,
    required this.parcelHandlingFeeLKR,
    this.outboundFareLKR = 0,
    this.returnFareLKR = 0,
    this.waitMinutes = 0,
    this.waitFeeLKR = 0,
    required this.totalFareLKR,
    required this.savingsAllocationLKR,
  });

  factory RideVehicleEstimate.fromJson(Map<String, dynamic> json) =>
      RideVehicleEstimate(
        vehicleType: parseVehicleTypeId(json['vehicleType'] as String),
        name: json['name'] as String,
        etaMins: (json['etaMins'] as num).toInt(),
        nearbyCount: (json['nearbyCount'] as num?)?.toInt() ?? 0,
        baseFareLKR: (json['baseFareLKR'] as num).toInt(),
        distanceChargeLKR: (json['distanceChargeLKR'] as num).toInt(),
        parcelHandlingFeeLKR: (json['parcelHandlingFeeLKR'] as num).toInt(),
        outboundFareLKR:
            (json['outboundFareLKR'] as num?)?.toInt() ??
            (json['totalFareLKR'] as num).toInt(),
        returnFareLKR: (json['returnFareLKR'] as num?)?.toInt() ?? 0,
        waitMinutes: (json['waitMinutes'] as num?)?.toInt() ?? 0,
        waitFeeLKR: (json['waitFeeLKR'] as num?)?.toInt() ?? 0,
        totalFareLKR: (json['totalFareLKR'] as num).toInt(),
        savingsAllocationLKR: (json['savingsAllocationLKR'] as num).toInt(),
      );
}

class RideEstimateResponse {
  final String tripType;
  final double distanceKm;
  final double outboundDistanceKm;
  final double returnDistanceKm;
  final int estimatedMinutes;
  final int outboundEstimatedMinutes;
  final int returnEstimatedMinutes;
  final String routeSource;
  final List<LatLngCoord> polyline;
  final List<LatLngCoord> returnPolyline;
  final List<RideVehicleEstimate> estimates;

  const RideEstimateResponse({
    this.tripType = 'one_way',
    required this.distanceKm,
    this.outboundDistanceKm = 0,
    this.returnDistanceKm = 0,
    required this.estimatedMinutes,
    this.outboundEstimatedMinutes = 0,
    this.returnEstimatedMinutes = 0,
    required this.routeSource,
    required this.polyline,
    this.returnPolyline = const [],
    required this.estimates,
  });

  factory RideEstimateResponse.fromJson(Map<String, dynamic> json) =>
      RideEstimateResponse(
        tripType: json['tripType'] as String? ?? 'one_way',
        distanceKm: (json['distanceKm'] as num).toDouble(),
        outboundDistanceKm:
            (json['outboundDistanceKm'] as num?)?.toDouble() ??
            (json['distanceKm'] as num).toDouble(),
        returnDistanceKm: (json['returnDistanceKm'] as num?)?.toDouble() ?? 0,
        estimatedMinutes: (json['estimatedMinutes'] as num).toInt(),
        outboundEstimatedMinutes:
            (json['outboundEstimatedMinutes'] as num?)?.toInt() ??
            (json['estimatedMinutes'] as num).toInt(),
        returnEstimatedMinutes:
            (json['returnEstimatedMinutes'] as num?)?.toInt() ?? 0,
        routeSource: json['routeSource'] as String? ?? 'google',
        polyline: (json['polyline'] as List<dynamic>? ?? [])
            .map((e) => LatLngCoord.fromJson(e as Map<String, dynamic>))
            .toList(),
        returnPolyline: (json['returnPolyline'] as List<dynamic>? ?? [])
            .map((e) => LatLngCoord.fromJson(e as Map<String, dynamic>))
            .toList(),
        estimates: (json['estimates'] as List<dynamic>? ?? [])
            .map((e) => RideVehicleEstimate.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class SavingsSummaryResponse {
  final String currentYearMonth;
  final int totalBalanceLKR;
  final int pendingBalanceLKR;
  final int currentMonthSavedLKR;
  final int totalWithdrawnLKR;
  final int totalDonatedLKR;
  final double savingsPct;
  final double? rideSavingsPct;
  final double? parcelSavingsPct;
  final List<SavingsTransaction> transactions;

  const SavingsSummaryResponse({
    required this.currentYearMonth,
    required this.totalBalanceLKR,
    this.pendingBalanceLKR = 0,
    required this.currentMonthSavedLKR,
    required this.totalWithdrawnLKR,
    required this.totalDonatedLKR,
    this.savingsPct = 10.0,
    this.rideSavingsPct,
    this.parcelSavingsPct,
    required this.transactions,
  });

  factory SavingsSummaryResponse.fromJson(Map<String, dynamic> json) {
    final summary = json['summary'] as Map<String, dynamic>;
    return SavingsSummaryResponse(
      currentYearMonth: json['currentYearMonth'] as String,
      totalBalanceLKR: (summary['totalBalanceLKR'] as num).toInt(),
      pendingBalanceLKR: (summary['pendingBalanceLKR'] as num?)?.toInt() ?? 0,
      currentMonthSavedLKR: (summary['currentMonthSavedLKR'] as num).toInt(),
      totalWithdrawnLKR: (summary['totalWithdrawnLKR'] as num).toInt(),
      totalDonatedLKR: (summary['totalDonatedLKR'] as num).toInt(),
      savingsPct: (json['savingsPct'] as num?)?.toDouble() ?? 10.0,
      rideSavingsPct: (json['rideSavingsPct'] as num?)?.toDouble(),
      parcelSavingsPct: (json['parcelSavingsPct'] as num?)?.toDouble(),
      transactions: (json['transactions'] as List<dynamic>? ?? [])
          .map((e) => SavingsTransaction.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

class ApiClient {
  static const _baseAccessKey = 'godude_access_token';
  static const _baseRefreshKey = 'godude_refresh_token';
  static const Duration _timeout = Duration(seconds: 10);

  final http.Client _http;
  final String storagePrefix;
  void Function(String newAccessToken)? onTokenRefreshed;
  String? _accessToken;
  String? _refreshToken;
  Future<bool>? _refreshInFlight;

  ApiClient({
    http.Client? httpClient,
    this.storagePrefix = '',
    this.onTokenRefreshed,
  }) : _http = httpClient ?? http.Client();

  String get _accessKey => storagePrefix.isEmpty
      ? _baseAccessKey
      : 'godude_${storagePrefix}access_token';
  String get _refreshKey => storagePrefix.isEmpty
      ? _baseRefreshKey
      : 'godude_${storagePrefix}refresh_token';

  String? get accessToken => _accessToken;
  bool get hasSession => _accessToken != null && _accessToken!.isNotEmpty;

  Future<void> restoreSession() async {
    final prefs = await SharedPreferences.getInstance();
    _accessToken =
        prefs.getString(_accessKey) ?? prefs.getString(_baseAccessKey);
    _refreshToken =
        prefs.getString(_refreshKey) ?? prefs.getString(_baseRefreshKey);
  }

  Future<void> _saveTokens(String access, String refresh) async {
    _accessToken = access;
    _refreshToken = refresh;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_accessKey, access);
    await prefs.setString(_refreshKey, refresh);
  }

  Future<void> clearSession() async {
    if (_refreshToken != null) {
      await _http
          .post(
            Uri.parse('${AppConfig.apiBaseUrl}/api/auth/logout'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'refreshToken': _refreshToken}),
          )
          .timeout(const Duration(seconds: 3))
          .catchError((_) => http.Response('', 200));
    }
    _accessToken = null;
    _refreshToken = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_accessKey);
    await prefs.remove(_refreshKey);
  }

  Future<bool> _refreshAccessToken() async {
    if (_refreshInFlight != null) {
      return _refreshInFlight!;
    }
    if (_refreshToken == null || _refreshToken!.isEmpty) return false;
    final future = _doRefreshAccessToken();
    _refreshInFlight = future;
    try {
      return await future;
    } finally {
      _refreshInFlight = null;
    }
  }

  Future<bool> _doRefreshAccessToken() async {
    if (_refreshToken == null || _refreshToken!.isEmpty) return false;
    final resp = await _http
        .post(
          Uri.parse('${AppConfig.apiBaseUrl}/api/auth/refresh'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'refreshToken': _refreshToken}),
        )
        .timeout(_timeout);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final newAccess = data['accessToken'] as String;
      final newRefresh = data['refreshToken'] as String;
      await _saveTokens(newAccess, newRefresh);
      onTokenRefreshed?.call(newAccess);
      return true;
    }
    await clearSession();
    return false;
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
    bool retry = true,
  }) async {
    final uri = Uri.parse('${AppConfig.apiBaseUrl}$path');
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (auth && _accessToken != null) 'Authorization': 'Bearer $_accessToken',
    };

    late http.Response resp;
    switch (method) {
      case 'GET':
        resp = await _http.get(uri, headers: headers).timeout(_timeout);
        break;
      case 'POST':
        resp = await _http
            .post(
              uri,
              headers: headers,
              body: body != null ? jsonEncode(body) : null,
            )
            .timeout(_timeout);
        break;
      case 'PATCH':
        resp = await _http
            .patch(
              uri,
              headers: headers,
              body: body != null ? jsonEncode(body) : null,
            )
            .timeout(_timeout);
        break;
      case 'DELETE':
        resp = await _http.delete(uri, headers: headers).timeout(_timeout);
        break;
      default:
        throw UnsupportedError('Unsupported method $method');
    }

    if (resp.statusCode == 401 && auth && retry) {
      final refreshed = await _refreshAccessToken();
      if (refreshed) {
        return _request(method, path, body: body, auth: auth, retry: false);
      }
    }

    final decoded = resp.body.isNotEmpty
        ? jsonDecode(resp.body) as Map<String, dynamic>
        : <String, dynamic>{};

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw ApiException(
        resp.statusCode,
        decoded['error'] as String? ?? 'Request failed (${resp.statusCode})',
      );
    }
    return decoded;
  }

  // ==================== AUTH ====================
  Future<Map<String, dynamic>> requestOtp(String phone) {
    return _request(
      'POST',
      '/api/auth/request-otp',
      body: {'phone': phone},
      auth: false,
    );
  }

  Future<bool> verifyOtp({
    required String phone,
    required String otp,
    String? fullName,
    String? email,
    String role = 'customer',
  }) async {
    final res = await _request(
      'POST',
      '/api/auth/verify-otp',
      body: {
        'phone': phone,
        'otp': otp,
        if (fullName != null && fullName.trim().isNotEmpty)
          'fullName': fullName.trim(),
        if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
        'role': role,
      },
      auth: false,
    );
    await _saveTokens(
      res['accessToken'] as String,
      res['refreshToken'] as String,
    );
    return res['isNewUser'] as bool? ?? false;
  }

  Future<bool> signInWithGoogle({
    required String idToken,
    String role = 'customer',
  }) async {
    final res = await _request(
      'POST',
      '/api/auth/google',
      body: {'idToken': idToken, 'role': role},
      auth: false,
    );
    await _saveTokens(
      res['accessToken'] as String,
      res['refreshToken'] as String,
    );
    return res['isNewUser'] as bool? ?? false;
  }

  // ==================== BOOTSTRAP & PROFILE ====================
  Future<BootstrapPayload> fetchBootstrap() async {
    final res = await _request('GET', '/api/bootstrap', auth: false);
    return BootstrapPayload(
      locations: (res['locations'] as List<dynamic>)
          .map((e) => SriLankaLocation.fromJson(e as Map<String, dynamic>))
          .toList(),
      vehicles: (res['vehicles'] as List<dynamic>)
          .map((e) => VehicleOption.fromJson(e as Map<String, dynamic>))
          .toList(),
      restaurants: (res['restaurants'] as List<dynamic>)
          .map((e) => Restaurant.fromJson(e as Map<String, dynamic>))
          .toList(),
      foodItems: (res['foodItems'] as List<dynamic>)
          .map((e) => FoodItem.fromJson(e as Map<String, dynamic>))
          .toList(),
      foodCategories: (res['foodCategories'] as List<dynamic>? ?? const [])
          .map((e) => FoodCategory.fromJson(e as Map<String, dynamic>))
          .toList(),
      appImages: {
        for (final e
            in (res['appImages'] as Map<String, dynamic>? ?? const {}).entries)
          if (e.value is String) e.key: e.value as String,
      },
      charities: (res['charities'] as List<dynamic>)
          .map((e) => CharityOrganization.fromJson(e as Map<String, dynamic>))
          .toList(),
      offers: (res['offers'] as List<dynamic>)
          .map((e) => PromotionalOffer.fromJson(e as Map<String, dynamic>))
          .toList(),
      membershipPlans: (res['membershipPlans'] as List<dynamic>)
          .map(
            (e) => BusinessMembershipPlan.fromJson(e as Map<String, dynamic>),
          )
          .toList(),
      savingsPct:
          ((res['savingsConfig'] as Map<String, dynamic>?)?['savingsPct']
                  as num?)
              ?.toDouble() ??
          10.0,
      rideSavingsPct:
          ((res['savingsConfig'] as Map<String, dynamic>?)?['rideSavingsPct']
                  as num?)
              ?.toDouble() ??
          10.0,
      parcelSavingsPct:
          ((res['savingsConfig'] as Map<String, dynamic>?)?['parcelSavingsPct']
                  as num?)
              ?.toDouble() ??
          10.0,
    );
  }

  Future<CustomerProfile> fetchProfile() async {
    final res = await _request('GET', '/api/me');
    return CustomerProfile.fromJson(res);
  }

  // ==================== FAVOURITE RESTAURANTS ====================
  Future<List<String>> fetchFavoriteRestaurantIds() async {
    final res = await _request('GET', '/api/foods/favorites');
    return (res['favoriteRestaurantIds'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toList();
  }

  Future<List<String>> addFavoriteRestaurant(String restaurantId) async {
    final res = await _request('POST', '/api/foods/favorites/$restaurantId');
    return (res['favoriteRestaurantIds'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toList();
  }

  Future<List<String>> removeFavoriteRestaurant(String restaurantId) async {
    final res = await _request('DELETE', '/api/foods/favorites/$restaurantId');
    return (res['favoriteRestaurantIds'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toList();
  }

  Future<CustomerProfile> updateProfile({
    String? fullName,
    String? email,
    String? selectedLocationId,
  }) async {
    final res = await _request(
      'PATCH',
      '/api/me',
      body: {
        'fullName': ?fullName,
        'email': ?email,
        'selectedLocationId': ?selectedLocationId,
      },
    );
    return CustomerProfile.fromJson(res);
  }

  Future<SavedAddress> addSavedAddress({
    required String label,
    required String addressLine,
    required String city,
    String landmark = '',
    double? lat,
    double? lng,
  }) async {
    final res = await _request(
      'POST',
      '/api/me/addresses',
      body: {
        'label': label,
        'addressLine': addressLine,
        'city': city,
        'landmark': landmark,
        'lat': ?lat,
        'lng': ?lng,
      },
    );
    return SavedAddress.fromJson(res);
  }

  Future<BankAccount> addBankAccount({
    required String bankName,
    required String branchName,
    required String accountHolder,
    required String accountNumber,
  }) async {
    final res = await _request(
      'POST',
      '/api/me/bank-accounts',
      body: {
        'bankName': bankName,
        'branchName': branchName,
        'accountHolder': accountHolder,
        'accountNumber': accountNumber,
      },
    );
    return BankAccount.fromJson(res);
  }

  // ==================== RIDES & DISPATCH ====================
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
  }) async {
    final res = await _request(
      'POST',
      '/api/rides/estimate',
      body: {
        'originLat': originLat,
        'originLng': originLng,
        'destLat': destLat,
        'destLng': destLng,
        'isParcel': isParcel,
        'tripType': tripType,
        'returnMode': returnMode,
        'waitMinutes': waitMinutes,
        'returnOriginLat': ?returnOriginLat,
        'returnOriginLng': ?returnOriginLng,
        'returnDestLat': ?returnDestLat,
        'returnDestLng': ?returnDestLng,
      },
    );
    return RideEstimateResponse.fromJson(res);
  }

  Future<List<NearbyDriver>> fetchNearbyDrivers({
    required double lat,
    required double lng,
    double radiusKm = 8,
    String? vehicleType,
  }) async {
    final q = StringBuffer(
      '/api/drivers/nearby?lat=$lat&lng=$lng&radiusKm=$radiusKm',
    );
    if (vehicleType != null) q.write('&vehicleType=$vehicleType');
    final res = await _request('GET', q.toString());
    return (res['drivers'] as List<dynamic>? ?? [])
        .map((e) => NearbyDriver.fromJson(e as Map<String, dynamic>))
        .toList();
  }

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
    final res = await _request(
      'POST',
      '/api/rides',
      body: {
        'bookingMode': bookingMode,
        'isParcel': isParcel,
        'tripType': tripType,
        'returnMode': returnMode,
        'waitMinutes': waitMinutes,
        'vehicleType': vehicleType.name,
        'pickupAddress': pickupAddress,
        'pickupLat': pickupLat,
        'pickupLng': pickupLng,
        'destinationAddress': ?destinationAddress,
        'destLat': ?destLat,
        'destLng': ?destLng,
        if (returnPickupAddress != null && returnPickupAddress.isNotEmpty)
          'returnPickupAddress': returnPickupAddress,
        'returnPickupLat': ?returnPickupLat,
        'returnPickupLng': ?returnPickupLng,
        if (returnDestinationAddress != null &&
            returnDestinationAddress.isNotEmpty)
          'returnDestinationAddress': returnDestinationAddress,
        'returnDestLat': ?returnDestLat,
        'returnDestLng': ?returnDestLng,
        if (returnScheduledAt != null && returnScheduledAt.isNotEmpty)
          'returnScheduledAt': returnScheduledAt,
        if (parcelNote != null && parcelNote.isNotEmpty)
          'parcelNote': parcelNote,
        'paymentMethod': paymentMethod,
        if (promoCode != null && promoCode.isNotEmpty) 'promoCode': promoCode,
        if (idempotencyKey != null && idempotencyKey.isNotEmpty)
          'idempotencyKey': idempotencyKey,
      },
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<ActivityBooking> retryRideDispatch(String bookingId) async {
    final res = await _request('POST', '/api/rides/$bookingId/retry-dispatch');
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<ActivityBooking> expandRideSearchVehicles(
    String bookingId,
    List<VehicleTypeId> vehicleTypes,
  ) async {
    final res = await _request(
      'POST',
      '/api/rides/$bookingId/expand-vehicles',
      body: {'vehicleTypes': vehicleTypes.map((v) => v.name).toList()},
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  // ==================== PARCEL DELIVERY ====================
  Future<Map<String, dynamic>> fetchParcelConfig() async {
    return _request('GET', '/api/parcels/config');
  }

  Future<Map<String, dynamic>> estimateParcelDelivery({
    required double pickupLat,
    required double pickupLng,
    required double destLat,
    required double destLng,
    String? vehicleType,
    required int parcelCount,
    required double weightKg,
    String? promoCode,
  }) async {
    return _request(
      'POST',
      '/api/parcels/estimate',
      body: {
        'pickupLat': pickupLat,
        'pickupLng': pickupLng,
        'destLat': destLat,
        'destLng': destLng,
        'vehicleType': ?vehicleType,
        'parcelCount': parcelCount,
        'weightKg': weightKg,
        if (promoCode != null && promoCode.isNotEmpty) 'promoCode': promoCode,
      },
    );
  }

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
    return _request(
      'POST',
      '/api/parcels',
      body: {
        'vehicleType': vehicleType.name,
        'senderName': senderName,
        'senderPhone': senderPhone,
        'pickupAddress': pickupAddress,
        'pickupLat': pickupLat,
        'pickupLng': pickupLng,
        'recipientName': recipientName,
        'recipientPhone': recipientPhone,
        'destinationAddress': destinationAddress,
        'destLat': destLat,
        'destLng': destLng,
        'parcelCount': parcelCount,
        'weightKg': weightKg,
        'paymentMethod': paymentMethod,
        'deliveryType': deliveryType,
        'parcelDirection': parcelDirection,
        'payerSide': payerSide,
        'proofOfDeliveryRequired': proofOfDeliveryRequired,
        if (itemTypes != null && itemTypes.isNotEmpty) 'itemTypes': itemTypes,
        if (parcelNote != null && parcelNote.trim().isNotEmpty)
          'parcelNote': parcelNote.trim(),
        if (additionalDrops != null && additionalDrops.isNotEmpty)
          'additionalDrops': additionalDrops,
        if (promoCode != null && promoCode.isNotEmpty) 'promoCode': promoCode,
        if (idempotencyKey != null && idempotencyKey.isNotEmpty)
          'idempotencyKey': idempotencyKey,
      },
    );
  }

  Future<Map<String, dynamic>> fetchParcelSecurityCodes(
    String bookingId,
  ) async {
    return _request('GET', '/api/parcels/$bookingId/security-codes');
  }

  Future<ActivityBooking> confirmParcelPickup(
    String bookingId, {
    required String pickupOtp,
    String? parcelCondition,
    double? lat,
    double? lng,
  }) async {
    final res = await _request(
      'POST',
      '/api/parcels/$bookingId/pickup-confirm',
      body: {
        'pickupOtp': pickupOtp,
        if (parcelCondition != null && parcelCondition.isNotEmpty)
          'parcelCondition': parcelCondition,
        'lat': ?lat,
        'lng': ?lng,
      },
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<ActivityBooking> markParcelArrivedDestination(String bookingId) async {
    final res = await _request(
      'POST',
      '/api/parcels/$bookingId/arrived-destination',
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<ActivityBooking> completeParcelDelivery(
    String bookingId, {
    required String deliveryOtp,
    String? recipientVerifiedName,
    String? paymentMethod,
    double? lat,
    double? lng,
  }) async {
    final res = await _request(
      'POST',
      '/api/parcels/$bookingId/deliver-confirm',
      body: {
        'deliveryOtp': deliveryOtp,
        if (recipientVerifiedName != null && recipientVerifiedName.isNotEmpty)
          'recipientVerifiedName': recipientVerifiedName,
        'paymentMethod': ?paymentMethod,
        'lat': ?lat,
        'lng': ?lng,
      },
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<ActivityBooking> markParcelDeliveryFailed(
    String bookingId, {
    required String reason,
    bool initiateReturn = false,
  }) async {
    final res = await _request(
      'POST',
      '/api/parcels/$bookingId/delivery-failed',
      body: {'reason': reason, 'initiateReturn': initiateReturn},
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<ActivityBooking> completeParcelReturn(
    String bookingId, {
    String? notes,
  }) async {
    final res = await _request(
      'POST',
      '/api/parcels/$bookingId/return-complete',
      body: {'notes': ?notes},
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<List<ActivityBooking>> fetchBookings({String? status}) async {
    final path = status != null
        ? '/api/bookings?status=$status'
        : '/api/bookings';
    final res = await _request('GET', path);
    return (res['bookings'] as List<dynamic>? ?? [])
        .map((e) => ActivityBooking.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<ActivityBooking> cancelBooking(
    String bookingId, {
    String? reason,
  }) async {
    final res = await _request(
      'POST',
      '/api/bookings/$bookingId/cancel',
      body: {'reason': ?reason},
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  /// Generates a public, live shareable tracking web link for Ride Booking & Parcel Delivery.
  Future<Map<String, dynamic>> createBookingShareLink(String bookingId) async {
    return _request('POST', '/api/bookings/$bookingId/share-link');
  }

  Future<ActivityBooking> rateBooking(
    String bookingId,
    int rating, {
    String? review,
    int? restaurantRating,
  }) async {
    final res = await _request(
      'POST',
      '/api/bookings/$bookingId/rate',
      body: {
        'rating': rating,
        if (review != null && review.isNotEmpty) 'review': review,
        'restaurantRating': ?restaurantRating,
      },
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  // ==================== DRIVER MODE ====================
  Future<DriverProfileInfo> registerDriver({
    required VehicleTypeId vehicleType,
    required String vehicleName,
    required String plateNumber,
    String licenseNumber = '',
  }) async {
    final res = await _request(
      'POST',
      '/api/driver/register',
      body: {
        'vehicleType': vehicleType.name,
        'vehicleName': vehicleName,
        'plateNumber': plateNumber,
        'licenseNumber': licenseNumber,
      },
    );
    return DriverProfileInfo.fromJson(res['driver'] as Map<String, dynamic>);
  }

  Future<void> setDriverAvailability({
    required bool isOnline,
    double? lat,
    double? lng,
    double? accuracyM,
  }) async {
    await _request(
      'PATCH',
      '/api/driver/availability',
      body: {
        'isOnline': isOnline,
        'lat': ?lat,
        'lng': ?lng,
        'accuracyM': ?accuracyM,
      },
    );
  }

  Future<void> sendDriverLocation({
    required double lat,
    required double lng,
    double heading = 0,
    double speedKmh = 0,
    double accuracyM = 10,
    String? bookingId,
  }) async {
    await _request(
      'POST',
      '/api/driver/location',
      body: {
        'lat': lat,
        'lng': lng,
        'heading': heading,
        'speedKmh': speedKmh,
        'accuracyM': accuracyM,
        'bookingId': ?bookingId,
      },
    );
  }

  Future<Map<String, dynamic>> fetchDriverRequests({double? lat, double? lng}) {
    final qs = (lat != null && lng != null) ? '?lat=$lat&lng=$lng' : '';
    return _request('GET', '/api/driver/requests$qs');
  }

  Future<ActivityBooking> acceptRide(String bookingId) async {
    final res = await _request('POST', '/api/driver/rides/$bookingId/accept');
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<void> rejectRide(String bookingId) async {
    await _request('POST', '/api/driver/rides/$bookingId/reject');
  }

  Future<ActivityBooking> arriveRide(String bookingId) async {
    final res = await _request('POST', '/api/driver/rides/$bookingId/arrive');
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<ActivityBooking> startRide(String bookingId) async {
    final res = await _request('POST', '/api/driver/rides/$bookingId/start');
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<ActivityBooking> completeOutboundRide(String bookingId) async {
    final res = await _request(
      'POST',
      '/api/driver/rides/$bookingId/complete-outbound',
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<ActivityBooking> startReturnWaitTimer(String bookingId) async {
    final res = await _request(
      'POST',
      '/api/driver/rides/$bookingId/start-wait',
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<ActivityBooking> startReturnRide(String bookingId) async {
    final res = await _request(
      'POST',
      '/api/driver/rides/$bookingId/start-return',
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> fetchDriverWallet() {
    return _request('GET', '/api/driver/wallet');
  }

  Future<Map<String, dynamic>> withdrawDriverPayout({
    required int amountLKR,
    String? bankDetails,
  }) {
    return _request(
      'POST',
      '/api/driver/wallet/withdraw',
      body: {
        'amountLKR': amountLKR,
        if (bankDetails != null && bankDetails.trim().isNotEmpty)
          'bankDetails': bankDetails.trim(),
      },
    );
  }

  Future<Map<String, dynamic>> fetchDriverDrivingTime() {
    return _request('GET', '/api/driver/driving-time');
  }

  Future<Map<String, dynamic>> fetchDriverDemandHeatmap({
    double? lat,
    double? lng,
  }) {
    final qs = (lat != null && lng != null) ? '?lat=$lat&lng=$lng' : '';
    return _request('GET', '/api/driver/demand-heatmap$qs');
  }

  Future<Map<String, dynamic>> fetchDriverOpportunities({
    bool savedOnly = false,
    bool promotionsOnly = false,
    String? dateKey,
  }) {
    final params = <String>[];
    if (savedOnly) params.add('savedOnly=true');
    if (promotionsOnly) params.add('promotionsOnly=true');
    if (dateKey != null && dateKey.isNotEmpty) {
      params.add('date=${Uri.encodeQueryComponent(dateKey)}');
    }
    final qs = params.isEmpty ? '' : '?${params.join('&')}';
    return _request('GET', '/api/driver/opportunities$qs');
  }

  Future<bool> toggleSaveDriverOpportunity(String opportunityKey) async {
    final res = await _request(
      'POST',
      '/api/driver/opportunities/${Uri.encodeComponent(opportunityKey)}/save',
    );
    return res['saved'] as bool? ?? false;
  }

  Future<void> updateDriverSafetySettings({
    required bool audioRecordingEnabled,
    String? emergencyContactPhone,
  }) async {
    await _request(
      'PATCH',
      '/api/driver/safety-settings',
      body: {
        'audioRecordingEnabled': audioRecordingEnabled,
        'emergencyContactPhone': ?emergencyContactPhone,
      },
    );
  }

  Future<void> markNotificationsRead({List<String>? ids}) async {
    await _request(
      'POST',
      '/api/me/notifications/read',
      body: {if (ids != null && ids.isNotEmpty) 'ids': ids},
    );
  }

  Future<Map<String, dynamic>> updateDriverPreferences({
    required bool acceptsRides,
    required bool acceptsParcels,
    required bool acceptsDeliveries,
  }) {
    return _request(
      'PATCH',
      '/api/driver/preferences',
      body: {
        'acceptsRides': acceptsRides,
        'acceptsParcels': acceptsParcels,
        'acceptsDeliveries': acceptsDeliveries,
      },
    );
  }

  Future<ActivityBooking> completeRide(
    String bookingId, {
    String? paymentMethod,
  }) async {
    final res = await _request(
      'POST',
      '/api/driver/rides/$bookingId/complete',
      body: {'paymentMethod': ?paymentMethod},
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  // ==================== GODUDE EATS ====================
  Future<Map<String, dynamic>> previewParcelReorder(
    String bookingId, {
    String? vehicleType,
    String? paymentMethod,
    String? promoCode,
  }) async {
    return _request(
      'POST',
      '/api/parcels/reorder-preview/$bookingId',
      body: {
        'vehicleType': ?vehicleType,
        'paymentMethod': ?paymentMethod,
        if (promoCode != null && promoCode.isNotEmpty) 'promoCode': promoCode,
      },
    );
  }

  Future<Map<String, dynamic>> previewFoodReorder(
    String bookingId, {
    double? deliveryLat,
    double? deliveryLng,
    String? deliveryAddress,
  }) async {
    return _request(
      'POST',
      '/api/foods/reorder-preview/$bookingId',
      body: {
        'deliveryLat': ?deliveryLat,
        'deliveryLng': ?deliveryLng,
        if (deliveryAddress != null && deliveryAddress.isNotEmpty)
          'deliveryAddress': deliveryAddress,
      },
    );
  }

  Future<List<FoodItem>> fetchFoodItems({String? restaurantId}) async {
    final qs = (restaurantId != null && restaurantId.isNotEmpty)
        ? '?restaurantId=$restaurantId'
        : '';
    final res = await _request('GET', '/api/foods/items$qs', auth: false);
    return (res['foodItems'] as List<dynamic>? ?? [])
        .map((e) => FoodItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<List<Restaurant>> fetchDiscoverableRestaurants({
    double? lat,
    double? lng,
    String? sortBy,
    bool includeClosed = false,
  }) async {
    final params = <String>[];
    if (lat != null && lng != null) {
      params.add('lat=$lat');
      params.add('lng=$lng');
    }
    if (sortBy != null && sortBy.isNotEmpty) {
      params.add('sortBy=$sortBy');
    }
    if (includeClosed) {
      params.add('includeClosed=true');
    }
    final qs = params.isEmpty ? '' : '?${params.join('&')}';
    final res = await _request('GET', '/api/foods/restaurants$qs');
    return (res['restaurants'] as List<dynamic>? ?? [])
        .map((e) => Restaurant.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<Map<String, dynamic>> estimateFoodOrder({
    required String restaurantId,
    String fulfillmentType = 'delivery',
    double? deliveryLat,
    double? deliveryLng,
    String? promoCode,
    required List<CartItem> cartItems,
  }) async {
    return _request(
      'POST',
      '/api/foods/estimate',
      body: {
        'restaurantId': restaurantId,
        'fulfillmentType': fulfillmentType,
        'deliveryLat': ?deliveryLat,
        'deliveryLng': ?deliveryLng,
        if (promoCode != null && promoCode.isNotEmpty) 'promoCode': promoCode,
        'items': cartItems
            .map(
              (c) => {
                'foodItemId': c.foodItem.id,
                'quantity': c.quantity,
                'portion': c.portion,
                'spiceLevel': c.spiceLevel,
                'addonIds': c.selectedAddons.map((a) => a.id).toList(),
                'specialInstructions': c.specialInstructions,
              },
            )
            .toList(),
      },
    );
  }

  Future<ActivityBooking> placeFoodOrder({
    required String restaurantId,
    String fulfillmentType = 'delivery',
    required String deliveryAddress,
    double? deliveryLat,
    double? deliveryLng,
    String? deliveryOption,
    String? driverInstructions,
    String? alternativeContact,
    String? treatForFriendName,
    String? treatForFriendPhone,
    required String paymentMethod,
    String? promoCode,
    String? idempotencyKey,
    required List<CartItem> cartItems,
  }) async {
    final res = await _request(
      'POST',
      '/api/foods/orders',
      body: {
        'restaurantId': restaurantId,
        'fulfillmentType': fulfillmentType,
        'deliveryAddress': deliveryAddress,
        'deliveryLat': ?deliveryLat,
        'deliveryLng': ?deliveryLng,
        if (deliveryOption != null && deliveryOption.isNotEmpty)
          'deliveryOption': deliveryOption,
        if (driverInstructions != null && driverInstructions.isNotEmpty)
          'driverInstructions': driverInstructions,
        if (alternativeContact != null && alternativeContact.isNotEmpty)
          'alternativeContact': alternativeContact,
        if (treatForFriendName != null && treatForFriendName.isNotEmpty)
          'treatForFriendName': treatForFriendName,
        if (treatForFriendPhone != null && treatForFriendPhone.isNotEmpty)
          'treatForFriendPhone': treatForFriendPhone,
        'paymentMethod': paymentMethod,
        if (promoCode != null && promoCode.isNotEmpty) 'promoCode': promoCode,
        if (idempotencyKey != null && idempotencyKey.isNotEmpty)
          'idempotencyKey': idempotencyKey,
        'items': cartItems
            .map(
              (c) => {
                'foodItemId': c.foodItem.id,
                'quantity': c.quantity,
                'portion': c.portion,
                'spiceLevel': c.spiceLevel,
                'addonIds': c.selectedAddons.map((a) => a.id).toList(),
                'specialInstructions': c.specialInstructions,
              },
            )
            .toList(),
      },
    );
    return ActivityBooking.fromJson(res['booking'] as Map<String, dynamic>);
  }

  // ==================== SAVINGS & OFFERS ====================
  Future<SavingsSummaryResponse> fetchSavingsSummary() async {
    final res = await _request('GET', '/api/savings/summary');
    return SavingsSummaryResponse.fromJson(res);
  }

  Future<Map<String, dynamic>> withdrawSavings({
    required int amountLKR,
    required String bankAccountId,
  }) {
    return _request(
      'POST',
      '/api/savings/withdraw',
      body: {'amountLKR': amountLKR, 'bankAccountId': bankAccountId},
    );
  }

  Future<Map<String, dynamic>> donateToCharity({
    required int amountLKR,
    required String charityId,
  }) {
    return _request(
      'POST',
      '/api/savings/donate',
      body: {'amountLKR': amountLKR, 'charityId': charityId},
    );
  }

  Future<PromotionalOffer> publishOffer({
    required String title,
    required String businessName,
    required String category,
    required String city,
    required String discountLabel,
    required String promoCode,
    required String description,
  }) async {
    final res = await _request(
      'POST',
      '/api/offers',
      body: {
        'title': title,
        'businessName': businessName,
        'category': category,
        'city': city,
        'discountLabel': discountLabel,
        'promoCode': promoCode,
        'description': description,
      },
    );
    return PromotionalOffer.fromJson(res['offer'] as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> validateOfferCode({
    required String promoCode,
    required double subtotalLKR,
    double? lat,
    double? lng,
  }) {
    return _request(
      'POST',
      '/api/offers/validate',
      body: {
        'promoCode': promoCode.trim().toUpperCase(),
        'subtotalLKR': subtotalLKR,
        'lat': ?lat,
        'lng': ?lng,
      },
    );
  }

  // ==================== RESTAURANT / MERCHANT PARTNER ====================
  Future<Map<String, dynamic>> fetchMerchantRestaurant() {
    return _request('GET', '/api/merchant/restaurant');
  }

  Future<Restaurant> registerOrClaimRestaurant({
    String? claimRestaurantId,
    String? name,
    String? tagline,
    String? city,
    String? address,
    double? lat,
    double? lng,
    int? deliveryTimeMins,
    int? prepTimeMins,
    int? deliveryFeeLKR,
    double? deliveryRadiusKm,
    int? minOrderLKR,
    String? contactPhone,
  }) async {
    final res = await _request(
      'POST',
      '/api/merchant/restaurant',
      body: {
        'claimRestaurantId': ?claimRestaurantId,
        'name': ?name,
        'tagline': ?tagline,
        'city': ?city,
        'address': ?address,
        'lat': ?lat,
        'lng': ?lng,
        'deliveryTimeMins': ?deliveryTimeMins,
        'prepTimeMins': ?prepTimeMins,
        'deliveryFeeLKR': ?deliveryFeeLKR,
        'deliveryRadiusKm': ?deliveryRadiusKm,
        'minOrderLKR': ?minOrderLKR,
        'contactPhone': ?contactPhone,
      },
    );
    return Restaurant.fromJson(res['restaurant'] as Map<String, dynamic>);
  }

  Future<Restaurant> updateMerchantRestaurant({
    bool? isOpen,
    String? storeStatus,
    int? deliveryTimeMins,
    int? prepTimeMins,
    int? deliveryFeeLKR,
    double? deliveryRadiusKm,
    int? minOrderLKR,
    String? contactPhone,
    double? lat,
    double? lng,
    String? address,
    String? city,
    String? featuredPromo,
  }) async {
    final res = await _request(
      'PATCH',
      '/api/merchant/restaurant',
      body: {
        'isOpen': ?isOpen,
        'storeStatus': ?storeStatus,
        'deliveryTimeMins': ?deliveryTimeMins,
        'prepTimeMins': ?prepTimeMins,
        'deliveryFeeLKR': ?deliveryFeeLKR,
        'deliveryRadiusKm': ?deliveryRadiusKm,
        'minOrderLKR': ?minOrderLKR,
        'contactPhone': ?contactPhone,
        'lat': ?lat,
        'lng': ?lng,
        'address': ?address,
        'city': ?city,
        'featuredPromo': ?featuredPromo,
      },
    );
    return Restaurant.fromJson(res['restaurant'] as Map<String, dynamic>);
  }

  Future<List<Map<String, dynamic>>> fetchMerchantMenu() async {
    final res = await _request('GET', '/api/merchant/menu');
    return (res['items'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<Map<String, dynamic>> createMerchantMenuItem({
    required String name,
    required String category,
    required String description,
    required int priceLKR,
    int? promoPriceLKR,
    int largePriceDeltaLKR = 350,
    int prepTimeMins = 15,
    bool isSpicy = false,
  }) async {
    final res = await _request(
      'POST',
      '/api/merchant/menu',
      body: {
        'name': name,
        'category': category,
        'description': description,
        'priceLKR': priceLKR,
        if (promoPriceLKR != null && promoPriceLKR > 0)
          'promoPriceLKR': promoPriceLKR,
        'largePriceDeltaLKR': largePriceDeltaLKR,
        'prepTimeMins': prepTimeMins,
        'isSpicy': isSpicy,
      },
    );
    return Map<String, dynamic>.from(res['item'] as Map);
  }

  Future<Map<String, dynamic>> updateMerchantMenuItem(
    String itemId, {
    String? name,
    String? category,
    String? description,
    int? priceLKR,
    int? promoPriceLKR,
    bool clearPromoPrice = false,
    int? largePriceDeltaLKR,
    int? prepTimeMins,
    bool? isSpicy,
    bool? isAvailable,
  }) async {
    final res = await _request(
      'PATCH',
      '/api/merchant/menu/$itemId',
      body: {
        'name': ?name,
        'category': ?category,
        'description': ?description,
        'priceLKR': ?priceLKR,
        if (clearPromoPrice)
          'promoPriceLKR': null
        else
          'promoPriceLKR': ?promoPriceLKR,
        'largePriceDeltaLKR': ?largePriceDeltaLKR,
        'prepTimeMins': ?prepTimeMins,
        'isSpicy': ?isSpicy,
        'isAvailable': ?isAvailable,
      },
    );
    return Map<String, dynamic>.from(res['item'] as Map);
  }

  Future<void> deleteMerchantMenuItem(String itemId) async {
    await _request('DELETE', '/api/merchant/menu/$itemId');
  }

  Future<Map<String, dynamic>> addMerchantAddon({
    required String itemId,
    required String label,
    required int priceLKR,
    String groupName = 'Extras',
  }) async {
    final res = await _request(
      'POST',
      '/api/merchant/menu/$itemId/addons',
      body: {'label': label, 'priceLKR': priceLKR, 'groupName': groupName},
    );
    return Map<String, dynamic>.from(res['addon'] as Map);
  }

  Future<void> toggleMenuItemAvailability(
    String itemId,
    bool isAvailable,
  ) async {
    await _request(
      'PATCH',
      '/api/merchant/menu/$itemId/availability',
      body: {'isAvailable': isAvailable},
    );
  }

  Future<List<ActivityBooking>> fetchMerchantOrders({String? status}) async {
    final path = status != null && status.isNotEmpty
        ? '/api/merchant/orders?status=${Uri.encodeQueryComponent(status)}'
        : '/api/merchant/orders';
    final res = await _request('GET', path);
    return (res['orders'] as List<dynamic>? ?? [])
        .map((e) => ActivityBooking.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Map<String, dynamic>> fetchMerchantEarnings() async {
    return await _request('GET', '/api/merchant/earnings');
  }

  Future<ActivityBooking> updateMerchantOrderStatus(
    String bookingId,
    String status, {
    int? estimatedPrepTimeMins,
    String? rejectionReason,
  }) async {
    final res = await _request(
      'POST',
      '/api/merchant/orders/$bookingId/status',
      body: {
        'status': status,
        'estimatedPrepTimeMins': ?estimatedPrepTimeMins,
        if (rejectionReason != null && rejectionReason.isNotEmpty)
          'rejectionReason': rejectionReason,
      },
    );
    return ActivityBooking.fromJson(res['order'] as Map<String, dynamic>);
  }

  Future<List<Map<String, dynamic>>> fetchNotifications() async {
    final res = await _request('GET', '/api/me/notifications');
    return (res['notifications'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  // ==================== LOCATION SEARCH & REVERSE GEOCODE ====================
  Future<List<SriLankaLocation>> searchLocations(String query) async {
    final res = await _request(
      'GET',
      '/api/locations/search?q=${Uri.encodeQueryComponent(query)}',
    );
    return (res['locations'] as List<dynamic>? ?? [])
        .map(
          (e) => SriLankaLocation.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList();
  }

  Future<SriLankaLocation> reverseGeocode(double lat, double lng) async {
    final res = await _request(
      'GET',
      '/api/locations/reverse?lat=$lat&lng=$lng',
    );
    return SriLankaLocation.fromJson(
      Map<String, dynamic>.from(res['location'] as Map),
    );
  }

  // ==================== ADMIN & OPERATIONS ====================
  Future<Map<String, dynamic>> fetchAdminOverview() {
    return _request('GET', '/api/admin/overview');
  }
}
