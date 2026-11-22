import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../services/location_service.dart';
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
  final bool isManualLocation;
  final GpsFixStatus gpsStatus;
  final bool isDetectingGps;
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
    this.isManualLocation = false,
    this.gpsStatus = GpsFixStatus.ok,
    this.isDetectingGps = false,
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
  final TextEditingController _locationSearchController = TextEditingController();
  bool _showLocationPicker = false;
  bool _isSearchingLocations = false;
  List<SriLankaLocation> _locationSuggestions = [];
  Timer? _locationSearchDebounce;
  int _activeBannerIdx = 0;
  List<Restaurant>? _dynamicTrendingRestaurants;
  bool _isLoadingTrendingRestaurants = false;
  String? _trendingLoadNotice;
  String? _lastFetchedLocKey;

  @override
  void initState() {
    super.initState();
    if (widget.apiClient != null) {
      final hasCoords =
          widget.restaurants.any((r) => r.lat != null && r.lng != null);
      if (hasCoords) {
        _dynamicTrendingRestaurants = filterRestaurantsByLocationCoverage(
          widget.restaurants,
          widget.currentLocation.lat,
          widget.currentLocation.lng,
        );
        _isLoadingTrendingRestaurants = false;
      } else {
        _isLoadingTrendingRestaurants = true;
      }
      unawaited(_refreshRestaurantSections());
    }
  }

  @override
  void didUpdateWidget(covariant HomeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final locationChanged =
        oldWidget.currentLocation.id != widget.currentLocation.id ||
            (oldWidget.currentLocation.lat - widget.currentLocation.lat).abs() >
                0.0002 ||
            (oldWidget.currentLocation.lng - widget.currentLocation.lng).abs() >
                0.0002;
    if (locationChanged && widget.apiClient != null) {
      unawaited(_refreshRestaurantSections());
    }
    if (oldWidget.restaurants != widget.restaurants) {
      _mergeRealtimeRestaurants();
      if (widget.apiClient != null) {
        unawaited(_refreshRestaurantSections());
      }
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
    }

    _dynamicTrendingRestaurants = mergeList(_dynamicTrendingRestaurants);
  }

  Future<void> _refreshRestaurantSections() async {
    final api = widget.apiClient;
    if (api == null) return;
    final locKey =
        '${widget.currentLocation.lat.toStringAsFixed(4)},${widget.currentLocation.lng.toStringAsFixed(4)}';
    final isNewLocation =
        _lastFetchedLocKey != null && _lastFetchedLocKey != locKey;
    if (mounted) {
      setState(() {
        _isLoadingTrendingRestaurants =
            _dynamicTrendingRestaurants == null || isNewLocation;
        _trendingLoadNotice = null;
      });
    }
    try {
      final trending = await api.fetchDiscoverableRestaurants(
        lat: widget.currentLocation.lat,
        lng: widget.currentLocation.lng,
        sortBy: 'distance',
        includeClosed: true,
      );
      if (!mounted) return;
      _lastFetchedLocKey = locKey;
      setState(() {
        _dynamicTrendingRestaurants = trending;
        _isLoadingTrendingRestaurants = false;
        _trendingLoadNotice = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoadingTrendingRestaurants = false;
        _trendingLoadNotice =
            'Unable to refresh live kitchens. Showing saved area results.';
        _dynamicTrendingRestaurants ??= filterRestaurantsByLocationCoverage(
          widget.restaurants,
          widget.currentLocation.lat,
          widget.currentLocation.lng,
        );
      });
    }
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

  Set<String> get _openRestaurantIds =>
      widget.restaurants.where((r) => r.isOpen).map((r) => r.id).toSet();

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

  String _inferFoodIllustrationType(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('cheese') && lower.contains('kottu')) {
      return 'cheese_kottu';
    }
    if (lower.contains('kottu')) return 'kottu';
    if (lower.contains('biriyani') || lower.contains('briyani')) {
      return 'biriyani';
    }
    if (lower.contains('fried rice') || lower.contains('rice')) {
      return 'fried_rice';
    }
    if (lower.contains('burger')) return 'burger';
    if (lower.contains('lamprais')) return 'lamprais';
    if (lower.contains('hopper')) return 'hoppers';
    if (lower.contains('wade') || lower.contains('prawn')) return 'isso_wade';
    if (lower.contains('wattalappan')) return 'wattalappan';
    if (lower.contains('faluda')) return 'faluda';
    return 'kottu';
  }

  Widget _buildFoodThumb(
    String typeOrName, {
    double? width,
    double? height,
  }) {
    final inferred = _inferFoodIllustrationType(typeOrName);
    if (inferred == 'burger' || typeOrName == 'burger') {
      return Container(
        width: width,
        height: height,
        color: const Color(0xFFFFF7ED),
        padding: const EdgeInsets.all(4),
        child: Image.asset(
          'assets/images/home/food_burger.png',
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => FoodIllustration(
            type: inferred,
            width: width,
            height: height,
          ),
        ),
      );
    }
    return FoodIllustration(
      type: inferred,
      width: width,
      height: height,
    );
  }

  Future<void> _openSmartSearchSheet(BuildContext context) async {
    final searchCtrl = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final q = searchCtrl.text.trim().toLowerCase();
            final matchedDishes = widget.foodItems
                .where((f) =>
                    q.isEmpty ||
                    f.name.toLowerCase().contains(q) ||
                    f.description.toLowerCase().contains(q))
                .take(8)
                .toList();
            final matchedRests = widget.restaurants
                .where((r) =>
                    q.isEmpty ||
                    r.name.toLowerCase().contains(q) ||
                    r.cuisineTags.any((t) => t.toLowerCase().contains(q)))
                .take(5)
                .toList();

            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 14,
                bottom: MediaQuery.viewInsetsOf(ctx).bottom + 20,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppTheme.subtleBorder(ctx),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      decoration: BoxDecoration(
                        color: AppTheme.softSurface(ctx),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: AppTheme.primaryBlue.withValues(alpha: 0.35),
                        ),
                      ),
                      child: TextField(
                        controller: searchCtrl,
                        autofocus: true,
                        onChanged: (_) => setModalState(() {}),
                        onSubmitted: (val) {
                          Navigator.of(ctx).pop();
                          widget.onOpenService(
                            ActiveServiceView.foods,
                            foodQuery: val.trim(),
                          );
                        },
                        decoration: InputDecoration(
                          hintText: 'Search for food, rides, packages...',
                          border: InputBorder.none,
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            color: AppTheme.primaryBlue,
                          ),
                          suffixIcon: q.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close_rounded,
                                      size: 18),
                                  onPressed: () {
                                    searchCtrl.clear();
                                    setModalState(() {});
                                  },
                                )
                              : null,
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 14),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _quickActionPill(
                            ctx,
                            icon: Icons.directions_car_rounded,
                            label: 'Book Ride',
                            color: AppTheme.primaryBlue,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              widget.onOpenService(
                                ActiveServiceView.pickdrop,
                                pickDropMode: 'p2p',
                                isParcel: false,
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _quickActionPill(
                            ctx,
                            icon: Icons.inventory_2_rounded,
                            label: 'Send Parcel',
                            color: AppTheme.deepSky,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              widget.onOpenService(
                                ActiveServiceView.pickdrop,
                                pickDropMode: 'p2p',
                                isParcel: true,
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _quickActionPill(
                            ctx,
                            icon: Icons.restaurant_rounded,
                            label: 'All Foods',
                            color: AppTheme.foodGreen,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              widget.onOpenService(
                                ActiveServiceView.foods,
                                foodQuery: searchCtrl.text.trim(),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          if (matchedRests.isNotEmpty) ...[
                            Text(
                              'Restaurants',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.mutedText(ctx),
                              ),
                            ),
                            const SizedBox(height: 6),
                            ...matchedRests.map(
                              (r) => ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: SizedBox(
                                    width: 40,
                                    height: 40,
                                    child: _buildFoodThumb(r.illustrationType),
                                  ),
                                ),
                                title: Text(
                                  r.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13.5,
                                  ),
                                ),
                                subtitle: Text(
                                  '${r.city} · ${r.deliveryTimeMins} mins',
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                                trailing:
                                    const Icon(Icons.arrow_forward_rounded),
                                onTap: () {
                                  Navigator.of(ctx).pop();
                                  widget.onOpenService(
                                    ActiveServiceView.foods,
                                    restaurantId: r.id,
                                  );
                                },
                              ),
                            ),
                            const Divider(height: 16),
                          ],
                          if (matchedDishes.isNotEmpty) ...[
                            Text(
                              'Dishes',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.mutedText(ctx),
                              ),
                            ),
                            const SizedBox(height: 6),
                            ...matchedDishes.map(
                              (d) => ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: ClipOval(
                                  child: SizedBox(
                                    width: 36,
                                    height: 36,
                                    child: _buildFoodThumb(d.name),
                                  ),
                                ),
                                title: Text(
                                  d.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                trailing: Text(
                                  'LKR ${formatLKR(d.effectivePriceLKR)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.foodGreen,
                                    fontSize: 12,
                                  ),
                                ),
                                onTap: () {
                                  Navigator.of(ctx).pop();
                                  widget.onOpenService(
                                    ActiveServiceView.foods,
                                    foodQuery: d.name,
                                  );
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    searchCtrl.dispose();
  }

  Widget _quickActionPill(
    BuildContext context, {
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _locationSearchDebounce?.cancel();
    _locationSearchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    const monthlyTargetLKR = 5000;
    final monthlyProgressPct =
        (widget.currentMonthSavedLKR / monthlyTargetLKR * 100)
            .clamp(0.0, 100.0)
            .toInt();

    final displayCity = cleanDisplayCityName(
      widget.currentLocation.city,
      fallbackArea: widget.currentLocation.area,
      fallbackAddress: widget.currentLocation.address,
      fallbackName: widget.currentLocation.name,
    );

    final baseRestaurants = widget.apiClient == null
        ? filterRestaurantsByLocationCoverage(
            widget.restaurants,
            widget.currentLocation.lat,
            widget.currentLocation.lng,
          )
        : (_dynamicTrendingRestaurants ?? const <Restaurant>[]);
    final effectiveTrendingSource = (widget.apiClient == null &&
            baseRestaurants.isEmpty &&
            widget.restaurants.any((r) => r.lat == null || r.lng == null))
        ? widget.restaurants
            .where((r) => r.approvalStatus == 'approved')
            .toList()
        : baseRestaurants;

    final trending = List<Restaurant>.from(effectiveTrendingSource)
      ..sort((a, b) {
        if (a.isOpen != b.isOpen) return a.isOpen ? -1 : 1;
        final distDiff = a.distanceKm.compareTo(b.distanceKm);
        if (distDiff != 0) return distDiff;
        return b.rating.compareTo(a.rating);
      });
    final allRestaurants = trending;
    final favoriteRestaurants = List<Restaurant>.from(widget.restaurants)
        .where((r) => widget.bookmarkedIds.contains(r.id))
        .toList();

    final canvasFadeColor =
        isDark ? const Color(0xFF040A15) : const Color(0xFFEEF3FF);

    return ColoredBox(
      color: canvasFadeColor,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 120),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // SCENIC SRI LANKA HERO HEADER + FLOATING SEARCH BAR
            Stack(
              clipBehavior: Clip.none,
              children: [
                // Scenic backdrop image spanning smoothly into frosted sky-mist body
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  bottom: 24,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.asset(
                        'assets/images/home/hero_sri_lanka_skyline.jpg',
                        fit: BoxFit.cover,
                        alignment: Alignment.topCenter,
                        errorBuilder: (_, _, _) => Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0xFF071B46),
                                Color(0xFF1556B8),
                                Color(0xFF6BB6F6),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // Top deep navy contrast wash + bottom smooth mist blend into page canvas
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [0.0, 0.36, 0.72, 1.0],
                            colors: [
                              const Color(0xD4041536),
                              const Color(0x520B2B68),
                              Colors.transparent,
                              canvasFadeColor,
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        GlassHeroHeader(
                          padding: EdgeInsets.zero,
                          showChrome: false,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                        // TOP BAR: GO dUDe | (Sri Lanka ⌄) | (EN ⌄) | (LKR) | (Profile)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            const GoDudeBrandLogo(size: 'sm'),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerRight,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      // Clean Sri Lanka Pill (never overlaps GO dUDe)
                                      InkWell(
                                        onTap: () => setState(() =>
                                            _showLocationPicker =
                                                !_showLocationPicker),
                                        borderRadius: BorderRadius.circular(20),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF0A2454)
                                                .withValues(alpha: 0.72),
                                            borderRadius:
                                                BorderRadius.circular(20),
                                            border: Border.all(
                                              color: Colors.white
                                                  .withValues(alpha: 0.24),
                                            ),
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.location_on_rounded,
                                                size: 13,
                                                color: AppTheme.skyBlue,
                                              ),
                                              SizedBox(width: 4),
                                              Text(
                                                'Sri Lanka',
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              SizedBox(width: 2),
                                              Icon(
                                                Icons
                                                    .keyboard_arrow_down_rounded,
                                                size: 14,
                                                color: Colors.white70,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      const LanguageSwitcherChip(
                                        darkBackground: true,
                                      ),
                                      const SizedBox(width: 6),
                                      // Quick Wallet Pill
                                      InkWell(
                                        onTap: () => widget.onOpenService(
                                          ActiveServiceView.savings,
                                        ),
                                        borderRadius: BorderRadius.circular(20),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 11, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF0A1D3D)
                                                .withValues(alpha: 0.78),
                                            borderRadius:
                                                BorderRadius.circular(20),
                                            border: Border.all(
                                              color: AppTheme.foodYellow
                                                  .withValues(alpha: 0.35),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(
                                                Icons.account_balance_wallet,
                                                size: 14,
                                                color: AppTheme
                                                    .savingsOrangeLight,
                                              ),
                                              const SizedBox(width: 5),
                                              Text(
                                                'LKR ${formatLKR(widget.totalBalanceLKR)}',
                                                style: const TextStyle(
                                                  color: AppTheme.foodYellow,
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w900,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      // Circular Profile Avatar Button
                                      InkWell(
                                        onTap: () => widget
                                            .onNavigateTab(MainTab.profile),
                                        borderRadius: BorderRadius.circular(20),
                                        child: Container(
                                          width: 34,
                                          height: 34,
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF0F2D63)
                                                .withValues(alpha: 0.85),
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Colors.white
                                                  .withValues(alpha: 0.35),
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.person_rounded,
                                            color: Colors.white,
                                            size: 18,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 12),

                        // LOCATION & GPS ACTIVE BAR
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () {
                                  setState(() {
                                    _showLocationPicker =
                                        !_showLocationPicker;
                                  });
                                },
                                borderRadius: BorderRadius.circular(8),
                                child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 2),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.location_on_rounded,
                                        size: 17,
                                        color: AppTheme.skyBlue,
                                      ),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: Text(
                                          '${LocaleController.instance.tr('deliver_to')}: ',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: Colors.white
                                                .withValues(alpha: 0.88),
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: Text(
                                          widget.currentLocation.name
                                              .split('·')[0]
                                              .trim(),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            InkWell(
                              onTap: () {
                                if (widget.onDetectLiveGps != null) {
                                  widget.onDetectLiveGps!();
                                } else {
                                  setState(() => _showLocationPicker = true);
                                }
                              },
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4.5),
                                decoration: BoxDecoration(
                                  color: widget.isDetectingGps
                                      ? AppTheme.primaryBlue
                                          .withValues(alpha: 0.72)
                                      : widget.isManualLocation
                                          ? const Color(0xFF0A2454)
                                              .withValues(alpha: 0.72)
                                          : (widget.gpsStatus == GpsFixStatus.ok
                                              ? const Color(0xFF15803D)
                                                  .withValues(alpha: 0.88)
                                              : const Color(0xFF92400E)
                                                  .withValues(alpha: 0.85)),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.28),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 7,
                                      height: 7,
                                      margin: const EdgeInsets.only(right: 5),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: widget.isDetectingGps
                                            ? AppTheme.skyBlue
                                            : widget.isManualLocation
                                                ? AppTheme.skyBlue
                                                : (widget.gpsStatus ==
                                                        GpsFixStatus.ok
                                                    ? const Color(0xFF4ADE80)
                                                    : AppTheme.foodYellow),
                                      ),
                                    ),
                                    Text(
                                      widget.isDetectingGps
                                          ? 'Locating...'
                                          : widget.isManualLocation
                                              ? 'Manual · Use GPS'
                                              : (widget.gpsStatus ==
                                                      GpsFixStatus.ok
                                                  ? 'Live GPS'
                                                  : widget.gpsStatus ==
                                                              GpsFixStatus
                                                                  .permissionDenied ||
                                                          widget.gpsStatus ==
                                                              GpsFixStatus
                                                                  .permissionDeniedForever
                                                      ? 'Enable GPS'
                                                      : 'GPS Off'),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                            ],
                          ),
                        ),

                        // EXPANDABLE LOCATION PICKER (exact TextField contract preserved)
                        if (_showLocationPicker) ...[
                          const SizedBox(height: 10),
                          _buildLocationSearchCard(),
                        ],

                        const SizedBox(height: 22),

                        // FLOATING WHITE PILL SEARCH BAR WITH BLUE "Search ->" CTA
                        Material(
                          color: isDark
                              ? AppTheme.navySurface
                              : Colors.white.withValues(alpha: 0.96),
                          borderRadius: BorderRadius.circular(999),
                          elevation: 0,
                          child: InkWell(
                            onTap: () => _openSmartSearchSheet(context),
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              height: 52,
                              padding: const EdgeInsets.fromLTRB(16, 5, 5, 5),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.16)
                                      : Colors.white,
                                  width: 1.2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFF0A2454)
                                        .withValues(alpha: 0.14),
                                    blurRadius: 20,
                                    offset: const Offset(0, 8),
                                  ),
                                ],
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.search_rounded,
                                    size: 21,
                                    color: AppTheme.secondaryText(context),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Search for food, rides, packages...',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w500,
                                        color: AppTheme.mutedText(context),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    height: double.infinity,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 18),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        colors: [
                                          Color(0xFF38BDF8),
                                          Color(0xFF2563EB),
                                          Color(0xFF1D4ED8),
                                        ],
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                      ),
                                      borderRadius: BorderRadius.circular(999),
                                      boxShadow: [
                                        BoxShadow(
                                          color: AppTheme.primaryBlue
                                              .withValues(alpha: 0.35),
                                          blurRadius: 10,
                                          offset: const Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'Search',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        SizedBox(width: 5),
                                        Icon(
                                          Icons.arrow_forward_rounded,
                                          size: 16,
                                          color: Colors.white,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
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

            // MAIN HOME BODY
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 2x2 ILLUSTRATED SERVICE CARDS GRID
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio:
                        MediaQuery.sizeOf(context).width < 360 ? 0.96 : 1.24,
                    children: [
                      // 1. Food Delivery (Green Card with Burger Art)
                      _buildArtServiceCard(
                        title: LocaleController.instance.tr('service_food'),
                        subtitle:
                            LocaleController.instance.tr('service_food_sub'),
                        badgeIcon: Icons.restaurant_rounded,
                        textColor: AppTheme.slate950,
                        shadowColor: const Color(0xFF16A34A),
                        assetBackground:
                            'assets/images/home/card_food_delivery.jpg',
                        fallbackGradient: const [
                          Color(0xFFA7F3D0),
                          Color(0xFF4ADE80),
                          Color(0xFF22C55E),
                        ],
                        onTap: () =>
                            widget.onOpenService(ActiveServiceView.foods),
                      ),

                      // 2. Pick & Drop (Blue Card with Stacked Parcels)
                      _buildPickDropArtCard(
                        title: LocaleController.instance.tr('service_pickdrop'),
                        subtitle: LocaleController.instance
                            .tr('service_pickdrop_sub'),
                        onTap: () => widget.onOpenService(
                          ActiveServiceView.pickdrop,
                          pickDropMode: 'p2p',
                          isParcel: true,
                        ),
                      ),

                      // 3. Ride Booking (Deep Navy Card with Blue Scooter)
                      _buildArtServiceCard(
                        title: LocaleController.instance.tr('service_ride'),
                        subtitle:
                            LocaleController.instance.tr('service_ride_sub'),
                        badgeIcon: Icons.directions_car_rounded,
                        textColor: Colors.white,
                        shadowColor: const Color(0xFF0A1D3D),
                        assetBackground:
                            'assets/images/home/card_ride_booking.jpg',
                        fallbackGradient: const [
                          Color(0xFF07152D),
                          Color(0xFF0F294A),
                          Color(0xFF1E3A8A),
                        ],
                        onTap: () => widget.onOpenService(
                          ActiveServiceView.pickdrop,
                          pickDropMode: 'p2p',
                          isParcel: false,
                        ),
                      ),

                      // 4. Savings & Deals (Warm Amber-Orange Card with 3D Gift Box)
                      _buildSavingsArtCard(
                        title: LocaleController.instance.tr('service_savings'),
                        subtitle: LocaleController.instance
                            .tr('service_savings_sub'),
                        onTap: () =>
                            widget.onOpenService(ActiveServiceView.savings),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // SEARCH SRI LANKAN DISHES (with Circular Dish Thumbnails)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          'Search Sri Lankan Dishes',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.2,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () =>
                            widget.onOpenService(ActiveServiceView.foods),
                        borderRadius: BorderRadius.circular(8),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'All Menus',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryBlue,
                              ),
                            ),
                            SizedBox(width: 4),
                            Icon(
                              Icons.arrow_forward_rounded,
                              size: 14,
                              color: AppTheme.primaryBlue,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (_quickFoodSearches.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 44,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _quickFoodSearches.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 10),
                        itemBuilder: (context, idx) {
                          final dish = _quickFoodSearches[idx];
                          return InkWell(
                            onTap: () => widget.onOpenService(
                              ActiveServiceView.foods,
                              foodQuery: dish,
                            ),
                            borderRadius: BorderRadius.circular(22),
                            child: Container(
                              padding:
                                  const EdgeInsets.fromLTRB(6, 5, 16, 5),
                              decoration: BoxDecoration(
                                color: AppTheme.cardSurface(context),
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.14)
                                      : Colors.white,
                                  width: 1.2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFF0F2B56)
                                        .withValues(alpha: 0.08),
                                    blurRadius: 10,
                                    offset: const Offset(0, 3),
                                  ),
                                ],
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: const Color(0xFFE2E8F0),
                                        width: 1,
                                      ),
                                    ),
                                    child: ClipOval(
                                      child: _buildFoodThumb(dish),
                                    ),
                                  ),
                                  const SizedBox(width: 9),
                                  Text(
                                    dish,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],

                  const SizedBox(height: 22),

                  // TRENDING NEAR YOU SECTION
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(top: 1),
                              child: Icon(
                                Icons.local_fire_department_rounded,
                                size: 22,
                                color: Color(0xFFF97316),
                              ),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Trending Near You',
                                    style: TextStyle(
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: -0.2,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Eligible kitchens delivering near $displayCity',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.secondaryText(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () =>
                            widget.onOpenService(ActiveServiceView.foods),
                        borderRadius: BorderRadius.circular(8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'See All (${allRestaurants.length})',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryBlue,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.arrow_forward_rounded,
                              size: 14,
                              color: AppTheme.primaryBlue,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (_trendingLoadNotice != null) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(Icons.info_outline,
                            size: 13, color: AppTheme.slate500),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            _trendingLoadNotice!,
                            style: const TextStyle(
                                fontSize: 10.5, color: AppTheme.slate500),
                          ),
                        ),
                        TextButton(
                          onPressed: _refreshRestaurantSections,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text('Retry',
                              style: TextStyle(fontSize: 10.5)),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),

                  if (_isLoadingTrendingRestaurants && trending.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: AppTheme.cardSurface(context),
                        borderRadius: BorderRadius.circular(20),
                        border:
                            Border.all(color: AppTheme.subtleBorder(context)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              'Finding approved kitchens near $displayCity...',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.mutedText(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (trending.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: AppTheme.cardSurface(context),
                        borderRadius: BorderRadius.circular(20),
                        border:
                            Border.all(color: AppTheme.subtleBorder(context)),
                      ),
                      child: Column(
                        children: [
                          Text(
                            'No approved restaurants cover $displayCity right now. Try switching delivery area at the top.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.mutedText(context),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextButton.icon(
                            onPressed: () =>
                                setState(() => _showLocationPicker = true),
                            icon: const Icon(Icons.edit_location_alt, size: 15),
                            label: const Text('Change Delivery Area',
                                style: TextStyle(fontSize: 11.5)),
                          ),
                        ],
                      ),
                    )
                  else
                    ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: trending.take(4).length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, idx) {
                        final rest = trending[idx];
                        final isBookmarked =
                            widget.bookmarkedIds.contains(rest.id);

                        return InkWell(
                          onTap: () => widget.onOpenService(
                            ActiveServiceView.foods,
                            restaurantId: rest.id,
                          ),
                          borderRadius: BorderRadius.circular(22),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppTheme.cardSurface(context),
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.14)
                                    : Colors.white,
                                width: 1.2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF0F2B56)
                                      .withValues(alpha: 0.08),
                                  blurRadius: 16,
                                  offset: const Offset(0, 5),
                                ),
                              ],
                            ),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(14),
                                  child: SizedBox(
                                    width: 84,
                                    height: 70,
                                    child: _buildFoodThumb(
                                      rest.illustrationType,
                                      width: 84,
                                      height: 70,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              rest.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800,
                                                color: AppTheme.primaryText(
                                                    context),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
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
                                      const SizedBox(height: 4),
                                      Row(
                                        children: [
                                          const Icon(Icons.star_rounded,
                                              size: 16,
                                              color: Color(0xFFF59E0B)),
                                          const SizedBox(width: 3),
                                          Text(
                                            rest.rating.toStringAsFixed(1),
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.primaryText(
                                                  context),
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            '(${rest.reviewCount} ratings)',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: AppTheme.secondaryText(
                                                  context),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '${rest.distanceKm} km · ${rest.deliveryTimeMins} mins · LKR ${rest.deliveryFeeLKR} fee',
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
                                const SizedBox(width: 6),
                                InkWell(
                                  onTap: () => widget.onToggleBookmark(rest.id),
                                  borderRadius: BorderRadius.circular(20),
                                  child: Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: AppTheme.softSurface(context),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: AppTheme.subtleBorder(context),
                                      ),
                                    ),
                                    child: Icon(
                                      isBookmarked
                                          ? Icons.bookmark_rounded
                                          : Icons.bookmark_border_rounded,
                                      size: 20,
                                      color: isBookmarked
                                          ? AppTheme.primaryBlue
                                          : AppTheme.slate500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),

                  // SIMULTANEOUS ACTIVE LIVE BOOKINGS
                  if (widget.activeBookings.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.cardSurface(context),
                        borderRadius: BorderRadius.circular(22),
                        border:
                            Border.all(color: AppTheme.subtleBorder(context)),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF0F2B56)
                                .withValues(alpha: 0.06),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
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
                                          fontSize: 13,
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
                                onTap: () =>
                                    widget.onNavigateTab(MainTab.activity),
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
                            children:
                                widget.activeBookings.take(2).map((booking) {
                              return InkWell(
                                onTap: () =>
                                    widget.onNavigateTab(MainTab.activity),
                                borderRadius: BorderRadius.circular(14),
                                child: Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: AppTheme.softSurface(context),
                                    borderRadius: BorderRadius.circular(14),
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
                                                fontSize: 12.5,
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
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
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
                  ],

                  const SizedBox(height: 22),

                  // DEDICATED FAVORITES SECTION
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
                        onTap: () =>
                            widget.onOpenService(ActiveServiceView.foods),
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
                        border:
                            Border.all(color: AppTheme.subtleBorder(context)),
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
                              'Tap the bookmark or heart icon on any restaurant to keep your favorites here.',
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
                      height: 108,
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
                            borderRadius: BorderRadius.circular(18),
                            child: Container(
                              width: 235,
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppTheme.cardSurface(context),
                                borderRadius: BorderRadius.circular(18),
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
                                      child: _buildFoodThumb(
                                        fav.illustrationType,
                                        width: 58,
                                        height: 58,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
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
                                              onTap: () => widget
                                                  .onToggleBookmark(fav.id),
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
                                              padding:
                                                  const EdgeInsets.symmetric(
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
                                                color: AppTheme.primaryText(
                                                    context),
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

                  // PROMOTIONAL CAROUSEL BANNER
                  if (widget.offers.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Builder(
                      builder: (context) {
                        final offer = widget
                            .offers[_activeBannerIdx % widget.offers.length];
                        return GlassCard(
                          padding: const EdgeInsets.all(16),
                          borderRadius: 24,
                          gradientColors: const [
                            Color(0xFF0A0D18),
                            Color(0xFF0F1B33),
                            Color(0xFF421C06),
                          ],
                          borderColor:
                              AppTheme.savingsGold.withValues(alpha: 0.25),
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
                                        backgroundColor:
                                            const Color(0xFF10B981),
                                        foregroundColor: Colors.black,
                                        elevation: 0,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 14, vertical: 8),
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(12),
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
                            margin:
                                const EdgeInsets.symmetric(horizontal: 2.5),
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

                  // SAVINGS & DEALS WALLET SUMMARY CARD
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
                        Row(
                          children: [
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
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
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
      ),
    );
  }

  Widget _buildLocationSearchCard() {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppTheme.slate900.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.skyBlue.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Row(
                  children: [
                    Icon(Icons.search_rounded,
                        size: 14, color: AppTheme.skyBlue),
                    SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        'Search Sri Lanka Location',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppTheme.skyBlue,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.onDetectLiveGps != null)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
                      icon: const Icon(Icons.my_location, size: 13),
                      label: Text(
                        LocaleController.instance.tr('use_live_gps'),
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
              border:
                  Border.all(color: AppTheme.skyBlue.withValues(alpha: 0.3)),
            ),
            child: TextField(
              controller: _locationSearchController,
              autofocus: true,
              onChanged: _onLocationQueryChanged,
              style: const TextStyle(color: Colors.white, fontSize: 12),
              decoration: InputDecoration(
                filled: false,
                hintText: 'Type street, town, landmark or city...',
                hintStyle: const TextStyle(
                  color: AppTheme.slate400,
                  fontSize: 11,
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  size: 17,
                  color: AppTheme.skyBlue,
                ),
                suffixIcon: _locationSearchController.text.isNotEmpty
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
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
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
                      if (widget.onSelectSearchedLocation != null) {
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
                              size: 15, color: AppTheme.skyBlue),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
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
                                  overflow: TextOverflow.ellipsis,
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
          ] else if (_locationSearchController.text.trim().isNotEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No matching locations found. Try another town or street.',
                style: TextStyle(color: Colors.white54, fontSize: 11),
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

  Widget _buildArtServiceCard({
    required String title,
    required String subtitle,
    required IconData badgeIcon,
    required Color textColor,
    required Color shadowColor,
    required String assetBackground,
    required List<Color> fallbackGradient,
    required VoidCallback onTap,
  }) {
    return GlassPressScale(
      onTap: onTap,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: fallbackGradient,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.48),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: shadowColor.withValues(alpha: 0.28),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              assetBackground,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
            _serviceCardContentOverlay(
              title: title,
              subtitle: subtitle,
              badgeIcon: badgeIcon,
              textColor: textColor,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPickDropArtCard({
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return GlassPressScale(
      onTap: onTap,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [
              Color(0xFF47C4FF),
              Color(0xFF2563EB),
              Color(0xFF1D4ED8),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.45),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF1D4ED8).withValues(alpha: 0.30),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const CustomPaint(painter: _BlueSkylineSilhouettePainter()),
            Positioned(
              right: 2,
              bottom: 0,
              child: Image.asset(
                'assets/images/home/parcel_boxes.png',
                width: 88,
                height: 74,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Icon(
                  Icons.inventory_2_rounded,
                  size: 56,
                  color: Colors.white70,
                ),
              ),
            ),
            _serviceCardContentOverlay(
              title: title,
              subtitle: subtitle,
              badgeIcon: Icons.directions_car_rounded,
              textColor: Colors.white,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSavingsArtCard({
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return GlassPressScale(
      onTap: onTap,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [
              Color(0xFFFFB21E),
              Color(0xFFF97316),
              Color(0xFFEA580C),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.45),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFEA580C).withValues(alpha: 0.30),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const Positioned(
              right: -2,
              bottom: 2,
              width: 96,
              height: 82,
              child: CustomPaint(painter: _GiftBox3DPainter()),
            ),
            _serviceCardContentOverlay(
              title: title,
              subtitle: subtitle,
              badgeIcon: Icons.percent_rounded,
              textColor: Colors.white,
            ),
          ],
        ),
      ),
    );
  }

  Widget _serviceCardContentOverlay({
    required String title,
    required String subtitle,
    required IconData badgeIcon,
    required Color textColor,
  }) {
    final isDarkText = textColor != Colors.white;
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final compact = constraints.maxWidth < 145;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 11 : 14,
            compact ? 11 : 13,
            compact ? 10 : 12,
            compact ? 10 : 12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textColor,
                          fontSize: compact ? 14.5 : 16.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.3,
                          height: 1.08,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      width: compact ? 30 : 34,
                      height: compact ? 30 : 34,
                      decoration: BoxDecoration(
                        color: Colors.white
                            .withValues(alpha: isDarkText ? 0.42 : 0.24),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white
                              .withValues(alpha: isDarkText ? 0.65 : 0.45),
                          width: 1,
                        ),
                      ),
                      child: Icon(
                        badgeIcon,
                        size: compact ? 16 : 18,
                        color: textColor,
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textColor.withValues(alpha: 0.96),
                        fontSize: compact ? 10.5 : 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: compact ? 12 : 13,
                    color: textColor.withValues(alpha: 0.96),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _BlueSkylineSilhouettePainter extends CustomPainter {
  const _BlueSkylineSilhouettePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cityPaint = Paint()
      ..color = const Color(0xFF0A245E).withValues(alpha: 0.16)
      ..style = PaintingStyle.fill;

    final h = size.height;
    final w = size.width;
    final path = Path()
      ..moveTo(0, h)
      ..lineTo(0, h * 0.62)
      ..lineTo(w * 0.08, h * 0.62)
      ..lineTo(w * 0.08, h * 0.48)
      ..lineTo(w * 0.18, h * 0.48)
      ..lineTo(w * 0.18, h * 0.66)
      ..lineTo(w * 0.28, h * 0.66)
      ..lineTo(w * 0.28, h * 0.42)
      ..lineTo(w * 0.36, h * 0.42)
      ..lineTo(w * 0.36, h * 0.56)
      ..lineTo(w * 0.48, h * 0.56)
      ..lineTo(w * 0.48, h * 0.34)
      ..lineTo(w * 0.56, h * 0.34)
      ..lineTo(w * 0.56, h * 0.58)
      ..lineTo(w * 0.68, h * 0.58)
      ..lineTo(w * 0.68, h * 0.46)
      ..lineTo(w * 0.78, h * 0.46)
      ..lineTo(w * 0.78, h * 0.64)
      ..lineTo(w, h * 0.64)
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(path, cityPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _GiftBox3DPainter extends CustomPainter {
  const _GiftBox3DPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.52;
    final bottomY = size.height * 0.88;

    // Warm golden sunburst behind box
    final glowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          Colors.white.withValues(alpha: 0.42),
          const Color(0xFFFDE047).withValues(alpha: 0.18),
          Colors.transparent,
        ],
      ).createShader(
        Rect.fromCircle(center: Offset(cx, size.height * 0.52), radius: 46),
      );
    canvas.drawCircle(Offset(cx, size.height * 0.52), 46, glowPaint);

    // Floating sparkle dots
    final sparkPaint = Paint()..color = const Color(0xFFFEF08A);
    canvas.drawCircle(Offset(cx - 32, size.height * 0.26), 2.1, sparkPaint);
    canvas.drawCircle(Offset(cx + 30, size.height * 0.20), 2.5, sparkPaint);
    canvas.drawCircle(Offset(cx - 26, size.height * 0.62), 1.6, sparkPaint);
    canvas.drawCircle(Offset(cx + 34, size.height * 0.54), 1.8, sparkPaint);

    // Ground contact shadow
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, bottomY),
        width: 58,
        height: 12,
      ),
      Paint()..color = const Color(0x557C2D12),
    );

    // Isometric gift box body: Left face + Right face
    final midX = cx - 2;
    final topBaseY = size.height * 0.44;
    final botCornerY = bottomY - 3;

    final leftFace = Path()
      ..moveTo(midX - 24, topBaseY - 7)
      ..lineTo(midX, topBaseY)
      ..lineTo(midX, botCornerY)
      ..lineTo(midX - 24, botCornerY - 9)
      ..close();
    canvas.drawPath(
      leftFace,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFDE047), Color(0xFFF59E0B)],
        ).createShader(Rect.fromLTWH(midX - 24, topBaseY - 8, 24, 42)),
    );

    final rightFace = Path()
      ..moveTo(midX, topBaseY)
      ..lineTo(midX + 26, topBaseY - 8)
      ..lineTo(midX + 26, botCornerY - 10)
      ..lineTo(midX, botCornerY)
      ..close();
    canvas.drawPath(
      rightFace,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFBBF24), Color(0xFFD97706)],
        ).createShader(Rect.fromLTWH(midX, topBaseY - 8, 26, 42)),
    );

    // Lid rim (slightly overhanging)
    final lidTopY = topBaseY - 11;
    final lidTop = Path()
      ..moveTo(midX - 26, lidTopY + 3)
      ..lineTo(midX + 2, lidTopY - 8)
      ..lineTo(midX + 28, lidTopY + 2)
      ..lineTo(midX, lidTopY + 12)
      ..close();
    canvas.drawPath(
      lidTop,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFFFEF08A), Color(0xFFFACC15)],
        ).createShader(Rect.fromLTWH(midX - 26, lidTopY - 8, 54, 22)),
    );

    final lidLeft = Path()
      ..moveTo(midX - 26, lidTopY + 3)
      ..lineTo(midX, lidTopY + 12)
      ..lineTo(midX, lidTopY + 20)
      ..lineTo(midX - 26, lidTopY + 11)
      ..close();
    canvas.drawPath(lidLeft, Paint()..color = const Color(0xFFFACC15));

    final lidRight = Path()
      ..moveTo(midX, lidTopY + 12)
      ..lineTo(midX + 28, lidTopY + 2)
      ..lineTo(midX + 28, lidTopY + 10)
      ..lineTo(midX, lidTopY + 20)
      ..close();
    canvas.drawPath(lidRight, Paint()..color = const Color(0xFFEAB308));

    // Red satin vertical ribbons
    final ribbonRed = Paint()..color = const Color(0xFFDC2626);
    final ribbonDarkRed = Paint()..color = const Color(0xFFB91C1C);

    final ribL = Path()
      ..moveTo(midX - 15, topBaseY - 10)
      ..lineTo(midX - 9, topBaseY - 8)
      ..lineTo(midX - 9, botCornerY - 3)
      ..lineTo(midX - 15, botCornerY - 5.5)
      ..close();
    canvas.drawPath(ribL, ribbonRed);

    final ribR = Path()
      ..moveTo(midX + 10, topBaseY - 11)
      ..lineTo(midX + 16, topBaseY - 13.5)
      ..lineTo(midX + 16, botCornerY - 6)
      ..lineTo(midX + 10, botCornerY - 3.5)
      ..close();
    canvas.drawPath(ribR, ribbonDarkRed);

    // Cross ribbon stripes across top lid
    final topRibA = Path()
      ..moveTo(midX - 16, lidTopY + 6.5)
      ..lineTo(midX + 12, lidTopY - 4)
      ..lineTo(midX + 18, lidTopY - 1.5)
      ..lineTo(midX - 10, lidTopY + 9)
      ..close();
    canvas.drawPath(topRibA, ribbonRed);

    final topRibB = Path()
      ..moveTo(midX - 15, lidTopY - 1.5)
      ..lineTo(midX - 9, lidTopY - 4)
      ..lineTo(midX + 18, lidTopY + 6)
      ..lineTo(midX + 12, lidTopY + 8.5)
      ..close();
    canvas.drawPath(topRibB, ribbonRed);

    // Satin ribbon bow loops on top
    final knotCenter = Offset(midX + 1, lidTopY + 1);
    final bowPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFEF4444), Color(0xFFB91C1C)],
      ).createShader(Rect.fromCenter(center: knotCenter, width: 34, height: 18));

    final leftLoop = Path()
      ..moveTo(knotCenter.dx, knotCenter.dy)
      ..cubicTo(
        knotCenter.dx - 12,
        knotCenter.dy - 14,
        knotCenter.dx - 20,
        knotCenter.dy - 3,
        knotCenter.dx - 4,
        knotCenter.dy + 2,
      )
      ..close();
    final rightLoop = Path()
      ..moveTo(knotCenter.dx, knotCenter.dy)
      ..cubicTo(
        knotCenter.dx + 12,
        knotCenter.dy - 14,
        knotCenter.dx + 20,
        knotCenter.dy - 3,
        knotCenter.dx + 4,
        knotCenter.dy + 2,
      )
      ..close();
    canvas.drawPath(leftLoop, bowPaint);
    canvas.drawPath(rightLoop, bowPaint);

    // Subtle bow highlight & center knot
    canvas.drawCircle(knotCenter, 3.6, Paint()..color = const Color(0xFFDC2626));
    canvas.drawCircle(
      knotCenter.translate(-0.7, -0.7),
      1.3,
      Paint()..color = Colors.white.withValues(alpha: 0.45),
    );
    // Small sparkling ring accent
    final starPath = Path();
    for (int i = 0; i < 4; i++) {
      final angle = i * math.pi / 2;
      final sx = knotCenter.dx + 18 + math.cos(angle) * 3;
      final sy = knotCenter.dy - 11 + math.sin(angle) * 3;
      if (i == 0) {
        starPath.moveTo(sx, sy);
      } else {
        starPath.lineTo(sx, sy);
      }
    }
    starPath.close();
    canvas.drawPath(starPath, sparkPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
