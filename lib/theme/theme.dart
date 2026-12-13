import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Semantic positive/negative colors (money in / money out).
///
/// Success re-uses the brand green so the whole app speaks one green instead
/// of a brand pastel plus an unrelated forest green. As *text or icons* the
/// exact [AppTheme.primaryColor] fails contrast on light surfaces, so the
/// text variant is the same hue and saturation, darkened. Errors use a
/// desaturated, washed-out red rather than Material's fully saturated one.
class AppSemanticColors {
  const AppSemanticColors._();

  /// Exact brand primary, for *surfaces* (success snackbars, chips, avatars).
  static const Color positiveFill = AppTheme.primaryColor;

  /// Dark brand ink for text placed on [positiveFill].
  static const Color onPositiveFill = Color(0xFF14351D);

  /// Washed-out red for error *surfaces* (snackbars, destructive buttons).
  /// White text on it still clears 4.5:1.
  static const Color negativeFill = Color(0xFFA65B53);

  static Color positive(BuildContext context) =>
      Theme.of(context).brightness == Brightness.light
          ? const Color(0xFF477326) // brand hue, inked for AA on light
          : positiveFill; // the primary colour itself on dark surfaces

  static Color negative(BuildContext context) =>
      Theme.of(context).brightness == Brightness.light
          ? const Color(0xFFB0554D)
          : const Color(0xFFE39A92);

  /// Amber for drafts / pending states.
  static Color warning(BuildContext context) =>
      Theme.of(context).brightness == Brightness.light
          ? const Color(0xFF8A6100)
          : const Color(0xFFFFCF68);
}

typedef PalettePair = ({Color background, Color foreground});

/// Multi-hue deterministic palettes for profile avatars and expense categories
/// so lists, breakdowns, and group avatars aren't monotone green.
class AppPalette {
  const AppPalette._();

  static const List<PalettePair> _lightAvatars = [
    (background: Color(0xFFDCEEFB), foreground: Color(0xFF0E4A7B)), // Cobalt
    (background: Color(0xFFFDE2D8), foreground: Color(0xFF8C2D19)), // Coral
    (background: Color(0xFFEBDDF8), foreground: Color(0xFF522582)), // Plum
    (background: Color(0xFFD6F2EB), foreground: Color(0xFF0D594B)), // Teal
    (background: Color(0xFFFAECD1), foreground: Color(0xFF784908)), // Amber
    (background: Color(0xFFFADCE8), foreground: Color(0xFF851C4C)), // Rose
    (background: Color(0xFFDFE2FB), foreground: Color(0xFF283593)), // Indigo
    (background: Color(0xFFDFF2D8), foreground: Color(0xFF265C1A)), // Sage
    (background: Color(0xFFD6F0F5), foreground: Color(0xFF0A5564)), // Cyan
    (background: Color(0xFFF6E3CE), foreground: Color(0xFF703B0E)), // Terracotta
  ];

  static const List<PalettePair> _darkAvatars = [
    (background: Color(0xFF1B3A54), foreground: Color(0xFF9AD1FA)), // Cobalt
    (background: Color(0xFF4F241A), foreground: Color(0xFFFFB5A0)), // Coral
    (background: Color(0xFF3A2352), foreground: Color(0xFFD6B8FB)), // Plum
    (background: Color(0xFF174239), foreground: Color(0xFF8CE6D2)), // Teal
    (background: Color(0xFF4A3512), foreground: Color(0xFFF9D082)), // Amber
    (background: Color(0xFF4F1D35), foreground: Color(0xFFF8AECB)), // Rose
    (background: Color(0xFF232957), foreground: Color(0xFFB5BEFF)), // Indigo
    (background: Color(0xFF24421C), foreground: Color(0xFFBBE3A3)), // Sage
    (background: Color(0xFF163E47), foreground: Color(0xFF8FE0EE)), // Cyan
    (background: Color(0xFF492C16), foreground: Color(0xFFF4BF90)), // Terracotta
  ];

