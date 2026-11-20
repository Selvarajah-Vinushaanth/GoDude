import 'dart:async';
import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../types/godude.dart';
import '../theme/app_theme.dart';
import '../utils/calculations.dart';
import '../components/glass_ui.dart';
import '../components/visual_assets.dart';

class HomeView extends StatefulWidget {
  final SriLankaLocation currentLocation;
  final List<SriLankaLocation> locations;
  final ApiClient? apiClient;
  final ValueChanged<String> onSelectLocation;
  final ValueChanged<SriLankaLocation>? onSelectSearchedLocation;
  final VoidCallback? onDetectLiveGps;
  final List<Restaurant> restaurants;
  final List<FoodItem> foodItems;
  final List<ActivityBooking> activeBookings;
  final int totalBalanceLKR;
  final int currentMonthSavedLKR;
  final List<PromotionalOffer> offers;
  final List<String> bookmarkedIds;
  final ValueChanged<String> onToggleBookmark;
  final Function(
    ActiveServiceView service, {
    String? foodQuery,
    String? restaurantId,
    String? pickDropMode,
    bool? isParcel,
  }) onOpenService;
  final ValueChanged<MainTab> onNavigateTab;
  final ValueChanged<PromotionalOffer> onApplyOfferCode;

  const HomeView({
    super.key,
    required this.currentLocation,
    required this.locations,
    this.apiClient,
    required this.onSelectLocation,
    this.onSelectSearchedLocation,
    this.onDetectLiveGps,
    required this.restaurants,
    this.foodItems = const [],
    required this.activeBookings,
    required this.totalBalanceLKR,
    required this.currentMonthSavedLKR,
    required this.offers,
    required this.bookmarkedIds,
    required this.onToggleBookmark,
    required this.onOpenService,
    required this.onNavigateTab,
    required this.onApplyOfferCode,
  });

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _locationSearchController = TextEditingController();
  bool _showLocationPicker = false;
  bool _isSearchingLocations = false;
  List<SriLankaLocation> _locationSuggestions = [];
  Timer? _locationSearchDebounce;
  int _activeBannerIdx = 0;
  List<Restaurant>? _dynamicNearbyRestaurants;
  List<Restaurant>? _dynamicTrendingRestaurants;

  @override
  void initState() {
    super.initState();
    if (widget.apiClient != null) {
      unawaited(_refreshRestaurantSections());
    }
  }

