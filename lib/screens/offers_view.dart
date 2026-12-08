import 'package:flutter/material.dart';

import '../types/godude.dart';
import '../theme/app_theme.dart';
import '../components/glass_ui.dart';
import '../utils/calculations.dart';

class OffersView extends StatefulWidget {
  final List<PromotionalOffer> offers;
  final List<BusinessMembershipPlan> membershipPlans;
  final List<SriLankaLocation> locations;
  final SriLankaLocation? currentLocation;
  final PromotionalOffer? appliedOffer;
  final ValueChanged<PromotionalOffer> onClaimOffer;
  final Future<PromotionalOffer> Function({
    required String title,
    required String businessName,
    required String category,
    required String city,
    required String discountLabel,
    required String promoCode,
    required String description,
  })
  onPublishOffer;

  const OffersView({
    super.key,
    required this.offers,
    required this.membershipPlans,
    this.locations = const [],
    this.currentLocation,
    this.appliedOffer,
    required this.onClaimOffer,
    required this.onPublishOffer,
  });

  @override
  State<OffersView> createState() => _OffersViewState();
}

class _OffersViewState extends State<OffersView> {
  String _activeTab = 'browse'; // 'browse' | 'advertise'
  String _selectedCategory = 'All';
  String _selectedCity = 'All';
  final TextEditingController _searchController = TextEditingController();

  // Merchant Portal Form State
  String _selectedPlanId = '';
  final TextEditingController _businessNameController = TextEditingController();
  final TextEditingController _offerTitleController = TextEditingController();
  String _offerCategory = 'Restaurants';
  String _offerCity = '';
  final TextEditingController _discountLabelController =
      TextEditingController();
  final TextEditingController _promoCodeController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  String? _adFormError;
  Map<String, dynamic>? _publishedConfirmation;

  List<String> get _categories {
    final approved = widget.offers.where((o) => o.approvalStatus == 'approved');
    final cats = <String>{
      'All',
      'Restaurants',
      'Hotels & Stays',
      'Local Businesses',
      'Ride Deals',
      ...approved.map((o) => o.category).where((c) => c.isNotEmpty),
    };
    return cats.toList();
  }

  List<String> get _cities {
    final approved = widget.offers.where((o) => o.approvalStatus == 'approved');
    final cities = <String>{
      'All',
      ...widget.locations.map((l) => l.city).where((c) => c.isNotEmpty),
      ...approved.map((o) => o.city).where((c) => c.isNotEmpty),
    };
    return cities.toList();
  }

  @override
  void initState() {
    super.initState();
    _syncSelectedPlan();
    final cityOpts = _cities.where((c) => c != 'All').toList();
    if (cityOpts.isNotEmpty) {
      _offerCity = cityOpts.first;
    }
  }

