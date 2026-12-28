import 'package:flutter/material.dart';

const Color white = Colors.white;
const Color black = Colors.black;
const Color grey = Color.fromARGB(255, 92, 91, 91);
const Color cyanLight = Color(0xFFD6EEF1);

/// Brand and semantic colours. Prefer `Theme.of(context).colorScheme` in
/// widgets so light and dark mode both work; use these for meaning
/// (danger, warning) and brand accents.
class MainColors {
  static const Color seed = Color(0xFF0F7B6C);
  static const Color primaryGreen = Color(0xFF0F7B6C);
  static const Color primaryBlue = Color(0xFF3B6FD8);
  static const Color accentTeal = Color(0xFF13A89E);
  static const Color lightGreen = Color(0xFFE7F4F1);
  static const Color lightBlue = Color(0xFFE6EEFC);
  static const Color mediumGreen = Color(0xFF6FC2B2);
  static const Color darkGrey = Color(0xFF1E2A27);
  static const Color mediumGrey = Color(0xFF66736F);
  static const Color lightGrey = Color(0xFFF4F7F6);
  static const Color successGreen = Color(0xFF2E9D5B);
  static const Color warningOrange = Color(0xFFE48A1B);
  static const Color errorRed = Color(0xFFD93B3B);

  /// Mood/energy scale colours, from 1 (low) to 5 (high).
  static const List<Color> scale = [
    Color(0xFFE5675B),
    Color(0xFFF0A050),
    Color(0xFFE9C94F),
    Color(0xFF8CC66A),
    Color(0xFF3FAE7A),
  ];

  static Color forScale(int value) => scale[(value - 1).clamp(0, 4)];
}

class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
}

class AppRadius {
  static const double sm = 10;
  static const double md = 16;

  /// Floating cards.
  static const double card = 22;
  static const double lg = 24;
}

/// The bundled typeface (Plus Jakarta Sans, SIL Open Font License).
const String appFontFamily = 'PlusJakartaSans';

/// The soft shadow under floating cards and the tab bar.
List<BoxShadow> softShadow(BuildContext context, {double lift = 1}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return [
    BoxShadow(
      color: (dark ? Colors.black : const Color(0xFF0F2A26)).withValues(
        alpha: dark ? 0.35 : 0.07 * lift,
      ),
      blurRadius: 24 * lift,
      offset: Offset(0, 8 * lift),
    ),
    BoxShadow(
      color: (dark ? Colors.black : const Color(0xFF0F2A26)).withValues(
        alpha: dark ? 0.2 : 0.04,
      ),
      blurRadius: 4,
      offset: const Offset(0, 1),
    ),
  ];
}

/// One colour per kind of topic, always shown with a word or an icon so
/// colour is never the only cue.
enum TopicColor {
  pain(Color(0xFFF07B6A), Color(0xFFFF9A8B), Icons.bolt, 'topic.pain'),
  sleep(
    Color(0xFF8E7CE0),
    Color(0xFFB3A6F5),
    Icons.bedtime_outlined,
    'topic.sleep',
  ),
  drink(
    Color(0xFF3D8BEB),
    Color(0xFF7DB4F7),
    Icons.water_drop_outlined,
    'topic.drink',
  ),
  move(
    Color(0xFF2FA866),
    Color(0xFF6CD49A),
    Icons.directions_run,
    'topic.move',
  ),
  mood(
    Color(0xFFE9A91C),
    Color(0xFFF5C95A),
    Icons.wb_sunny_outlined,
    'topic.mood',
  ),
  calm(
    Color(0xFF13A89E),
    Color(0xFF4FD1C5),
    Icons.favorite_border,
    'topic.other',
  );

  const TopicColor(this.light, this.dark, this.icon, this.labelKey);

  final Color light;
  final Color dark;
  final IconData icon;
  final String labelKey;

  Color of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;

  /// The surface of a card about this topic (what the app noticed): a
  /// light tint of the colour on white, a muted one in dark mode. Pain
  /// gets a warm neutral instead of its own colour: red-ish surfaces are
  /// kept for safety.
  Color surface(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = dark
        ? Theme.of(context).colorScheme.surfaceContainer
        : Colors.white;
    final tint = this == pain
        ? (dark ? const Color(0xFFB8A48F) : const Color(0xFFC4A584))
        : of(context);
    return Color.alphaBlend(tint.withValues(alpha: dark ? 0.10 : 0.12), base);
  }

  /// A pale wash of the colour, for chips and calendar days.
  Color wash(BuildContext context) => of(context).withValues(
    alpha: Theme.of(context).brightness == Brightness.dark ? 0.28 : 0.16,
  );
}

ThemeData _buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: MainColors.seed,
    brightness: brightness,
  ).copyWith(error: MainColors.errorRed);
  final isLight = brightness == Brightness.light;
  final background = isLight ? const Color(0xFFF3F6F5) : scheme.surface;

  return ThemeData(
    useMaterial3: true,
    fontFamily: appFontFamily,
    colorScheme: scheme,
    brightness: brightness,
    scaffoldBackgroundColor: background,
    visualDensity: VisualDensity.adaptivePlatformDensity,
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: appFontFamily,
        fontSize: 22,
        fontWeight: FontWeight.w800,
        color: scheme.onSurface,
      ),
    ),
    // Floating cards: a soft shadow instead of a hard outline.
    cardTheme: CardThemeData(
      color: isLight ? white : scheme.surfaceContainer,
      elevation: isLight ? 3 : 1,
      shadowColor: isLight
          ? const Color(0xFF0F2A26).withValues(alpha: 0.18)
          : Colors.black,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: isLight
            ? BorderSide.none
            : BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: isLight ? white : scheme.surfaceContainerLow,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(minimumSize: const Size(0, 44)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: isLight ? white : scheme.surfaceContainerHigh,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: isLight ? white : scheme.surfaceContainerHigh,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: isLight ? white : scheme.surfaceContainer,
      indicatorColor: scheme.primaryContainer,
      // Five tabs: "Instellingen" must fit on one line on a 390 pt phone.
      labelTextStyle: WidgetStateProperty.all(
        // 12 is the smallest caption; a lighter weight and slightly
        // tighter spacing keep "Instellingen" whole at that size.
        const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          letterSpacing: -0.3,
        ),
      ),
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      iconColor: scheme.primary,
      // This replaces the theme's text style: without the family, subtitles
      // fall back to the phone's own font.
      subtitleTextStyle: TextStyle(
        fontFamily: appFontFamily,
        color: scheme.onSurfaceVariant,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: isLight ? white : scheme.surfaceContainerHigh,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: 14,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        iconColor: scheme.onPrimary,
        elevation: 0,
        minimumSize: const Size(0, 52),
        textStyle: const TextStyle(
          fontFamily: appFontFamily,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 52),
        textStyle: const TextStyle(
          fontFamily: appFontFamily,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      side: BorderSide(color: scheme.outlineVariant),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

ThemeData themeData = _buildTheme(Brightness.light);
ThemeData darkThemeData = _buildTheme(Brightness.dark);
