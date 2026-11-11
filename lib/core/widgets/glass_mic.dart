import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../theme/holo_theme_ext.dart';
import '../theme/holo_tokens.dart';

/// The empty-state 3D glass microphone, still (user, 2026-11-10: just the
/// mic, no circles, no motion, the same in every empty state).
///
/// Built from layers, not a picture. All sizes come from [size] (`m`, the
/// capsule width), and the stage is 3.1m × 2.5m (kept from when it had sound
/// rings, so the empty states don't move). Back to front:
/// - aura
/// - floor shadow
/// - then, under one perspective `rotateX(−6°)·rotateY(−12.5°)` (the
///   three-quarter rest view):
///   - the stand (U-yoke, neck, round base)
///   - the glass capsule body
///   - the glowing Voice bars
///   - the clear front sheen (rim, highlight, dotted grille, specular band)
///
/// The body and the sheen are offset in opposite directions by the turn
/// (inner parallax). Colours come from the theme's AI gradient; nothing is
/// hard-coded except the shared white. No ticker, no drag.
/// **Reduce transparency:** no aura and no specular band.
///
/// Decorative: excluded from semantics.
class GlassMic extends StatefulWidget {
  const GlassMic({super.key, this.size = large, this.onFirstVisible});

  /// `m`, the capsule-head width: [large], [short] or [small].
  final double size;

  /// Called once, after the first frame the mic is shown (the Record pill's
  /// beckon ring pulses once when the empty state appears).
  final VoidCallback? onFirstVisible;

  /// Empty library.
  static const double large = 84;

  /// Empty library on short screens (fits above the Record dock).
  static const double short = 58;

  /// Empty folder, empty tag filter, search with no results.
  static const double small = 40;

  /// The stage the mic is laid out in (3.1m × 2.5m).
  static Size stageSize(double m) => Size(3.1 * m, 2.5 * m);

  static const double restTilt = -6;

  /// The rest-pose turn: `16° × sin(−0.9)` = −12.53°, the README's view.
  static double get restTurn => 16 * math.sin(-0.9);

  /// Keys of the two transforms, for tests.
  static const Key tiltKey = ValueKey<String>('glassMic.tilt');
  static const Key turnKey = ValueKey<String>('glassMic.turn');

  @override
  State<GlassMic> createState() => _GlassMicState();
}

class _GlassMicState extends State<GlassMic> {
  @override
  void initState() {
    super.initState();
    if (widget.onFirstVisible != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onFirstVisible?.call();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.size;
    final colors = MicColors.of(context.holo);
    final stage = GlassMic.stageSize(m);
    final solid = context.holo.solidGlass;

    Widget at(double cx, double cy, double w, double h, Widget child) =>
        Positioned(left: cx - w / 2, top: cy - h / 2, width: w, height: h, child: child);

    // Anything blurred is pre-rendered flat (_flat) and drawn as an image:
    // blur under a perspective matrix is not reliable (Skia draws it sharp).
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final a = GlassMic.restTurn;
    final rad = a * math.pi / 180;
    final shift = math.sin(rad) * 0.08 * m;
    final bodyRect = Size(m, 1.36 * m);
    final mic = SizedBox(
      width: 1.5 * m,
      height: 2 * m,
      child: Transform(
        key: GlassMic.tiltKey,
        alignment: const Alignment(0, 0.24), // transform-origin 50% 62%
        transform: micTiltTransform(GlassMic.restTilt, m),
        child: Transform(
          key: GlassMic.turnKey,
          alignment: Alignment.center,
          transform: Matrix4.rotationY(rad),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: CustomPaint(painter: _StandPainter(colors: colors, m: m))),
              Positioned(
                left: 0.25 * m,
                top: 0,
                width: bodyRect.width,
                height: bodyRect.height,
                child: Transform.translate(
                  offset: Offset(-shift, 0),
                  child: CustomPaint(painter: _BodyPainter(colors: colors, m: m, dpr: dpr)),
                ),
              ),
              Positioned(
                left: 0.75 * m - 0.32 * m,
                top: 0.68 * m - 0.32 * m,
                width: 0.64 * m,
                height: 0.64 * m,
                child: CustomPaint(painter: _BarsPainter(m: m, dpr: dpr)),
              ),
              Positioned(
                left: 0.25 * m,
                top: 0,
                width: bodyRect.width,
                height: bodyRect.height,
                child: Transform.translate(
                  offset: Offset(shift, 0),
                  child: _Sheen(m: m, colors: colors, solid: solid, turn: a, dpr: dpr),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return ExcludeSemantics(
      child: SizedBox.fromSize(
        size: stage,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (!solid)
              at(
                1.55 * m,
                0.98 * m,
                2.6 * m,
                2.6 * m,
                DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [colors.ai1.withValues(alpha: .26), colors.ai3.withValues(alpha: .10), colors.ai3.withValues(alpha: 0)],
                      stops: const [0, .6, 1],
                    ),
                  ),
                ),
              ),
            at(
              1.55 * m,
              2.28 * m,
              1.15 * m,
              1.15 * m,
              Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(1, 0.2 / 1.15, 1),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(colors: colors.floor, stops: const [0, .62, 1]),
                  ),
                ),
              ),
            ),
            // The capsule's soft coloured glow (outside the 3D group so the
            // blur renders).
            Positioned(
              left: 1.05 * m,
              top: 0.3 * m,
              width: m,
              height: 1.36 * m,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(m / 2),
                  boxShadow: [HoloTheme.cssShadow(0, 0.14 * m, (colors.dark ? 0.4 : 0.36) * m, 0, colors.bodyGlow)],
                ),
              ),
            ),
            Positioned(left: 0.8 * m, top: 0.3 * m, width: 1.5 * m, height: 2 * m, child: mic),
          ],
        ),
      ),
    );
  }
}

