import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeController extends ChangeNotifier {
  static final ThemeController instance = ThemeController._();
  ThemeController._();

  static const String _prefKey = 'godude_theme_mode';
  ThemeMode _mode = ThemeMode.light;

  ThemeMode get mode => _mode;
  bool get isDarkMode => _mode == ThemeMode.dark;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefKey);
      if (saved == 'dark') {
        _mode = ThemeMode.dark;
      } else if (saved == 'system') {
        _mode = ThemeMode.system;
      } else {
        _mode = ThemeMode.light;
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setMode(ThemeMode next) async {
    if (_mode == next) return;
    _mode = next;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefKey,
        next == ThemeMode.dark
            ? 'dark'
            : next == ThemeMode.system
            ? 'system'
            : 'light',
      );
    } catch (_) {}
  }

  Future<void> toggleLightDark() =>
      setMode(_mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark);
}

class AppTheme {
  // Official GODUDE Brand Colour Palette tokens
  static const Color brandTeal = Color(0xFF008C95);
  static const Color brandTealDark = Color(0xFF006B72);
  static const Color brandSunshine = Color(0xFFFFC107);
  static const Color brandSoftMint = Color(0xFFE6F7F8);
  static const Color brandDeepTeal = Color(0xFF003B40);

  // Brand colors mapped to GODUDE Teal, Sunshine, Soft Mint & Deep Teal
  static const Color darkNavy = brandDeepTeal;
  static const Color navySurface = Color(0xFF06282C);
  static const Color navyBackground = Color(0xFF031D21);
  static const Color skyBlue = Color(0xFF4DD0D8);
  static const Color deepSky = brandTeal;
  static const Color primaryBlue = brandTeal;

  // Service Accent Colors
  static const Color foodGreen = brandTeal;
  static const Color foodGreenLight = Color(0xFF33B5BC);
  static const Color foodYellow = brandSunshine;

  static const Color rideBlue = brandTeal;
  static const Color rideBlueDark = brandTealDark;

  static const Color savingsOrange = Color(0xFFEA580C);
  static const Color savingsOrangeLight = Color(0xFFFB923C);
  static const Color savingsGold = brandSunshine;

  // Neutrals
  static const Color slate50 = Color(0xFFF5FCFC);
  static const Color slate100 = brandSoftMint;
  static const Color slate200 = Color(0xFFCDE7E9);
  static const Color slate300 = Color(0xFFAED7DA);
  static const Color slate400 = Color(0xFF6B9A9E);
  static const Color slate500 = Color(0xFF4D777B);
  static const Color slate600 = Color(0xFF2D595E);
  static const Color slate700 = Color(0xFF18494E);
  static const Color slate800 = Color(0xFF0B373C);
  static const Color slate900 = brandDeepTeal;
  static const Color slate950 = Color(0xFF002428);

  static const Color pageBg = brandSoftMint;
  static const Color mobilePhoneBg = Color(0xFFF4FBFB);
  static const Color darkPhoneBg = Color(0xFF021619);

  // Design System Radii & Spacing
  static const double radiusSm = 12;
  static const double radiusMd = 16;
  static const double radiusLg = 22;
  static const double radiusXl = 28;

  // Motion Tokens
  static const Duration fastDuration = Duration(milliseconds: 160);
  static const Duration normalDuration = Duration(milliseconds: 240);
  static const Curve smoothCurve = Curves.easeOutCubic;

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color cardSurface(BuildContext context) =>
      isDark(context) ? navySurface : Colors.white;

  static Color softSurface(BuildContext context) =>
      isDark(context) ? const Color(0xFF0A3237) : brandSoftMint;

  static Color chipSurface(BuildContext context) =>
      isDark(context) ? const Color(0xFF0E3D43) : const Color(0xFFD5F1F3);

  static Color glassTint(BuildContext context) => isDark(context)
      ? navySurface.withValues(alpha: 0.78)
      : Colors.white.withValues(alpha: 0.88);

