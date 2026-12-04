import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';


/// Reusable frosted glass surface card with soft depth and specular edge highlight.
class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double borderRadius;
  final Color? tintColor;
  final Color? borderColor;
  final List<Color>? gradientColors;
  final bool enableBlur;
  final double blurSigma;
  final VoidCallback? onTap;

  const GlassCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.borderRadius = AppTheme.radiusLg,
    this.tintColor,
    this.borderColor,
    this.gradientColors,
    this.enableBlur = false,
    this.blurSigma = 14,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    final effectiveRadius = BorderRadius.circular(borderRadius);
    final colors = gradientColors ??
        (tintColor != null
            ? [
                tintColor!,
                tintColor!.withValues(alpha: (tintColor!.a * 0.85).clamp(0.0, 1.0)),
              ]
            : isDark
                ? [
                    AppTheme.navySurface.withValues(alpha: 0.86),
                    AppTheme.darkNavy.withValues(alpha: 0.78),
                  ]
                : [
                    Colors.white.withValues(alpha: 0.94),
                    const Color(0xFFF8FAFF).withValues(alpha: 0.84),
                  ]);

    final content = Container(
      padding: padding ?? const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        borderRadius: effectiveRadius,
        border: Border.all(
          color: borderColor ??
              (isDark
                  ? Colors.white.withValues(alpha: 0.14)
                  : Colors.white.withValues(alpha: 0.9)),
          width: 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: (isDark ? Colors.black : AppTheme.darkNavy)
                .withValues(alpha: isDark ? 0.28 : 0.06),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
          if (!isDark)
            BoxShadow(
              color: AppTheme.slate300.withValues(alpha: 0.28),
              blurRadius: 1,
              spreadRadius: 0.4,
            ),
        ],
      ),
      child: child,
    );

    Widget result = content;
    if (enableBlur) {
      result = ClipRRect(
        borderRadius: effectiveRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: content,
        ),
      );
    }

    if (onTap != null) {
      result = Material(
        color: Colors.transparent,
        borderRadius: effectiveRadius,
        child: InkWell(
          onTap: onTap,
          borderRadius: effectiveRadius,
          child: result,
        ),
      );
    }

    if (margin != null) {
      return Padding(padding: margin!, child: result);
    }
    return result;
  }
}

/// Deep atmospheric frosted hero header with subtle radial specular glow.
class GlassHeroHeader extends StatelessWidget {
  final Widget child;
  final List<Color> gradientColors;
  final Color glowColor;
  final EdgeInsetsGeometry padding;

  const GlassHeroHeader({
    super.key,
    required this.child,
    this.gradientColors = const [
      Color(0xFF061224),
      Color(0xFF0C2042),
      Color(0xFF102A54),
    ],
    this.glowColor = AppTheme.skyBlue,
    this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 18),
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: gradientColors,
          ),
          border: Border(
            bottom: BorderSide(
              color: Colors.white.withValues(alpha: 0.16),
              width: 1,
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: AppTheme.darkNavy.withValues(alpha: 0.22),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Stack(
          children: [
            Positioned(
              top: -48,
              right: -32,
              child: IgnorePointer(
                child: Container(
                  width: 165,
                  height: 165,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        glowColor.withValues(alpha: 0.24),
                        glowColor.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: -60,
              left: -40,
              child: IgnorePointer(
                child: Container(
                  width: 150,
                  height: 150,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        Colors.white.withValues(alpha: 0.09),
                        Colors.white.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: padding,
              child: SafeArea(bottom: false, child: child),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tactile press scale animation respecting platform reduced-motion preferences.
class GlassPressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final BorderRadius? borderRadius;

  const GlassPressScale({
    super.key,
    required this.child,
    this.onTap,
    this.borderRadius,
  });

  @override
  State<GlassPressScale> createState() => _GlassPressScaleState();
}

class _GlassPressScaleState extends State<GlassPressScale> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap != null && !reduceMotion
          ? (_) => setState(() => _pressed = true)
          : null,
      onTapUp: (_) {
        if (_pressed) setState(() => _pressed = false);
      },
      onTapCancel: () {
        if (_pressed) setState(() => _pressed = false);
      },
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.975 : 1.0,
        duration: reduceMotion ? Duration.zero : AppTheme.fastDuration,
        curve: AppTheme.smoothCurve,
        child: widget.child,
      ),
    );
  }
}

/// Gentle entrance animation that settles quickly (150-240ms) without distracting bounce.
class GlassEntrance extends StatefulWidget {
  final Widget child;
  final int delayMs;

  const GlassEntrance({
    super.key,
    required this.child,
    this.delayMs = 0,
  });

  @override
  State<GlassEntrance> createState() => _GlassEntranceState();
}

class _GlassEntranceState extends State<GlassEntrance> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    if (widget.delayMs <= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _visible = true);
      });
    } else {
      Future<void>.delayed(Duration(milliseconds: widget.delayMs), () {
        if (mounted) setState(() => _visible = true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) return widget.child;
    return AnimatedOpacity(
      opacity: _visible ? 1 : 0,
      duration: AppTheme.normalDuration,
      curve: AppTheme.smoothCurve,
      child: AnimatedSlide(
        offset: _visible ? Offset.zero : const Offset(0, 0.03),
        duration: AppTheme.normalDuration,
        curve: AppTheme.smoothCurve,
        child: widget.child,
      ),
    );
  }
}

/// Floating frosted glass status badge for driver states, approvals, and live status.
class GlassStatusPill extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;
  final bool showPulseDot;

  const GlassStatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
    this.showPulseDot = true,
  });

