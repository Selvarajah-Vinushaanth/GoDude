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
import '../components/liquid_glass.dart';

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
  final double savingsPct;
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
    this.savingsPct = 0,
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

class _HomeViewState extends State<HomeView> with TickerProviderStateMixin {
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

  // UI-only animation controllers
  late final AnimationController _enterCtrl;
  late final AnimationController _floatCtrl;
  int _floatCycles = 0;

  static const String _imgFood = 'assets/images/service_food.png';
  static const String _imgParcel = 'assets/images/service_parcel.png';
  static const String _imgScooter = 'assets/images/service_scooter.png';
  static const String _imgGift = 'assets/images/service_gift.png';
  static const String _imgHeaderBg = 'assets/images/home_header_bg.jpg';

  @override
  void initState() {
    super.initState();

    _enterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..forward();

    // Gentle floating motion; runs a limited number of cycles so that
    // widget tests using pumpAndSettle() still settle.
    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    );
    _floatCtrl.addStatusListener((status) {
      if (_floatCycles >= 8) return;
      if (status == AnimationStatus.completed) {
        _floatCycles++;
        _floatCtrl.reverse();
      } else if (status == AnimationStatus.dismissed) {
        _floatCycles++;
        _floatCtrl.forward();
      }
    });
    _floatCtrl.forward();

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
        (oldWidget.currentLocation.lat - widget.currentLocation.lat).abs() > 0.0002 ||
        (oldWidget.currentLocation.lng - widget.currentLocation.lng).abs() > 0.0002;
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
    final isNewLocation = _lastFetchedLocKey != null && _lastFetchedLocKey != locKey;
    if (mounted) {
      setState(() {
        _isLoadingTrendingRestaurants = _dynamicTrendingRestaurants == null || isNewLocation;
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
    _enterCtrl.dispose();
    _floatCtrl.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // GPS pill helpers (same logic as before, just factored out)
  // ---------------------------------------------------------------------------
  Color get _gpsTint {
    if (widget.isDetectingGps) return AppTheme.primaryBlue;
    if (widget.isManualLocation) return AppTheme.skyBlue;
    if (widget.gpsStatus == GpsFixStatus.ok) return AppTheme.foodGreen;
    return Colors.amber;
  }

  Color get _gpsDotColor {
    if (widget.isDetectingGps) return AppTheme.skyBlue;
    if (widget.isManualLocation) return AppTheme.skyBlue;
    if (widget.gpsStatus == GpsFixStatus.ok) return const Color(0xFF4ADE80);
    return AppTheme.foodYellow;
  }

  Color get _gpsTextColor {
    if (widget.isManualLocation || widget.isDetectingGps) {
      return AppTheme.skyBlue;
    }
    if (widget.gpsStatus == GpsFixStatus.ok) return const Color(0xFF86EFAC);
    return AppTheme.foodYellow;
  }

  String get _gpsLabel {
    if (widget.isDetectingGps) return 'Locating...';
    if (widget.isManualLocation) return 'Manual · Use GPS';
    if (widget.gpsStatus == GpsFixStatus.ok) return 'Live GPS';
    if (widget.gpsStatus == GpsFixStatus.permissionDenied ||
        widget.gpsStatus == GpsFixStatus.permissionDeniedForever) {
      return 'Enable GPS';
    }
    return 'GPS Off';
  }

  // ---------------------------------------------------------------------------
  // BUILD
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    const monthlyTargetLKR = 5000;
    final monthlyProgressPct = (widget.currentMonthSavedLKR / monthlyTargetLKR * 100)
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
    final effectiveTrendingSource = (widget.apiClient == null &&
            baseRestaurants.isEmpty &&
            widget.restaurants.any((r) => r.lat == null || r.lng == null))
        ? widget.restaurants.where((r) => r.approvalStatus == 'approved').toList()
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

      
        return DecoratedBox(
  decoration: const BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Color.fromARGB(255, 14, 35, 221),
        Color.fromARGB(255, 146, 183, 239),
        Color.fromARGB(255, 255, 255, 255),
      ],
    ),
  ),
  child: Stack(
    children: [
      // FIXED BACKGROUND
      Positioned.fill(
        child: CustomPaint(
          
        ),
      ),
    
      // SCROLLABLE CONTENT
      SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 120),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(),

            // MAIN BODY CONTENT
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildServiceGrid(),
                  const SizedBox(height: 22),

                  _buildQuickSearch(),
                  const SizedBox(height: 20),

                  if (widget.offers.isNotEmpty) ..._buildPromoBanner(),

                  const SizedBox(height: 20),

                  if (widget.activeBookings.isNotEmpty) ...[
                    _buildActiveBookings(),
                    const SizedBox(height: 20),
                  ],

                  _buildFavorites(favoriteRestaurants),
                  const SizedBox(height: 20),

                  _buildTrending(
                    trending,
                    allRestaurants.length,
                    displayCity,
                  ),
                  const SizedBox(height: 20),

                  _buildSavingsCard(monthlyProgressPct),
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

  // ---------------------------------------------------------------------------
  // HEADER
  // ---------------------------------------------------------------------------
  Widget _buildHeader() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF0A3FB5),
            Color.fromARGB(255, 14, 35, 221),
            Color.fromARGB(67, 75, 90, 230),
            Color.fromARGB(67, 75, 90, 230),
            
          ],
          stops: [0.0, 0.45, 0.8, 1.0],
        ),
      ),
      child: Stack(
        children: [
          // Optional landmark artwork (silently skipped if asset is missing)
          Positioned.fill(
  child: ShaderMask(
    shaderCallback: (rect) {
      return const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [0.0, 0.45, 1.0],
      ).createShader(rect);
    },
    blendMode: BlendMode.dstIn,
    child: Image.asset(
      _imgHeaderBg,
      fit: BoxFit.cover,
      alignment: Alignment.bottomCenter,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    ),
  ),
),
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 34),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top Row: Brand Logo, SL Pill, Language, Wallet, Profile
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
                              LiquidGlass(
                                radius: 12,
                                blur: 14,
                                tintOpacity: 0.16,
                                shadowOpacity: 0.08,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3.5),
                                child: const Text(
                                  'Sri Lanka',
                                  style: TextStyle(
                                    color: Color.fromARGB(255, 5, 5, 5),
                                    fontSize: 9.5,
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
                              LiquidPress(
                                onTap: () => widget
                                    .onOpenService(ActiveServiceView.savings),
                                child: LiquidGlass(
                                  radius: 20,
                                  blur: 16,
                                  tintOpacity: 0.16,
                                  shadowOpacity: 0.10,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.account_balance_wallet,
                                          size: 15,
                                          color: AppTheme.savingsOrangeLight),
                                      const SizedBox(width: 5),
                                      Text(
                                        'LKR ${formatLKR(widget.totalBalanceLKR)}',
                                        style: const TextStyle(
                                          color: Color.fromARGB(255, 58, 50, 15),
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
                              LiquidPress(
                                onTap: () =>
                                    widget.onNavigateTab(MainTab.profile),
                                child: const LiquidGlassBadge(
                                  icon: Icons.person_outline,
                                  size: 36,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 14),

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
                                  size: 17, color: Colors.white),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  '${LocaleController.instance.tr('deliver_to')}: ',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFFDCE8FF),
                                    fontSize: 11.5,
                                  ),
                                ),
                              ),
                              const Icon(
                                Icons.search_rounded,
                                size: 15,
                                color: Colors.white,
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
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const Icon(Icons.keyboard_arrow_down_rounded,
                                  size: 18, color: Colors.white),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      LiquidPress(
                        onTap: () {
                          if (widget.onDetectLiveGps != null) {
                            widget.onDetectLiveGps!();
                          } else {
                            setState(() => _showLocationPicker = true);
                          }
                        },
                        child: LiquidGlass(
                          radius: 14,
                          blur: 14,
                          tintColor: _gpsTint,
                          tintOpacity: 0.22,
                          shadowOpacity: 0.08,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '● ',
                                style: TextStyle(
                                  color: _gpsDotColor,
                                  fontSize: 8,
                                ),
                              ),
                              Text(
                                _gpsLabel,
                                style: TextStyle(
                                  color: _gpsTextColor,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),

                  // Live search-based location selector
                  if (_showLocationPicker) ...[
                    const SizedBox(height: 10),
                    _buildLocationPicker(),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationPicker() {
    return LiquidGlass(
      radius: 20,
      blur: 24,
      tintColor: const Color(0xFF0A1D3D),
      tintOpacity: 0.50,
      padding: const EdgeInsets.all(10),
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
          LiquidGlass(
            radius: 14,
            blur: 12,
            tintOpacity: 0.14,
            shadowOpacity: 0.0,
            child: SizedBox(
              height: 40,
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
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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

  // ---------------------------------------------------------------------------
  // SERVICE GRID
  // ---------------------------------------------------------------------------
  Widget _buildServiceGrid() {
    final tr = LocaleController.instance.tr;
    return Transform.translate(
      offset: const Offset(0, -0),
      child: GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: MediaQuery.sizeOf(context).width < 360 ? 1.02 : 1.32,
        children: [
          // Card 1: Food Delivery (Green)
          _buildServiceCard(
            index: 5,
            gradient: const [
              Color(0xFF16A34A),
              Color(0xFF22C55E),
              Color(0xFF84CC16),
            ],
            title: tr('service_food'),
            actionLabel: '${tr('service_food_sub')} →',
            icon: Icons.restaurant,
            badgeIcon: Icons.restaurant,
            imageAsset: _imgFood,
            onTap: () => widget.onOpenService(ActiveServiceView.foods),
            darkText: true,
          ),

          // Card 2: Pick & Drop (Blue)
          _buildServiceCard(
            index: 1,
            gradient: const [
               Color.fromARGB(255, 0, 199, 199),
               Color.fromARGB(255, 0, 135, 137),
               Color.fromARGB(255, 136, 254, 211),
            ],
            title: tr('service_pickdrop'),
            actionLabel: '${tr('service_pickdrop_sub')} →',
            icon: Icons.local_shipping,
            badgeIcon: Icons.inventory_2_rounded,
            imageAsset: _imgParcel,
            onTap: () => widget.onOpenService(
              ActiveServiceView.pickdrop,
              pickDropMode: 'p2p',
              isParcel: true,
            ),
          ),

          // Card 3: Ride Booking (Navy)
          _buildServiceCard(
            index: 5,
            gradient: const [
              Color.fromARGB(255, 112, 73, 241),
              Color.fromARGB(255, 0, 91, 209),
              Color(0xFF1E3A8A),
            ],
            title: tr('service_ride'),
            actionLabel: '${tr('service_ride_sub')} →',
            icon: Icons.two_wheeler,
            badgeIcon: Icons.two_wheeler,
            imageAsset: _imgScooter,
            onTap: () => widget.onOpenService(
              ActiveServiceView.pickdrop,
              pickDropMode: 'p2p',
              isParcel: false,
            ),
          ),

          // Card 4: Savings & Deals (Orange)
          _buildServiceCard(
            index: 3,
            gradient: const [
              Color(0xFFEA580C),
              Color(0xFFF97316),
              Color(0xFFFB923C),
            ],
            title: tr('service_savings'),
            actionLabel: '${tr('service_savings_sub')} →',
            icon: Icons.card_giftcard,
            badgeIcon: Icons.card_giftcard,
            imageAsset: _imgGift,
            onTap: () => widget.onOpenService(ActiveServiceView.savings),
          ),
        ],
      ),
    );
  }

  Widget _buildServiceCard({
    required int index,
    required List<Color> gradient,
    required String title,
    required String actionLabel,
    required IconData icon,
    required IconData badgeIcon,
    required String imageAsset,
    required VoidCallback onTap,
    bool darkText = false,
  }) {
    final textColor = darkText ? AppTheme.slate950 : Colors.white;
    const radius = 26.0;

    final card = LiquidPress(
      onTap: onTap,
      child: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          final h = c.maxHeight;
          return Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              gradient: LinearGradient(
                colors: gradient,
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              boxShadow: [
                BoxShadow(
                  color: gradient.first.withValues(alpha: 0.32),
                  blurRadius: 18,
                  offset: const Offset(0, 9),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: CustomPaint(
                foregroundPainter: const LiquidRimPainter(
                  radius: radius,
                  borderWidth: 1.4,
                  glossOpacity: 0.26,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Soft light bloom
                    Positioned(
                      right: -w * 0.12,
                      top: -h * 0.18,
                      child: Container(
                        width: w * 0.62,
                        height: w * 0,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white
                              .withValues(alpha: darkText ? 0.24 : 0.12),
                        ),
                      ),
                    ),

                    // Floating service image
                    Positioned(
                      right: -w * 0.03,
                      bottom: -h * 0.02,
                      width: w * 0.56,
                      height: h * 0.68,
                      child: AnimatedBuilder(
                        animation: _floatCtrl,
                        builder: (context, child) {
                          final v = Curves.easeInOut.transform(_floatCtrl.value);
                          final dy = (v - 0.5) * 7 * (index.isEven ? 1 : -1);
                          return Transform.translate(
                            offset: Offset(0, dy),
                            child: child,
                          );
                        },
                        child: Image.asset(
                          imageAsset,
                          fit: BoxFit.contain,
                          alignment: Alignment.bottomRight,
                          errorBuilder: (_, _, _) => Align(
                            alignment: Alignment.bottomRight,
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Icon(
                                icon,
                                size: h * 0.42,
                                color: textColor.withValues(alpha: 0.85),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Title
                    Positioned(
                      left: 14,
                      top: 14,
                      right: w * 0.30,
                      child: Text(
                        title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textColor,
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.2,
                          height: 1.12,
                        ),
                      ),
                    ),

                    // Glass icon badge
                    Positioned(
                      right: 12,
                      top: 12,
                      child: LiquidGlassBadge(
                        icon: badgeIcon,
                        size: 38,
                        iconColor: textColor,
                      ),
                    ),

                    // Glass action pill
                    Positioned(
                      left: 12,
                      bottom: 12,
                      right: w * 0.40,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: LiquidGlass(
                          radius: 14,
                          blur: 12,
                          tintOpacity: 0.18,
                          shadowOpacity: 0.06,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 5),
                          child: Text(
                            actionLabel,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: textColor,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    // Staggered entrance
    final begin = (index * 0.12).clamp(0.0, 0.9);
    final end = (begin + 0.55).clamp(0.0, 1.0);
    return AnimatedBuilder(
      animation: _enterCtrl,
      child: card,
      builder: (context, child) {
        final t = Interval(begin, end, curve: Curves.easeOutCubic)
            .transform(_enterCtrl.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 24 * (1 - t)),
            child: Transform.scale(scale: 0.95 + 0.05 * t, child: child),
          ),
        );
      },
    );
  }

// ---------------------------------------------------------------------------
// QUICK FOOD SEARCH
// ---------------------------------------------------------------------------
Widget _buildQuickSearch() {
  String getFoodImage(String dish) {
    final name = dish.toLowerCase();

    if (name.contains('biryani')) {
      return 'assets/images/food/biryani.png';
    }
    if (name.contains('pizza')) {
      return 'assets/images/food/pizza.png';
    }
    if (name.contains('burger')) {
      return 'assets/images/food/burger.png';
    }
    if (name.contains('kothu')) {
      return 'assets/images/food/kothu.png';
    }
    if (name.contains('rice')) {
      return 'assets/images/food/rice.png';
    }

    return 'assets/images/food/default_food.png';
  }

  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              'Search Sri Lankan Dishes',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w900,
                color: AppTheme.primaryText(context),
              ),
            ),
          ),
          const SizedBox(width: 8),
          LiquidPress(
            onTap: () => widget.onOpenService(
              ActiveServiceView.foods,
            ),
            child: const Padding(
              padding: EdgeInsets.symmetric(
                vertical: 4,
                horizontal: 2,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'All Menus',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryBlue,
                    ),
                  ),
                  SizedBox(width: 3),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 15,
                    color: AppTheme.primaryBlue,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      if (_quickFoodSearches.isNotEmpty) ...[
        const SizedBox(height: 10),
        SizedBox(
          height: 46,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: _quickFoodSearches.length,
            separatorBuilder: (_, _) =>
                const SizedBox(width: 10),
            itemBuilder: (context, idx) {
              final dish = _quickFoodSearches[idx];

              return LiquidPress(
                onTap: () => widget.onOpenService(
                  ActiveServiceView.foods,
                  foodQuery: dish,
                ),
                child: LiquidGlass(
                  radius: 23,
                  blur: 0,
                  tintOpacity: 0.0,
                  shadowOpacity: 0.08,
                  padding: const EdgeInsets.fromLTRB(
                    6, 5, 16, 5,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipOval(
                        child: Image.asset(
                          getFoodImage(dish),
                          width: 32,
                          height: 32,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) {
                            return Image.asset(
                              'assets/images/food/default_food.png',
                              width: 32,
                              height: 32,
                              fit: BoxFit.cover,
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        dish,
                        style: TextStyle(
                          fontSize: 13,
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
    ],
  );
}

  // ---------------------------------------------------------------------------
  // PROMO BANNER
  // ---------------------------------------------------------------------------
  List<Widget> _buildPromoBanner() {
    return [
      Builder(
        builder: (context) {
          final offer = widget.offers[_activeBannerIdx % widget.offers.length];
            return LiquidGlass(
  radius: 20,
  blur: 0,
  tintColor: const Color.fromARGB(248, 255, 153, 0),
  tintOpacity: 1,
  shadowOpacity: 0,
  padding: const EdgeInsets.all(16),
  child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        offer.businessName.toUpperCase(),
                        style: const TextStyle(
                          color: Color.fromARGB(255, 0, 0, 0),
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
                      LiquidPress(
                        onTap: () {
                          widget.onApplyOfferCode(offer);
                          widget.onOpenService(ActiveServiceView.foods);
                        },
                        child: LiquidGlass(
                          radius: 14,
                          blur: 14,
                          tintColor: const Color.fromARGB(255, 239, 202, 202),
                          tintOpacity: 0.33,
                          shadowOpacity: 0.10,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 9),
                          child: Text(
                            'Claim ${offer.discountLabel}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                            ),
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
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              width: isSel ? 20 : 6,
              height: 6,
              margin: const EdgeInsets.symmetric(horizontal: 2.5),
              decoration: BoxDecoration(
                color: isSel ? AppTheme.primaryBlue : AppTheme.slate300,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          );
        }),
      ),
    ];
  }

  // ---------------------------------------------------------------------------
  // ACTIVE BOOKINGS
  // ---------------------------------------------------------------------------
  Widget _buildActiveBookings() {
    return LiquidGlass(
      radius: 22,
      blur: 20,
      tintOpacity: 0.55,
      padding: const EdgeInsets.all(14),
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
              return LiquidPress(
                onTap: () => widget.onNavigateTab(MainTab.activity),
                child: Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  child: LiquidGlass(
                    radius: 14,
                    blur: 10,
                    tintOpacity: 0.45,
                    shadowOpacity: 0.04,
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                booking.title,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.primaryText(context),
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
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // FAVORITES
  // ---------------------------------------------------------------------------
  Widget _statusChip(bool open, {double fontSize = 9.5, double radius = 8}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: open ? const Color(0xFFDCFCE7) : const Color(0xFFFEE2E2),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Text(
        open ? 'Open' : 'Closed',
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w900,
          color: open ? const Color(0xFF166534) : const Color(0xFF991B1B),
        ),
      ),
    );
  }

  Widget _buildFavorites(List<Restaurant> favoriteRestaurants) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
                  color: Color.fromARGB(255, 19, 58, 199),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (favoriteRestaurants.isEmpty)
          LiquidGlass(
            radius: 20,
            blur: 18,
            tintOpacity: 0.5,
            padding: const EdgeInsets.all(14),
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
            height: 112,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: favoriteRestaurants.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, idx) {
                final fav = favoriteRestaurants[idx];
                return LiquidPress(
                  onTap: () => widget.onOpenService(
                    ActiveServiceView.foods,
                    restaurantId: fav.id,
                  ),
                  child: SizedBox(
                    width: 240,
                    child: LiquidGlass(
                      radius: 20,
                      blur: 18,
                      tintOpacity: 0.55,
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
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
                                          color: AppTheme.primaryText(context),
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
                                    _statusChip(fav.isOpen,
                                        fontSize: 9, radius: 6),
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
                                        color: AppTheme.primaryText(context),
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
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // TRENDING NEAR YOU
  // ---------------------------------------------------------------------------
  Widget _buildTrending(
    List<Restaurant> trending,
    int totalCount,
    String displayCity,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Icon(Icons.local_fire_department_rounded,
                size: 26, color: Color(0xFFF97316)),
            const SizedBox(width: 6),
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
              onTap: () => widget.onOpenService(ActiveServiceView.foods),
              child: Text(
                'See All ($totalCount) →',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Color.fromARGB(255, 17, 59, 149),
                ),
              ),
            ),
          ],
        ),
        if (_trendingLoadNotice != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.info_outline, size: 13, color: AppTheme.slate500),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  _trendingLoadNotice!,
                  style: const TextStyle(fontSize: 10.5, color: AppTheme.slate500),
                ),
              ),
              TextButton(
                onPressed: _refreshRestaurantSections,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Retry', style: TextStyle(fontSize: 10.5)),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),

        if (_isLoadingTrendingRestaurants && trending.isEmpty)
          LiquidGlass(
            radius: 20,
            blur: 18,
            tintOpacity: 0.5,
            padding: const EdgeInsets.all(18),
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
          LiquidGlass(
            radius: 20,
            blur: 18,
            tintOpacity: 0.5,
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Text(
                  'No approved restaurants cover $displayCity right now. Try switching delivery area at the top.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12, color: AppTheme.mutedText(context)),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () => setState(() => _showLocationPicker = true),
                  icon: const Icon(Icons.edit_location_alt, size: 15),
                  label: const Text('Change Delivery Area',
                      style: TextStyle(fontSize: 11.5)),
                ),
              ],
            ),
          )
       
else
  GridView.builder(
    shrinkWrap: true,
    padding: EdgeInsets.zero,
    physics: const NeverScrollableScrollPhysics(),
    itemCount: trending.take(4).length,
    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 2,
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
      childAspectRatio: 0.78,
    ),
    itemBuilder: (context, idx) {
      final rest = trending[idx];
      final isBookmarked = widget.bookmarkedIds.contains(rest.id);

      return LiquidPress(
        onTap: () => widget.onOpenService(
          ActiveServiceView.foods,
          restaurantId: rest.id,
        ),
        child: LiquidGlass(
          radius: 15,
          blur: 0,
          tintOpacity: 0.44,
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: FoodIllustration(
                          type: rest.illustrationType,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: _statusChip(rest.isOpen),
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: IconButton(
                        constraints: const BoxConstraints(),
                        padding: const EdgeInsets.all(6),
                        icon: Icon(
                          isBookmarked
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          size: 19,
                          color: isBookmarked
                              ? const Color(0xFFEF4444)
                              : AppTheme.slate400,
                        ),
                        onPressed: () =>
                            widget.onToggleBookmark(rest.id),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 9),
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
              const SizedBox(height: 5),
              Row(
                children: [
                  const Icon(
                    Icons.star,
                    size: 13,
                    color: Color(0xFFFBBF24),
                  ),
                  const SizedBox(width: 3),
                  Text(
                    rest.rating.toStringAsFixed(1),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '(${rest.reviewCount})',
                      style: TextStyle(
                        fontSize: 10,
                        color: AppTheme.mutedText(context),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                '${rest.distanceKm} km · ${rest.deliveryTimeMins} mins',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10,
                  color: Color.fromARGB(255, 16, 64, 130),
                ),
              ),
              Text(
                'LKR ${rest.deliveryFeeLKR} delivery',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10,
                  color: Color.fromARGB(255, 16, 64, 130),
                ),
              ),
            ],
          ),
        ),
      );
      },
  ),
      ],
    );
  }


  // ---------------------------------------------------------------------------
  // SAVINGS & DEALS
  // ---------------------------------------------------------------------------
  Widget _buildSavingsCard(int monthlyProgressPct) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [
            Color.fromARGB(255, 234, 12, 60),
            Color(0xFFF97316),
            Color(0xFFFB923C),
            
            
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(30),
        boxShadow: const [
          BoxShadow(
            color: Color(0x30EA580C),
            blurRadius: 16,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: CustomPaint(
        foregroundPainter: const LiquidRimPainter(
          radius: -1,
          borderWidth: 1.3,
          glossOpacity: 0.11,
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
                const LiquidGlassBadge(
                  icon: Icons.auto_awesome,
                  size: 36,
                  iconColor: Colors.amberAccent,
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Two stat boxes
            Row(
              children: [
                // Left stat box (glass)
                Expanded(
                  child: LiquidGlass(
                    radius: 18,
                    blur: 16,
                    tintOpacity: 0.78,
                    shadowOpacity: 0.06,
                    padding: const EdgeInsets.all(12),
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

                // Right navy box (glass)
                Expanded(
                  child: LiquidGlass(
                    radius: 18,
                    blur: 16,
                    tintColor: const Color(0xFF0F243C),
                    tintOpacity: 0.78,
                    shadowOpacity: 0.06,
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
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
                        const SizedBox(height: 12),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: monthlyProgressPct / 100.0,
                            backgroundColor: AppTheme.slate700,
                            valueColor: const AlwaysStoppedAnimation<Color>(
                              Color(0xFFFACC15),
                            ),
                            minHeight: 8,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              '0',
                              style: TextStyle(
                                  color: Colors.white70, fontSize: 9),
                            ),
                            Flexible(
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 4),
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
                                  color: Colors.white70, fontSize: 9),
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
                  child: LiquidPress(
                    onTap: () => widget.onNavigateTab(MainTab.offers),
                    child: LiquidGlass(
                      radius: 22,
                      blur: 14,
                      tintOpacity: 0.20,
                      shadowOpacity: 0.08,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      child: const Center(
                        child: Text(
                          'Active Coupons',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: LiquidPress(
                    onTap: () =>
                        widget.onOpenService(ActiveServiceView.savings),
                    child: LiquidGlass(
                      radius: 22,
                      blur: 14,
                      tintOpacity: 0.85,
                      shadowOpacity: 0.10,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      child: const Center(
                        child: Text(
                          'Withdraw or Donate',
                          style: TextStyle(
                            color: AppTheme.slate900,
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

    // Mini bar widget
  Widget _miniBar(double h, Color color) {
    return Container(
      width: 8,
      height: h,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
      ),
    );
  }
}


  

