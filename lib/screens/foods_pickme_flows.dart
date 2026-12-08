part of 'foods_view.dart';

extension _FoodsPickMeFlows on _FoodsViewState {
  List<PromotionalOffer> get _eligibleFoodOffers => widget.offers
      .where(
        (o) =>
            o.category == 'Restaurants' &&
            isOfferEligibleForCustomer(
              o,
              userLat: _activeDeliveryLat,
              userLng: _activeDeliveryLng,
            ),
      )
      .toList();

  void _recordRecentSearch(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _recentSearches.removeWhere(
      (s) => s.toLowerCase() == trimmed.toLowerCase(),
    );
    _recentSearches.insert(0, trimmed);
    if (_recentSearches.length > 6) {
      _recentSearches.removeRange(6, _recentSearches.length);
    }
  }

  Color _pickMeCanvasBg(BuildContext context) =>
      AppTheme.isDark(context) ? AppTheme.darkPhoneBg : AppTheme.mobilePhoneBg;

  Widget _buildPickMeFoodHome(List<MatchedRestaurantResult> matchedResults) {
    final isDark = AppTheme.isDark(context);
    final eligibleOffers = _eligibleFoodOffers;
    final hasQuery = _searchController.text.trim().isNotEmpty;

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 170),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // GODUDE SOFT MINT → WHITE GRADIENT HEADER
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? const [Color(0xFF04262B), AppTheme.darkPhoneBg]
                    : const [Color(0xFFC8EFF1), AppTheme.brandSoftMint],
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Row 1: ← Food | ♡ 🧾
                    Row(
                      children: [
                        _pickMeCircleIconBtn(
                          icon: Icons.arrow_back_rounded,
                          tooltip: 'Back to Home',
                          onTap: _handleFoodBack,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Food',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                        ),
                        _pickMeCircleIconBtn(
                          icon: _showFavoritesOnly
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          iconColor: _showFavoritesOnly
                              ? const Color(0xFFEF4444)
                              : null,
                          tooltip: 'Favourites',
                          onTap: () => _update(
                            () => _showFavoritesOnly = !_showFavoritesOnly,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _pickMeCircleIconBtn(
                          icon: Icons.receipt_long_rounded,
                          tooltip: 'My Orders',
                          onTap: () => _update(() {
                            _myOrdersTabIndex = 0;
                            _showMyOrdersScreen = true;
                          }),
                        ),
                      ],
                    ),

                    const SizedBox(height: 12),

                    // Row 2: Tappable Delivery Location Row
                    InkWell(
                      onTap: _openDeliveryLocationSearchModal,
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: isDark
                                    ? AppTheme.brandTeal.withValues(alpha: 0.2)
                                    : AppTheme.brandSoftMint,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.location_on_rounded,
                                size: 20,
                                color: AppTheme.brandTeal,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _deliveryAreaTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                  Text(
                                    '$_deliveryAreaTitle · $_deliveryCityLabel',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.mutedText(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (widget.apiClient != null)
                              IconButton(
                                constraints: const BoxConstraints(),
                                padding: const EdgeInsets.all(6),
                                tooltip: 'Use Live GPS',
                                icon: Icon(
                                  Icons.my_location_rounded,
                                  size: 18,
                                  color: AppTheme.foodGreen,
                                ),
                                onPressed: () {
                                  if (widget.onDetectLiveGps != null) {
                                    unawaited(widget.onDetectLiveGps!());
                                  }
                                  unawaited(
                                    _discoverNearbyRestaurants(
                                      acquireGps: true,
                                      forceGpsOverride: true,
                                    ),
                                  );
                                },
                              ),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: AppTheme.primaryText(context),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 10),

                    // Row 3: PickMe Search Pill ("Looking for something?")
                    InkWell(
                      key: const ValueKey('food_home_search_pill'),
                      onTap: () => _update(() => _showSearchOverlay = true),
                      borderRadius: BorderRadius.circular(24),
                      child: Container(
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.10)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.2 : 0.06,
                              ),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.search_rounded,
                              size: 21,
                              color: AppTheme.primaryText(context),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                hasQuery
                                    ? _searchController.text.trim()
                                    : 'Looking for something?',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: hasQuery
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: hasQuery
                                      ? AppTheme.primaryText(context)
                                      : AppTheme.mutedText(context),
                                ),
                              ),
                            ),
                            if (hasQuery)
                              InkWell(
                                onTap: () => _update(() {
                                  _searchController.clear();
                                }),
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: AppTheme.mutedText(context),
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
            ),
          ),

          // POPULAR CATEGORIES (4x2 non-scrollable PickMe circular dish grid)
          if (!hasQuery) ...[
            if (widget.foodCategories.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: Text(
                  'Popular Categories',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.primaryText(context),
                  ),
                ),
              ),
              LayoutBuilder(
                builder: (context, constraints) {
                  const double rowHeight = 84;
                  const double rowSpacing = 10;
                  const double colSpacing = 8;
                  const double horizPadding = 14;
                  final double gridHeight = rowHeight * 2 + rowSpacing;
                  final double availableWidth =
                      (constraints.maxWidth - (horizPadding * 2) - (colSpacing * 3))
                          .clamp(160.0, double.infinity);
                  final double colWidth = availableWidth / 4;
                  return SizedBox(
                    height: gridHeight,
                    child: GridView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: horizPadding,
                      ),
                      itemCount: widget.foodCategories.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisSpacing: colSpacing,
                        crossAxisSpacing: rowSpacing,
                        childAspectRatio: rowHeight / colWidth,
                      ),
                      itemBuilder: (context, idx) {
                        final cat = widget.foodCategories[idx];
                        final active =
                            _searchController.text.trim().toLowerCase() ==
                            cat.query.toLowerCase();
                        return InkWell(
                          onTap: () {
                            _update(() {
                              _searchController.text = active ? '' : cat.query;
                              if (!active) _recordRecentSearch(cat.name);
                            });
                          },
                          borderRadius: BorderRadius.circular(14),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 54,
                                height: 54,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: active
                                        ? AppTheme.foodGreen
                                        : AppTheme.subtleBorder(context),
                                    width: active ? 2.5 : 1,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.08),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: ClipOval(
                                  child: FoodIllustration(
                                    type: cat.illustrationType,
                                    imageUrl: cat.imageUrl,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                cat.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: active
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: active
                                      ? AppTheme.foodGreen
                                      : AppTheme.primaryText(context),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ],

            // DEALS AND OFFERS (admin-approved, in-radius, under-cap only)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Deals and Offers',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFFDE68A)),
                      ),
                      child: Text(
                        '+${widget.savingsPct.round()}% Savings',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFB45309),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 92,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: eligibleOffers.isEmpty ? 1 : eligibleOffers.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, idx) {
                  if (eligibleOffers.isEmpty) {
                    return Container(
                      width: 268,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF0E9F6E), AppTheme.brandTealDark],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '+${widget.savingsPct.round()}% Delivery Savings',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                const Text(
                                  'Auto-credited to your GoDude Savings Wallet on every order.',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Color(0xFFD1FAE5),
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Icon(
                            Icons.savings_rounded,
                            size: 34,
                            color: AppTheme.brandSunshine,
                          ),
                        ],
                      ),
                    );
                  }
                  final off = eligibleOffers[idx];
                  final isApplied = widget.appliedOffer?.id == off.id;
                  final gradients = const [
                    [AppTheme.brandTeal, AppTheme.brandTealDark],
                    [AppTheme.brandTealDark, Color(0xFF4F46E5)],
                    [AppTheme.brandTeal, AppTheme.brandTealDark],
                  ];
                  final colors = gradients[idx % gradients.length];
                  return InkWell(
                    onTap: () {
                      widget.onApplyOffer(isApplied ? null : off);
                      _idempotencyKey = null;
                      unawaited(_refreshEstimate());
                    },
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      width: 248,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: colors,
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(16),
                        border: isApplied
                            ? Border.all(color: Colors.white, width: 2.5)
                            : null,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  off.discountLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.22),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  isApplied ? 'Applied ✓' : off.promoCode,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Text(
                            off.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Code: ${off.promoCode} · *T&C Apply',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.85),
                              fontSize: 10,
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

          // NEARBY OUTLETS SECTION
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_gpsNotice != null ||
                    _discoveryError != null ||
                    _isDiscoveringRestaurants) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: (_gpsNotice != null || _discoveryError != null)
                          ? const Color(0xFFFFFBEB)
                          : AppTheme.brandSoftMint,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: (_gpsNotice != null || _discoveryError != null)
                            ? const Color(0xFFFDE68A)
                            : const Color(0xFFA7F3D0),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          (_gpsNotice != null || _discoveryError != null)
                              ? Icons.location_off_outlined
                              : Icons.gps_fixed,
                          size: 14,
                          color: (_gpsNotice != null || _discoveryError != null)
                              ? const Color(0xFFB45309)
                              : AppTheme.foodGreen,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _isDiscoveringRestaurants
                                ? 'Checking nearby outlets around $_deliveryCityLabel...'
                                : (_gpsNotice ?? _discoveryError!),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.slate900,
                            ),
                          ),
                        ),
                        if (!_isDiscoveringRestaurants &&
                            widget.apiClient != null)
                          TextButton(
                            onPressed: () => unawaited(
                              _discoverNearbyRestaurants(
                                acquireGps: _gpsNotice != null,
                                forceGpsOverride: _gpsNotice != null,
                              ),
                            ),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text(
                              'Retry',
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      hasQuery
                          ? 'Matching Outlets (${matchedResults.length})'
                          : 'Nearby Outlets',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                    if (!hasQuery)
                      Text(
                        '${matchedResults.length} found',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.mutedText(context),
                        ),
                      ),
                  ],
                ),

                const SizedBox(height: 10),

                // Compact Sort & Favourites chips
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    InkWell(
                      onTap: () => _update(
                        () => _showFavoritesOnly = !_showFavoritesOnly,
                      ),
                      borderRadius: BorderRadius.circular(18),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: _showFavoritesOnly
                              ? const Color(0xFFEF4444)
                              : AppTheme.chipSurface(context),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: _showFavoritesOnly
                                ? const Color(0xFFEF4444)
                                : AppTheme.subtleBorder(context),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _showFavoritesOnly
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              size: 13,
                              color: _showFavoritesOnly
                                  ? Colors.white
                                  : const Color(0xFFEF4444),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Favourites (${widget.favoriteRestaurantIds.length})',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: _showFavoritesOnly
                                    ? Colors.white
                                    : AppTheme.primaryText(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    _sortChip('Top Rated ★', RestaurantSortOption.rating),
                    _sortChip('Fastest', RestaurantSortOption.deliveryTime),
                    _sortChip('Lowest', RestaurantSortOption.price),
                  ],
                ),

                const SizedBox(height: 14),

                // Outlets List
                if (_isDiscoveringRestaurants && matchedResults.isEmpty)
                  const RestaurantListSkeleton(count: 3)
                else if (matchedResults.isEmpty)
                  GlassCard(
                    padding: const EdgeInsets.all(22),
                    borderRadius: 20,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(
                          Icons.storefront_outlined,
                          size: 32,
                          color: AppTheme.slate400,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          hasQuery
                              ? 'No matching dishes or outlets near $_deliveryCityLabel for "${_searchController.text.trim()}".'
                              : 'No approved partner restaurants cover $_deliveryAreaTitle ($_deliveryCityLabel) right now.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.mutedText(context),
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (hasQuery) ...[
                          OutlinedButton.icon(
                            onPressed: () =>
                                _update(() => _searchController.clear()),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: const StadiumBorder(),
                              side: BorderSide(
                                color: AppTheme.subtleBorder(context),
                              ),
                            ),
                            icon: const Icon(Icons.close_rounded, size: 16),
                            label: const Text(
                              'Clear Search',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        ElevatedButton.icon(
                          onPressed: _openDeliveryLocationSearchModal,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.foodGreen,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: const StadiumBorder(),
                            elevation: 0,
                          ),
                          icon: const Icon(
                            Icons.edit_location_alt,
                            size: 16,
                          ),
                          label: const Text(
                            'Change Delivery Area',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: matchedResults.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 16),
                    itemBuilder: (context, idx) =>
                        _buildPickMeOutletCard(matchedResults[idx]),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPickMeOutletCard(MatchedRestaurantResult item) {
    final rest = item.restaurant;
    final topItem = item.matchingItems.isNotEmpty
        ? item.matchingItems.first
        : null;
    final isFav = widget.favoriteRestaurantIds.contains(rest.id);
    final ratingPct = (rest.rating / 5.0 * 100).round().clamp(75, 99);
    final promoText =
        (rest.featuredPromo != null && rest.featuredPromo!.trim().isNotEmpty)
        ? rest.featuredPromo!.trim()
        : (_eligibleFoodOffers.isNotEmpty
              ? '${_eligibleFoodOffers.first.discountLabel} · ${_eligibleFoodOffers.first.promoCode}'
              : null);

    return Material(
      color: AppTheme.cardSurface(context),
      borderRadius: BorderRadius.circular(18),
      elevation: 1.5,
      shadowColor: Colors.black.withValues(alpha: 0.08),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openRestaurant(rest),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppTheme.subtleBorder(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Wide Banner Image (PickMe Screenshot 3)
              SizedBox(
                height: 146,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    FoodIllustration(
                      type: topItem?.illustrationType ?? rest.illustrationType,
                      imageUrl: rest.coverUrl.isNotEmpty
                          ? rest.coverUrl
                          : (topItem?.imageUrl.isNotEmpty == true
                              ? topItem!.imageUrl
                              : restaurantImageUrl(rest, widget.foodItems)),
                    ),
                    // Subtle scrim for legibility
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.14),
                              Colors.transparent,
                              Colors.black.withValues(alpha: 0.42),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // Top-Left Blue % Promo Pill
                    if (promoText != null)
                      Positioned(
                        top: 10,
                        left: 10,
                        right: 54,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.95),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 18,
                                  height: 18,
                                  decoration: const BoxDecoration(
                                    color: AppTheme.brandTeal,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.percent_rounded,
                                    size: 11,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    promoText,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.brandTeal,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 15,
                                  color: AppTheme.brandTeal,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    // Top-Right Circular Favorite Heart
                    Positioned(
                      top: 10,
                      right: 10,
                      child: Material(
                        color: Colors.white.withValues(alpha: 0.88),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => widget.onToggleFavorite?.call(rest.id),
                          child: Padding(
                            padding: const EdgeInsets.all(7),
                            child: Icon(
                              isFav
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              size: 19,
                              color: isFav
                                  ? const Color(0xFFEF4444)
                                  : AppTheme.slate800,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Bottom-Left Starting Price Pill
                    Positioned(
                      bottom: 10,
                      left: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          item.lowestMatchingPriceLKR > 0
                              ? 'From LKR ${formatLKR(item.lowestMatchingPriceLKR)}'
                              : 'Fresh Kitchen',
                          style: const TextStyle(
                            color: AppTheme.brandSunshine,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                    // Bottom-Right Closed / Status Badge
                    if (!rest.isOpen)
                      Positioned(
                        bottom: 10,
                        right: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEE2E2),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            rest.effectiveStatus == 'OUTSIDE_HOURS'
                                ? 'Outside Hours'
                                : (rest.effectiveStatus ==
                                          'TEMPORARILY_UNAVAILABLE'
                                      ? 'Paused'
                                      : 'Closed'),
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF991B1B),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              // Restaurant Info & Quick Action Footer
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            rest.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                        ),
                        if (!rest.isOpen) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEE2E2),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'Closed',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF991B1B),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        const Icon(
                          Icons.thumb_up_alt_rounded,
                          size: 14,
                          color: AppTheme.brandTeal,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            '$ratingPct% (${rest.reviewCount}+) · ${rest.deliveryTimeMins}min - ${rest.deliveryTimeMins + 10}min · Fee: LKR ${formatLKR(rest.deliveryFeeLKR)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.secondaryText(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Divider(height: 1, color: AppTheme.subtleBorder(context)),
                    const SizedBox(height: 8),
                    if (topItem != null)
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  topItem.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.primaryText(context),
                                  ),
                                ),
                                Text(
                                  'LKR ${formatLKR(topItem.effectivePriceLKR)}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.foodGreen,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            onPressed: rest.isOpen
                                ? () => _openCustomizeModal(topItem)
                                : null,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.brandSunshine,
                              foregroundColor: Colors.black,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 6,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18),
                              ),
                            ),
                            child: Text(
                              rest.isOpen ? '+ Add' : 'Closed',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          OutlinedButton(
                            onPressed: () => _openRestaurant(rest),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: AppTheme.foodGreen),
                              foregroundColor: AppTheme.foodGreen,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 6,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18),
                              ),
                            ),
                            child: const Text(
                              'Menu',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      )
                    else
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              rest.cuisineTags.isNotEmpty
                                  ? '${rest.cuisineTags.join(" · ")} Kitchen'
                                  : 'Tap to browse restaurant menu',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.mutedText(context),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () => _openRestaurant(rest),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: AppTheme.foodGreen),
                              foregroundColor: AppTheme.foodGreen,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 6,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18),
                              ),
                            ),
                            child: const Text(
                              'View Menu →',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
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
      ),
    );
  }

  Widget _buildPickMeRestaurantMenu(Restaurant rest) {
    final isDark = AppTheme.isDark(context);
    final isFav = widget.favoriteRestaurantIds.contains(rest.id);
    final ratingPct = (rest.rating / 5.0 * 100).round().clamp(75, 99);
    final eligibleOffers = _eligibleFoodOffers;

    final allItems = (_fetchedRestaurantItems != null)
        ? _fetchedRestaurantItems!
        : widget.foodItems.where((f) => f.restaurantId == rest.id).toList();
    final menuQuery = _menuSearchController.text.trim().toLowerCase();
    final activeItems = menuQuery.isEmpty
        ? allItems
        : allItems
              .where(
                (f) =>
                    f.name.toLowerCase().contains(menuQuery) ||
                    f.description.toLowerCase().contains(menuQuery) ||
                    f.category.toLowerCase().contains(menuQuery),
              )
              .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 170),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // HERO BANNER WITH OVERLAPPING EMBLEM (PickMe Screenshot 6)
          SizedBox(
            height: 112,
            child: Stack(
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 92,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      FoodIllustration(
                        type: rest.illustrationType,
                        imageUrl: restaurantImageUrl(rest, widget.foodItems),
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.45),
                              Colors.transparent,
                              Colors.black.withValues(alpha: 0.35),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // Top floating bar: All Restaurants + Favorite
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Material(
                            color: Colors.white.withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(22),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(22),
                              onTap: () => _update(() {
                                _selectedRestaurantId = null;
                                _menuSearchController.clear();
                              }),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.arrow_back_rounded,
                                      size: 18,
                                      color: AppTheme.slate900,
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'All Restaurants',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.slate900,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Material(
                            color: Colors.white.withValues(alpha: 0.92),
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () =>
                                  widget.onToggleFavorite?.call(rest.id),
                              child: Padding(
                                padding: const EdgeInsets.all(9),
                                child: Icon(
                                  isFav
                                      ? Icons.favorite_rounded
                                      : Icons.favorite_border_rounded,
                                  size: 20,
                                  color: isFav
                                      ? const Color(0xFFEF4444)
                                      : AppTheme.slate900,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Overlapping Circular Emblem
                Positioned(
                  bottom: 0,
                  left: 16,
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppTheme.cardSurface(context),
                        width: 3,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.14),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: CircleAvatar(
                      backgroundColor: AppTheme.foodGreen.withValues(
                        alpha: 0.12,
                      ),
                      child: const Icon(
                        Icons.storefront_rounded,
                        size: 30,
                        color: AppTheme.foodGreen,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // RESTAURANT INFO BLOCK
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        rest.name,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                    ),
                    if (!rest.isOpen)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'Closed',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF991B1B),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Icon(
                      Icons.location_on_outlined,
                      size: 14,
                      color: AppTheme.mutedText(context),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        '${rest.address} · ${rest.city}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.mutedText(context),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(
                      Icons.thumb_up_alt_rounded,
                      size: 14,
                      color: AppTheme.brandTeal,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        '$ratingPct% (${rest.reviewCount}+) · ${rest.deliveryTimeMins}min - ${rest.deliveryTimeMins + 10}min · Fee: LKR ${formatLKR(rest.deliveryFeeLKR)}${rest.minOrderLKR > 0 ? " · Min LKR ${formatLKR(rest.minOrderLKR)}" : ""}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.secondaryText(context),
                        ),
                      ),
                    ),
                  ],
                ),

                // Closed notice banner (verbatim text preserved)
                if (!rest.isOpen) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.schedule_rounded,
                          size: 17,
                          color: Color(0xFF991B1B),
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Currently Closed — You can view restaurant details and browse the menu. Ordering will resume automatically when the restaurant opens.',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF991B1B),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // Dashed-blue % Promo Chips (PickMe Screenshot 6)
                if (eligibleOffers.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 44,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: eligibleOffers.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, idx) {
                        final off = eligibleOffers[idx];
                        final applied = widget.appliedOffer?.id == off.id;
                        return InkWell(
                          onTap: () {
                            widget.onApplyOffer(applied ? null : off);
                            _idempotencyKey = null;
                            unawaited(_refreshEstimate());
                          },
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: applied
                                  ? AppTheme.brandTeal.withValues(alpha: 0.14)
                                  : (isDark
                                        ? Colors.white.withValues(alpha: 0.06)
                                        : const Color(0xFFF0F7FF)),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppTheme.brandTeal,
                                width: applied ? 1.8 : 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 20,
                                  height: 20,
                                  decoration: const BoxDecoration(
                                    color: AppTheme.brandTeal,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.percent_rounded,
                                    size: 12,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      off.discountLabel,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                        color: isDark
                                            ? AppTheme.skyBlue
                                            : AppTheme.brandTeal,
                                      ),
                                    ),
                                    Text(
                                      applied
                                          ? 'Applied (${off.promoCode})'
                                          : 'Code: ${off.promoCode}',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        color: AppTheme.mutedText(context),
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
                ],

                // In-Restaurant Search Input
                const SizedBox(height: 8),
                TextField(
                  controller: _menuSearchController,
                  onChanged: (_) => _update(() {}),
                  style: TextStyle(
                    fontSize: 13,
                    color: AppTheme.primaryText(context),
                  ),
                  decoration: InputDecoration(
                    hintText: 'Search in ${rest.name}',
                    hintStyle: TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.mutedText(context),
                    ),
                    filled: true,
                    fillColor: isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : AppTheme.slate100,
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: AppTheme.mutedText(context),
                    ),
                    suffixIcon: _menuSearchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 17),
                            onPressed: () =>
                                _update(() => _menuSearchController.clear()),
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),

                const SizedBox(height: 10),

                Text(
                  'Menu Dishes (${activeItems.length})',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.primaryText(context),
                  ),
                ),
                const SizedBox(height: 10),

                if (_loadingRestaurantMenu && activeItems.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(
                      child: CircularProgressIndicator(
                        color: AppTheme.foodGreen,
                      ),
                    ),
                  )
                else if (activeItems.isEmpty)
                  GlassCard(
                    padding: const EdgeInsets.all(20),
                    borderRadius: 16,
                    child: Text(
                      menuQuery.isNotEmpty
                          ? 'No dishes matching "$menuQuery" in ${rest.name}.'
                          : 'No menu dishes published by ${rest.name} yet.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.mutedText(context),
                      ),
                    ),
                  )
                else
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: activeItems.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 22,
                      color: AppTheme.subtleBorder(context),
                    ),
                    itemBuilder: (context, idx) {
                      final item = activeItems[idx];
                      final canOrder = item.isAvailable && rest.isOpen;
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.name,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.primaryText(context),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      'LKR ${formatLKR(item.effectivePriceLKR)}',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w900,
                                        color: AppTheme.primaryText(context),
                                      ),
                                    ),
                                    if (item.promoPriceLKR != null &&
                                        item.promoPriceLKR! < item.priceLKR)
                                      Text(
                                        'LKR ${formatLKR(item.priceLKR)}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          decoration:
                                              TextDecoration.lineThrough,
                                          color: AppTheme.slate400,
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  item.description,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.mutedText(context),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      '${item.prepTimeMins}m · ${item.calories} kcal',
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        color: AppTheme.slate400,
                                      ),
                                    ),
                                    InkWell(
                                      onTap: canOrder
                                          ? () => _openCustomizeModal(item)
                                          : null,
                                      borderRadius: BorderRadius.circular(14),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: canOrder
                                              ? AppTheme.foodGreen.withValues(
                                                  alpha: 0.12,
                                                )
                                              : AppTheme.softSurface(context),
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                        ),
                                        child: Text(
                                          !item.isAvailable
                                              ? 'Out of Stock'
                                              : !rest.isOpen
                                              ? 'Closed'
                                              : 'Customize',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            color: canOrder
                                                ? AppTheme.foodGreen
                                                : AppTheme.mutedText(context),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          // Right Dish Thumbnail + Floating + Button
                          SizedBox(
                            width: 92,
                            height: 92,
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: FoodIllustration(
                                      type: item.illustrationType,
                                      imageUrl: item.imageUrl,
                                    ),
                                  ),
                                ),
                                Positioned(
                                  right: 4,
                                  bottom: 4,
                                  child: Material(
                                    color: canOrder
                                        ? Colors.white
                                        : Colors.grey.shade300,
                                    shape: const CircleBorder(),
                                    elevation: 3,
                                    child: InkWell(
                                      customBorder: const CircleBorder(),
                                      onTap: canOrder
                                          ? () => _openCustomizeModal(item)
                                          : null,
                                      child: Padding(
                                        padding: const EdgeInsets.all(6),
                                        child: Icon(
                                          canOrder
                                              ? Icons.add_rounded
                                              : Icons.block_rounded,
                                          size: 18,
                                          color: canOrder
                                              ? AppTheme.slate900
                                              : AppTheme.slate500,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// PickMe Two-Tone Floating Cart Bar (Blue store header + Charcoal body + Yellow View Cart pill)
  Widget _buildPickMeFloatingCartBar(int totalCartUnits) {
    final bottomOffset = _showSearchOverlay ? 16.0 : 88.0;
    return Positioned(
      left: 14,
      right: 14,
      bottom: bottomOffset,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        elevation: 8,
        shadowColor: Colors.black.withValues(alpha: 0.28),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            _update(() {
              _showSearchOverlay = false;
              _showCheckoutModal = true;
              _checkoutError = null;
            });
            unawaited(_refreshEstimate());
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Teal Restaurant Strip
              Container(
                color: AppTheme.brandTeal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.storefront_rounded,
                        size: 13,
                        color: AppTheme.brandTeal,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.cart[0].restaurantName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Text(
                      '+LKR $_effectiveSavingsLKR Savings',
                      style: const TextStyle(
                        color: AppTheme.brandSoftMint,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              // Bottom Deep Teal Strip + Sunshine "View Cart" Pill
              Container(
                color: AppTheme.brandDeepTeal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$totalCartUnits Item${totalCartUnits == 1 ? '' : 's'}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'LKR ${formatLKR(_effectiveFinalPayableLKR)}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.brandSunshine,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'View Cart',
                            style: TextStyle(
                              color: AppTheme.brandDeepTeal,
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          SizedBox(width: 4),
                          Icon(
                            Icons.arrow_forward_rounded,
                            size: 16,
                            color: Colors.black,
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
      ),
    );
  }

  Widget _buildPickMeMyOrdersScreen() {
    final isDark = AppTheme.isDark(context);
    final bgColor = isDark ? AppTheme.darkPhoneBg : Colors.white;
    final ongoingBg = isDark ? AppTheme.darkPhoneBg : const Color(0xFFF3F4F6);
    const tabGold = Color(0xFFF5C451);
    final activeBooking = widget.activeFoodBooking;
    final hasOngoing =
        activeBooking != null &&
        activeBooking.status != 'Completed' &&
        activeBooking.status != 'Delivered' &&
        activeBooking.status != 'Cancelled';

    return Positioned.fill(
      child: Material(
        color: _myOrdersTabIndex == 1 && !hasOngoing ? ongoingBg : bgColor,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top bar: × My Orders
              Container(
                color: bgColor,
                padding: const EdgeInsets.fromLTRB(6, 6, 16, 6),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        color: AppTheme.primaryText(context),
                      ),
                      tooltip: 'Close My Orders',
                      onPressed: () =>
                          _update(() => _showMyOrdersScreen = false),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'My Orders',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                  ],
                ),
              ),
              // Two-tab header: Saved Carts | Ongoing
              Container(
                color: bgColor,
                child: Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => _update(() => _myOrdersTabIndex = 0),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: _myOrdersTabIndex == 0
                                    ? tabGold
                                    : AppTheme.subtleBorder(context),
                                width: _myOrdersTabIndex == 0 ? 2.5 : 1,
                              ),
                            ),
                          ),
                          child: Text(
                            'Saved Carts',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: _myOrdersTabIndex == 0
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: _myOrdersTabIndex == 0
                                  ? AppTheme.primaryText(context)
                                  : AppTheme.mutedText(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: InkWell(
                        onTap: () => _update(() => _myOrdersTabIndex = 1),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: _myOrdersTabIndex == 1
                                    ? tabGold
                                    : AppTheme.subtleBorder(context),
                                width: _myOrdersTabIndex == 1 ? 2.5 : 1,
                              ),
                            ),
                          ),
                          child: Text(
                            'Ongoing',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: _myOrdersTabIndex == 1
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: _myOrdersTabIndex == 1
                                  ? AppTheme.primaryText(context)
                                  : AppTheme.mutedText(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Body
              Expanded(
                child: _myOrdersTabIndex == 0
                    ? _buildMyOrdersSavedCartsTab(bgColor)
                    : _buildMyOrdersOngoingTab(
                        ongoingBg,
                        tabGold,
                        hasOngoing ? activeBooking : null,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMyOrdersSavedCartsTab(Color bgColor) {
    if (widget.cart.isEmpty) {
      return Container(
        color: bgColor,
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 160,
                height: 150,
                child: CustomPaint(painter: _SavedCartsNotePainter()),
              ),
              const SizedBox(height: 22),
              Text(
                'Save items to get notified when the outlet is open',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: AppTheme.primaryText(context),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final restaurantName = widget.cart.first.restaurantName;
    final totalUnits = widget.cart.fold<int>(0, (s, i) => s + i.quantity);
    final subtotal = widget.cart.fold<int>(
      0,
      (s, i) => s + (i.unitTotalLKR * i.quantity),
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        GlassCard(
          padding: const EdgeInsets.all(16),
          borderRadius: 18,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.storefront_rounded,
                    color: AppTheme.foodGreen,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      restaurantName,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                  ),
                  Text(
                    '$totalUnits ${totalUnits == 1 ? 'item' : 'items'}',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.mutedText(context),
                    ),
                  ),
                ],
              ),
              const Divider(height: 20),
              ...widget.cart.map(
                (item) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '${item.quantity}x ${item.foodItem.name}',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                      ),
                      Text(
                        'LKR ${formatLKR(item.unitTotalLKR * item.quantity)}',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () => _update(() {
                  _showMyOrdersScreen = false;
                  _showCheckoutModal = true;
                }),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.foodGreen,
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                child: Text(
                  'View Cart · LKR ${formatLKR(subtotal)}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMyOrdersOngoingTab(
    Color ongoingBg,
    Color tabGold,
    ActivityBooking? activeBooking,
  ) {
    if (activeBooking == null) {
      return Container(
        color: ongoingBg,
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
        child: Column(
          children: [
            const Spacer(),
            const SizedBox(
              width: 150,
              height: 150,
              child: CustomPaint(painter: _EmptyOngoingClipboardPainter()),
            ),
            const SizedBox(height: 20),
            Text(
              'There are no ongoing orders at the moment',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppTheme.mutedText(context),
              ),
            ),
            const Spacer(),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => _update(() => _showMyOrdersScreen = false),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF6D365),
                  foregroundColor: AppTheme.slate900,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: const StadiumBorder(),
                ),
                child: const Text(
                  'Explore More',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      color: ongoingBg,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          GlassCard(
            padding: const EdgeInsets.all(16),
            borderRadius: 18,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      activeBooking.id,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.mutedText(context),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: tabGold.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        activeBooking.status,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  activeBooking.title,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.primaryText(context),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'LKR ${formatLKR(activeBooking.totalPaidLKR)}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.foodGreen,
                  ),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: () {
                    _update(() => _showMyOrdersScreen = false);
                    widget.onGoToActivity();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF6D365),
                    foregroundColor: AppTheme.slate900,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Track Order',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// PickMe Food Search Overlay (Screenshots 4–5: Recent Searches, Popular Categories, inline dish results)
  Widget _buildPickMeSearchOverlay(
    List<MatchedRestaurantResult> matchedResults,
  ) {
    final isDark = AppTheme.isDark(context);
    final query = _searchController.text.trim();

    return Positioned.fill(
      child: Material(
        color: _pickMeCanvasBg(context),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Search Bar
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.arrow_back_rounded,
                        color: AppTheme.primaryText(context),
                      ),
                      onPressed: () =>
                          _update(() => _showSearchOverlay = false),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        autofocus: !_isAutomatedTest,
                        onChanged: (_) => _update(() {}),
                        onSubmitted: (val) => _update(() {
                          _recordRecentSearch(val);
                        }),
                        style: TextStyle(
                          fontSize: 14,
                          color: AppTheme.primaryText(context),
                        ),
                        decoration: InputDecoration(
                          hintText: 'Looking for something?',
                          hintStyle: TextStyle(
                            fontSize: 14,
                            color: AppTheme.mutedText(context),
                          ),
                          filled: true,
                          fillColor: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : AppTheme.slate100,
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            color: AppTheme.primaryText(context),
                          ),
                          suffixIcon: query.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                  ),
                                  onPressed: () =>
                                      _update(() => _searchController.clear()),
                                )
                              : null,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(26),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: AppTheme.subtleBorder(context)),

              Expanded(
                child: query.isEmpty
                    ? SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_recentSearches.isNotEmpty) ...[
                              Text(
                                'Recent Searches',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: _recentSearches.map((term) {
                                  return InkWell(
                                    onTap: () => _update(() {
                                      _searchController.text = term;
                                    }),
                                    borderRadius: BorderRadius.circular(20),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 7,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isDark
                                            ? Colors.white.withValues(
                                                alpha: 0.08,
                                              )
                                            : AppTheme.slate100,
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.history_rounded,
                                            size: 16,
                                            color: AppTheme.mutedText(context),
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            term,
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: AppTheme.primaryText(
                                                context,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                              const SizedBox(height: 20),
                            ],
                            if (widget.foodCategories.isNotEmpty) ...[
                              Text(
                                'Popular Categories',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                              const SizedBox(height: 12),
                              GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: widget.foodCategories.length,
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 4,
                                      childAspectRatio: 0.86,
                                      crossAxisSpacing: 8,
                                      mainAxisSpacing: 12,
                                    ),
                                itemBuilder: (context, idx) {
                                  final cat = widget.foodCategories[idx];
                                  return InkWell(
                                    onTap: () => _update(() {
                                      _searchController.text = cat.query;
                                      _recordRecentSearch(cat.name);
                                    }),
                                    borderRadius: BorderRadius.circular(14),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SizedBox(
                                          width: 58,
                                          height: 58,
                                          child: ClipOval(
                                            child: FoodIllustration(
                                              type: cat.illustrationType,
                                              imageUrl: cat.imageUrl,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          cat.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: AppTheme.primaryText(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],
                          ],
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 120),
                        children: [
                          Text(
                            "Showing results for '$query'",
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.mutedText(context),
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (matchedResults.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 40),
                              child: Center(
                                child: Text(
                                  'No restaurants or dishes found for "$query".',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: AppTheme.mutedText(context),
                                  ),
                                ),
                              ),
                            )
                          else
                            for (final res in matchedResults) ...[
                              Container(
                                margin: const EdgeInsets.only(bottom: 14),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: AppTheme.cardSurface(context),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: AppTheme.subtleBorder(context),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    InkWell(
                                      onTap: () {
                                        _recordRecentSearch(query);
                                        _openRestaurant(res.restaurant);
                                      },
                                      child: Row(
                                        children: [
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                            child: SizedBox(
                                              width: 44,
                                              height: 44,
                                              child: FoodIllustration(
                                                type: res
                                                    .restaurant
                                                    .illustrationType,
                                                imageUrl: restaurantImageUrl(
                                                  res.restaurant,
                                                  widget.foodItems,
                                                ),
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
                                                  res.restaurant.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w900,
                                                    color: AppTheme.primaryText(
                                                      context,
                                                    ),
                                                  ),
                                                ),
                                                Text(
                                                  '${res.restaurant.deliveryTimeMins}min - ${res.restaurant.deliveryTimeMins + 10}min · Fee: LKR ${formatLKR(res.restaurant.deliveryFeeLKR)}',
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    color: AppTheme.mutedText(
                                                      context,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Icon(
                                            Icons.chevron_right_rounded,
                                            color: AppTheme.mutedText(context),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (res.matchingItems.isNotEmpty) ...[
                                      const SizedBox(height: 10),
                                      Divider(
                                        height: 1,
                                        color: AppTheme.subtleBorder(context),
                                      ),
                                      const SizedBox(height: 8),
                                      for (final dish in res.matchingItems.take(
                                        3,
                                      ))
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 5,
                                          ),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      dish.name,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 13.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color:
                                                            AppTheme.primaryText(
                                                              context,
                                                            ),
                                                      ),
                                                    ),
                                                    Text(
                                                      'LKR ${formatLKR(dish.effectivePriceLKR)}',
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color:
                                                            AppTheme.foodGreen,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              InkWell(
                                                onTap:
                                                    res.restaurant.isOpen &&
                                                        dish.isAvailable
                                                    ? () {
                                                        _recordRecentSearch(
                                                          query,
                                                        );
                                                        _openCustomizeModal(
                                                          dish,
                                                        );
                                                      }
                                                    : null,
                                                borderRadius:
                                                    BorderRadius.circular(18),
                                                child: Container(
                                                  padding: const EdgeInsets.all(
                                                    6,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: const Color(
                                                      0xFFFCD36A,
                                                    ),
                                                    shape: BoxShape.circle,
                                                  ),
                                                  child: const Icon(
                                                    Icons.add_rounded,
                                                    size: 18,
                                                    color: Colors.black,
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
                            ],
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Full-Screen PickMe "My Cart" Checkout (Screenshots 7–10, 13, Video 00:33–01:12)
  Widget _buildPickMeCartScreen() {
    final isDark = AppTheme.isDark(context);
    final cartRest = _cartRestaurant;
    final cartRestName =
        cartRest?.name ??
        (widget.cart.isNotEmpty ? widget.cart[0].restaurantName : 'Restaurant');
    final eligibleOffers = _eligibleFoodOffers;

    // Frequently Bought Together: other dishes from same restaurant not already in cart
    final cartFoodIds = widget.cart.map((c) => c.foodItem.id).toSet();
    final sameRestDishes = widget.foodItems
        .where(
          (f) =>
              widget.cart.isNotEmpty &&
              f.restaurantId == widget.cart[0].restaurantId &&
              f.isAvailable &&
              !cartFoodIds.contains(f.id),
        )
        .take(6)
        .toList();

    final needsLocationConfirm =
        _fulfillmentType == 'delivery' && !_deliveryLocationConfirmed;

    return Positioned.fill(
      child: Material(
        color: _pickMeCanvasBg(context),
        child: Stack(
          children: [
            SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // TOP BAR: ← My Cart | Clear Cart
                  Container(
                    padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                    color: AppTheme.cardSurface(context),
                    child: Row(
                      children: [
                        IconButton(
                          icon: Icon(
                            Icons.arrow_back_rounded,
                            color: AppTheme.primaryText(context),
                          ),
                          onPressed: () => _update(() {
                            _showCheckoutModal = false;
                            _deliveryLocationConfirmed = false;
                          }),
                        ),
                        Expanded(
                          child: Text(
                            'My Cart',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            widget.onClearCart();
                            _update(() {
                              _showCheckoutModal = false;
                              _deliveryLocationConfirmed = false;
                            });
                          },
                          child: const Text(
                            'Clear Cart',
                            style: TextStyle(
                              color: Color(0xFFDC2626),
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: AppTheme.subtleBorder(context)),

                  // SCROLLABLE CART BODY
                  Expanded(
                    child: PrimaryScrollController.none(
                      child: SingleChildScrollView(
                        controller: _checkoutScrollController,
                        primary: false,
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // 1. Delivery | Self Pickup Segmented Toggle
                            Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : AppTheme.slate100,
                                borderRadius: BorderRadius.circular(28),
                              ),
                              child: Row(
                                children: [
                                  _fulfillmentSegmentBtn(
                                    value: 'delivery',
                                    label: 'Delivery',
                                    icon: Icons.delivery_dining_rounded,
                                  ),
                                  _fulfillmentSegmentBtn(
                                    value: 'self_pickup',
                                    label: 'Self Pickup',
                                    icon: Icons.directions_walk_rounded,
                                  ),
                                ],
                              ),
                            ),

                            const SizedBox(height: 14),

                            // 2. Location Row (Delivery or Self Pickup address)
                            InkWell(
                              key: const ValueKey(
                                'food_checkout_choose_location_btn',
                              ),
                              onTap: _fulfillmentType == 'delivery'
                                  ? _openDeliveryLocationSearchModal
                                  : null,
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppTheme.cardSurface(context),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: AppTheme.subtleBorder(context),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 18,
                                      backgroundColor:
                                          _fulfillmentType == 'delivery'
                                          ? AppTheme.brandSoftMint
                                          : AppTheme.brandSoftMint,
                                      child: Icon(
                                        _fulfillmentType == 'delivery'
                                            ? Icons.location_on_rounded
                                            : Icons.storefront_rounded,
                                        size: 20,
                                        color: _fulfillmentType == 'delivery'
                                            ? AppTheme.brandTeal
                                            : AppTheme.foodGreen,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _fulfillmentType == 'delivery'
                                                ? _deliveryAreaTitle
                                                : 'Pickup at $cartRestName',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.primaryText(
                                                context,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            _fulfillmentType == 'delivery'
                                                ? _deliveryCityLabel
                                                : (cartRest?.address ??
                                                      _deliveryCityLabel),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: AppTheme.mutedText(
                                                context,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (_fulfillmentType == 'delivery')
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: AppTheme.mutedText(context),
                                      ),
                                  ],
                                ),
                              ),
                            ),

                            // 3. Delivery Options Pills (when Delivery)
                            if (_fulfillmentType == 'delivery') ...[
                              const SizedBox(height: 16),
                              Text(
                                'Delivery Options',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children:
                                    const [
                                      'Meet outside',
                                      'Ring the bell',
                                      'Leave at door',
                                    ].map((opt) {
                                      final sel = _deliveryOption == opt;
                                      return InkWell(
                                        onTap: () => _update(
                                          () => _deliveryOption = opt,
                                        ),
                                        borderRadius: BorderRadius.circular(22),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: sel
                                                ? (isDark
                                                      ? AppTheme.foodGreen
                                                      : AppTheme.brandDeepTeal)
                                                : AppTheme.cardSurface(context),
                                            borderRadius: BorderRadius.circular(
                                              22,
                                            ),
                                            border: Border.all(
                                              color: sel
                                                  ? (isDark
                                                        ? AppTheme.foodGreen
                                                        : const Color(
                                                            0xFF1F2937,
                                                          ))
                                                  : AppTheme.subtleBorder(
                                                      context,
                                                    ),
                                            ),
                                          ),
                                          child: Text(
                                            opt,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: sel
                                                  ? Colors.white
                                                  : AppTheme.primaryText(
                                                      context,
                                                    ),
                                            ),
                                          ),
                                        ),
                                      );
                                    }).toList(),
                              ),
                            ],

                            const SizedBox(height: 14),

                            // 4. Alternative contact & Treat for a friend
                            Material(
                              color: AppTheme.cardSurface(context),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: BorderSide(
                                  color: AppTheme.subtleBorder(context),
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Column(
                                children: [
                                  ListTile(
                                    dense: true,
                                    leading: Icon(
                                      Icons.phone_in_talk_outlined,
                                      size: 20,
                                      color: AppTheme.primaryText(context),
                                    ),
                                    title: Text(
                                      'Alternative contact',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primaryText(context),
                                      ),
                                    ),
                                    subtitle: _alternativeContact.isNotEmpty
                                        ? Text(
                                            _alternativeContact,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: AppTheme.foodGreen,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          )
                                        : null,
                                    trailing: Icon(
                                      _alternativeContact.isNotEmpty
                                          ? Icons.edit_outlined
                                          : Icons.add_circle_outline_rounded,
                                      color: AppTheme.primaryBlue,
                                    ),
                                    onTap: _openAlternativeContactSheet,
                                  ),
                                  Divider(
                                    height: 1,
                                    color: AppTheme.subtleBorder(context),
                                  ),
                                  ListTile(
                                    dense: true,
                                    leading: Icon(
                                      Icons.card_giftcard_rounded,
                                      size: 20,
                                      color: AppTheme.primaryText(context),
                                    ),
                                    title: Text(
                                      'Is this order a treat for a friend?',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primaryText(context),
                                      ),
                                    ),
                                    subtitle: _treatFriendName.isNotEmpty
                                        ? Text(
                                            '$_treatFriendName${_treatFriendPhone.isNotEmpty ? " · $_treatFriendPhone" : ""}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: AppTheme.foodGreen,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          )
                                        : null,
                                    trailing: Icon(
                                      _treatFriendName.isNotEmpty
                                          ? Icons.edit_outlined
                                          : Icons.add_circle_outline_rounded,
                                      color: AppTheme.primaryBlue,
                                    ),
                                    onTap: _openTreatForFriendSheet,
                                  ),
                                ],
                              ),
                            ),

                            // 5. Instructions For Driver
                            if (_fulfillmentType == 'delivery') ...[
                              const SizedBox(height: 14),
                              Text(
                                'Instructions For Driver',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                              const SizedBox(height: 6),
                              TextField(
                                controller: _driverInstructionsController,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: AppTheme.primaryText(context),
                                ),
                                decoration: InputDecoration(
                                  hintText: 'Add your note here',
                                  hintStyle: TextStyle(
                                    fontSize: 13,
                                    color: AppTheme.mutedText(context),
                                  ),
                                  filled: true,
                                  fillColor: isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : AppTheme.slate100,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                              ),
                            ],

                            const SizedBox(height: 18),

                            // 6. Your Order + Order Details Card
                            Row(
                              children: [
                                Text(
                                  'Your Order',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                    color: AppTheme.primaryText(context),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: InkWell(
                                      onTap: () {
                                        if (cartRest != null) {
                                          _update(() {
                                            _showCheckoutModal = false;
                                            _selectedRestaurantId = cartRest.id;
                                          });
                                        }
                                      },
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              'From: $cartRestName',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w700,
                                                color: AppTheme.brandTeal,
                                              ),
                                            ),
                                          ),
                                          const Icon(
                                            Icons.chevron_right_rounded,
                                            size: 16,
                                            color: AppTheme.brandTeal,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: AppTheme.cardSurface(context),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: AppTheme.subtleBorder(context),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    'Order Details',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.mutedText(context),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  for (
                                    int i = 0;
                                    i < widget.cart.length;
                                    i++
                                  ) ...[
                                    if (i > 0)
                                      Divider(
                                        height: 18,
                                        color: AppTheme.subtleBorder(context),
                                      ),
                                    _buildCartLineItemRow(widget.cart[i]),
                                  ],
                                ],
                              ),
                            ),

                            // 7. Frequently Bought Together
                            if (sameRestDishes.isNotEmpty) ...[
                              const SizedBox(height: 18),
                              Text(
                                'Frequently Bought Together',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                height: 148,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: sameRestDishes.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 10),
                                  itemBuilder: (context, idx) {
                                    final dish = sameRestDishes[idx];
                                    return Container(
                                      width: 126,
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: AppTheme.cardSurface(context),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: AppTheme.subtleBorder(context),
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                            child: SizedBox(
                                              height: 62,
                                              child: FoodIllustration(
                                                type: dish.illustrationType,
                                                imageUrl: dish.imageUrl,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            dish.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.primaryText(
                                                context,
                                              ),
                                            ),
                                          ),
                                          const Spacer(),
                                          Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  'LKR ${formatLKR(dish.effectivePriceLKR)}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w800,
                                                    color: AppTheme.foodGreen,
                                                  ),
                                                ),
                                              ),
                                              InkWell(
                                                onTap: () =>
                                                    _quickAddFoodItem(dish),
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 7,
                                                        vertical: 3,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        AppTheme.brandSunshine,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          12,
                                                        ),
                                                  ),
                                                  child: const Text(
                                                    '+ Add',
                                                    style: TextStyle(
                                                      fontSize: 10.5,
                                                      fontWeight:
                                                          FontWeight.w900,
                                                      color: Colors.black,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],

                            const SizedBox(height: 18),

                            // 8. Bill Summary
                            Text(
                              'Bill Summary',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: AppTheme.cardSurface(context),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: AppTheme.subtleBorder(context),
                                ),
                              ),
                              child: Column(
                                children: [
                                  _billRow(
                                    'Sub Total (LKR)',
                                    formatLKR(_effectiveSubtotalLKR),
                                  ),
                                  const SizedBox(height: 8),
                                  _billRow(
                                    _fulfillmentType == 'self_pickup'
                                        ? 'Delivery Fee (Self Pickup)'
                                        : 'Delivery Fee (LKR)',
                                    formatLKR(_deliveryFeeLKR),
                                  ),
                                  if (_serviceFeeLKR > 0) ...[
                                    const SizedBox(height: 8),
                                    _billRow(
                                      'Service Fee (LKR)',
                                      formatLKR(_serviceFeeLKR),
                                    ),
                                  ],
                                  if (_effectiveDiscountLKR > 0) ...[
                                    const SizedBox(height: 8),
                                    _billRow(
                                      'Promo Discount (${widget.appliedOffer?.promoCode ?? ''})',
                                      '-${formatLKR(_effectiveDiscountLKR)}',
                                      valueColor: AppTheme.foodGreen,
                                    ),
                                  ],
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                    child: Divider(
                                      height: 1,
                                      color: AppTheme.subtleBorder(context),
                                    ),
                                  ),
                                  _billRow(
                                    'Total (LKR)',
                                    formatLKR(_effectiveFinalPayableLKR),
                                    isBold: true,
                                  ),
                                ],
                              ),
                            ),

                            const SizedBox(height: 14),

                            // 9. Payment Method Row (PickMe Screenshot 9: green icon + method + blue Change)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.cardSurface(context),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: AppTheme.subtleBorder(context),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: AppTheme.brandSoftMint,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      _paymentMethod.contains('Cash')
                                          ? Icons.payments_outlined
                                          : (_paymentMethod.contains('QR')
                                                ? Icons.qr_code_2_rounded
                                                : Icons.credit_card_rounded),
                                      size: 20,
                                      color: AppTheme.foodGreen,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Payment Method',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: AppTheme.mutedText(context),
                                          ),
                                        ),
                                        Text(
                                          _paymentMethod,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w800,
                                            color: AppTheme.primaryText(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: _openPaymentMethodSheet,
                                    child: const Text(
                                      'Change',
                                      style: TextStyle(
                                        color: AppTheme.brandTeal,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            const SizedBox(height: 16),

                            // 10. Promotions (strictly admin-approved, in-radius, under-cap)
                            Row(
                              children: [
                                Container(
                                  width: 24,
                                  height: 24,
                                  decoration: const BoxDecoration(
                                    color: AppTheme.brandTeal,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.percent_rounded,
                                    size: 14,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'Promotions',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w900,
                                    color: AppTheme.primaryText(context),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            if (eligibleOffers.isEmpty)
                              Text(
                                'No active approved vouchers in your area right now.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.mutedText(context),
                                ),
                              )
                            else
                              SizedBox(
                                height: 54,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: eligibleOffers.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 8),
                                  itemBuilder: (context, idx) {
                                    final off = eligibleOffers[idx];
                                    final applied =
                                        widget.appliedOffer?.id == off.id;
                                    return InkWell(
                                      onTap: () {
                                        widget.onApplyOffer(
                                          applied ? null : off,
                                        );
                                        _idempotencyKey = null;
                                        unawaited(_refreshEstimate());
                                      },
                                      borderRadius: BorderRadius.circular(12),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 8,
                                        ),
                                        decoration: BoxDecoration(
                                          color: applied
                                              ? AppTheme.brandTeal.withValues(
                                                  alpha: 0.14,
                                                )
                                              : (isDark
                                                    ? Colors.white.withValues(
                                                        alpha: 0.06,
                                                      )
                                                    : const Color(0xFFF0F7FF)),
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                          border: Border.all(
                                            color: AppTheme.brandTeal,
                                            width: applied ? 2 : 1,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.local_offer_outlined,
                                              size: 16,
                                              color: AppTheme.brandTeal,
                                            ),
                                            const SizedBox(width: 8),
                                            Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                Text(
                                                  '${off.promoCode} · ${off.discountLabel}',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w800,
                                                    color: isDark
                                                        ? AppTheme.skyBlue
                                                        : AppTheme.brandTeal,
                                                  ),
                                                ),
                                                Text(
                                                  applied
                                                      ? 'Tap to remove'
                                                      : 'Tap to apply',
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    color: AppTheme.mutedText(
                                                      context,
                                                    ),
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

                            const SizedBox(height: 14),

                            // 11. Warm Amber Savings Credit Banner
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFFF59E0B)
                                          .withValues(alpha: 0.15)
                                    : const Color(0xFFFFFBEB),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0xFFFDE68A),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.stars_rounded,
                                    size: 20,
                                    color: Color(0xFFD97706),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      '+${widget.savingsPct.round()}% Savings Credit: LKR $_effectiveSavingsLKR added to your GoDude Savings Wallet',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: isDark
                                            ? const Color(0xFFFDE68A)
                                            : const Color(0xFF92400E),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // STICKY PICKME BOTTOM FOOTER
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 12,
                          offset: const Offset(0, -3),
                        ),
                      ],
                      border: Border(
                        top: BorderSide(color: AppTheme.subtleBorder(context)),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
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
                              border: Border.all(
                                color: const Color(0xFFFECACA),
                              ),
                            ),
                            child: Text(
                              _checkoutError!,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF991B1B),
                              ),
                            ),
                          ),
                        ],
                        // Delivering to strip
                        InkWell(
                          onTap: _fulfillmentType == 'delivery'
                              ? _openDeliveryLocationSearchModal
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              children: [
                                Icon(
                                  _fulfillmentType == 'delivery'
                                      ? Icons.location_on_rounded
                                      : Icons.storefront_rounded,
                                  size: 16,
                                  color: _fulfillmentType == 'delivery'
                                      ? AppTheme.brandTeal
                                      : AppTheme.foodGreen,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    _fulfillmentType == 'delivery'
                                        ? 'Delivering to: ${_deliveryAddressController.text.trim().isNotEmpty ? _deliveryAddressController.text.trim() : _deliveryAreaTitle}'
                                        : 'Self Pickup at: $cartRestName',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.secondaryText(context),
                                    ),
                                  ),
                                ),
                                if (_fulfillmentType == 'delivery')
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 18,
                                    color: AppTheme.mutedText(context),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        // Primary CTA Button (Step A: Confirm delivery location | Step B: Place the Order)
                        SizedBox(
                          height: 52,
                          child: ElevatedButton(
                            key: needsLocationConfirm
                                ? const ValueKey('food_checkout_review_btn')
                                : const ValueKey('confirm_booking_submit_btn'),
                            onPressed: _isProcessingPayment
                                ? null
                                : (needsLocationConfirm
                                      ? _openConfirmDeliveryLocationStep
                                      : _handlePlaceOrder),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0E9F6E),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(28),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (!needsLocationConfirm) ...[
                                  const Icon(
                                    Icons.delivery_dining_rounded,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Flexible(
                                  child: Text(
                                    needsLocationConfirm
                                        ? 'Confirm delivery location'
                                        : 'Place the Order · LKR ${formatLKR(_effectiveFinalPayableLKR)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                                if (needsLocationConfirm) ...[
                                  const SizedBox(width: 8),
                                  const Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 19,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // CENTERED PROCESSING SPINNER CARD (Video 01:10)
            if (_isProcessingPayment)
              Positioned.fill(
                child: Container(
                  color: Colors.black.withValues(alpha: 0.35),
                  alignment: Alignment.center,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 22,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: const [
                        BoxShadow(color: Colors.black26, blurRadius: 20),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 34,
                          height: 34,
                          child: CircularProgressIndicator(
                            color: Color(0xFF0E9F6E),
                            strokeWidth: 3.2,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Placing your order...',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.primaryText(context),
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
    );
  }

  Widget _fulfillmentSegmentBtn({
    required String value,
    required String label,
    required IconData icon,
  }) {
    final active = _fulfillmentType == value;
    final isDark = AppTheme.isDark(context);
    return Expanded(
      child: InkWell(
        onTap: () {
          if (_fulfillmentType == value) return;
          _update(() {
            _fulfillmentType = value;
            _idempotencyKey = null;
            _serverEstimate = null;
            _checkoutError = null;
          });
          unawaited(_refreshEstimate());
        },
        borderRadius: BorderRadius.circular(24),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: active
                ? (isDark ? AppTheme.foodGreen : Colors.white)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
            boxShadow: active && !isDark
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: active
                    ? (isDark ? Colors.white : AppTheme.slate900)
                    : AppTheme.mutedText(context),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: active
                      ? (isDark ? Colors.white : AppTheme.slate900)
                      : AppTheme.mutedText(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCartLineItemRow(CartItem item) {
    final prepNote =
        _itemPrepNotes[item.cartItemId]?.trim() ??
        item.specialInstructions.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.foodItem.name,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${item.portion} · ${item.spiceLevel}${item.selectedAddons.isNotEmpty ? " · +${item.selectedAddons.map((a) => a.label).join(", ")}" : ""}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.mutedText(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'LKR ${formatLKR(item.unitTotalLKR * item.quantity)}',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            // Pill - qty + stepper
            Container(
              decoration: BoxDecoration(
                color: AppTheme.softSurface(context),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppTheme.subtleBorder(context)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: () {
                      widget.onUpdateCartQuantity(item.cartItemId, -1);
                      _idempotencyKey = null;
                      unawaited(_refreshEstimate());
                    },
                    borderRadius: BorderRadius.circular(20),
                    child: const Padding(
                      padding: EdgeInsets.all(7),
                      child: Icon(Icons.remove_rounded, size: 16),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      '${item.quantity}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: () {
                      widget.onUpdateCartQuantity(item.cartItemId, 1);
                      _idempotencyKey = null;
                      unawaited(_refreshEstimate());
                    },
                    borderRadius: BorderRadius.circular(20),
                    child: const Padding(
                      padding: EdgeInsets.all(7),
                      child: Icon(Icons.add_rounded, size: 16),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        InkWell(
          onTap: () => _openPrepNoteSheet(item),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.edit_note_rounded,
                  size: 16,
                  color: AppTheme.brandTeal,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    prepNote.isNotEmpty
                        ? 'Prep Note: $prepNote'
                        : 'Add Prep Note',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.brandTeal,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _billRow(
    String label,
    String value, {
    bool isBold = false,
    Color? valueColor,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: isBold ? 15 : 13,
              fontWeight: isBold ? FontWeight.w900 : FontWeight.w500,
              color: isBold
                  ? AppTheme.primaryText(context)
                  : AppTheme.secondaryText(context),
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: isBold ? 15.5 : 13.5,
            fontWeight: isBold ? FontWeight.w900 : FontWeight.w700,
            color: valueColor ?? AppTheme.primaryText(context),
          ),
        ),
      ],
    );
  }

  /// PickMe "Confirm your location" Draggable Map Screen (Screenshot 11, Video 00:53–00:57)
  Widget _buildConfirmLocationMapScreen() {
    final pin =
        _confirmPinCoord ??
        LatLngCoord(lat: _activeDeliveryLat, lng: _activeDeliveryLng);

    return Positioned.fill(
      child: Material(
        color: _pickMeCanvasBg(context),
        child: Stack(
          children: [
            // Full-screen Map
            Positioned.fill(
              bottom: 205,
              child: Stack(
                children: [
                  if (_isAutomatedTest || _useDesktopStaticMap)
                    Positioned.fill(
                      child: LiveRouteMap(
                        height: double.infinity,
                        borderRadius: 0,
                        showOverlays: false,
                        origin: SriLankaLocation(
                          id: 'food-confirm-pin',
                          name: _confirmPinTitle,
                          area: _confirmPinCity,
                          city: _confirmPinCity,
                          address: _confirmPinTitle,
                          lat: pin.lat,
                          lng: pin.lng,
                        ),
                        destination: null,
                        vehicleType: VehicleTypeId.bike,
                        distanceKm: 0,
                        etaMins: 0,
                        onTapMap: (c) => _resolveConfirmMapPin(c.lat, c.lng),
                      ),
                    )
                  else
                    Positioned.fill(
                      child: gmap.GoogleMap(
                        style: GodudeMapTheme.styleOf(context),
                        buildingsEnabled: false,
                        initialCameraPosition: gmap.CameraPosition(
                          target: gmap.LatLng(pin.lat, pin.lng),
                          zoom: 16.5,
                        ),
                        myLocationEnabled: true,
                        myLocationButtonEnabled: false,
                        zoomControlsEnabled: false,
                        onCameraMoveStarted: () =>
                            _update(() => _confirmPinDragging = true),
                        onCameraMove: (pos) {
                          _confirmPinCoord = LatLngCoord(
                            lat: pos.target.latitude,
                            lng: pos.target.longitude,
                          );
                        },
                        onCameraIdle: () {
                          _update(() => _confirmPinDragging = false);
                          final p = _confirmPinCoord;
                          if (p != null) {
                            _resolveConfirmMapPin(p.lat, p.lng);
                          }
                        },
                      ),
                    ),

                  // Center PickMe Orange Target Pin + Dark Pill "Your selected location"
                  Center(
                    child: IgnorePointer(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            transform: Matrix4.translationValues(
                              0,
                              _confirmPinDragging ? -10 : 0,
                              0,
                            ),
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppTheme.brandTeal,
                                width: 4,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Colors.black26,
                                  blurRadius: 8,
                                  offset: Offset(0, 3),
                                ),
                              ],
                            ),
                            alignment: Alignment.center,
                            child: Container(
                              width: 10,
                              height: 10,
                              decoration: const BoxDecoration(
                                color: AppTheme.brandTeal,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.brandDeepTeal,
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: const [
                                BoxShadow(color: Colors.black26, blurRadius: 8),
                              ],
                            ),
                            child: const Text(
                              'Your selected location',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Top-left circular ← Back Button
                  Positioned(
                    top: 12,
                    left: 14,
                    child: SafeArea(
                      child: Material(
                        color: Colors.white,
                        shape: const CircleBorder(),
                        elevation: 4,
                        child: InkWell(
                          key: const ValueKey('confirm_screen_go_back_btn'),
                          customBorder: const CircleBorder(),
                          onTap: () =>
                              _update(() => _showConfirmLocationMap = false),
                          child: const Padding(
                            padding: EdgeInsets.all(10),
                            child: Icon(
                              Icons.arrow_back_rounded,
                              size: 22,
                              color: AppTheme.slate900,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Bottom-right circular GPS recenter button
                  Positioned(
                    right: 14,
                    bottom: 18,
                    child: Material(
                      color: Colors.white,
                      shape: const CircleBorder(),
                      elevation: 4,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () async {
                          if (widget.locationService != null) {
                            final fix = await widget.locationService!
                                .getCurrentFixDetailed();
                            if (fix.fix != null && mounted) {
                              _resolveConfirmMapPin(fix.fix!.lat, fix.fix!.lng);
                            }
                          }
                        },
                        child: const Padding(
                          padding: EdgeInsets.all(11),
                          child: Icon(
                            Icons.my_location_rounded,
                            size: 21,
                            color: AppTheme.slate900,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Bottom White Sheet: Confirm your location
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
                decoration: BoxDecoration(
                  color: AppTheme.cardSurface(context),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 16,
                      offset: Offset(0, -4),
                    ),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Confirm your location',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.softSurface(context),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AppTheme.subtleBorder(context),
                          ),
                        ),
                        child: Row(
                          children: [
                            const CircleAvatar(
                              radius: 16,
                              backgroundColor: AppTheme.brandSoftMint,
                              child: Icon(
                                Icons.location_on_rounded,
                                size: 18,
                                color: AppTheme.brandTeal,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _confirmPinResolving
                                        ? 'Resolving address...'
                                        : _confirmPinTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                  Text(
                                    _confirmPinCity,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.mutedText(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 50,
                        child: ElevatedButton(
                          key: const ValueKey('food_confirm_pin_btn'),
                          onPressed: _confirmPinAndProceedToSaveAddress,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.brandSunshine,
                            foregroundColor: Colors.black,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(26),
                            ),
                          ),
                          child: const Text(
                            'Confirm',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
                            ),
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
      ),
    );
  }

  /// PickMe "Save your address details" Screen (Screenshot 12, Video 00:58–01:02)
  Widget _buildSaveAddressDetailsScreen() {
    final isDark = AppTheme.isDark(context);
    return Positioned.fill(
      child: Material(
        color: _pickMeCanvasBg(context),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top bar: ← Save your address details | Skip
              Container(
                padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                color: AppTheme.cardSurface(context),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.arrow_back_rounded,
                        color: AppTheme.primaryText(context),
                      ),
                      onPressed: () => _update(() {
                        _showSaveAddressScreen = false;
                        _showConfirmLocationMap = true;
                      }),
                    ),
                    Expanded(
                      child: Text(
                        'Save your address details',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('food_save_address_skip_btn'),
                      onPressed: () =>
                          unawaited(_completeSaveAddress(skip: true)),
                      child: const Text(
                        'Skip',
                        style: TextStyle(
                          color: AppTheme.brandTeal,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: AppTheme.subtleBorder(context)),

              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Mini Map Preview with "Move pin" pill
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: SizedBox(
                          height: 145,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              LiveRouteMap(
                                height: 145,
                                borderRadius: 16,
                                showOverlays: false,
                                origin: SriLankaLocation(
                                  id: 'save-addr-mini',
                                  name: _deliveryAreaTitle,
                                  area: _deliveryCityLabel,
                                  city: _deliveryCityLabel,
                                  address: _deliveryAddressController.text,
                                  lat: _activeDeliveryLat,
                                  lng: _activeDeliveryLng,
                                ),
                                destination: null,
                                vehicleType: VehicleTypeId.bike,
                                distanceKm: 0,
                                etaMins: 0,
                              ),
                              Center(
                                child: Container(
                                  width: 24,
                                  height: 24,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: AppTheme.brandTeal,
                                      width: 3.5,
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                right: 10,
                                bottom: 10,
                                child: Material(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(18),
                                  elevation: 3,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(18),
                                    onTap: () => _update(() {
                                      _showSaveAddressScreen = false;
                                      _showConfirmLocationMap = true;
                                    }),
                                    child: const Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 11,
                                        vertical: 6,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.pin_drop_outlined,
                                            size: 14,
                                            color: AppTheme.slate900,
                                          ),
                                          SizedBox(width: 4),
                                          Text(
                                            'Move pin',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.slate900,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 18),

                      Text(
                        'Save Address as*',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: const ['Home', 'Work', 'Other'].map((tag) {
                          final sel =
                              _saveAddrLabelController.text
                                  .trim()
                                  .toLowerCase() ==
                              tag.toLowerCase();
                          return ChoiceChip(
                            label: Text(tag),
                            selected: sel,
                            onSelected: (_) => _update(
                              () => _saveAddrLabelController.text = tag,
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _saveAddrLabelController,
                        onChanged: (_) => _update(() {}),
                        style: TextStyle(
                          fontSize: 14,
                          color: AppTheme.primaryText(context),
                        ),
                        decoration: InputDecoration(
                          hintText: 'Eg: Home / Work',
                          filled: true,
                          fillColor: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : AppTheme.slate100,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),

                      const SizedBox(height: 14),
                      Text(
                        'Address Line 1*',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _saveAddrLine1Controller,
                        style: TextStyle(
                          fontSize: 14,
                          color: AppTheme.primaryText(context),
                        ),
                        decoration: InputDecoration(
                          hintText: 'House / Street / Area',
                          filled: true,
                          fillColor: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : AppTheme.slate100,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),

                      const SizedBox(height: 14),
                      Text(
                        'Address Line 2 (Optional)',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _saveAddrLine2Controller,
                        style: TextStyle(
                          fontSize: 14,
                          color: AppTheme.primaryText(context),
                        ),
                        decoration: InputDecoration(
                          hintText: 'Apartment, Floor, Landmark',
                          filled: true,
                          fillColor: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : AppTheme.slate100,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Bottom Save & Continue button
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                color: AppTheme.cardSurface(context),
                child: SizedBox(
                  height: 50,
                  child: ElevatedButton(
                    onPressed: _savingAddress
                        ? null
                        : () => unawaited(_completeSaveAddress(skip: false)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.brandSunshine,
                      foregroundColor: Colors.black,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(26),
                      ),
                    ),
                    child: _savingAddress
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.black,
                            ),
                          )
                        : const Text(
                            'Save & Continue',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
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
  }

  /// PickMe Live Food Order Tracking Screen (Video 01:14–01:26)
  Widget _buildLiveOrderTrackingScreen() {
    final r = _confirmedReceipt!;
    final isDark = AppTheme.isDark(context);
    final statusLower = r.status.toLowerCase();

    int stepIdx =
        0; // 0: waiting, 1: Accepted, 2: Ready, 3: Picked-up, 4: Delivered
    String headline = 'Waiting for the Merchant Partner to accept your order.';
    IconData centerIcon = Icons.receipt_long_rounded;
    if (statusLower.contains('deliver') && !statusLower.contains('out for')) {
      stepIdx = 4;
      headline = 'Order Delivered! Enjoy your meal.';
      centerIcon = Icons.check_circle_rounded;
    } else if (statusLower.contains('picked') ||
        statusLower.contains('out for') ||
        statusLower.contains('way')) {
      stepIdx = 3;
      headline = 'Your rider has picked up your order and is on the way!';
      centerIcon = Icons.delivery_dining_rounded;
    } else if (statusLower.contains('ready')) {
      stepIdx = 2;
      headline = 'Your order is ready for pickup!';
      centerIcon = Icons.shopping_bag_rounded;
    } else if (statusLower.contains('prepar') ||
        statusLower.contains('accept')) {
      stepIdx = 1;
      headline = 'Merchant Partner accepted! Preparing your fresh order.';
      centerIcon = Icons.restaurant_rounded;
    }

    final canCancel = stepIdx < 3 && !statusLower.contains('cancel');

    return Positioned.fill(
      child: Material(
        color: _pickMeCanvasBg(context),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top bar: ← ORD-... | Cancel
              Container(
                padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                color: AppTheme.cardSurface(context),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.arrow_back_rounded,
                        color: AppTheme.primaryText(context),
                      ),
                      onPressed: () => _update(() => _confirmedReceipt = null),
                    ),
                    Expanded(
                      child: Text(
                        r.id,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                    ),
                    if (canCancel)
                      TextButton(
                        key: const ValueKey('food_order_cancel_btn'),
                        onPressed: _openOrderCancelConfirmSheet,
                        child: const Text(
                          'Cancel',
                          style: TextStyle(
                            color: Color(0xFFDC2626),
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Divider(height: 1, color: AppTheme.subtleBorder(context)),

              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 4-Step Progress Stepper: Accepted — Ready — Picked-up — Delivered
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 16,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.cardSurface(context),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: AppTheme.subtleBorder(context),
                          ),
                        ),
                        child: Row(
                          children: [
                            _orderStepDot('Accepted', 1, stepIdx),
                            _orderStepLine(stepIdx >= 2),
                            _orderStepDot('Ready', 2, stepIdx),
                            _orderStepLine(stepIdx >= 3),
                            _orderStepDot('Picked-up', 3, stepIdx),
                            _orderStepLine(stepIdx >= 4),
                            _orderStepDot('Delivered', 4, stepIdx),
                          ],
                        ),
                      ),

                      const SizedBox(height: 22),

                      // Center Visual Status Card
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 28,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.cardSurface(context),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: AppTheme.subtleBorder(context),
                          ),
                        ),
                        child: Column(
                          children: [
                            Container(
                              width: 84,
                              height: 84,
                              decoration: BoxDecoration(
                                color: AppTheme.foodGreen.withValues(
                                  alpha: 0.12,
                                ),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                centerIcon,
                                size: 42,
                                color: AppTheme.foodGreen,
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              headline,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${r.title} · Est. ${r.etaMins} mins · ${r.paymentMethod}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.mutedText(context),
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 16),

                      // Expandable Order Details Accordion
                      Material(
                        color: AppTheme.cardSurface(context),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                            color: AppTheme.subtleBorder(context),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            ListTile(
                              title: Text(
                                'Order Details',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                              subtitle: Text(
                                'Total: LKR ${formatLKR(r.totalPaidLKR)}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.foodGreen,
                                ),
                              ),
                              trailing: Icon(
                                _orderDetailsExpanded
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                color: AppTheme.primaryText(context),
                              ),
                              onTap: () => _update(
                                () => _orderDetailsExpanded =
                                    !_orderDetailsExpanded,
                              ),
                            ),
                            if (_orderDetailsExpanded) ...[
                              Divider(
                                height: 1,
                                color: AppTheme.subtleBorder(context),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      'Restaurant: ${r.title}',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primaryText(context),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Delivery: ${r.destinationAddress}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: AppTheme.mutedText(context),
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    _billRow(
                                      'Food Subtotal',
                                      'LKR ${formatLKR(r.subtotalLKR)}',
                                    ),
                                    const SizedBox(height: 4),
                                    _billRow(
                                      'Delivery Fee',
                                      'LKR ${formatLKR(r.deliveryOrServiceFeeLKR)}',
                                    ),
                                    if (r.discountLKR > 0) ...[
                                      const SizedBox(height: 4),
                                      _billRow(
                                        'Discount',
                                        '-LKR ${formatLKR(r.discountLKR)}',
                                        valueColor: AppTheme.foodGreen,
                                      ),
                                    ],
                                    const Divider(height: 14),
                                    _billRow(
                                      'Total Paid',
                                      'LKR ${formatLKR(r.totalPaidLKR)}',
                                      isBold: true,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),

                      const SizedBox(height: 14),

                      // Savings Credit Confirmation Pill
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppTheme.foodGreen.withValues(alpha: 0.16)
                              : AppTheme.brandSoftMint,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.stars_rounded,
                              size: 20,
                              color: AppTheme.foodGreen,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '+LKR ${r.savingsEarnedLKR} Credited to Savings Wallet (${widget.savingsPct.round()}% Delivery Savings)',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.foodGreen,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Bottom Activity Hub CTA
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                color: AppTheme.cardSurface(context),
                child: SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () {
                      _update(() => _confirmedReceipt = null);
                      widget.onGoToActivity();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryBlue,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    child: const Text(
                      'Track Live in Activity Hub →',
                      style: TextStyle(
                        fontSize: 14,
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
  }

  Widget _orderStepDot(String label, int stepNum, int currentStep) {
    final completed = currentStep >= stepNum;
    final active = currentStep == stepNum - 1 && stepNum == 1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: completed
                ? AppTheme.foodGreen
                : (active
                      ? AppTheme.brandSunshine
                      : AppTheme.softSurface(context)),
            shape: BoxShape.circle,
            border: Border.all(
              color: completed
                  ? AppTheme.foodGreen
                  : (active
                        ? const Color(0xFFD97706)
                        : AppTheme.subtleBorder(context)),
              width: 2,
            ),
          ),
          child: completed
              ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
              : null,
        ),
        const SizedBox(height: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: completed ? FontWeight.w800 : FontWeight.w600,
            color: completed
                ? AppTheme.primaryText(context)
                : AppTheme.mutedText(context),
          ),
        ),
      ],
    );
  }

  Widget _orderStepLine(bool active) {
    return Expanded(
      child: Container(
        height: 2.5,
        margin: const EdgeInsets.only(bottom: 18),
        color: active ? AppTheme.foodGreen : AppTheme.subtleBorder(context),
      ),
    );
  }

  /// PickMe Order Cancellation Confirmation Bottom Sheet (Video 01:17)
  Future<void> _openOrderCancelConfirmSheet() async {
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        decoration: BoxDecoration(
          color: AppTheme.cardSurface(ctx),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Order cancellation',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: AppTheme.primaryText(ctx),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Are you sure you want to cancel this order?',
                style: TextStyle(
                  fontSize: 14,
                  color: AppTheme.secondaryText(ctx),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      child: const Text(
                        'No',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      key: const ValueKey('food_cancel_confirm_yes_btn'),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.brandSunshine,
                        foregroundColor: Colors.black,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      child: const Text(
                        'Yes',
                        style: TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed == true && mounted) {
      _update(() {
        _showCancelReasonsScreen = true;
        _selectedCancelReason = null;
      });
    }
  }

  /// PickMe Full-Screen "Cancellation reasons" (Video 01:19–01:25)
  Widget _buildCancelReasonsScreen() {
    return Positioned.fill(
      child: Material(
        color: _pickMeCanvasBg(context),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                color: AppTheme.cardSurface(context),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.arrow_back_rounded,
                        color: AppTheme.primaryText(context),
                      ),
                      onPressed: () =>
                          _update(() => _showCancelReasonsScreen = false),
                    ),
                    Expanded(
                      child: Text(
                        'Cancellation reasons',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: AppTheme.subtleBorder(context)),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(
                      'Please select a reason for cancelling your order',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: AppTheme.mutedText(context),
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (final reason in _FoodsViewState._foodCancelReasons)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Material(
                          color: AppTheme.cardSurface(context),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(
                              color: _selectedCancelReason == reason
                                  ? const Color(0xFFD97706)
                                  : AppTheme.subtleBorder(context),
                              width: _selectedCancelReason == reason ? 1.8 : 1,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            onTap: () =>
                                _update(() => _selectedCancelReason = reason),
                            leading: Icon(
                              _selectedCancelReason == reason
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_unchecked_rounded,
                              color: _selectedCancelReason == reason
                                  ? const Color(0xFFD97706)
                                  : AppTheme.mutedText(context),
                            ),
                            title: Text(
                              reason,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                color: AppTheme.cardSurface(context),
                child: SizedBox(
                  height: 50,
                  child: ElevatedButton(
                    key: const ValueKey('food_cancel_submit_btn'),
                    onPressed:
                        (_selectedCancelReason == null || _isCancellingOrder)
                        ? null
                        : () => unawaited(_submitOrderCancellation()),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.brandSunshine,
                      foregroundColor: Colors.black,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(26),
                      ),
                    ),
                    child: _isCancellingOrder
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.black,
                            ),
                          )
                        : const Text(
                            'Submit',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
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
  }

  /// Helper circular icon button in Food Home header
  Widget _pickMeCircleIconBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Color? iconColor,
  }) {
    final isDark = AppTheme.isDark(context);
    return Material(
      color: isDark
          ? Colors.white.withValues(alpha: 0.12)
          : Colors.white.withValues(alpha: 0.9),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: Padding(
            padding: const EdgeInsets.all(9),
            child: Icon(
              icon,
              size: 20,
              color: iconColor ?? AppTheme.primaryText(context),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openPaymentMethodSheet() async {
    final methods = const [
      ('Cash on Delivery', Icons.payments_outlined),
      ('Card (PayHere)', Icons.credit_card_rounded),
      ('LankaPay QR', Icons.qr_code_2_rounded),
    ];
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
        decoration: BoxDecoration(
          color: AppTheme.cardSurface(ctx),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Select Payment Method',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                  color: AppTheme.primaryText(ctx),
                ),
              ),
              const SizedBox(height: 12),
              for (final (label, icon) in methods)
                ListTile(
                  leading: Icon(icon, color: AppTheme.foodGreen),
                  title: Text(
                    label,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primaryText(ctx),
                    ),
                  ),
                  trailing: _paymentMethod == label
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: AppTheme.foodGreen,
                        )
                      : null,
                  onTap: () => Navigator.of(ctx).pop(label),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null && mounted) {
      _update(() => _paymentMethod = chosen);
    }
  }

  Future<void> _openAlternativeContactSheet() async {
    final ctrl = TextEditingController(text: _alternativeContact);
    final res = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          decoration: BoxDecoration(
            color: AppTheme.cardSurface(ctx),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Alternative Contact',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.primaryText(ctx),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    hintText: 'e.g. +94 77 123 4567',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.brandSunshine,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  child: const Text(
                    'Save Contact',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    ctrl.dispose();
    if (res != null && mounted) {
      _update(() => _alternativeContact = res);
    }
  }

  Future<void> _openTreatForFriendSheet() async {
    final nameCtrl = TextEditingController(text: _treatFriendName);
    final phoneCtrl = TextEditingController(text: _treatFriendPhone);
    final res = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          decoration: BoxDecoration(
            color: AppTheme.cardSurface(ctx),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Treat for a Friend',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.primaryText(ctx),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    hintText: "Friend's Name",
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    hintText: "Friend's Phone Number",
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: () =>
                      Navigator.of(ctx)
                          .pop((nameCtrl.text.trim(), phoneCtrl.text.trim())),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.brandSunshine,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  child: const Text(
                    'Save Recipient',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    nameCtrl.dispose();
    phoneCtrl.dispose();
    if (res != null && mounted) {
      _update(() {
        _treatFriendName = res.$1;
        _treatFriendPhone = res.$2;
      });
    }
  }

  Future<void> _openPrepNoteSheet(CartItem item) async {
    final ctrl = TextEditingController(
      text: _itemPrepNotes[item.cartItemId] ?? item.specialInstructions,
    );
    final res = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          decoration: BoxDecoration(
            color: AppTheme.cardSurface(ctx),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Prep Note · ${item.foodItem.name}',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.primaryText(ctx),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  maxLines: 2,
                  decoration: InputDecoration(
                    hintText: 'e.g. No onions, extra spicy gravy on the side',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.brandSunshine,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  child: const Text(
                    'Save Prep Note',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    ctrl.dispose();
    if (res != null && mounted) {
      _update(() => _itemPrepNotes[item.cartItemId] = res);
    }
  }
}

class _SavedCartsNotePainter extends CustomPainter {
  const _SavedCartsNotePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Soft warm cream organic backdrop
    final blobPaint = Paint()..color = const Color(0xFFFAF3DC);
    final blobPath = Path()
      ..moveTo(w * 0.16, h * 0.34)
      ..quadraticBezierTo(w * 0.24, h * 0.08, w * 0.62, h * 0.14)
      ..quadraticBezierTo(w * 0.96, h * 0.22, w * 0.88, h * 0.62)
      ..quadraticBezierTo(w * 0.80, h * 0.94, w * 0.42, h * 0.90)
      ..quadraticBezierTo(w * 0.06, h * 0.84, w * 0.16, h * 0.34)
      ..close();
    canvas.drawPath(blobPath, blobPaint);

    // Back note shadow sheet
    final backNotePaint = Paint()..color = const Color(0xFFF3BA95);
    final backPath = Path()
      ..moveTo(w * 0.44, h * 0.22)
      ..lineTo(w * 0.78, h * 0.36)
      ..quadraticBezierTo(w * 0.70, h * 0.66, w * 0.60, h * 0.82)
      ..lineTo(w * 0.30, h * 0.72)
      ..close();
    canvas.drawPath(backPath, backNotePaint);

    // Front pinned note
    final notePaint = Paint()..color = const Color(0xFFFAD7BC);
    final notePath = Path()
      ..moveTo(w * 0.42, h * 0.20)
      ..lineTo(w * 0.74, h * 0.33)
      ..quadraticBezierTo(w * 0.60, h * 0.62, w * 0.48, h * 0.78)
      ..lineTo(w * 0.20, h * 0.64)
      ..quadraticBezierTo(w * 0.34, h * 0.42, w * 0.42, h * 0.20)
      ..close();
    canvas.drawPath(notePath, notePaint);

    // White lines on the note
    final linePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.9)
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(w * 0.44, h * 0.34),
      Offset(w * 0.62, h * 0.41),
      linePaint,
    );
    canvas.drawLine(
      Offset(w * 0.40, h * 0.42),
      Offset(w * 0.56, h * 0.48),
      linePaint,
    );
    canvas.drawLine(
      Offset(w * 0.32, h * 0.54),
      Offset(w * 0.44, h * 0.59),
      linePaint,
    );
    canvas.drawLine(
      Offset(w * 0.29, h * 0.61),
      Offset(w * 0.41, h * 0.66),
      linePaint,
    );

    // Orange-red pushpin at top
    final pinPaint = Paint()..color = const Color(0xFFE66A3C);
    canvas.drawCircle(Offset(w * 0.54, h * 0.20), 6, pinPaint);
    canvas.drawCircle(Offset(w * 0.57, h * 0.16), 4.5, pinPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _EmptyOngoingClipboardPainter extends CustomPainter {
  const _EmptyOngoingClipboardPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Soft warm cream organic backdrop
    final blobPaint = Paint()..color = const Color(0xFFFAF1D6);
    final blobPath = Path()
      ..moveTo(w * 0.14, h * 0.32)
      ..quadraticBezierTo(w * 0.22, h * 0.10, w * 0.58, h * 0.16)
      ..quadraticBezierTo(w * 0.92, h * 0.24, w * 0.86, h * 0.62)
      ..quadraticBezierTo(w * 0.80, h * 0.90, w * 0.42, h * 0.86)
      ..quadraticBezierTo(w * 0.08, h * 0.82, w * 0.14, h * 0.32)
      ..close();
    canvas.drawPath(blobPath, blobPaint);

    // Clipboard body
    final boardRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.28, h * 0.24, w * 0.44, h * 0.54),
      const Radius.circular(6),
    );
    canvas.drawRRect(
      boardRect,
      Paint()..color = const Color(0xFFEBE8E1),
    );
    canvas.drawRRect(
      boardRect,
      Paint()
        ..color = const Color(0xFFF3B178)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5,
    );

    // Top clip
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.40, h * 0.19, w * 0.20, h * 0.08),
        const Radius.circular(3),
      ),
      Paint()..color = const Color(0xFFEC9B6B),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.46, h * 0.16, w * 0.08, h * 0.05),
        const Radius.circular(2),
      ),
      Paint()..color = const Color(0xFFEC9B6B),
    );

    // Sad face
    final facePaint = Paint()..color = const Color(0xFFE8905B);
    canvas.drawCircle(Offset(w * 0.42, h * 0.46), 3.5, facePaint);
    canvas.drawCircle(Offset(w * 0.58, h * 0.46), 3.5, facePaint);
    final mouthPath = Path()
      ..moveTo(w * 0.40, h * 0.60)
      ..quadraticBezierTo(w * 0.50, h * 0.50, w * 0.60, h * 0.60);
    canvas.drawPath(
      mouthPath,
      Paint()
        ..color = const Color(0xFFE8905B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
