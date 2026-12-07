import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmap;
import '../types/godude.dart';
import '../theme/app_theme.dart';
import '../utils/calculations.dart';
import '../components/glass_ui.dart';
import '../components/shimmer_skeleton.dart';
import '../components/visual_assets.dart';
import '../services/api_client.dart';
import '../services/location_service.dart';

part 'foods_pickme_flows.dart';

class FoodsView extends StatefulWidget {
  final String initialQuery;
  final String? initialRestaurantId;
  final List<Restaurant> restaurants;
  final List<FoodItem> foodItems;
  final List<CartItem> cart;
  final PromotionalOffer? appliedOffer;
  final List<PromotionalOffer> offers;
  final SriLankaLocation currentLocation;
  final List<SriLankaLocation> locations;
  final bool isManualLocation;
  final ValueChanged<SriLankaLocation>? onDeliveryLocationChanged;
  final Future<void> Function()? onDetectLiveGps;
  final CustomerProfile profile;
  final ApiClient? apiClient;
  final LocationService? locationService;
  final List<String> favoriteRestaurantIds;
  final ValueChanged<String>? onToggleFavorite;
  final ValueChanged<CartItem> onAddToCart;
  final Function(String cartItemId, int delta) onUpdateCartQuantity;
  final VoidCallback onClearCart;
  final ValueChanged<PromotionalOffer?> onApplyOffer;
  final ActivityBooking? activeFoodBooking;
  final ValueChanged<ActivityBooking>? onBookingUpdated;
  final Future<ActivityBooking> Function({
    required String restaurantId,
    required String deliveryAddress,
    required String paymentMethod,
    required List<CartItem> cartItems,
    double? deliveryLat,
    double? deliveryLng,
    String? promoCode,
    String? idempotencyKey,
  }) onPlaceFoodOrder;
  final Future<ActivityBooking> Function({
    required String restaurantId,
    required String deliveryAddress,
    required String paymentMethod,
    required List<CartItem> cartItems,
    double? deliveryLat,
    double? deliveryLng,
    String? promoCode,
    String? idempotencyKey,
    String? fulfillmentType,
    String? deliveryOption,
    String? driverInstructions,
    String? alternativeContact,
    String? treatForFriendName,
    String? treatForFriendPhone,
  })? onPlaceFoodOrderExtended;
  final ValueChanged<bool>? onModalVisibilityChanged;
  final VoidCallback onBackHome;
  final VoidCallback onGoToActivity;
  final double savingsPct;
  final int catalogRevision;

  const FoodsView({
    super.key,
    this.initialQuery = '',
    this.initialRestaurantId,
    required this.restaurants,
    required this.foodItems,
    required this.cart,
    this.appliedOffer,
    required this.offers,
    required this.currentLocation,
    this.locations = const [],
    this.isManualLocation = false,
    this.activeFoodBooking,
    this.onBookingUpdated,
    this.onDeliveryLocationChanged,
    this.onDetectLiveGps,
    required this.profile,
    this.apiClient,
    this.locationService,
    this.favoriteRestaurantIds = const [],
    this.onToggleFavorite,
    required this.onAddToCart,
    required this.onUpdateCartQuantity,
    required this.onClearCart,
    required this.onApplyOffer,
    required this.onPlaceFoodOrder,
    this.onPlaceFoodOrderExtended,
    this.onModalVisibilityChanged,
    required this.onBackHome,
    required this.onGoToActivity,
    this.savingsPct = 10.0,
    this.catalogRevision = 0,
  });

  @override
  State<FoodsView> createState() => _FoodsViewState();
}

class _FoodsViewState extends State<FoodsView> {
  late TextEditingController _searchController;
  RestaurantSortOption _sortBy = RestaurantSortOption.rating;
  String? _selectedRestaurantId;
  bool _showFavoritesOnly = false;

  // Customization modal state
  FoodItem? _customizingFood;
  String _portion = 'Regular';
  String _spiceLevel = 'Medium Spicy';
  List<FoodCustomizationOption> _selectedAddons = [];
  final TextEditingController _specialInstructionsController =
      TextEditingController();

  // Checkout, PickMe flow & order tracking state
  bool _showCheckoutModal = false;
  bool _showSearchOverlay = false;
  bool _showConfirmLocationMap = false;
  bool _showSaveAddressScreen = false;
  bool _showCancelReasonsScreen = false;
  bool _deliveryLocationConfirmed = false;
  String _fulfillmentType = 'delivery'; // 'delivery' | 'self_pickup'
  String _deliveryOption = 'Meet outside';
  String _alternativeContact = '';
  String _treatFriendName = '';
  String _treatFriendPhone = '';
  final Map<String, String> _itemPrepNotes = {};
  final List<String> _recentSearches = ['Burgers', 'Kottu', 'Biriyani'];
  late TextEditingController _deliveryAddressController;
  late TextEditingController _phoneController;
  final TextEditingController _driverInstructionsController =
      TextEditingController();
  final TextEditingController _menuSearchController = TextEditingController();
  final TextEditingController _saveAddrLabelController = TextEditingController();
  final TextEditingController _saveAddrLine1Controller = TextEditingController();
  final TextEditingController _saveAddrLine2Controller = TextEditingController();
  final ScrollController _customizeScrollController = ScrollController();
  final ScrollController _checkoutScrollController = ScrollController();
  String _paymentMethod = 'Cash on Delivery';
  bool _isProcessingPayment = false;
  ActivityBooking? _confirmedReceipt;
  bool _orderDetailsExpanded = false;

  // Confirm location map pin state
  LatLngCoord? _confirmPinCoord;
  String _confirmPinTitle = '';
  String _confirmPinCity = '';
  bool _confirmPinResolving = false;
  bool _confirmPinDragging = false;
  Timer? _confirmPinDebounce;
  bool _savingAddress = false;

  // Cancellation flow state
  String? _selectedCancelReason;
  bool _isCancellingOrder = false;
  String? _cancelledBannerText;
  Timer? _cancelledBannerTimer;

  static const List<String> _foodCancelReasons = [
    'Changed my mind',
    'Order takes a long time to process',
    'Merchant is too far',
    'Merchant asked to cancel',
    'Mistakenly placed the order',
    'Other',
  ];

  // GPS discovery & server checkout quote state
  List<Restaurant>? _discoveredRestaurants;
  bool _isDiscoveringRestaurants = false;
  bool _hasManualDeliveryLocation = false;
  String? _gpsNotice;
  String? _discoveryError;
  late double _activeDeliveryLat;
  late double _activeDeliveryLng;
  late String _deliveryAreaTitle;
  late String _deliveryCityLabel;
  List<FoodItem>? _fetchedRestaurantItems;
  bool _loadingRestaurantMenu = false;
  Map<String, dynamic>? _serverEstimate;
  bool _isEstimating = false;
  String? _checkoutError;
  String? _customizeError;
  String? _idempotencyKey;
  bool _lastModalOpenNotified = false;