/// CSS-matching perspective + tilt for the mic group: CSS `perspective(9m)`
/// brings +z toward the viewer, so the Flutter entry is −1/(9m) (with the
/// usual +0.001 the rest pose would come out mirrored).
Matrix4 micTiltTransform(double tiltDegrees, double m) => Matrix4.identity()
  ..setEntry(3, 2, -1 / (9 * m))
  ..rotateX(tiltDegrees * math.pi / 180);

/// Flat pre-renders of the blurred layers, keyed by what they depend on
/// (kind, colours, size, pixel ratio). A handful of entries at most (one
/// theme × a couple of sizes); the oldest is disposed past [_max].
abstract final class _Flat {
  static const int _max = 12;
  static final Map<Object, ui.Image> _cache = {};

  static ui.Image get(Object key, Size size, double dpr, void Function(Canvas canvas, Size size) draw) {
    final hit = _cache.remove(key);
    if (hit != null) return _cache[key] = hit; // most recent last
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..scale(dpr);
    draw(c, size);
    final pic = rec.endRecording();
    final img = pic.toImageSync(math.max(1, (size.width * dpr).ceil()), math.max(1, (size.height * dpr).ceil()));
    pic.dispose();
    _cache[key] = img;
    while (_cache.length > _max) {
      final oldest = _cache.keys.first;
      _cache.remove(oldest)?.dispose();
    }
    return img;
  }

  static void drawInto(Canvas canvas, ui.Image img, Rect dst) => canvas.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        dst,
        Paint()..filterQuality = FilterQuality.medium,
      );
}

/// Premultiplied `color-mix(in srgb, a pa, b)` (alpha-aware, like CSS).
Color _mix(Color a, double pa, Color b) {
  final aa = a.a * pa, ab = b.a * (1 - pa);
  final alpha = aa + ab;
  if (alpha <= 0) return const Color(0x00000000);
  double ch(double ca, double cb) => (ca * aa + cb * ab) / alpha;
  return Color.from(alpha: alpha, red: ch(a.r, b.r), green: ch(a.g, b.g), blue: ch(a.b, b.b));
}

/// Every colour of the mic for one theme.
@immutable
class MicColors {
  const MicColors({
    required this.dark,
    required this.ai1,
    required this.ai3,
    required this.glass,
    required this.stand,
    required this.standDark,
    required this.floor,
    required this.bodyHighlight,
    required this.bodyInnerLight,
    required this.bodyInnerShade,
    required this.bodyGlow,
    required this.rim,
    required this.rimGlow,
    required this.standHighlight,
    required this.baseRim,
  });