  static int _stableHash(String seed) {
    var hash = 0x811c9dc5;
    for (final unit in seed.trim().toLowerCase().codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }

  /// Deterministic colorful avatar background + foreground pair for a user or
  /// friend key. Safe in both light and dark themes.
  static PalettePair avatarColorsFor(String seed, Brightness brightness) {
    final palette = brightness == Brightness.dark ? _darkAvatars : _lightAvatars;
    if (seed.trim().isEmpty) return palette.first;
    return palette[_stableHash(seed) % palette.length];
  }

  /// Convenience wrapper reading brightness from [context].
  static PalettePair avatarColors(BuildContext context, String seed) =>
      avatarColorsFor(seed, Theme.of(context).brightness);

  /// Distinct, readable category icon badge colors across expense types.
  static PalettePair categoryColorsFor(
    String categoryName,
    Brightness brightness, {
    bool isSettlement = false,
  }) {
    final isDark = brightness == Brightness.dark;
    if (isSettlement) {
      return isDark
          ? const (background: Color(0xFF23421B), foreground: Color(0xFFBBE3A3))
          : const (background: Color(0xFFDCF0D1), foreground: Color(0xFF245717));
    }
    switch (categoryName.trim().toLowerCase()) {
      case 'food & drinks':
      case 'food':
        return isDark
            ? const (background: Color(0xFF4E2618), foreground: Color(0xFFFFB494))
            : const (background: Color(0xFFFDE3D6), foreground: Color(0xFF9A3412));
      case 'transportation':
      case 'transport':
        return isDark
            ? const (background: Color(0xFF193855), foreground: Color(0xFF91CEFF))
            : const (background: Color(0xFFD9EEFC), foreground: Color(0xFF0C4A82));
      case 'entertainment':
        return isDark
            ? const (background: Color(0xFF3A2352), foreground: Color(0xFFD8BAFF))
            : const (background: Color(0xFFEDE0FC), foreground: Color(0xFF5B21B6));
      case 'shopping':
        return isDark
            ? const (background: Color(0xFF4E1E36), foreground: Color(0xFFFAB0CE))
            : const (background: Color(0xFFFBE0EC), foreground: Color(0xFF9D174D));
      case 'utilities':
        return isDark
            ? const (background: Color(0xFF483510), foreground: Color(0xFFFCD379))
            : const (background: Color(0xFFFEF0C7), foreground: Color(0xFF8A5404));
      case 'rent':
        return isDark
            ? const (background: Color(0xFF242A58), foreground: Color(0xFFB8C1FF))
            : const (background: Color(0xFFE0E5FD), foreground: Color(0xFF283593));
      case 'other':
      default:
        return isDark
            ? const (background: Color(0xFF174039), foreground: Color(0xFF8BE4D2))
            : const (background: Color(0xFFD7F2EB), foreground: Color(0xFF0F5E4E));
    }
  }

  /// Convenience wrapper reading brightness from [context].
  static PalettePair categoryColors(
    BuildContext context,
    String categoryName, {
    bool isSettlement = false,
  }) =>
      categoryColorsFor(
        categoryName,
        Theme.of(context).brightness,
        isSettlement: isSettlement,
      );
}

class AppTheme {
  // Define common colors
  static const Color primaryColor = Color(0xFF99CF70);
  static const Color primaryDarkColor = Color(0xFF85B762);
  static const Color accentColor = Color(0xFFBBE3A3);
  static const Color errorColor = Color(0xFFB0554D);

  /// Same washed-out red, lifted for dark surfaces.
  static const Color errorColorDark = Color(0xFFE39A92);

  /// Secondary/outlined buttons stay borderless to match tonal & filled buttons.
  static const BorderSide outlinedButtonBorderSide = BorderSide.none;

  // Deep ink green: white-on-#99CF70 fails WCAG contrast (~1.9:1); this
  // keeps the brand hue while staying comfortably AA/AAA on the light
  // primary fill.
  static const Color _lightOnPrimaryColor = Color(0xFF14351D);

  // Light theme colors
  static const Color _lightTextPrimaryColor =
      Color(0xFF161616); // Dark text in light mode
  static const Color _lightTextSecondaryColor =
      Color(0xFF555555); // Secondary text in light mode
  static const Color _lightBackgroundColor =
      Color.fromARGB(255, 238, 241, 237); // Light background
  static const Color _lightCardColor = Colors.white;
  static const Color _lightDividerColor = Color(0xFFDDDDDD);

