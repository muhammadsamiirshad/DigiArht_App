import 'package:flutter/material.dart';

/// Design tokens from the Stitch export (design.md, "DG Arht Mobile Application Design Guide"):
/// dark and light themes, Inter, 16 px cards, 12 px buttons and inputs, 24 px sheets, 48 px touch targets.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.bg,
    required this.surface,
    required this.elevated,
    required this.primary,
    required this.primaryMuted,
    required this.success,
    required this.warning,
    required this.danger,
    required this.text,
    required this.textSecondary,
    required this.textMuted,
    required this.border,
    required this.demo,
  });

  final Color bg, surface, elevated, primary, primaryMuted, success, warning, danger;
  final Color text, textSecondary, textMuted, border, demo;

  static const dark = AppColors(
    bg: Color(0xFF0F1115),
    surface: Color(0xFF1A1D23),
    elevated: Color(0xFF242830),
    primary: Color(0xFF3B82F6),
    primaryMuted: Color(0xFF1E3A8A),
    success: Color(0xFF22C55E),
    warning: Color(0xFFF59E0B),
    danger: Color(0xFFEF4444),
    text: Color(0xFFF1F5F9),
    textSecondary: Color(0xFF94A3B8),
    textMuted: Color(0xFF64748B),
    border: Color(0xFF2D3340),
    demo: Color(0xFFA78BFA),
  );

  static const light = AppColors(
    bg: Color(0xFFF8F9FA),
    surface: Color(0xFFFFFFFF),
    elevated: Color(0xFFF1F5F9),
    primary: Color(0xFF2563EB),
    primaryMuted: Color(0xFFDBEAFE),
    success: Color(0xFF16A34A),
    warning: Color(0xFFD97706),
    danger: Color(0xFFDC2626),
    text: Color(0xFF0F172A),
    textSecondary: Color(0xFF64748B),
    textMuted: Color(0xFF94A3B8),
    border: Color(0xFFE2E8F0),
    demo: Color(0xFF7C3AED),
  );

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      elevated: l(elevated, other.elevated),
      primary: l(primary, other.primary),
      primaryMuted: l(primaryMuted, other.primaryMuted),
      success: l(success, other.success),
      warning: l(warning, other.warning),
      danger: l(danger, other.danger),
      text: l(text, other.text),
      textSecondary: l(textSecondary, other.textSecondary),
      textMuted: l(textMuted, other.textMuted),
      border: l(border, other.border),
      demo: l(demo, other.demo),
    );
  }
}

extension AppColorsContext on BuildContext {
  AppColors get c => Theme.of(this).extension<AppColors>() ?? AppColors.dark;
}

class AppRadius {
  static const card = 16.0, button = 12.0, input = 12.0, sheet = 24.0, chip = 8.0;
}

class AppTheme {
  /// [urdu]: Noto Nastaliq Urdu for Urdu text (Latin letters and digits fall back to Inter).
  static ThemeData dark({bool urdu = false}) => _build(AppColors.dark, Brightness.dark, urdu);
  static ThemeData light({bool urdu = false}) => _build(AppColors.light, Brightness.light, urdu);

  static const urduFont = 'NotoNastaliqUrdu';

