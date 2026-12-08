import 'package:flutter/material.dart';
import 'app_colors.dart';

/// A distinct care-focused visual system, applied only to guardian sessions.
class GuardianTheme {
  static ThemeData get light => _build(false);
  static ThemeData get dark => _build(true);

  static ThemeData _build(bool dark) {
    final ink = dark ? const Color(0xFFE5F3F1) : const Color(0xFF183B40);
    final muted = dark ? const Color(0xFFA6BFBE) : const Color(0xFF627A7C);
    final bg = dark ? const Color(0xFF101F24) : const Color(0xFFF3F7F6);
    final surface = dark ? const Color(0xFF1B2C32) : Colors.white;
    final soft = dark ? const Color(0xFF223E3C) : const Color(0xFFE0F1EB);
    final accent = dark ? const Color(0xFF77D9CB) : const Color(0xFF087E78);
    final border = dark ? const Color(0xFF30464B) : const Color(0xFFDFEBE7);
    final colors = AppColors(
      background: bg,
      elevatedSurface: soft,
      cardSurface: surface,
      border: border,
      textPrimary: ink,
      textSecondary: muted,
      success: accent,
      warning: dark ? const Color(0xFFF2C879) : const Color(0xFF936019),
      danger: dark ? const Color(0xFFFFB2A7) : const Color(0xFFA64035),
      info: accent,
    );
    final scheme =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: dark ? Brightness.dark : Brightness.light,
        ).copyWith(
          primary: accent,
          onPrimary: bg,
          surface: surface,
          onSurface: ink,
          secondary: accent,
          surfaceContainerHighest: soft,
          outline: border,
        );
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );
    return base.copyWith(
      scaffoldBackgroundColor: bg,
      extensions: [colors],
      textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: ink,
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
          fontSize: 19,
          fontWeight: FontWeight.w700,
          color: ink,
        ),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        contentPadding: const EdgeInsets.all(17),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: border),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: bg,
          elevation: 0,
          minimumSize: const Size(48, 52),
          shape: shape,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 52),
          shape: shape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 50),
          shape: shape,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: soft,
        elevation: 0,
        height: 76,
      ),
      dividerTheme: DividerThemeData(color: border),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
    );
  }
}
