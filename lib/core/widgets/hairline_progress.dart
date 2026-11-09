import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';

/// A thin progress line (under live rows;
/// with [height] 6 for storage / re-tag / export bars).
///
/// - Determinate ([value] 0..1): the fill springs to a new value (response
///   .4, no bounce) from wherever it is. The FIRST build shows the value
///   as is: bars never grow from 0 on page open.
/// - Indeterminate ([value] null): a 34 % segment sweeps across, 1.6 s
///   in-out, looping only while there is real work (it pauses off screen via
///   `TickerMode`). Reduced motion: a still, half-strength full bar.
///
/// Default look: 2 dp, track accent @ 16 %, fill = the accent gradient
/// drawn across the filled part only, so every value shows the whole
/// gradient (`.r-prog i` is a full-width gradient scaled by `scaleX`). Pass
/// [color] for a solid fill (`.progress` uses `accentInk` on a `raisedHigh`
/// track).
class HairlineProgress extends StatefulWidget {
  const HairlineProgress({
    super.key,
    this.value,
    this.height = 2,
    this.color,
    this.trackColor,
    this.semanticsLabel,
  });

  /// 0..1, or null for indeterminate.
  final double? value;
  final double height;
  final Color? color;
  final Color? trackColor;

  /// e.g. "Transcribing". The value is read as a percentage.
  final String? semanticsLabel;

  @override
  State<HairlineProgress> createState() => _HairlineProgressState();
}

class _HairlineProgressState extends State<HairlineProgress> with TickerProviderStateMixin {
  static const _spring = HoloSpring(0.4);
  // Created eagerly: a lazy initializer would first run in dispose() for a
  // bar that was indeterminate all its life (creating a ticker while
  // disposing).
  late final SpringValue _fill;
  AnimationController? _sweep;
  bool _reduce = false;

  @override
  void initState() {
    super.initState();
    _fill = SpringValue(vsync: this, initialValue: _clamped(widget.value), spring: _spring);
  }

  static double _clamped(double? v) => (v ?? 0).clamp(0.0, 1.0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = context.reduceMotion;
    _syncSweep();
  }

  @override
  void didUpdateWidget(HairlineProgress old) {
    super.didUpdateWidget(old);
    final v = widget.value;
    if (v != null && v != old.value) {
      // From indeterminate, start from where the value is (no sweep → fill jump).
      if (old.value == null) {
        _fill.set(_clamped(v));
      } else {
        _fill.to(_clamped(v), jump: _reduce);
      }
    }
    _syncSweep();
  }

  void _syncSweep() {
    final loop = widget.value == null && !_reduce;
    if (loop) {
      _sweep ??= AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
      if (!_sweep!.isAnimating) _sweep!.repeat();
    } else {
      _sweep?.stop();
    }
  }

  @override
  void dispose() {
    _sweep?.dispose();
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final indeterminate = widget.value == null;
    final track = widget.trackColor ?? holo.accent.withValues(alpha: 0.16);
    final pct = indeterminate ? null : '${(_clamped(widget.value) * 100).round()}%';
    return Semantics(
      label: widget.semanticsLabel,
      value: pct,
      child: RepaintBoundary(
        child: SizedBox(
          height: widget.height,
          width: double.infinity,
          child: CustomPaint(
            painter: _HairlinePainter(
              fill: indeterminate ? null : _fill.animation,
              sweep: indeterminate && !_reduce ? _sweep : null,
              staticFull: indeterminate && _reduce,
              track: track,
              color: widget.color,
              gradient: holo.palette.gradientAccent,
              direction: Directionality.maybeOf(context) ?? TextDirection.ltr,
            ),
          ),
        ),
      ),
    );
  }
}

class _HairlinePainter extends CustomPainter {
  _HairlinePainter({
    required this.fill,
    required this.sweep,
    required this.staticFull,
    required this.track,
    required this.color,
    required this.gradient,
    required this.direction,
  }) : super(repaint: Listenable.merge([fill, sweep]));

  final Animation<double>? fill;
  final Animation<double>? sweep;
  final bool staticFull;
  final Color track;
  final Color? color;
  final List<Color> gradient;
  final TextDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final r = Radius.circular(size.height / 2);
    final whole = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(whole, r);
    canvas.drawRRect(shape, Paint()..color = track);

    final paint = Paint();
    Rect? seg;
    if (staticFull) {
      paint.color = (color ?? gradient.first).withValues(alpha: 0.5);
      seg = whole;
    } else if (sweep != null) {
      // 34 % wide, from −100 % to +300 % of its own width, in-out.
      final w = size.width * 0.34;
      final x = -w + HoloMotion.inOut.transform(sweep!.value) * 4 * w;
      seg = Rect.fromLTWH(x, 0, w, size.height);
      if (direction == TextDirection.rtl) seg = Rect.fromLTWH(size.width - seg.right, 0, w, size.height);
    } else if (fill != null) {
      final f = fill!.value.clamp(0.0, 1.0);
      if (f <= 0) return;
      final w = size.width * f;
      seg = direction == TextDirection.rtl
          ? Rect.fromLTWH(size.width - w, 0, w, size.height)
          : Rect.fromLTWH(0, 0, w, size.height);
    }
    if (seg == null) return;
    if (staticFull) {
      // Colour already set.
    } else if (color != null) {
      paint.color = color!;
    } else {
      // The gradient spans the segment, not the track (design: the fill
      // element carries the gradient and is scaled / slid as a whole).
      paint.shader = ui.Gradient.linear(
        direction == TextDirection.rtl ? seg.centerRight : seg.centerLeft,
        direction == TextDirection.rtl ? seg.centerLeft : seg.centerRight,
        gradient,
        gradient.length == 3 ? const [0, 0.55, 1] : null,
      );
    }
    canvas.save();
    canvas.clipRRect(shape);
    canvas.drawRRect(RRect.fromRectAndRadius(seg, r), paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HairlinePainter old) =>
      old.fill != fill ||
      old.sweep != sweep ||
      old.staticFull != staticFull ||
      old.track != track ||
      old.color != color ||
      old.direction != direction ||
      !listEquals(old.gradient, gradient);
}
