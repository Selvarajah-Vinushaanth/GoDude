import 'dart:async';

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
  final Map<String, String> appImages;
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
  })
  onOpenService;
  final ValueChanged<MainTab> onNavigateTab;
  final ValueChanged<PromotionalOffer> onApplyOfferCode;

  final double savingsPct;

  const HomeView({
    super.key,
    this.savingsPct = 10.0,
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
    this.appImages = const {},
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
  final TextEditingController _locationSearchController =
      TextEditingController();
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
      final hasCoords = widget.restaurants.any(
        (r) => r.lat != null && r.lng != null,
      );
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
    _locationSearchDebounce = Timer(
      const Duration(milliseconds: 220),
      () async {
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
                .where(
                  (l) =>
                      l.name.toLowerCase().contains(lower) ||
                      l.address.toLowerCase().contains(lower) ||
                      l.city.toLowerCase().contains(lower),
                )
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
      },
    );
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

  /// Photo of the first menu item with this name (empty when none has one).
  String _quickFoodImage(String dish) {
    for (final f in widget.foodItems) {
      if (f.name == dish && f.imageUrl.isNotEmpty) return f.imageUrl;
    }
    return '';
  }

  @override
  void dispose() {
    _locationSearchDebounce?.cancel();
    _locationSearchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
    // Fallback for pure widget unit tests with synthetic restaurants missing GPS coords
    final effectiveTrendingSource =
        (widget.apiClient == null &&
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

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // STICKY TOP FROSTED TEAL HERO HEADER
          GlassHeroHeader(
            glowColor: AppTheme.skyBlue,
            gradientColors: const [
              AppTheme.brandTeal,
              AppTheme.brandTealDark,
              AppTheme.brandDeepTeal,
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
                                horizontal: 6,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Text(
                                'Sri Lanka',
                                style: TextStyle(
                                  color: AppTheme.brandSoftMint,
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
                              onTap: () => widget.onOpenService(
                                ActiveServiceView.savings,
                              ),
                              borderRadius: BorderRadius.circular(20),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.2),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.account_balance_wallet,
                                      size: 15,
                                      color: AppTheme.brandSunshine,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      'LKR ${formatLKR(widget.totalBalanceLKR)}',
                                      style: const TextStyle(
                                        color: AppTheme.brandSunshine,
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
                              onTap: () =>
                                  widget.onNavigateTab(MainTab.profile),
                              borderRadius: BorderRadius.circular(16),
                              child: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: AppTheme.brandDeepTeal,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: AppTheme.brandSunshine.withValues(
                                      alpha: 0.65,
                                    ),
                                  ),
                                ),
                                child: const Icon(
                                  Icons.person_outline,
                                  color: Colors.white,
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
                            const Icon(
                              Icons.location_on,
                              size: 16,
                              color: AppTheme.skyBlue,
                            ),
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
                    InkWell(
                      onTap: () {
                        if (widget.onDetectLiveGps != null) {
                          widget.onDetectLiveGps!();
                        } else {
                          setState(() => _showLocationPicker = true);
                        }
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: widget.isDetectingGps
                              ? AppTheme.primaryBlue.withValues(alpha: 0.25)
                              : widget.isManualLocation
                              ? AppTheme.skyBlue.withValues(alpha: 0.22)
                              : (widget.gpsStatus == GpsFixStatus.ok
                                    ? AppTheme.foodGreen.withValues(alpha: 0.25)
                                    : Colors.amber.withValues(alpha: 0.28)),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '● ',
                              style: TextStyle(
                                color: widget.isDetectingGps
                                    ? AppTheme.skyBlue
                                    : widget.isManualLocation
                                    ? AppTheme.skyBlue
                                    : (widget.gpsStatus == GpsFixStatus.ok
                                          ? const Color(0xFF4ADE80)
                                          : AppTheme.foodYellow),
                                fontSize: 8,
                              ),
                            ),
                            Text(
                              widget.isDetectingGps
                                  ? 'Locating...'
                                  : widget.isManualLocation
                                  ? 'Manual · Use GPS'
                                  : (widget.gpsStatus == GpsFixStatus.ok
                                        ? 'Live GPS'
                                        : widget.gpsStatus ==
                                                  GpsFixStatus
                                                      .permissionDenied ||
                                              widget.gpsStatus ==
                                                  GpsFixStatus
                                                      .permissionDeniedForever
                                        ? 'Enable GPS'
                                        : 'GPS Off'),
                              style: TextStyle(
                                color:
                                    widget.isManualLocation ||
                                        widget.isDetectingGps
                                    ? AppTheme.skyBlue
                                    : (widget.gpsStatus == GpsFixStatus.ok
                                          ? const Color(0xFF86EFAC)
                                          : AppTheme.foodYellow),
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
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
                        color: AppTheme.skyBlue.withValues(alpha: 0.35),
                      ),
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
                                  Icon(
                                    Icons.search_rounded,
                                    size: 14,
                                    color: AppTheme.skyBlue,
                                  ),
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
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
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
                                    icon: const Icon(
                                      Icons.my_location,
                                      size: 13,
                                    ),
                                    label: Text(
                                      LocaleController.instance.tr(
                                        'use_live_gps',
                                      ),
                                      style: const TextStyle(fontSize: 10),
                                    ),
                                  ),
                                const SizedBox(width: 4),
                                IconButton(
                                  constraints: const BoxConstraints(),
                                  padding: EdgeInsets.zero,
                                  icon: const Icon(
                                    Icons.close,
                                    size: 16,
                                    color: Colors.white70,
                                  ),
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
                              suffixIcon:
                                  _locationSearchController.text.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(
                                        Icons.clear,
                                        size: 15,
                                        color: Colors.white54,
                                      ),
                                      onPressed: () {
                                        _locationSearchController.clear();
                                        _onLocationQueryChanged('');
                                      },
                                    )
                                  : null,
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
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
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.place_rounded,
                                          size: 15,
                                          color: AppTheme.skyBlue,
                                        ),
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
                        ] else if (_locationSearchController.text
                            .trim()
                            .isNotEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              'No matching locations found. Try another town or street.',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 11,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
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
                  childAspectRatio: MediaQuery.sizeOf(context).width < 360
                      ? 1.02
                      : 1.32,
                  children: [
                    // Card 1: Food Delivery (GODUDE Soft Mint + Teal)
                    _buildServiceCard(
                      gradient: AppTheme.isDark(context)
                          ? const [Color(0xFF083237), Color(0xFF042226)]
                          : const [AppTheme.brandSoftMint, Color(0xFFD4F1F3)],
                      title: LocaleController.instance.tr('service_food'),
                      actionLabel:
                          '${LocaleController.instance.tr('service_food_sub')} →',
                      icon: Icons.restaurant,
                      imageUrl: widget.appImages['home.service.food'] ?? '',
                      accentColor: AppTheme.brandTeal,
                      onTap: () =>
                          widget.onOpenService(ActiveServiceView.foods),
                      darkText: !AppTheme.isDark(context),
                    ),

                    // Card 2: Pick & Drop (GODUDE Soft Mint + Teal)
                    _buildServiceCard(
                      gradient: AppTheme.isDark(context)
                          ? const [Color(0xFF083237), Color(0xFF042226)]
                          : const [AppTheme.brandSoftMint, Color(0xFFD4F1F3)],
                      title: LocaleController.instance.tr('service_pickdrop'),
                      actionLabel:
                          '${LocaleController.instance.tr('service_pickdrop_sub')} →',
                      icon: Icons.local_shipping,
                      imageUrl: widget.appImages['home.service.parcel'] ?? '',
                      accentColor: AppTheme.brandTeal,
                      onTap: () => widget.onOpenService(
                        ActiveServiceView.pickdrop,
                        pickDropMode: 'p2p',
                        isParcel: true,
                      ),
                      darkText: !AppTheme.isDark(context),
                    ),

                    // Card 3: Ride Booking (GODUDE Soft Mint + Teal)
                    _buildServiceCard(
                      gradient: AppTheme.isDark(context)
                          ? const [Color(0xFF083237), Color(0xFF042226)]
                          : const [AppTheme.brandSoftMint, Color(0xFFD4F1F3)],
                      title: LocaleController.instance.tr('service_ride'),
                      actionLabel:
                          '${LocaleController.instance.tr('service_ride_sub')} →',
                      icon: Icons.directions_car,
                      imageUrl: widget.appImages['home.service.ride'] ?? '',
                      accentColor: AppTheme.brandTeal,
                      onTap: () => widget.onOpenService(
                        ActiveServiceView.pickdrop,
                        pickDropMode: 'p2p',
                        isParcel: false,
                      ),
                      darkText: !AppTheme.isDark(context),
                    ),

                    // Card 4: Savings & Deals (GODUDE Soft Mint + Sunshine Accent)
                    _buildServiceCard(
                      gradient: AppTheme.isDark(context)
                          ? const [Color(0xFF0A353B), Color(0xFF052429)]
                          : const [AppTheme.brandSoftMint, Color(0xFFDCF3F5)],
                      title: LocaleController.instance.tr('service_savings'),
                      actionLabel:
                          '${LocaleController.instance.tr('service_savings_sub')} →',
                      icon: Icons.savings,
                      imageUrl: widget.appImages['home.service.savings'] ?? '',
                      accentColor: AppTheme.brandSunshine,
                      onTap: () =>
                          widget.onOpenService(ActiveServiceView.savings),
                      darkText: !AppTheme.isDark(context),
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
                      onTap: () =>
                          widget.onOpenService(ActiveServiceView.foods),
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
                            padding: EdgeInsets.fromLTRB(
                              _quickFoodImage(dish).isEmpty ? 14 : 5,
                              0,
                              14,
                              0,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.cardSurface(context),
                              borderRadius: BorderRadius.circular(17),
                              border: Border.all(
                                color: AppTheme.subtleBorder(context),
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x06000000),
                                  blurRadius: 4,
                                  offset: Offset(0, 1),
                                ),
                              ],
                            ),
                            alignment: Alignment.center,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_quickFoodImage(dish).isNotEmpty) ...[
                                  ClipOval(
                                    child: SizedBox(
                                      width: 24,
                                      height: 24,
                                      child: AppNetworkImage(
                                        url: _quickFoodImage(dish),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                Text(
                                  dish,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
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

                const SizedBox(height: 20),

                // Promotional Carousel Banner (only admin-approved, in-radius, under cap)
                Builder(
                  builder: (context) {
                    final visibleOffers = widget.offers
                        .where(
                          (o) => isOfferEligibleForCustomer(
                            o,
                            userLocation: widget.currentLocation,
                          ),
                        )
                        .toList();
                    if (visibleOffers.isEmpty) return const SizedBox.shrink();
                    final offer =
                        visibleOffers[_activeBannerIdx % visibleOffers.length];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        GlassCard(
                          padding: const EdgeInsets.all(16),
                          borderRadius: 24,
                          gradientColors: const [
                            AppTheme.brandTeal,
                            AppTheme.brandTealDark,
                            AppTheme.brandDeepTeal,
                          ],
                          borderColor: AppTheme.brandSunshine.withValues(
                            alpha: 0.45,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      offer.businessName.toUpperCase(),
                                      style: const TextStyle(
                                        color: AppTheme.brandSunshine,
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
                                        color: AppTheme.brandSoftMint,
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
                                        backgroundColor: AppTheme.brandSunshine,
                                        foregroundColor: AppTheme.brandDeepTeal,
                                        elevation: 0,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 8,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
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
                        ),
                        if (visibleOffers.length > 1) ...[
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: List.generate(
                              visibleOffers.length.clamp(1, 5),
                              (idx) {
                                final isSel =
                                    idx ==
                                    (_activeBannerIdx % visibleOffers.length);
                                return InkWell(
                                  onTap: () {
                                    setState(() {
                                      _activeBannerIdx = idx;
                                    });
                                  },
                                  child: Container(
                                    width: isSel ? 20 : 6,
                                    height: 6,
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 2.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isSel
                                          ? AppTheme.primaryBlue
                                          : AppTheme.slate300,
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),

                const SizedBox(height: 20),

                // Simultaneous Active Bookings Status Bar
                if (widget.activeBookings.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppTheme.subtleBorder(context)),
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
                                  const Icon(
                                    Icons.navigation,
                                    size: 16,
                                    color: AppTheme.primaryBlue,
                                  ),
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
                          children: widget.activeBookings.take(2).map((
                            booking,
                          ) {
                            return InkWell(
                              onTap: () =>
                                  widget.onNavigateTab(MainTab.activity),
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppTheme.softSurface(context),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: AppTheme.subtleBorder(context),
                                  ),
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
                                                context,
                                              ),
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
                  const SizedBox(height: 20),
                ],

                // 1. DEDICATED FAVORITES SECTION (Separate from Trending Near You)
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
                                      imageUrl: restaurantImageUrl(fav, widget.foodItems),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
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
                                                  context,
                                                ),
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
                                              color: AppTheme.primaryText(
                                                context,
                                              ),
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
                            'Eligible kitchens delivering near $displayCity',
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
                      onTap: () =>
                          widget.onOpenService(ActiveServiceView.foods),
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
                if (_trendingLoadNotice != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Icon(
                        Icons.info_outline,
                        size: 13,
                        color: AppTheme.slate500,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          _trendingLoadNotice!,
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: AppTheme.slate500,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _refreshRestaurantSections,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text(
                          'Retry',
                          style: TextStyle(fontSize: 10.5),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),

                // Trending Restaurant Cards
                if (_isLoadingTrendingRestaurants && trending.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppTheme.subtleBorder(context)),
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
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppTheme.subtleBorder(context)),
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
                          label: const Text(
                            'Change Delivery Area',
                            style: TextStyle(fontSize: 11.5),
                          ),
                        ),
                      ],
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
                      final isBookmarked = widget.bookmarkedIds.contains(
                        rest.id,
                      );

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
                            border: Border.all(
                              color: AppTheme.subtleBorder(context),
                            ),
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
                                    type: rest.illustrationType,
                                    imageUrl: restaurantImageUrl(rest, widget.foodItems),
                                  ),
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
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.bold,
                                                    color: AppTheme.primaryText(
                                                      context,
                                                    ),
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
                                                  rest.isOpen
                                                      ? 'Open'
                                                      : 'Closed',
                                                  style: TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w900,
                                                    color: rest.isOpen
                                                        ? const Color(
                                                            0xFF166534,
                                                          )
                                                        : const Color(
                                                            0xFF991B1B,
                                                          ),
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
                                        const Icon(
                                          Icons.star,
                                          size: 14,
                                          color: Color(0xFFFBBF24),
                                        ),
                                        const SizedBox(width: 3),
                                        Text(
                                          rest.rating.toStringAsFixed(1),
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                            color: AppTheme.primaryText(
                                              context,
                                            ),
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
                                        const Icon(
                                          Icons.access_time,
                                          size: 13,
                                          color: AppTheme.foodGreen,
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            '${rest.distanceKm} km · ${rest.deliveryTimeMins} mins · LKR ${rest.deliveryFeeLKR} fee',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: AppTheme.slate500,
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
                      );
                    },
                  ),

                const SizedBox(height: 20),

                // GODUDE Teal & Sunshine Savings & Deals Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [
                        AppTheme.brandTeal,
                        AppTheme.brandTealDark,
                        AppTheme.brandDeepTeal,
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x30008C95),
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
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Savings & Deals',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Text(
                                  '${widget.savingsPct.round()}% Automatic Savings Credited on Every Order',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppTheme.brandSoftMint,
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
                            child: const Icon(
                              Icons.auto_awesome,
                              size: 18,
                              color: AppTheme.brandSunshine,
                            ),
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
                                  color: AppTheme.subtleBorder(context),
                                ),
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
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w900,
                                      color: AppTheme.isDark(context)
                                          ? AppTheme.brandSunshine
                                          : AppTheme.brandTeal,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      _miniBar(10, const Color(0xFFB2E8EC)),
                                      const SizedBox(width: 4),
                                      _miniBar(14, AppTheme.skyBlue),
                                      const SizedBox(width: 4),
                                      _miniBar(18, AppTheme.brandTeal),
                                      const SizedBox(width: 4),
                                      _miniBar(14, AppTheme.brandSunshine),
                                      const SizedBox(width: 4),
                                      _miniBar(24, AppTheme.brandDeepTeal),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),

                          // Right Deep Teal Box
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFF002D31),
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
                                          color: AppTheme.brandSunshine,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: monthlyProgressPct / 100.0,
                                      backgroundColor: Colors.white24,
                                      valueColor:
                                          const AlwaysStoppedAnimation<Color>(
                                            AppTheme.brandSunshine,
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
                                          fontSize: 9,
                                        ),
                                      ),
                                      Flexible(
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 4,
                                          ),
                                          child: Text(
                                            '$monthlyProgressPct% Goal',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const Text(
                                        '100',
                                        style: TextStyle(
                                          color: Colors.white70,
                                          fontSize: 9,
                                        ),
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
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                ),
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
                              onPressed: () => widget.onOpenService(
                                ActiveServiceView.savings,
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.brandSunshine,
                                foregroundColor: AppTheme.brandDeepTeal,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                ),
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
    Color accentColor = AppTheme.brandTeal,
    bool darkText = false,
    String imageUrl = '',
  }) {
    final textColor = darkText ? AppTheme.brandDeepTeal : Colors.white;
    final iconColor = darkText
        ? (accentColor == AppTheme.brandSunshine
              ? AppTheme.brandDeepTeal
              : accentColor)
        : Colors.white;
    final badgeFill = imageUrl.isNotEmpty
        ? Colors.white.withValues(alpha: 0.9)
        : darkText
        ? (accentColor == AppTheme.brandSunshine
              ? AppTheme.brandSunshine.withValues(alpha: 0.35)
              : AppTheme.brandTeal.withValues(alpha: 0.14))
        : Colors.white.withValues(alpha: 0.16);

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
            color: darkText
                ? AppTheme.brandTeal.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.24),
            width: 1.1,
          ),
          boxShadow: [
            BoxShadow(
              color: (darkText ? AppTheme.brandTeal : gradient.first)
                  .withValues(alpha: darkText ? 0.12 : 0.28),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Stack(
          children: [
            if (imageUrl.isNotEmpty)
              Positioned.fill(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: 0.55,
                    heightFactor: 1,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AppNetworkImage(url: imageUrl),
                        // Fade the photo into the card so the title stays readable.
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                gradient.first,
                                gradient.first.withValues(alpha: 0.0),
                              ],
                              stops: const [0.0, 0.7],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Positioned(
              right: -18,
              top: -18,
              child: Container(
                width: 78,
                height: 78,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: (darkText ? AppTheme.brandTeal : Colors.white)
                      .withValues(alpha: darkText ? 0.10 : 0.12),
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
                          color: badgeFill,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(icon, size: 22, color: iconColor),
                      ),
                    ],
                  ),
                  Flexible(
                    child: Text(
                      actionLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: darkText
                            ? AppTheme.brandTealDark
                            : textColor.withValues(alpha: 0.96),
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
