enum MainTab { home, activity, offers, profile }

enum ActiveServiceView { none, foods, pickdrop, savings, driver }

enum VehicleTypeId { bike, tuktuk, car }

VehicleTypeId parseVehicleTypeId(String raw) {
  final normalized = raw.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
  switch (normalized) {
    case 'tuktuk':
    case 'tuk_tuk':
    case 'tuk':
    case 'three_wheeler':
    case 'threewheeler':
    case 'auto':
    case 'auto_rickshaw':
    case 'rickshaw':
      return VehicleTypeId.tuktuk;
    case 'car':
    case 'sedan':
    case 'ac_car':
    case 'ac_sedan':
    case 'mini':
    case 'cab':
      return VehicleTypeId.car;
    case 'bike':
    case 'motorbike':
    case 'motorcycle':
    case 'scooter':
    case 'two_wheeler':
    case '2w':
    case 'bicycle':
    default:
      return VehicleTypeId.bike;
  }
}

class LatLngCoord {
  final double lat;
  final double lng;

  const LatLngCoord({required this.lat, required this.lng});

  Map<String, dynamic> toJson() => {'lat': lat, 'lng': lng};

  factory LatLngCoord.fromJson(Map<String, dynamic> json) => LatLngCoord(
        lat: (json['lat'] as num).toDouble(),
        lng: (json['lng'] as num).toDouble(),
      );
}

class NearbyDriver {
  final String driverId;
  final String name;
  final String phone;
  final VehicleTypeId vehicleType;
  final String vehicleName;
  final String plateNumber;
  final double rating;
  final double lat;
  final double lng;
  final double heading;
  final double distanceKm;
  final int etaMins;

  const NearbyDriver({
    required this.driverId,
    required this.name,
    required this.phone,
    required this.vehicleType,
    required this.vehicleName,
    required this.plateNumber,
    required this.rating,
    required this.lat,
    required this.lng,
    required this.heading,
    required this.distanceKm,
    required this.etaMins,
  });

  factory NearbyDriver.fromJson(Map<String, dynamic> json) => NearbyDriver(
        driverId: json['driverId'] as String,
        name: json['name'] as String,
        phone: json['phone'] as String? ?? '',
        vehicleType: parseVehicleTypeId(json['vehicleType'] as String? ?? 'bike'),
        vehicleName: json['vehicleName'] as String? ?? '',
        plateNumber: json['plateNumber'] as String? ?? '',
        rating: (json['rating'] as num?)?.toDouble() ?? 4.9,
        lat: (json['lat'] as num).toDouble(),
        lng: (json['lng'] as num).toDouble(),
        heading: (json['heading'] as num?)?.toDouble() ?? 0,
        distanceKm: (json['distanceKm'] as num?)?.toDouble() ?? 0,
        etaMins: (json['etaMins'] as num?)?.toInt() ?? 4,
      );
}

class DriverProfileInfo {
  final String id;
  final VehicleTypeId vehicleType;
  final String vehicleName;
  final String plateNumber;
  final String licenseNumber;
  bool isOnline;
  bool isAvailable;
  final String driverState;
  final String? activeBookingId;
  final String? activeServiceType;
  final bool isVerified;
  final bool vehicleApproved;
  final String? operatingCity;
  final int walletBalanceLKR;
  final int pendingSavingsDebtLKR;
  final bool acceptsRides;
  final bool acceptsParcels;
  final bool acceptsDeliveries;
  final double rating;
  final int totalTrips;

  int get netWalletBalanceLKR => walletBalanceLKR - pendingSavingsDebtLKR;
  bool get isApprovedForWork => isVerified && vehicleApproved;

  DriverProfileInfo({
    required this.id,
    required this.vehicleType,
    required this.vehicleName,
    required this.plateNumber,
    this.licenseNumber = '',
    required this.isOnline,
    required this.isAvailable,
    this.driverState = 'OFFLINE',
    this.activeBookingId,
    this.activeServiceType,
    this.isVerified = false,
    this.vehicleApproved = false,
    this.operatingCity,
    this.walletBalanceLKR = 0,
    this.pendingSavingsDebtLKR = 0,
    this.acceptsRides = true,
    this.acceptsParcels = true,
    this.acceptsDeliveries = true,
    required this.rating,
    required this.totalTrips,
  });

  DriverProfileInfo copyWith({
    bool? isOnline,
    bool? isAvailable,
    String? driverState,
    bool? isVerified,
    bool? vehicleApproved,
    String? operatingCity,
    int? walletBalanceLKR,
    int? pendingSavingsDebtLKR,
    bool? acceptsRides,
    bool? acceptsParcels,
    bool? acceptsDeliveries,
  }) =>
      DriverProfileInfo(
        id: id,
        vehicleType: vehicleType,
        vehicleName: vehicleName,
        plateNumber: plateNumber,
        licenseNumber: licenseNumber,
        isOnline: isOnline ?? this.isOnline,
        isAvailable: isAvailable ?? this.isAvailable,
        driverState: driverState ?? this.driverState,
        activeBookingId: activeBookingId,
        activeServiceType: activeServiceType,
        isVerified: isVerified ?? this.isVerified,
        vehicleApproved: vehicleApproved ?? this.vehicleApproved,
        operatingCity: operatingCity ?? this.operatingCity,
        walletBalanceLKR: walletBalanceLKR ?? this.walletBalanceLKR,
        pendingSavingsDebtLKR:
            pendingSavingsDebtLKR ?? this.pendingSavingsDebtLKR,
        acceptsRides: acceptsRides ?? this.acceptsRides,
        acceptsParcels: acceptsParcels ?? this.acceptsParcels,
        acceptsDeliveries: acceptsDeliveries ?? this.acceptsDeliveries,
        rating: rating,
        totalTrips: totalTrips,
      );

