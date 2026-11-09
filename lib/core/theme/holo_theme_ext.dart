// Hand-written companion to holo_tokens.dart. Everything the design defines
// that the tokens file doesn't carry lives here: derived glass/scrim/shadow tokens, type
// roles, spacing, radii, CSS-exact gradients and the system-bar style.
//
//
// Usage:
//   final h = context.holo;            // theme-dependent tokens
//   h.accentText, h.glass.fill, h.textStyles.rowTitle, h.shadow, h.accentGradient
//   HoloSpace.s4, HoloRadius.panel     // theme-independent, const-friendly

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'holo_tokens.dart';

/// 4-pt spacing scale (`--s1…--s10`) and fixed layout sizes.
abstract final class HoloSpace {
  static const double s1 = 4;
  static const double s2 = 8;
  static const double s3 = 12;
  static const double s4 = 16;
  static const double s5 = 20;
  static const double s6 = 24;
  static const double s8 = 32;
  static const double s10 = 40;

  /// Screen side padding (16); Home lists use [homeSide] (20).
  static const double screenSide = 16;
  static const double homeSide = 20;

  /// Top bar height (min height: it must grow with large text).
  static const double topBar = 64;

  /// Minimum hit area for any tappable thing; [touchTargetMin] only for
  /// secondary chips.
  static const double touchTarget = 48;
  static const double touchTargetMin = 44;
}

/// Corner radii.
abstract final class HoloRadius {
  /// Small chips, badges.
  static const double sm = 8;

  /// Controls, inputs, rows in menus.
  static const double control = 12;

  /// Cards, panels.
  static const double panel = 16;

  /// Sheets.
  static const double sheet = 24;

  /// Morphing tray.
  static const double tray = 32;

  /// Full-screen overlay card.
  static const double overlay = 34;

  /// Buttons, chips, the Record pill, switch tracks.
  static const double pill = 999;
}

/// Type scale (`--fs-*`).
abstract final class HoloFontSize {
  static const double xs = 12;
  static const double sm = 14;
  static const double md = 16;
  static const double lg = 18;
  static const double xl = 22;
  static const double x2l = 28;
  static const double x3l = 32;
  static const double hero = 40;
}

abstract final class HoloFonts {
  /// Greeting, screen/dialog/sheet titles, big numbers, onboarding.
  static const display = 'Figtree';

  /// Everything else.
  static const body = 'Inter';

  /// For timers, costs and counts: `style.copyWith(fontFeatures: HoloFonts.tabular)`
  /// or [HoloType.tabular].
  static const tabular = [FontFeature.tabularFigures()];
}

/// Blur sigmas. The design blurs 16 / 20 px; Android starts lower;
/// raise only after profiling a release build.
abstract final class HoloBlur {
  static const double chrome = 12;
  static const double strong = 16;

  /// Full-screen overlay background (applied to a snapshot, not live).
  static const double overlay = 18;
}

/// Glass tokens for one scheme, already resolved for reduce-transparency.
@immutable
class HoloGlass {
  const HoloGlass({
    required this.solid,
    required this.fill,
    required this.fillStrong,
    required this.inverse,
    required this.edge,
    required this.line,
    required this.blur,
    required this.blurStrong,
    required this.shadow,
  });

  /// True when glass must be drawn without blur: the "Reduce transparency"
  /// switch or the OS high-contrast flag. Then [fill]/[fillStrong] are the
  /// opaque `background` and [inverse] is the opaque `inverse`; skip the
  /// `BackdropFilter` entirely.
  final bool solid;

  /// Chrome (Record pill, top bar after scroll, mini-player, tab bar, menus).
  final Color fill;

  /// Big surfaces (sheets, trays, overlay card, drawer).
  final Color fillStrong;

  /// Toast glass (`--glass-inverse`); text on it is `onInverse`.
  final Color inverse;

  /// 1 px top highlight.
  final Color edge;

  /// 1 px hairline ring.
  final Color line;

  /// Sigma for chrome / big surfaces; 0 when [solid].
  final double blur;
  final double blurStrong;

  /// Shadow drawn OUTSIDE the clip.
  final List<BoxShadow> shadow;
}

