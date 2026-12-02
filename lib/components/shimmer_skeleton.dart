import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Smooth shimmer wireframe placeholder box for loading views.
/// Adapts automatically to Light, Dark, and Glass Appearance themes.
class ShimmerBox extends StatefulWidget {
  final double? width;
  final double height;
  final double borderRadius;
  final EdgeInsetsGeometry? margin;

  const ShimmerBox({
    super.key,
    this.width,
    required this.height,
    this.borderRadius = 10,
    this.margin,
  });

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    final baseColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : const Color(0xFFE2E8F0);
    final highlightColor = isDark
        ? Colors.white.withValues(alpha: 0.18)
        : const Color(0xFFF1F5F9);

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, _) => Container(
        width: widget.width,
        height: widget.height,
        margin: widget.margin,
        decoration: BoxDecoration(
          color: Color.lerp(baseColor, highlightColor, _ctrl.value),
          borderRadius: BorderRadius.circular(widget.borderRadius),
        ),
      ),
    );
  }
}

/// Wireframe skeleton for restaurant / food discovery lists.
class RestaurantListSkeleton extends StatelessWidget {
  final int count;

  const RestaurantListSkeleton({super.key, this.count = 3});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: List.generate(
        count,
        (i) => Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.cardSurface(context),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppTheme.subtleBorder(context)),
          ),
          child: Row(
            children: [
              const ShimmerBox(width: 78, height: 78, borderRadius: 14),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ShimmerBox(
                      width: i.isEven ? 150 : 180,
                      height: 14,
                      borderRadius: 6,
                    ),
                    const SizedBox(height: 8),
                    const ShimmerBox(width: 120, height: 11, borderRadius: 6),
                    const SizedBox(height: 10),
                    const Row(
                      children: [
                        ShimmerBox(width: 58, height: 18, borderRadius: 8),
                        SizedBox(width: 8),
                        ShimmerBox(width: 72, height: 18, borderRadius: 8),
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
}

/// Wireframe skeleton for generic lists (places, orders, partner dashboard, offers).
class CardListSkeleton extends StatelessWidget {
  final int count;

  const CardListSkeleton({super.key, this.count = 4});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: List.generate(
        count,
        (_) => Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.cardSurface(context),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppTheme.subtleBorder(context)),
          ),
          child: const Row(
            children: [
              ShimmerBox(width: 40, height: 40, borderRadius: 20),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ShimmerBox(width: 160, height: 13, borderRadius: 6),
                    SizedBox(height: 8),
                    ShimmerBox(width: 110, height: 10, borderRadius: 6),
                  ],
                ),
              ),
              ShimmerBox(width: 48, height: 22, borderRadius: 8),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-screen wireframe loading view shown while initial app data loads.
class AppBootstrapSkeleton extends StatelessWidget {
  const AppBootstrapSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                ShimmerBox(width: 140, height: 26, borderRadius: 12),
                ShimmerBox(width: 86, height: 26, borderRadius: 12),
              ],
            ),
            const SizedBox(height: 16),
            const ShimmerBox(height: 118, borderRadius: 22),
            const SizedBox(height: 16),
            const Row(
              children: [
                Expanded(child: ShimmerBox(height: 96, borderRadius: 18)),
                SizedBox(width: 12),
                Expanded(child: ShimmerBox(height: 96, borderRadius: 18)),
              ],
            ),
            const SizedBox(height: 12),
            const Row(
              children: [
                Expanded(child: ShimmerBox(height: 96, borderRadius: 18)),
                SizedBox(width: 12),
                Expanded(child: ShimmerBox(height: 96, borderRadius: 18)),
              ],
            ),
            const SizedBox(height: 20),
            const ShimmerBox(width: 150, height: 16, borderRadius: 8),
            const SizedBox(height: 12),
            const RestaurantListSkeleton(count: 3),
          ],
        ),
      ),
    );
  }
}