  factory DriverProfileInfo.fromJson(Map<String, dynamic> json) =>
      DriverProfileInfo(
        id: json['id'] as String,
        vehicleType: parseVehicleTypeId(json['vehicleType'] as String? ?? 'tuktuk'),
        vehicleName: json['vehicleName'] as String,
        plateNumber: json['plateNumber'] as String,
        licenseNumber: json['licenseNumber'] as String? ?? '',
        isOnline: json['isOnline'] as bool? ?? false,
        isAvailable: json['isAvailable'] as bool? ?? true,
        driverState: json['driverState'] as String? ?? 'OFFLINE',
        activeBookingId: json['activeBookingId'] as String?,
        activeServiceType: json['activeServiceType'] as String?,
        isVerified: json['isVerified'] as bool? ?? (json['vehicleApproved'] as bool? ?? false),
        vehicleApproved: json['vehicleApproved'] as bool? ?? false,
        operatingCity: json['operatingCity'] as String?,
        walletBalanceLKR: (json['walletBalanceLKR'] as num?)?.toInt() ?? 0,
        pendingSavingsDebtLKR: (json['pendingSavingsDebtLKR'] as num?)?.toInt() ?? 0,
        acceptsRides: json['acceptsRides'] as bool? ?? true,
        acceptsParcels: json['acceptsParcels'] as bool? ?? true,
        acceptsDeliveries: json['acceptsDeliveries'] as bool? ?? true,
        rating: (json['rating'] as num?)?.toDouble() ?? 4.9,
        totalTrips: (json['totalTrips'] as num?)?.toInt() ?? 0,
      );
}

class SriLankaLocation {
  final String id;
  final String name;
  final String area;
  final String city;
  final String address;
  final double lat;
  final double lng;

  const SriLankaLocation({
    required this.id,
    required this.name,
    required this.area,
    required this.city,
    required this.address,
    required this.lat,
    required this.lng,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'area': area,
        'city': city,
        'address': address,
        'lat': lat,
        'lng': lng,
      };

  factory SriLankaLocation.fromJson(Map<String, dynamic> json) =>
      SriLankaLocation(
        id: json['id'] as String,
        name: json['name'] as String,
        area: json['area'] as String,
        city: json['city'] as String,
        address: json['address'] as String,
        lat: (json['lat'] as num).toDouble(),
        lng: (json['lng'] as num).toDouble(),
      );
}

class FoodCustomizationOption {
  final String id;
  final String label;
  final int priceLKR;

  const FoodCustomizationOption({
    required this.id,
    required this.label,
    required this.priceLKR,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'priceLKR': priceLKR,
      };

  factory FoodCustomizationOption.fromJson(Map<String, dynamic> json) =>
      FoodCustomizationOption(
        id: json['id'] as String,
        label: json['label'] as String,
        priceLKR: (json['priceLKR'] as num).toInt(),
      );
}

class FoodItem {
  final String id;
  final String restaurantId;
  final String name;
  final String category;
  final String description;
  final int priceLKR;
  final int? promoPriceLKR;
  final int largePriceDeltaLKR;
  final bool isPopular;
  final bool isSpicy;
  final bool isAvailable;
  final int prepTimeMins;
  final int calories;
  final String illustrationType;
  final String imageUrl;
  final int minAddons;
  final int maxAddons;
  final List<FoodCustomizationOption> availableAddons;

  int get effectivePriceLKR =>
      (promoPriceLKR != null && promoPriceLKR! > 0 && promoPriceLKR! < priceLKR)
          ? promoPriceLKR!
          : priceLKR;

