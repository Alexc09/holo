// Colour tokens for every holo theme.
//
// Usage:
//   MaterialApp(theme: holoTheme(HoloThemeId.pastel), ...)
//   final p = Theme.of(context).extension<HoloPalette>()!;   // every holo token, e.g. p.accent, p.gradientAi
//
// Persisted theme ids are the enum names (light, pastel, pastelCandy, loom, darkGlass, midnight, opal); v1 stored
// darkGlass / light / pastel / midnight, so existing user preferences keep working.

import 'package:flutter/material.dart';

enum HoloThemeId {
  light,
  pastel,
  pastelCandy,
  loom, // Shown to users as "Iris" (renamed 2026-11-07); the id stays 'loom' because it is persisted.
  darkGlass,
  midnight,
  opal;

  HoloPalette get palette => HoloPalette.byId[this]!;
  String get label => palette.name;

  static HoloThemeId fromName(String? name, {HoloThemeId fallback = HoloThemeId.pastel}) =>
      HoloThemeId.values.firstWhere((e) => e.name == name, orElse: () => fallback);
}

/// One radial "ambient" glow layer of the screen background (a CSS-style radial gradient).
/// [widthFactor]/[heightFactor] are the ellipse size as a fraction of the screen, [alignment] its centre,
/// [strength] the colour's alpha at the centre and [fade] where (0–1 of the radius) it reaches transparent.
@immutable
class HoloGlow {
  const HoloGlow({
    required this.color,
    required this.strength,
    required this.widthFactor,
    required this.heightFactor,
    required this.alignment,
    required this.fade,
  });
  final Color color;
  final double strength;
  final double widthFactor;
  final double heightFactor;
  final Alignment alignment;
  final double fade;

  /// Paint inside a full-screen box (e.g. a DecoratedBox under the Scaffold body, behind the status bar too).
  RadialGradient toGradient(Size screen) {
    final r = 0.5 * (widthFactor * screen.width > heightFactor * screen.height ? widthFactor : heightFactor);
    return RadialGradient(
      center: alignment,
      radius: r * 2,
      colors: [
        color.withValues(alpha: strength),
        color.withValues(alpha: 0),
      ],
      stops: [0, fade],
      transform: _Squash(widthFactor * screen.width / (heightFactor * screen.height)),
    );
  }

  static HoloGlow lerp(HoloGlow a, HoloGlow b, double t) => HoloGlow(
    color: Color.lerp(a.color, b.color, t)!,
    strength: a.strength + (b.strength - a.strength) * t,
    widthFactor: a.widthFactor + (b.widthFactor - a.widthFactor) * t,
    heightFactor: a.heightFactor + (b.heightFactor - a.heightFactor) * t,
    alignment: Alignment.lerp(a.alignment, b.alignment, t)!,
    fade: a.fade + (b.fade - a.fade) * t,
  );
}

/// Scales a gradient horizontally around its centre so a circle becomes an ellipse.
class _Squash extends GradientTransform {
  const _Squash(this.ratio);
  final double ratio;
  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) {
    final c = bounds.center;
    return Matrix4.identity()
      ..translateByDouble(c.dx, c.dy, 0, 1)
      ..scaleByDouble(ratio.clamp(0.2, 5.0), 1, 1, 1)
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
  }
}

/// A colour scene of the bold onboarding intro (version B).
@immutable
class HoloScene {
  const HoloScene({
    required this.background,
    required this.text,
    required this.highlight,
    required this.keyWord,
    required this.dark,
  });
  final Color background;
  final Color text;
  final Color highlight;
  final Color keyWord;
  final bool dark;
}

/// Every holo colour token for one theme.
@immutable
class HoloPalette extends ThemeExtension<HoloPalette> {
  const HoloPalette({
    required this.id,
    required this.name,
    required this.description,
    required this.brightness,
    required this.background,
    required this.surface,
    required this.raised,
    required this.raisedHigh,
    required this.line,
    required this.lineStrong,
    required this.text,
    required this.textMuted,
    required this.textSubtle,
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.accentText,
    required this.record,
    required this.onRecord,
    required this.danger,
    required this.dangerStrong,
    required this.onDanger,
    required this.success,
    required this.warning,
    required this.pill,
    required this.onPill,
    required this.inverse,
    required this.onInverse,
    required this.highlight,
    required this.highlights,
    required this.onGradient,
    required this.gradientAccent,
    required this.gradientAi,
    required this.gradientRecordOrb,
    required this.gradientAmbient,
    required this.speakers,
    required this.swatches,
    required this.glassEdge,
    required this.shadowInk,
    this.glassLine,
  });

