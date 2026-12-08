import 'package:flutter/material.dart';

/// Semantic colour tokens, resolved per theme.
///
/// Why this exists: the guardian screens each declared their own palette as
/// local constants — `_bg`, `_cardBg`, `_green`, `_amber`, `_red`,
/// `_textSec` — copied from the elder side's dark theme. The comments in
/// those files even said `// Elder primary cyan`. Two consequences:
///
///  1. The palette was duplicated across files, so "make the UI consistent"
///     meant editing the same hex value in several places.
///  2. Hardcoded constants cannot follow a theme. `themeMode` defaults to
///     `ThemeMode.system`, so on a phone set to light mode the elder screens
///     switched to the light theme while every guardian screen stayed dark.
///
/// Tokens are named for their meaning, not their colour, so a screen asks
/// for `danger` rather than `red` and both themes stay coherent.
///
/// Usage:
/// ```dart
/// final c = context.colors;
/// Text('Overdue', style: TextStyle(color: c.danger));
/// ```
@immutable
class AppColors extends ThemeExtension<AppColors> {
  /// Page background. Prefer `Theme.of(context).scaffoldBackgroundColor`
  /// where a Scaffold already provides it; this is for painted surfaces that
  /// need to match it.
  final Color background;

  /// Raised surface behind grouped content — headers, sheets, tab bars.
  final Color elevatedSurface;

  /// Card interior. Matches `cardTheme.color`.
  final Color cardSurface;

  /// Hairline divider / card border.
  final Color border;

  /// Body text. Matches `colorScheme.onSurface`.
  final Color textPrimary;

  /// Labels, captions, metadata.
  final Color textSecondary;

  /// Positive state: healthy, done, safe, on track.
  final Color success;

  /// Needs attention but not urgent: due soon, medium risk.
  final Color warning;

  /// Urgent or destructive: SOS, fraud, overdue, delete.
  final Color danger;

  /// Informational accent, distinct from the brand primary.
  final Color info;

  const AppColors({
    required this.background,
    required this.elevatedSurface,
    required this.cardSurface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.success,
    required this.warning,
    required this.danger,
    required this.info,
  });

  /// Dark palette — the values the guardian and elder screens already used,
  /// kept identical so the dark appearance does not change.
  static const dark = AppColors(
    background: Color(0xFF12122A),
    elevatedSurface: Color(0xFF1A1A2E),
    cardSurface: Color(0xFF222244),
    border: Color(0x1FFFFFFF),
    textPrimary: Colors.white,
    textSecondary: Color(0xFFB0B3C1),
    success: Color(0xFF00E676),
    warning: Color(0xFFFFB74D),
    danger: Color(0xFFFF5252),
    info: Color(0xFF7C4DFF),
  );

  /// Light palette. The dark accents are too bright to read on the light
  /// background, so each has a darker counterpart that keeps roughly the
  /// same hue while meeting contrast on white.
  static const light = AppColors(
    background: Color(0xFFF0FAF4),
    elevatedSurface: Color(0xFFE1F5E8),
    cardSurface: Colors.white,
    border: Color(0xFFC8E6D3),
    textPrimary: Color(0xFF11291A),
    textSecondary: Color(0xFF4A5A50),
    success: Color(0xFF0F7A3D),
    warning: Color(0xFFB26A00),
    danger: Color(0xFFC62828),
    info: Color(0xFF5E35B1),
  );

  @override
  AppColors copyWith({
    Color? background,
    Color? elevatedSurface,
    Color? cardSurface,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? success,
    Color? warning,
    Color? danger,
    Color? info,
  }) {
    return AppColors(
      background: background ?? this.background,
      elevatedSurface: elevatedSurface ?? this.elevatedSurface,
      cardSurface: cardSurface ?? this.cardSurface,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      info: info ?? this.info,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      background: Color.lerp(background, other.background, t)!,
      elevatedSurface: Color.lerp(elevatedSurface, other.elevatedSurface, t)!,
      cardSurface: Color.lerp(cardSurface, other.cardSurface, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      info: Color.lerp(info, other.info, t)!,
    );
  }
}

extension AppColorsX on BuildContext {
  /// Semantic colours for the active theme.
  ///
  /// Falls back to the dark palette rather than throwing, so a widget built
  /// outside the app's MaterialApp (a test harness, a plain `showDialog` on a
  /// bare theme) still renders instead of crashing.
  AppColors get colors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.dark;

  /// Shorthand for the brand palette, so screens can take both from one import.
  ColorScheme get scheme => Theme.of(this).colorScheme;
}