  static Color glassBorder(BuildContext context) => isDark(context)
      ? Colors.white.withValues(alpha: 0.14)
      : const Color(0xFFC8E9EC).withValues(alpha: 0.90);

  static Color subtleBorder(BuildContext context) => isDark(context)
      ? Colors.white.withValues(alpha: 0.12)
      : const Color(0xFFC6E5E7);

  static Color primaryText(BuildContext context) =>
      isDark(context) ? Colors.white : brandDeepTeal;

  static Color secondaryText(BuildContext context) =>
      isDark(context) ? const Color(0xFFBCE6E8) : const Color(0xFF2B5B60);

  static Color mutedText(BuildContext context) =>
      isDark(context) ? const Color(0xFF8CC5C9) : const Color(0xFF537B80);

  static LinearGradient canvasGradient(BuildContext context) {
    if (isDark(context)) {
      return const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF021619), Color(0xFF052B30), Color(0xFF031E22)],
      );
    }
    return const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFFF3FBFB), brandSoftMint, Color(0xFFF6FDFD)],
    );
  }

  /// Soft, teal-tinted two-layer elevation used by cards and floating surfaces.
  static List<BoxShadow> softShadow(BuildContext context, {double strength = 1}) {
    if (isDark(context)) {
      return [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.30 * strength),
          blurRadius: 22,
          offset: const Offset(0, 10),
        ),
      ];
    }
    return [
      BoxShadow(
        color: brandDeepTeal.withValues(alpha: 0.07 * strength),
        blurRadius: 24,
        offset: const Offset(0, 10),
      ),
      BoxShadow(
        color: brandDeepTeal.withValues(alpha: 0.05 * strength),
        blurRadius: 3,
        offset: const Offset(0, 1),
      ),
    ];
  }

  /// Refined type scale: stronger headings with slightly tightened tracking,
  /// crisper labels. Colours are inherited so light/dark both work.
  static const TextTheme _refinedText = TextTheme(
    headlineLarge: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -0.6),
    headlineMedium: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -0.5),
    headlineSmall: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -0.3),
    titleLarge: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -0.3),
    titleMedium: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.1),
    titleSmall: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0),
    labelLarge: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.15),
    labelMedium: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.2),
    bodyLarge: TextStyle(letterSpacing: 0.05),
    bodyMedium: TextStyle(letterSpacing: 0.05),
  );

  static ThemeData get lightTheme {
    final base = ColorScheme.fromSeed(
      seedColor: brandTeal,
      brightness: Brightness.light,
      primary: brandTeal,
      secondary: brandSunshine,
      surface: mobilePhoneBg,
      onSurface: brandDeepTeal,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: base,
      scaffoldBackgroundColor: mobilePhoneBg,
      fontFamily: 'Roboto',
      appBarTheme: const AppBarTheme(
        backgroundColor: brandTeal,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        color: Colors.white.withValues(alpha: 0.92),
        elevation: 2,
        shadowColor: brandDeepTeal.withValues(alpha: 0.12),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLg),
          side: const BorderSide(color: Color(0xFFCDE7E9)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        elevation: 16,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: brandDeepTeal,
          side: const BorderSide(color: slate300),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: brandTeal,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: brandSoftMint,
        selectedColor: const Color(0xFFC5ECEF),
        disabledColor: brandSoftMint,
        checkmarkColor: brandDeepTeal,
        labelStyle: const TextStyle(
          color: brandDeepTeal,
          fontWeight: FontWeight.w700,
        ),
        secondaryLabelStyle: const TextStyle(
          color: brandDeepTeal,
          fontWeight: FontWeight.w800,
        ),
        side: const BorderSide(color: slate300),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      listTileTheme: const ListTileThemeData(
        textColor: brandDeepTeal,
        iconColor: slate700,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.94),
        labelStyle: const TextStyle(
          color: slate600,
          fontWeight: FontWeight.w600,
        ),
        floatingLabelStyle: const TextStyle(
          color: brandTeal,
          fontWeight: FontWeight.w700,
        ),
        hintStyle: const TextStyle(color: slate400),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: slate200),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: slate200),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: brandTeal, width: 1.6),
        ),
      ),
      textTheme: _refinedText,
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: brandTeal,
        linearTrackColor: slate200,
        circularTrackColor: Colors.transparent,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Colors.white : slate400,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? brandTeal : slate200,
        ),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? brandTeal : null,
        ),
        checkColor: WidgetStateProperty.all(Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? brandTeal : slate400,
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: brandTeal,
        selectionColor: brandTeal.withValues(alpha: 0.25),
        selectionHandleColor: brandTeal,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: brandDeepTeal,
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w600,
        ),
        actionTextColor: brandSunshine,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shadowColor: brandDeepTeal.withValues(alpha: 0.18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: brandDeepTeal,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: const TextStyle(color: Colors.white, fontSize: 12),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: brandTeal,
        foregroundColor: Colors.white,
        elevation: 3,
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: brandTeal,
        unselectedLabelColor: slate500,
        indicatorColor: brandSunshine,
        dividerColor: slate200,
        labelStyle: TextStyle(fontWeight: FontWeight.w800),
      ),
      dividerTheme: const DividerThemeData(color: slate200, thickness: 1),
    );
  }

  static ThemeData get darkTheme {
    final base = ColorScheme.fromSeed(
      seedColor: brandTeal,
      brightness: Brightness.dark,
      primary: skyBlue,
      secondary: brandSunshine,
      surface: navySurface,
      onSurface: Colors.white,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: base,
      scaffoldBackgroundColor: darkPhoneBg,
      fontFamily: 'Roboto',
      appBarTheme: const AppBarTheme(
        backgroundColor: brandDeepTeal,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        color: navySurface.withValues(alpha: 0.88),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLg),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: navySurface,
        elevation: 16,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: navySurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: skyBlue,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: const Color(0xFF0E3D43),
        selectedColor: brandTeal.withValues(alpha: 0.65),
        disabledColor: const Color(0xFF072B30),
        checkmarkColor: Colors.white,
        labelStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w700,
        ),
        secondaryLabelStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
        ),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      listTileTheme: const ListTileThemeData(
        textColor: Colors.white,
        iconColor: Colors.white70,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: brandDeepTeal.withValues(alpha: 0.80),
        labelStyle: const TextStyle(
          color: Colors.white70,
          fontWeight: FontWeight.w600,
        ),
        floatingLabelStyle: const TextStyle(
          color: skyBlue,
          fontWeight: FontWeight.w700,
        ),
        hintStyle: const TextStyle(color: Colors.white54),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: skyBlue, width: 1.6),
        ),
      ),
      textTheme: _refinedText,
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: skyBlue,
        linearTrackColor: Color(0x1FFFFFFF),
        circularTrackColor: Colors.transparent,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Colors.white : Colors.white54,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? brandTeal
              : Colors.white.withValues(alpha: 0.16),
        ),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? skyBlue : null,
        ),
        checkColor: WidgetStateProperty.all(brandDeepTeal),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? skyBlue : Colors.white54,
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: skyBlue,
        selectionColor: skyBlue.withValues(alpha: 0.30),
        selectionHandleColor: skyBlue,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF0E3D43),
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w600,
        ),
        actionTextColor: brandSunshine,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: navySurface,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: brandTeal,
        foregroundColor: Colors.white,
        elevation: 3,
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: skyBlue,
        unselectedLabelColor: Colors.white60,
        indicatorColor: brandSunshine,
        labelStyle: TextStyle(fontWeight: FontWeight.w800),
      ),
      dividerTheme: DividerThemeData(
        color: Colors.white.withValues(alpha: 0.10),
        thickness: 1,
      ),
    );
  }
}