/// Type roles. Colours are baked in; override with
/// `copyWith(color: …)`.
@immutable
class HoloType {
  const HoloType({
    required this.hero,
    required this.screenTitle,
    required this.screenTitleLarge,
    required this.dialogTitle,
    required this.barTitle,
    required this.body,
    required this.transcript,
    required this.rowTitle,
    required this.secondary,
    required this.meta,
    required this.sectionLabel,
    required this.caption,
    required this.chip,
    required this.button,
    required this.promptEditor,
    required this.timer,
    required this.introHeadline,
    required this.introCard,
  });

  factory HoloType.from(HoloPalette p) {
    TextStyle display(double size, FontWeight w, double height, {double tracking = 0}) => TextStyle(
          fontFamily: HoloFonts.display,
          fontSize: size,
          fontWeight: w,
          height: height,
          letterSpacing: tracking,
          color: p.text,
        );
    TextStyle text(double size, FontWeight w, double height, Color color, {double tracking = 0}) =>
        TextStyle(
          fontFamily: HoloFonts.body,
          fontSize: size,
          fontWeight: w,
          height: height,
          letterSpacing: tracking,
          color: color,
        );
    const w800 = [FontVariation.weight(800)];
    return HoloType(
      hero: display(HoloFontSize.hero, FontWeight.w600, 1.1, tracking: -0.025 * HoloFontSize.hero),
      screenTitle: display(HoloFontSize.x2l, FontWeight.w600, 1.2, tracking: -0.015 * HoloFontSize.x2l),
      screenTitleLarge: display(HoloFontSize.x3l, FontWeight.w600, 1.15, tracking: -0.02 * HoloFontSize.x3l),
      dialogTitle: display(HoloFontSize.xl, FontWeight.w600, 1.25, tracking: -0.01 * HoloFontSize.xl),
      barTitle: display(HoloFontSize.lg, FontWeight.w600, 1.3),
      body: text(HoloFontSize.md, FontWeight.w400, 1.5, p.text),
      transcript: text(HoloFontSize.md, FontWeight.w400, 1.55, p.text),
      rowTitle: text(HoloFontSize.md, FontWeight.w600, 1.4, p.text),
      secondary: text(HoloFontSize.sm, FontWeight.w400, 1.5, p.textMuted),
      meta: text(HoloFontSize.sm, FontWeight.w400, 1.5, p.textSubtle)
          .copyWith(fontFeatures: HoloFonts.tabular),
      sectionLabel: text(HoloFontSize.xs, FontWeight.w600, 1.5, p.textSubtle, tracking: 0.08 * HoloFontSize.xs),
      caption: text(HoloFontSize.xs, FontWeight.w500, 1.5, p.textSubtle),
      chip: text(13, FontWeight.w500, 1.2, p.text),
      button: text(HoloFontSize.md, FontWeight.w600, 1.2, p.text),
      promptEditor: text(15.5, FontWeight.w400, 1.55, p.text),
      timer: display(56, FontWeight.w500, 1.05, tracking: -0.02 * 56)
          .copyWith(fontFeatures: HoloFonts.tabular),
      introHeadline: display(HoloFontSize.hero, FontWeight.w800, 0.96, tracking: -0.045 * HoloFontSize.hero)
          .copyWith(fontVariations: w800),
      introCard: display(HoloFontSize.xl, FontWeight.w800, 1.04, tracking: -0.035 * HoloFontSize.xl)
          .copyWith(fontVariations: w800),
    );
  }

  /// Greeting ("Good afternoon"): Figtree 40/600/1.1, −2.5 % tracking.
  final TextStyle hero;

  /// Settings, Usage: Figtree 28/600. [screenTitleLarge] = 32.
  final TextStyle screenTitle;
  final TextStyle screenTitleLarge;

  /// Dialog / overlay title: Figtree 22/600/1.25.
  final TextStyle dialogTitle;

  /// Top-bar, sheet and recorder titles: Figtree 18/600.
  final TextStyle barTitle;

  /// Body: Inter 16/400/1.5, `text`.
  final TextStyle body;

  /// Transcript text: Inter 16/400/1.55.
  final TextStyle transcript;

  /// Row title: Inter 16/600/1.4.
  final TextStyle rowTitle;

  /// Secondary text: Inter 14/400/1.5 (inherits the body 1.5), `textMuted` (tier 2).
  final TextStyle secondary;

  /// Row meta ("12 min · 2:41 pm"): Inter 14/400, `textSubtle`, tabular.
  final TextStyle meta;