  final HoloThemeId id;
  final String name;
  final String description;
  final Brightness brightness;
  final Color background;
  final Color surface;
  final Color raised;
  final Color raisedHigh;
  final Color line;
  final Color lineStrong;
  final Color text;
  final Color textMuted;
  final Color textSubtle;
  final Color accent;
  final Color onAccent;
  final Color accentSoft;
  final Color accentText;
  final Color record;
  final Color onRecord;
  final Color danger;
  final Color dangerStrong;
  final Color onDanger;
  final Color success;
  final Color warning;
  final Color pill;
  final Color onPill;
  final Color inverse;
  final Color onInverse;
  final Color highlight;
  final List<Color> highlights;
  final Color onGradient;
  final List<Color> gradientAccent;
  final List<Color> gradientAi;
  final List<Color> gradientRecordOrb;
  final List<HoloGlow> gradientAmbient;
  final List<Color> speakers;
  final List<Color> swatches;
  final Color glassEdge;
  final Color shadowInk;
  final Color? glassLine;

  bool get isDark => brightness == Brightness.dark;

  static const light = HoloPalette(
    id: HoloThemeId.light,
    name: "Light",
    description: "Clean neutral, one confident blue",
    brightness: Brightness.light,
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFF4F5F7),
    raised: Color(0xFFECEEF1),
    raisedHigh: Color(0xFFE2E4E8),
    line: Color(0xFFE2E4E8),
    lineStrong: Color(0xFFC9CDD3),
    text: Color(0xFF1C1D21),
    textMuted: Color(0xFF43474E),
    textSubtle: Color(0xFF5F636B),
    accent: Color(0xFF1A5FD6),
    onAccent: Color(0xFFFFFFFF),
    accentSoft: Color(0xFFE7EEFB),
    accentText: Color(0xFF1A5FD6),
    record: Color(0xFFD93A3A),
    onRecord: Color(0xFFFFFFFF),
    danger: Color(0xFFC02B2B),
    dangerStrong: Color(0xFFC02B2B),
    onDanger: Color(0xFFFFFFFF),
    success: Color(0xFF1E7A3E),
    warning: Color(0xFF8A5A00),
    pill: Color(0xFF1C1D21),
    onPill: Color(0xFFFFFFFF),
    inverse: Color(0xFF2A2C31),
    onInverse: Color(0xFFF4F5F7),
    highlight: Color(0x241A5FD6),
    highlights: [Color(0xFFDCE8FF), Color(0xFFE9E4FF), Color(0xFFDDF3EA), Color(0xFFFFF0D1)],
    onGradient: Color(0xFFFFFFFF),
    gradientAccent: [Color(0xFF1A5FD6), Color(0xFF2456D8), Color(0xFF3A4FD6)],
    gradientAi: [Color(0xFF1A5FD6), Color(0xFF5B8DEF), Color(0xFF7A6BE8)],
    gradientRecordOrb: [Color(0xFF3B7BFF), Color(0xFF8FB8FF), Color(0xFFB9A8FF)],
    gradientAmbient: [
      HoloGlow(
        color: Color(0xFF1A5FD6),
        strength: 0.16,
        widthFactor: 1.1,
        heightFactor: 0.55,
        alignment: Alignment(1.00, -1.00),
        fade: 0.62,
      ),
      HoloGlow(
        color: Color(0xFF6EA8FF),
        strength: 0.14,
        widthFactor: 0.8,
        heightFactor: 0.45,
        alignment: Alignment(-1.00, -1.00),
        fade: 0.66,
      ),
    ],
    speakers: [
      Color(0xFF1A5FD6),
      Color(0xFFB3261E),
      Color(0xFF1E7A3E),
      Color(0xFF8C5E00),
      Color(0xFF7438D2),
      Color(0xFF00677F),
      Color(0xFFA24B00),
      Color(0xFFB0006F),
    ],
    swatches: [Color(0xFFFFFFFF), Color(0xFFF4F5F7), Color(0xFF1C1D21), Color(0xFF1A5FD6)],
    glassEdge: Color(0xC7FFFFFF),
    shadowInk: Color(0xFF1C1D21),
    glassLine: null,
  );

  static const pastel = HoloPalette(
    id: HoloThemeId.pastel,
    name: "Pastel Sky",
    description: "Sky blue with candy pink and mint",
    brightness: Brightness.light,
    background: Color(0xFFF5FAFE),
    surface: Color(0xFFE8F4FC),
    raised: Color(0xFFDCEEFA),
    raisedHigh: Color(0xFFCFE4F3),
    line: Color(0xFFCFE4F3),
    lineStrong: Color(0xFFA9C9DF),
    text: Color(0xFF2D2A3A),
    textMuted: Color(0xFF454257),
    textSubtle: Color(0xFF5A6072),
    accent: Color(0xFF8ED0F5),
    onAccent: Color(0xFF1E2A3A),
    accentSoft: Color(0xFFDCEFFB),
    accentText: Color(0xFF195F92),
    record: Color(0xFFE0566A),
    onRecord: Color(0xFFFFFFFF),
    danger: Color(0xFFB0304A),
    dangerStrong: Color(0xFFB0304A),
    onDanger: Color(0xFFFFFFFF),
    success: Color(0xFF2A7556),
    warning: Color(0xFF8A5A00),
    pill: Color(0xFF2D2A3A),
    onPill: Color(0xFFFFFFFF),
    inverse: Color(0xFF2D2A3A),
    onInverse: Color(0xFFF5FAFE),
    highlight: Color(0x738ED0F5),
    highlights: [Color(0xFFF9C6D8), Color(0xFFBDEBD9), Color(0xFFFFE8A3), Color(0xFFD9CCF5)],
    onGradient: Color(0xFF1E2A3A),
    gradientAccent: [Color(0xFF8ED0F5), Color(0xFFF9C6D8), Color(0xFFBDEBD9)],
    gradientAi: [Color(0xFF3E9CD8), Color(0xFFE07BA4), Color(0xFF43B48E)],
    gradientRecordOrb: [Color(0xFF8ED0F5), Color(0xFFF9C6D8), Color(0xFFBDEBD9)],
    gradientAmbient: [
      HoloGlow(
        color: Color(0xFF8ED0F5),
        strength: 0.6,
        widthFactor: 0.95,
        heightFactor: 0.5,
        alignment: Alignment(1.00, -1.00),
        fade: 0.62,
      ),
      HoloGlow(
        color: Color(0xFFF9C6D8),
        strength: 0.55,
        widthFactor: 0.75,
        heightFactor: 0.42,
        alignment: Alignment(-1.00, -0.92),
        fade: 0.62,
      ),
      HoloGlow(
        color: Color(0xFFBDEBD9),
        strength: 0.4,
        widthFactor: 0.9,
        heightFactor: 0.4,
        alignment: Alignment(0.00, 1.00),
        fade: 0.66,
      ),
    ],
    speakers: [
      Color(0xFF2F86C4),
      Color(0xFFC9487F),
      Color(0xFF2E9070),
      Color(0xFFA87400),
      Color(0xFF7D5CC6),
      Color(0xFFC8643A),
      Color(0xFF4A6FD6),
      Color(0xFFA64A86),
    ],
    swatches: [Color(0xFFF5FAFE), Color(0xFFE8F4FC), Color(0xFF2D2A3A), Color(0xFF8ED0F5)],
    glassEdge: Color(0xC7FFFFFF),
    shadowInk: Color(0xFF2D2A3A),
    glassLine: null,
  );

  static const pastelCandy = HoloPalette(
    id: HoloThemeId.pastelCandy,
    name: "Pastel Candy",
    description: "Baby pink, lilac and sky",
    brightness: Brightness.light,
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFFFF1F6),
    raised: Color(0xFFFFE4EE),
    raisedHigh: Color(0xFFF6D3E0),
    line: Color(0xFFF6D3E0),
    lineStrong: Color(0xFFE3AFC4),
    text: Color(0xFF33262E),
    textMuted: Color(0xFF4D3B45),
    textSubtle: Color(0xFF6B5A63),
    accent: Color(0xFFF7A8C4),
    onAccent: Color(0xFF33262E),
    accentSoft: Color(0xFFFFE4EE),
    accentText: Color(0xFFA0305C),
    record: Color(0xFFD6365A),
    onRecord: Color(0xFFFFFFFF),
    danger: Color(0xFFB8274A),
    dangerStrong: Color(0xFFB8274A),
    onDanger: Color(0xFFFFFFFF),
    success: Color(0xFF2A7556),
    warning: Color(0xFF8A5A00),
    pill: Color(0xFF33262E),
    onPill: Color(0xFFFFFFFF),
    inverse: Color(0xFF33262E),
    onInverse: Color(0xFFFFF1F6),
    highlight: Color(0x66F7A8C4),
    highlights: [Color(0xFFBFE6FA), Color(0xFFC9F0E1), Color(0xFFFFEFB0), Color(0xFFE3D7FA)],
    onGradient: Color(0xFF33262E),
    gradientAccent: [Color(0xFFF7A8C4), Color(0xFFE3D7FA), Color(0xFFBFE6FA)],
    gradientAi: [Color(0xFFE2709B), Color(0xFF9D7FE0), Color(0xFF4FA9E0)],
    gradientRecordOrb: [Color(0xFFF7A8C4), Color(0xFFE3D7FA), Color(0xFFBFE6FA)],
    gradientAmbient: [
      HoloGlow(
        color: Color(0xFFF7A8C4),
        strength: 0.5,
        widthFactor: 0.95,
        heightFactor: 0.5,
        alignment: Alignment(1.00, -1.00),
        fade: 0.62,
      ),
      HoloGlow(
        color: Color(0xFFE3D7FA),
        strength: 0.6,
        widthFactor: 0.75,
        heightFactor: 0.42,
        alignment: Alignment(-1.00, -0.92),
        fade: 0.62,
      ),
      HoloGlow(
        color: Color(0xFFBFE6FA),
        strength: 0.45,
        widthFactor: 0.9,
        heightFactor: 0.4,
        alignment: Alignment(0.00, 1.00),
        fade: 0.66,
      ),
    ],
    speakers: [
      Color(0xFFC2457A),
      Color(0xFF3A8DC4),
      Color(0xFF2E9070),
      Color(0xFFA87400),
      Color(0xFF8A5CC6),
      Color(0xFFC8643A),
      Color(0xFF4A6FD6),
      Color(0xFFB23A5A),
    ],
    swatches: [Color(0xFFFFFFFF), Color(0xFFFFF1F6), Color(0xFF33262E), Color(0xFFF7A8C4)],
    glassEdge: Color(0xC7FFFFFF),
    shadowInk: Color(0xFF33262E),
    glassLine: null,
  );

  static const loom = HoloPalette(
    id: HoloThemeId.loom,
    name: "Iris",
    description: "Crisp indigo and violet",
    brightness: Brightness.light,
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFF5F5FC),
    raised: Color(0xFFEDEDFA),
    raisedHigh: Color(0xFFE3E3F0),
    line: Color(0xFFE3E3F0),
    lineStrong: Color(0xFFC8C8DE),
    text: Color(0xFF1B1A33),
    textMuted: Color(0xFF3B3A57),
    textSubtle: Color(0xFF5C5B75),
    accent: Color(0xFF565ADD),
    onAccent: Color(0xFFFFFFFF),
    accentSoft: Color(0xFFEDEDFC),
    accentText: Color(0xFF4649C8),
    record: Color(0xFFE5484D),
    onRecord: Color(0xFFFFFFFF),
    danger: Color(0xFFC4282E),
    dangerStrong: Color(0xFFC4282E),
    onDanger: Color(0xFFFFFFFF),
    success: Color(0xFF1E7A3E),
    warning: Color(0xFF8A5A00),
    pill: Color(0xFF1B1A33),
    onPill: Color(0xFFFFFFFF),
    inverse: Color(0xFF1B1A33),
    onInverse: Color(0xFFF5F5FC),
    highlight: Color(0x29565ADD),
    highlights: [Color(0xFFEDEDFC), Color(0xFFF1E9FF), Color(0xFFE3F4F6), Color(0xFFFFF0E3)],
    onGradient: Color(0xFFFFFFFF),
    gradientAccent: [Color(0xFF565ADD), Color(0xFF6650DB), Color(0xFF7248D6)],
    gradientAi: [Color(0xFF565ADD), Color(0xFF8B5CF6), Color(0xFFB39CF7)],
    gradientRecordOrb: [Color(0xFF565ADD), Color(0xFF8B5CF6), Color(0xFFC9C2F7)],
    gradientAmbient: [
      HoloGlow(
        color: Color(0xFF565ADD),
        strength: 0.18,
        widthFactor: 1.05,
        heightFactor: 0.52,
        alignment: Alignment(1.00, -1.00),
        fade: 0.62,
      ),
      HoloGlow(
        color: Color(0xFF8B5CF6),
        strength: 0.14,
        widthFactor: 0.75,
        heightFactor: 0.42,
        alignment: Alignment(-1.00, -0.96),
        fade: 0.62,
      ),
      HoloGlow(
        color: Color(0xFFC9C2F7),
        strength: 0.3,
        widthFactor: 0.9,
        heightFactor: 0.4,
        alignment: Alignment(0.00, 1.00),
        fade: 0.66,
      ),
    ],
    speakers: [
      Color(0xFF565ADD),
      Color(0xFF0F7B8A),
      Color(0xFFC2410C),
      Color(0xFF9D3FB8),
      Color(0xFF2F7D32),
      Color(0xFFB42363),
      Color(0xFF2563EB),
      Color(0xFF8A6100),
    ],
    swatches: [Color(0xFFFFFFFF), Color(0xFFF5F5FC), Color(0xFF1B1A33), Color(0xFF565ADD)],
    glassEdge: Color(0xC7FFFFFF),
    shadowInk: Color(0xFF1B1A33),
    glassLine: null,
  );

  static const darkGlass = HoloPalette(
    id: HoloThemeId.darkGlass,
    name: "Dark",
    description: "Graphite with a deep-blue glow",
    brightness: Brightness.dark,
    background: Color(0xFF131416),
    surface: Color(0xFF1C1D20),
    raised: Color(0xFF26282C),
    raisedHigh: Color(0xFF33363B),
    line: Color(0xFF2C2F34),
    lineStrong: Color(0xFF44484F),
    text: Color(0xFFECEDEF),
    textMuted: Color(0xFFC3C6CC),
    textSubtle: Color(0xFFA3A7AE),
    accent: Color(0xFF8AB4F8),
    onAccent: Color(0xFF0A1F44),
    accentSoft: Color(0xFF1E2C44),
    accentText: Color(0xFF8AB4F8),
    record: Color(0xFFEE695D),
    onRecord: Color(0xFFFFFFFF),
    danger: Color(0xFFF28B82),
    dangerStrong: Color(0xFFB3261E),
    onDanger: Color(0xFFFFFFFF),
    success: Color(0xFF81C995),
    warning: Color(0xFFFDD663),
    pill: Color(0xFFECEDEF),
    onPill: Color(0xFF131416),
    inverse: Color(0xFFECEDEF),
    onInverse: Color(0xFF1C1D20),
    highlight: Color(0x3D8AB4F8),
    highlights: [Color(0xFF1E2C44), Color(0xFF2A2440), Color(0xFF1D3329), Color(0xFF3A321C)],
    onGradient: Color(0xFF0A1F44),
    gradientAccent: [Color(0xFF8AB4F8), Color(0xFFA8C7FA), Color(0xFF9FB0F6)],
    gradientAi: [Color(0xFF8AB4F8), Color(0xFFB3C8FF), Color(0xFF7E9BE6)],
    gradientRecordOrb: [Color(0xFF2F5FC4), Color(0xFF8AB4F8), Color(0xFF4B5B8F)],
    gradientAmbient: [
      HoloGlow(
        color: Color(0xFF426EC8),
        strength: 0.3,
        widthFactor: 1.05,
        heightFactor: 0.55,
        alignment: Alignment(1.00, -1.00),
        fade: 0.62,
      ),
      HoloGlow(
        color: Color(0xFF606888),
        strength: 0.26,
        widthFactor: 0.75,
        heightFactor: 0.42,
        alignment: Alignment(-1.00, -1.00),
        fade: 0.62,
      ),
    ],
    speakers: [
      Color(0xFF8AB4F8),
      Color(0xFFF6AEA9),
      Color(0xFF81C995),
      Color(0xFFFDD663),
      Color(0xFFD7AEFB),
      Color(0xFF78D9EC),
      Color(0xFFFCAD70),
      Color(0xFFFF8BCB),
    ],
    swatches: [Color(0xFF131416), Color(0xFF26282C), Color(0xFFECEDEF), Color(0xFF8AB4F8)],
    glassEdge: Color(0x1AFFFFFF),
    shadowInk: Color(0xFF000000),
    glassLine: Color(0x14FFFFFF),
  );

  static const midnight = HoloPalette(
    id: HoloThemeId.midnight,
    name: "Midnight",
    description: "Deep navy with an aurora",
    brightness: Brightness.dark,
    background: Color(0xFF0D1326),
    surface: Color(0xFF141C34),
    raised: Color(0xFF1C2644),
    raisedHigh: Color(0xFF2A3558),
    line: Color(0xFF222C4A),
    lineStrong: Color(0xFF3A4670),
    text: Color(0xFFE6EAF5),
    textMuted: Color(0xFFC3CAE0),
    textSubtle: Color(0xFFA0A9C4),
    accent: Color(0xFFA7B4FF),
    onAccent: Color(0xFF10183A),
    accentSoft: Color(0xFF222B55),
    accentText: Color(0xFFA7B4FF),
    record: Color(0xFFFF5A5A),
    onRecord: Color(0xFFFFFFFF),
    danger: Color(0xFFFF8A8A),
    dangerStrong: Color(0xFFB3261E),
    onDanger: Color(0xFFFFFFFF),
    success: Color(0xFF8EE3C8),
    warning: Color(0xFFFFD98A),
    pill: Color(0xFFE6EAF5),
    onPill: Color(0xFF0D1326),
    inverse: Color(0xFFE6EAF5),
    onInverse: Color(0xFF141C34),
    highlight: Color(0x42A7B4FF),
    highlights: [Color(0xFF222B55), Color(0xFF2B2350), Color(0xFF173A38), Color(0xFF3A3320)],
    onGradient: Color(0xFF10183A),
    gradientAccent: [Color(0xFFA7B4FF), Color(0xFF9DC4F7), Color(0xFF8EE3C8)],
    gradientAi: [Color(0xFFA7B4FF), Color(0xFF7FD1F0), Color(0xFF8EE3C8)],
    gradientRecordOrb: [Color(0xFF5B5BD6), Color(0xFF3FA7C9), Color(0xFF44C7A6)],
    gradientAmbient: [
      HoloGlow(
        color: Color(0xFF6E64FF),
        strength: 0.32,
        widthFactor: 1,
        heightFactor: 0.55,
        alignment: Alignment(1.00, -1.00),
        fade: 0.62,
      ),
      HoloGlow(
        color: Color(0xFF40C8B4),
        strength: 0.22,
        widthFactor: 0.8,
        heightFactor: 0.45,
        alignment: Alignment(-1.00, -1.00),
        fade: 0.62,
      ),
      HoloGlow(
        color: Color(0xFF3FA7C9),
        strength: 0.16,
        widthFactor: 0.9,
        heightFactor: 0.4,
        alignment: Alignment(0.00, 1.00),
        fade: 0.66,
      ),
    ],
    speakers: [
      Color(0xFFA7B4FF),
      Color(0xFF8EE3C8),
      Color(0xFFFFD98A),
      Color(0xFFFF9EB0),
      Color(0xFFD2A8FF),
      Color(0xFF8FD3FF),
      Color(0xFFFFB38A),
      Color(0xFFB8E07A),
    ],
    swatches: [Color(0xFF0D1326), Color(0xFF1C2644), Color(0xFFE6EAF5), Color(0xFFA7B4FF)],
    glassEdge: Color(0x1AFFFFFF),
    shadowInk: Color(0xFF000000),
    glassLine: Color(0x14FFFFFF),
  );

  static const opal = HoloPalette(
    id: HoloThemeId.opal,
    name: "Opal",
    description: "Soft off-white with an iridescent aurora",
    brightness: Brightness.light,
    background: Color(0xFFF2F2F3),
    surface: Color(0xFFFAFAFB),
    raised: Color(0xFFE8E8EC),
    raisedHigh: Color(0xFFDFE0E5),
    line: Color(0xFFE3E4E8),
    lineStrong: Color(0xFFC9CBD2),
    text: Color(0xFF2A2E3A),
    textMuted: Color(0xFF4A4F5C),
    textSubtle: Color(0xFF5A5F6C),
    accent: Color(0xFF5AA0F5),
    onAccent: Color(0xFF1C2233),
    accentSoft: Color(0xFFE6EEFC),
    accentText: Color(0xFF3A63C9),
    record: Color(0xFFCF3A47),
    onRecord: Color(0xFFFFFFFF),
    danger: Color(0xFFC4282E),
    dangerStrong: Color(0xFFC4282E),
    onDanger: Color(0xFFFFFFFF),
    success: Color(0xFF1E7A3E),
    warning: Color(0xFF8A5A00),
    pill: Color(0xFF2A2E3A),
    onPill: Color(0xFFFFFFFF),
    inverse: Color(0xFF2A2E3A),
    onInverse: Color(0xFFF2F2F3),
    highlight: Color(0x385AA0F5),
    highlights: [Color(0xFFDDE9FD), Color(0xFFECE5FD), Color(0xFFFDEBDD), Color(0xFFFCE3E3)],
    onGradient: Color(0xFF1C2233),
    gradientAccent: [Color(0xFF7DB5F7), Color(0xFFB9A2F2), Color(0xFFF3C6A5)],
    gradientAi: [Color(0xFF5AA0F5), Color(0xFFA58BEF), Color(0xFFEE9A9A)],
    gradientRecordOrb: [Color(0xFF5AA0F5), Color(0xFFB9A2F5), Color(0xFFF3C6A5)],
    gradientAmbient: [
      HoloGlow(
        color: Color(0xFF5AA0F5),
        strength: 0.22,
        widthFactor: 0.95,
        heightFactor: 0.5,
        alignment: Alignment(1.00, -1.00),
        fade: 0.62,
      ),
      HoloGlow(
        color: Color(0xFFF3C6A5),
        strength: 0.3,
        widthFactor: 0.75,
        heightFactor: 0.42,
        alignment: Alignment(-1.00, -0.92),
        fade: 0.62,
      ),
      HoloGlow(
        color: Color(0xFFEE9A9A),
        strength: 0.16,
        widthFactor: 0.9,
        heightFactor: 0.4,
        alignment: Alignment(0.00, 1.00),
        fade: 0.66,
      ),
    ],
    speakers: [
      Color(0xFF2C68C6),
      Color(0xFF8452D0),
      Color(0xFFB5502F),
      Color(0xFFB83E62),
      Color(0xFF1F7656),
      Color(0xFF8C6400),
      Color(0xFF4766D1),
      Color(0xFF9338AE),
    ],
    swatches: [Color(0xFFF2F2F3), Color(0xFFFAFAFB), Color(0xFF2A2E3A), Color(0xFF5AA0F5)],
    glassEdge: Color(0xC7FFFFFF),
    shadowInk: Color(0xFF2A2E3A),
    glassLine: null,
  );

  static const Map<HoloThemeId, HoloPalette> byId = {
    HoloThemeId.light: light,
    HoloThemeId.pastel: pastel,
    HoloThemeId.pastelCandy: pastelCandy,
    HoloThemeId.loom: loom,
    HoloThemeId.darkGlass: darkGlass,
    HoloThemeId.midnight: midnight,
    HoloThemeId.opal: opal,
  };

  @override
  HoloPalette copyWith({
    Color? background,
    Color? surface,
    Color? raised,
    Color? raisedHigh,
    Color? line,
    Color? lineStrong,
    Color? text,
    Color? textMuted,
    Color? textSubtle,
    Color? accent,
    Color? onAccent,
    Color? accentSoft,
    Color? accentText,
    Color? record,
    Color? onRecord,
    Color? danger,
    Color? dangerStrong,
    Color? onDanger,
    Color? success,
    Color? warning,
    Color? pill,
    Color? onPill,
    Color? inverse,
    Color? onInverse,
    Color? highlight,
    List<Color>? highlights,
    Color? onGradient,
    List<Color>? gradientAccent,
    List<Color>? gradientAi,
    List<Color>? gradientRecordOrb,
    List<HoloGlow>? gradientAmbient,
    List<Color>? speakers,
    List<Color>? swatches,
    Color? glassEdge,
    Color? shadowInk,
    Color? glassLine,
  }) => HoloPalette(
    id: id,
    name: name,
    description: description,
    brightness: brightness,
    background: background ?? this.background,
    surface: surface ?? this.surface,
    raised: raised ?? this.raised,
    raisedHigh: raisedHigh ?? this.raisedHigh,
    line: line ?? this.line,
    lineStrong: lineStrong ?? this.lineStrong,
    text: text ?? this.text,
    textMuted: textMuted ?? this.textMuted,
    textSubtle: textSubtle ?? this.textSubtle,
    accent: accent ?? this.accent,
    onAccent: onAccent ?? this.onAccent,
    accentSoft: accentSoft ?? this.accentSoft,
    accentText: accentText ?? this.accentText,
    record: record ?? this.record,
    onRecord: onRecord ?? this.onRecord,
    danger: danger ?? this.danger,
    dangerStrong: dangerStrong ?? this.dangerStrong,
    onDanger: onDanger ?? this.onDanger,
    success: success ?? this.success,
    warning: warning ?? this.warning,
    pill: pill ?? this.pill,
    onPill: onPill ?? this.onPill,
    inverse: inverse ?? this.inverse,
    onInverse: onInverse ?? this.onInverse,
    highlight: highlight ?? this.highlight,
    highlights: highlights ?? this.highlights,
    onGradient: onGradient ?? this.onGradient,
    gradientAccent: gradientAccent ?? this.gradientAccent,
    gradientAi: gradientAi ?? this.gradientAi,
    gradientRecordOrb: gradientRecordOrb ?? this.gradientRecordOrb,
    gradientAmbient: gradientAmbient ?? this.gradientAmbient,
    speakers: speakers ?? this.speakers,
    swatches: swatches ?? this.swatches,
    glassEdge: glassEdge ?? this.glassEdge,
    shadowInk: shadowInk ?? this.shadowInk,
    glassLine: glassLine ?? this.glassLine,
  );

  @override
  HoloPalette lerp(ThemeExtension<HoloPalette>? other, double t) {
    if (other is! HoloPalette) return this;
    return HoloPalette(
      id: t < .5 ? id : other.id,
      name: t < .5 ? name : other.name,
      description: t < .5 ? description : other.description,
      brightness: t < .5 ? brightness : other.brightness,
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      raised: Color.lerp(raised, other.raised, t)!,
      raisedHigh: Color.lerp(raisedHigh, other.raisedHigh, t)!,
      line: Color.lerp(line, other.line, t)!,
      lineStrong: Color.lerp(lineStrong, other.lineStrong, t)!,
      text: Color.lerp(text, other.text, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textSubtle: Color.lerp(textSubtle, other.textSubtle, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      record: Color.lerp(record, other.record, t)!,
      onRecord: Color.lerp(onRecord, other.onRecord, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerStrong: Color.lerp(dangerStrong, other.dangerStrong, t)!,
      onDanger: Color.lerp(onDanger, other.onDanger, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      pill: Color.lerp(pill, other.pill, t)!,
      onPill: Color.lerp(onPill, other.onPill, t)!,
      inverse: Color.lerp(inverse, other.inverse, t)!,
      onInverse: Color.lerp(onInverse, other.onInverse, t)!,
      highlight: Color.lerp(highlight, other.highlight, t)!,
      highlights: _lerpColors(highlights, other.highlights, t),
      onGradient: Color.lerp(onGradient, other.onGradient, t)!,
      gradientAccent: _lerpColors(gradientAccent, other.gradientAccent, t),
      gradientAi: _lerpColors(gradientAi, other.gradientAi, t),
      gradientRecordOrb: _lerpColors(gradientRecordOrb, other.gradientRecordOrb, t),
      gradientAmbient: _lerpGlows(gradientAmbient, other.gradientAmbient, t),
      speakers: _lerpColors(speakers, other.speakers, t),
      swatches: _lerpColors(swatches, other.swatches, t),
      glassEdge: Color.lerp(glassEdge, other.glassEdge, t)!,
      shadowInk: Color.lerp(shadowInk, other.shadowInk, t)!,
      glassLine: Color.lerp(glassLine, other.glassLine, t),
    );
  }

  static List<Color> _lerpColors(List<Color> a, List<Color> b, double t) =>
      a.length != b.length ? (t < .5 ? a : b) : [for (var i = 0; i < a.length; i++) Color.lerp(a[i], b[i], t)!];
  static List<HoloGlow> _lerpGlows(List<HoloGlow> a, List<HoloGlow> b, double t) =>
      a.length != b.length ? (t < .5 ? a : b) : [for (var i = 0; i < a.length; i++) HoloGlow.lerp(a[i], b[i], t)];

  /// Diagonal gradients run bottom-left → top-right.
  LinearGradient linear(List<Color> stops) =>
      LinearGradient(begin: Alignment.bottomLeft, end: Alignment.topRight, colors: stops);
}

/// Theme-independent colours.
abstract final class HoloShared {
  static const white = Color(0xFFFFFFFF);
  static const black = Color(0xFF000000);
  static const revealBackdrop = Color(0xFF000000);

  /// Greeting glow by time of day (morning / afternoon / evening / night).
  static const Map<String, List<Color>> timeOfDayGlow = {
    'morning': [Color(0xFFFFB4A2), Color(0xFFFFD58A), Color(0xFFF9A8D4)],
    'afternoon': [Color(0xFF8FD3FF), Color(0xFFA7F3D0), Color(0xFF93C5FD)],
    'evening': [Color(0xFF7B61FF), Color(0xFFC86BFA), Color(0xFF4F46E5)],
    'night': [Color(0xFF2B3A8C), Color(0xFF1F6F8B), Color(0xFF5B2A86)],
  };

  /// Onboarding version B ("bold intro") colour scenes, in order.
  static const List<HoloScene> boldIntro = [
    HoloScene(
      background: Color(0xFF2F7BF6),
      text: Color(0xFF0A0C12),
      highlight: Color(0xFFFFFFFF),
      keyWord: Color(0xFF2167E0),
      dark: false,
    ),
    HoloScene(
      background: Color(0xFF2F93D6),
      text: Color(0xFF0A0C12),
      highlight: Color(0xFFFFFFFF),
      keyWord: Color(0xFF137FC2),
      dark: false,
    ),
    HoloScene(
      background: Color(0xFFEC5F93),
      text: Color(0xFF0A0C12),
      highlight: Color(0xFFFFFFFF),
      keyWord: Color(0xFFC4245F),
      dark: false,
    ),
    HoloScene(
      background: Color(0xFF7466F0),
      text: Color(0xFF0A0C12),
      highlight: Color(0xFFFFFFFF),
      keyWord: Color(0xFF5145DE),
      dark: false,
    ),
    HoloScene(
      background: Color(0xFF22A57A),
      text: Color(0xFF0A0C12),
      highlight: Color(0xFFFFFFFF),
      keyWord: Color(0xFF0E7A55),
      dark: false,
    ),
    HoloScene(
      background: Color(0xFF10172E),
      text: Color(0xFFC9D1F5),
      highlight: Color(0xFFFFFFFF),
      keyWord: Color(0xFF4152D6),
      dark: true,
    ),
  ];
}

/// Material 3 ThemeData for a holo theme. Most surfaces should read [HoloPalette] directly; the ColorScheme mapping
/// keeps stock widgets (dialogs, text fields, scrollbars) on-palette. Ripples are off: the app allows one
/// press-down response per tap (scale .97, 120 ms), see holo_motion.dart.
ThemeData holoTheme(HoloThemeId id) {
  final p = id.palette;
  final scheme = ColorScheme(
    brightness: p.brightness,
    primary: p.accent,
    onPrimary: p.onAccent,
    primaryContainer: p.accentSoft,
    onPrimaryContainer: p.accentText,
    secondary: p.gradientAi[1],
    onSecondary: p.onGradient,
    secondaryContainer: p.raised,
    onSecondaryContainer: p.text,
    tertiary: p.record,
    onTertiary: p.onRecord,
    error: p.danger,
    onError: p.onDanger,
    surface: p.background,
    onSurface: p.text,
    onSurfaceVariant: p.textMuted,
    surfaceContainerLowest: p.background,
    surfaceContainerLow: p.surface,
    surfaceContainer: p.surface,
    surfaceContainerHigh: p.raised,
    surfaceContainerHighest: p.raisedHigh,
    outline: p.lineStrong,
    outlineVariant: p.line,
    inverseSurface: p.inverse,
    onInverseSurface: p.onInverse,
    inversePrimary: p.accentSoft,
    shadow: p.shadowInk,
    scrim: HoloShared.black,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: p.brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.background,
    fontFamily: 'Inter',
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    textSelectionTheme: TextSelectionThemeData(
      selectionColor: p.highlight,
      cursorColor: p.accent,
      selectionHandleColor: p.accent,
    ),
    extensions: [p],
  );
}
