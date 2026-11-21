// The drawn marks of the onboarding setup steps, shared by onboarding_kit.dart:
// the "•••" beat dots, the drawn ✓ and the soft aura behind the primers.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/holo_tokens.dart';

/// `.beat-dots`: three dots that rise in turn (900 ms loop, 120 ms apart).
/// Only while something is working; still under reduced motion.
class BeatDots extends StatefulWidget {
  const BeatDots({super.key, required this.color});
  final Color color;

  @override
  State<BeatDots> createState() => _BeatDotsState();
}

class _BeatDotsState extends State<BeatDots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reduceMotion) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = context.reduceMotion;
    return Semantics(
      label: 'Working',
      child: SizedBox(
        height: 16,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                _dot(still ? null : ((_c.value * 900 - i * 120) % 900) / 900),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _dot(double? t) {
    // 0 → 40 %: rise 3 px, .35 → 1 opacity; 40 → 100 %: back.
    double k = 0;
    if (t != null) {
      k = t < .4 ? HoloMotion.inOut.transform(t / .4) : 1 - HoloMotion.inOut.transform((t - .4) / .6);
    }
    return Transform.translate(
      offset: Offset(0, -3 * k),
      child: Opacity(
        opacity: t == null ? .8 : .35 + .65 * k,
        child: Container(width: 7, height: 7, decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle)),
      ),
    );
  }
}

/// The ✓ that draws itself (`.ob-check`, 420 ms ease-out after 120 ms).
class DrawnCheck extends StatefulWidget {
  const DrawnCheck({super.key, required this.size, required this.color, this.strokeWidth = 2.4, this.animate = true});
  final double size;
  final Color color;
  final double strokeWidth;
  final bool animate;

  @override
  State<DrawnCheck> createState() => _DrawnCheckState();
}

class _DrawnCheckState extends State<DrawnCheck> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 540));

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _c.forward();
    } else {
      _c.value = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reduceMotion) _c.value = 1;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = CurvedAnimation(parent: _c, curve: const Interval(120 / 540, 1, curve: HoloMotion.out));
    return CustomPaint(
      size: Size.square(widget.size),
      painter: _CheckPainter(t, widget.color, widget.strokeWidth),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter(this.t, this.color, this.stroke) : super(repaint: t);
  final Animation<double> t;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    final path = Path()
      ..moveTo(6.5 * k, 12.5 * k)
      ..relativeLineTo(3.6 * k, 3.6 * k)
      ..relativeLineTo(7.4 * k, -8 * k);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke * k
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final metric = path.computeMetrics().first;
    canvas.drawPath(metric.extractPath(0, metric.length * t.value.clamp(0.0, 1.0)), paint);
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.color != color || old.stroke != stroke || old.t != t;
}

/// `--glow-aura`: three soft colour pools (time-of-day tint over the theme's
/// clay colours) behind a primer disc or the Done mark. Static.
class AuraGlow extends StatelessWidget {
  const AuraGlow({super.key, required this.size});
  final Size size;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final hour = DateTime.now().hour;
    final tod = HoloShared.timeOfDayGlow[hour < 5
            ? 'night'
            : hour < 12
                ? 'morning'
                : hour < 17
                    ? 'afternoon'
                    : hour < 21
                        ? 'evening'
                        : 'night'] ??
        HoloShared.timeOfDayGlow.values.first;
    final blobs = h.palette.gradientRecordOrb;
    final amt = h.isDark ? .45 : .55;
    Color mix(int i) => Color.lerp(blobs[math.min(i, blobs.length - 1)], tod[i], amt)!;
    // `.pr-aura { border-radius: 50%; opacity: .85; filter: blur(6px) }`:
    // clipped to its circle, then softened.
    return IgnorePointer(
      child: Opacity(
        opacity: .85,
        child: ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
          child: ClipOval(child: CustomPaint(size: size, painter: _AuraPainter([mix(0), mix(1), mix(2)]))),
        ),
      ),
    );
  }
}

class _AuraPainter extends CustomPainter {
  _AuraPainter(this.c);
  final List<Color> c;

  @override
  void paint(Canvas canvas, Size size) {
    // radial-gradient(W% H% at X% Y%, colour@a 0%, transparent fade%)
    void pool(double x, double y, double w, double hgt, Color color, double a, double fade) {
      final cx = x * size.width, cy = y * size.height, rx = w * size.width, ry = hgt * size.height;
      canvas.save();
      canvas.translate(cx, cy);
      canvas.scale(rx, ry);
      canvas.drawCircle(
        Offset.zero,
        1,
        Paint()
          ..shader = RadialGradient(
            colors: [color.withValues(alpha: a), color.withValues(alpha: 0)],
            stops: [0, fade],
          ).createShader(Rect.fromCircle(center: Offset.zero, radius: 1)),
      );
      canvas.restore();
    }

    pool(.50, .85, .70, .60, c[2], .40, .72);
    pool(.78, .24, .55, .50, c[1], .50, .70);
    pool(.22, .30, .60, .55, c[0], .60, .70);
  }

  @override
  bool shouldRepaint(_AuraPainter old) => old.c != c;
}
