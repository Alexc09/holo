// The story-style segmented progress bar of the setup steps:
// one segment per step (6 without phone AI; 5, 7 or 8 with it), 8 dp tall pills (4 px + padding), 4 dp apart. One
// accent gradient runs across the whole bar; each segment shows its share of
// it. The filled length springs (.3, no bounce) when a step is reached.

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../providers/onboarding_provider.dart';

class OnboardingProgress extends StatefulWidget {
  const OnboardingProgress({
    super.key,
    required this.progress,
    required this.segment,
    this.segments = onboardingSegments,
  });

  /// Filled length in segments, 0 … [segments].length.
  final double progress;

  /// One label per segment (OnboardingState.segments).
  final List<String> segments;

  /// Current segment, for the TalkBack value ("Step 3 of 6: Key").
  final int segment;

  @override
  State<OnboardingProgress> createState() => _OnboardingProgressState();
}

class _OnboardingProgressState extends State<OnboardingProgress> with SingleTickerProviderStateMixin {
  late final SpringValue _fill = SpringValue(vsync: this, initialValue: widget.progress, spring: const HoloSpring(.3));

  @override
  void didUpdateWidget(OnboardingProgress old) {
    super.didUpdateWidget(old);
    if (old.progress != widget.progress) _fill.to(widget.progress, jump: context.reduceMotion);
  }

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final n = widget.segments.length;
    final i = widget.segment.clamp(0, n - 1);
    return Semantics(
      label: 'Setup progress',
      value: 'Step ${i + 1} of $n: ${widget.segments[i]}',
      child: SizedBox(
        height: 8,
        width: double.infinity,
        child: CustomPaint(
          painter: _SegPainter(
            fill: _fill.animation,
            count: n,
            track: h.text.withValues(alpha: .14),
            gradient: h.accentGradient,
          ),
        ),
      ),
    );
  }
}

class _SegPainter extends CustomPainter {
  _SegPainter({required this.fill, required this.count, required this.track, required this.gradient})
      : super(repaint: fill);

  final Animation<double> fill;
  final int count;
  final Color track;
  final Gradient gradient;

  static const gap = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final w = (size.width - gap * (count - 1)) / count;
    final r = Radius.circular(size.height / 2);
    final trackPaint = Paint()..color = track;
    final fillPaint = Paint()..shader = gradient.createShader(Offset.zero & size);
    final p = fill.value.clamp(0.0, count.toDouble());
    for (var k = 0; k < count; k++) {
      final x = k * (w + gap);
      final seg = RRect.fromRectAndRadius(Rect.fromLTWH(x, 0, w, size.height), r);
      canvas.drawRRect(seg, trackPaint);
      final f = (p - k).clamp(0.0, 1.0);
      if (f <= 0) continue;
      canvas.save();
      canvas.clipRRect(seg);
      // clip-path: inset(0 X% 0 0 round 99px) — the fill is a rounded bar
      // growing from the segment's left edge.
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, 0, w * f, size.height), r), fillPaint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_SegPainter old) =>
      old.fill != fill || old.count != count || old.track != track || old.gradient != gradient;
}
