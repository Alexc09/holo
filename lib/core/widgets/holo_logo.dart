import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/holo_motion.dart';
import '../theme/holo_tokens.dart';

/// The holo "Voice bars" mark: three rounded bars on a 24-unit grid, stroke 3
/// (`M6.5 10.5v5 · M12 4.5v15 · M17.5 8v9`).
///
/// - `HoloLogo()` tints with the ambient [IconTheme] colour (like an icon).
/// - `HoloLogo(gradient: true)` is the AI mark, stroked with the theme's `gradientAi`.
/// - `thinking: true` pulses the bars (staggered scaleY 1 → .45 → 1, 1100 ms) while work runs.
///   It never runs under reduced motion, and it eases in and out instead of jumping.
class HoloLogo extends StatefulWidget {
  const HoloLogo({
    super.key,
    this.size,
    this.color,
    this.gradient = false,
    this.thinking = false,
    this.semanticLabel,
  });

  /// Square size. Defaults to `IconTheme.size`, else 24.
  final double? size;

  /// Single colour (ignored when [gradient] is true). Defaults to `IconTheme.color`, else the palette text colour.
  final Color? color;

  /// Stroke with the theme's AI gradient (bottom-left → top-right).
  final bool gradient;

  /// Staggered pulse while AI work runs (transcribing, summarizing, answering).
  final bool thinking;

  /// Decorative unless given.
  final String? semanticLabel;

  @override
  State<HoloLogo> createState() => _HoloLogoState();
}

class _HoloLogoState extends State<HoloLogo> with TickerProviderStateMixin {
  static const _cycle = Duration(milliseconds: 1100);

  late final AnimationController _loop = AnimationController(vsync: this, duration: _cycle);

  /// 0 = still bars, 1 = full pulse. Lets the pulse fade in/out instead of snapping.
  late final AnimationController _amount = AnimationController(vsync: this, duration: HoloMotion.xs);

  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _sync(animate: false);
  }

  @override
  void didUpdateWidget(HoloLogo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.thinking != widget.thinking) _sync(animate: true);
  }

  void _sync({required bool animate}) {
    final run = widget.thinking && !_reduceMotion;
    if (run) {
      if (!_loop.isAnimating) _loop.repeat();
      if (animate) {
        _amount.animateTo(1, curve: HoloMotion.out);
      } else {
        _amount.value = 1;
      }
    } else if (_reduceMotion || !animate) {
      _amount.value = 0;
      _loop.stop();
    } else {
      _amount.animateTo(0, curve: HoloMotion.out).whenCompleteOrCancel(() {
        if (!widget.thinking && mounted) _loop.stop();
      });
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final palette = Theme.of(context).extension<HoloPalette>() ?? HoloPalette.light;
    final side = widget.size ?? iconTheme.size ?? 24;
    final color = widget.color ?? iconTheme.color ?? palette.text;
    final painter = HoloLogoPainter(
      color: color,
      gradient: widget.gradient ? palette.gradientAi : null,
      phase: _loop,
      amount: _amount,
    );
    final label = widget.semanticLabel;
    return Semantics(
      label: label,
      image: label != null,
      excludeSemantics: true,
      child: RepaintBoundary(
        child: CustomPaint(size: Size.square(side), painter: painter),
      ),
    );
  }
}

/// Paints the Voice-bars mark into a square. [phase] (0..1 over one 1100 ms cycle) and [amount] (0..1)
/// drive the thinking pulse; leave them null for a still mark. Reusable by other painters (toasts, recorder).
class HoloLogoPainter extends CustomPainter {
  HoloLogoPainter({required this.color, this.gradient, this.phase, this.amount})
      : super(repaint: Listenable.merge([phase, amount]));

  final Color color;

  /// Three stops (e.g. `HoloPalette.gradientAi`) or null for a single colour.
  final List<Color>? gradient;
  final Animation<double>? phase;
  final Animation<double>? amount;

  /// (x, y1, y2) on the 24-unit grid.
  static const bars = [(6.5, 10.5, 15.5), (12.0, 4.5, 19.5), (17.5, 8.0, 17.0)];

  /// Stagger of each bar in the 1100 ms cycle (140 ms apart).
  static const _delay = 140 / 1100;

