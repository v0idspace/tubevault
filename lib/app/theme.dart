import 'package:material_ui/material_ui.dart';

class TubeVaultTheme {
  TubeVaultTheme._();

  static const Color seed = Color(0xFFFF5A36);
  static const Color surfaceDark = Color(0xFF0E1117);
  static const Color cardDark = Color(0xFF161B24);
  static const Color borderDark = Color(0xFF252D3D);
  static const Color okGreen = Color(0xFF2EC486);
  static const Color warnAmber = Color(0xFFF5A623);
  static const Color downRed = Color(0xFFFF4D5A);

  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.dark,
      surface: surfaceDark,
    ).copyWith(
      surfaceContainerLow: cardDark,
      surfaceContainer: const Color(0xFF1B2230),
      surfaceContainerHigh: const Color(0xFF222A3A),
      outlineVariant: borderDark,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: surfaceDark,
      appBarTheme: const AppBarTheme(
        backgroundColor: surfaceDark,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        color: cardDark,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: borderDark),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF12161F),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderDark),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderDark),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: seed, width: 1.5),
        ),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: Color(0xFF12161F),
        surfaceTintColor: Colors.transparent,
        indicatorColor: Color(0x33FF5A36),
      ),
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: Color(0xFF12161F),
        indicatorColor: Color(0x33FF5A36),
      ),
    );
  }

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.light,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLowest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
    );
  }

  static Color statusWarnColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? warnAmber : const Color(0xFF9A5B00);

  static Color statusOkColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? okGreen : const Color(0xFF147A50);
}