  factory MicColors.of(HoloTheme t) {
    final ai = t.palette.gradientAi;
    final ai1 = ai[0], ai2 = ai.length > 1 ? ai[1] : ai[0], ai3 = ai.length > 2 ? ai[2] : ai2;
    final bg = t.background, text = t.text;
    const white = HoloShared.white, black = HoloShared.black;
    final ai32 = _mix(ai3, .45, ai2);
    final dark = t.isDark;
    if (!dark) {
      return MicColors(
        dark: false,
        ai1: ai1,
        ai3: ai3,
        glass: [ai1.withValues(alpha: .94), ai2.withValues(alpha: .86), ai32.withValues(alpha: .92)],
        stand: _mix(ai1, .14, _mix(text, .20, bg)),
        standDark: _mix(ai1, .18, _mix(text, .34, bg)),
        floor: [t.palette.shadowInk.withValues(alpha: .24), t.palette.shadowInk.withValues(alpha: .06), t.palette.shadowInk.withValues(alpha: 0)],
        bodyHighlight: white.withValues(alpha: .16),
        bodyInnerLight: white.withValues(alpha: .30),
        bodyInnerShade: black.withValues(alpha: .26),
        bodyGlow: ai1.withValues(alpha: .34),
        rim: white.withValues(alpha: .55),
        rimGlow: white.withValues(alpha: .18),
        standHighlight: white.withValues(alpha: .62),
        baseRim: white.withValues(alpha: .55),
      );
    }
    return MicColors(
      dark: true,
      ai1: ai1,
      ai3: ai3,
      glass: [
        _mix(ai1, .64, bg.withValues(alpha: .72)),
        _mix(ai2, .50, bg.withValues(alpha: .64)),
        _mix(ai32, .50, bg.withValues(alpha: .72)),
      ],
      stand: _mix(ai1, .22, _mix(text, .30, bg)),
      standDark: _mix(ai1, .14, _mix(text, .14, bg)),
      floor: [black.withValues(alpha: .60), black.withValues(alpha: .18), black.withValues(alpha: 0)],
      bodyHighlight: ai1.withValues(alpha: .42),
      bodyInnerLight: ai1.withValues(alpha: .26),
      bodyInnerShade: black.withValues(alpha: .34),
      bodyGlow: ai1.withValues(alpha: .30),
      rim: ai1.withValues(alpha: .46),
      rimGlow: ai1.withValues(alpha: .16),
      standHighlight: white.withValues(alpha: .30),
      baseRim: white.withValues(alpha: .22),
    );
  }

  final bool dark;
  final Color ai1, ai3;
  final List<Color> glass;
  final Color stand, standDark;
  final List<Color> floor;
  final Color bodyHighlight, bodyInnerLight, bodyInnerShade, bodyGlow;
  final Color rim, rimGlow, standHighlight, baseRim;

  @override
  bool operator ==(Object other) =>
      other is MicColors &&
      other.dark == dark &&
      other.ai1 == ai1 &&
      other.ai3 == ai3 &&
      listEquals(other.glass, glass) &&
      other.stand == stand &&
      other.standDark == standDark &&
      listEquals(other.floor, floor) &&
      other.rim == rim;

  @override
  int get hashCode => Object.hash(dark, ai1, ai3, Object.hashAll(glass), stand, standDark, rim);
}

/// Inner shadow inside the current clip (CSS `box-shadow: inset dx dy blur`).
void _innerShadow(Canvas canvas, RRect shape, Offset offset, double blur, Color color) {
  final outer = Path()..addRect(shape.outerRect.inflate(blur * 2 + offset.distance));
  final hole = Path()..addRRect(shape.shift(offset));
  final ring = Path.combine(PathOperation.difference, outer, hole);
  canvas.drawPath(
    ring,
    Paint()
      ..color = color
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur / 2),
  );
}

/// Draws an ellipse-shaped radial fade (CSS `radial-gradient(rx ry at x y, c, transparent)`).
void _radialEllipse(Canvas canvas, Offset center, double rx, double ry, Color color) {
  canvas.save();
  canvas.translate(center.dx, center.dy);
  canvas.scale(rx, ry);
  canvas.drawCircle(
    Offset.zero,
    1,
    Paint()..shader = ui.Gradient.radial(Offset.zero, 1, [color, color.withValues(alpha: 0)]),
  );
  canvas.restore();
}

