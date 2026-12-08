import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/glass_ui.dart';

import '../components/visual_assets.dart';
import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../services/location_service.dart';
import '../theme/app_theme.dart';
import '../types/godude.dart';
import '../utils/calculations.dart';

/// Top sticky blue banner shown when the driver is online and browsing tabs
/// (Discover, Earnings, Inbox, Menu, or Home Summary), allowing one-tap return
/// to the full-screen interactive map.
class DriverBlueOnlineBanner extends StatelessWidget {
  final VoidCallback onReturnToDriving;

  const DriverBlueOnlineBanner({super.key, required this.onReturnToDriving});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.brandTeal,
      child: InkWell(
        onTap: onReturnToDriving,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: const [
                Icon(Icons.arrow_back_rounded, color: Colors.white, size: 20),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    "You're online",
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  'Back to driving',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(width: 4),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Interactive Discover & Opportunities screen (matches video frames 16s & 40s).
/// Uses real backend opportunities, promotions, peak-hour trends, and persisted bookmarks.
class DriverDiscoverView extends StatefulWidget {
  final ApiClient apiClient;
  final bool isOnline;
  final bool isOpportunitiesMode;
  final VoidCallback onReturnToDriving;
  final VoidCallback? onBack;
  final VoidCallback onOpenEarningsTrends;

  const DriverDiscoverView({
    super.key,
    required this.apiClient,
    required this.isOnline,
    this.isOpportunitiesMode = false,
    required this.onReturnToDriving,
    this.onBack,
    required this.onOpenEarningsTrends,
  });

  @override
  State<DriverDiscoverView> createState() => _DriverDiscoverViewState();
}

class _DriverDiscoverViewState extends State<DriverDiscoverView> {
  bool _savedOnly = false;
  bool _promotionsOnly = false;
  String? _selectedDateKey;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  List<({String dow, int day, String dateKey})> _buildWeekDates() {
    final now = DateTime.now();
    final monday = now.subtract(Duration(days: (now.weekday - 1) % 7));
    const labels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    return List.generate(7, (i) {
      final d = monday.add(Duration(days: i));
      final mm = d.month.toString().padLeft(2, '0');
      final dd = d.day.toString().padLeft(2, '0');
      return (dow: labels[i], day: d.day, dateKey: '${d.year}-$mm-$dd');
    });
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final res = await widget.apiClient.fetchDriverOpportunities(
        savedOnly: _savedOnly,
        promotionsOnly: _promotionsOnly,
        dateKey: _selectedDateKey,
      );
      if (!mounted) return;
      final rawList = res['opportunities'] as List<dynamic>? ?? const [];
      setState(() {
        _items = rawList
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _toggleSave(String key, int idx) async {
    try {
      final saved = await widget.apiClient.toggleSaveDriverOpportunity(key);
      if (!mounted) return;
      setState(() {
        _items[idx] = {..._items[idx], 'saved': saved};
      });
      if (_savedOnly) {
        unawaited(_load());
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final weekDates = _buildWeekDates();
    return Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.isOnline && !widget.isOpportunitiesMode)
            DriverBlueOnlineBanner(onReturnToDriving: widget.onReturnToDriving)
          else
            SafeArea(
              bottom: false,
              child: widget.isOpportunitiesMode
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(4, 6, 12, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: IconButton(
                          onPressed: widget.onBack ?? widget.onReturnToDriving,
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                      ),
                    )
                  : const SizedBox(height: 8),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
            child: Text(
              widget.isOpportunitiesMode ? 'Opportunities' : 'Discover',
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w900,
                color: AppTheme.primaryText(context),
              ),
            ),
          ),
          // Filter pills: Saved & Promotions
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                _filterChip(
                  context,
                  icon: Icons.bookmark_outline_rounded,
                  label: 'Saved',
                  selected: _savedOnly,
                  onTap: () {
                    setState(() => _savedOnly = !_savedOnly);
                    unawaited(_load());
                  },
                ),
                const SizedBox(width: 10),
                _filterChip(
                  context,
                  icon: Icons.local_offer_outlined,
                  label: 'Promotions',
                  selected: _promotionsOnly,
                  onTap: () {
                    setState(() => _promotionsOnly = !_promotionsOnly);
                    unawaited(_load());
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // Date strip M T W T F S S
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: weekDates.map((d) {
                final selected = _selectedDateKey == d.dateKey;
                return Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      setState(() {
                        _selectedDateKey = selected ? null : d.dateKey;
                      });
                      unawaited(_load());
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: selected
                            ? AppTheme.primaryBlue.withValues(alpha: 0.12)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        children: [
                          Text(
                            d.dow,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: selected
                                  ? AppTheme.primaryBlue
                                  : AppTheme.mutedText(context),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${d.day}',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: selected
                                  ? AppTheme.primaryBlue
                                  : AppTheme.secondaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const Divider(height: 12),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 10),
                          OutlinedButton(
                            onPressed: _load,
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : _items.isEmpty
                ? _buildEmptyState(context)
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
                      itemCount: _items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (ctx, idx) {
                        final item = _items[idx];
                        final kind = item['kind'] as String? ?? 'trend';
                        final saved = item['saved'] as bool? ?? false;
                        final key = item['key'] as String? ?? '$idx';
                        return InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: kind == 'trend'
                              ? widget.onOpenEarningsTrends
                              : null,
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: AppTheme.softSurface(ctx),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: AppTheme.subtleBorder(ctx),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      kind == 'promotion'
                                          ? Icons.local_offer_rounded
                                          : Icons.bar_chart_rounded,
                                      size: 16,
                                      color: AppTheme.primaryBlue,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      item['categoryLabel'] as String? ??
                                          'Opportunities',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.primaryBlue,
                                      ),
                                    ),
                                    const Spacer(),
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
                                        item['badge'] as String? ?? '',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: AppTheme.foodGreen,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () => _toggleSave(key, idx),
                                      icon: Icon(
                                        saved
                                            ? Icons.bookmark_rounded
                                            : Icons.bookmark_outline_rounded,
                                        size: 20,
                                        color: saved
                                            ? AppTheme.primaryBlue
                                            : AppTheme.mutedText(ctx),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  item['title'] as String? ?? '',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                    color: AppTheme.primaryText(ctx),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  item['subtitle'] as String? ?? '',
                                  style: TextStyle(
                                    fontSize: 13,
                                    height: 1.35,
                                    color: AppTheme.secondaryText(ctx),
                                  ),
                                ),
                                if (kind == 'trend') ...[
                                  const SizedBox(height: 10),
                                  Row(
                                    children: const [
                                      Text(
                                        'View hourly earnings chart',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w800,
                                          color: AppTheme.primaryBlue,
                                        ),
                                      ),
                                      SizedBox(width: 4),
                                      Icon(
                                        Icons.arrow_forward_rounded,
                                        size: 15,
                                        color: AppTheme.primaryBlue,
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final hasFilters =
        _savedOnly || _promotionsOnly || _selectedDateKey != null;
    if (widget.isOpportunitiesMode) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'New opportunities are coming.\nCheck again soon, or remove filters to view all opportunities.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.45,
                  color: AppTheme.secondaryText(context),
                ),
              ),
              const SizedBox(height: 18),
              OutlinedButton(
                onPressed: () {
                  setState(() {
                    _savedOnly = false;
                    _promotionsOnly = false;
                    _selectedDateKey = null;
                  });
                  unawaited(_load());
                },
                style: OutlinedButton.styleFrom(
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 10,
                  ),
                ),
                child: const Text(
                  'Clear filters',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.explore_outlined,
              size: 46,
              color: AppTheme.secondaryText(context),
            ),
            const SizedBox(height: 14),
            Text(
              'Nothing Yet',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: AppTheme.primaryText(context),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Check again soon to discover opportunities like Events, Trends, Boost+ and more.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: AppTheme.secondaryText(context),
              ),
            ),
            if (hasFilters) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () {
                  setState(() {
                    _savedOnly = false;
                    _promotionsOnly = false;
                    _selectedDateKey = null;
                  });
                  unawaited(_load());
                },
                style: const ButtonStyle(),
                child: const Text('Clear filters'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _filterChip(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? AppTheme.darkNavy : AppTheme.softSurface(context),
      shape: const StadiumBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? Colors.white : AppTheme.primaryText(context),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? Colors.white
                      : AppTheme.primaryText(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Interactive Earnings Trends screen (matches video 20s: area map + hourly trends chart).
class DriverEarningsTrendsView extends StatefulWidget {
  final SriLankaLocation mapCenter;
  final List<Map<String, dynamic>> demandZones;
  final List<Map<String, dynamic>> hourlyTrends;
  final String city;
  final VehicleTypeId vehicleType;
  final VoidCallback onBack;
  final VoidCallback onRefresh;

  const DriverEarningsTrendsView({
    super.key,
    required this.mapCenter,
    required this.demandZones,
    required this.hourlyTrends,
    required this.city,
    required this.vehicleType,
    required this.onBack,
    required this.onRefresh,
  });

  @override
  State<DriverEarningsTrendsView> createState() =>
      _DriverEarningsTrendsViewState();
}

class _DriverEarningsTrendsViewState extends State<DriverEarningsTrendsView> {
  int? _selectedHour;
  final DraggableScrollableController _sheetCtrl =
      DraggableScrollableController();
  final ScrollController _chartHScroll = ScrollController();
  bool _sheetExpanded = false;

  @override
  void dispose() {
    _sheetCtrl.dispose();
    _chartHScroll.dispose();
    super.dispose();
  }

  void _toggleChartsSheet() {
    if (!_sheetCtrl.isAttached) return;
    final target = _sheetExpanded ? 0.48 : 0.90;
    unawaited(
      _sheetCtrl.animateTo(
        target,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      ),
    );
    widget.onRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final trends = widget.hourlyTrends;
    int maxTrips = 1;
    int peakHour = 17;
    int peakVal = -1;
    for (final row in trends) {
      final cnt = (row['tripsCount'] as num?)?.toInt() ?? 0;
      final hr = (row['hour'] as num?)?.toInt() ?? 0;
      if (cnt > maxTrips) maxTrips = cnt;
      if (cnt > peakVal) {
        peakVal = cnt;
        peakHour = hr;
      }
    }
    final activeHour = _selectedHour ?? peakHour;
    final activeRow = trends.firstWhere(
      (r) => (r['hour'] as num?)?.toInt() == activeHour,
      orElse: () => <String, dynamic>{
        'hour': activeHour,
        'label': '${activeHour}h',
        'tripsCount': 0,
        'avgEarningsLKR': 0,
      },
    );

    final topPeakRows =
        trends
            .where((r) => ((r['tripsCount'] as num?)?.toInt() ?? 0) > 0)
            .toList()
          ..sort(
            (a, b) => ((b['tripsCount'] as num?)?.toInt() ?? 0).compareTo(
              (a['tripsCount'] as num?)?.toInt() ?? 0,
            ),
          );

    return Scaffold(
      backgroundColor: AppTheme.cardSurface(context),
      body: Stack(
        children: [
          // 1. Full Interactive Demand Map Background
          Positioned.fill(
            child: LiveRouteMap(
              height: double.infinity,
              borderRadius: 0,
              showOverlays: false,
              showZoomControls: false,
              origin: widget.mapCenter,
              demandZones: widget.demandZones,
              vehicleType: widget.vehicleType,
              distanceKm: 0,
              etaMins: 0,
              isFlexibleMode: true,
            ),
          ),

          // 2. Top Floating Back Button + "See charts" / "See map" Toggle Pill
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Material(
                      color: AppTheme.cardSurface(context),
                      elevation: 4,
                      shape: const CircleBorder(),
                      child: IconButton(
                        onPressed: widget.onBack,
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                    ),
                    Material(
                      color: AppTheme.cardSurface(context),
                      elevation: 4,
                      shape: const StadiumBorder(),
                      child: InkWell(
                        onTap: _toggleChartsSheet,
                        customBorder: const StadiumBorder(),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 9,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _sheetExpanded
                                    ? Icons.map_outlined
                                    : Icons.bar_chart_rounded,
                                size: 16,
                                color: AppTheme.primaryText(context),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _sheetExpanded ? 'See map' : 'See charts',
                                style: TextStyle(
                                  fontSize: 13,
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
            ),
          ),

          // 3. Draggable, Vertically Scrollable Trends Sheet + Horizontally Scrollable Hourly Chart
          NotificationListener<DraggableScrollableNotification>(
            onNotification: (n) {
              final next = n.extent > 0.68;
              if (next != _sheetExpanded && mounted) {
                setState(() => _sheetExpanded = next);
              }
              return false;
            },
            child: DraggableScrollableSheet(
              controller: _sheetCtrl,
              initialChildSize: 0.48,
              minChildSize: 0.32,
              maxChildSize: 0.90,
              snap: true,
              snapSizes: const [0.48, 0.90],
              builder: (ctx, scrollController) {
                return Container(
                  decoration: BoxDecoration(
                    color: AppTheme.cardSurface(ctx),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x28000000),
                        blurRadius: 18,
                        offset: Offset(0, -4),
                      ),
                    ],
                  ),
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(ctx).copyWith(
                      dragDevices: {
                        PointerDeviceKind.touch,
                        PointerDeviceKind.mouse,
                        PointerDeviceKind.trackpad,
                      },
                    ),
                    child: ListView(
                      controller: scrollController,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(18, 10, 18, 96),
                      children: [
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _toggleChartsSheet,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Center(
                                child: Container(
                                  width: 42,
                                  height: 4.5,
                                  decoration: BoxDecoration(
                                    color: AppTheme.subtleBorder(ctx),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Earnings Trends',
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w900,
                                  color: AppTheme.primaryText(ctx),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                widget.city,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.secondaryText(ctx),
                                ),
                              ),
                              Text(
                                'Showing delivery & ride demand trends · Drag sheet up for full details',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: AppTheme.mutedText(ctx),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 24),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Hourly trends',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryText(ctx),
                                    ),
                                  ),
                                  Text(
                                    'Scroll chart sideways & tap bars for details',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.secondaryText(ctx),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.isDark(ctx)
                                    ? AppTheme.savingsOrange.withValues(
                                        alpha: 0.22,
                                      )
                                    : const Color(0xFFFEF3C7),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${activeRow['label']}: ${activeRow['tripsCount']} trips · Avg LKR ${formatLKR((activeRow['avgEarningsLKR'] as num?) ?? 0)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.isDark(ctx)
                                      ? AppTheme.foodYellow
                                      : const Color(0xFF92400E),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        // Horizontally scrollable 24-hour clickable bar chart
                        SizedBox(
                          height: 142,
                          child: trends.isEmpty
                              ? Center(
                                  child: Text(
                                    'No completed trip trend data yet for this region.',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: AppTheme.mutedText(ctx),
                                    ),
                                  ),
                                )
                              : Scrollbar(
                                  controller: _chartHScroll,
                                  thumbVisibility: true,
                                  child: SingleChildScrollView(
                                    controller: _chartHScroll,
                                    scrollDirection: Axis.horizontal,
                                    physics:
                                        const AlwaysScrollableScrollPhysics(),
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: trends.map((r) {
                                        final hr =
                                            (r['hour'] as num?)?.toInt() ?? 0;
                                        final cnt =
                                            (r['tripsCount'] as num?)
                                                ?.toInt() ??
                                            0;
                                        final ratio = cnt > 0
                                            ? (cnt / maxTrips).clamp(0.18, 1.0)
                                            : 0.08;
                                        final isSelected = hr == activeHour;
                                        final isPeak =
                                            hr == peakHour && cnt > 0;
                                        final shortHr = hr == 0
                                            ? '12a'
                                            : hr == 12
                                            ? '12p'
                                            : hr < 12
                                            ? '${hr}a'
                                            : '${hr - 12}p';
                                        return GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () => setState(
                                            () => _selectedHour = hr,
                                          ),
                                          child: SizedBox(
                                            width: 28,
                                            child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.end,
                                              children: [
                                                Container(
                                                  width: 18,
                                                  height: 92 * ratio,
                                                  decoration: BoxDecoration(
                                                    color: isSelected
                                                        ? const Color(
                                                            0xFFF59E0B,
                                                          )
                                                        : isPeak
                                                        ? AppTheme.primaryBlue
                                                        : cnt > 0
                                                        ? const Color(
                                                            0xFF64748B,
                                                          )
                                                        : AppTheme.subtleBorder(
                                                            ctx,
                                                          ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          4,
                                                        ),
                                                  ),
                                                ),
                                                const SizedBox(height: 6),
                                                Text(
                                                  shortHr,
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: isSelected
                                                        ? FontWeight.w900
                                                        : FontWeight.w600,
                                                    color: isSelected
                                                        ? AppTheme.primaryText(
                                                            ctx,
                                                          )
                                                        : AppTheme.mutedText(
                                                            ctx,
                                                          ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      }).toList(),
                                    ),
                                  ),
                                ),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          'Busiest Hours (${widget.city})',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.primaryText(ctx),
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (topPeakRows.isEmpty)
                          Text(
                            'Complete more trips to unlock hourly peak breakdowns here.',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.mutedText(ctx),
                            ),
                          )
                        else
                          ...topPeakRows.take(5).map((r) {
                            final cnt = (r['tripsCount'] as num?)?.toInt() ?? 0;
                            final avgEarn =
                                (r['avgEarningsLKR'] as num?)?.toInt() ?? 0;
                            final hr = (r['hour'] as num?)?.toInt() ?? 0;
                            final isSel = hr == activeHour;
                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: isSel
                                    ? (AppTheme.isDark(ctx)
                                          ? AppTheme.savingsOrange.withValues(
                                              alpha: 0.20,
                                            )
                                          : const Color(0xFFFEF3C7))
                                    : AppTheme.softSurface(ctx),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isSel
                                      ? const Color(0xFFF59E0B)
                                      : AppTheme.subtleBorder(ctx),
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '${r['label']}',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryText(ctx),
                                    ),
                                  ),
                                  Text(
                                    '$cnt trips · Avg LKR ${formatLKR(avgEarn)}',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.secondaryText(ctx),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Search for places modal sheet (matches video frame 48s).
class DriverSearchPlacesSheet extends StatefulWidget {
  final ApiClient apiClient;

  const DriverSearchPlacesSheet({super.key, required this.apiClient});

  @override
  State<DriverSearchPlacesSheet> createState() =>
      _DriverSearchPlacesSheetState();
}

class _DriverSearchPlacesSheetState extends State<DriverSearchPlacesSheet> {
  final TextEditingController _ctrl = TextEditingController();
  Timer? _debounce;
  bool _searching = false;
  List<SriLankaLocation> _results = const [];

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String q) {
    _debounce?.cancel();
    final trimmed = q.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _searching = false;
        _results = const [];
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 260), () async {
      try {
        final hits = await widget.apiClient.searchLocations(trimmed);
        if (!mounted) return;
        setState(() {
          _results = hits;
          _searching = false;
        });
      } catch (_) {
        if (mounted) setState(() => _searching = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.88,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 16, 10),
            child: Container(
              decoration: BoxDecoration(
                color: AppTheme.softSurface(context),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: AppTheme.subtleBorder(context)),
              ),
              child: TextField(
                controller: _ctrl,
                autofocus: true,
                onChanged: _onQueryChanged,
                decoration: InputDecoration(
                  hintText: 'Search for places',
                  border: InputBorder.none,
                  prefixIcon: IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  suffixIcon: _ctrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _ctrl.clear();
                            _onQueryChanged('');
                          },
                        )
                      : null,
                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ),
          if (_searching)
            const Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            )
          else if (_ctrl.text.trim().isNotEmpty && _results.isEmpty)
            Expanded(
              child: Center(
                child: Text(
                  'No matching Sri Lankan places found.',
                  style: TextStyle(color: AppTheme.mutedText(context)),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.separated(
                itemCount: _results.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (ctx, idx) {
                  final loc = _results[idx];
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppTheme.isDark(ctx)
                          ? AppTheme.primaryBlue.withValues(alpha: 0.2)
                          : AppTheme.brandSoftMint,
                      child: const Icon(
                        Icons.location_on_rounded,
                        color: AppTheme.primaryBlue,
                        size: 20,
                      ),
                    ),
                    title: Text(
                      loc.name,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      loc.address.isNotEmpty ? loc.address : loc.city,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.of(context).pop(loc),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// Real Driver Inbox screen powered by PostgreSQL notifications table.
class DriverInboxView extends StatelessWidget {
  final bool isOnline;
  final List<Map<String, dynamic>> notifications;
  final VoidCallback onReturnToDriving;
  final VoidCallback onRefresh;
  final VoidCallback onMarkAllRead;

  const DriverInboxView({
    super.key,
    required this.isOnline,
    required this.notifications,
    required this.onReturnToDriving,
    required this.onRefresh,
    required this.onMarkAllRead,
  });

  @override
  Widget build(BuildContext context) {
    final unread = notifications.where((n) => n['isRead'] != true).length;
    return Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isOnline)
            DriverBlueOnlineBanner(onReturnToDriving: onReturnToDriving)
          else
            const SafeArea(bottom: false, child: SizedBox(height: 8)),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Inbox',
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.primaryText(context),
                  ),
                ),
                Row(
                  children: [
                    if (unread > 0)
                      TextButton(
                        onPressed: onMarkAllRead,
                        child: const Text('Mark all read'),
                      ),
                    IconButton(
                      onPressed: onRefresh,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: notifications.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.mail_outline_rounded,
                            size: 46,
                            color: AppTheme.secondaryText(context),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No messages yet',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Trip dispatches, verification approvals, driving-time notices, and wallet alerts appear here.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: AppTheme.secondaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
                    itemCount: notifications.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (ctx, idx) {
                      final n = notifications[idx];
                      final isRead = n['isRead'] == true;
                      return Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isRead
                              ? AppTheme.softSurface(ctx)
                              : (AppTheme.isDark(ctx)
                                    ? AppTheme.primaryBlue.withValues(
                                        alpha: 0.16,
                                      )
                                    : AppTheme.brandSoftMint),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isRead
                                ? AppTheme.subtleBorder(ctx)
                                : AppTheme.primaryBlue.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              margin: const EdgeInsets.only(top: 4),
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: isRead
                                    ? AppTheme.mutedText(ctx)
                                    : AppTheme.primaryBlue,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    n['title'] as String? ?? 'Notice',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryText(ctx),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    n['body'] as String? ?? '',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: AppTheme.secondaryText(ctx),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Clean Driver Menu tab matching the PickMe/Uber reference navigation structure.
class DriverMenuView extends StatelessWidget {
  final CustomerProfile profile;
  final bool isOnline;
  final int unreadInboxCount;
  final String drivingTimeRemainingLabel;
  final VoidCallback onReturnToDriving;
  final VoidCallback onOpenInbox;
  final VoidCallback onOpenOpportunities;
  final VoidCallback onOpenEarningsTrends;
  final VoidCallback onOpenTripHistory;
  final VoidCallback onOpenDrivingTime;
  final VoidCallback onOpenWaybill;
  final VoidCallback onOpenPreferences;
  final VoidCallback onOpenVehicleProfile;
  final VoidCallback onOpenSafetyToolkit;
  final VoidCallback? onSignOut;

  const DriverMenuView({
    super.key,
    required this.profile,
    required this.isOnline,
    required this.unreadInboxCount,
    required this.drivingTimeRemainingLabel,
    required this.onReturnToDriving,
    required this.onOpenInbox,
    required this.onOpenOpportunities,
    required this.onOpenEarningsTrends,
    required this.onOpenTripHistory,
    required this.onOpenDrivingTime,
    required this.onOpenWaybill,
    required this.onOpenPreferences,
    required this.onOpenVehicleProfile,
    required this.onOpenSafetyToolkit,
    this.onSignOut,
  });

  @override
  Widget build(BuildContext context) {
    final drv = profile.driverProfile;
    final l10n = LocaleController.instance;
    return Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isOnline)
            DriverBlueOnlineBanner(onReturnToDriving: onReturnToDriving)
          else
            const SafeArea(bottom: false, child: SizedBox(height: 8)),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 115),
              children: [
                Text(
                  'Menu',
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.primaryText(context),
                  ),
                ),
                const SizedBox(height: 14),
                // Profile Card
                GlassCard(
                  enableBlur: true,
                  borderRadius: 18,
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 26,
                        backgroundColor: AppTheme.primaryBlue.withValues(
                          alpha: 0.14,
                        ),
                        child: const Icon(
                          Icons.person_rounded,
                          color: AppTheme.primaryBlue,
                          size: 28,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              profile.fullName,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '★ ${(drv?.rating ?? profile.rating).toStringAsFixed(2)} · ${drv?.totalTrips ?? 0} trips · ${drv?.plateNumber ?? 'Unregistered'}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.secondaryText(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const LanguageSwitcherChip(),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                const GlassAppearanceCard(margin: EdgeInsets.only(bottom: 12)),
                GlassCard(
                  enableBlur: true,
                  borderRadius: 18,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _menuRow(
                        context,
                        icon: Icons.mail_outline_rounded,
                        title: 'Inbox',
                        trailing: unreadInboxCount > 0
                            ? '$unreadInboxCount new'
                            : null,
                        onTap: onOpenInbox,
                      ),
                      _menuRow(
                        context,
                        icon: Icons.explore_outlined,
                        title: 'Opportunities',
                        onTap: onOpenOpportunities,
                      ),
                      _menuRow(
                        context,
                        icon: Icons.bar_chart_rounded,
                        title: 'Earnings Trends',
                        onTap: onOpenEarningsTrends,
                      ),
                      _menuRow(
                        context,
                        icon: Icons.history_rounded,
                        title: 'Trip History',
                        onTap: onOpenTripHistory,
                      ),
                      _menuRow(
                        context,
                        icon: Icons.access_time_rounded,
                        title: 'Driving Time',
                        trailing: drivingTimeRemainingLabel,
                        onTap: onOpenDrivingTime,
                      ),
                      _menuRow(
                        context,
                        icon: Icons.description_outlined,
                        title: 'Waybill',
                        onTap: onOpenWaybill,
                      ),
                      const Divider(height: 20),
                      _menuRow(
                        context,
                        icon: Icons.tune_rounded,
                        title: 'Trip & Delivery Preferences',
                        onTap: onOpenPreferences,
                      ),
                      _menuRow(
                        context,
                        icon: Icons.badge_rounded,
                        title: 'Vehicle, Licence & Verification',
                        trailing: (drv?.isApprovedForWork ?? false)
                            ? 'Verified'
                            : 'Pending',
                        onTap: onOpenVehicleProfile,
                      ),
                      _menuRow(
                        context,
                        icon: Icons.shield_outlined,
                        title: 'Safety Toolkit',
                        onTap: onOpenSafetyToolkit,
                      ),
                    ],
                  ),
                ),
                if (onSignOut != null) ...[
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: onSignOut,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.red,
                      side: const BorderSide(color: Colors.red),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                    icon: const Icon(Icons.logout_rounded, size: 18),
                    label: Text('${l10n.tr('sign_out')} Driver Account'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _menuRow(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? trailing,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      leading: Icon(icon, color: AppTheme.primaryText(context), size: 22),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 15.5,
          fontWeight: FontWeight.w700,
          color: AppTheme.primaryText(context),
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (trailing != null)
            Text(
              trailing,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.primaryBlue,
              ),
            ),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right_rounded, color: AppTheme.mutedText(context)),
        ],
      ),
      onTap: onTap,
    );
  }
}

/// Interactive Safety Toolkit modal sheet (matches video 28s).
void showDriverSafetyToolkitModal(
  BuildContext context, {
  required bool audioRecordingEnabled,
  required String emergencyContactPhone,
  required GpsFix? lastFix,
  required ActivityBooking? activeTrip,
  required Future<void> Function(bool enabled, String emergencyPhone)
  onSaveSafetySettings,
  required VoidCallback onOpenWaybill,
  required VoidCallback onOpenDrivingTime,
}) {
  bool audioEnabled = audioRecordingEnabled;
  showModalBottomSheet<void>(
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
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.85,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                        const Expanded(
                          child: Text(
                            'Safety Toolkit',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 48),
                      ],
                    ),
                    const Divider(height: 8),
                    ListTile(
                      leading: CircleAvatar(
                        backgroundColor: AppTheme.isDark(ctx)
                            ? Colors.red.withValues(alpha: 0.22)
                            : const Color(0xFFFEE2E2),
                        child: const Icon(
                          Icons.emergency_share_rounded,
                          color: Color(0xFFDC2626),
                          size: 20,
                        ),
                      ),
                      title: const Text(
                        'Emergency assistance',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(
                        emergencyContactPhone.isNotEmpty
                            ? 'Police 119 · Suwa Seriya 1990 · Contact: $emergencyContactPhone'
                            : 'Contact Sri Lanka emergency services (119 / 1990)',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        showDialog<void>(
                          context: ctx,
                          builder: (dCtx) => AlertDialog(
                            title: const Text('Emergency Services'),
                            content: Text(
                              'Emergency numbers in Sri Lanka:\n'
                              '• Police Emergency: 119\n'
                              '• Suwa Seriya Ambulance: 1990\n'
                              '${lastFix != null ? '\nYour GPS: ${lastFix.lat.toStringAsFixed(5)}, ${lastFix.lng.toStringAsFixed(5)}' : ''}',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(dCtx).pop(),
                                child: const Text('Close'),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: CircleAvatar(
                        backgroundColor: AppTheme.softSurface(ctx),
                        child: Icon(
                          Icons.mic_rounded,
                          color: AppTheme.primaryText(ctx),
                          size: 20,
                        ),
                      ),
                      title: const Text(
                        'Record audio',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: const Text('Record audio during your trips'),
                      trailing: OutlinedButton(
                        onPressed: () {
                          final next = !audioEnabled;
                          setModalState(() => audioEnabled = next);
                          unawaited(
                            onSaveSafetySettings(next, emergencyContactPhone),
                          );
                        },
                        style: OutlinedButton.styleFrom(
                          shape: const StadiumBorder(),
                        ),
                        child: Text(audioEnabled ? 'Enabled' : 'Set up'),
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: CircleAvatar(
                        backgroundColor: AppTheme.softSurface(ctx),
                        child: const Icon(
                          Icons.share_location_rounded,
                          color: AppTheme.primaryBlue,
                          size: 20,
                        ),
                      ),
                      title: const Text(
                        'Follow my ride',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: const Text(
                        'Share your location and trip status',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        final msg = activeTrip != null
                            ? 'GO dUDe Live Trip ${activeTrip.id} (${activeTrip.status}): ${activeTrip.pickupAddress} -> ${activeTrip.destinationAddress}'
                            : lastFix != null
                            ? 'GO dUDe Driver Live GPS: ${lastFix.lat.toStringAsFixed(5)}, ${lastFix.lng.toStringAsFixed(5)}'
                            : 'GO dUDe Driver Live Location';
                        Clipboard.setData(ClipboardData(text: msg));
                        Navigator.of(ctx).pop();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Live location & trip status copied for sharing.',
                            ),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: CircleAvatar(
                        backgroundColor: AppTheme.softSurface(ctx),
                        child: Icon(
                          Icons.description_outlined,
                          color: AppTheme.primaryText(ctx),
                          size: 20,
                        ),
                      ),
                      title: const Text(
                        'Proof of trip status',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: const Text(
                        'Information to show your current status',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        onOpenWaybill();
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: CircleAvatar(
                        backgroundColor: AppTheme.isDark(ctx)
                            ? AppTheme.primaryBlue.withValues(alpha: 0.22)
                            : AppTheme.brandSoftMint,
                        child: const Icon(
                          Icons.shield_rounded,
                          color: AppTheme.primaryBlue,
                          size: 20,
                        ),
                      ),
                      title: const Text(
                        'Safety hub',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: const Text(
                        'View your safety settings and resources',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        onOpenDrivingTime();
                      },
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}
