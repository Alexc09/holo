import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/duration_formatter.dart';

/// Decorative bar heights for the scrubber (D-R4 B): a stable pattern per
/// recording, derived from its id, so the same recording always looks the
/// same. Values are 0–1 and never all flat.
List<double> waveformBars(String seed, {int count = 60}) {
  var s = seed.hashCode & 0x7fffffff;
  if (s == 0) s = 7;
  double next() {
    s = (s * 1103515245 + 12345) & 0x7fffffff;
    return s / 0x7fffffff;
  }
  final out = List<double>.filled(count, 0);
  double prev = 0.5;
  for (var i = 0; i < count; i++) {
    final env = 0.55 + 0.45 * math.sin(i / count * math.pi * 2.3 + 0.6);
    final r = next();
    final v = (prev * 0.45 + r * 0.55) * env;
    prev = r;
    out[i] = v.clamp(0.08, 1.0);
  }
  return out;
}

/// 60-bar scrubber. Tap or drag to
/// seek; the playhead follows [position] while playing. Semantics: a slider
/// reading "1:23 of 47:12", ±5 s per step.
class WaveformScrubber extends StatefulWidget {
  const WaveformScrubber({
    super.key,
    required this.bars,
    required this.position,
    required this.duration,
    required this.onSeek,
    this.height = 64,
  });

  final List<double> bars;
  final ValueListenable<Duration> position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final double height;

  @override
  State<WaveformScrubber> createState() => _WaveformScrubberState();
}

class _WaveformScrubberState extends State<WaveformScrubber> {
  double? _dragFraction;

  double _fractionAt(Offset local, double width) => (local.dx / width).clamp(0.0, 1.0);

  Duration _durationFor(double f) =>
      Duration(milliseconds: (f * widget.duration.inMilliseconds).round());

  void _seekFraction(double f) {
    if (widget.duration <= Duration.zero) return;
    widget.onSeek(_durationFor(f));
  }

  void _step(int seconds) {
    final target = widget.position.value + Duration(seconds: seconds);
    widget.onSeek(Duration(
      milliseconds: target.inMilliseconds.clamp(0, math.max(0, widget.duration.inMilliseconds)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth;
      return ValueListenableBuilder<Duration>(
        valueListenable: widget.position,
        builder: (context, pos, _) {
          final total = widget.duration.inMilliseconds;
          final played = _dragFraction ?? (total > 0 ? (pos.inMilliseconds / total).clamp(0.0, 1.0) : 0.0);
          final shown = _dragFraction == null ? pos : _durationFor(_dragFraction!);
          return Semantics(
            slider: true,
            label: 'Playback position',
            value: '${DurationFormat.playhead(shown, widget.duration)} of ${DurationFormat.length(widget.duration)}',
            increasedValue: DurationFormat.clock(shown + const Duration(seconds: 5)),
            decreasedValue: DurationFormat.clock(shown - const Duration(seconds: 5)),
            onIncrease: () => _step(5),
            onDecrease: () => _step(-5),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => _seekFraction(_fractionAt(d.localPosition, width)),
              onHorizontalDragStart: (d) =>
                  setState(() => _dragFraction = _fractionAt(d.localPosition, width)),
              onHorizontalDragUpdate: (d) =>
                  setState(() => _dragFraction = _fractionAt(d.localPosition, width)),
              onHorizontalDragEnd: (_) {
                final f = _dragFraction;
                setState(() => _dragFraction = null);
                if (f != null) _seekFraction(f);
              },
              onHorizontalDragCancel: () => setState(() => _dragFraction = null),
              child: RepaintBoundary(
                child: CustomPaint(
                  size: Size(width, widget.height),
                  painter: _WaveformPainter(
                    bars: widget.bars,
                    played: played,
                    unplayed: holo.textSubtle.withValues(alpha: .45),
                    gradient: holo.accentGradient,
                    accentInk: holo.accentInk,
                    playhead: holo.accentInk,
                  ),
                ),
              ),
            ),
          );
        },
      );
    });
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.bars,
    required this.played,
    required this.unplayed,
    required this.gradient,
    required this.accentInk,
    required this.playhead,
  });

  final List<double> bars;
  final double played;
  final Color unplayed;
  final LinearGradient gradient;
  final Color accentInk;
  final Color playhead;

  static const double barW = 3;
  static const double minH = 8;
  static const double varH = 48;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    final n = bars.length;
    final step = size.width / n;
    final cy = size.height / 2;
    final x = played * size.width;

    // Played bars: the accent gradient pulled 45 % toward accentText.
    final playedColors = gradient.colors.map((c) => Color.lerp(c, accentInk, .45)!).toList();
    final playedPaint = Paint()
      ..shader = LinearGradient(colors: playedColors, stops: gradient.stops)
          .createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    final unplayedPaint = Paint()..color = unplayed;

    for (var i = 0; i < n; i++) {
      final h = minH + bars[i] * varH;
      final left = i * step + (step - barW) / 2;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, cy - h / 2, barW, h),
        const Radius.circular(1.5),
      );
      canvas.drawRRect(rect, left + barW / 2 <= x ? playedPaint : unplayedPaint);
    }

    // Playhead (`.scrub-head`): a 2 px line inset 2 px top and bottom, with
    // its 12 px dot at the top (`::after` top −4 px → centre on the line's top).
    final headPaint = Paint()..color = playhead;
    canvas.drawRect(Rect.fromLTWH(x - 1, 2, 2, size.height - 4), headPaint);
    canvas.drawCircle(Offset(x, 4), 6, headPaint);
  }

  @override
  bool shouldRepaint(_WaveformPainter old) =>
      old.played != played ||
      old.bars != bars ||
      old.unplayed != unplayed ||
      old.gradient != gradient ||
      old.playhead != playhead;
}
