import 'package:flutter/material.dart';

/// Government-service look: deep navy, saffron actions, India-green success, quiet grey page.
class Gov {
  static const navy = Color(0xFF13286B);
  static const navyDark = Color(0xFF0A1847);
  static const navySoft = Color(0xFFE8ECF7);
  static const saffron = Color(0xFFF26A1B);
  static const saffronSoft = Color(0xFFFFF1E8);
  static const green = Color(0xFF12803A);
  static const greenSoft = Color(0xFFE6F4EA);
  static const page = Color(0xFFF2F4F9);
  static const line = Color(0xFFE1E5EF);
  static const ink = Color(0xFF1B2333);
  static const muted = Color(0xFF5F6B82);
  static const red = Color(0xFFC62828);

  static ThemeData theme(Brightness b) {
    final dark = b == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: navy,
      brightness: b,
      primary: dark ? const Color(0xFFB8C6FF) : navy,
      onPrimary: dark ? navyDark : Colors.white,
      secondary: saffron,
      onSecondary: Colors.white,
      tertiary: green,
      surface: dark ? const Color(0xFF151A26) : Colors.white,
      error: red,
    );
    final radius = BorderRadius.circular(12);
    // Start from the platform typography so every style keeps the platform font family.
    final base = ThemeData(useMaterial3: true, colorScheme: scheme).textTheme;
    final label = base.labelLarge!;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: dark ? const Color(0xFF0E121B) : page,
      appBarTheme: AppBarTheme(
        backgroundColor: navy,
        foregroundColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: base.titleLarge!.copyWith(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white, letterSpacing: 0.2),
      ),
      cardTheme: CardTheme(
        color: dark ? const Color(0xFF151A26) : Colors.white,
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: dark ? const Color(0xFF283044) : line)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? const Color(0xFF1B2130) : const Color(0xFFF8F9FC),
        border: OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: line)),
        enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: dark ? const Color(0xFF2C3549) : const Color(0xFFD5DAE6))),
        focusedBorder: OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: navy, width: 1.8)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: saffron,
          foregroundColor: Colors.white,
          minimumSize: const Size(64, 50),
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: label.copyWith(fontWeight: FontWeight.w700, fontSize: 15.5, letterSpacing: 0.2),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: dark ? const Color(0xFFB8C6FF) : navy,
          minimumSize: const Size(64, 50),
          side: BorderSide(color: dark ? const Color(0xFF3A4766) : navy, width: 1.3),
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: label.copyWith(fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: dark ? const Color(0xFFB8C6FF) : navy, textStyle: label.copyWith(fontWeight: FontWeight.w600))),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(backgroundColor: saffron, foregroundColor: Colors.white),
      chipTheme: ChipThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)), side: const BorderSide(color: line)),
      dividerTheme: const DividerThemeData(color: line, space: 24),
      snackBarTheme: const SnackBarThemeData(backgroundColor: navyDark),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? navy : null),
          foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : null),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: saffron),
      checkboxTheme: CheckboxThemeData(fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? green : null)),
    );
  }
}