  static ThemeData _build(AppColors c, Brightness b, bool urdu) {
    final ff = urdu ? urduFont : 'Inter';
    final List<String>? fb = urdu ? const ['Inter'] : null;
    // Nastaliq is a tall script: its own line height is 2.5 em; 1.9 keeps lines readable without wasting space
    final double? lh = urdu ? 1.9 : null;
    final scheme = ColorScheme(
      brightness: b,
      primary: c.primary,
      onPrimary: Colors.white,
      primaryContainer: c.primaryMuted,
      onPrimaryContainer: b == Brightness.dark ? Colors.white : const Color(0xFF1E3A8A),
      secondary: c.success,
      onSecondary: Colors.white,
      tertiary: c.warning,
      onTertiary: Colors.black,
      error: c.danger,
      onError: Colors.white,
      surface: c.surface,
      onSurface: c.text,
      onSurfaceVariant: c.textSecondary,
      surfaceContainerHighest: c.elevated,
      surfaceContainerHigh: c.elevated,
      surfaceContainer: c.surface,
      surfaceContainerLow: c.surface,
      surfaceContainerLowest: c.bg,
      outline: c.border,
      outlineVariant: c.border,
    );
    final base = ThemeData(useMaterial3: true, brightness: b, colorScheme: scheme, fontFamily: ff,
        fontFamilyFallback: fb);
    final tt = base.textTheme.apply(bodyColor: c.text, displayColor: c.text, fontFamily: ff, fontFamilyFallback: fb);
    final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.button));
    final buttonText = TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFamily: ff, fontFamilyFallback: fb, height: lh);
    OutlineInputBorder border(Color col, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.input), borderSide: BorderSide(color: col, width: w));

    return base.copyWith(
      extensions: [c],
      scaffoldBackgroundColor: c.bg,
      canvasColor: c.bg,
      dividerColor: c.border,
      textTheme: _lineHeight(lh, tt.copyWith(
        displaySmall: tt.displaySmall?.copyWith(fontSize: 30, fontWeight: FontWeight.w700),
        headlineMedium: tt.headlineMedium?.copyWith(fontSize: 28, fontWeight: FontWeight.w700),
        headlineSmall: tt.headlineSmall?.copyWith(fontSize: 24, fontWeight: FontWeight.w700),
        titleLarge: tt.titleLarge?.copyWith(fontSize: 21, fontWeight: FontWeight.w600),
        titleMedium: tt.titleMedium?.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
        bodyLarge: tt.bodyLarge?.copyWith(fontSize: 16),
        bodyMedium: tt.bodyMedium?.copyWith(fontSize: 15),
        bodySmall: tt.bodySmall?.copyWith(fontSize: 13, color: c.textSecondary),
        labelLarge: tt.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
      )),
      appBarTheme: AppBarTheme(
        backgroundColor: c.bg,
        foregroundColor: c.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(fontFamily: ff, fontFamilyFallback: fb, fontSize: 20, fontWeight: FontWeight.w600, color: c.text),
      ),
      cardTheme: CardThemeData(
        color: c.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 6),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.card), side: BorderSide(color: c.border)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          backgroundColor: c.primary,
          foregroundColor: Colors.white,
          disabledBackgroundColor: c.elevated,
          disabledForegroundColor: c.textMuted,
          shape: buttonShape,
          textStyle: buttonText,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: buttonShape, textStyle: buttonText),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          foregroundColor: c.text,
          side: BorderSide(color: c.border),
          shape: buttonShape,
          textStyle: buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
            foregroundColor: c.primary, minimumSize: const Size(48, 48), textStyle: buttonText.copyWith(fontSize: 15)),
      ),
      iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(minimumSize: const Size(48, 48))),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        border: border(c.border),
        enabledBorder: border(c.border),
        focusedBorder: border(c.primary, 2),
        errorBorder: border(c.danger),
        focusedErrorBorder: border(c.danger, 2),
        labelStyle: TextStyle(color: c.textSecondary),
        hintStyle: TextStyle(color: c.textMuted),
        prefixIconColor: c.textSecondary,
        suffixIconColor: c.textSecondary,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.surface,
        selectedColor: c.primaryMuted,
        side: BorderSide(color: c.border),
        labelStyle: TextStyle(color: c.text, fontFamily: ff, fontFamilyFallback: fb, fontSize: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        checkmarkColor: b == Brightness.dark ? Colors.white : c.primary,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: c.border,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.card)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: c.primaryMuted,
        height: urdu ? 84 : 68,
        labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontFamily: ff, fontFamilyFallback: fb,
            fontSize: 12,
            fontWeight: s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500,
            color: s.contains(WidgetState.selected) ? c.primary : c.textSecondary)),
        iconTheme: WidgetStateProperty.resolveWith((s) =>
            IconThemeData(size: 24, color: s.contains(WidgetState.selected) ? c.primary : c.textSecondary)),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: c.primary,
        unselectedLabelColor: c.textSecondary,
        indicatorColor: c.primary,
        dividerColor: c.border,
        labelStyle: TextStyle(fontFamily: ff, fontFamilyFallback: fb, fontWeight: FontWeight.w600, fontSize: 15),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: c.elevated,
        contentTextStyle: TextStyle(color: c.text, fontFamily: ff, fontFamilyFallback: fb),
        actionTextColor: c.primary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.button)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : c.textMuted),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.primary : c.elevated),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      listTileTheme: ListTileThemeData(iconColor: c.textSecondary, textColor: c.text, minVerticalPadding: 12),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: c.primary, linearTrackColor: c.elevated),
      sliderTheme: SliderThemeData(activeTrackColor: c.primary, inactiveTrackColor: c.elevated, thumbColor: c.primary),
      dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
    );
  }

  static TextTheme _lineHeight(double? h, TextTheme t) {
    if (h == null) return t;
    final s = TextStyle(height: h);
    return t.merge(TextTheme(
      displayLarge: s, displayMedium: s, displaySmall: s, headlineLarge: s, headlineMedium: s, headlineSmall: s,
      titleLarge: s, titleMedium: s, titleSmall: s, bodyLarge: s, bodyMedium: s, bodySmall: s,
      labelLarge: s, labelMedium: s, labelSmall: s,
    ));
  }

  // Grades are always shown as a word AND a colour, never colour alone (Section 4.7).
  static const gradeA = Color(0xFF22C55E);
  static const gradeB = Color(0xFFF59E0B);
  static const gradeC = Color(0xFFEF4444);

  static Color gradeColor(String? g) =>
      switch (g) { 'good' => gradeA, 'medium' => gradeB, 'moldy' => gradeC, _ => const Color(0xFF64748B) };

  /// Letter used by the price rules: Good = A, Medium = B, Moldy = C
  static String gradeLetter(String? g) => switch (g) { 'good' => 'A', 'medium' => 'B', 'moldy' => 'C', _ => '?' };
}