  const FoodItem({
    required this.id,
    required this.restaurantId,
    required this.name,
    required this.category,
    required this.description,
    required this.priceLKR,
    this.promoPriceLKR,
    required this.largePriceDeltaLKR,
    this.isPopular = false,
    this.isSpicy = false,
    this.isAvailable = true,
    required this.prepTimeMins,
    required this.calories,
    required this.illustrationType,
    this.imageUrl = '',
    this.minAddons = 0,
    this.maxAddons = 10,
    required this.availableAddons,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'restaurantId': restaurantId,
        'name': name,
        'category': category,
        'description': description,
        'priceLKR': priceLKR,
        'promoPriceLKR': promoPriceLKR,
        'largePriceDeltaLKR': largePriceDeltaLKR,
        'isPopular': isPopular,
        'isSpicy': isSpicy,
        'isAvailable': isAvailable,
        'prepTimeMins': prepTimeMins,
        'calories': calories,
        'illustrationType': illustrationType,
        'imageUrl': imageUrl,
        'minAddons': minAddons,
        'maxAddons': maxAddons,
        'availableAddons': availableAddons.map((a) => a.toJson()).toList(),
      };

  factory FoodItem.fromJson(Map<String, dynamic> json) => FoodItem(
        id: json['id'] as String,
        restaurantId: json['restaurantId'] as String,
        name: json['name'] as String,
        category: json['category'] as String,
        description: json['description'] as String,
        priceLKR: (json['priceLKR'] as num).toInt(),
        promoPriceLKR: (json['promoPriceLKR'] as num?)?.toInt(),
        largePriceDeltaLKR: (json['largePriceDeltaLKR'] as num).toInt(),
        isPopular: json['isPopular'] as bool? ?? false,
        isSpicy: json['isSpicy'] as bool? ?? false,
        isAvailable: json['isAvailable'] as bool? ?? true,
        prepTimeMins: (json['prepTimeMins'] as num).toInt(),
        calories: (json['calories'] as num).toInt(),
        illustrationType: json['illustrationType'] as String,
        imageUrl: json['imageUrl'] as String? ?? '',
        minAddons: (json['minAddons'] as num?)?.toInt() ?? 0,
        maxAddons: (json['maxAddons'] as num?)?.toInt() ?? 10,
        availableAddons: (json['availableAddons'] as List<dynamic>? ?? [])
            .map((e) =>
                FoodCustomizationOption.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class Restaurant {
  final String id;
  final String name;
  final String tagline;
  final String city;
  final String address;
  final double? lat;
  final double? lng;
  final double rating;
  final int reviewCount;
  final int deliveryTimeMins;
  final int deliveryFeeLKR;
  final double distanceKm;
  final bool isOpen;
  final String storeStatus;
  final String effectiveStatus;
  final String? statusReason;
  final String approvalStatus;
  final double deliveryRadiusKm;
  final int minOrderLKR;
  final int prepTimeMins;
  final String contactPhone;
  final String? rejectionReason;
  final String? featuredPromo;
  final List<String> cuisineTags;
  final String bannerColor;
  final String illustrationType;
  final String logoUrl;
  final String coverUrl;

  const Restaurant({
    required this.id,
    required this.name,
    required this.tagline,
    required this.city,
    required this.address,
    this.lat,
    this.lng,
    required this.rating,
    required this.reviewCount,
    required this.deliveryTimeMins,
    required this.deliveryFeeLKR,
    required this.distanceKm,
    required this.isOpen,
    this.storeStatus = 'OPEN',
    this.effectiveStatus = 'OPEN',
    this.statusReason,
    this.approvalStatus = 'approved',
    this.deliveryRadiusKm = 10.0,
    this.minOrderLKR = 0,
    this.prepTimeMins = 25,
    this.contactPhone = '',
    this.rejectionReason,
    this.featuredPromo,
    required this.cuisineTags,
    required this.bannerColor,
    required this.illustrationType,
    this.logoUrl = '',
    this.coverUrl = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'tagline': tagline,
        'city': city,
        'address': address,
        'lat': lat,
        'lng': lng,
        'rating': rating,
        'reviewCount': reviewCount,
        'deliveryTimeMins': deliveryTimeMins,
        'deliveryFeeLKR': deliveryFeeLKR,
        'distanceKm': distanceKm,
        'isOpen': isOpen,
        'storeStatus': storeStatus,
        'effectiveStatus': effectiveStatus,
        'statusReason': statusReason,
        'approvalStatus': approvalStatus,
        'deliveryRadiusKm': deliveryRadiusKm,
        'minOrderLKR': minOrderLKR,
        'prepTimeMins': prepTimeMins,
        'contactPhone': contactPhone,
        'rejectionReason': rejectionReason,
        'featuredPromo': featuredPromo,
        'cuisineTags': cuisineTags,
        'bannerColor': bannerColor,
        'illustrationType': illustrationType,
        'logoUrl': logoUrl,
        'coverUrl': coverUrl,
      };

  factory Restaurant.fromJson(Map<String, dynamic> json) => Restaurant(
        id: json['id'] as String,
        name: json['name'] as String,
        tagline: json['tagline'] as String,
        city: json['city'] as String,
        address: json['address'] as String,
        lat: (json['lat'] as num?)?.toDouble(),
        lng: (json['lng'] as num?)?.toDouble(),
        rating: (json['rating'] as num).toDouble(),
        reviewCount: (json['reviewCount'] as num).toInt(),
        deliveryTimeMins: (json['deliveryTimeMins'] as num).toInt(),
        deliveryFeeLKR: (json['deliveryFeeLKR'] as num).toInt(),
        distanceKm: (json['distanceKm'] as num).toDouble(),
        isOpen: json['isOpen'] as bool? ?? true,
        storeStatus: json['storeStatus'] as String? ?? 'OPEN',
        effectiveStatus: json['effectiveStatus'] as String? ??
            ((json['isOpen'] as bool? ?? true) ? 'OPEN' : 'CLOSED'),
        statusReason: json['statusReason'] as String?,
        approvalStatus: json['approvalStatus'] as String? ?? 'approved',
        deliveryRadiusKm:
            (json['deliveryRadiusKm'] as num?)?.toDouble() ?? 10.0,
        minOrderLKR: (json['minOrderLKR'] as num?)?.toInt() ?? 0,
        prepTimeMins: (json['prepTimeMins'] as num?)?.toInt() ?? 25,
        contactPhone: json['contactPhone'] as String? ?? '',
        rejectionReason: json['rejectionReason'] as String?,
        featuredPromo: json['featuredPromo'] as String?,
        cuisineTags: (json['cuisineTags'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList() ??
            [],
        bannerColor: json['bannerColor'] as String? ?? '#0f172a',
        illustrationType: json['illustrationType'] as String? ?? 'kottu',
        logoUrl: json['logoUrl'] as String? ?? '',
        coverUrl: json['coverUrl'] as String? ?? '',
      );
}

/// Picture for a restaurant: its own cover/logo from the database, otherwise
/// the photo of one of its menu items. Empty when nothing has an image.
String restaurantImageUrl(Restaurant r, Iterable<FoodItem> items) {
  if (r.coverUrl.isNotEmpty) return r.coverUrl;
  if (r.logoUrl.isNotEmpty) return r.logoUrl;
  for (final f in items) {
    if (f.restaurantId == r.id && f.imageUrl.isNotEmpty) return f.imageUrl;
  }
  return '';
}

/// A food category (name, search term and picture) managed in the database.
class FoodCategory {
  final String id;
  final String name;
  final String query;
  final String illustrationType;
  final String imageUrl;

  const FoodCategory({
    required this.id,
    required this.name,
    required this.query,
    this.illustrationType = 'kottu',
    this.imageUrl = '',
  });

  factory FoodCategory.fromJson(Map<String, dynamic> json) => FoodCategory(
        id: json['id'] as String,
        name: json['name'] as String,
        query: (json['query'] as String?)?.trim().isNotEmpty == true
            ? json['query'] as String
            : json['name'] as String,
        illustrationType: json['illustrationType'] as String? ?? 'kottu',
        imageUrl: json['imageUrl'] as String? ?? '',
      );
}

class CartItem {
  final String cartItemId;
  final FoodItem foodItem;
  final String restaurantId;
  final String restaurantName;
  int quantity;
  final String portion;
  final String spiceLevel;
  final List<FoodCustomizationOption> selectedAddons;
  final String specialInstructions;
  final int unitTotalLKR;

  CartItem({
    required this.cartItemId,
    required this.foodItem,
    required this.restaurantId,
    required this.restaurantName,
    required this.quantity,
    required this.portion,
    required this.spiceLevel,
    required this.selectedAddons,
    required this.specialInstructions,
    required this.unitTotalLKR,
  });

  Map<String, dynamic> toJson() => {
        'cartItemId': cartItemId,
        'foodItem': foodItem.toJson(),
        'restaurantId': restaurantId,
        'restaurantName': restaurantName,
        'quantity': quantity,
        'portion': portion,
        'spiceLevel': spiceLevel,
        'selectedAddons': selectedAddons.map((a) => a.toJson()).toList(),
        'specialInstructions': specialInstructions,
        'unitTotalLKR': unitTotalLKR,
      };

  factory CartItem.fromJson(Map<String, dynamic> json) => CartItem(
        cartItemId: json['cartItemId'] as String,
        foodItem: FoodItem.fromJson(json['foodItem'] as Map<String, dynamic>),
        restaurantId: json['restaurantId'] as String,
        restaurantName: json['restaurantName'] as String,
        quantity: (json['quantity'] as num).toInt(),
        portion: json['portion'] as String,
        spiceLevel: json['spiceLevel'] as String,
        selectedAddons: (json['selectedAddons'] as List<dynamic>? ?? [])
            .map((e) =>
                FoodCustomizationOption.fromJson(e as Map<String, dynamic>))
            .toList(),
        specialInstructions: json['specialInstructions'] as String? ?? '',
        unitTotalLKR: (json['unitTotalLKR'] as num).toInt(),
      );
}

class VehicleOption {
  final VehicleTypeId id;
  final String name;
  final String sinhalaTamilSub;
  final String description;
  final String capacity;
  final int baseFareLKR;
  final int perKmRateLKR;
  final int perMinWaitLKR;
  final int parcelHandlingFeeLKR;
  final int etaMins;
  final double surgeMultiplier;

  const VehicleOption({
    required this.id,
    required this.name,
    required this.sinhalaTamilSub,
    required this.description,
    required this.capacity,
    required this.baseFareLKR,
    required this.perKmRateLKR,
    required this.perMinWaitLKR,
    this.parcelHandlingFeeLKR = 80,
    required this.etaMins,
    this.surgeMultiplier = 1.0,
  });

  factory VehicleOption.fromJson(Map<String, dynamic> json) => VehicleOption(
        id: parseVehicleTypeId(json['id'] as String),
        name: json['name'] as String,
        sinhalaTamilSub: json['sinhalaTamilSub'] as String? ?? '',
        description: json['description'] as String? ?? '',
        capacity: json['capacity'] as String? ?? '',
        baseFareLKR: (json['baseFareLKR'] as num).toInt(),
        perKmRateLKR: (json['perKmRateLKR'] as num).toInt(),
        perMinWaitLKR: (json['perMinWaitLKR'] as num).toInt(),
        parcelHandlingFeeLKR:
            (json['parcelHandlingFeeLKR'] as num?)?.toInt() ?? 80,
        etaMins: (json['etaMins'] as num?)?.toInt() ?? 4,
        surgeMultiplier:
            (json['surgeMultiplier'] as num?)?.toDouble() ?? 1.0,
      );
}

class DriverOrRider {
  final String? id;
  final String name;
  final String phone;
  final String vehicleName;
  final String plateNumber;
  final double rating;
  final double? lat;
  final double? lng;
  final double heading;

  const DriverOrRider({
    this.id,
    required this.name,
    required this.phone,
    required this.vehicleName,
    required this.plateNumber,
    required this.rating,
    this.lat,
    this.lng,
    this.heading = 0,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'vehicleName': vehicleName,
        'plateNumber': plateNumber,
        'rating': rating,
        'lat': lat,
        'lng': lng,
        'heading': heading,
      };

  factory DriverOrRider.fromJson(Map<String, dynamic> json) => DriverOrRider(
        id: json['id'] as String?,
        name: json['name'] as String,
        phone: json['phone'] as String? ?? '',
        vehicleName: json['vehicleName'] as String,
        plateNumber: json['plateNumber'] as String,
        rating: (json['rating'] as num).toDouble(),
        lat: (json['lat'] as num?)?.toDouble(),
        lng: (json['lng'] as num?)?.toDouble(),
        heading: (json['heading'] as num?)?.toDouble() ?? 0,
      );
}

class ActivityBooking {
  final String id;
  final String serviceType;
  final String bookingMode;
  final String title;
  final String subtitle;
  final String createdAt;
  String status;
  final String paymentMethod;
  String paymentStatus;
  final String pickupAddress;
  final double? pickupLat;
  final double? pickupLng;
  final String destinationAddress;
  final double? destLat;
  final double? destLng;
  final String tripType;
  final String returnMode;
  String currentLeg;
  final int waitMinutes;
  final int waitSeconds;
  final int waitFeeLKR;
  final int perMinWaitLKR;
  final String? waitStartedAt;
  final String? waitEndedAt;
  final String? outboundCompletedAt;
  final String? returnStartedAt;
  final String? returnCompletedAt;
  final String? returnDispatchedAt;
  final String? returnPickupAddress;
  final double? returnPickupLat;
  final double? returnPickupLng;
  final String? returnDestinationAddress;
  final double? returnDestLat;
  final double? returnDestLng;
  final String? returnScheduledAt;
  final double outboundDistanceKm;
  final double returnDistanceKm;
  final int outboundFareLKR;
  final int returnFareLKR;
  final List<LatLngCoord> returnRoutePolyline;
  final String? vehicleType;
  final List<LatLngCoord> routePolyline;

  bool get isReturnTrip => tripType == 'return';
  int subtotalLKR;
  final int deliveryOrServiceFeeLKR;
  final int discountLKR;
  int totalPaidLKR;
  int savingsEarnedLKR;
  int etaMins;
  double distanceKm;
  double actualDistanceKm;
  int elapsedSeconds;
  DriverOrRider? driverOrRider;
  final List<String>? itemsSummary;
  final List<Map<String, dynamic>> foodLineItems;
  int progressStep;
  int? customerRating;
  int? restaurantRating;
  int serviceFeeLKR;
  int riderEarningsLKR;
  int platformCommissionLKR;
  int cancellationFeeLKR;
  int estimatedPrepMins;
  double? searchRadiusKm;
  String? noDriverReason;
  Map<String, dynamic>? parcelDetails;

  ActivityBooking({
    required this.id,
    required this.serviceType,
    this.bookingMode = 'p2p',
    required this.title,
    required this.subtitle,
    required this.createdAt,
    required this.status,
    required this.paymentMethod,
    required this.paymentStatus,
    required this.pickupAddress,
    this.pickupLat,
    this.pickupLng,
    required this.destinationAddress,
    this.destLat,
    this.destLng,
    this.tripType = 'one_way',
    this.returnMode = 'wait_and_return',
    this.currentLeg = 'outbound',
    this.waitMinutes = 0,
    this.waitSeconds = 0,
    this.waitFeeLKR = 0,
    this.perMinWaitLKR = 12,
    this.waitStartedAt,
    this.waitEndedAt,
    this.outboundCompletedAt,
    this.returnStartedAt,
    this.returnCompletedAt,
    this.returnDispatchedAt,
    this.returnPickupAddress,
    this.returnPickupLat,
    this.returnPickupLng,
    this.returnDestinationAddress,
    this.returnDestLat,
    this.returnDestLng,
    this.returnScheduledAt,
    this.outboundDistanceKm = 0,
    this.returnDistanceKm = 0,
    this.outboundFareLKR = 0,
    this.returnFareLKR = 0,
    this.returnRoutePolyline = const [],
    this.vehicleType,
    this.routePolyline = const [],
    required this.subtotalLKR,
    required this.deliveryOrServiceFeeLKR,
    required this.discountLKR,
    required this.totalPaidLKR,
    required this.savingsEarnedLKR,
    required this.etaMins,
    required this.distanceKm,
    this.actualDistanceKm = 0,
    this.elapsedSeconds = 0,
    this.driverOrRider,
    this.itemsSummary,
    this.foodLineItems = const [],
    required this.progressStep,
    this.customerRating,
    this.restaurantRating,
    this.serviceFeeLKR = 0,
    this.riderEarningsLKR = 0,
    this.platformCommissionLKR = 0,
    this.cancellationFeeLKR = 0,
    this.estimatedPrepMins = 20,
    this.searchRadiusKm,
    this.noDriverReason,
    this.parcelDetails,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'serviceType': serviceType,
        'bookingMode': bookingMode,
        'title': title,
        'subtitle': subtitle,
        'createdAt': createdAt,
        'status': status,
        'paymentMethod': paymentMethod,
        'paymentStatus': paymentStatus,
        'pickupAddress': pickupAddress,
        'pickupLat': pickupLat,
        'pickupLng': pickupLng,
        'destinationAddress': destinationAddress,
        'destLat': destLat,
        'destLng': destLng,
        'tripType': tripType,
        'returnMode': returnMode,
        'currentLeg': currentLeg,
        'waitMinutes': waitMinutes,
        'waitSeconds': waitSeconds,
        'waitFeeLKR': waitFeeLKR,
        'perMinWaitLKR': perMinWaitLKR,
        'waitStartedAt': waitStartedAt,
        'waitEndedAt': waitEndedAt,
        'outboundCompletedAt': outboundCompletedAt,
        'returnStartedAt': returnStartedAt,
        'returnCompletedAt': returnCompletedAt,
        'returnDispatchedAt': returnDispatchedAt,
        'returnPickupAddress': returnPickupAddress,
        'returnPickupLat': returnPickupLat,
        'returnPickupLng': returnPickupLng,
        'returnDestinationAddress': returnDestinationAddress,
        'returnDestLat': returnDestLat,
        'returnDestLng': returnDestLng,
        'returnScheduledAt': returnScheduledAt,
        'outboundDistanceKm': outboundDistanceKm,
        'returnDistanceKm': returnDistanceKm,
        'outboundFareLKR': outboundFareLKR,
        'returnFareLKR': returnFareLKR,
        'returnRoutePolyline':
            returnRoutePolyline.map((p) => p.toJson()).toList(),
        'vehicleType': vehicleType,
        'routePolyline': routePolyline.map((p) => p.toJson()).toList(),
        'subtotalLKR': subtotalLKR,
        'deliveryOrServiceFeeLKR': deliveryOrServiceFeeLKR,
        'discountLKR': discountLKR,
        'totalPaidLKR': totalPaidLKR,
        'savingsEarnedLKR': savingsEarnedLKR,
        'etaMins': etaMins,
        'distanceKm': distanceKm,
        'actualDistanceKm': actualDistanceKm,
        'elapsedSeconds': elapsedSeconds,
        'driverOrRider': driverOrRider?.toJson(),
        'itemsSummary': itemsSummary,
        'progressStep': progressStep,
        'customerRating': customerRating,
        'serviceFeeLKR': serviceFeeLKR,
        'riderEarningsLKR': riderEarningsLKR,
        'platformCommissionLKR': platformCommissionLKR,
        'cancellationFeeLKR': cancellationFeeLKR,
        'searchRadiusKm': searchRadiusKm,
        'noDriverReason': noDriverReason,
        'parcelDetails': parcelDetails,
      };

  factory ActivityBooking.fromJson(Map<String, dynamic> json) => ActivityBooking(
        id: json['id'] as String,
        serviceType: json['serviceType'] as String,
        bookingMode: json['bookingMode'] as String? ?? 'p2p',
        title: json['title'] as String,
        subtitle: json['subtitle'] as String,
        createdAt: json['createdAt'] as String,
        status: json['status'] as String,
        paymentMethod: json['paymentMethod'] as String,
        paymentStatus: json['paymentStatus'] as String,
        pickupAddress: json['pickupAddress'] as String,
        pickupLat: (json['pickupLat'] as num?)?.toDouble(),
        pickupLng: (json['pickupLng'] as num?)?.toDouble(),
        destinationAddress: json['destinationAddress'] as String,
        destLat: (json['destLat'] as num?)?.toDouble(),
        destLng: (json['destLng'] as num?)?.toDouble(),
        tripType: json['tripType'] as String? ?? 'one_way',
        returnMode: json['returnMode'] as String? ?? 'wait_and_return',
        currentLeg: json['currentLeg'] as String? ?? 'outbound',
        waitMinutes: (json['waitMinutes'] as num?)?.toInt() ?? 0,
        waitSeconds: (json['waitSeconds'] as num?)?.toInt() ?? 0,
        waitFeeLKR: (json['waitFeeLKR'] as num?)?.toInt() ?? 0,
        perMinWaitLKR: (json['perMinWaitLKR'] as num?)?.toInt() ?? 12,
        waitStartedAt: json['waitStartedAt'] as String?,
        waitEndedAt: json['waitEndedAt'] as String?,
        outboundCompletedAt: json['outboundCompletedAt'] as String?,
        returnStartedAt: json['returnStartedAt'] as String?,
        returnCompletedAt: json['returnCompletedAt'] as String?,
        returnDispatchedAt: json['returnDispatchedAt'] as String?,
        returnPickupAddress: json['returnPickupAddress'] as String?,
        returnPickupLat: (json['returnPickupLat'] as num?)?.toDouble(),
        returnPickupLng: (json['returnPickupLng'] as num?)?.toDouble(),
        returnDestinationAddress: json['returnDestinationAddress'] as String?,
        returnDestLat: (json['returnDestLat'] as num?)?.toDouble(),
        returnDestLng: (json['returnDestLng'] as num?)?.toDouble(),
        returnScheduledAt: json['returnScheduledAt'] as String?,
        outboundDistanceKm: (json['outboundDistanceKm'] as num?)?.toDouble() ??
            (json['distanceKm'] as num?)?.toDouble() ??
            0,
        returnDistanceKm: (json['returnDistanceKm'] as num?)?.toDouble() ?? 0,
        outboundFareLKR: (json['outboundFareLKR'] as num?)?.toInt() ??
            (json['totalPaidLKR'] as num?)?.toInt() ??
            0,
        returnFareLKR: (json['returnFareLKR'] as num?)?.toInt() ?? 0,
        returnRoutePolyline: (json['returnRoutePolyline'] as List<dynamic>? ??
                [])
            .map((e) => LatLngCoord.fromJson(e as Map<String, dynamic>))
            .toList(),
        vehicleType: json['vehicleType'] as String?,
        routePolyline: (json['routePolyline'] as List<dynamic>? ?? [])
            .map((e) => LatLngCoord.fromJson(e as Map<String, dynamic>))
            .toList(),
        subtotalLKR: (json['subtotalLKR'] as num).toInt(),
        deliveryOrServiceFeeLKR:
            (json['deliveryOrServiceFeeLKR'] as num?)?.toInt() ?? 0,
        discountLKR: (json['discountLKR'] as num?)?.toInt() ?? 0,
        totalPaidLKR: (json['totalPaidLKR'] as num).toInt(),
        savingsEarnedLKR: (json['savingsEarnedLKR'] as num).toInt(),
        etaMins: (json['etaMins'] as num?)?.toInt() ?? 0,
        distanceKm: (json['distanceKm'] as num?)?.toDouble() ?? 0,
        actualDistanceKm: (json['actualDistanceKm'] as num?)?.toDouble() ?? 0,
        elapsedSeconds: (json['elapsedSeconds'] as num?)?.toInt() ?? 0,
        driverOrRider: json['driverOrRider'] != null
            ? DriverOrRider.fromJson(
                json['driverOrRider'] as Map<String, dynamic>)
            : null,
        itemsSummary: (json['itemsSummary'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList(),
        foodLineItems: (json['foodLineItems'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList(),
        progressStep: (json['progressStep'] as num?)?.toInt() ?? 1,
        customerRating: (json['customerRating'] as num?)?.toInt(),
        restaurantRating: (json['restaurantRating'] as num?)?.toInt(),
        serviceFeeLKR: (json['serviceFeeLKR'] as num?)?.toInt() ?? 0,
        riderEarningsLKR: (json['riderEarningsLKR'] as num?)?.toInt() ?? 0,
        platformCommissionLKR:
            (json['platformCommissionLKR'] as num?)?.toInt() ?? 0,
        cancellationFeeLKR: (json['cancellationFeeLKR'] as num?)?.toInt() ?? 0,
        estimatedPrepMins: (json['estimatedPrepMins'] as num?)?.toInt() ?? 20,
        searchRadiusKm: (json['searchRadiusKm'] as num?)?.toDouble(),
        noDriverReason: json['noDriverReason'] as String?,
        parcelDetails: json['parcelDetails'] is Map
            ? Map<String, dynamic>.from(json['parcelDetails'] as Map)
            : null,
      );
}

class SavingsTransaction {
  final String id;
  final String type;
  final String title;
  final String referenceId;
  final String date;
  final int? eligibleBaseAmountLKR;
  final int amountLKR;
  final String status;
  final String? recipientDetails;

  const SavingsTransaction({
    required this.id,
    required this.type,
    required this.title,
    required this.referenceId,
    required this.date,
    this.eligibleBaseAmountLKR,
    required this.amountLKR,
    required this.status,
    this.recipientDetails,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'title': title,
        'referenceId': referenceId,
        'date': date,
        'eligibleBaseAmountLKR': eligibleBaseAmountLKR,
        'amountLKR': amountLKR,
        'status': status,
        'recipientDetails': recipientDetails,
      };

  factory SavingsTransaction.fromJson(Map<String, dynamic> json) =>
      SavingsTransaction(
        id: json['id'] as String,
        type: json['type'] as String,
        title: json['title'] as String,
        referenceId: json['referenceId'] as String,
        date: json['date'] as String,
        eligibleBaseAmountLKR:
            (json['eligibleBaseAmountLKR'] as num?)?.toInt(),
        amountLKR: (json['amountLKR'] as num).toInt(),
        status: json['status'] as String,
        recipientDetails: json['recipientDetails'] as String?,
      );
}

class CharityOrganization {
  final String id;
  final String name;
  final String category;
  final String registrationNo;
  final String summary;
  final String impactMetric;
  final int totalRaisedOnPlatformLKR;
  final bool verifiedBadge;

  const CharityOrganization({
    required this.id,
    required this.name,
    required this.category,
    required this.registrationNo,
    required this.summary,
    required this.impactMetric,
    required this.totalRaisedOnPlatformLKR,
    required this.verifiedBadge,
  });

  factory CharityOrganization.fromJson(Map<String, dynamic> json) =>
      CharityOrganization(
        id: json['id'] as String,
        name: json['name'] as String,
        category: json['category'] as String,
        registrationNo: json['registrationNo'] as String,
        summary: json['summary'] as String,
        impactMetric: json['impactMetric'] as String,
        totalRaisedOnPlatformLKR:
            (json['totalRaisedOnPlatformLKR'] as num).toInt(),
        verifiedBadge: json['verifiedBadge'] as bool? ?? true,
      );
}

class PromotionalOffer {
  final String id;
  final String title;
  final String businessName;
  final String category;
  final String city;
  final String discountLabel;
  final String promoCode;
  final String description;
  final int minSpendLKR;
  final int maxDiscountLKR;
  final String validUntil;
  final bool isSponsored;
  final String accentColor;
  final String approvalStatus;
  final int? maxRedemptions;
  final int redemptionCount;
  final double radiusKm;
  final double? lat;
  final double? lng;

  const PromotionalOffer({
    required this.id,
    required this.title,
    required this.businessName,
    required this.category,
    required this.city,
    required this.discountLabel,
    required this.promoCode,
    required this.description,
    required this.minSpendLKR,
    required this.maxDiscountLKR,
    required this.validUntil,
    this.isSponsored = false,
    required this.accentColor,
    this.approvalStatus = 'approved',
    this.maxRedemptions,
    this.redemptionCount = 0,
    this.radiusKm = 15.0,
    this.lat,
    this.lng,
  });

  int? get remainingRedemptions => maxRedemptions != null
      ? (maxRedemptions! - redemptionCount).clamp(0, maxRedemptions!)
      : null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'businessName': businessName,
        'category': category,
        'city': city,
        'discountLabel': discountLabel,
        'promoCode': promoCode,
        'description': description,
        'minSpendLKR': minSpendLKR,
        'maxDiscountLKR': maxDiscountLKR,
        'validUntil': validUntil,
        'isSponsored': isSponsored,
        'accentColor': accentColor,
        'approvalStatus': approvalStatus,
        'maxRedemptions': maxRedemptions,
        'redemptionCount': redemptionCount,
        'radiusKm': radiusKm,
        'lat': lat,
        'lng': lng,
      };

  factory PromotionalOffer.fromJson(Map<String, dynamic> json) =>
      PromotionalOffer(
        id: json['id'] as String,
        title: json['title'] as String,
        businessName: json['businessName'] as String,
        category: json['category'] as String,
        city: json['city'] as String,
        discountLabel: json['discountLabel'] as String,
        promoCode: json['promoCode'] as String,
        description: json['description'] as String,
        minSpendLKR: (json['minSpendLKR'] as num).toInt(),
        maxDiscountLKR: (json['maxDiscountLKR'] as num).toInt(),
        validUntil: json['validUntil'] as String,
        isSponsored: json['isSponsored'] as bool? ?? false,
        accentColor: json['accentColor'] as String,
        approvalStatus: json['approvalStatus'] as String? ?? 'approved',
        maxRedemptions: (json['maxRedemptions'] as num?)?.toInt(),
        redemptionCount: (json['redemptionCount'] as num?)?.toInt() ?? 0,
        radiusKm: (json['radiusKm'] as num?)?.toDouble() ?? 15.0,
        lat: (json['lat'] as num?)?.toDouble(),
        lng: (json['lng'] as num?)?.toDouble(),
      );
}

class BusinessMembershipPlan {
  final String id;
  final String name;
  final int monthlyPriceLKR;
  final int adSlotsPerMonth;
  final String reachEstimate;
  final List<String> features;
  final bool recommended;

  const BusinessMembershipPlan({
    required this.id,
    required this.name,
    required this.monthlyPriceLKR,
    required this.adSlotsPerMonth,
    required this.reachEstimate,
    required this.features,
    this.recommended = false,
  });

  factory BusinessMembershipPlan.fromJson(Map<String, dynamic> json) =>
      BusinessMembershipPlan(
        id: json['id'] as String,
        name: json['name'] as String,
        monthlyPriceLKR: (json['monthlyPriceLKR'] as num).toInt(),
        adSlotsPerMonth: (json['adSlotsPerMonth'] as num).toInt(),
        reachEstimate: json['reachEstimate'] as String,
        features: (json['features'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        recommended: json['recommended'] as bool? ?? false,
      );
}

class SavedAddress {
  final String id;
  final String label;
  final String addressLine;
  final String city;
  final String landmark;
  final double? lat;
  final double? lng;

  const SavedAddress({
    required this.id,
    required this.label,
    required this.addressLine,
    required this.city,
    required this.landmark,
    this.lat,
    this.lng,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'addressLine': addressLine,
        'city': city,
        'landmark': landmark,
        'lat': lat,
        'lng': lng,
      };

  factory SavedAddress.fromJson(Map<String, dynamic> json) => SavedAddress(
        id: json['id'] as String,
        label: json['label'] as String,
        addressLine: json['addressLine'] as String,
        city: json['city'] as String,
        landmark: json['landmark'] as String? ?? '',
        lat: (json['lat'] as num?)?.toDouble(),
        lng: (json['lng'] as num?)?.toDouble(),
      );
}

class BankAccount {
  final String id;
  final String bankName;
  final String branchName;
  final String accountHolder;
  final String accountNumberMasked;
  final bool isVerified;

  const BankAccount({
    required this.id,
    required this.bankName,
    required this.branchName,
    required this.accountHolder,
    required this.accountNumberMasked,
    this.isVerified = true,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'bankName': bankName,
        'branchName': branchName,
        'accountHolder': accountHolder,
        'accountNumberMasked': accountNumberMasked,
        'isVerified': isVerified,
      };

  factory BankAccount.fromJson(Map<String, dynamic> json) => BankAccount(
        id: json['id'] as String,
        bankName: json['bankName'] as String,
        branchName: json['branchName'] as String,
        accountHolder: json['accountHolder'] as String,
        accountNumberMasked: json['accountNumberMasked'] as String,
        isVerified: json['isVerified'] as bool? ?? true,
      );
}

class CustomerProfile {
  String id;
  String accountId;
  String fullName;
  String phone;
  String email;
  String role;
  String memberSince;
  int monthsActive;
  double rating;
  String selectedLocationId;
  List<SavedAddress> savedAddresses;
  List<BankAccount> bankAccounts;
  String? lastWithdrawalMonth;
  bool notificationsEnabled;
  bool locationConsentEnabled;
  int foodOrdersCount;
  int ridesAndCourierCount;
  DriverProfileInfo? driverProfile;
  List<String> favoriteRestaurantIds;

  CustomerProfile({
    this.id = '',
    required this.accountId,
    required this.fullName,
    required this.phone,
    required this.email,
    this.role = 'customer',
    required this.memberSince,
    required this.monthsActive,
    required this.rating,
    required this.selectedLocationId,
    required this.savedAddresses,
    required this.bankAccounts,
    this.lastWithdrawalMonth,
    this.notificationsEnabled = true,
    this.locationConsentEnabled = true,
    this.foodOrdersCount = 0,
    this.ridesAndCourierCount = 0,
    this.driverProfile,
    this.favoriteRestaurantIds = const [],
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'accountId': accountId,
        'fullName': fullName,
        'phone': phone,
        'email': email,
        'role': role,
        'memberSince': memberSince,
        'monthsActive': monthsActive,
        'rating': rating,
        'selectedLocationId': selectedLocationId,
        'savedAddresses': savedAddresses.map((a) => a.toJson()).toList(),
        'bankAccounts': bankAccounts.map((b) => b.toJson()).toList(),
        'lastWithdrawalMonth': lastWithdrawalMonth,
        'notificationsEnabled': notificationsEnabled,
        'locationConsentEnabled': locationConsentEnabled,
      };

  factory CustomerProfile.fromJson(Map<String, dynamic> json) {
    final stats = json['stats'] as Map<String, dynamic>?;
    return CustomerProfile(
      id: json['id'] as String? ?? '',
      accountId: json['accountId'] as String,
      fullName: json['fullName'] as String,
      phone: json['phone'] as String,
      email: json['email'] as String? ?? '',
      role: json['role'] as String? ?? 'customer',
      memberSince: json['memberSince'] as String? ?? '',
      monthsActive: (json['monthsActive'] as num?)?.toInt() ?? 1,
      rating: (json['rating'] as num?)?.toDouble() ?? 5.0,
      selectedLocationId:
          json['selectedLocationId'] as String? ?? 'loc-kollupitiya',
      savedAddresses: (json['savedAddresses'] as List<dynamic>? ?? [])
          .map((e) => SavedAddress.fromJson(e as Map<String, dynamic>))
          .toList(),
      bankAccounts: (json['bankAccounts'] as List<dynamic>? ?? [])
          .map((e) => BankAccount.fromJson(e as Map<String, dynamic>))
          .toList(),
      lastWithdrawalMonth: json['lastWithdrawalMonth'] as String?,
      notificationsEnabled: json['notificationsEnabled'] as bool? ?? true,
      locationConsentEnabled: json['locationConsentEnabled'] as bool? ?? true,
      foodOrdersCount: (stats?['foodOrders'] as num?)?.toInt() ?? 0,
      ridesAndCourierCount: (stats?['ridesAndCourier'] as num?)?.toInt() ?? 0,
      driverProfile: json['driverProfile'] != null
          ? DriverProfileInfo.fromJson(
              json['driverProfile'] as Map<String, dynamic>)
          : null,
      favoriteRestaurantIds:
          (json['favoriteRestaurantIds'] as List<dynamic>? ?? [])
              .map((e) => e.toString())
              .toList(),
    );
  }
}