  @override
  void didUpdateWidget(covariant HomeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentLocation.lat != widget.currentLocation.lat ||
        oldWidget.currentLocation.lng != widget.currentLocation.lng) {
      if (widget.apiClient != null) {
        unawaited(_refreshRestaurantSections());
      }
    }
    if (oldWidget.restaurants != widget.restaurants) {
      _mergeRealtimeRestaurants();
    }
  }

  void _mergeRealtimeRestaurants() {
    final latestById = {for (final r in widget.restaurants) r.id: r};
    List<Restaurant>? mergeList(List<Restaurant>? source) {
      if (source == null) return null;
      return source.map((s) {
        final fresh = latestById[s.id];
        if (fresh == null) return s;
        return Restaurant(
          id: s.id,
          name: fresh.name,
          tagline: fresh.tagline,
          city: fresh.city,
          address: fresh.address,
          lat: fresh.lat,
          lng: fresh.lng,
          rating: fresh.rating,
          reviewCount: fresh.reviewCount,
          deliveryTimeMins: s.deliveryTimeMins,
          deliveryFeeLKR: s.deliveryFeeLKR,
          distanceKm: s.distanceKm,
          isOpen: fresh.isOpen,
          storeStatus: fresh.storeStatus,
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
    }

    _dynamicNearbyRestaurants = mergeList(_dynamicNearbyRestaurants);
    _dynamicTrendingRestaurants = mergeList(_dynamicTrendingRestaurants);
  }

  Future<void> _refreshRestaurantSections() async {
    final api = widget.apiClient;
    if (api == null) return;
    try {
      final results = await Future.wait([
        api.fetchDiscoverableRestaurants(
          lat: widget.currentLocation.lat,
          lng: widget.currentLocation.lng,
          sortBy: 'distance',
          includeClosed: true,
        ),
        api.fetchDiscoverableRestaurants(
          sortBy: 'rating',
          includeClosed: true,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _dynamicNearbyRestaurants = results[0];
        _dynamicTrendingRestaurants = results[1];
      });
    } catch (_) {}
  }

  void _onLocationQueryChanged(String raw) {
    _locationSearchDebounce?.cancel();
    final q = raw.trim();
    if (q.isEmpty) {
      setState(() {
        _locationSuggestions = [];
        _isSearchingLocations = false;
      });
      return;
    }
    setState(() => _isSearchingLocations = true);
    _locationSearchDebounce = Timer(const Duration(milliseconds: 220), () async {
      try {
        if (widget.apiClient != null) {
          final found = await widget.apiClient!.searchLocations(q);
          if (!mounted) return;
          setState(() {
            _locationSuggestions = found;
            _isSearchingLocations = false;
          });
        } else {
          final lower = q.toLowerCase();
          final localMatches = widget.locations
              .where((l) =>
                  l.name.toLowerCase().contains(lower) ||
                  l.address.toLowerCase().contains(lower) ||
                  l.city.toLowerCase().contains(lower))
              .toList();
          if (!mounted) return;
          setState(() {
            _locationSuggestions = localMatches;
            _isSearchingLocations = false;
          });
        }
      } catch (_) {
        if (mounted) setState(() => _isSearchingLocations = false);
      }
    });
  }

  Set<String> get _openRestaurantIds => widget.restaurants
      .where((r) => r.isOpen)
      .map((r) => r.id)
      .toSet();

  List<String> get _quickFoodSearches {
    final openIds = _openRestaurantIds;
    final fromDb = widget.foodItems
        .where((f) => openIds.contains(f.restaurantId) && f.name.isNotEmpty)
        .map((f) => f.name)
        .toSet()
        .take(8)
        .toList();
    if (fromDb.isNotEmpty) return fromDb;
    return widget.restaurants
        .where((r) => r.isOpen)
        .expand((r) => r.cuisineTags)
        .where((t) => t.isNotEmpty)
        .toSet()
        .take(8)
        .toList();
  }

  @override
  void dispose() {
    _locationSearchDebounce?.cancel();
    _locationSearchController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _handleSearchSubmit() {
    final q = _searchController.text.trim();
    if (q.isEmpty) {
      widget.onOpenService(ActiveServiceView.foods);
      return;
    }
    final lower = q.toLowerCase();
    if (lower.contains('ride') ||
        lower.contains('tuk') ||
        lower.contains('car') ||
        lower.contains('bike') ||
        lower.contains('drop')) {
      widget.onOpenService(
        ActiveServiceView.pickdrop,
        pickDropMode: 'p2p',
        isParcel: false,
      );
    } else if (lower.contains('parcel') ||
        lower.contains('package') ||
        lower.contains('courier')) {
      widget.onOpenService(
        ActiveServiceView.pickdrop,
        pickDropMode: 'p2p',
        isParcel: true,
      );
    } else if (lower.contains('save') ||
        lower.contains('saving') ||
        lower.contains('donate')) {
      widget.onOpenService(ActiveServiceView.savings);
    } else {
      widget.onOpenService(ActiveServiceView.foods, foodQuery: q);
    }
  }

  @override
  Widget build(BuildContext context) {
    const monthlyTargetLKR = 5000;
    final monthlyProgressPct = (widget.currentMonthSavedLKR / monthlyTargetLKR * 100)
        .clamp(0.0, 100.0)
        .toInt();

    final trending = List<Restaurant>.from(
      _dynamicTrendingRestaurants ?? widget.restaurants,
    )..sort((a, b) {
        if (a.isOpen != b.isOpen) return a.isOpen ? -1 : 1;
        return b.rating.compareTo(a.rating);
      });
    final allRestaurants = List<Restaurant>.from(widget.restaurants)
      ..sort((a, b) {
        if (a.isOpen != b.isOpen) return a.isOpen ? -1 : 1;
        return b.rating.compareTo(a.rating);
      });
    final favoriteRestaurants = allRestaurants
        .where((r) => widget.bookmarkedIds.contains(r.id))
        .toList();
    final trendingTopIds = trending.take(4).map((r) => r.id).toSet();
    final rawNearby = List<Restaurant>.from(
      _dynamicNearbyRestaurants ?? widget.restaurants,
    )..sort((a, b) {
        if (a.isOpen != b.isOpen) return a.isOpen ? -1 : 1;
        return a.distanceKm.compareTo(b.distanceKm);
      });
    final nearbyRestaurants =
        rawNearby.where((r) => !trendingTopIds.contains(r.id)).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // STICKY TOP FROSTED NAVY HEADER
          GlassHeroHeader(
            glowColor: AppTheme.skyBlue,
            gradientColors: const [
              Color(0xFF061224),
              Color(0xFF0A1D3D),
              Color(0xFF0F2B56),
            ],
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                  // Top Row: Brand Logo, SL Pill, Wallet Balance, Profile Button
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const GoDudeBrandLogo(size: 'sm'),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Text(
                                  'Sri Lanka',
                                  style: TextStyle(
                                    color: AppTheme.skyBlue,
                                    fontSize: 9,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                        children: [
                          const LanguageSwitcherChip(darkBackground: true),
                          const SizedBox(width: 6),
                          // Quick Wallet Pill
                          InkWell(
                            onTap: () => widget.onOpenService(ActiveServiceView.savings),
                            borderRadius: BorderRadius.circular(20),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.2)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.account_balance_wallet,
                                      size: 15, color: AppTheme.savingsOrangeLight),
                                  const SizedBox(width: 5),
                                  Text(
                                    'LKR ${formatLKR(widget.totalBalanceLKR)}',
                                    style: const TextStyle(
                                      color: AppTheme.foodYellow,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Profile Button
                          InkWell(
                            onTap: () => widget.onNavigateTab(MainTab.profile),
                            borderRadius: BorderRadius.circular(16),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: AppTheme.slate800,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: AppTheme.skyBlue.withValues(alpha: 0.5),
                                ),
                              ),
                              child: const Icon(
                                Icons.person_outline,
                                color: AppTheme.skyBlue,
                                size: 18,
                              ),
                            ),
                          ),
                        ],
                        ),
                      ),
                    ),
                  ],
                ),

                  const SizedBox(height: 12),

                  // Deliver to location selector
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _showLocationPicker = !_showLocationPicker;
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Row(
                            children: [
                              const Icon(Icons.location_on,
                                  size: 16, color: AppTheme.skyBlue),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  '${LocaleController.instance.tr('deliver_to')}: ',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppTheme.slate300,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                              const Icon(
                                Icons.search_rounded,
                                size: 15,
                                color: AppTheme.skyBlue,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  widget.currentLocation.name
                                      .split('·')[0]
                                      .trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: AppTheme.foodGreen.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Row(
                          children: [
                            Text(
                              '● ',
                              style: TextStyle(
                                  color: Color(0xFF4ADE80), fontSize: 8),
                            ),
                            Text(
                              'GPS Active',
                              style: TextStyle(
                                color: Color(0xFF86EFAC),
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  // Live search-based location selector (no predefined dropdown list)
                  if (_showLocationPicker) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.slate900,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                            color: AppTheme.skyBlue.withValues(alpha: 0.35)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.search_rounded,
                                      size: 14, color: AppTheme.skyBlue),
                                  SizedBox(width: 5),
                                  Text(
                                    'Search Sri Lanka Location',
                                    style: TextStyle(
                                      color: AppTheme.skyBlue,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (widget.onDetectLiveGps != null)
                                    TextButton.icon(
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        foregroundColor: const Color(0xFF86EFAC),
                                      ),
                                      onPressed: () {
                                        widget.onDetectLiveGps!();
                                        setState(() {
                                          _showLocationPicker = false;
                                          _locationSearchController.clear();
                                          _locationSuggestions = [];
                                        });
                                      },
                                      icon: const Icon(Icons.my_location,
                                          size: 13),
                                      label: Text(
                                        LocaleController.instance
                                            .tr('use_live_gps'),
                                        style: const TextStyle(fontSize: 10),
                                      ),
                                    ),
                                  const SizedBox(width: 4),
                                  IconButton(
                                    constraints: const BoxConstraints(),
                                    padding: EdgeInsets.zero,
                                    icon: const Icon(Icons.close,
                                        size: 16, color: Colors.white70),
                                    onPressed: () {
                                      setState(() {
                                        _showLocationPicker = false;
                                        _locationSearchController.clear();
                                        _locationSuggestions = [];
                                      });
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Container(
                            height: 38,
                            decoration: BoxDecoration(
                              color: AppTheme.slate800,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: AppTheme.skyBlue.withValues(alpha: 0.3),
                              ),
                            ),
                            child: TextField(
                              controller: _locationSearchController,
                              autofocus: true,
                              onChanged: _onLocationQueryChanged,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                              decoration: InputDecoration(
                                filled: false,
                                hintText:
                                    'Type street, town, landmark or city...',
                                hintStyle: const TextStyle(
                                  color: AppTheme.slate400,
                                  fontSize: 11,
                                ),
                                prefixIcon: const Icon(
                                  Icons.search_rounded,
                                  size: 17,
                                  color: AppTheme.skyBlue,
                                ),
                                suffixIcon: _locationSearchController
                                        .text.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.clear,
                                            size: 15, color: Colors.white54),
                                        onPressed: () {
                                          _locationSearchController.clear();
                                          _onLocationQueryChanged('');
                                        },
                                      )
                                    : null,
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 9),
                              ),
                            ),
                          ),
                          if (_isSearchingLocations)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 10),
                              child: Center(
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppTheme.skyBlue,
                                  ),
                                ),
                              ),
                            )
                          else if (_locationSuggestions.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 180),
                              child: ListView.builder(
                                shrinkWrap: true,
                                itemCount: _locationSuggestions.length,
                                itemBuilder: (context, idx) {
                                  final loc = _locationSuggestions[idx];
                                  return InkWell(
                                    onTap: () {
                                      if (widget.onSelectSearchedLocation !=
                                          null) {
                                        widget.onSelectSearchedLocation!(loc);
                                      } else {
                                        widget.onSelectLocation(loc.id);
                                      }
                                      setState(() {
                                        _showLocationPicker = false;
                                        _locationSearchController.clear();
                                        _locationSuggestions = [];
                                      });
                                    },
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 8),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.place_rounded,
                                              size: 15,
                                              color: AppTheme.skyBlue),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  loc.name,
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                                Text(
                                                  loc.address,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    color: AppTheme.slate400,
                                                    fontSize: 10,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Text(
                                            loc.city,
                                            style: const TextStyle(
                                              color: AppTheme.skyBlue,
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ] else if (_locationSearchController.text
                              .trim()
                              .isNotEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                'No matching locations found. Try another town or street.',
                                style: TextStyle(
                                    color: Colors.white54, fontSize: 11),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 12),

                  // Search bar
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 40,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: TextField(
                            controller: _searchController,
                            onSubmitted: (_) => _handleSearchSubmit(),
                            style: const TextStyle(
                              color: AppTheme.slate900,
                              fontSize: 12,
                            ),
                            decoration: const InputDecoration(
                              filled: false,
                              hintText: 'Search for food, rides, packages...',
                              hintStyle: TextStyle(
                                color: AppTheme.slate400,
                                fontSize: 11,
                              ),
                              prefixIcon: Icon(Icons.search,
                                  size: 18, color: AppTheme.slate400),
                              border: InputBorder.none,
                              contentPadding: EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 10),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GlassPressScale(
                        onTap: _handleSearchSubmit,
                        child: Tooltip(
                          message: 'Search',
                          child: Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [
                                  AppTheme.skyBlue,
                                  AppTheme.primaryBlue
                                ],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: AppTheme.primaryBlue
                                      .withValues(alpha: 0.35),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            alignment: Alignment.center,
                            child: const Icon(
                              Icons.search_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
          ),

          // MAIN BODY CONTENT
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 2x2 CORE SERVICES GRID
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio:
                      MediaQuery.sizeOf(context).width < 360 ? 1.02 : 1.32,
                  children: [
                    // Card 1: Food Delivery (Green)
                    _buildServiceCard(
                      gradient: const [
                        Color(0xFF16A34A),
                        Color(0xFF22C55E),
                        Color(0xFF84CC16),
                      ],
                      title: LocaleController.instance.tr('service_food'),
                      actionLabel:
                          '${LocaleController.instance.tr('service_food_sub')} →',
                      icon: Icons.restaurant,
                      onTap: () => widget.onOpenService(ActiveServiceView.foods),
                      darkText: true,
                    ),

                    // Card 2: Pick & Drop (Blue)
                    _buildServiceCard(
                      gradient: const [
                        Color(0xFF0284C7),
                        Color(0xFF2563EB),
                        Color(0xFF1D4ED8),
                      ],
                      title: LocaleController.instance.tr('service_pickdrop'),
                      actionLabel:
                          '${LocaleController.instance.tr('service_pickdrop_sub')} →',
                      icon: Icons.local_shipping,
                      onTap: () => widget.onOpenService(
                        ActiveServiceView.pickdrop,
                        pickDropMode: 'p2p',
                        isParcel: true,
                      ),
                    ),

                    // Card 3: Ride Booking (Navy)
                    _buildServiceCard(
                      gradient: const [
                        Color(0xFF091931),
                        Color(0xFF0F294A),
                        Color(0xFF1E3A8A),
                      ],
                      title: LocaleController.instance.tr('service_ride'),
                      actionLabel:
                          '${LocaleController.instance.tr('service_ride_sub')} →',
                      icon: Icons.directions_car,
                      onTap: () => widget.onOpenService(
                        ActiveServiceView.pickdrop,
                        pickDropMode: 'p2p',
                        isParcel: false,
                      ),
                    ),

                    // Card 4: Savings & Deals (Orange)
                    _buildServiceCard(
                      gradient: const [
                        Color(0xFFEA580C),
                        Color(0xFFF97316),
                        Color(0xFFFB923C),
                      ],
                      title: LocaleController.instance.tr('service_savings'),
                      actionLabel:
                          '${LocaleController.instance.tr('service_savings_sub')} →',
                      icon: Icons.savings,
                      onTap: () => widget.onOpenService(ActiveServiceView.savings),
                    ),
                  ],
                ),

                const SizedBox(height: 20),

                // Quick Food Search Chips
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        'Search Sri Lankan Dishes',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () => widget.onOpenService(ActiveServiceView.foods),
                      child: const Text(
                        'All Menus',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primaryBlue,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_quickFoodSearches.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 34,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _quickFoodSearches.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, idx) {
                        final dish = _quickFoodSearches[idx];
                        return InkWell(
                          onTap: () => widget.onOpenService(
                            ActiveServiceView.foods,
                            foodQuery: dish,
                          ),
                          borderRadius: BorderRadius.circular(17),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              color: AppTheme.cardSurface(context),
                              borderRadius: BorderRadius.circular(17),
                              border: Border.all(
                                  color: AppTheme.subtleBorder(context)),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x06000000),
                                  blurRadius: 4,
                                  offset: Offset(0, 1),
                                ),
                              ],
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              dish,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],

                const SizedBox(height: 20),

                // Promotional Carousel Banner
                if (widget.offers.isNotEmpty) ...[
                  Builder(
                    builder: (context) {
                      final offer = widget.offers[_activeBannerIdx % widget.offers.length];
                      return GlassCard(
                        padding: const EdgeInsets.all(16),
                        borderRadius: 24,
                        gradientColors: const [
                          Color(0xFF0A0D18),
                          Color(0xFF0F1B33),
                          Color(0xFF421C06),
                        ],
                        borderColor: AppTheme.savingsGold.withValues(alpha: 0.25),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    offer.businessName.toUpperCase(),
                                    style: const TextStyle(
                                      color: Color(0xFF4ADE80),
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    offer.title,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    offer.description,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFD6D3D1),
                                      fontSize: 11,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  ElevatedButton(
                                    onPressed: () {
                                      widget.onApplyOfferCode(offer);
                                      widget.onOpenService(
                                        ActiveServiceView.foods,
                                      );
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF10B981),
                                      foregroundColor: Colors.black,
                                      elevation: 0,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14, vertical: 8),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                    child: Text(
                                      'Claim ${offer.discountLabel}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: SizedBox(
                                width: 85,
                                height: 85,
                                child: FoodIllustration(
                                  type: _activeBannerIdx == 0
                                      ? 'kottu'
                                      : _activeBannerIdx == 1
                                          ? 'biriyani'
                                          : 'cheese_kottu',
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),

                  // Dots Indicator
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(3, (idx) {
                      final isSel = idx == _activeBannerIdx;
                      return InkWell(
                        onTap: () {
                          setState(() {
                            _activeBannerIdx = idx;
                          });
                        },
                        child: Container(
                          width: isSel ? 20 : 6,
                          height: 6,
                          margin: const EdgeInsets.symmetric(horizontal: 2.5),
                          decoration: BoxDecoration(
                            color: isSel
                                ? AppTheme.primaryBlue
                                : AppTheme.slate300,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      );
                    }),
                  ),
                ],

                const SizedBox(height: 20),

                // Simultaneous Active Bookings Status Bar
                if (widget.activeBookings.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      borderRadius: BorderRadius.circular(20),
                      border:
                          Border.all(color: AppTheme.subtleBorder(context)),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x06000000),
                          blurRadius: 10,
                          offset: Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  const Icon(Icons.navigation,
                                      size: 16, color: AppTheme.primaryBlue),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Active Live Bookings (${widget.activeBookings.length})',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w900,
                                        color: AppTheme.primaryText(context),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            InkWell(
                              onTap: () => widget.onNavigateTab(MainTab.activity),
                              child: const Text(
                                'Track Live →',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.primaryBlue,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Column(
                          children: widget.activeBookings.take(2).map((booking) {
                            return InkWell(
                              onTap: () => widget.onNavigateTab(MainTab.activity),
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppTheme.softSurface(context),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                      color: AppTheme.subtleBorder(context)),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            booking.title,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                              color: AppTheme.primaryText(
                                                  context),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${booking.id} · ${booking.status} · +LKR ${booking.savingsEarnedLKR} Saved',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: AppTheme.slate500,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          'ETA ${booking.etaMins}m',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w900,
                                            color: AppTheme.primaryBlue,
                                          ),
                                        ),
                                        const Text(
                                          'Map View →',
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: AppTheme.slate500,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                ],

                // 1. DEDICATED FAVORITES SECTION (Separate from Trending Near You & Nearby)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.favorite_rounded,
                          size: 18,
                          color: Color(0xFFEF4444),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Favorites',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                      ],
                    ),
                    InkWell(
                      onTap: () => widget.onOpenService(ActiveServiceView.foods),
                      child: Text(
                        favoriteRestaurants.isEmpty
                            ? 'Explore →'
                            : 'Saved (${favoriteRestaurants.length}) →',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFFEF4444),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (favoriteRestaurants.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppTheme.subtleBorder(context)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.favorite_border_rounded,
                          size: 20,
                          color: Color(0xFFEF4444),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Tap the heart icon on any restaurant to keep your personal favorites here.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.mutedText(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  SizedBox(
                    height: 110,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: favoriteRestaurants.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (context, idx) {
                        final fav = favoriteRestaurants[idx];
                        return InkWell(
                          onTap: () => widget.onOpenService(
                            ActiveServiceView.foods,
                            restaurantId: fav.id,
                          ),
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
                            width: 230,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppTheme.cardSurface(context),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: const Color(0xFFEF4444)
                                    .withValues(alpha: 0.25),
                              ),
                            ),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: SizedBox(
                                    width: 58,
                                    height: 58,
                                    child: FoodIllustration(
                                      type: fav.illustrationType,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              fav.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.primaryText(
                                                    context),
                                              ),
                                            ),
                                          ),
                                          InkWell(
                                            onTap: () =>
                                                widget.onToggleBookmark(fav.id),
                                            child: const Icon(
                                              Icons.favorite_rounded,
                                              size: 16,
                                              color: Color(0xFFEF4444),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: fav.isOpen
                                                  ? const Color(0xFFDCFCE7)
                                                  : const Color(0xFFFEE2E2),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              fav.isOpen ? 'Open' : 'Closed',
                                              style: TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.w900,
                                                color: fav.isOpen
                                                    ? const Color(0xFF166534)
                                                    : const Color(0xFF991B1B),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          const Icon(
                                            Icons.star,
                                            size: 12,
                                            color: Color(0xFFFBBF24),
                                          ),
                                          const SizedBox(width: 2),
                                          Text(
                                            fav.rating.toStringAsFixed(1),
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                              color:
                                                  AppTheme.primaryText(context),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${fav.deliveryTimeMins} mins · LKR ${fav.deliveryFeeLKR}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: AppTheme.mutedText(context),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 20),

                // 2. DEDICATED TRENDING NEAR YOU SECTION
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Trending Near You',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                          Text(
                            'Top-rated Sri Lankan restaurants in ${widget.currentLocation.city}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.mutedText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () => widget.onOpenService(ActiveServiceView.foods),
                      child: Text(
                        'See All (${allRestaurants.length})',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primaryBlue,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Trending Restaurant Cards
                if (trending.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      borderRadius: BorderRadius.circular(18),
                      border:
                          Border.all(color: AppTheme.subtleBorder(context)),
                    ),
                    child: Text(
                      'No partner restaurants live yet. Restaurants registered in GO dUDe Partner appear here automatically.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12, color: AppTheme.mutedText(context)),
                    ),
                  )
                else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: trending.take(4).length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final rest = trending[idx];
                    final isBookmarked = widget.bookmarkedIds.contains(rest.id);

                    return InkWell(
                      onTap: () => widget.onOpenService(
                        ActiveServiceView.foods,
                        restaurantId: rest.id,
                      ),
                      borderRadius: BorderRadius.circular(18),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.cardSurface(context),
                          borderRadius: BorderRadius.circular(18),
                          border:
                              Border.all(color: AppTheme.subtleBorder(context)),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x04000000),
                              blurRadius: 8,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: SizedBox(
                                width: 72,
                                height: 72,
                                child: FoodIllustration(
                                    type: rest.illustrationType),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                rest.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.bold,
                                                  color: AppTheme.primaryText(
                                                      context),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 7,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: rest.isOpen
                                                    ? const Color(0xFFDCFCE7)
                                                    : const Color(0xFFFEE2E2),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                              child: Text(
                                                rest.isOpen ? 'Open' : 'Closed',
                                                style: TextStyle(
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w900,
                                                  color: rest.isOpen
                                                      ? const Color(0xFF166534)
                                                      : const Color(0xFF991B1B),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        constraints: const BoxConstraints(),
                                        padding: EdgeInsets.zero,
                                        tooltip: isBookmarked
                                            ? 'Remove from Favourites'
                                            : 'Add to Favourites',
                                        icon: Icon(
                                          isBookmarked
                                              ? Icons.favorite_rounded
                                              : Icons.favorite_border_rounded,
                                          size: 20,
                                          color: isBookmarked
                                              ? const Color(0xFFEF4444)
                                              : AppTheme.slate400,
                                        ),
                                        onPressed: () =>
                                            widget.onToggleBookmark(rest.id),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      const Icon(Icons.star,
                                          size: 14, color: Color(0xFFFBBF24)),
                                      const SizedBox(width: 3),
                                      Text(
                                        rest.rating.toStringAsFixed(1),
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.primaryText(context),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        '· ${rest.reviewCount} ratings',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.mutedText(context),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      const Icon(Icons.access_time,
                                          size: 13, color: AppTheme.foodGreen),
                                      const SizedBox(width: 4),
                                      Text(
                                        '${rest.deliveryTimeMins} mins · LKR ${rest.deliveryFeeLKR} fee',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.slate500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),

                // 3. DEDICATED NEARBY RESTAURANTS SECTION (Distance sorted, deduplicated)
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Nearby Restaurants',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                          Text(
                            'Closest kitchens around ${widget.currentLocation.name}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.mutedText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () => widget.onOpenService(ActiveServiceView.foods),
                      child: Text(
                        'Explore Nearby (${rawNearby.length})',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.foodGreen,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (nearbyRestaurants.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppTheme.subtleBorder(context)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.near_me_outlined,
                          size: 18,
                          color: AppTheme.foodGreen,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Nearby kitchens in ${widget.currentLocation.city} are highlighted in Trending above.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.mutedText(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  SizedBox(
                    height: 132,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: nearbyRestaurants.take(6).length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (context, idx) {
                        final rest = nearbyRestaurants[idx];
                        final isFav = widget.bookmarkedIds.contains(rest.id);
                        return InkWell(
                          onTap: () => widget.onOpenService(
                            ActiveServiceView.foods,
                            restaurantId: rest.id,
                          ),
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
                            width: 240,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppTheme.cardSurface(context),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: AppTheme.subtleBorder(context),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: SizedBox(
                                        width: 44,
                                        height: 44,
                                        child: FoodIllustration(
                                          type: rest.illustrationType,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            rest.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold,
                                              color: AppTheme.primaryText(context),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${rest.distanceKm.toStringAsFixed(1)} km away · ${rest.city}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              color: AppTheme.mutedText(context),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    InkWell(
                                      onTap: () =>
                                          widget.onToggleBookmark(rest.id),
                                      child: Icon(
                                        isFav
                                            ? Icons.favorite_rounded
                                            : Icons.favorite_border_rounded,
                                        size: 18,
                                        color: isFav
                                            ? const Color(0xFFEF4444)
                                            : AppTheme.slate400,
                                      ),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: rest.isOpen
                                            ? const Color(0xFFDCFCE7)
                                            : const Color(0xFFFEE2E2),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        rest.isOpen ? 'Open Now' : 'Closed',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w900,
                                          color: rest.isOpen
                                              ? const Color(0xFF166534)
                                              : const Color(0xFF991B1B),
                                        ),
                                      ),
                                    ),
                                    Text(
                                      '${rest.deliveryTimeMins}m · LKR ${rest.deliveryFeeLKR}',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                        color: AppTheme.primaryText(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),

                const SizedBox(height: 20),

                // Orange Savings & Deals Card matching Reference Design
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [
                        Color(0xFFEA580C),
                        Color(0xFFF97316),
                        Color(0xFFFB923C),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x30EA580C),
                        blurRadius: 14,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Savings & Deals',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Text(
                                  '10% Automatic Savings Credited on Every Order',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Color(0xFFFFEDD5),
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.auto_awesome,
                                size: 18, color: Colors.amberAccent),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // Two stat boxes
                      Row(
                        children: [
                          // Left Stat Box
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppTheme.cardSurface(context),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                    color: AppTheme.subtleBorder(context)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Total Saved',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                  Text(
                                    'Wallet Balance',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: AppTheme.mutedText(context),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'LKR ${formatLKR(widget.totalBalanceLKR)}',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w900,
                                      color: AppTheme.savingsOrange,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      _miniBar(10, const Color(0xFFFDBA74)),
                                      const SizedBox(width: 4),
                                      _miniBar(14, const Color(0xFFFB923C)),
                                      const SizedBox(width: 4),
                                      _miniBar(18, const Color(0xFFF97316)),
                                      const SizedBox(width: 4),
                                      _miniBar(14, const Color(0xFF38BDF8)),
                                      const SizedBox(width: 4),
                                      _miniBar(24, const Color(0xFF2563EB)),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),

                          // Right Navy Box
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0F243C),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Saved This Month',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                        ),
                                      ),
                                      Text(
                                        '+LKR ${formatLKR(widget.currentMonthSavedLKR)}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.skyBlue,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: monthlyProgressPct / 100.0,
                                      backgroundColor: AppTheme.slate700,
                                      valueColor:
                                          const AlwaysStoppedAnimation<Color>(
                                        Color(0xFFFACC15),
                                      ),
                                      minHeight: 8,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      const Text(
                                        '0',
                                        style: TextStyle(
                                            color: Colors.white70,
                                            fontSize: 9),
                                      ),
                                      Flexible(
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 4),
                                          child: Text(
                                            '$monthlyProgressPct% Goal',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 9,
                                                fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                      ),
                                      const Text(
                                        '100',
                                        style: TextStyle(
                                            color: Colors.white70,
                                            fontSize: 9),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Action Buttons
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () =>
                                  widget.onNavigateTab(MainTab.offers),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Colors.white),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 10),
                              ),
                              child: const Text(
                                'Active Coupons',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ElevatedButton(
                              onPressed: () => widget
                                  .onOpenService(ActiveServiceView.savings),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: AppTheme.slate900,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 10),
                              ),
                              child: const Text(
                                'Withdraw or Donate',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniBar(double h, Color color) {
    return Container(
      width: 8,
      height: h,
      decoration: BoxDecoration(
        color: color,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
      ),
    );
  }

  Widget _buildServiceCard({
    required List<Color> gradient,
    required String title,
    required String actionLabel,
    required IconData icon,
    required VoidCallback onTap,
    bool darkText = false,
  }) {
    final textColor = darkText ? AppTheme.slate950 : Colors.white;

    return GlassPressScale(
      onTap: onTap,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: gradient,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.32),
            width: 1.1,
          ),
          boxShadow: [
            BoxShadow(
              color: gradient.first.withValues(alpha: 0.28),
              blurRadius: 16,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Stack(
          children: [
            Positioned(
              right: -18,
              top: -18,
              child: Container(
                width: 78,
                height: 78,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: darkText ? 0.22 : 0.12),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            color: textColor,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.2,
                            height: 1.15,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(
                              alpha: darkText ? 0.35 : 0.16),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(icon, size: 22, color: textColor),
                      ),
                    ],
                  ),
                  Flexible(
                    child: Text(
                      actionLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textColor.withValues(alpha: 0.96),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