  static Color colorForDriverState(String state) {
    switch (state.toUpperCase()) {
      case 'AVAILABLE':
        return AppTheme.foodGreen;
      case 'RESERVED':
        return AppTheme.deepSky;
      case 'ASSIGNED':
        return AppTheme.primaryBlue;
      case 'ON_RIDE':
        return AppTheme.rideBlue;
      case 'ON_FOOD_DELIVERY':
        return AppTheme.foodGreen;
      case 'ON_PARCEL_DELIVERY':
        return AppTheme.savingsOrange;
      case 'ON_TRIP':
        return AppTheme.primaryBlue;
      case 'UNAVAILABLE':
        return Colors.redAccent;
      default:
        return AppTheme.slate500;
    }
  }

  static String formatDriverStateLabel(String state) {
    switch (state.toUpperCase()) {
      case 'AVAILABLE':
        return 'AVAILABLE';
      case 'RESERVED':
        return 'OFFER PENDING';
      case 'ASSIGNED':
        return 'ASSIGNED';
      case 'ON_RIDE':
        return 'ON RIDE';
      case 'ON_FOOD_DELIVERY':
        return 'ON FOOD DELIVERY';
      case 'ON_PARCEL_DELIVERY':
        return 'ON PARCEL DELIVERY';
      case 'ON_TRIP':
        return 'ON TRIP';
      case 'UNAVAILABLE':
        return 'UNAVAILABLE';
      default:
        return 'OFFLINE';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.42)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showPulseDot) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: 0.55),
                    blurRadius: 6,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
          ] else if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }
}

class GlassNavDestination {
  final String label;
  final IconData icon;
  final Color activeColor;
  final int badgeCount;

  const GlassNavDestination({
    required this.label,
    required this.icon,
    this.activeColor = AppTheme.primaryBlue,
    this.badgeCount = 0,
  });
}


/// Full-width Liquid Glass bottom navigation for GoDude.

/// Premium Floating Liquid Glass Navigation for GoDude.
class FullWidthLiquidGlassNavBar extends StatelessWidget {
  final List<GlassNavDestination> items;
  final int currentIndex;
  final ValueChanged<int> onTap;

  const FullWidthLiquidGlassNavBar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: 28,
              sigmaY: 28,
            ),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: 4,
                vertical: 5,
              ),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color.fromARGB(210, 15, 30, 60)
                    : const Color.fromARGB(87, 188, 220, 239),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: const Color.fromARGB(255, 146, 236, 252),
                  width: 0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.14),
                    blurRadius: 25,
                    spreadRadius: 0,
                    offset: const Offset(0, 8),
                  ),
                  BoxShadow(
                    color: Colors.white.withValues(alpha: 0.12),
                    blurRadius: 6,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Row(
                children: List.generate(items.length, (index) {
                  final item = items[index];
                  final selected = currentIndex == index;

                  final activeColor = isDark &&
                          item.activeColor == AppTheme.darkNavy
                      ? AppTheme.skyBlue
                      : item.activeColor;

                  final inactiveColor =
                      isDark ? AppTheme.slate400 : AppTheme.slate500;

                  return Expanded(
                    child: InkWell(
                      onTap: () => onTap(index),
                      borderRadius: BorderRadius.circular(18),
                      child: AnimatedContainer(
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 1,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? activeColor.withValues(
                                  alpha: isDark ? 0.25 : 0.14,
                                )
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(18),
                          border: selected
                              ? Border.all(
                                  color: activeColor.withValues(alpha: 0.30),
                                )
                              : null,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Icon(
                                  item.icon,
                                  size: 22,
                                  color: selected
                                      ? activeColor
                                      : inactiveColor,
                                ),
                                if (item.badgeCount > 0)
                                  Positioned(
                                    right: -8,
                                    top: -6,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.savingsOrange,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 1,
                                        ),
                                      ),
                                      child: Text(
                                        item.badgeCount > 9
                                            ? '9+'
                                            : '${item.badgeCount}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 8,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                item.label,
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: selected
                                      ? FontWeight.w900
                                      : FontWeight.w600,
                                  color: selected
                                      ? activeColor
                                      : inactiveColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}


/// Shared Light / Dark Glass Appearance toggle row used in Customer and Partner apps.
class GlassAppearanceToggleRow extends StatelessWidget {
  const GlassAppearanceToggleRow({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ThemeController.instance,
      builder: (context, _) {
        final darkOn = ThemeController.instance.isDarkMode;
        return Row(
          children: [
            Icon(
              darkOn ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
              size: 22,
              color: AppTheme.primaryText(context),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                'Glass Appearance',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryText(context),
                ),
              ),
            ),
            Switch(
              value: darkOn,
              activeThumbColor: AppTheme.skyBlue,
              onChanged: (_) => ThemeController.instance.toggleLightDark(),
            ),
          ],
        );
      },
    );
  }
}

/// Frosted glass card hosting [GlassAppearanceToggleRow] for settings & menus.
class GlassAppearanceCard extends StatelessWidget {
  final EdgeInsetsGeometry? margin;

  const GlassAppearanceCard({super.key, this.margin});

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      enableBlur: true,
      borderRadius: 16,
      margin: margin,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: const GlassAppearanceToggleRow(),
    );
  }
}

/// Floating frosted notification toast bar.
class GlassToastBanner extends StatelessWidget {
  final String message;
  final VoidCallback onDismiss;

  const GlassToastBanner({
    super.key,
    required this.message,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 460),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: AppTheme.darkNavy.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: AppTheme.skyBlue.withValues(alpha: 0.4),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.24),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: AppTheme.skyBlue,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    message,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: onDismiss,
                  borderRadius: BorderRadius.circular(10),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text(
                      'OK',
                      style: TextStyle(
                        color: AppTheme.skyBlue,
                        fontSize: 11,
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
    );
  }
}
