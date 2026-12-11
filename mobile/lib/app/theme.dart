import 'package:material_ui/material_ui.dart';

/// Obsidian Studio (Dark) & Warm Editorial Paper (Light) design system for LexiLearn.
class LexiTheme {
  LexiTheme._();

  // Obsidian Studio (Dark)
  static const Color _primaryDark = Color(0xFF818CF8); // Electric Indigo
  static const Color _secondaryDark = Color(0xFF10B981); // Emerald Jade
  static const Color _tertiaryDark = Color(0xFFF59E0B); // Warm Amber
  static const Color _surfaceDark = Color(0xFF0B0D13); // Deep Ink
  static const Color _surfaceContainerDark = Color(0xFF131722); // Velvet Card
  static const Color _surfaceContainerHighDark = Color(0xFF1C2232);

  // Warm Editorial Paper (Light)
  static const Color _primaryLight = Color(0xFF4F46E5); // Deep Indigo
  static const Color _secondaryLight = Color(0xFF059669); // Deep Jade
  static const Color _tertiaryLight = Color(0xFFD97706); // Warm Amber
  static const Color _surfaceLight = Color(0xFFFBF9F5); // Warm Alabaster Paper
  static const Color _surfaceContainerLight = Color(0xFFFFFFFF);

  /// Language-adaptive signature color so each language has an unmistakable
  /// visual identity across cards, badges, and borders.
  static Color languageAccent(String code, {bool isDark = true}) {
    switch (code.toLowerCase()) {
      case 'en':
        return isDark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5);
      case 'fr':
        return isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
      case 'de':
        return isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);
      case 'ar':
        return isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
      default:
        return isDark ? _primaryDark : _primaryLight;
    }
  }

  /// Returns true when [text] is a full sentence or long expression (4+ words
  /// or 38+ characters) so cards automatically switch to the Editorial Quote
  /// layout instead of oversized single-word display text.
  static bool isSentenceEntry(String text) {
    final trimmed = text.trim();
    if (trimmed.length >= 38) return true;
    final words = trimmed.split(RegExp(r'\s+'));
    return words.length >= 4;
  }

  static ThemeData dark() {
    final scheme = ColorScheme.dark(
      primary: _primaryDark,
      onPrimary: const Color(0xFF0B0D13),
      primaryContainer: const Color(0xFF282B54),
      onPrimaryContainer: const Color(0xFFE0E7FF),
      secondary: _secondaryDark,
      onSecondary: const Color(0xFF032A1E),
      secondaryContainer: const Color(0xFF064E3B),
      onSecondaryContainer: const Color(0xFFD1FAE5),
      tertiary: _tertiaryDark,
      onTertiary: const Color(0xFF3B1D02),
      surface: _surfaceDark,
      onSurface: const Color(0xFFF4F4F8),
      surfaceContainerLowest: const Color(0xFF07090D),
      surfaceContainerLow: const Color(0xFF0F131C),
      surfaceContainer: _surfaceContainerDark,
      surfaceContainerHigh: _surfaceContainerHighDark,
      surfaceContainerHighest: const Color(0xFF272E42),
      onSurfaceVariant: const Color(0xFF9CA3AF),
      outline: const Color(0xFF283044),
      outlineVariant: const Color(0xFF1A2030),
      error: const Color(0xFFF87171),
      onError: const Color(0xFF450A0A),
    );

    return _buildTheme(scheme);
  }

  static ThemeData light() {
    final scheme = ColorScheme.light(
      primary: _primaryLight,
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFE0E7FF),
      onPrimaryContainer: const Color(0xFF1E1B4B),
      secondary: _secondaryLight,
      onSecondary: Colors.white,
      secondaryContainer: const Color(0xFFD1FAE5),
      onSecondaryContainer: const Color(0xFF064E3B),
      tertiary: _tertiaryLight,
      onTertiary: Colors.white,
      surface: _surfaceLight,
      onSurface: const Color(0xFF18181B),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: const Color(0xFFF3F0EA),
      surfaceContainer: _surfaceContainerLight,
      surfaceContainerHigh: const Color(0xFFEAE5DC),
      surfaceContainerHighest: const Color(0xFFDDD6CA),
      onSurfaceVariant: const Color(0xFF52525B),
      outline: const Color(0xFFD6D0C4),
      outlineVariant: const Color(0xFFE7E2D8),
      error: const Color(0xFFDC2626),
      onError: Colors.white,
    );

    return _buildTheme(scheme);
  }

  static ThemeData _buildTheme(ColorScheme scheme) {
    final isDark = scheme.brightness == Brightness.dark;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 21,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
        ),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainer,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.07)
                : scheme.outlineVariant,
            width: 1,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outline.withValues(alpha: 0.65)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.8),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 15,
            letterSpacing: -0.2,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        indicatorColor: scheme.primaryContainer,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        indicatorColor: scheme.primaryContainer,
      ),
    );
  }
}
