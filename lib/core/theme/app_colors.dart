import 'dart:ui';

import 'holo_tokens.dart';

/// DEPRECATED static facade over the active [HoloPalette] (holo redesign
/// compat shim). New code reads `context.holo`. It only refreshes because
/// `MaterialApp` is keyed by the theme id (lib/app.dart); both go in Phase 4.
///
/// The mapping is by meaning, not by name:
/// - `textMuted` → `textSubtle` (tier 3); `textSecondary` → `textMuted` (tier 2)
/// - `primary` → `accent`, a FILL colour. For text, icons and thin graphics
///   use [accentText] (the pastel accents are too light for text).
/// - `glassFill` → solid `surface` (cards are solid in the redesign).
class AppColors {
  AppColors._();

  static HoloPalette _palette = HoloPalette.pastel;

  static void setPalette(HoloPalette palette) {
    _palette = palette;
  }

  /// The active generated palette.
  static HoloPalette get palette => _palette;

  static Color get background => _palette.background;
  static Color get surface => _palette.surface;
  static Color get surfaceElevated => _palette.raised;

  static Color get primary => _palette.accent;
  static Color get primaryMuted => _palette.accentSoft;
  static Color get accentText => _palette.accentText;
  static Color get secondary => _palette.gradientAi[1];
  static Color get secondaryMuted => _palette.highlights[1];

  static Color get textPrimary => _palette.text;
  static Color get textSecondary => _palette.textMuted;
  static Color get textMuted => _palette.textSubtle;

  static Color get border => _palette.line;
  static Color get borderSubtle => _palette.line;
  static Color get glassFill => _palette.surface;

  static Color get error => _palette.danger;
  static Color get success => _palette.success;
  static Color get warning => _palette.warning;
  static Color get info => _palette.accentText;

  static List<Color> get speakerColors => _palette.speakers;
}