  /// "ALL RECORDINGS": Inter 12/600, +8 % tracking, `textSubtle`. The caller
  /// upper-cases the string.
  final TextStyle sectionLabel;

  /// Captions: Inter 12/500, `textSubtle`.
  final TextStyle caption;

  /// Chips: Inter 13/500, `text`.
  final TextStyle chip;

  /// Pill buttons / CTAs: Inter 16/600 (set the ink colour per fill).
  final TextStyle button;

  /// Prompt editor: Inter 15.5/400/1.55.
  final TextStyle promptEditor;

  /// Recorder timer: Figtree 56/500, −2 % tracking, tabular (72 when the
  /// sheet is full screen: `copyWith(fontSize: 72)`).
  final TextStyle timer;

  /// Onboarding bold intro headline: Figtree 800 (variable font), 0.96
  /// line height, −4.5 % tracking. Size clamps 40–60; scale with
  /// `copyWith(fontSize:, letterSpacing: -0.045 * size)`.
  final TextStyle introHeadline;

  /// Onboarding intro card text: Figtree 800, 22–31, −3.5 % tracking.
  final TextStyle introCard;

  /// Adds tabular figures (timers, costs, counts) to any style.
  static TextStyle tabular(TextStyle style) => style.copyWith(fontFeatures: HoloFonts.tabular);

  /// [text] in [style] with tabular figures on its numbers only ("12:04",
  /// "$1,234.56"), for meta lines that mix numbers with names or model ids:
  /// tabular figures on the whole line widen hyphens ("llama5 - maverick";
  /// Q3 #18). Use with `Text.rich`.
  static TextSpan tabularDigits(String text, TextStyle style) {
    final tab = tabular(style);
    final spans = <TextSpan>[];
    var at = 0;
    for (final m in _figures.allMatches(text)) {
      if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
      spans.add(TextSpan(text: m[0], style: tab));
      at = m.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }

  static final _figures = RegExp(r'\d+(?:[.,:]\d+)*');

  /// Material text theme built from the roles, so stock widgets (AppBar,
  /// dialogs, list tiles, buttons) match. Plain `Text` uses [bodyMedium] =
  /// [secondary].
  TextTheme get textTheme => TextTheme(
        displayLarge: hero,
        displayMedium: screenTitleLarge,
        displaySmall: screenTitle,
        headlineLarge: screenTitle,
        headlineMedium: dialogTitle,
        headlineSmall: dialogTitle,
        titleLarge: barTitle,
        titleMedium: rowTitle,
        titleSmall: rowTitle.copyWith(fontSize: HoloFontSize.sm),
        bodyLarge: body,
        bodyMedium: secondary,
        bodySmall: caption.copyWith(fontWeight: FontWeight.w400),
        labelLarge: button.copyWith(fontSize: HoloFontSize.sm),
        labelMedium: chip,
        labelSmall: sectionLabel,
      );
}

/// A CSS `linear-gradient(<angle>deg, …)` laid out exactly like the browser
/// does for any box: the gradient line runs through the centre at [degrees]
/// (0 = to top, 90 = to right, 135 = to bottom-right) and its length is
/// `|W·sin a| + |H·cos a|`, so the first and last stops touch the corners.
/// Use with `begin: Alignment.centerLeft, end: Alignment.centerRight`.
class CssAngleTransform extends GradientTransform {
  const CssAngleTransform(this.degrees);
  final double degrees;

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) {
    if (bounds.width <= 0) return null;
    final a = degrees * math.pi / 180;
    final length = (bounds.width * math.sin(a)).abs() + (bounds.height * math.cos(a)).abs();
    final c = bounds.center;
    return Matrix4.identity()
      ..translateByDouble(c.dx, c.dy, 0, 1)
      ..rotateZ(a - math.pi / 2)
      ..scaleByDouble(length / bounds.width, 1, 1, 1)
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
  }
}

/// Every theme-dependent holo token. Registered on `ThemeData.extensions`
/// next to the generated [HoloPalette]; read it with `context.holo`.
@immutable
class HoloTheme extends ThemeExtension<HoloTheme> {
  HoloTheme._(this.palette, this.reduceTransparency)
      : glass = _glass(palette, reduceTransparency),
        textStyles = HoloType.from(palette);

