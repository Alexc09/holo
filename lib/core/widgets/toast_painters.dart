import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import '../theme/holo_tokens.dart';
import 'glass_toasts.dart';

// The toast capsule's painters and its kind icon (tile + glyph gesture),
// split out of toast_host.dart; only toast_card.dart uses them.

/// The tone of a toast kind (icon tile, glyph, capsule shadow).
Color toastToneOf(HoloTheme holo, ToastKind kind) => switch (kind) {
      ToastKind.success => holo.success,
      ToastKind.delete || ToastKind.error => holo.danger,
      ToastKind.info => holo.accentText,
      ToastKind.ai => holo.palette.gradientAi.first,
    };

/// The Undo countdown: a track plus the time left, from 12 o'clock clockwise
/// (r 7.5 in a 20 box, stroke 2.4).
class ToastUndoRingPainter extends CustomPainter {
  ToastUndoRingPainter(this.left, this.color) : super(repaint: left);
  final Animation<double> left;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 20;
    final c = size.center(Offset.zero);
    final r = 7.5 * k;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4 * k;
    canvas.drawCircle(c, r, p..color = color.withValues(alpha: 0.22));
    final sweep = 2 * math.pi * left.value.clamp(0.0, 1.0);
    if (sweep <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      sweep,
      false,
      p
        ..color = color
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(ToastUndoRingPainter old) => old.color != color || old.left != left;
}

/// `.toast::before`: a 1 px specular line along the top, fading to the sides
/// (14 % → 86 %).
class ToastTopSpecularPainter extends CustomPainter {
  const ToastTopSpecularPainter(this.edge);
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0) return;
    final rect = Rect.fromLTWH(size.width * 0.14, 0, size.width * 0.72, 1);
    final c = edge.withValues(alpha: edge.a * 0.9);
    canvas.drawRect(
      rect,
      Paint()..shader = ui.Gradient.linear(rect.centerLeft, rect.centerRight, [c.withValues(alpha: 0), c, c.withValues(alpha: 0)], const [0, 0.5, 1]),
    );
  }

  @override
  bool shouldRepaint(ToastTopSpecularPainter old) => old.edge != edge;
}

// ---------------------------------------------------------------------------
// Kind icon: 32 dp tile + a one-shot gesture on arrival (never a loop).
// ---------------------------------------------------------------------------

class ToastIcon extends StatefulWidget {
  const ToastIcon({super.key, required this.kind, required this.animate});
  final ToastKind kind;
  final bool animate;

  @override
  State<ToastIcon> createState() => _ToastIconState();
}

class _ToastIconState extends State<ToastIcon> with SingleTickerProviderStateMixin {
  /// Longest gesture: the AI bars (140 ms stagger + 620 ms).
  static const _total = 760.0;
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _total.round()),
    value: widget.animate ? 0 : 1,
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final ai = widget.kind == ToastKind.ai;
    final tone = toastToneOf(holo, widget.kind);
    final glyph = ai ? HoloShared.white : tone;

    final tile = DecoratedBox(
      decoration: ai
          ? BoxDecoration(
              gradient: holo.aiGradient,
              borderRadius: BorderRadius.circular(11),
              boxShadow: [HoloTheme.cssShadow(0, 4, 12, -4, tone.withValues(alpha: 0.6))],
            )
          : BoxDecoration(
              color: tone.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: tone.withValues(alpha: 0.18)),
            ),
      child: CustomPaint(
        foregroundPainter: ai ? _InsetTopEdgePainter(HoloShared.white.withValues(alpha: 0.35), 11) : null,
        child: SizedBox.square(
          dimension: 32,
          child: Center(
            child: SizedBox.square(
              dimension: 20,
              child: CustomPaint(painter: _GlyphPainter(widget.kind, _c, glyph)),
            ),
          ),
        ),
      ),
    );

    if (widget.kind != ToastKind.error) return RepaintBoundary(child: tile);
    // "!" tile shakes 3× ≤ 4 dp (360 ms after 60 ms).
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        child: tile,
        builder: (context, child) => Transform.translate(
          offset: Offset(_kf(_ms(_c.value) - 60, 360, const [(0, 0), (.17, -4), (.33, 4), (.5, -3), (.67, 3), (.83, -1), (1, 0)]), 0),
          child: child,
        ),
      ),
    );
  }
}

double _ms(double t) => t * _ToastIconState._total;

/// CSS keyframes with `animation-timing-function: ease-out` (the curve applies
/// per segment). [ms] is time since the gesture's start.
double _kf(double ms, double duration, List<(double, double)> frames) {
  if (ms <= 0) return frames.first.$2;
  final t = ms / duration;
  if (t >= 1) return frames.last.$2;
  for (var i = 0; i < frames.length - 1; i++) {
    final (a, va) = frames[i];
    final (b, vb) = frames[i + 1];
    if (t <= b) {
      final local = b == a ? 1.0 : (t - a) / (b - a);
      return va + (vb - va) * HoloMotion.out.transform(local.clamp(0.0, 1.0));
    }
  }
  return frames.last.$2;
}

