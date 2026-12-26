import 'package:flutter/material.dart';

class SuzuColors {
  const SuzuColors._();

  static const Color bg = Color(0xFF0F1420);
  static const Color surface = Color(0xFF182032);
  static const Color surfaceHigh = Color(0xFF202B42);
  static const Color border = Color(0xFF293652);
  static const Color textPrimary = Color(0xFFF1F5F9);
  static const Color textSecondary = Color(0xFF94A3B8);

  static const Color frost = Color(0xFF7DD3FC);
  static const Color moonGold = Color(0xFFFDE68A);
  static const Color critical = Color(0xFFFB7185);
  static const Color soon = Color(0xFFFBBF24);
  static const Color ok = Color(0xFF4ADE80);

  static Color parseHex(String hex, {Color fallback = frost}) {
    final cleaned = hex.replaceFirst('#', '').trim();
    if (cleaned.length == 6) {
      final parsed = int.tryParse('FF$cleaned', radix: 16);
      if (parsed != null) return Color(parsed);
    } else if (cleaned.length == 8) {
      final parsed = int.tryParse(cleaned, radix: 16);
      if (parsed != null) return Color(parsed);
    }
    return fallback;
  }
}

ThemeData buildSuzuTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: SuzuColors.frost,
    brightness: Brightness.dark,
    surface: SuzuColors.surface,
    primary: SuzuColors.frost,
    secondary: SuzuColors.moonGold,
    error: SuzuColors.critical,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: SuzuColors.bg,
    cardTheme: CardThemeData(
      color: SuzuColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: SuzuColors.border, width: 1),
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: SuzuColors.bg,
      foregroundColor: SuzuColors.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: SuzuColors.moonGold,
      foregroundColor: SuzuColors.bg,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: SuzuColors.surfaceHigh,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: SuzuColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: SuzuColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: SuzuColors.frost, width: 1.5),
      ),
      labelStyle: const TextStyle(color: SuzuColors.textSecondary),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: SuzuColors.surfaceHigh,
      contentTextStyle: const TextStyle(color: SuzuColors.textPrimary),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: SuzuColors.border),
      ),
    ),
  );
}
