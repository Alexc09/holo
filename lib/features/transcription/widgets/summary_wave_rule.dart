import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../home/widgets/record_dock.dart' show RecordDock;

/// The thin `--grad-ai` rule under the Summary header (D15): a perfectly
/// straight 3 dp line whose colours flow in one seamless loop on the Record
/// pill's period, swaying like the pill's fill (`RecordPillFlowPainter` in
/// record_dock.dart). Only the colours move, never the shape.
///
/// Under reduced motion it is the static rule exactly as designed. The loop
/// runs only while the rule is on screen with the app in the foreground
/// ([WhenVisible]) and its ticker is not muted.
class SummaryWaveRule extends StatelessWidget {
  const SummaryWaveRule({super.key});

  static const double height = 3;

  /// The rule's [CustomPaint] (painter: [SummaryWavePainter]); for tests.
  @visibleForTesting
  static const waveKey = ValueKey('summary-wave-rule');

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    if (context.reduceMotion) {
      return Container(
        height: height,
        width: double.infinity,
        decoration: BoxDecoration(gradient: holo.aiGradient, borderRadius: BorderRadius.circular(2)),
      );
    }
    return SizedBox(
      height: height,
      width: double.infinity,
      child: WhenVisible(child: _Flow(colors: holo.palette.gradientAi)),
    );
  }
}

class _Flow extends StatefulWidget {
  const _Flow({required this.colors});
  final List<Color> colors;

  @override
  State<_Flow> createState() => _FlowState();
}

class _FlowState extends State<_Flow> with SingleTickerProviderStateMixin {
  // Drives only the painter's repaint (no rebuilds), like the pill's flow.
  late final AnimationController _flow = AnimationController(vsync: this, duration: RecordDock.flowPeriod);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Off screen, app backgrounded (both via WhenVisible), route covered or
    // offstage tab: stop, and resume in place when it can be seen again.
    if (TickerMode.valuesOf(context).enabled) {
      if (!_flow.isAnimating) _flow.repeat();
    } else {
      _flow.stop();
    }
  }

  @override
  void dispose() {
    _flow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        key: SummaryWaveRule.waveKey,
        painter: SummaryWavePainter(phase: _flow, colors: widget.colors),
      ),
    );
  }
}

/// Paints the rule as a straight 3 dp round-capped stroke through the middle
/// of its box. Every term is periodic in [phase] (0 -> 1 is one loop). At
/// phase 0 the colours are the static rule's (120 deg, stops 0 / 50 / 100 %);
/// the middle stop and the angle then sway the way the pill's do.
@visibleForTesting
class SummaryWavePainter extends CustomPainter {
  SummaryWavePainter({required this.phase, required this.colors}) : super(repaint: phase);

  final Animation<double> phase;
  final List<Color> colors;

  static final Paint _paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = SummaryWaveRule.height
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = SummaryWaveRule.height;
    final w = size.width;
    if (w <= stroke || colors.length < 3) return;
    final a = 2 * math.pi * phase.value;
    final line = Rect.fromLTWH(0, (size.height - stroke) / 2, w, stroke);
    final cy = line.center.dy;

    _paint.shader = HoloTheme.cssLinearGradient(colors, 120 + 8 * math.sin(2 * a), [0, .5 + .12 * math.sin(a), 1])
        .createShader(line);
    // Caps of stroke / 2 make the ends land on the box edges, like the rule.
    canvas.drawLine(Offset(stroke / 2, cy), Offset(w - stroke / 2, cy), _paint);
    _paint.shader = null;
  }

  @override
  bool shouldRepaint(SummaryWavePainter old) => old.phase != phase || !listEquals(old.colors, colors);
}