  factory HoloTheme.from(HoloPalette palette, {bool reduceTransparency = false}) =>
      HoloTheme._(palette, reduceTransparency);

  /// The generated palette (all raw colours + gradient stops + glow layers).
  final HoloPalette palette;

  /// "Reduce transparency" (pref) OR the OS high-contrast flag (folded in
  /// by `context.holo`). Prefer [solidGlass] / [glass.solid].
  final bool reduceTransparency;

  final HoloGlass glass;

  /// Type roles. (Not called `type`: that name is ThemeExtension's lookup
  /// key and must not be overridden.)
  final HoloType textStyles;

  bool get solidGlass => glass.solid;
  bool get isDark => palette.isDark;
  HoloThemeId get id => palette.id;

  // ---- Colours (forwarded from the palette) ----
  Color get background => palette.background;
  Color get surface => palette.surface;
  Color get raised => palette.raised;
  Color get raisedHigh => palette.raisedHigh;
  Color get line => palette.line;
  Color get lineStrong => palette.lineStrong;

  /// Text tiers: [text] (1), [textMuted] (2, `--text-2`), [textSubtle]
  /// (3, `--text-3`). All ≥ 4.5:1.
  Color get text => palette.text;
  Color get textMuted => palette.textMuted;
  Color get textSubtle => palette.textSubtle;

  /// Brand FILL for large shapes. Too light for text on the pastels: use
  /// [accentText] for text, icons and thin graphics.
  Color get accent => palette.accent;
  Color get onAccent => palette.onAccent;
  Color get accentSoft => palette.accentSoft;
  Color get accentText => palette.accentText;

  /// Thin accent graphics (playhead, progress, focus ring) = [accentText].
  Color get accentInk => palette.accentText;
  Color get focus => palette.accentText;

  Color get record => palette.record;
  Color get onRecord => palette.onRecord;
  Color get danger => palette.danger;
  Color get dangerStrong => palette.dangerStrong;
  Color get onDanger => palette.onDanger;

  /// Danger text on a danger tint (Home "Fix key" / "Retry"): [danger] mixed
  /// 30 % toward [text], `color-mix(in srgb, var(--danger) 70%,
  /// var(--text))`. Plain [danger] there is 3.8:1 in Opal; this is ≥ 4.5:1.
  Color get dangerInk => Color.lerp(palette.danger, palette.text, .3)!;

  /// Citation numbers on the 16 % accent wash:
  /// `color-mix(in srgb, var(--accent-text) 72%, var(--text))`.
  Color get citeInk => Color.lerp(palette.accentText, palette.text, .28)!;

  /// Library folders "Edit" / "Done":
  /// `color-mix(in srgb, var(--accent-text) 85%, var(--text))`.
  Color get editInk => Color.lerp(palette.accentText, palette.text, .15)!;
  Color get success => palette.success;
  Color get warning => palette.warning;
  Color get pill => palette.pill;
  Color get onPill => palette.onPill;
  Color get inverse => palette.inverse;
  Color get onInverse => palette.onInverse;

  /// Search match / now-playing tint.
  Color get highlight => palette.highlight;

  /// Tag / folder tints (`--hl-1…4`), 4 entries; see [tagTint].
  List<Color> get highlights => palette.highlights;
  Color get onGradient => palette.onGradient;

  /// Speaker colours (`--spk-0…7`), 8 entries; see [speakerColorAt].
  List<Color> get speakers => palette.speakers;

  /// Ambient glow layers; painted by `HoloScreenBackground`.
  List<HoloGlow> get ambient => palette.gradientAmbient;

  // ---- Derived ----

  /// Sheet / dialog scrim: `text` @ 34 % (light), `shadowInk` @ 55 % (dark).
  Color get scrim => isDark ? palette.shadowInk.withValues(alpha: .55) : palette.text.withValues(alpha: .34);

  /// Stronger scrim under trays and long-press / context menus:
  /// black @ 45 % (light),
  /// `shadowInk` @ 60 % (dark). Dialogs and plain sheets keep [scrim].
  Color get scrimStrong =>
      isDark ? palette.shadowInk.withValues(alpha: .6) : HoloShared.black.withValues(alpha: .45);

