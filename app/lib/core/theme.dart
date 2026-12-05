import 'package:flutter/material.dart';

/// Bảng màu SmartSpend: phong cách neo-brutalism nhẹ (nền kem, viền đậm, góc vuông, màu nhấn xanh tím); có chế độ tối.
class AppColors {
  static const accent = Color(0xFF4338CA);
  static const accentDark = Color(0xFFA5B4FC);
  static const ink = Color(0xFF1B1B1F);
  static const highlight = Color(0xFFFFD84D);
  static const income = Color(0xFF1E8A5A);
  static const incomeDark = Color(0xFF5BCB92);
  static const expense = Color(0xFFC2463B);
  static const expenseDark = Color(0xFFEE7A6E);
  static const warn = Color(0xFFB7790C);
  static const warnDark = Color(0xFFE3AE48);
}

extension ThemeX on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  Color get incomeColor => isDark ? AppColors.incomeDark : AppColors.income;
  Color get expenseColor => isDark ? AppColors.expenseDark : AppColors.expense;
  Color get warnColor => isDark ? AppColors.warnDark : AppColors.warn;
  Color get muted => Theme.of(this).colorScheme.onSurfaceVariant;
  ColorScheme get cs => Theme.of(this).colorScheme;
}

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.accent,
    brightness: b,
    primary: dark ? AppColors.accentDark : AppColors.accent,
    onPrimary: dark ? AppColors.ink : Colors.white,
    secondary: AppColors.highlight,
    onSecondary: AppColors.ink,
    surface: dark ? const Color(0xFF1E1E24) : const Color(0xFFFFFDF7),
    error: dark ? AppColors.expenseDark : AppColors.expense,
  );
  var text = ThemeData(brightness: b).textTheme.apply(fontFamily: 'BeVietnamPro');
  TextStyle? display(TextStyle? s) => s?.copyWith(fontFamily: 'Lexend', fontWeight: FontWeight.w700, letterSpacing: -0.3);
  text = text.copyWith(
    headlineLarge: display(text.headlineLarge),
    headlineMedium: display(text.headlineMedium),
    headlineSmall: display(text.headlineSmall),
    titleLarge: display(text.titleLarge),
    titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
  );
  // Nền kem ấm (sáng) / than chì (tối); viền đậm màu mực thay cho viền xám mảnh.
  final bg = dark ? const Color(0xFF131317) : const Color(0xFFF6F1E7);
  final line = dark ? const Color(0xFF55556A) : AppColors.ink;
  final border = BorderSide(color: line, width: 1.6);
  final r8 = BorderRadius.circular(8);
  final r10 = BorderRadius.circular(10);
  return ThemeData(
    useMaterial3: true,
    fontFamily: 'BeVietnamPro',
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    textTheme: text,
    appBarTheme: AppBarTheme(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: text.titleLarge?.copyWith(color: scheme.onSurface)),
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: r10, side: border),
    ),
    dividerTheme: DividerThemeData(color: dark ? line : const Color(0x331B1B1F), space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surface,
      border: OutlineInputBorder(borderRadius: r8, borderSide: border),
      enabledBorder: OutlineInputBorder(borderRadius: r8, borderSide: border),
      focusedBorder: OutlineInputBorder(borderRadius: r8, borderSide: BorderSide(color: scheme.primary, width: 2.4)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
          minimumSize: const Size(48, 50),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: r8, side: border)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 50),
          foregroundColor: scheme.onSurface,
          side: border,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: r8)),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: AppColors.highlight,
      foregroundColor: AppColors.ink,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: r10, side: BorderSide(color: AppColors.ink, width: 2)),
    ),
    chipTheme: ChipThemeData(shape: RoundedRectangleBorder(borderRadius: r8, side: border)),
    dialogTheme: DialogThemeData(shape: RoundedRectangleBorder(borderRadius: r10, side: border)),
    snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating, shape: RoundedRectangleBorder(borderRadius: r8)),
  );
}