  @override
  void didUpdateWidget(covariant OffersView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedPlanId.isEmpty && widget.membershipPlans.isNotEmpty) {
      _syncSelectedPlan();
    }
    final cityOpts = _cities.where((c) => c != 'All').toList();
    if (_offerCity.isEmpty && cityOpts.isNotEmpty) {
      _offerCity = cityOpts.first;
    }
  }

  void _syncSelectedPlan() {
    if (widget.membershipPlans.isEmpty) {
      _selectedPlanId = '';
      return;
    }
    _selectedPlanId = widget.membershipPlans
        .firstWhere(
          (p) => p.recommended,
          orElse: () => widget.membershipPlans.first,
        )
        .id;
  }

  @override
  void dispose() {
    _searchController.dispose();
    _businessNameController.dispose();
    _offerTitleController.dispose();
    _discountLabelController.dispose();
    _promoCodeController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _handlePublishOffer() async {
    final bName = _businessNameController.text.trim();
    final title = _offerTitleController.text.trim();
    final discount = _discountLabelController.text.trim();
    final code = _promoCodeController.text.trim().toUpperCase();
    final desc = _descriptionController.text.trim();

    if (bName.isEmpty || title.isEmpty || discount.isEmpty || code.isEmpty) {
      setState(() {
        _adFormError = 'Please fill in all required business and promo fields.';
      });
      return;
    }

    final plan = widget.membershipPlans.isEmpty
        ? null
        : widget.membershipPlans.firstWhere(
            (p) => p.id == _selectedPlanId,
            orElse: () => widget.membershipPlans.first,
          );

    try {
      final created = await widget.onPublishOffer(
        title: title,
        businessName: bName,
        category: _offerCategory,
        city: _offerCity,
        discountLabel: discount,
        promoCode: code,
        description: desc.isNotEmpty ? desc : 'Exclusive deal on GO dUDe.',
      );
      if (!mounted) return;
      setState(() {
        _adFormError = null;
        _publishedConfirmation = {'offer': created, 'plan': plan};
        _businessNameController.clear();
        _offerTitleController.clear();
        _descriptionController.clear();
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _adFormError = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final userLoc = widget.currentLocation;
    final filtered = widget.offers.where((off) {
      if (!isOfferEligibleForCustomer(off, userLocation: userLoc)) {
        return false;
      }
      if (_selectedCategory != 'All' && off.category != _selectedCategory) {
        return false;
      }
      if (_selectedCity != 'All' &&
          off.city != 'All Sri Lanka' &&
          off.city != _selectedCity) {
        return false;
      }
      final q = _searchController.text.trim().toLowerCase();
      if (q.isNotEmpty) {
        return off.title.toLowerCase().contains(q) ||
            off.businessName.toLowerCase().contains(q) ||
            off.promoCode.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // HEADER (TEAL FROSTED)
          GlassHeroHeader(
            glowColor: AppTheme.brandSunshine,
            gradientColors: const [
              AppTheme.brandTeal,
              AppTheme.brandTealDark,
              AppTheme.brandDeepTeal,
            ],
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Exclusive Offers & Deals',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const Text(
                  'Sri Lanka discounts, food vouchers & merchant ad platform',
                  style: TextStyle(color: AppTheme.brandSoftMint, fontSize: 11),
                ),

                const SizedBox(height: 14),

                // Segmented Tabs: Browse vs Merchant
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _activeTab = 'browse';
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: _activeTab == 'browse'
                                  ? AppTheme.primaryBlue
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            alignment: Alignment.center,
                            child: const Text(
                              'Browse Offers',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _activeTab = 'advertise';
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: _activeTab == 'advertise'
                                  ? AppTheme.savingsOrange
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            alignment: Alignment.center,
                            child: const Text(
                              'Merchant Portal & Ad Plans',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // TAB 1: BROWSE OFFERS
          if (_activeTab == 'browse') ...[
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Search
                  Container(
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppTheme.subtleBorder(context)),
                    ),
                    child: TextField(
                      controller: _searchController,
                      onChanged: (_) => setState(() {}),
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.primaryText(context),
                      ),
                      decoration: const InputDecoration(
                        filled: false,
                        hintText: 'Search promo code or business...',
                        hintStyle: TextStyle(
                          fontSize: 11,
                          color: AppTheme.slate400,
                        ),
                        prefixIcon: Icon(
                          Icons.search,
                          size: 18,
                          color: AppTheme.slate400,
                        ),
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 10),

                  // Category Filters
                  SizedBox(
                    height: 30,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _categories.length,
                      separatorBuilder: (_, index) => const SizedBox(width: 6),
                      itemBuilder: (context, idx) {
                        final cat = _categories[idx];
                        final isSel = _selectedCategory == cat;
                        return InkWell(
                          onTap: () {
                            setState(() {
                              _selectedCategory = cat;
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: isSel
                                  ? AppTheme.primaryBlue
                                  : AppTheme.cardSurface(context),
                              borderRadius: BorderRadius.circular(15),
                              border: Border.all(
                                color: isSel
                                    ? AppTheme.primaryBlue
                                    : AppTheme.subtleBorder(context),
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              cat,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: isSel
                                    ? Colors.white
                                    : AppTheme.secondaryText(context),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),

                  const SizedBox(height: 6),

                  // City Filters
                  SizedBox(
                    height: 28,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _cities.length,
                      separatorBuilder: (_, index) => const SizedBox(width: 6),
                      itemBuilder: (context, idx) {
                        final city = _cities[idx];
                        final isSel = _selectedCity == city;
                        return InkWell(
                          onTap: () {
                            setState(() {
                              _selectedCity = city;
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: isSel
                                  ? (AppTheme.isDark(context)
                                        ? AppTheme.brandTeal.withValues(
                                            alpha: 0.24,
                                          )
                                        : AppTheme.brandSoftMint)
                                  : AppTheme.cardSurface(context),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isSel
                                    ? AppTheme.primaryBlue
                                    : AppTheme.subtleBorder(context),
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              city,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: isSel
                                    ? AppTheme.primaryBlue
                                    : AppTheme.slate600,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),

                  const SizedBox(height: 14),

                  // Offers Cards
                  if (filtered.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: AppTheme.cardSurface(context),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: AppTheme.subtleBorder(context),
                        ),
                      ),
                      child: Text(
                        'No offers match your filter right now.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.mutedText(context),
                        ),
                      ),
                    )
                  else
                    ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, idx) {
                        final off = filtered[idx];
                        final isApplied = widget.appliedOffer?.id == off.id;

                        return Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppTheme.cardSurface(context),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: AppTheme.subtleBorder(context),
                            ),
                          ),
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
                                            off.businessName,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w900,
                                              color: AppTheme.primaryBlue,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '· ${off.city}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: AppTheme.mutedText(context),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFEF3C7),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      off.discountLabel,
                                      style: const TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w900,
                                        color: Color(0xFFB45309),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                off.title,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                off.description,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.secondaryText(context),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  if (off.maxRedemptions != null)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.savingsOrange
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        'First ${off.maxRedemptions} customers · ${off.remainingRedemptions} left',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          color: AppTheme.savingsOrange,
                                        ),
                                      ),
                                    ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.foodGreen.withValues(
                                        alpha: 0.14,
                                      ),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      'Verified · Within ${off.radiusKm.round()} km',
                                      style: const TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.foodGreen,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.chipSurface(context),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: AppTheme.subtleBorder(context),
                                          style: BorderStyle.solid,
                                        ),
                                      ),
                                      child: Text(
                                        'Code: ${off.promoCode}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          fontFamily: 'monospace',
                                          color: AppTheme.primaryText(context),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  ElevatedButton(
                                    onPressed: () => widget.onClaimOffer(off),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: isApplied
                                          ? AppTheme.foodGreen
                                          : AppTheme.primaryBlue,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 6,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    child: Text(
                                      isApplied ? 'Applied ✓' : 'Claim Voucher',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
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
                ],
              ),
            ),
          ] else ...[
            // TAB 2: MERCHANT PORTAL & MEMBERSHIP PLANS
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'GO DUDE Merchant Advertising Plans',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Promote your Sri Lankan restaurant, hotel, or retail store to hundreds of thousands of active customers.',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppTheme.secondaryText(context),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Plans cards
                  Column(
                    children: widget.membershipPlans.map((plan) {
                      final isSel = _selectedPlanId == plan.id;
                      return InkWell(
                        onTap: () {
                          setState(() {
                            _selectedPlanId = plan.id;
                          });
                        },
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: isSel
                                ? (AppTheme.isDark(context)
                                      ? AppTheme.brandTeal.withValues(
                                          alpha: 0.22,
                                        )
                                      : AppTheme.brandSoftMint)
                                : AppTheme.cardSurface(context),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: isSel
                                  ? AppTheme.primaryBlue
                                  : AppTheme.subtleBorder(context),
                              width: isSel ? 2 : 1,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      plan.name,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w900,
                                        color: AppTheme.primaryText(context),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'LKR ${formatLKR(plan.monthlyPriceLKR)}/mo',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w900,
                                      color: AppTheme.primaryBlue,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Reach: ${plan.reachEstimate} · ${plan.adSlotsPerMonth} Ad Slots',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.foodGreen,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: plan.features.map((f) {
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 2),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.check,
                                          size: 12,
                                          color: AppTheme.foodGreen,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            f,
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: AppTheme.secondaryText(
                                                context,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),

                  const SizedBox(height: 16),

                  // Interactive Ad Form
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppTheme.subtleBorder(context)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Publish a Promotional Offer',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: _offerCategory,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Category',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                                items: _categories
                                    .where((c) => c != 'All')
                                    .map(
                                      (c) => DropdownMenuItem(
                                        value: c,
                                        child: Text(
                                          c,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(() => _offerCategory = v);
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue:
                                    _cities
                                        .where((c) => c != 'All')
                                        .contains(_offerCity)
                                    ? _offerCity
                                    : null,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'City',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                                items: _cities
                                    .where((c) => c != 'All')
                                    .map(
                                      (c) => DropdownMenuItem(
                                        value: c,
                                        child: Text(
                                          c,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) setState(() => _offerCity = v);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _businessNameController,
                          style: const TextStyle(fontSize: 12),
                          decoration: InputDecoration(
                            labelText:
                                'Business Name (e.g. Upali’s by Nawaloka)',
                            labelStyle: const TextStyle(fontSize: 11),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _offerTitleController,
                          style: const TextStyle(fontSize: 12),
                          decoration: InputDecoration(
                            labelText:
                                'Offer Title (e.g. 25% Off Sunday Curry Feast)',
                            labelStyle: const TextStyle(fontSize: 11),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _discountLabelController,
                                style: const TextStyle(fontSize: 12),
                                decoration: InputDecoration(
                                  labelText: 'Discount Label',
                                  labelStyle: const TextStyle(fontSize: 11),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _promoCodeController,
                                style: const TextStyle(fontSize: 12),
                                decoration: InputDecoration(
                                  labelText: 'Promo Code',
                                  labelStyle: const TextStyle(fontSize: 11),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _descriptionController,
                          style: const TextStyle(fontSize: 12),
                          decoration: InputDecoration(
                            labelText: 'Short Description',
                            labelStyle: const TextStyle(fontSize: 11),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        if (_adFormError != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            _adFormError!,
                            style: const TextStyle(
                              color: Colors.red,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        ElevatedButton(
                          onPressed: _handlePublishOffer,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.savingsOrange,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'Submit Offer for Admin Approval',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  if (_publishedConfirmation != null) ...[
                    const SizedBox(height: 12),
                    Builder(
                      builder: (_) {
                        final created =
                            _publishedConfirmation!['offer']
                                as PromotionalOffer?;
                        final isApproved =
                            created?.approvalStatus == 'approved';
                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isApproved
                                ? const Color(0xFFDCFCE7)
                                : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isApproved
                                  ? const Color(0xFF86EFAC)
                                  : const Color(0xFFFCD34D),
                            ),
                          ),
                          child: Text(
                            isApproved
                                ? 'Offer published live! Switch to "Browse Offers" tab to view it.'
                                : 'Offer submitted for Admin approval! Once approved in the Admin Dashboard, "${created?.promoCode ?? ''}" will automatically go live to customers in its area radius.',
                            style: TextStyle(
                              color: isApproved
                                  ? const Color(0xFF166534)
                                  : const Color(0xFF92400E),
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
