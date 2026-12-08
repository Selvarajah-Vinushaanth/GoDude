import 'dart:math' as math;
import '../types/godude.dart';

enum RestaurantSortOption { rating, deliveryTime, distance, price }

class MatchedRestaurantResult {
  final Restaurant restaurant;
  final List<FoodItem> matchingItems;
  final int lowestMatchingPriceLKR;

  const MatchedRestaurantResult({
    required this.restaurant,
    required this.matchingItems,
    required this.lowestMatchingPriceLKR,
  });
}

class SavingsAllocationResult {
  final int eligibleAmountLKR;
  final int savingsCreditLKR;
  final int remainingSettlementLKR;

  const SavingsAllocationResult({
    required this.eligibleAmountLKR,
    required this.savingsCreditLKR,
    required this.remainingSettlementLKR,
  });
}

class CartTotalsResult {
  final int foodSubtotalLKR;
  final int discountLKR;
  final int deliveryFeeLKR;
  final int serviceFeeLKR;
  final int finalPayableLKR;
  final int eligibleForSavingsLKR;
  final int savingsAllocationLKR;
  final int netMerchantSettlementLKR;

  const CartTotalsResult({
    required this.foodSubtotalLKR,
    required this.discountLKR,
    required this.deliveryFeeLKR,
    this.serviceFeeLKR = 0,
    required this.finalPayableLKR,
    required this.eligibleForSavingsLKR,
    required this.savingsAllocationLKR,
    required this.netMerchantSettlementLKR,
  });
}

class RouteMetricsResult {
  final double distanceKm;
  final int estimatedMinutes;

  const RouteMetricsResult({
    required this.distanceKm,
    required this.estimatedMinutes,
  });
}

class PointToPointFareResult {
  final int baseFareLKR;
  final int distanceChargeLKR;
  final int parcelHandlingFeeLKR;
  final int totalFareLKR;
  final int savingsAllocationLKR;

  const PointToPointFareResult({
    required this.baseFareLKR,
    required this.distanceChargeLKR,
    required this.parcelHandlingFeeLKR,
    required this.totalFareLKR,
    required this.savingsAllocationLKR,
  });
}

class FlexibleRideFareResult {
  final int baseFareLKR;
  final int distanceFareLKR;
  final int timeChargeLKR;
  final int runningTotalLKR;
  final int estimatedSavingsLKR;

  const FlexibleRideFareResult({
    required this.baseFareLKR,
    required this.distanceFareLKR,
    required this.timeChargeLKR,
    required this.runningTotalLKR,
    required this.estimatedSavingsLKR,
  });
}

class SavingsLedgerSummary {
  final int totalBalanceLKR;
  final int currentMonthSavedLKR;
  final int totalWithdrawnLKR;
  final int totalDonatedLKR;

  const SavingsLedgerSummary({
    required this.totalBalanceLKR,
    required this.currentMonthSavedLKR,
    required this.totalWithdrawnLKR,
    required this.totalDonatedLKR,
  });
}

class WithdrawalValidationResult {
  final bool valid;
  final String? error;

  const WithdrawalValidationResult({
    required this.valid,
    this.error,
  });
}

