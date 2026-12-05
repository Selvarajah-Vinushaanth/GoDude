import 'dart:ui';
import 'package:flutter/material.dart';

/// iOS-style "Liquid Glass" building blocks:
/// backdrop blur + saturation boost + translucent tint + specular rim.

ColorFilter _saturationFilter(double s) {
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final i = 1 - s;
  return ColorFilter.matrix(<double>[
    i * lr + s, i * lg, i * lb, 0, 0,
    i * lr, i * lg + s, i * lb, 0, 0,
    i * lr, i * lg, i * lb + s, 0, 0,
    0, 0, 0, 1, 0,
  ]);
}

/// Paints the glossy top highlight and the bright, angled specular rim.
class LiquidRimPainter extends CustomPainter {
  final double radius;
  final double borderWidth;
  final double glossOpacity;

  const LiquidRimPainter({
    required this.radius,
    this.borderWidth = 1.2,
    this.glossOpacity = 0.30,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final safeRadius = radius.isFinite && radius > 0 ? radius : 0.0;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(safeRadius));

    canvas.save();
    canvas.clipRRect(rrect);

    // Top gloss
    final glossRect = Rect.fromLTWH(0, 0, size.width, size.height * 0.5);
    canvas.drawRect(
      glossRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: glossOpacity),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(glossRect),
    );

    // Soft bottom inner glow
    final glowRect =
        Rect.fromLTWH(0, size.height * 0.72, size.width, size.height * 0.28);
    canvas.drawRect(
      glowRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: glossOpacity * 0.35),
          ],
        ).createShader(glowRect),
    );
    canvas.restore();

    // Specular rim
    canvas.drawRRect(
      rrect.deflate(borderWidth / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = borderWidth
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.90),
            Colors.white.withValues(alpha: 0.14),
            Colors.white.withValues(alpha: 0.06),
            Colors.white.withValues(alpha: 0.55),
          ],
          stops: const [0.0, 0.38, 0.68, 1.0],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant LiquidRimPainter old) =>
      old.radius != radius ||
      old.borderWidth != borderWidth ||
      old.glossOpacity != glossOpacity;
}

class LiquidGlass extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blur;
  final double saturation;
  final Color tintColor;
  final double tintOpacity;
  final double shadowOpacity;
  final double borderWidth;

  const LiquidGlass({
    super.key,
    required this.child,
    this.radius = 24,
    this.padding = EdgeInsets.zero,
    this.blur = 22,
    this.saturation = 1.6,
    this.tintColor = Colors.white,
    this.tintOpacity = 0.18,
    this.shadowOpacity = 0.12,
    this.borderWidth = 1.2,
  });

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0B2A6B).withValues(alpha: shadowOpacity),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ImageFilter.blur(
          sigmaX: blur,
          sigmaY: blur,
          tileMode: TileMode.mirror,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: r,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  tintColor.withValues(
                      alpha: (tintOpacity + 0.12).clamp(0.0, 1.0)),
                  tintColor.withValues(
                      alpha: (tintOpacity - 0.05).clamp(0.0, 1.0)),
                ],
              ),
            ),
            child: CustomPaint(
              foregroundPainter:
                  LiquidRimPainter(radius: radius, borderWidth: borderWidth),
              child: Padding(padding: padding, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Small circular glass badge holding an icon.
class LiquidGlassBadge extends StatelessWidget {
  final IconData icon;
  final double size;
  final Color iconColor;

  const LiquidGlassBadge({
    super.key,
    required this.icon,
    this.size = 38,
    this.iconColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    return LiquidGlass(
      radius: size / 2,
      blur: 14,
      tintOpacity: 0.26,
      shadowOpacity: 0.10,
      child: SizedBox(
        width: size,
        height: size,
        child: Center(child: Icon(icon, size: size * 0.52, color: iconColor)),
      ),
    );
  }
}

/// iOS-like press feedback (squish on press, slight lift on hover).
class LiquidPress extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;

  const LiquidPress({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale = 0.96,
  });

  @override
  State<LiquidPress> createState() => _LiquidPressState();
}

class _LiquidPressState extends State<LiquidPress> {
  bool _down = false;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scale = _down ? widget.pressedScale : (_hover ? 1.02 : 1.0);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: scale,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: _down ? 0.92 : 1.0,
            duration: const Duration(milliseconds: 140),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}