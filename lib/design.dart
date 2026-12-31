import 'package:flutter/material.dart';

/// Shared surfaces match the drill and the range grid. A single accent
/// marks the selected control or the next step, never a suggested action.
ThemeData trainerTheme() {
  const ink = Color(0xff101820);
  const mint = Color(0xff63e6be);
  const panel = Color(0xff192630);
  const raised = Color(0xff22303c);
  const line = Color(0xff354653);
  const selected = Color(0xff20473f);
  final colors = ColorScheme.fromSeed(
    brightness: Brightness.dark,
    seedColor: mint,
    primary: mint,
    onPrimary: ink,
    surface: ink,
    surfaceContainerLowest: ink,
    surfaceContainerLow: panel,
    surfaceContainer: panel,
    surfaceContainerHigh: raised,
    surfaceContainerHighest: line,
    onSurface: const Color(0xfff1f5f9),
    onSurfaceVariant: const Color(0xffb5c3ce),
    outline: const Color(0xff748696),
    outlineVariant: line,
    secondaryContainer: selected,
    onSecondaryContainer: mint,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: colors);
  return base.copyWith(
    textTheme: base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
      ),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      height: 72,
      backgroundColor: panel,
      indicatorColor: selected,
      elevation: 0,
    ),
    chipTheme: base.chipTheme.copyWith(
      selectedColor: selected,
      checkmarkColor: mint,
      side: const BorderSide(color: line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    cardTheme: CardThemeData(
      color: panel,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 52),
        textStyle: base.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
  );
}