  /// Full-screen overlay scrim: black @ 32 % (light) / 50 % (dark), over a
  /// background blurred by [HoloBlur.overlay] and scaled to
  /// [overlayPageScale].
  Color get overlayScrim => HoloShared.black.withValues(alpha: isDark ? .5 : .32);
  static const double overlayPageScale = .94;

  /// Elevation: light `0 10 30` text@10 % + `0 1 3` text@6 %;
  /// dark `0 12 32` black@45 % + `0 1 3` black@30 %. Same as [glass.shadow].
  List<BoxShadow> get shadow => glass.shadow;

  /// Floating panels / sheets / drag ghost (`--shadow`).
  List<BoxShadow> get shadowFloating => isDark
      ? [
          cssShadow(0, 10, 30, 0, palette.shadowInk.withValues(alpha: .5)),
          cssShadow(0, 2, 6, 0, palette.shadowInk.withValues(alpha: .3)),
        ]
      : [
          cssShadow(0, 10, 30, 0, palette.text.withValues(alpha: .12)),
          cssShadow(0, 2, 6, 0, palette.text.withValues(alpha: .06)),
        ];

  /// Full-screen overlay card: `0 30 60 −18` shadowInk@45 %.
  List<BoxShadow> get shadowOverlayCard => [cssShadow(0, 30, 60, -18, palette.shadowInk.withValues(alpha: .45))];

  /// Record pill / docked pills (`--shadow-pill`).
  List<BoxShadow> get shadowPill => [
        cssShadow(0, 8, 24, 0,
            isDark ? palette.shadowInk.withValues(alpha: .55) : palette.text.withValues(alpha: .2)),
      ];

  /// Soft coloured glow under accent things (Record pill, primary buttons):
  /// `--glow-accent`. No hard shadow with it.
  List<BoxShadow> get glowAccent => [
        cssShadow(0, 10, 30, -8, palette.gradientAccent[0].withValues(alpha: .55)),
        cssShadow(0, 2, 8, -2, palette.gradientAccent[1].withValues(alpha: .4)),
      ];

  /// `--grad-accent`: 135°, stops 0 / 55 / 100 % (Record pill, primary
  /// buttons; switch track via [switchTrackGradient]). Ink on it: [onGradient].
  LinearGradient get accentGradient => cssLinearGradient(palette.gradientAccent, 135, const [0, .55, 1]);

  /// Switch on-track:
  /// in light schemes each `--grad-accent` stop becomes
  /// `oklch(from <stop> min(l, .58) max(c, .12) h)`, so the pale Pastel Sky,
  /// Pastel Candy and Opal stops turn into darker jewel tones (≥ 3:1 on the
  /// card and the white knob). Light and Iris stops already pass and are
  /// unchanged; dark schemes use [accentGradient] as is.
  LinearGradient get switchTrackGradient => isDark
      ? accentGradient
      : cssLinearGradient([for (final c in palette.gradientAccent) oklchCap(c)], 135, const [0, .55, 1]);

  /// CSS `oklch(from c min(l, maxL) max(c, minChroma) h)`, back in sRGB with
  /// each channel clipped to 0…1 (what Chrome paints for the design). A
  /// colour already inside both limits is returned untouched.
  static Color oklchCap(Color c, {double maxL = .58, double minChroma = .12}) {
    double toLinear(double v) => v <= .04045 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
    double toGamma(double v) => v <= .0031308 ? 12.92 * v : 1.055 * math.pow(v, 1 / 2.4) - .055;
    final r = toLinear(c.r), g = toLinear(c.g), b = toLinear(c.b);
    final l1 = math.pow(.4122214708 * r + .5363325363 * g + .0514459929 * b, 1 / 3).toDouble();
    final m1 = math.pow(.2119034982 * r + .6806995451 * g + .1073969566 * b, 1 / 3).toDouble();
    final s1 = math.pow(.0883024619 * r + .2817188376 * g + .6299787005 * b, 1 / 3).toDouble();
    final lightness = .2104542553 * l1 + .7936177850 * m1 - .0040720468 * s1;
    final oa = 1.9779984951 * l1 - 2.4285922050 * m1 + .4505937099 * s1;
    final ob = .0259040371 * l1 + .7827717662 * m1 - .8086757660 * s1;
    final chroma = math.sqrt(oa * oa + ob * ob);
    if (lightness <= maxL && chroma >= minChroma) return c;
    final hue = math.atan2(ob, oa);
    final nl = math.min(lightness, maxL), nc = math.max(chroma, minChroma);
    final na = nc * math.cos(hue), nb = nc * math.sin(hue);
    final l2 = math.pow(nl + .3963377774 * na + .2158037573 * nb, 3).toDouble();
    final m2 = math.pow(nl - .1055613458 * na - .0638541728 * nb, 3).toDouble();
    final s2 = math.pow(nl - .0894841775 * na - 1.2914855480 * nb, 3).toDouble();
    double out(double v) => toGamma(v.clamp(0.0, 1.0)).clamp(0.0, 1.0);
    return Color.from(
      alpha: c.a,
      red: out(4.0767416621 * l2 - 3.3077115913 * m2 + .2309699292 * s2),
      green: out(-1.2684380046 * l2 + 2.6097574011 * m2 - .3413193965 * s2),
      blue: out(-.0041960863 * l2 - .7034186147 * m2 + 1.7076147010 * s2),
    );
  }