  void _syncModalVisibility() {
    final open = _customizingFood != null ||
        _showCheckoutModal ||
        _showSearchOverlay ||
        _showConfirmLocationMap ||
        _showSaveAddressScreen ||
        _confirmedReceipt != null ||
        _showCancelReasonsScreen;
    if (_lastModalOpenNotified != open) {
      _lastModalOpenNotified = open;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onModalVisibilityChanged?.call(open);
      });
    }
  }

  void _update(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  List<Restaurant> get _effectiveRestaurants {
    if (widget.apiClient != null) {
      return _discoveredRestaurants ?? const <Restaurant>[];
    }
    return widget.restaurants.where((r) => r.approvalStatus == 'approved').toList();
  }

  void _syncLocationLabelsFrom(SriLankaLocation loc) {
    _activeDeliveryLat = loc.lat;
    _activeDeliveryLng = loc.lng;
    _deliveryAreaTitle = loc.name.split('·').first.trim();
    _deliveryCityLabel = cleanDisplayCityName(
      loc.city,
      fallbackArea: loc.area,
      fallbackAddress: loc.address,
      fallbackName: loc.name,
    );
  }

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(text: widget.initialQuery);
    _selectedRestaurantId = widget.initialRestaurantId;
    _deliveryAddressController =
        TextEditingController(text: widget.currentLocation.address);
    _phoneController = TextEditingController(text: widget.profile.phone);
    _hasManualDeliveryLocation = widget.isManualLocation;
    _syncLocationLabelsFrom(widget.currentLocation);
    if (widget.apiClient != null) {
      // Pre-compute coverage immediately from bootstrap catalog (0 ms, no unfiltered flash)
      final hasCoords =
          widget.restaurants.any((r) => r.lat != null && r.lng != null);
      if (hasCoords) {
        _discoveredRestaurants = filterRestaurantsByLocationCoverage(
          widget.restaurants,
          _activeDeliveryLat,
          _activeDeliveryLng,
        );
        _isDiscoveringRestaurants = false;
      } else {
        _isDiscoveringRestaurants = true;
      }
      unawaited(
        _discoverNearbyRestaurants(acquireGps: !widget.isManualLocation),
      );
      if (_selectedRestaurantId != null) {
        unawaited(_loadMenuForRestaurant(_selectedRestaurantId!));
      }
    }
  }

  @override
  void didUpdateWidget(covariant FoodsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.catalogRevision != oldWidget.catalogRevision ||
        widget.savingsPct != oldWidget.savingsPct) {
      // Admin changed settings: re-request the server quote so LKR amounts update.
      unawaited(_refreshEstimate());
    }
    if (widget.activeFoodBooking != null &&
        _confirmedReceipt != null &&
        widget.activeFoodBooking!.id == _confirmedReceipt!.id &&
        widget.activeFoodBooking != _confirmedReceipt) {
      _confirmedReceipt = widget.activeFoodBooking;
    }
    final locationChanged =
        widget.currentLocation.id != oldWidget.currentLocation.id ||
        (widget.currentLocation.lat - oldWidget.currentLocation.lat).abs() >
            0.0002 ||
        (widget.currentLocation.lng - oldWidget.currentLocation.lng).abs() >
            0.0002;
    if (locationChanged && !_hasManualDeliveryLocation) {
      setState(() {
        _syncLocationLabelsFrom(widget.currentLocation);
        _deliveryAddressController.text = widget.currentLocation.address;
        _hasManualDeliveryLocation = widget.isManualLocation;
        _gpsNotice = null;
      });
      if (widget.apiClient != null) {
        unawaited(_discoverNearbyRestaurants(acquireGps: false));
      }
      unawaited(_refreshEstimate());
    }
    if (widget.restaurants != oldWidget.restaurants &&
        _discoveredRestaurants != null) {
      final latestById = {for (final r in widget.restaurants) r.id: r};
      bool statusOrCountChanged =
          widget.restaurants.length != oldWidget.restaurants.length;
      final merged = _discoveredRestaurants!.map((d) {
        final fresh = latestById[d.id];
        if (fresh == null) return d;
        if (fresh.isOpen != d.isOpen ||
            fresh.storeStatus != d.storeStatus ||
            fresh.approvalStatus != d.approvalStatus) {
          statusOrCountChanged = true;
        }
        return Restaurant(
          id: d.id,
          name: fresh.name,
          tagline: fresh.tagline,
          city: fresh.city,
          address: fresh.address,
          lat: fresh.lat,
          lng: fresh.lng,
          rating: fresh.rating,
          reviewCount: fresh.reviewCount,
          deliveryTimeMins: d.deliveryTimeMins,
          deliveryFeeLKR: d.deliveryFeeLKR,
          distanceKm: d.distanceKm,
          isOpen: fresh.isOpen,
          storeStatus: fresh.storeStatus,
          effectiveStatus: fresh.effectiveStatus,
          statusReason: fresh.statusReason,
          approvalStatus: fresh.approvalStatus,
          deliveryRadiusKm: fresh.deliveryRadiusKm,
          minOrderLKR: fresh.minOrderLKR,
          prepTimeMins: fresh.prepTimeMins,
          contactPhone: fresh.contactPhone,
          featuredPromo: fresh.featuredPromo,
          cuisineTags: fresh.cuisineTags,
          bannerColor: fresh.bannerColor,
          illustrationType: fresh.illustrationType,
        );
      }).toList();
      _discoveredRestaurants = merged;
      if (widget.apiClient != null && statusOrCountChanged) {
        unawaited(_discoverNearbyRestaurants(acquireGps: false));
      }
    }
  }

  String _sortKeyForApi(RestaurantSortOption sort) {
    switch (sort) {
      case RestaurantSortOption.rating:
        return 'rating';
      case RestaurantSortOption.distance:
        return 'distance';
      case RestaurantSortOption.deliveryTime:
        return 'eta';
      case RestaurantSortOption.price:
        return 'rating';
    }
  }

  void _openRestaurant(Restaurant rest) {
    setState(() {
      _selectedRestaurantId = rest.id;
      _fetchedRestaurantItems = null;
      _showSearchOverlay = false;
      _menuSearchController.clear();
    });
    if (widget.apiClient != null) {
      unawaited(_loadMenuForRestaurant(rest.id));
    }
  }

  Future<void> _loadMenuForRestaurant(String restaurantId) async {
    final api = widget.apiClient;
    if (api == null) return;
    if (mounted) setState(() => _loadingRestaurantMenu = true);
    try {
      final items = await api.fetchFoodItems(restaurantId: restaurantId);
      if (!mounted || _selectedRestaurantId != restaurantId) return;
      setState(() {
        _fetchedRestaurantItems = items;
        _loadingRestaurantMenu = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingRestaurantMenu = false);
    }
  }

  Future<void> _discoverNearbyRestaurants({
    bool acquireGps = false,
    bool forceGpsOverride = false,
  }) async {
    final api = widget.apiClient;
    if (api == null) return;
    if (mounted) {
      setState(() {
        _isDiscoveringRestaurants =
            _discoveredRestaurants == null || forceGpsOverride;
        _discoveryError = null;
      });
    }
    try {
      // Never block initial restaurant listing on slow GPS polling: fetch immediately
      // for the active coordinates, and acquire/refine GPS in parallel or on demand.
      final shouldAcquire =
          acquireGps &&
          widget.locationService != null &&
          (!_hasManualDeliveryLocation || forceGpsOverride);

      if (shouldAcquire && !forceGpsOverride) {
        // Fire immediate server query for current coordinates while refining GPS in background
        unawaited(_refineGpsInBackground());
      } else if (shouldAcquire && forceGpsOverride) {
        final fixRes = await widget.locationService!.getCurrentFixDetailed();
        if (fixRes.fix != null) {
          _activeDeliveryLat = fixRes.fix!.lat;
          _activeDeliveryLng = fixRes.fix!.lng;
          _gpsNotice = null;
          _hasManualDeliveryLocation = false;
          try {
            final rev =
                await api.reverseGeocode(fixRes.fix!.lat, fixRes.fix!.lng);
            _deliveryAreaTitle = rev.name.split('·').first.trim();
            _deliveryCityLabel = cleanDisplayCityName(
              rev.city,
              fallbackArea: rev.area,
              fallbackAddress: rev.address,
              fallbackName: rev.name,
            );
            _deliveryAddressController.text = rev.address;
          } catch (_) {}
        } else if (fixRes.errorMessage != null) {
          _gpsNotice =
              'GPS unavailable (${fixRes.errorMessage}). Select your delivery area below.';
        }
      }

      final list = await api.fetchDiscoverableRestaurants(
        lat: _activeDeliveryLat,
        lng: _activeDeliveryLng,
        sortBy: _sortKeyForApi(_sortBy),
        includeClosed: true,
      );
      if (!mounted) return;
      setState(() {
        _discoveredRestaurants = list;
        _isDiscoveringRestaurants = false;
        _discoveryError = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isDiscoveringRestaurants = false;
        _discoveryError =
            'Could not refresh live kitchens. Showing saved area results.';
        _discoveredRestaurants ??= filterRestaurantsByLocationCoverage(
          widget.restaurants,
          _activeDeliveryLat,
          _activeDeliveryLng,
        );
      });
    }
  }

  Future<void> _refineGpsInBackground() async {
    final api = widget.apiClient;
    final locSvc = widget.locationService;
    if (api == null || locSvc == null || _hasManualDeliveryLocation) return;
    try {
      final fixRes = await locSvc.getCurrentFixDetailed();
      if (!mounted || _hasManualDeliveryLocation) return;
      if (!fixRes.isOk || fixRes.fix == null) {
        if (fixRes.errorMessage != null && mounted) {
          setState(() {
            _gpsNotice =
                'GPS unavailable (${fixRes.errorMessage}). Pick your delivery area anytime.';
          });
        }
        return;
      }
      if (fixRes.fix!.accuracyM > 2500) return;
      final movedKm = calculateDistanceKm(
        _activeDeliveryLat,
        _activeDeliveryLng,
        fixRes.fix!.lat,
        fixRes.fix!.lng,
      );
      if (movedKm < 0.25 && _discoveredRestaurants != null) return;
      _activeDeliveryLat = fixRes.fix!.lat;
      _activeDeliveryLng = fixRes.fix!.lng;
      try {
        final rev = await api.reverseGeocode(fixRes.fix!.lat, fixRes.fix!.lng);
        if (!mounted || _hasManualDeliveryLocation) return;
        _deliveryAreaTitle = rev.name.split('·').first.trim();
        _deliveryCityLabel = cleanDisplayCityName(
          rev.city,
          fallbackArea: rev.area,
          fallbackAddress: rev.address,
          fallbackName: rev.name,
        );
        _deliveryAddressController.text = rev.address;
      } catch (_) {}
      final refreshed = await api.fetchDiscoverableRestaurants(
        lat: _activeDeliveryLat,
        lng: _activeDeliveryLng,
        sortBy: _sortKeyForApi(_sortBy),
        includeClosed: true,
      );
      if (!mounted || _hasManualDeliveryLocation) return;
      setState(() {
        _discoveredRestaurants = refreshed;
        _gpsNotice = null;
      });
    } catch (_) {}
  }

  Future<void> _refreshEstimate() async {
    final api = widget.apiClient;
    if (api == null || widget.cart.isEmpty) return;
    if (mounted) {
      setState(() {
        _isEstimating = true;
        _checkoutError = null;
      });
    }
    try {
      final res = await api.estimateFoodOrder(
        restaurantId: widget.cart[0].restaurantId,
        deliveryLat: _activeDeliveryLat,
        deliveryLng: _activeDeliveryLng,
        promoCode: widget.appliedOffer?.promoCode,
        fulfillmentType: _fulfillmentType,
        cartItems: List.from(widget.cart),
      );
      if (!mounted) return;
      setState(() {
        _serverEstimate = Map<String, dynamic>.from(res);
        _isEstimating = false;
        if (res['withinDeliveryRadius'] == false) {
          _checkoutError =
              'Selected address is outside the restaurant\'s delivery radius (${res['deliveryRadiusKm'] ?? ''} km).';
        } else if (res['meetsMinimumOrder'] == false) {
          _checkoutError =
              'Minimum order for this restaurant is LKR ${res['minOrderLKR'] ?? 0}.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isEstimating = false;
        _checkoutError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  void dispose() {
    _confirmPinDebounce?.cancel();
    _cancelledBannerTimer?.cancel();
    _searchController.dispose();
    _specialInstructionsController.dispose();
    _deliveryAddressController.dispose();
    _phoneController.dispose();
    _driverInstructionsController.dispose();
    _menuSearchController.dispose();
    _saveAddrLabelController.dispose();
    _saveAddrLine1Controller.dispose();
    _saveAddrLine2Controller.dispose();
    _customizeScrollController.dispose();
    _checkoutScrollController.dispose();
    super.dispose();
  }

  Restaurant? get _activeRestaurant {
    if (_selectedRestaurantId == null) return null;
    final fromEffective = _effectiveRestaurants
        .cast<Restaurant?>()
        .firstWhere((r) => r?.id == _selectedRestaurantId, orElse: () => null);
    if (fromEffective != null) return fromEffective;
    return widget.restaurants
        .cast<Restaurant?>()
        .firstWhere((r) => r?.id == _selectedRestaurantId, orElse: () => null);
  }

  Restaurant? get _cartRestaurant {
    if (_effectiveRestaurants.isEmpty) return null;
    if (widget.cart.isEmpty) return _activeRestaurant;
    return _effectiveRestaurants
        .cast<Restaurant?>()
        .firstWhere((r) => r?.id == widget.cart[0].restaurantId, orElse: () => null);
  }

  int get _deliveryFeeLKR {
    if (_fulfillmentType == 'self_pickup') return 0;
    return (_serverEstimate?['deliveryFeeLKR'] as num?)?.toInt() ??
        _cartRestaurant?.deliveryFeeLKR ??
        0;
  }

  int get _serviceFeeLKR =>
      (_serverEstimate?['serviceFeeLKR'] as num?)?.toInt() ?? 0;

  CartTotalsResult get _cartTotals => calculateCartTotals(
        widget.cart,
        _deliveryFeeLKR,
        widget.appliedOffer,
        widget.savingsPct,
      );

  int get _effectiveSubtotalLKR =>
      (_serverEstimate?['subtotalLKR'] as num?)?.toInt() ??
      _cartTotals.foodSubtotalLKR;

  int get _effectiveDiscountLKR =>
      (_serverEstimate?['discountLKR'] as num?)?.toInt() ??
      _cartTotals.discountLKR;

  int get _effectiveFinalPayableLKR =>
      (_serverEstimate?['finalPayableLKR'] as num?)?.toInt() ??
      (_cartTotals.finalPayableLKR + _serviceFeeLKR);

  int get _effectiveSavingsLKR =>
      (_serverEstimate?['savingsCreditLKR'] as num?)?.toInt() ??
      _cartTotals.savingsAllocationLKR;

  void _openCustomizeModal(FoodItem food) {
    setState(() {
      _customizingFood = food;
      _portion = 'Regular';
      _spiceLevel = food.isSpicy ? 'Sri Lankan Fiery' : 'Medium Spicy';
      _selectedAddons = [];
      _customizeError = null;
      _specialInstructionsController.clear();
    });
  }

  void _confirmAddToCart() {
    final food = _customizingFood;
    if (food == null) return;
    if (!food.isAvailable) {
      setState(() {
        _customizeError = '${food.name} is currently out of stock.';
      });
      return;
    }
    if (food.minAddons > 0 && _selectedAddons.length < food.minAddons) {
      setState(() {
        _customizeError =
            'Please select at least ${food.minAddons} customization option(s).';
      });
      return;
    }
    if (food.maxAddons > 0 && _selectedAddons.length > food.maxAddons) {
      setState(() {
        _customizeError =
            'You can select at most ${food.maxAddons} customization option(s).';
      });
      return;
    }

    final rest = _effectiveRestaurants.firstWhere(
      (r) => r.id == food.restaurantId,
      orElse: () => _effectiveRestaurants.first,
    );
    if (!rest.isOpen) {
      setState(() {
        _customizeError =
            '${rest.name} is currently closed. You can browse the menu, and place orders once the restaurant opens.';
      });
      return;
    }

    final unitTotal = calculateCustomizedFoodUnitPrice(
      food,
      _portion,
      _selectedAddons.map((a) => a.priceLKR).toList(),
    );

    final newItem = CartItem(
      cartItemId:
          '${food.id}-$_portion-$_spiceLevel-${_selectedAddons.map((a) => a.id).join(",")}',
      foodItem: food,
      restaurantId: food.restaurantId,
      restaurantName: rest.name,
      quantity: 1,
      portion: _portion,
      spiceLevel: _spiceLevel,
      selectedAddons: List.from(_selectedAddons),
      specialInstructions: _specialInstructionsController.text.trim(),
      unitTotalLKR: unitTotal,
    );

    widget.onAddToCart(newItem);
    setState(() {
      _customizingFood = null;
      _customizeError = null;
      _idempotencyKey = null;
      _serverEstimate = null;
    });
  }

  void _openConfirmDeliveryLocationStep() {
    if (widget.cart.isEmpty) return;
    final cartRest = _cartRestaurant;
    if (cartRest != null && !cartRest.isOpen) {
      setState(() {
        _checkoutError =
            '${cartRest.name} is currently closed and cannot accept new orders right now.';
      });
      return;
    }
    if (_fulfillmentType == 'delivery' &&
        _deliveryAddressController.text.trim().isEmpty) {
      setState(() {
        _checkoutError = 'Please enter or select a delivery address.';
      });
      return;
    }
    _idempotencyKey ??=
        'food-${DateTime.now().microsecondsSinceEpoch}-${widget.cart[0].restaurantId}';
    setState(() {
      _checkoutError = null;
      _confirmPinCoord = LatLngCoord(
        lat: _activeDeliveryLat,
        lng: _activeDeliveryLng,
      );
      _confirmPinTitle = _deliveryAddressController.text.trim().isNotEmpty
          ? _deliveryAddressController.text.trim()
          : _deliveryAreaTitle;
      _confirmPinCity = _deliveryCityLabel;
      _confirmPinResolving = false;
      _confirmPinDragging = false;
      _showConfirmLocationMap = true;
    });
  }

  void _resolveConfirmMapPin(double lat, double lng) {
    _confirmPinCoord = LatLngCoord(lat: lat, lng: lng);
    _confirmPinDebounce?.cancel();
    setState(() => _confirmPinResolving = true);
    _confirmPinDebounce = Timer(const Duration(milliseconds: 280), () async {
      try {
        if (widget.apiClient != null) {
          final loc = await widget.apiClient!.reverseGeocode(lat, lng);
          if (!mounted) return;
          setState(() {
            _confirmPinTitle = loc.name;
            _confirmPinCity = cleanDisplayCityName(
              loc.city,
              fallbackArea: loc.area,
              fallbackAddress: loc.address,
              fallbackName: loc.name,
            );
            _confirmPinResolving = false;
          });
          return;
        }
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _confirmPinTitle =
            'Pinned (${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)})';
        _confirmPinResolving = false;
      });
    });
  }

  void _confirmPinAndProceedToSaveAddress() {
    final pin = _confirmPinCoord ??
        LatLngCoord(lat: _activeDeliveryLat, lng: _activeDeliveryLng);
    final title =
        _confirmPinTitle.trim().isNotEmpty ? _confirmPinTitle.trim() : _deliveryAreaTitle;
    final city =
        _confirmPinCity.trim().isNotEmpty ? _confirmPinCity.trim() : _deliveryCityLabel;
    final updatedLoc = SriLankaLocation(
      id: 'food-pin-${pin.lat.toStringAsFixed(4)}-${pin.lng.toStringAsFixed(4)}',
      name: title,
      area: city,
      city: city,
      address: '$title, $city',
      lat: pin.lat,
      lng: pin.lng,
    );
    final pinMoved = (pin.lat - _activeDeliveryLat).abs() > 0.0002 ||
        (pin.lng - _activeDeliveryLng).abs() > 0.0002;
    setState(() {
      _activeDeliveryLat = pin.lat;
      _activeDeliveryLng = pin.lng;
      _deliveryAreaTitle = title.split(',').first.trim();
      _deliveryCityLabel = city;
      _deliveryAddressController.text = title;
      _saveAddrLine1Controller.text = title;
      _saveAddrLine2Controller.clear();
      if (pinMoved) _hasManualDeliveryLocation = true;
      _showConfirmLocationMap = false;
      _showSaveAddressScreen = true;
    });
    if (pinMoved) {
      widget.onDeliveryLocationChanged?.call(updatedLoc);
    }
    unawaited(_refreshEstimate());
  }

  Future<void> _completeSaveAddress({required bool skip}) async {
    if (!skip) {
      final label = _saveAddrLabelController.text.trim();
      final line1 = _saveAddrLine1Controller.text.trim();
      final line2 = _saveAddrLine2Controller.text.trim();
      if (line1.isNotEmpty) {
        final fullAddr = line2.isNotEmpty ? '$line1, $line2' : line1;
        _deliveryAddressController.text = fullAddr;
        _deliveryAreaTitle = line1.split(',').first.trim();
        if (label.isNotEmpty && widget.apiClient != null) {
          setState(() => _savingAddress = true);
          try {
            await widget.apiClient!.addSavedAddress(
              label: label,
              addressLine: fullAddr,
              city: _deliveryCityLabel,
              landmark: line2,
              lat: _activeDeliveryLat,
              lng: _activeDeliveryLng,
            );
          } catch (_) {}
          if (!mounted) return;
          setState(() => _savingAddress = false);
        }
      }
    }
    setState(() {
      _showSaveAddressScreen = false;
      _deliveryLocationConfirmed = true;
    });
  }

  void _quickAddFoodItem(FoodItem food) {
    final rest = _effectiveRestaurants.firstWhere(
      (r) => r.id == food.restaurantId,
      orElse: () => _activeRestaurant ?? _effectiveRestaurants.first,
    );
    if (!rest.isOpen || !food.isAvailable) {
      _openCustomizeModal(food);
      return;
    }
    if (food.minAddons > 0) {
      _openCustomizeModal(food);
      return;
    }
    final spice = food.isSpicy ? 'Sri Lankan Fiery' : 'Medium Spicy';
    final unitTotal = calculateCustomizedFoodUnitPrice(food, 'Regular', const []);
    widget.onAddToCart(
      CartItem(
        cartItemId: '${food.id}-Regular-$spice-',
        foodItem: food,
        restaurantId: food.restaurantId,
        restaurantName: rest.name,
        quantity: 1,
        portion: 'Regular',
        spiceLevel: spice,
        selectedAddons: const [],
        specialInstructions: '',
        unitTotalLKR: unitTotal,
      ),
    );
    setState(() {
      _idempotencyKey = null;
      _serverEstimate = null;
    });
    unawaited(_refreshEstimate());
  }

  Future<void> _handlePlaceOrder() async {
    if (_isProcessingPayment || widget.cart.isEmpty) return;
    final cartRest = _cartRestaurant;
    if (cartRest != null && !cartRest.isOpen) {
      setState(() {
        _checkoutError =
            '${cartRest.name} is currently closed and cannot accept new orders right now.';
      });
      return;
    }
    final effectiveAddress = _fulfillmentType == 'self_pickup'
        ? 'Self Pickup · ${cartRest?.address ?? cartRest?.name ?? 'Restaurant'}'
        : _deliveryAddressController.text.trim();
    if (effectiveAddress.isEmpty) {
      setState(() {
        _checkoutError = 'Please enter or select a delivery address.';
      });
      return;
    }
    _idempotencyKey ??=
        'food-${DateTime.now().microsecondsSinceEpoch}-${widget.cart[0].restaurantId}';
    setState(() {
      _isProcessingPayment = true;
      _checkoutError = null;
    });

    final enrichedCart = widget.cart.map((c) {
      final prep = _itemPrepNotes[c.cartItemId]?.trim() ?? '';
      if (prep.isEmpty || prep == c.specialInstructions) return c;
      final combined = c.specialInstructions.isNotEmpty
          ? '${c.specialInstructions} · $prep'
          : prep;
      return CartItem(
        cartItemId: c.cartItemId,
        foodItem: c.foodItem,
        restaurantId: c.restaurantId,
        restaurantName: c.restaurantName,
        quantity: c.quantity,
        portion: c.portion,
        spiceLevel: c.spiceLevel,
        selectedAddons: c.selectedAddons,
        specialInstructions: combined,
        unitTotalLKR: c.unitTotalLKR,
      );
    }).toList();

    try {
      final order = widget.onPlaceFoodOrderExtended != null
          ? await widget.onPlaceFoodOrderExtended!(
              restaurantId: widget.cart[0].restaurantId,
              deliveryAddress: effectiveAddress,
              deliveryLat: _activeDeliveryLat,
              deliveryLng: _activeDeliveryLng,
              paymentMethod: _paymentMethod,
              cartItems: enrichedCart,
              promoCode: widget.appliedOffer?.promoCode,
              idempotencyKey: _idempotencyKey,
              fulfillmentType: _fulfillmentType,
              deliveryOption: _deliveryOption,
              driverInstructions: _driverInstructionsController.text.trim(),
              alternativeContact: _alternativeContact.trim(),
              treatForFriendName: _treatFriendName.trim(),
              treatForFriendPhone: _treatFriendPhone.trim(),
            )
          : await widget.onPlaceFoodOrder(
              restaurantId: widget.cart[0].restaurantId,
              deliveryAddress: effectiveAddress,
              deliveryLat: _activeDeliveryLat,
              deliveryLng: _activeDeliveryLng,
              paymentMethod: _paymentMethod,
              cartItems: enrichedCart,
              promoCode: widget.appliedOffer?.promoCode,
              idempotencyKey: _idempotencyKey,
            );
      if (!mounted) return;
      setState(() {
        _isProcessingPayment = false;
        _showConfirmLocationMap = false;
        _showSaveAddressScreen = false;
        _showCheckoutModal = false;
        _deliveryLocationConfirmed = false;
        _confirmedReceipt = order;
        _orderDetailsExpanded = false;
        _showCancelReasonsScreen = false;
        _selectedCancelReason = null;
        _idempotencyKey = null;
        _serverEstimate = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isProcessingPayment = false;
          _checkoutError = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _submitOrderCancellation() async {
    final order = _confirmedReceipt;
    if (order == null || _selectedCancelReason == null || _isCancellingOrder) {
      return;
    }
    setState(() => _isCancellingOrder = true);
    try {
      if (widget.apiClient != null) {
        final cancelled = await widget.apiClient!.cancelBooking(
          order.id,
          reason: _selectedCancelReason,
        );
        widget.onBookingUpdated?.call(cancelled);
      }
      if (!mounted) return;
      _cancelledBannerTimer?.cancel();
      setState(() {
        _isCancellingOrder = false;
        _showCancelReasonsScreen = false;
        _confirmedReceipt = null;
        _selectedCancelReason = null;
        _cancelledBannerText = 'Order Cancelled Successfully';
      });
      if (!_isAutomatedTest) {
        _cancelledBannerTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => _cancelledBannerText = null);
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isCancellingOrder = false;
        _checkoutError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  bool get _isAutomatedTest =>
      WidgetsBinding.instance.runtimeType.toString().contains('AutomatedTest');

  bool get _useDesktopStaticMap =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS);

  Future<SriLankaLocation?> _openSetDeliveryLocationOnMapPicker() async {
    LatLngCoord pinCoord = LatLngCoord(
      lat: _activeDeliveryLat,
      lng: _activeDeliveryLng,
    );
    String pinTitle = _deliveryAddressController.text.trim().isNotEmpty
        ? _deliveryAddressController.text.trim()
        : _deliveryAreaTitle;
    String pinCity = _deliveryCityLabel;
    bool resolving = false;
    bool isDragging = false;
    Timer? debounce;

    final result = await Navigator.of(context).push<SriLankaLocation>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModalState) {
          void resolvePin(double lat, double lng) {
            pinCoord = LatLngCoord(lat: lat, lng: lng);
            debounce?.cancel();
            setModalState(() => resolving = true);
            debounce = Timer(const Duration(milliseconds: 300), () async {
              try {
                if (widget.apiClient != null) {
                  final loc = await widget.apiClient!.reverseGeocode(lat, lng);
                  setModalState(() {
                    pinTitle = loc.name;
                    pinCity = cleanDisplayCityName(loc.city,
                        fallbackArea: loc.area, fallbackAddress: loc.address);
                    resolving = false;
                  });
                  return;
                }
              } catch (_) {}
              setModalState(() {
                pinTitle =
                    'Pinned (${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)})';
                resolving = false;
              });
            });
          }

          return Scaffold(
            backgroundColor: AppTheme.cardSurface(ctx),
            body: SafeArea(
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                  child: Row(
                    children: [
                      IconButton(
                        icon: Icon(Icons.arrow_back_rounded,
                            color: AppTheme.primaryText(ctx)),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                      Expanded(
                        child: Text(
                          'Set Delivery Location on Map',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.primaryText(ctx),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Stack(
                    children: [
                      if (_isAutomatedTest || _useDesktopStaticMap)
                        Positioned.fill(
                          child: LiveRouteMap(
                            height: double.infinity,
                            borderRadius: 0,
                            showOverlays: false,
                            origin: SriLankaLocation(
                              id: 'food-map-pin',
                              name: pinTitle,
                              area: pinCity,
                              city: pinCity,
                              address: pinTitle,
                              lat: pinCoord.lat,
                              lng: pinCoord.lng,
                            ),
                            destination: null,
                            vehicleType: VehicleTypeId.bike,
                            distanceKm: 0,
                            etaMins: 0,
                            onTapMap: (c) => resolvePin(c.lat, c.lng),
                          ),
                        )
                      else
                        Positioned.fill(
                          child: gmap.GoogleMap(
                            initialCameraPosition: gmap.CameraPosition(
                              target: gmap.LatLng(pinCoord.lat, pinCoord.lng),
                              zoom: 16.0,
                            ),
                            myLocationEnabled: true,
                            myLocationButtonEnabled: false,
                            zoomControlsEnabled: false,
                            onCameraMoveStarted: () =>
                                setModalState(() => isDragging = true),
                            onCameraMove: (pos) {
                              pinCoord = LatLngCoord(
                                lat: pos.target.latitude,
                                lng: pos.target.longitude,
                              );
                            },
                            onCameraIdle: () {
                              setModalState(() => isDragging = false);
                              resolvePin(pinCoord.lat, pinCoord.lng);
                            },
                          ),
                        ),
                      Center(
                        child: IgnorePointer(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            transform: Matrix4.translationValues(
                                0, isDragging ? -26 : -18, 0),
                            child: const Icon(
                              Icons.location_on_rounded,
                              size: 44,
                              color: AppTheme.foodGreen,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
                  color: AppTheme.cardSurface(ctx),
                  child: SafeArea(
                    top: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const CircleAvatar(
                              radius: 16,
                              backgroundColor: Color(0xFFFFF3E0),
                              child: Icon(Icons.location_on_rounded,
                                  size: 18, color: Color(0xFFF58220)),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    resolving ? 'Resolving address...' : pinTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryText(ctx),
                                    ),
                                  ),
                                  Text(
                                    pinCity,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.mutedText(ctx),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 48,
                          child: ElevatedButton(
                            onPressed: () {
                              Navigator.of(ctx).pop(
                                SriLankaLocation(
                                  id: 'food-pin-${pinCoord.lat.toStringAsFixed(4)}-${pinCoord.lng.toStringAsFixed(4)}',
                                  name: pinTitle,
                                  area: pinCity,
                                  city: pinCity,
                                  address: pinTitle,
                                  lat: pinCoord.lat,
                                  lng: pinCoord.lng,
                                ),
                              );
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.foodGreen,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                            ),
                            child: const Text(
                              'Confirm Delivery Location',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            ),
          );
        },
      ),
      ),
    );
    debounce?.cancel();
    return result;
  }

  /// PickMe-style "Choose Location" screen (Search, Your current location, Set on map, Saved Addresses, Home/Work, Recent)
  Future<void> _openDeliveryLocationSearchModal() async {
    final searchCtrl = TextEditingController();
    final savedHome = widget.profile.savedAddresses
        .where((a) => a.label.toLowerCase() == 'home')
        .firstOrNull;
    final savedWork = widget.profile.savedAddresses
        .where((a) => a.label.toLowerCase() == 'work')
        .firstOrNull;
    final initialSaved = [
      for (final sa in widget.profile.savedAddresses)
        if (sa.lat != null && sa.lng != null)
          SriLankaLocation(
            id: 'saved-${sa.id}',
            name: '${sa.label} · ${sa.addressLine}',
            area: sa.city,
            city: cleanDisplayCityName(sa.city),
            address: sa.addressLine,
            lat: sa.lat!,
            lng: sa.lng!,
          ),
      ...widget.locations,
    ];
    List<SriLankaLocation> suggestions = List<SriLankaLocation>.from(initialSaved);
    bool searching = false;
    bool showQueryResults = false;
    bool requestedCurrentGps = false;
    bool requestedMapPicker = false;
    Timer? debounce;

    final picked = await Navigator.of(context).push<SriLankaLocation>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModalState) {
          final dark = AppTheme.isDark(ctx);

          void runSearch(String raw) {
            debounce?.cancel();
            final q = raw.trim();
            if (q.isEmpty) {
              setModalState(() {
                suggestions = List<SriLankaLocation>.from(initialSaved);
                searching = false;
                showQueryResults = false;
              });
              return;
            }
            setModalState(() {
              searching = true;
              showQueryResults = true;
            });
            debounce = Timer(const Duration(milliseconds: 220), () async {
              try {
                if (widget.apiClient != null) {
                  final res = await widget.apiClient!.searchLocations(q);
                  setModalState(() {
                    suggestions = res;
                    searching = false;
                  });
                } else {
                  final lower = q.toLowerCase();
                  setModalState(() {
                    suggestions = initialSaved
                        .where((l) =>
                            l.name.toLowerCase().contains(lower) ||
                            l.city.toLowerCase().contains(lower) ||
                            l.address.toLowerCase().contains(lower))
                        .toList();
                    searching = false;
                  });
                }
              } catch (_) {
                setModalState(() => searching = false);
              }
            });
          }

          Future<void> selectSavedAddress(SavedAddress sa) async {
            if (sa.lat != null && sa.lng != null) {
              Navigator.of(ctx).pop(
                SriLankaLocation(
                  id: 'saved-${sa.id}',
                  name: sa.label,
                  area: sa.city,
                  city: cleanDisplayCityName(sa.city),
                  address: '${sa.addressLine}, ${sa.city}',
                  lat: sa.lat!,
                  lng: sa.lng!,
                ),
              );
            } else {
              runSearch('${sa.addressLine}, ${sa.city}');
            }
          }

          return Scaffold(
            backgroundColor: AppTheme.cardSurface(ctx),
            body: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                    // Header: Back arrow + centered "Choose Location"
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                      child: Row(
                        children: [
                          IconButton(
                            icon: Icon(Icons.arrow_back_rounded,
                                color: AppTheme.primaryText(ctx)),
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                          Expanded(
                            child: Text(
                              'Choose Location',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryText(ctx),
                              ),
                            ),
                          ),
                          const SizedBox(width: 48),
                        ],
                      ),
                    ),

                    // Rounded Pill Search Bar
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                      child: TextField(
                        controller: searchCtrl,
                        onChanged: runSearch,
                        style: TextStyle(
                          fontSize: 14,
                          color: AppTheme.primaryText(ctx),
                        ),
                        decoration: InputDecoration(
                          hintText: 'Search location',
                          hintStyle: TextStyle(
                            color: AppTheme.mutedText(ctx),
                            fontSize: 14,
                          ),
                          filled: true,
                          fillColor: dark
                              ? Colors.white.withValues(alpha: 0.08)
                              : const Color(0xFFF3F4F6),
                          prefixIcon: Icon(Icons.search_rounded,
                              color: AppTheme.primaryText(ctx)),
                          suffixIcon: searchCtrl.text.isNotEmpty
                              ? IconButton(
                                  icon: Icon(Icons.close_rounded,
                                      size: 18,
                                      color: AppTheme.mutedText(ctx)),
                                  onPressed: () {
                                    searchCtrl.clear();
                                    runSearch('');
                                  },
                                )
                              : null,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 13),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(28),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),

                    // Body: Search results OR PickMe Choose Location Options
                    Expanded(
                      child: showQueryResults
                          ? (searching
                              ? const Center(
                                  child: CircularProgressIndicator(
                                      color: AppTheme.foodGreen),
                                )
                              : suggestions.isEmpty
                                  ? Center(
                                      child: Text(
                                        'No matching locations found.',
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: AppTheme.mutedText(ctx),
                                        ),
                                      ),
                                    )
                                  : ListView.separated(
                                      itemCount: suggestions.length,
                                      separatorBuilder: (_, _) => Divider(
                                        height: 1,
                                        color: AppTheme.subtleBorder(ctx),
                                      ),
                                      itemBuilder: (ctx, i) {
                                        final loc = suggestions[i];
                                        return ListTile(
                                          leading: const CircleAvatar(
                                            radius: 17,
                                            backgroundColor: Color(0xFFFFF3E0),
                                            child: Icon(
                                              Icons.location_on_rounded,
                                              size: 19,
                                              color: Color(0xFFF58220),
                                            ),
                                          ),
                                          title: Text(
                                            loc.name,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.primaryText(ctx),
                                            ),
                                          ),
                                          subtitle: Text(
                                            '${loc.address} · ${loc.city}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: AppTheme.mutedText(ctx),
                                            ),
                                          ),
                                          trailing: Icon(
                                            Icons.chevron_right_rounded,
                                            color: AppTheme.mutedText(ctx),
                                          ),
                                          onTap: () =>
                                              Navigator.of(ctx).pop(loc),
                                        );
                                      },
                                    ))
                          : SingleChildScrollView(
                              padding: const EdgeInsets.only(bottom: 24),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  // Grouped Card: Your current location | Set on map | Saved Addresses
                                  Container(
                                    margin: const EdgeInsets.symmetric(
                                        horizontal: 16),
                                    decoration: BoxDecoration(
                                      color: dark
                                          ? Colors.white.withValues(alpha: 0.06)
                                          : Colors.white,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: AppTheme.subtleBorder(ctx),
                                      ),
                                    ),
                                    child: Column(
                                      children: [
                                        ListTile(
                                          leading: Icon(
                                            Icons.my_location_rounded,
                                            color: AppTheme.primaryText(ctx),
                                          ),
                                          title: Text(
                                            'Your current location',
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.primaryText(ctx),
                                            ),
                                          ),
                                          trailing: Icon(
                                            Icons.chevron_right_rounded,
                                            color: AppTheme.mutedText(ctx),
                                          ),
                                          onTap: () {
                                            requestedCurrentGps = true;
                                            Navigator.of(ctx).pop();
                                          },
                                        ),
                                        Divider(
                                          height: 1,
                                          color: AppTheme.subtleBorder(ctx),
                                        ),
                                        ListTile(
                                          leading: Icon(
                                            Icons.pin_drop_outlined,
                                            color: AppTheme.primaryText(ctx),
                                          ),
                                          title: Text(
                                            'Set on map',
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.primaryText(ctx),
                                            ),
                                          ),
                                          trailing: Icon(
                                            Icons.chevron_right_rounded,
                                            color: AppTheme.mutedText(ctx),
                                          ),
                                          onTap: () {
                                            requestedMapPicker = true;
                                            Navigator.of(ctx).pop();
                                          },
                                        ),
                                        Divider(
                                          height: 1,
                                          color: AppTheme.subtleBorder(ctx),
                                        ),
                                        ListTile(
                                          leading: Icon(
                                            Icons.favorite_border_rounded,
                                            color: AppTheme.primaryText(ctx),
                                          ),
                                          title: Text(
                                            'Saved Addresses',
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.primaryText(ctx),
                                            ),
                                          ),
                                          trailing: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                '${widget.profile.savedAddresses.length}',
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                  color:
                                                      AppTheme.mutedText(ctx),
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Icon(
                                                Icons.chevron_right_rounded,
                                                color: AppTheme.mutedText(ctx),
                                              ),
                                            ],
                                          ),
                                          onTap: () {
                                            if (widget.profile.savedAddresses
                                                .isNotEmpty) {
                                              unawaited(selectSavedAddress(
                                                widget.profile.savedAddresses
                                                    .first,
                                              ));
                                            }
                                          },
                                        ),
                                      ],
                                    ),
                                  ),

                                  const SizedBox(height: 14),

                                  // Add Home / Home
                                  ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 18, vertical: 2),
                                    leading: const CircleAvatar(
                                      radius: 18,
                                      backgroundColor: Color(0xFFF5B82E),
                                      child: Icon(Icons.home_rounded,
                                          size: 20, color: Colors.white),
                                    ),
                                    title: Text(
                                      savedHome != null ? 'Home' : 'Add Home',
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primaryText(ctx),
                                      ),
                                    ),
                                    subtitle: savedHome != null
                                        ? Text(
                                            '${savedHome.addressLine}, ${savedHome.city}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: AppTheme.mutedText(ctx),
                                            ),
                                          )
                                        : null,
                                    trailing: Icon(
                                      savedHome != null
                                          ? Icons.chevron_right_rounded
                                          : Icons.add_rounded,
                                      color: AppTheme.mutedText(ctx),
                                    ),
                                    onTap: () async {
                                      if (savedHome != null) {
                                        await selectSavedAddress(savedHome);
                                      } else {
                                        final mapPicked =
                                            await _openSetDeliveryLocationOnMapPicker();
                                        if (mapPicked != null && ctx.mounted) {
                                          Navigator.of(ctx).pop(mapPicked);
                                        }
                                      }
                                    },
                                  ),

                                  // Add Work / Work
                                  ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 18, vertical: 2),
                                    leading: const CircleAvatar(
                                      radius: 18,
                                      backgroundColor: Color(0xFFF5B82E),
                                      child: Icon(Icons.work_rounded,
                                          size: 19, color: Colors.white),
                                    ),
                                    title: Text(
                                      savedWork != null ? 'Work' : 'Add Work',
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primaryText(ctx),
                                      ),
                                    ),
                                    subtitle: savedWork != null
                                        ? Text(
                                            '${savedWork.addressLine}, ${savedWork.city}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: AppTheme.mutedText(ctx),
                                            ),
                                          )
                                        : null,
                                    trailing: Icon(
                                      savedWork != null
                                          ? Icons.chevron_right_rounded
                                          : Icons.add_rounded,
                                      color: AppTheme.mutedText(ctx),
                                    ),
                                    onTap: () async {
                                      if (savedWork != null) {
                                        await selectSavedAddress(savedWork);
                                      } else {
                                        final mapPicked =
                                            await _openSetDeliveryLocationOnMapPicker();
                                        if (mapPicked != null && ctx.mounted) {
                                          Navigator.of(ctx).pop(mapPicked);
                                        }
                                      }
                                    },
                                  ),

                                  const SizedBox(height: 10),

                                  // Recent locations header
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 18, vertical: 10),
                                    color: dark
                                        ? Colors.white.withValues(alpha: 0.04)
                                        : const Color(0xFFF3F4F6),
                                    child: Text(
                                      'Recent locations (${widget.locations.take(5).length})',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primaryText(ctx),
                                      ),
                                    ),
                                  ),

                                  for (final loc in widget.locations.take(5)) ...[
                                    ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              horizontal: 18, vertical: 2),
                                      leading: const CircleAvatar(
                                        radius: 17,
                                        backgroundColor: Color(0xFFFFF3E0),
                                        child: Icon(Icons.history_rounded,
                                            size: 19, color: Color(0xFFF58220)),
                                      ),
                                      title: Text(
                                        loc.name,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: AppTheme.primaryText(ctx),
                                        ),
                                      ),
                                      subtitle: loc.address.isNotEmpty
                                          ? Text(
                                              loc.address,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: AppTheme.mutedText(ctx),
                                              ),
                                            )
                                          : null,
                                      trailing: Icon(
                                        Icons.chevron_right_rounded,
                                        color: AppTheme.mutedText(ctx),
                                      ),
                                      onTap: () => Navigator.of(ctx).pop(loc),
                                    ),
                                    Divider(
                                      height: 1,
                                      color: AppTheme.subtleBorder(ctx),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );

    debounce?.cancel();
    searchCtrl.dispose();
    if (!mounted) return;

    if (requestedCurrentGps) {
      setState(() {
        _hasManualDeliveryLocation = false;
        _gpsNotice = null;
        _idempotencyKey = null;
      });
      if (widget.onDetectLiveGps != null) {
        await widget.onDetectLiveGps!();
      }
      await _discoverNearbyRestaurants(
        acquireGps: true,
        forceGpsOverride: true,
      );
      if (!mounted) return;
      setState(() {
        _deliveryAddressController.text =
            '$_deliveryAreaTitle, $_deliveryCityLabel';
      });
      unawaited(_refreshEstimate());
      return;
    }

    SriLankaLocation? finalPicked = picked;
    if (requestedMapPicker) {
      finalPicked = await _openSetDeliveryLocationOnMapPicker();
    }

    if (finalPicked != null && mounted) {
      setState(() {
        _hasManualDeliveryLocation = true;
        _gpsNotice = null;
        _syncLocationLabelsFrom(finalPicked!);
        _deliveryAddressController.text =
            '${finalPicked.name}, ${finalPicked.address}, $_deliveryCityLabel';
        _idempotencyKey = null;
      });
      widget.onDeliveryLocationChanged?.call(finalPicked);
      unawaited(_discoverNearbyRestaurants(acquireGps: false));
      unawaited(_refreshEstimate());
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncModalVisibility();
    final allMatchedResults = searchRestaurantsByFood(
      _searchController.text,
      _effectiveRestaurants,
      widget.foodItems,
      sortBy: _sortBy,
      cityFilter: 'All',
    );
    final matchedResults = _showFavoritesOnly
        ? allMatchedResults
            .where((m) => widget.favoriteRestaurantIds.contains(m.restaurant.id))
            .toList()
        : allMatchedResults;

    final totalCartUnits =
        widget.cart.fold<int>(0, (sum, i) => sum + i.quantity);

    final showFloatingCart = widget.cart.isNotEmpty &&
        !_showCheckoutModal &&
        !_showConfirmLocationMap &&
        !_showSaveAddressScreen &&
        _confirmedReceipt == null &&
        !_showCancelReasonsScreen;

    return Stack(
      children: [
        // MAIN FOOD HOME OR RESTAURANT MENU
        if (_activeRestaurant == null)
          _buildPickMeFoodHome(matchedResults)
        else
          _buildPickMeRestaurantMenu(_activeRestaurant!),

        // PICKME SEARCH OVERLAY (Recent Searches + Popular Categories + inline results)
        if (_showSearchOverlay) _buildPickMeSearchOverlay(matchedResults),

        // FLOATING TWO-TONE PICKME CART BAR
        if (showFloatingCart) _buildPickMeFloatingCartBar(totalCartUnits),

        // DISH CUSTOMIZATION MODAL (kept high-contrast & scrollable for 390x640 dark mode)
        if (_customizingFood != null) _buildCustomizationDialog(),

        // FULL-SCREEN PICKME "MY CART" CHECKOUT
        if (_showCheckoutModal) _buildPickMeCartScreen(),

        // CONFIRM YOUR LOCATION DRAGGABLE MAP
        if (_showConfirmLocationMap) _buildConfirmLocationMapScreen(),

        // SAVE YOUR ADDRESS DETAILS SCREEN
        if (_showSaveAddressScreen) _buildSaveAddressDetailsScreen(),

        // LIVE FOOD ORDER TRACKING SCREEN (4-step stepper + Cancel)
        if (_confirmedReceipt != null) _buildLiveOrderTrackingScreen(),

        // CANCELLATION REASONS SCREEN
        if (_showCancelReasonsScreen) _buildCancelReasonsScreen(),

        // TOP GREEN ORDER CANCELLED BANNER (PickMe Video 01:26)
        if (_cancelledBannerText != null)
          Positioned(
            top: 12,
            left: 16,
            right: 16,
            child: SafeArea(
              child: Material(
                color: const Color(0xFF0E9F6E),
                borderRadius: BorderRadius.circular(14),
                elevation: 6,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _cancelledBannerText!,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: () =>
                            setState(() => _cancelledBannerText = null),
                        child: const Icon(
                          Icons.close_rounded,
                          color: Colors.white70,
                          size: 18,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _sortChip(String label, RestaurantSortOption opt) {
    final active = _sortBy == opt;
    return InkWell(
      onTap: () {
        setState(() {
          _sortBy = opt;
        });
        unawaited(_discoverNearbyRestaurants());
      },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: active ? AppTheme.foodGreen : AppTheme.chipSurface(context),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: active ? Colors.white : AppTheme.secondaryText(context),
          ),
        ),
      ),
    );
  }

  Widget _buildCustomizationDialog() {
    final food = _customizingFood!;
    final unitPrice = calculateCustomizedFoodUnitPrice(
      food,
      _portion,
      _selectedAddons.map((a) => a.priceLKR).toList(),
    );

    final surface = AppTheme.cardSurface(context);
    final isDark = AppTheme.isDark(context);

    return GestureDetector(
      onTap: () => setState(() => _customizingFood = null),
      child: Container(
        color: Colors.black54,
        alignment: Alignment.bottomCenter,
        padding: EdgeInsets.fromLTRB(
            10, 24, 10, widget.onModalVisibilityChanged != null ? 16 : 88),
        child: GestureDetector(
          onTap: () {},
          child: Container(
            constraints: BoxConstraints(
              maxWidth: 480,
              maxHeight: (MediaQuery.sizeOf(context).height - 120).clamp(260.0, 620.0),
            ),
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(26),
              border: Border.all(
                color: isDark ? Colors.white.withValues(alpha: 0.14) : AppTheme.slate200,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black38,
                  blurRadius: 24,
                  offset: Offset(0, -4),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(26),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // FIXED HEADER
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                food.name,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                              Text(
                                food.description,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 11, color: AppTheme.mutedText(context)),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close, color: AppTheme.primaryText(context)),
                          onPressed: () {
                            setState(() {
                              _customizingFood = null;
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: AppTheme.subtleBorder(context)),

                  // SCROLLABLE CUSTOMIZATION OPTIONS
                  Flexible(
                    child: PrimaryScrollController.none(
                      child: Scrollbar(
                        controller: _customizeScrollController,
                        thumbVisibility: true,
                        child: SingleChildScrollView(
                          controller: _customizeScrollController,
                          primary: false,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [

              const SizedBox(height: 16),

              // 1. Portion
              Text(
                '1. Choose Portion Size',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.primaryText(context)),
              ),
              const SizedBox(height: 8),
              Row(
                children: ['Regular', 'Large'].map((p) {
                  final isSel = _portion == p;
                  final pPrice = food.priceLKR +
                      (p == 'Large' ? food.largePriceDeltaLKR : 0);
                  return Expanded(
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          _portion = p;
                        });
                      },
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isSel
                              ? (isDark
                                  ? AppTheme.foodGreen.withValues(alpha: 0.18)
                                  : const Color(0xFFECFDF5))
                              : AppTheme.cardSurface(context),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isSel
                                ? AppTheme.foodGreen
                                : AppTheme.subtleBorder(context),
                            width: isSel ? 2 : 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$p Portion',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: isSel
                                    ? AppTheme.foodGreen
                                    : AppTheme.primaryText(context),
                              ),
                            ),
                            Text(
                              'LKR ${formatLKR(pPrice)}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.secondaryText(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),

              const SizedBox(height: 14),

              // 2. Spice Level
              Text(
                '2. Spice Preference',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.primaryText(context)),
              ),
              const SizedBox(height: 8),
              Row(
                children: ['Mild', 'Medium Spicy', 'Sri Lankan Fiery'].map((sp) {
                  final isSel = _spiceLevel == sp;
                  return Expanded(
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          _spiceLevel = sp;
                        });
                      },
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 2.5),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: isSel
                              ? AppTheme.foodGreen
                              : AppTheme.chipSurface(context),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          sp,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: isSel
                                ? Colors.white
                                : AppTheme.primaryText(context),
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),

              // 3. Add-ons
              if (food.availableAddons.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  food.minAddons > 0 || food.maxAddons > 0
                      ? '3. Customizations (${food.minAddons > 0 ? "min ${food.minAddons}" : "optional"}${food.maxAddons > 0 ? ", max ${food.maxAddons}" : ""})'
                      : '3. Extra Customizations (Optional)',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryText(context)),
                ),
                const SizedBox(height: 8),
                Column(
                  children: food.availableAddons.map((addon) {
                    final isChecked =
                        _selectedAddons.any((a) => a.id == addon.id);
                    return InkWell(
                      onTap: () {
                        setState(() {
                          if (isChecked) {
                            _selectedAddons
                                .removeWhere((a) => a.id == addon.id);
                          } else {
                            _selectedAddons.add(addon);
                          }
                        });
                      },
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: isChecked
                              ? (isDark
                                  ? AppTheme.foodGreen.withValues(alpha: 0.18)
                                  : const Color(0xFFECFDF5))
                              : AppTheme.cardSurface(context),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isChecked
                                ? AppTheme.foodGreen
                                : AppTheme.subtleBorder(context),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                addon.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '+LKR ${addon.priceLKR}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.foodGreen,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],

              const SizedBox(height: 14),
              if (_customizeError != null) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: Text(
                    _customizeError!,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF991B1B),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],

              // Kitchen Instructions
              Text(
                'Special Kitchen Instructions',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.primaryText(context)),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _specialInstructionsController,
                style: const TextStyle(fontSize: 12),
                decoration: InputDecoration(
                  hintText: 'e.g. Extra gravy on the side, less oil...',
                  hintStyle:
                      const TextStyle(fontSize: 11, color: AppTheme.slate400),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: AppTheme.slate200),
                  ),
                ),
              ),

                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // PINNED BOTTOM ACTION BAR (ALWAYS VISIBLE)
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 8,
                          offset: const Offset(0, -3),
                        ),
                      ],
                      border: Border(
                        top: BorderSide(color: AppTheme.subtleBorder(context)),
                      ),
                    ),
                    child: ElevatedButton(
                      onPressed: _confirmAddToCart,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.foodGreen,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        elevation: 2,
                      ),
                      child: Text(
                        'Add to Cart · LKR ${formatLKR(unitPrice)}',
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

<<<<<<< HEAD
  Widget _buildCheckoutDialog() {
    final surface = AppTheme.cardSurface(context);
    final isDark = AppTheme.isDark(context);

    return Positioned.fill(
      child: Material(
        color: surface,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
                  // FIXED HEADER
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              const Icon(Icons.shopping_bag,
                                  size: 20, color: AppTheme.foodGreen),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'Order Summary & Checkout',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                    color: AppTheme.primaryText(context),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close, color: AppTheme.primaryText(context)),
                          onPressed: () {
                            setState(() {
                              _showCheckoutModal = false;
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: AppTheme.subtleBorder(context)),

                  // SCROLLABLE ORDER DETAILS, ADDRESS & PAYMENT OPTIONS
                  Expanded(
                    child: PrimaryScrollController.none(
                      child: Scrollbar(
                        controller: _checkoutScrollController,
                        thumbVisibility: true,
                        child: SingleChildScrollView(
                          controller: _checkoutScrollController,
                          primary: false,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [

              // Items
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Items from ${widget.cart.isNotEmpty ? widget.cart[0].restaurantName : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.secondaryText(context)),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      widget.onClearCart();
                      setState(() {
                        _showCheckoutModal = false;
                      });
                    },
                    icon: const Icon(Icons.delete_outline,
                        size: 14, color: Colors.red),
                    label: const Text(
                      'Clear Cart',
                      style: TextStyle(color: Colors.red, fontSize: 11),
                    ),
                  ),
                ],
              ),

              Column(
                children: widget.cart.map((item) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.softSurface(context),
                      borderRadius: BorderRadius.circular(12),
                      border:
                          Border.all(color: AppTheme.subtleBorder(context)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.foodItem.name,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                              Text(
                                '${item.portion} · ${item.spiceLevel}',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: AppTheme.mutedText(context),
                                ),
                              ),
                              Text(
                                'LKR ${formatLKR(item.unitTotalLKR * item.quantity)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.foodGreen,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Row(
                          children: [
                            IconButton(
                              icon: const Icon(Icons.remove, size: 16),
                              onPressed: () {
                                widget.onUpdateCartQuantity(
                                    item.cartItemId, -1);
                                _idempotencyKey = null;
                                unawaited(_refreshEstimate());
                              },
                            ),
                            Text(
                              '${item.quantity}',
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                            IconButton(
                              icon: const Icon(Icons.add, size: 16),
                              onPressed: () {
                                widget.onUpdateCartQuantity(
                                    item.cartItemId, 1);
                                _idempotencyKey = null;
                                unawaited(_refreshEstimate());
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),

              const SizedBox(height: 10),

              // Promo Voucher Selection (only admin-approved, within radius & cap)
              Text(
                'Promotional Discount Voucher',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.primaryText(context)),
              ),
              const SizedBox(height: 6),
              Builder(
                builder: (context) {
                  final eligibleFoodOffers = widget.offers
                      .where((o) =>
                          o.category == 'Restaurants' &&
                          isOfferEligibleForCustomer(
                            o,
                            userLat: _activeDeliveryLat,
                            userLng: _activeDeliveryLng,
                          ))
                      .toList();
                  if (eligibleFoodOffers.isEmpty) {
                    return Text(
                      'No active vouchers in your area right now.',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTheme.mutedText(context),
                      ),
                    );
                  }
                  return SizedBox(
                    height: 32,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: eligibleFoodOffers.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (context, idx) {
                        final off = eligibleFoodOffers[idx];
                        final isApplied = widget.appliedOffer?.id == off.id;
                        return InkWell(
                          onTap: () {
                            widget.onApplyOffer(isApplied ? null : off);
                            _idempotencyKey = null;
                            unawaited(_refreshEstimate());
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: isApplied
                                  ? (isDark
                                      ? AppTheme.foodGreen
                                          .withValues(alpha: 0.18)
                                      : const Color(0xFFECFDF5))
                                  : AppTheme.cardSurface(context),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: isApplied
                                    ? AppTheme.foodGreen
                                    : AppTheme.subtleBorder(context),
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '${off.promoCode} (${off.discountLabel})',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: isApplied
                                    ? AppTheme.foodGreen
                                    : AppTheme.secondaryText(context),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),

              const SizedBox(height: 12),

              // PickMe-style "Delivering to:" / Set Location on Map Button
              InkWell(
                key: const ValueKey('food_checkout_choose_location_btn'),
                onTap: _openDeliveryLocationSearchModal,
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.softSurface(context),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.subtleBorder(context)),
                  ),
                  child: Row(
                    children: [
                      const CircleAvatar(
                        radius: 18,
                        backgroundColor: Color(0xFFFFF3E0),
                        child: Icon(
                          Icons.location_on_rounded,
                          size: 20,
                          color: Color(0xFFF58220),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Delivering to:',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _deliveryAddressController.text.trim().isNotEmpty
                                  ? _deliveryAddressController.text.trim()
                                  : 'Choose delivery location on map',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.secondaryText(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 5),
                        decoration: BoxDecoration(
                          color: AppTheme.foodGreen.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.map_outlined,
                                size: 14, color: AppTheme.foodGreen),
                            SizedBox(width: 4),
                            Text(
                              'Map',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.foodGreen,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: AppTheme.mutedText(context),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _phoneController,
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.primaryText(context),
                ),
                decoration: InputDecoration(
                  labelText: 'Contact Phone Number',
                  labelStyle: TextStyle(
                    fontSize: 11,
                    color: AppTheme.secondaryText(context),
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),

              const SizedBox(height: 12),

              // Payment Method (high-contrast in Light, Dark & Glass Appearance modes)
              Text(
                'Payment Method',
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.primaryText(context)),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  'Card (PayHere)',
                  'LankaPay QR',
                  'Cash on Delivery',
                ].map((pm) {
                  final isSel = _paymentMethod == pm;
                  return ChoiceChip(
                    label: Text(
                      pm,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isSel
                            ? (isDark ? Colors.white : const Color(0xFF0F3D8A))
                            : AppTheme.primaryText(context),
                      ),
                    ),
                    selected: isSel,
                    checkmarkColor:
                        isDark ? Colors.white : const Color(0xFF0F3D8A),
                    backgroundColor: isDark
                        ? Colors.white.withValues(alpha: 0.10)
                        : const Color(0xFFF1F5F9),
                    selectedColor: isDark
                        ? AppTheme.primaryBlue.withValues(alpha: 0.45)
                        : const Color(0xFFDBEAFE),
                    side: BorderSide(
                      color: isSel
                          ? AppTheme.primaryBlue
                          : AppTheme.subtleBorder(context),
                    ),
                    onSelected: (val) {
                      if (val) {
                        setState(() {
                          _paymentMethod = pm;
                        });
                      }
                    },
                  );
                }).toList(),
              ),

              const SizedBox(height: 12),

              if (_isEstimating) ...[
                const LinearProgressIndicator(
                  minHeight: 2,
                  color: AppTheme.foodGreen,
                ),
                const SizedBox(height: 8),
              ],

              if (_checkoutError != null) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: Text(
                    _checkoutError!,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF991B1B),
                    ),
                  ),
                ),
              ],

                  ],
                ),
              ),
            ),
            ),
            ),

            // PINNED BOTTOM ACTION BAR (ALWAYS VISIBLE & NEVER CUT OFF)
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
              decoration: BoxDecoration(
                color: AppTheme.cardSurface(context),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 10,
                    offset: const Offset(0, -3),
                  ),
                ],
                border: Border(
                  top: BorderSide(color: AppTheme.subtleBorder(context)),
                ),
              ),
              child: ElevatedButton(
                key: const ValueKey('food_checkout_review_btn'),
                onPressed:
                    _isProcessingPayment ? null : _openBookingConfirmation,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.foodGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  elevation: 2,
                ),
                child: _isProcessingPayment
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : Text(
                        'Review & Pay LKR ${formatLKR(_effectiveFinalPayableLKR)}',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }

  Widget _buildFoodConfirmationStep() {
    final rest = _cartRestaurant;
    final restName = rest?.name ??
        (widget.cart.isNotEmpty ? widget.cart.first.restaurantName : 'Restaurant');
    final restCity = rest != null ? '${rest.city} · Est. ${rest.prepTimeMins} mins prep' : null;
    final totalUnits = widget.cart.fold<int>(0, (s, c) => s + c.quantity);

    return BookingConfirmationScreen(
      serviceLabel: 'Food Delivery',
      accentColor: AppTheme.foodGreen,
      serviceIcon: Icons.fastfood_rounded,
      headline: restName,
      subheadline:
          restCity ?? '$totalUnits item${totalUnits == 1 ? '' : 's'} ready to order',
      routeAndDetailRows: [
        if (rest != null)
          ConfirmationDetailRow(
            icon: Icons.storefront_rounded,
            iconColor: AppTheme.foodGreen,
            label: 'RESTAURANT PICKUP',
            value: rest.name,
            subtitle: rest.city,
          ),
        ConfirmationDetailRow(
          icon: Icons.location_on_rounded,
          iconColor: AppTheme.primaryBlue,
          label: 'DELIVERY ADDRESS',
          value: _deliveryAddressController.text.trim(),
          subtitle: _phoneController.text.trim().isNotEmpty
              ? 'Contact: ${_phoneController.text.trim()}'
              : null,
        ),
      ],
      itemRows: widget.cart.map((c) {
        final addonsText = c.selectedAddons.isNotEmpty
            ? ' · +${c.selectedAddons.map((a) => a.label).join(', ')}'
            : '';
        return ConfirmationLineItem(
          title: '${c.quantity}x ${c.foodItem.name}',
          subtitle: '${c.portion} · ${c.spiceLevel}$addonsText',
          amountText: 'LKR ${formatLKR(c.unitTotalLKR * c.quantity)}',
        );
      }).toList(),
      fareRows: [
        ConfirmationLineItem(
          title: 'Food Items Subtotal',
          amountText: 'LKR ${formatLKR(_effectiveSubtotalLKR)}',
        ),
        if (_effectiveDiscountLKR > 0)
          ConfirmationLineItem(
            title: 'Promo Discount (${widget.appliedOffer?.promoCode ?? ''})',
            amountText: '-LKR ${formatLKR(_effectiveDiscountLKR)}',
            isDiscount: true,
          ),
        ConfirmationLineItem(
          title: 'Delivery Fee',
          amountText: 'LKR ${formatLKR(_deliveryFeeLKR)}',
        ),
        if (_serviceFeeLKR > 0)
          ConfirmationLineItem(
            title: 'Platform Service Fee',
            amountText: 'LKR ${formatLKR(_serviceFeeLKR)}',
          ),
      ],
      totalAmountText: 'LKR ${formatLKR(_effectiveFinalPayableLKR)}',
      paymentMethod: _paymentMethod,
      savingsPreviewText:
          '+${widget.savingsPct.round()}% Savings Credit: LKR $_effectiveSavingsLKR added to your Savings Wallet.',
      errorText: _checkoutError,
      isSubmitting: _isProcessingPayment,
      onGoBack: () {
        if (!_isProcessingPayment) {
          setState(() => _showBookingConfirmation = false);
        }
      },
      onConfirmBooking: _handlePlaceOrder,
    );
  }

  Widget _buildReceiptDialog() {
    final r = _confirmedReceipt!;
    final isDark = AppTheme.isDark(context);
    return Container(
      color: Colors.black54,
      alignment: Alignment.center,
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 88),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppTheme.cardSurface(context),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppTheme.subtleBorder(context)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.check_circle,
                        size: 22, color: AppTheme.foodGreen),
                    const SizedBox(width: 8),
                    Text(
                      'Order Confirmed!',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    setState(() {
                      _confirmedReceipt = null;
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Booking ID: ${r.id}',
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.primaryBlue),
            ),
            Text(
              'Restaurant: ${r.title}',
              style: TextStyle(
                  fontSize: 12, color: AppTheme.secondaryText(context)),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.softSurface(context),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.subtleBorder(context)),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Food Subtotal',
                          style: TextStyle(fontSize: 11)),
                      Text('LKR ${formatLKR(r.subtotalLKR)}',
                          style: const TextStyle(
                              fontSize: 11, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Delivery Fee',
                          style: TextStyle(fontSize: 11)),
                      Text('LKR ${formatLKR(r.deliveryOrServiceFeeLKR)}',
                          style: const TextStyle(
                              fontSize: 11, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  if (r.serviceFeeLKR > 0) ...[
                    const SizedBox(height: 3),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Platform Service Fee',
                            style: TextStyle(fontSize: 11)),
                        Text(
                          'LKR ${formatLKR(r.serviceFeeLKR)}',
                          style: const TextStyle(
                              fontSize: 11, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ],
                  if (r.discountLKR > 0) ...[
                    const SizedBox(height: 3),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Discount',
                            style: TextStyle(
                                fontSize: 11, color: AppTheme.foodGreen)),
                        Text('-LKR ${formatLKR(r.discountLKR)}',
                            style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.foodGreen)),
                      ],
                    ),
                  ],
                  const Divider(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Total Paid',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w900)),
                      Text('LKR ${formatLKR(r.totalPaidLKR)}',
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w900)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isDark
                    ? AppTheme.foodGreen.withValues(alpha: 0.16)
                    : const Color(0xFFF0FDF4),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.stars, size: 18, color: AppTheme.foodGreen),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '+LKR ${r.savingsEarnedLKR} Credited to Savings Wallet (${widget.savingsPct.round()}% of Delivery Fee)',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.foodGreen,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            ElevatedButton(
              onPressed: () {
                setState(() {
                  _confirmedReceipt = null;
                });
                widget.onGoToActivity();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text('Track Live in Activity Hub →'),
            ),
          ],
        ),
      ),
    );
  }
=======
>>>>>>> 0719736e33b1d87e4f7aefc8ffa4542e586dde9c
}