/// Formats number with commas: e.g. 1500 -> "1,500"
String formatLKR(num amount) {
  final parts = amount.round().toString().split('');
  final buffer = StringBuffer();
  for (int i = 0; i < parts.length; i++) {
    if (i > 0 && (parts.length - i) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(parts[i]);
  }
  return buffer.toString();
}

/// Normalizes Sri Lankan city labels so postal/internal codes ("CO5", "40000"),
/// punctuation ("/"), Plus Codes, or empty values are never displayed to customers.
String cleanDisplayCityName(
  String? rawCity, {
  String? fallbackArea,
  String? fallbackAddress,
  String? fallbackName,
}) {
  final plusCodeRe = RegExp(r'^[23456789CFGHJMPQRVWX]{4,8}\+[23456789CFGHJMPQRVWX]{2,4}$', caseSensitive: false);
  final coZoneRe = RegExp(r'^C[O0](\d{1,2})$', caseSensitive: false);
  final shortCodeRe = RegExp(r'^[A-Z]{1,3}\s*\d{1,3}$', caseSensitive: false);
  final postalOnlyRe = RegExp(r'^\d{4,6}$');
  final junkPunctRe = RegExp(r'^[/\\\-.,;:\s]+$');

  final candidates = <String?>[
    rawCity,
    fallbackArea,
    if (fallbackAddress != null) ...fallbackAddress.split(',').reversed,
    fallbackName,
  ];

  for (final raw in candidates) {
    if (raw == null) continue;
    final token = raw.trim();
    if (token.length < 2 ||
        junkPunctRe.hasMatch(token) ||
        postalOnlyRe.hasMatch(token) ||
        plusCodeRe.hasMatch(token) ||
        RegExp(r'^sri\s+lanka$', caseSensitive: false).hasMatch(token)) {
      continue;
    }
    if (coZoneRe.hasMatch(token)) {
      return 'Colombo';
    }
    if (shortCodeRe.hasMatch(token)) {
      continue;
    }
    if (RegExp(r'^Colombo(?:\s+\d{1,5})?$', caseSensitive: false).hasMatch(token)) {
      return 'Colombo';
    }
    final cleaned = token.replaceFirst(RegExp(r'\s+\d{4,6}$'), '').trim();
    if (cleaned.length >= 2 &&
        !junkPunctRe.hasMatch(cleaned) &&
        !shortCodeRe.hasMatch(cleaned)) {
      return cleaned;
    }
  }
  return 'Your Area';
}

/// Computes Haversine straight-line distance in kilometers between two GPS points.
double calculateDistanceKm(
  double lat1,
  double lng1,
  double lat2,
  double lng2,
) {
  const earthRadiusKm = 6371.0;
  final dLat = (lat2 - lat1) * math.pi / 180.0;
  final dLng = (lng2 - lng1) * math.pi / 180.0;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180.0) *
          math.cos(lat2 * math.pi / 180.0) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return earthRadiusKm * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

/// Filters restaurants locally by approval & actual delivery radius coverage when offline.
List<Restaurant> filterRestaurantsByLocationCoverage(
  List<Restaurant> restaurants,
  double deliveryLat,
  double deliveryLng, {
  double maxPlatformRadiusKm = 20.0,
}) {
  final eligible = <Restaurant>[];
  for (final r in restaurants) {
    if (r.approvalStatus != 'approved') continue;
    if (r.lat != null && r.lng != null) {
      final distKm = calculateDistanceKm(deliveryLat, deliveryLng, r.lat!, r.lng!);
      final allowedKm = math.min(maxPlatformRadiusKm, r.deliveryRadiusKm);
      if (distKm <= allowedKm) {
        eligible.add(
          Restaurant(
            id: r.id,
            name: r.name,
            tagline: r.tagline,
            city: r.city,
            address: r.address,
            lat: r.lat,
            lng: r.lng,
            rating: r.rating,
            reviewCount: r.reviewCount,
            deliveryTimeMins: r.deliveryTimeMins,
            deliveryFeeLKR: r.deliveryFeeLKR,
            distanceKm: double.parse(distKm.toStringAsFixed(2)),
            isOpen: r.isOpen,
            storeStatus: r.storeStatus,
            effectiveStatus: r.effectiveStatus,
            statusReason: r.statusReason,
            approvalStatus: r.approvalStatus,
            deliveryRadiusKm: r.deliveryRadiusKm,
            minOrderLKR: r.minOrderLKR,
            prepTimeMins: r.prepTimeMins,
            contactPhone: r.contactPhone,
            rejectionReason: r.rejectionReason,
            featuredPromo: r.featuredPromo,
            cuisineTags: r.cuisineTags,
            bannerColor: r.bannerColor,
            illustrationType: r.illustrationType,
            logoUrl: r.logoUrl,
            coverUrl: r.coverUrl,
          ),
        );
      }
    }
  }
  return eligible;
}

/// Returns true only if a promotional offer is admin-approved, within its
/// first-N redemption cap, not expired, and within the customer's geo-radius.
bool isOfferEligibleForCustomer(
  PromotionalOffer offer, {
  SriLankaLocation? userLocation,
  double? userLat,
  double? userLng,
}) {
  if (offer.approvalStatus.toLowerCase() != 'approved') {
    return false;
  }
  if (offer.maxRedemptions != null &&
      offer.redemptionCount >= offer.maxRedemptions!) {
    return false;
  }
  final parsedExpiry = DateTime.tryParse(offer.validUntil.trim());
  if (parsedExpiry != null) {
    final endOfDay = DateTime(
      parsedExpiry.year,
      parsedExpiry.month,
      parsedExpiry.day,
      23,
      59,
      59,
    );
    if (DateTime.now().isAfter(endOfDay)) {
      return false;
    }
  }
  final lat = userLat ?? userLocation?.lat;
  final lng = userLng ?? userLocation?.lng;
  if (lat != null && lng != null && offer.lat != null && offer.lng != null) {
    final distKm = calculateDistanceKm(lat, lng, offer.lat!, offer.lng!);
    if (distKm > offer.radiusKm) {
      return false;
    }
  }
  return true;
}

/// Searches food items by query across all restaurants and returns matching restaurants
List<MatchedRestaurantResult> searchRestaurantsByFood(
  String query,
  List<Restaurant> restaurants,
  List<FoodItem> foodItems, {
  RestaurantSortOption sortBy = RestaurantSortOption.rating,
  String cityFilter = 'All',
}) {
  final normalizedQuery = query.trim().toLowerCase();
  final results = <MatchedRestaurantResult>[];

  for (final restaurant in restaurants) {
    if (cityFilter != 'All' && restaurant.city != cityFilter) {
      continue;
    }

    final restaurantMenu =
        foodItems.where((item) => item.restaurantId == restaurant.id).toList();

    final matchingItems = normalizedQuery.isNotEmpty
        ? restaurantMenu.where((item) {
            return item.name.toLowerCase().contains(normalizedQuery) ||
                item.category.toLowerCase().contains(normalizedQuery) ||
                item.description.toLowerCase().contains(normalizedQuery) ||
                restaurant.name.toLowerCase().contains(normalizedQuery) ||
                restaurant.cuisineTags
                    .any((t) => t.toLowerCase().contains(normalizedQuery));
          }).toList()
        : restaurantMenu;

    final restaurantNameMatch = normalizedQuery.isNotEmpty &&
        (restaurant.name.toLowerCase().contains(normalizedQuery) ||
            restaurant.cuisineTags
                .any((t) => t.toLowerCase().contains(normalizedQuery)));

    if (matchingItems.isNotEmpty ||
        normalizedQuery.isEmpty ||
        restaurantNameMatch) {
      int lowest = 0;
      if (matchingItems.isNotEmpty) {
        lowest = matchingItems.first.effectivePriceLKR;
        for (final i in matchingItems) {
          if (i.effectivePriceLKR < lowest) lowest = i.effectivePriceLKR;
        }
      }
      results.add(
        MatchedRestaurantResult(
          restaurant: restaurant,
          matchingItems: matchingItems,
          lowestMatchingPriceLKR: lowest,
        ),
      );
    }
  }

  results.sort((a, b) {
    if (a.restaurant.isOpen != b.restaurant.isOpen) {
      return a.restaurant.isOpen ? -1 : 1;
    }
    switch (sortBy) {
      case RestaurantSortOption.rating:
        if (b.restaurant.rating != a.restaurant.rating) {
          return b.restaurant.rating.compareTo(a.restaurant.rating);
        }
        return b.restaurant.reviewCount.compareTo(a.restaurant.reviewCount);
      case RestaurantSortOption.deliveryTime:
        return a.restaurant.deliveryTimeMins
            .compareTo(b.restaurant.deliveryTimeMins);
      case RestaurantSortOption.distance:
        return a.restaurant.distanceKm.compareTo(b.restaurant.distanceKm);
      case RestaurantSortOption.price:
        return a.lowestMatchingPriceLKR.compareTo(b.lowestMatchingPriceLKR);
    }
  });

  return results;
}

/// Calculates unit price for a customized food item
int calculateCustomizedFoodUnitPrice(
  FoodItem foodItem,
  String portion, // 'Regular' | 'Large'
  List<int> addonPricesLKR,
) {
  final base = foodItem.effectivePriceLKR +
      (portion == 'Large' ? foodItem.largePriceDeltaLKR : 0);
  final addonsTotal = addonPricesLKR.fold<int>(0, (sum, p) => sum + p);
  return base + addonsTotal;
}

/// Calculates the configured percentage automatic savings allocation from an eligible net amount.
SavingsAllocationResult calculateSavingsAllocation(
  num eligibleAmountLKR, {
  double savingsPct = 10.0,
}) {
  final cleanEligible = math.max(0, eligibleAmountLKR.round());
  final cleanPct = savingsPct.clamp(0.0, 100.0);
  final savingsCreditLKR = (cleanEligible * (cleanPct / 100.0)).round();
  final remainingSettlementLKR = cleanEligible - savingsCreditLKR;

  return SavingsAllocationResult(
    eligibleAmountLKR: cleanEligible,
    savingsCreditLKR: savingsCreditLKR,
    remainingSettlementLKR: remainingSettlementLKR,
  );
}

/// Calculates food cart checkout totals
CartTotalsResult calculateCartTotals(
  List<CartItem> cartItems,
  int deliveryFeeLKR, [
  PromotionalOffer? appliedOffer,
  double savingsPct = 10.0,
]) {
  final foodSubtotalLKR = cartItems.fold<int>(
    0,
    (sum, item) => sum + item.unitTotalLKR * item.quantity,
  );

  if (foodSubtotalLKR == 0) {
    return const CartTotalsResult(
      foodSubtotalLKR: 0,
      discountLKR: 0,
      deliveryFeeLKR: 0,
      finalPayableLKR: 0,
      eligibleForSavingsLKR: 0,
      savingsAllocationLKR: 0,
      netMerchantSettlementLKR: 0,
    );
  }

  int discountLKR = 0;
  if (appliedOffer != null && foodSubtotalLKR >= appliedOffer.minSpendLKR) {
    final regExp = RegExp(r'(\d+)%');
    final match = regExp.firstMatch(appliedOffer.discountLabel);
    if (match != null) {
      final pct = int.parse(match.group(1)!) / 100.0;
      final calcDiscount = (foodSubtotalLKR * pct).round();
      discountLKR = math.min(calcDiscount, appliedOffer.maxDiscountLKR);
    } else {
      discountLKR = math.min(appliedOffer.maxDiscountLKR, foodSubtotalLKR);
    }
  }

  final netFoodAmountLKR = math.max(0, foodSubtotalLKR - discountLKR);
  final finalPayableLKR = netFoodAmountLKR + deliveryFeeLKR;
  // Savings on food delivery is calculated ONLY from the delivery fee (Delivery Fee × configured %)
  final allocation = calculateSavingsAllocation(deliveryFeeLKR, savingsPct: savingsPct);

  return CartTotalsResult(
    foodSubtotalLKR: foodSubtotalLKR,
    discountLKR: discountLKR,
    deliveryFeeLKR: deliveryFeeLKR,
    serviceFeeLKR: 0,
    finalPayableLKR: finalPayableLKR,
    eligibleForSavingsLKR: allocation.eligibleAmountLKR,
    savingsAllocationLKR: allocation.savingsCreditLKR,
    netMerchantSettlementLKR: netFoodAmountLKR,
  );
}

/// Calculates realistic road distance and travel duration between two Sri Lankan locations
RouteMetricsResult calculateRouteMetrics(
  SriLankaLocation origin,
  SriLankaLocation destination,
) {
  if (origin.id == destination.id) {
    return const RouteMetricsResult(distanceKm: 1.5, estimatedMinutes: 6);
  }

  const r = 6371.0; // Earth radius km
  final dLat = (destination.lat - origin.lat) * math.pi / 180.0;
  final dLng = (destination.lng - origin.lng) * math.pi / 180.0;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(origin.lat * math.pi / 180.0) *
          math.cos(destination.lat * math.pi / 180.0) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  final straightDistance = r * c;

  // Urban road winding factor 1.32x, minimum 1.8 km
  final rawDistance = math.max(1.8, straightDistance * 1.32);
  final distanceKm = double.parse(rawDistance.toStringAsFixed(1));
  final estimatedMinutes = math.max(5, ((distanceKm / 24.0) * 60 + 4).round());

  return RouteMetricsResult(
    distanceKm: distanceKm,
    estimatedMinutes: estimatedMinutes,
  );
}

/// Calculates point-to-point ride or parcel fare
PointToPointFareResult calculatePointToPointFare(
  VehicleOption vehicle,
  double distanceKm, [
  bool isParcelDelivery = false,
  double savingsPct = 10.0,
]) {
  final surge = vehicle.surgeMultiplier <= 0 ? 1.0 : vehicle.surgeMultiplier;
  final baseFareLKR = (vehicle.baseFareLKR * surge).round();
  final billableKm = math.max(0.0, distanceKm - 1.0);
  final distanceChargeLKR = (billableKm * vehicle.perKmRateLKR * surge).round();
  final parcelHandlingFeeLKR =
      isParcelDelivery ? vehicle.parcelHandlingFeeLKR : 0;

  final totalFareLKR = baseFareLKR + distanceChargeLKR + parcelHandlingFeeLKR;
  final eligibleBase = baseFareLKR + distanceChargeLKR;
  final allocation = calculateSavingsAllocation(eligibleBase, savingsPct: savingsPct);

  return PointToPointFareResult(
    baseFareLKR: baseFareLKR,
    distanceChargeLKR: distanceChargeLKR,
    parcelHandlingFeeLKR: parcelHandlingFeeLKR,
    totalFareLKR: totalFareLKR,
    savingsAllocationLKR: allocation.savingsCreditLKR,
  );
}

/// Calculates running fare for Mode Two: Flexible Distance-Based Ride
FlexibleRideFareResult calculateFlexibleRideRunningFare(
  VehicleOption vehicle,
  double travelledKm,
  int elapsedSeconds, {
  double savingsPct = 10.0,
}) {
  final surge = vehicle.surgeMultiplier <= 0 ? 1.0 : vehicle.surgeMultiplier;
  final baseFareLKR = (vehicle.baseFareLKR * surge).round();
  final distanceFareLKR =
      (math.max(0.0, travelledKm) * vehicle.perKmRateLKR * surge).round();
  final elapsedMinutes = elapsedSeconds ~/ 60;
  final timeChargeLKR = elapsedMinutes * vehicle.perMinWaitLKR;
  final runningTotalLKR = baseFareLKR + distanceFareLKR + timeChargeLKR;
  final allocation = calculateSavingsAllocation(runningTotalLKR, savingsPct: savingsPct);

  return FlexibleRideFareResult(
    baseFareLKR: baseFareLKR,
    distanceFareLKR: distanceFareLKR,
    timeChargeLKR: timeChargeLKR,
    runningTotalLKR: runningTotalLKR,
    estimatedSavingsLKR: allocation.savingsCreditLKR,
  );
}

String _defaultYearMonth() {
  final now = DateTime.now();
  return '${now.year}-${now.month.toString().padLeft(2, '0')}';
}

/// Summarizes the customer's savings ledger
SavingsLedgerSummary summarizeSavingsLedger(
  List<SavingsTransaction> transactions, [
  String? currentYearMonth,
]) {
  final monthKey = currentYearMonth ?? _defaultYearMonth();
  int totalBalanceLKR = 0;
  int currentMonthSavedLKR = 0;
  int totalWithdrawnLKR = 0;
  int totalDonatedLKR = 0;

  for (final tx in transactions) {
    totalBalanceLKR += tx.amountLKR;

    if (tx.type == 'credit_order' || tx.type == 'credit_ride') {
      if (tx.date.startsWith(monthKey)) {
        currentMonthSavedLKR += tx.amountLKR;
      }
    } else if (tx.type == 'withdrawal_bank') {
      totalWithdrawnLKR += tx.amountLKR.abs();
    } else if (tx.type == 'donation_charity') {
      totalDonatedLKR += tx.amountLKR.abs();
    }
  }

  return SavingsLedgerSummary(
    totalBalanceLKR: math.max(0, totalBalanceLKR),
    currentMonthSavedLKR: currentMonthSavedLKR,
    totalWithdrawnLKR: totalWithdrawnLKR,
    totalDonatedLKR: totalDonatedLKR,
  );
}

/// Validates whether a customer can withdraw savings to their bank account
WithdrawalValidationResult validateMonthlyWithdrawal(
  num requestedAmountLKR,
  int availableBalanceLKR,
  String? lastWithdrawalMonth, [
  String? currentYearMonth,
]) {
  final monthKey = currentYearMonth ?? _defaultYearMonth();
  if (lastWithdrawalMonth == monthKey) {
    return const WithdrawalValidationResult(
      valid: false,
      error:
          'Monthly withdrawal limit reached. GO DUDE allows one bank withdrawal per calendar month. Your next eligible withdrawal opens on the 1st of next month.',
    );
  }

  if (requestedAmountLKR < 200) {
    return const WithdrawalValidationResult(
      valid: false,
      error: 'Minimum bank withdrawal amount is LKR 200.',
    );
  }

  if (requestedAmountLKR > availableBalanceLKR) {
    return WithdrawalValidationResult(
      valid: false,
      error:
          'Requested amount exceeds your available savings balance of LKR ${formatLKR(availableBalanceLKR)}.',
    );
  }

  return const WithdrawalValidationResult(valid: true);
}