  /// The `--grad-accent` stops made legible as large text on [background]
  /// (Home greeting, D28): each stop keeps its hue and saturation and only
  /// moves its lightness (darker in light schemes, lighter in dark ones)
  /// until it reaches 4:1. Stops that already pass are used as they are, so
  /// every theme gets its own gradient and none fades into the page.
  List<Color> get accentTextGradient => [for (final c in palette.gradientAccent) _legibleOn(c, background, 4.0)];

  static Color _legibleOn(Color c, Color bg, double minContrast) {
    final lb = bg.computeLuminance();
    double ratio(Color x) {
      final lx = x.computeLuminance();
      return (math.max(lx, lb) + .05) / (math.min(lx, lb) + .05);
    }

    var hsl = HSLColor.fromColor(c);
    final step = lb > .5 ? -.005 : .005;
    while (ratio(hsl.toColor()) < minContrast && hsl.lightness > 0 && hsl.lightness < 1) {
      hsl = hsl.withLightness((hsl.lightness + step).clamp(0.0, 1.0));
    }
    return hsl.toColor().withValues(alpha: c.a);
  }

  /// `--grad-ai`: 120°, stops 0 / 50 / 100 % (logo while thinking, AI text).
  LinearGradient get aiGradient => cssLinearGradient(palette.gradientAi, 120, const [0, .5, 1]);

  /// Recorder orb / onboarding clay stops (`--blob-1…3`), 135° like accent.
  LinearGradient get recordOrbGradient => cssLinearGradient(palette.gradientRecordOrb, 135, const [0, .5, 1]);

  /// Status + navigation bar style for this scheme (transparent, full-bleed,
  /// icon ink by brightness).
  SystemUiOverlayStyle get systemOverlay => overlayStyleFor(dark: isDark);

  /// Tag/folder tint for the n-th tag (wraps around the 4 tints).
  Color tagTint(int index) => palette.highlights[index.abs() % palette.highlights.length];

  /// Speaker colour by position, as the design assigns them: the n-th
  /// speaker to appear gets `speakers[n]` (Emma blue, Daniel red, Sarah
  /// green…), wrapping after 8. Get positions with [speakerOrder].
  Color speakerColorAt(int index) => palette.speakers[index.abs() % palette.speakers.length];

  /// Home aura colours for a time of day (`morning` / `afternoon` /
  /// `evening` / `night`; unknown → afternoon): each `timeOfDayGlow` colour
  /// mixed with the theme's own blob colour (`--blob-n` = recordOrb[n]), 55 %
  /// in light schemes and 45 % in dark ones. Never
  /// paint the raw time-of-day colours: on light pages they read as grey smudges.
  List<Color> auraColors(String dayPart) {
    final tod = HoloShared.timeOfDayGlow[dayPart] ?? HoloShared.timeOfDayGlow['afternoon']!;
    final blobs = palette.gradientRecordOrb;
    final amt = isDark ? .45 : .55;
    return [for (var i = 0; i < tod.length; i++) Color.lerp(blobs[i % blobs.length], tod[i], amt)!];
  }

  /// Each speaker id → its position by first appearance, e.g. from the
  /// transcript segments in time order:
  /// `HoloTheme.speakerOrder(segments.map((s) => s.speakerId))`.
  static Map<String, int> speakerOrder(Iterable<String> speakerIdsInOrder) {
    final order = <String, int>{};
    for (final id in speakerIdsInOrder) {
      order.putIfAbsent(id, () => order.length);
    }
    return order;
  }