  /// Bar length factor at [t] (0..1 of a cycle): 1 → .45 at half → 1, each half eased in-out (CSS keyframe semantics).
  static double thinkScale(double t) {
    final half = t < 0.5 ? t * 2 : (t - 0.5) * 2;
    final e = HoloMotion.inOut.transform(half.clamp(0.0, 1.0));
    return t < 0.5 ? 1 - 0.55 * e : 0.45 + 0.55 * e;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3 * s
      ..strokeCap = StrokeCap.round;
    final g = gradient;
    if (g != null && g.length >= 2) {
      // Matches logo-gradient.svg: userSpaceOnUse (4,20) → (20,4).
      paint.shader = ui.Gradient.linear(
        Offset(4 * s, 20 * s),
        Offset(20 * s, 4 * s),
        g,
        g.length == 3 ? const [0.0, 0.5, 1.0] : null,
      );
    } else {
      paint.color = color;
    }

    final k = amount?.value ?? 0;
    final t = phase?.value ?? 0;
    for (var i = 0; i < bars.length; i++) {
      final (x, y1, y2) = bars[i];
      final cy = (y1 + y2) / 2;
      var half = (y2 - y1) / 2;
      if (k > 0) {
        final scale = thinkScale((t - i * _delay) % 1.0);
        half *= 1 - k * (1 - scale);
      }
      canvas.drawLine(Offset(x * s, (cy - half) * s), Offset(x * s, (cy + half) * s), paint);
    }
  }

  @override
  bool shouldRepaint(HoloLogoPainter old) =>
      old.color != color || !_sameColors(old.gradient, gradient) || old.phase != phase || old.amount != amount;
}

/// The app icon as an in-app tile (onboarding, About, ☰ header): the theme's accent gradient (135°),
/// 28 % corner radius, the mark at 60 % in `onGradient`, a 1 px inner top highlight and a soft accent shadow.
class HoloAppIcon extends StatelessWidget {
  const HoloAppIcon({super.key, this.size = 40, this.semanticLabel});

  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<HoloPalette>() ?? HoloPalette.light;
    final radius = BorderRadius.circular(size * 0.28);
    final label = semanticLabel;
    return Semantics(
      label: label,
      image: label != null,
      excludeSemantics: true,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: p.gradientAccent,
            stops: p.gradientAccent.length == 3 ? const [0.0, 0.55, 1.0] : null,
          ),
          boxShadow: [
            BoxShadow(
              color: p.gradientAccent.first.withValues(alpha: 0.30),
              offset: const Offset(0, 6),
              blurRadius: 16,
            ),
          ],
        ),
        foregroundDecoration: _InsetTopHighlight(radius: size * 0.28),
        alignment: Alignment.center,
        child: HoloLogo(size: size * 0.6, color: p.onGradient),
      ),
    );
  }
}

/// `box-shadow: inset 0 1px 0 white@35%` — a 1 px highlight hugging the tile's top edge.
class _InsetTopHighlight extends Decoration {
  const _InsetTopHighlight({required this.radius});

  final double radius;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _InsetTopHighlightPainter(radius);
}

class _InsetTopHighlightPainter extends BoxPainter {
  _InsetTopHighlightPainter(this.radius);

  final double radius;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null) return;
    final rrect = RRect.fromRectAndRadius(offset & size, Radius.circular(radius));
    final path = Path.combine(
      PathOperation.difference,
      Path()..addRRect(rrect),
      Path()..addRRect(rrect.shift(const Offset(0, 1))),
    );
    canvas.drawPath(path, Paint()..color = const Color(0x59FFFFFF));
  }
}

/// The static hero mark above the Home greeting (and About): the Voice bars as three glass pillars,
/// seen at `rotateX(-14°) rotateY(24°)`. Each pillar is five capsule slices stacked in
/// depth (back ones darker, accent gradient); the front slice carries the AI gradient, a specular stripe
/// and a thin white rim. A soft accent shadow sits underneath. Always still.
class HoloHeroLogo extends StatelessWidget {
  const HoloHeroLogo({super.key, this.size = 44, this.semanticLabel});

  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<HoloPalette>() ?? HoloPalette.light;
    final label = semanticLabel;
    return Semantics(
      label: label,
      image: label != null,
      excludeSemantics: true,
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.square(size),
          painter: _HeroLogoPainter(accent: p.gradientAccent, ai: p.gradientAi),
        ),
      ),
    );
  }
}