  // Dark theme colors
  static const Color _darkTextPrimaryColor =
      Color(0xFFE2E7E0); // Light text in dark mode
  static const Color _darkTextSecondaryColor =
      Color(0xFFAAAAAA); // Secondary text in dark mode
  static const Color _darkBackgroundColor =
      Color(0xFF161616); // Dark background you requested
  static const Color _darkCardColor =
      Color(0xFF212121); // Slightly lighter than background for cards
  static const Color _darkDividerColor = Color(0xFF424242);

  // Define text themes
  static TextTheme _buildTextTheme(
      TextTheme base, Color textColor, Color secondaryTextColor) {
    return base.copyWith(
      // Headings - Using Outfit font
      displayLarge: GoogleFonts.outfit(
        textStyle: base.displayLarge?.copyWith(color: textColor),
        fontSize: 32,
        fontWeight: FontWeight.bold,
      ),
      displayMedium: GoogleFonts.outfit(
        textStyle: base.displayMedium?.copyWith(color: textColor),
        fontSize: 28,
        fontWeight: FontWeight.bold,
      ),
      displaySmall: GoogleFonts.outfit(
        textStyle: base.displaySmall?.copyWith(color: textColor),
        fontSize: 24,
        fontWeight: FontWeight.bold,
      ),
      headlineLarge: GoogleFonts.outfit(
        textStyle: base.headlineLarge?.copyWith(color: textColor),
        fontSize: 24,
        fontWeight: FontWeight.w700,
      ),
      headlineMedium: GoogleFonts.outfit(
        textStyle: base.headlineMedium?.copyWith(color: textColor),
        fontSize: 22,
        fontWeight: FontWeight.w600,
      ),
      headlineSmall: GoogleFonts.outfit(
        textStyle: base.headlineSmall?.copyWith(color: textColor),
        fontSize: 20,
        fontWeight: FontWeight.w600,
      ),
      titleLarge: GoogleFonts.outfit(
        textStyle: base.titleLarge?.copyWith(color: textColor),
        fontSize: 18,
        fontWeight: FontWeight.w600,
      ),
      titleMedium: GoogleFonts.outfit(
        textStyle: base.titleMedium?.copyWith(color: textColor),
        fontSize: 16,
        fontWeight: FontWeight.w500,
      ),
      titleSmall: GoogleFonts.outfit(
        textStyle: base.titleSmall?.copyWith(color: textColor),
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),

      // Body - Using Inter font
      bodyLarge: GoogleFonts.inter(
        textStyle: base.bodyLarge?.copyWith(color: textColor),
        fontSize: 16,
        fontWeight: FontWeight.normal,
      ),
      bodyMedium: GoogleFonts.inter(
        textStyle: base.bodyMedium?.copyWith(color: textColor),
        fontSize: 14,
        fontWeight: FontWeight.normal,
      ),
      bodySmall: GoogleFonts.inter(
        textStyle: base.bodySmall?.copyWith(color: secondaryTextColor),
        fontSize: 12,
        fontWeight: FontWeight.normal,
      ),
      labelLarge: GoogleFonts.inter(
        textStyle: base.labelLarge?.copyWith(color: textColor),
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
      labelMedium: GoogleFonts.inter(
        textStyle: base.labelMedium?.copyWith(color: textColor),
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
      labelSmall: GoogleFonts.inter(
        textStyle: base.labelSmall?.copyWith(color: secondaryTextColor),
        fontSize: 10,
        fontWeight: FontWeight.w500,
      ),
    );
  }

  // Light theme
  static final ThemeData lightTheme = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: const ColorScheme.light(
      primary: primaryColor,
      secondary: accentColor,
      error: errorColor,
      onPrimary: _lightOnPrimaryColor,
      onSecondary: _lightTextPrimaryColor,
      onError: Colors.white,
      primaryContainer: accentColor,
      onPrimaryContainer: _lightOnPrimaryColor,
      secondaryContainer: Color(0xFFE4F0DC),
      onSecondaryContainer: _lightOnPrimaryColor,
      surface: _lightCardColor,
      onSurface: _lightTextPrimaryColor,
      surfaceContainerHighest: Color(0xFFEDF1E9),
      onSurfaceVariant: _lightTextSecondaryColor,
      outline: _lightDividerColor,
      outlineVariant: _lightDividerColor,
    ),
    scaffoldBackgroundColor: _lightBackgroundColor,
    cardColor: _lightCardColor,
    dividerColor: _lightDividerColor.withValues(alpha: 0.45),
    dividerTheme: DividerThemeData(
      color: _lightDividerColor.withValues(alpha: 0.45),
      thickness: 0.6,
      space: 1,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: _lightTextPrimaryColor,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      systemOverlayStyle: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
      ),
      iconTheme: const IconThemeData(color: _lightTextPrimaryColor),
      titleTextStyle: GoogleFonts.outfit(
        fontSize: 22,
        fontWeight: FontWeight.w600,
        color: _lightTextPrimaryColor,
      ),
    ),
    iconTheme: const IconThemeData(
      color: _lightTextSecondaryColor,
    ),
    textTheme: _buildTextTheme(
      ThemeData.light().textTheme,
      _lightTextPrimaryColor,
      _lightTextSecondaryColor,
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        foregroundColor: _lightOnPrimaryColor,
        backgroundColor: primaryColor,
        elevation: 0,
        minimumSize: const Size(64, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: GoogleFonts.inter(
          fontWeight: FontWeight.w600,
          fontSize: 16,
        ),
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: _lightCardColor,
      surfaceTintColor: Colors.transparent,
      headerBackgroundColor: primaryColor,
      headerForegroundColor: _lightOnPrimaryColor,
      rangePickerBackgroundColor: _lightCardColor,
      rangePickerSurfaceTintColor: Colors.transparent,
      rangePickerHeaderBackgroundColor: primaryColor,
      rangePickerHeaderForegroundColor: _lightOnPrimaryColor,
      rangeSelectionBackgroundColor: accentColor.withValues(alpha: 0.45),
      dayForegroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return _lightOnPrimaryColor;
        if (states.contains(WidgetState.disabled)) {
          return _lightTextSecondaryColor.withValues(alpha: 0.4);
        }
        return _lightTextPrimaryColor;
      }),
      dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return primaryColor;
        return null;
      }),
      todayForegroundColor: WidgetStateProperty.all(_lightOnPrimaryColor),
      todayBorder: const BorderSide(color: Color(0xFF477326), width: 1.5),
      confirmButtonStyle: TextButton.styleFrom(
        foregroundColor: const Color(0xFF477326),
        textStyle: GoogleFonts.inter(fontWeight: FontWeight.w600),
      ),
      cancelButtonStyle: TextButton.styleFrom(
        foregroundColor: _lightTextSecondaryColor,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: primaryColor,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        textStyle: GoogleFonts.inter(
          fontWeight: FontWeight.w500,
          fontSize: 16,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: _lightOnPrimaryColor,
        backgroundColor: const Color(0xFFE4F0DC),
        side: outlinedButtonBorderSide,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: GoogleFonts.inter(
          fontWeight: FontWeight.w500,
          fontSize: 16,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _lightDividerColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _lightDividerColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: primaryColor, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: errorColor, width: 1),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      hintStyle: GoogleFonts.inter(
        color: _lightTextSecondaryColor,
        fontSize: 14,
      ),
      labelStyle: GoogleFonts.inter(
        color: _lightTextSecondaryColor,
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.grey[200],
      disabledColor: Colors.grey[300],
      selectedColor: primaryColor.withValues(alpha: 0.2),
      secondarySelectedColor: primaryColor.withValues(alpha: 0.2),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
      labelStyle: GoogleFonts.inter(
        fontSize: 14,
        color: _lightTextPrimaryColor,
      ),
      secondaryLabelStyle: GoogleFonts.inter(
        fontSize: 14,
        color: primaryColor,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
    ),
    bottomAppBarTheme: const BottomAppBarThemeData(
      color: Colors.white,
      elevation: 8,
    ),
    cardTheme: const CardThemeData(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
      elevation: 1,
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: primaryColor,
      foregroundColor: _lightOnPrimaryColor,
      elevation: 4,
      shape: CircleBorder(),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF2B2B2B),
      contentTextStyle: GoogleFonts.inter(color: Colors.white, fontSize: 14),
      actionTextColor: accentColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      insetPadding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: _lightCardColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
      ),
      titleTextStyle: GoogleFonts.outfit(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: _lightTextPrimaryColor,
      ),
      contentTextStyle: GoogleFonts.inter(
        fontSize: 15,
        height: 1.4,
        color: _lightTextSecondaryColor,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: _lightCardColor,
      surfaceTintColor: Colors.transparent,
      iconColor: _lightTextPrimaryColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      textStyle: GoogleFonts.inter(
        fontSize: 14,
        color: _lightTextPrimaryColor,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: _lightCardColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    tabBarTheme: const TabBarThemeData(
      dividerColor: Colors.transparent,
      labelStyle: TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.3),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: primaryColor,
    ),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: primaryDarkColor,
      selectionColor: Color(0x5599CF70),
      selectionHandleColor: primaryDarkColor,
    ),
  );

  // Dark theme
  static final ThemeData darkTheme = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: const ColorScheme.dark(
      primary: primaryColor,
      secondary: accentColor,
      error: errorColorDark,
      onPrimary: _lightTextPrimaryColor, // Dark text on primary buttons
      onSecondary: _lightTextPrimaryColor,
      onError: _lightTextPrimaryColor,
      primaryContainer: Color(0xFF2F4A26),
      onPrimaryContainer: accentColor,
      secondaryContainer: Color(0xFF293B23),
      onSecondaryContainer: accentColor,
      surface: _darkCardColor,
      onSurface: _darkTextPrimaryColor,
      surfaceContainerHighest: Color(0xFF2A2A2A),
      onSurfaceVariant: _darkTextSecondaryColor,
      outline: _darkDividerColor,
      outlineVariant: _darkDividerColor,
    ),
    scaffoldBackgroundColor: _darkBackgroundColor,
    cardColor: _darkCardColor,
    dividerColor: _darkDividerColor.withValues(alpha: 0.35),
    dividerTheme: DividerThemeData(
      color: _darkDividerColor.withValues(alpha: 0.35),
      thickness: 0.6,
      space: 1,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: _darkTextPrimaryColor,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      systemOverlayStyle: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      iconTheme: const IconThemeData(color: _darkTextPrimaryColor),
      titleTextStyle: GoogleFonts.outfit(
        fontSize: 22,
        fontWeight: FontWeight.w600,
        color: _darkTextPrimaryColor,
      ),
    ),
    iconTheme: const IconThemeData(
      color: _darkTextSecondaryColor,
    ),
    textTheme: _buildTextTheme(
      ThemeData.dark().textTheme,
      _darkTextPrimaryColor,
      _darkTextSecondaryColor,
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: _darkCardColor,
      surfaceTintColor: Colors.transparent,
      headerBackgroundColor: const Color(0xFF2A2E28),
      headerForegroundColor: _darkTextPrimaryColor,
      rangePickerBackgroundColor: _darkCardColor,
      rangePickerSurfaceTintColor: Colors.transparent,
      rangePickerHeaderBackgroundColor: const Color(0xFF2A2E28),
      rangePickerHeaderForegroundColor: _darkTextPrimaryColor,
      rangeSelectionBackgroundColor: primaryColor.withValues(alpha: 0.25),
      dayForegroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return _lightOnPrimaryColor;
        if (states.contains(WidgetState.disabled)) {
          return _darkTextSecondaryColor.withValues(alpha: 0.4);
        }
        return _darkTextPrimaryColor;
      }),
      dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return primaryColor;
        return null;
      }),
      todayForegroundColor: WidgetStateProperty.all(primaryColor),
      todayBorder: const BorderSide(color: primaryColor, width: 1.5),
      confirmButtonStyle: TextButton.styleFrom(
        foregroundColor: primaryColor,
        textStyle: GoogleFonts.inter(fontWeight: FontWeight.w600),
      ),
      cancelButtonStyle: TextButton.styleFrom(
        foregroundColor: _darkTextSecondaryColor,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        foregroundColor: _lightTextPrimaryColor, // Dark text on light buttons
        backgroundColor: primaryColor,
        elevation: 0,
        minimumSize: const Size(64, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: GoogleFonts.inter(
          fontWeight: FontWeight.w600,
          fontSize: 16,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: accentColor,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        textStyle: GoogleFonts.inter(
          fontWeight: FontWeight.w500,
          fontSize: 16,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: accentColor,
        backgroundColor: const Color(0xFF293B23),
        side: outlinedButtonBorderSide,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: GoogleFonts.inter(
          fontWeight: FontWeight.w500,
          fontSize: 16,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF2A2A2A),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _darkDividerColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _darkDividerColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: accentColor, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: errorColorDark, width: 1),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      hintStyle: GoogleFonts.inter(
        color: _darkTextSecondaryColor,
        fontSize: 14,
      ),
      labelStyle: GoogleFonts.inter(
        color: _darkTextSecondaryColor,
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.grey[800],
      disabledColor: Colors.grey[700],
      selectedColor: primaryColor.withValues(alpha: 0.3),
      secondarySelectedColor: primaryColor.withValues(alpha: 0.3),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
      labelStyle: GoogleFonts.inter(
        fontSize: 14,
        color: _darkTextPrimaryColor,
      ),
      secondaryLabelStyle: GoogleFonts.inter(
        fontSize: 14,
        color: accentColor,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
    ),
    bottomAppBarTheme: const BottomAppBarThemeData(
      color: _darkCardColor,
      elevation: 8,
    ),
    cardTheme: const CardThemeData(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
      elevation: 1,
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: primaryColor,
      foregroundColor: _lightTextPrimaryColor, // Dark text on primary color
      elevation: 4,
      shape: CircleBorder(),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFFEFEFEF),
      contentTextStyle:
          GoogleFonts.inter(color: const Color(0xFF1A1A1A), fontSize: 14),
      actionTextColor: const Color(0xFF2F6B3C),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      insetPadding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: const Color(0xFF2A2A2A),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
      ),
      titleTextStyle: GoogleFonts.outfit(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: _darkTextPrimaryColor,
      ),
      contentTextStyle: GoogleFonts.inter(
        fontSize: 15,
        height: 1.4,
        color: _darkTextSecondaryColor,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: const Color(0xFF2A2A2A),
      surfaceTintColor: Colors.transparent,
      iconColor: _darkTextPrimaryColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      textStyle: GoogleFonts.inter(
        fontSize: 14,
        color: _darkTextPrimaryColor,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: _darkCardColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    tabBarTheme: const TabBarThemeData(
      dividerColor: Colors.transparent,
      labelStyle: TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.3),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: primaryColor,
    ),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: primaryColor,
      selectionColor: Color(0x4499CF70),
      selectionHandleColor: primaryColor,
    ),
  );
}

class ThemeNotifier extends ChangeNotifier {
  // Start in system mode so the first frame matches the platform look;
  // the load completes almost instantly and overrides it if the user has
  // previously chosen a theme explicitly.
  ThemeMode _themeMode = ThemeMode.system;
  bool _isDisposed = false;

  ThemeMode get themeMode => _themeMode;

  ThemeNotifier() {
    _loadThemeFromPreferences();
  }

  void toggleTheme() {
    final isDark = _effectiveIsDark;
    _themeMode = isDark ? ThemeMode.light : ThemeMode.dark;
    notifyListeners();
    _saveThemeToPreferences();
  }

  void setThemeMode(ThemeMode mode) {
    _themeMode = mode;
    notifyListeners();
    _saveThemeToPreferences();
  }

  bool get _effectiveIsDark {
    switch (_themeMode) {
      case ThemeMode.dark:
        return true;
      case ThemeMode.light:
        return false;
      case ThemeMode.system:
        return WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.dark;
    }
  }

  void _notify() {
    if (!_isDisposed) notifyListeners();
  }

  Future<void> _loadThemeFromPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final isDarkMode = prefs.getBool('isDarkMode');
    if (isDarkMode != null) {
      _themeMode = isDarkMode ? ThemeMode.dark : ThemeMode.light;
      _notify();
    }
  }

  Future<void> _saveThemeToPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isDarkMode', _effectiveIsDark);
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