  /// Avatar letter / speaker-name ink: in light schemes the speaker colour
  /// mixed 62 % with black (contrast); in dark schemes the colour as is.
  Color speakerInk(Color speaker) => isDark ? speaker : Color.lerp(speaker, HoloShared.black, .38)!;

  /// Avatar background: the speaker colour at 14 % (light) / 22 % (dark).
  Color speakerTint(Color speaker) => speaker.withValues(alpha: isDark ? .22 : .14);

  // ---- Static helpers ----

  /// A CSS `box-shadow` (offset, blur, spread, colour) as a Flutter shadow.
  /// CSS blur B is a Gaussian of sigma B/2; Flutter's `blurRadius` maps to
  /// sigma `r·0.57735 + 0.5`, so the radius is converted.
  static BoxShadow cssShadow(double dx, double dy, double blur, double spread, Color color) => BoxShadow(
        color: color,
        offset: Offset(dx, dy),
        blurRadius: math.max(0, (blur / 2 - 0.5) / 0.57735),
        spreadRadius: spread,
      );

  /// CSS-exact `linear-gradient(<degrees>deg, colors…)`.
  static LinearGradient cssLinearGradient(List<Color> colors, double degrees, [List<double>? stops]) =>
      LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: colors,
        stops: stops != null && stops.length == colors.length ? stops : null,
        transform: CssAngleTransform(degrees),
      );

  /// Edge-to-edge system bars with icon ink for a dark or light ground.
  /// Onboarding's colour scenes use `overlayStyleFor(dark: scene.dark)`.
  static SystemUiOverlayStyle overlayStyleFor({required bool dark}) => SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarContrastEnforced: false,
      );

  static HoloGlass _glass(HoloPalette p, bool solid) {
    final dark = p.isDark;
    final shadow = dark
        ? [
            cssShadow(0, 12, 32, 0, p.shadowInk.withValues(alpha: .45)),
            cssShadow(0, 1, 3, 0, p.shadowInk.withValues(alpha: .3)),
          ]
        : [
            cssShadow(0, 10, 30, 0, p.text.withValues(alpha: .1)),
            cssShadow(0, 1, 3, 0, p.text.withValues(alpha: .06)),
          ];
    return HoloGlass(
      solid: solid,
      fill: solid ? p.background : (dark ? p.surface.withValues(alpha: .58) : p.background.withValues(alpha: .62)),
      fillStrong:
          solid ? p.background : (dark ? p.surface.withValues(alpha: .82) : p.background.withValues(alpha: .84)),
      inverse: solid ? p.inverse : p.inverse.withValues(alpha: dark ? .9 : .88),
      edge: p.glassEdge,
      line: p.glassLine ?? p.text.withValues(alpha: .09),
      blur: solid ? 0 : HoloBlur.chrome,
      blurStrong: solid ? 0 : HoloBlur.strong,
      shadow: shadow,
    );
  }

  @override
  HoloTheme copyWith({HoloPalette? palette, bool? reduceTransparency}) =>
      HoloTheme._(palette ?? this.palette, reduceTransparency ?? this.reduceTransparency);

  @override
  HoloTheme lerp(ThemeExtension<HoloTheme>? other, double t) {
    if (other is! HoloTheme) return this;
    return HoloTheme._(
      palette.lerp(other.palette, t),
      t < .5 ? reduceTransparency : other.reduceTransparency,
    );
  }
}

extension HoloThemeContext on BuildContext {
  /// All theme-dependent holo tokens. Folds the OS high-contrast flag into
  /// [HoloTheme.solidGlass]. Falls back to Pastel Sky outside a holo theme
  /// (e.g. a bare widget test).
  HoloTheme get holo {
    final t = Theme.of(this).extension<HoloTheme>() ?? _fallback;
    final highContrast = MediaQuery.maybeHighContrastOf(this) ?? false;
    if (!highContrast || t.reduceTransparency) return t;
    return _solidVariant[t] ??= t.copyWith(reduceTransparency: true);
  }
}

final Expando<HoloTheme> _solidVariant = Expando<HoloTheme>();

final HoloTheme _fallback = HoloTheme.from(HoloPalette.pastel);
