// DEPRECATED compat shim (holo redesign, Phase 1). The real palette is the
// generated `HoloPalette` in holo_tokens.dart; new code reads `context.holo`
// (holo_theme_ext.dart). This file only keeps old call sites compiling until
// their screens are rebuilt; it is deleted in Phase 4.

import 'dart:ui';

import 'holo_tokens.dart';

export 'holo_tokens.dart' show HoloThemeId, HoloPalette;

/// The old theme enum is now the 7-theme [HoloThemeId]. Saved names are the
/// same strings (`darkGlass`, `light`, `pastel`, `midnight` + 3 new ones).
typedef AppThemeMode = HoloThemeId;

/// The old palette type is now [HoloPalette].
typedef AppColorPalette = HoloPalette;

/// Old field names on [HoloPalette], mapped by meaning (not by name):
/// `textSecondary` = tier-2 `textMuted`, `primary` = `accent` (a FILL; use
/// `accentText` for text and icons). `textMuted` is NOT remapped here: on a
/// [HoloPalette] it is already tier 2; [AppColors.textMuted] maps to tier 3.
extension AppColorPaletteCompat on HoloPalette {
  Color get surfaceElevated => raised;
  Color get primary => accent;
  Color get primaryMuted => accentSoft;
  Color get secondary => gradientAi[1];
  Color get secondaryMuted => highlights[1];
  Color get textPrimary => text;
  Color get textSecondary => textMuted;
  Color get border => line;
  Color get borderSubtle => line;
  Color get error => danger;
  Color get info => accentText;
  List<Color> get speakerColors => speakers;
}