class _HeroLogoPainter extends CustomPainter {
  _HeroLogoPainter({required this.accent, required this.ai});

  final List<Color> accent;
  final List<Color> ai;

  static const _slices = 5;
  // (centre x, height) as fractions of the size; width is .16.
  static const _pillars = [(0.27, 0.27, 0.02), (0.5, 0.80, 0.0), (0.73, 0.48, 0.0)];
  static final _cosY = math.cos(24 * math.pi / 180);
  static final _sinY = math.sin(24 * math.pi / 180);
  static final _cosX = math.cos(14 * math.pi / 180);
  static final _sinX = math.sin(14 * math.pi / 180);

  Color _at(List<Color> c, int i) => c[math.min(i, c.length - 1)];

  Color _darken(Color c, double f) =>
      Color.from(alpha: c.a, red: (c.r * f).clamp(0.0, 1.0), green: (c.g * f).clamp(0.0, 1.0), blue: (c.b * f).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final acc1 = _at(accent, 0), acc3 = _at(accent, 2);

    // Floor shadow: radial acc-1 @45 % → transparent, closest-side, opacity .7.
    final shadowRect = Rect.fromLTRB(0.1 * s, 0.82 * s, 0.9 * s, 1.04 * s);
    canvas.save();
    canvas.translate(shadowRect.center.dx, shadowRect.center.dy);
    canvas.scale(1, shadowRect.height / shadowRect.width);
    final r = shadowRect.width / 2;
    canvas.drawCircle(
      Offset.zero,
      r,
      Paint()
        ..shader = ui.Gradient.radial(Offset.zero, r, [
          acc1.withValues(alpha: 0.45 * 0.7),
          acc1.withValues(alpha: 0),
        ]),
    );
    canvas.restore();

    // Orthographic projection of rotateX(-14°) rotateY(24°): plane point (x, y) at depth z →
    // (x·cosY + z·sinY,  y·cosX + (z·cosY − x·sinY)·sinX). Perspective is ignored.
    final w = 0.16 * s;
    for (var z = 0; z < _slices; z++) {
      final depth = (z - 2) * s * 0.028;
      final front = z == _slices - 1;
      canvas.save();
      canvas.translate(s / 2 + depth * _sinY, s / 2 + depth * _cosY * _sinX);
      canvas.transform(Float64List.fromList([
        _cosY, -_sinY * _sinX, 0, 0, //
        0, _cosX, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
      ]));
      for (final (cx, hf, drop) in _pillars) {
        final h = hf * s;
        final rect = Rect.fromCenter(center: Offset((cx - 0.5) * s, drop * s), width: w, height: h);
        final rrect = RRect.fromRectAndRadius(rect, Radius.circular(w / 2));
        if (!front) {
          final f = 0.62 + z * 0.07;
          canvas.drawRRect(
            rrect,
            Paint()..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, [_darken(acc1, f), _darken(acc3, f)]),
          );
          continue;
        }
        // Front face: AI gradient (top → bottom, stops 0 / 55 % / 100 %).
        final ai1 = _at(ai, 0), ai2 = _at(ai, 1), ai3 = _at(ai, 2);
        canvas.drawRRect(
          rrect,
          Paint()..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, [ai1, ai2, ai3], const [0, 0.55, 1]),
        );
        // Specular stripe: linear-gradient(105deg, white@55 % 0–22 %, transparent 38 %).
        const a = 105 * math.pi / 180;
        final dir = Offset(math.sin(a), -math.cos(a));
        final len = (rect.width * math.sin(a)).abs() + (rect.height * math.cos(a)).abs();
        canvas.drawRRect(
          rrect,
          Paint()
            ..shader = ui.Gradient.linear(
              rect.center - dir * (len / 2),
              rect.center + dir * (len / 2),
              const [Color(0x8CFFFFFF), Color(0x8CFFFFFF), Color(0x00FFFFFF)],
              const [0, 0.22, 0.38],
            ),
        );
        // Rim: inset 0 0 0 1px white @35 %.
        canvas.drawRRect(
          rrect.deflate(0.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = const Color(0x59FFFFFF),
        );
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_HeroLogoPainter old) => !_sameColors(old.accent, accent) || !_sameColors(old.ai, ai);
}

bool _sameColors(List<Color>? a, List<Color>? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