/// The coloured glass of the capsule head (static).
class _BodyPainter extends CustomPainter {
  _BodyPainter({required this.colors, required this.m, required this.dpr});
  final MicColors colors;
  final double m;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    final img = _Flat.get(('body', colors, m, dpr, size), size, dpr, _draw);
    _Flat.drawInto(canvas, img, Offset.zero & size);
  }

  void _draw(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(rect, Radius.circular(m / 2));
    canvas.save();
    canvas.clipRRect(shape);
    canvas.drawRect(
      rect,
      Paint()..shader = HoloTheme.cssLinearGradient(colors.glass, 165, const [0, .55, 1]).createShader(rect),
    );
    final hl = colors.dark ? (.50, .38) : (.46, .34);
    _radialEllipse(canvas, rect.center, hl.$1 * size.width, hl.$2 * size.height, colors.bodyHighlight);
    _innerShadow(canvas, shape, Offset(-.13 * m, -.04 * m), .2 * m, colors.bodyInnerShade);
    _innerShadow(canvas, shape, Offset(.08 * m, .05 * m), .16 * m, colors.bodyInnerLight);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BodyPainter old) => old.colors != colors || old.m != m || old.dpr != dpr;
}

/// The stand: an SVG (viewBox 150 × 200 = 1.5m × 2m), static.
class _StandPainter extends CustomPainter {
  _StandPainter({required this.colors, required this.m});
  final MicColors colors;
  final double m;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 150, size.height / 200);
    final tube = Path()
      ..moveTo(11.25, 66)
      ..lineTo(11.25, 86)
      ..arcToPoint(const Offset(138.75, 86), radius: const Radius.circular(63.75), clockwise: false)
      ..lineTo(138.75, 66);
    final tubeHi = Path()
      ..moveTo(9.6, 67)
      ..lineTo(9.6, 86)
      ..arcToPoint(const Offset(32.6, 135.8), radius: const Radius.circular(65.4), clockwise: false);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(tube, stroke..color = colors.stand..strokeWidth = 7.5);
    canvas.drawLine(
      const Offset(75, 150),
      const Offset(75, 183),
      Paint()
        ..color = colors.stand
        ..strokeWidth = 10
        ..strokeCap = StrokeCap.butt,
    );
    final hi = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2
      ..color = colors.standHighlight;
    canvas.drawPath(tubeHi, hi);
    canvas.drawLine(const Offset(72.6, 152), const Offset(72.6, 181), hi);
    final baseSide = Path()
      ..moveTo(33, 184)
      ..lineTo(33, 190.5)
      ..arcToPoint(const Offset(117, 190.5), radius: const Radius.elliptical(42, 9.5), clockwise: false)
      ..lineTo(117, 184)
      ..close();
    canvas.drawPath(baseSide, Paint()..color = colors.standDark);
    final top = Rect.fromCenter(center: const Offset(75, 184), width: 84, height: 19);
    canvas.drawOval(top, Paint()..color = colors.stand);
    canvas.drawOval(
      top,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = colors.baseRim,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StandPainter old) => old.colors != colors || old.m != m;
}

/// The Voice bars inside the capsule: white with a white glow, at rest.
/// Each bar's glow is pre-rendered flat once (blur doesn't survive the
/// perspective matrix) and stretched with the bar; the bar itself is a crisp
/// round-capped line.
class _BarsPainter extends CustomPainter {
  _BarsPainter({required this.m, required this.dpr});
  final double m;
  final double dpr;