/// The four toast glyphs (assets/icons/ui/toast-*.svg, 24 grid, stroke 2.2,
/// dots 2.8) and the AI Voice bars, painted so each can make its one gesture.
class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.kind, this.t, this.color) : super(repaint: t);

  final ToastKind kind;
  final Animation<double> t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    canvas.save();
    canvas.scale(s);
    final ms = _ms(t.value);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    final dot = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round
      ..color = color;

    switch (kind) {
      case ToastKind.success:
        // ✓ draws itself: 360 ms ease-out after 90 ms.
        final p = HoloMotion.out.transform(((ms - 90) / 360).clamp(0.0, 1.0));
        if (p > 0) {
          final check = Path()
            ..moveTo(6.5, 12.6)
            ..lineTo(10.2, 16.3)
            ..lineTo(17.5, 8.1);
          final m = check.computeMetrics().first;
          canvas.drawPath(m.extractPath(0, m.length * p), stroke);
        }
      case ToastKind.delete:
        final bin = Path()
          ..moveTo(7.3, 9.6)
          ..lineTo(16.7, 9.6)
          ..lineTo(16.0, 18.5)
          ..arcToPoint(const Offset(14.4, 20.0), radius: const Radius.circular(1.6))
          ..lineTo(9.6, 20.0)
          ..arcToPoint(const Offset(8.0, 18.5), radius: const Radius.circular(1.6))
          ..close()
          ..moveTo(10.6, 12.6)
          ..lineTo(10.6, 16.9)
          ..moveTo(13.4, 12.6)
          ..lineTo(13.4, 16.9);
        canvas.drawPath(bin, stroke);
        // Lid lifts and tilts −24° (pivot at its left hinge) and settles: 560 ms after 80 ms.
        final local = ms - 80;
        final deg = _kf(local, 560, const [(0, 0), (.4, -24), (1, 0)]);
        final lift = _kf(local, 560, const [(0, 0), (.4, -1), (1, 0)]);
        canvas.save();
        const pivot = Offset(6.62, 7.1);
        canvas.translate(pivot.dx, pivot.dy + lift);
        canvas.rotate(deg * math.pi / 180);
        canvas.translate(-pivot.dx, -pivot.dy);
        final lid = Path()
          ..moveTo(5.6, 7.1)
          ..lineTo(18.4, 7.1)
          ..moveTo(10, 7.1)
          ..lineTo(10, 5.7)
          ..quadraticBezierTo(10, 5.0, 10.7, 5.0)
          ..lineTo(13.3, 5.0)
          ..quadraticBezierTo(14, 5.0, 14, 5.7)
          ..lineTo(14, 7.1);
        canvas.drawPath(lid, stroke);
        canvas.restore();
      case ToastKind.error:
        canvas.drawLine(const Offset(12, 7.4), const Offset(12, 13.2), stroke);
        canvas.drawLine(const Offset(12, 16.8), const Offset(12.01, 16.8), dot);
      case ToastKind.info:
        // "i" rises 3 dp and fades in: 320 ms after 60 ms.
        final p = HoloMotion.out.transform(((ms - 60) / 320).clamp(0.0, 1.0));
        if (p > 0) {
          canvas.translate(0, 3 * (1 - p));
          final a = color.a * p;
          stroke.color = color.withValues(alpha: a);
          dot.color = color.withValues(alpha: a);
          canvas.drawLine(const Offset(12, 11), const Offset(12, 16.6), stroke);
          canvas.drawLine(const Offset(12, 7.6), const Offset(12.01, 7.6), dot);
        }
      case ToastKind.ai:
        // Voice bars bounce once: scaleY 1 → .45 → 1.18 → 1, 620 ms, 70 ms stagger.
        final bar = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..color = color;
        const bars = [(6.5, 10.5, 15.5), (12.0, 4.5, 19.5), (17.5, 8.0, 17.0)];
        for (var i = 0; i < bars.length; i++) {
          final (x, y1, y2) = bars[i];
          final k = _kf(ms - 70.0 * i, 620, const [(0, 1), (.3, .45), (.6, 1.18), (1, 1)]);
          final cy = (y1 + y2) / 2, half = (y2 - y1) / 2 * k;
          canvas.drawLine(Offset(x, cy - half), Offset(x, cy + half), bar);
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.kind != kind || old.color != color || old.t != t;
}

/// CSS `inset 0 1px 0 <color>` on a rounded box: a 1 px band along the top.
class _InsetTopEdgePainter extends CustomPainter {
  const _InsetTopEdgePainter(this.color, this.radius);
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rr = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRRect(rr), Path()..addRRect(rr.shift(const Offset(0, 1)))),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_InsetTopEdgePainter old) => old.color != color || old.radius != radius;
}
