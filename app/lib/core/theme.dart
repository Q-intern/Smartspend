import 'package:flutter/material.dart';

/// Bảng màu SmartSpend kiểu "bento": nền xám ấm, các thẻ trắng bo tròn lớn ghép thành lưới,
/// một màu nhấn xanh dương; có chế độ tối.
class AppColors {
  static const accent = Color(0xFF2E5BFF);
  static const accentDark = Color(0xFF7C9BFF);
  static const ink = Color(0xFF1E1D1A);
  static const highlight = Color(0xFFFFD84D);
  static const income = Color(0xFF1E8A5A);
  static const incomeDark = Color(0xFF5BCB92);
  static const expense = Color(0xFFC2463B);
  static const expenseDark = Color(0xFFEE7A6E);
  static const warn = Color(0xFFB7790C);
  static const warnDark = Color(0xFFE3AE48);
  /// Nền nhạt của các ô thu / chi trên màn chính.
  static const incomeTile = Color(0xFFD8F3E3);
  static const expenseTile = Color(0xFFFFE2DB);
}

extension ThemeX on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  Color get incomeColor => isDark ? AppColors.incomeDark : AppColors.income;
  Color get expenseColor => isDark ? AppColors.expenseDark : AppColors.expense;
  Color get warnColor => isDark ? AppColors.warnDark : AppColors.warn;
  Color get muted => Theme.of(this).colorScheme.onSurfaceVariant;
  ColorScheme get cs => Theme.of(this).colorScheme;
  /// Nền ô thu / chi (chế độ tối: cùng màu nhưng rất nhạt trên nền tối).
  Color get incomeTile => isDark ? AppColors.incomeDark.withValues(alpha: 0.14) : AppColors.incomeTile;
  Color get expenseTile => isDark ? AppColors.expenseDark.withValues(alpha: 0.14) : AppColors.expenseTile;
}

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.accent,
    brightness: b,
    primary: dark ? AppColors.accentDark : AppColors.accent,
    onPrimary: dark ? const Color(0xFF0B1240) : Colors.white,
    surface: dark ? const Color(0xFF1C1C1F) : Colors.white,
    error: dark ? AppColors.expenseDark : AppColors.expense,
  );
  var text = ThemeData(brightness: b).textTheme.apply(fontFamily: 'BeVietnamPro');
  TextStyle? display(TextStyle? s) => s?.copyWith(fontFamily: 'Lexend', fontWeight: FontWeight.w600, letterSpacing: -0.3);
  text = text.copyWith(
    headlineLarge: display(text.headlineLarge),
    headlineMedium: display(text.headlineMedium),
    headlineSmall: display(text.headlineSmall),
    titleLarge: display(text.titleLarge),
    titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
  );
  // Nền xám ấm (sáng) / gần đen (tối); thẻ không viền, chỉ tách nền bằng màu.
  final bg = dark ? const Color(0xFF111113) : const Color(0xFFF3F2EE);
  final line = dark ? const Color(0xFF2C2C31) : const Color(0xFFE6E3DA);
  final r12 = BorderRadius.circular(12);
  final r14 = BorderRadius.circular(14);
  final r20 = BorderRadius.circular(20);
  const label = TextStyle(fontFamily: 'BeVietnamPro', fontWeight: FontWeight.w600);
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
      shape: RoundedRectangleBorder(borderRadius: r20, side: dark ? BorderSide(color: line) : BorderSide.none),
    ),
    dividerTheme: DividerThemeData(color: line, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surface,
      border: OutlineInputBorder(borderRadius: r14, borderSide: BorderSide(color: line)),
      enabledBorder: OutlineInputBorder(borderRadius: r14, borderSide: BorderSide(color: line)),
      focusedBorder: OutlineInputBorder(borderRadius: r14, borderSide: BorderSide(color: scheme.primary, width: 2)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(48, 50), textStyle: label, shape: RoundedRectangleBorder(borderRadius: r14)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 50),
          foregroundColor: scheme.onSurface,
          side: BorderSide(color: line),
          textStyle: label,
          shape: RoundedRectangleBorder(borderRadius: r14)),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: line)),
      backgroundColor: scheme.surface,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: r12)),
    ),
    dialogTheme: DialogThemeData(shape: RoundedRectangleBorder(borderRadius: r20)),
    bottomSheetTheme: const BottomSheetThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24)))),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: RoundedRectangleBorder(borderRadius: r12)),
  );
}