  // LOGO_BARS (viewBox 24): x, y1, y2.
  static const List<(double, double, double)> _bars = [(6.5, 10.5, 15.5), (12, 4.5, 19.5), (17.5, 8, 17)];
  static final Paint _crisp = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..color = HoloShared.white;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    final w = 3 * k;
    // CSS: drop-shadow(0 0 .025m white) drop-shadow(0 0 .09m white 80 %).
    final nearSigma = math.max(0.5, .025 * m / 2), farSigma = .09 * m / 2;
    final pad = 3 * farSigma + w / 2;
    _crisp.strokeWidth = w;
    for (var i = 0; i < _bars.length; i++) {
      final (x, y1, y2) = _bars[i];
      final len = (y2 - y1) * k;
      final glowSize = Size(2 * pad, len + 2 * pad);
      final glow = _Flat.get(('barGlow', i, m, dpr, size), glowSize, dpr, (c, s) {
        final a = Offset(pad, pad), b = Offset(pad, pad + len);
        Paint p(Color color, double sigma) => Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = w
          ..color = color
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma);
        c.drawLine(a, b, p(HoloShared.white.withValues(alpha: .8), farSigma));
        c.drawLine(a, b, p(HoloShared.white, nearSigma));
      });
      final cx = x * k, cy = (y1 + y2) / 2 * k;
      _Flat.drawInto(
        canvas,
        glow,
        Rect.fromCenter(center: Offset(cx, cy), width: glowSize.width, height: glowSize.height),
      );
      final half = len / 2;
      canvas.drawLine(Offset(cx, cy - half), Offset(cx, cy + half), _crisp);
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.m != m || old.dpr != dpr;
}

/// The clear front sheen: rim, top-left highlight, dotted grille on the dome
/// (static), plus the specular band that slides with the turn.
class _Sheen extends StatelessWidget {
  const _Sheen({required this.m, required this.colors, required this.solid, required this.turn, required this.dpr});
  final double m;
  final double dpr;
  final MicColors colors;
  final bool solid;
  final double turn;

  @override
  Widget build(BuildContext context) {
    final w = m, h = 1.36 * m;
    return ClipRRect(
      borderRadius: BorderRadius.circular(m / 2),
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned.fill(
            child: RepaintBoundary(child: CustomPaint(painter: _SheenPainter(colors: colors, m: m, dpr: dpr))),
          ),
          if (!solid)
            Positioned(
              left: -.3 * w,
              top: -.3 * h,
              width: 1.6 * w,
              height: 1.6 * h,
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.translationValues(-turn * .016 * 1.6 * w, 0, 0)..rotateZ(18 * math.pi / 180),
                child: RepaintBoundary(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: HoloTheme.cssLinearGradient(
                        [
                          HoloShared.white.withValues(alpha: 0),
                          HoloShared.white.withValues(alpha: .42),
                          HoloShared.white.withValues(alpha: .08),
                          HoloShared.white.withValues(alpha: 0),
                        ],
                        100,
                        const [.40, .48, .55, .62],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Static part of the sheen.
class _SheenPainter extends CustomPainter {
  _SheenPainter({required this.colors, required this.m, required this.dpr});
  final MicColors colors;
  final double m;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    final img = _Flat.get(('sheen', colors, m, dpr, size), size, dpr, _draw);
    _Flat.drawInto(canvas, img, Offset.zero & size);
  }

  void _draw(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final shape = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(m / 2));
    canvas.save();
    canvas.clipRRect(shape);
    // top-left highlight
    _radialEllipse(canvas, Offset(.32 * w, .16 * h), .38 * w, .24 * h, HoloShared.white.withValues(alpha: .62));
    // grille: dots on a .066m grid over the top 40 %, centred, fading out from the crown
    final s = .066 * m;
    final gh = .4 * h;
    final r = .36 * s * math.sqrt2 / 2; // between the CSS dot's solid (28 %) and clear (44 %) stops
    final dot = Paint();
    final cx = w / 2, cy = .08 * gh, rx = .62 * w, ry = gh;
    final cols = (w / 2 / s).ceil();
    for (var y = s / 2; y < gh; y += s) {
      for (var j = -cols; j <= cols; j++) {
        final x = cx + j * s;
        if (x < 0 || x > w) continue;
        final e = math.sqrt(math.pow((x - cx) / rx, 2) + math.pow((y - cy) / ry, 2));
        final f = e <= .3 ? 1.0 : (e >= 1 ? 0.0 : 1 - (e - .3) / .7);
        if (f <= 0) continue;
        dot.color = HoloShared.white.withValues(alpha: .52 * f);
        canvas.drawCircle(Offset(x, y), r, dot);
      }
    }
    // inner bottom glow + rim
    _innerShadow(canvas, shape, Offset(0, -.05 * m), .08 * m, colors.rimGlow);
    canvas.drawRRect(
      shape.deflate(.75),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = colors.rim,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SheenPainter old) => old.colors != colors || old.m != m || old.dpr != dpr;
}
