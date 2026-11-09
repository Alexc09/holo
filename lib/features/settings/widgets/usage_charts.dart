// Usage page charts: recorded time as bars (days / weeks / months, grow-in
// unless reduced motion) and the By provider / By task bars (static).

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import 'settings_kit.dart';

/// How the recorded-time chart groups recordings into bars.
enum TimeBucketSize { day, week, month }

/// One bar: the first day it covers and the minutes recorded in it.
typedef TimeBucket = ({DateTime start, int minutes});

/// Whole calendar days from [a] to [b] (both local midnights), counted in UTC
/// so a DST change can't make a day 23 or 25 hours long.
int _daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

/// Groups [recordings] (start time, length) into bars for the period that
/// ends on [today] (a local midnight). [days] 7 or 30 gives one bar per
/// calendar day; null (all time) gives days for up to a month of history
/// (at least 7 bars), Monday-first weeks up to 26 weeks, and months beyond.
/// Recordings outside the range are ignored.
({TimeBucketSize size, List<TimeBucket> buckets}) bucketRecorded(
  List<(DateTime, Duration)> recordings, {
  required int? days,
  required DateTime today,
}) {
  DateTime dayOf(DateTime t) => DateTime(t.year, t.month, t.day);
  var size = TimeBucketSize.day;
  DateTime first;
  if (days != null) {
    first = DateTime(today.year, today.month, today.day - (days - 1));
  } else {
    var earliest = today;
    for (final r in recordings) {
      final d = dayOf(r.$1);
      if (d.isBefore(earliest)) earliest = d;
    }
    final span = _daysBetween(earliest, today) + 1;
    if (span <= 31) {
      first = span < 7 ? DateTime(today.year, today.month, today.day - 6) : earliest;
    } else if (span <= 26 * 7) {
      size = TimeBucketSize.week;
      first = DateTime(earliest.year, earliest.month, earliest.day - (earliest.weekday - 1));
    } else {
      size = TimeBucketSize.month;
      first = DateTime(earliest.year, earliest.month);
    }
  }
  final starts = <DateTime>[];
  for (var s = first; !s.isAfter(today);) {
    starts.add(s);
    s = switch (size) {
      TimeBucketSize.day => DateTime(s.year, s.month, s.day + 1),
      TimeBucketSize.week => DateTime(s.year, s.month, s.day + 7),
      TimeBucketSize.month => DateTime(s.year, s.month + 1),
    };
  }
  final ms = List<int>.filled(starts.length, 0);
  for (final (at, length) in recordings) {
    final d = dayOf(at);
    final i = switch (size) {
      TimeBucketSize.day => _daysBetween(first, d),
      TimeBucketSize.week => _daysBetween(first, d) ~/ 7,
      TimeBucketSize.month => (d.year - first.year) * 12 + d.month - first.month,
    };
    if (d.isBefore(first) || i < 0 || i >= ms.length) continue;
    ms[i] += length.inMilliseconds;
  }
  return (
    size: size,
    buckets: [for (var i = 0; i < starts.length; i++) (start: starts[i], minutes: (ms[i] / 60000).round())],
  );
}

/// "4 h 12 min" / "38 min" / "<1 min" / "0 min" / "1,204 h".
String formatRecorded(Duration d) {
  if (d <= Duration.zero) return '0 min';
  final total = (d.inSeconds / 60).round();
  if (total == 0) return '<1 min';
  final h = total ~/ 60, m = total % 60;
  final hours = NumberFormat.decimalPattern('en_US').format(h);
  if (h == 0) return '$m min';
  return m == 0 ? '$hours h' : '$hours h $m min';
}

/// Chart label for a bucket size: "Minutes recorded" / "Hours recorded per week" / … per month.
String recordedChartLabel(TimeBucketSize size) => switch (size) {
  TimeBucketSize.day => 'Minutes recorded',
  TimeBucketSize.week => 'Hours recorded per week',
  TimeBucketSize.month => 'Hours recorded per month',
};

/// Recorded time as bars (days, weeks or months), the accent gradient running
/// up the chart. The peak bar is full strength with its value above it; the
/// rest sit at 45 %. Empty buckets show a 2 px stub so the baseline reads.
/// Axis labels thin out (anchored on the newest bar) until they fit, at any
/// text size. Bars grow in over 300 ms on open and on a period change (give
/// the widget a new key); with reduced motion they're simply there.
class RecordedChart extends StatelessWidget {
  const RecordedChart({super.key, required this.size, required this.buckets, required this.today});
  final TimeBucketSize size;
  final List<TimeBucket> buckets;
  final DateTime today;

  static const double barsHeight = 80;

  String _axisLabel(int i) {
    final d = buckets[i].start;
    if (size == TimeBucketSize.day && buckets.length <= 7) return 'SMTWTFS'[d.weekday % 7];
    if (size == TimeBucketSize.month) {
      final m = DateFormat('MMM', 'en_US').format(d);
      return d.year == today.year ? m : "$m '${d.year % 100}";
    }
    return DateFormat('MMM d', 'en_US').format(d);
  }

  String _spokenLabel(int i) {
    final d = buckets[i].start;
    return switch (size) {
      TimeBucketSize.day => DateFormat('EEEE, MMMM d', 'en_US').format(d),
      TimeBucketSize.week => 'Week of ${DateFormat('MMMM d', 'en_US').format(d)}',
      TimeBucketSize.month => DateFormat('MMMM y', 'en_US').format(d),
    };
  }

  List<int> get _strides => switch (size) {
    TimeBucketSize.day => buckets.length <= 7 ? const [1] : const [1, 7, 14, 28],
    TimeBucketSize.week => const [1, 2, 4, 8, 13, 26],
    TimeBucketSize.month => const [1, 2, 3, 6, 12, 24, 60],
  };

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final n = buckets.length;
    if (n == 0) return const SizedBox.shrink();
    final values = [for (final b in buckets) b.minutes];
    final top = values.reduce(math.max);
    int? peak;
    if (top > 0) peak = values.lastIndexOf(top);
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    final axisStyle = h.textStyles.caption.copyWith(fontSize: 11, fontWeight: FontWeight.w600, color: h.textSubtle);
    final peakStyle = h.textStyles.caption.copyWith(
      fontWeight: FontWeight.w600,
      color: h.text,
      fontFeatures: HoloFonts.tabular,
    );
    Size measure(String s, TextStyle st) {
      final tp = TextPainter(
        text: TextSpan(text: s, style: st),
        textDirection: dir,
        textScaler: scaler,
      )..layout();
      final r = tp.size;
      tp.dispose();
      return r;
    }

    final labels = [for (var i = 0; i < n; i++) _axisLabel(i)];
    final labelSizes = [for (final l in labels) measure(l, axisStyle)];
    final widest = labelSizes.map((s) => s.width).reduce(math.max);
    final axisHeight = labelSizes.first.height;
    final peakText = peak == null ? null : formatRecorded(Duration(minutes: top));
    final peakSize = peakText == null ? Size.zero : measure(peakText, peakStyle);
    final reduce = context.reduceMotion;
    final spoken = [
      for (var i = 0; i < n; i++)
        if (values[i] > 0) '${_spokenLabel(i)}: ${formatRecorded(Duration(minutes: values[i]))}',
    ];

    return Semantics(
      container: true,
      label:
          '${recordedChartLabel(size)}. ${spoken.isEmpty ? 'Nothing recorded.' : '${spoken.join('; ')}. Nothing on the other ${switch (size) {
                  TimeBucketSize.day => 'days',
                  TimeBucketSize.week => 'weeks',
                  TimeBucketSize.month => 'months',
                }}.'}',
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, c) {
            final w = c.maxWidth;
            final slot = w / n;
            final stride = _strides.firstWhere((k) => k * slot >= widest + 6, orElse: () => n);
            double left(double center, double width) => (center - width / 2).clamp(0.0, math.max(0.0, w - width));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: peakSize.height + 4,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      if (peak != null)
                        Positioned(
                          left: left(slot * (peak + .5), peakSize.width),
                          top: 0,
                          child: Text(peakText!, style: peakStyle, maxLines: 1, softWrap: false),
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  height: barsHeight,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: reduce ? 1 : 0, end: 1),
                    duration: reduce ? Duration.zero : HoloMotion.m,
                    curve: HoloMotion.out,
                    builder: (context, t, _) => CustomPaint(
                      size: Size.infinite,
                      painter: RecordedBarsPainter(
                        values: values,
                        peak: peak,
                        stops: h.palette.gradientAccent,
                        stub: h.line,
                        progress: t,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: axisHeight,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (var i = n - 1; i >= 0; i -= stride)
                        Positioned(
                          left: left(slot * (i + .5), labelSizes[i].width),
                          top: 0,
                          child: Text(
                            labels[i],
                            maxLines: 1,
                            softWrap: false,
                            style: i == n - 1 && size == TimeBucketSize.day && n <= 7
                                ? axisStyle.copyWith(color: h.text)
                                : axisStyle,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class RecordedBarsPainter extends CustomPainter {
  RecordedBarsPainter({
    required this.values,
    required this.peak,
    required this.stops,
    required this.stub,
    this.progress = 1,
  });

  final List<int> values;
  final int? peak;
  final List<Color> stops;
  final Color stub;

  /// 0 → 1 grow-in.
  final double progress;

  /// Bar rects for [size]: centred in equal slots, at most 28 wide, a
  /// non-zero value at least 3 tall; null for an empty bucket.
  static List<Rect?> barsFor(List<int> values, Size size, {double progress = 1}) {
    final n = values.length;
    if (n == 0) return const [];
    final top = values.fold<int>(0, math.max);
    final slot = size.width / n;
    final bw = math.min(28.0, math.max(1.0, slot * .62));
    return [
      for (var i = 0; i < n; i++)
        if (values[i] <= 0 || top == 0)
          null
        else
          () {
            final full = math.max(3.0, values[i] / top * size.height);
            final hgt = full * progress;
            final x = slot * i + (slot - bw) / 2;
            return Rect.fromLTWH(x, size.height - hgt, bw, hgt);
          }(),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rects = barsFor(values, size, progress: progress);
    final shader = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: stops.length > 1 ? stops : [stops.first, stops.first],
    ).createShader(Offset.zero & size);
    final slot = size.width / values.length;
    final bw = math.min(28.0, math.max(1.0, slot * .62));
    final radius = math.min(bw / 2, 4.0);
    for (var i = 0; i < rects.length; i++) {
      final r = rects[i];
      if (r == null) {
        final x = slot * i + (slot - bw) / 2;
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x, size.height - 2, bw, 2), const Radius.circular(1)),
          Paint()..color = stub,
        );
        continue;
      }
      final paint = Paint()
        ..shader = shader
        ..color = Color.fromRGBO(0, 0, 0, i == peak ? 1 : .45);
      canvas.drawRRect(
        RRect.fromRectAndCorners(r, topLeft: Radius.circular(radius), topRight: Radius.circular(radius)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(RecordedBarsPainter old) =>
      old.progress != progress ||
      old.peak != peak ||
      old.stub != stub ||
      old.stops != stops ||
      !_same(old.values, values);

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// One bar of the By provider / By task chart.
typedef UsageBar = ({String label, double value});

/// Rows 48 apart: label and value on top, a 10 px track (radius 5) below,
/// bar = accentInk → (accentInk 62 % + acc-3); a non-zero value gets ≥ 4 px.
class UsageBars extends StatelessWidget {
  const UsageBars({super.key, required this.rows, required this.semanticLabel});
  final List<UsageBar> rows;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final max = rows.fold<double>(0.0001, (m, r) => math.max(m, r.value));
    final acc3 = h.palette.gradientAccent.length > 2 ? h.palette.gradientAccent[2] : h.accentInk;
    final end = Color.lerp(acc3, h.accentInk, .62)!;
    final style = h.textStyles.secondary.copyWith(color: h.text);
    return Semantics(
      label: '$semanticLabel: ${rows.map((r) => '${r.label} ${holoMoney(r.value)}').join(', ')}',
      container: true,
      child: ExcludeSemantics(
        child: Column(
          children: [
            for (final r in rows)
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: HoloSpace.s2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Same line when both fit; the amount wraps under the
                      // label otherwise (never truncated).
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: HoloSpace.s3,
                        children: [
                          Text(r.label, style: style),
                          Text(
                            holoMoney(r.value),
                            style: style.copyWith(fontWeight: FontWeight.w600, fontFeatures: HoloFonts.tabular),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      LayoutBuilder(
                        builder: (context, c) {
                          final w = r.value <= 0 ? 0.0 : math.max(4.0, r.value / max * c.maxWidth);
                          return Container(
                            height: 10,
                            alignment: Alignment.centerLeft,
                            decoration: BoxDecoration(color: h.raised, borderRadius: BorderRadius.circular(5)),
                            child: w <= 0
                                ? null
                                : Container(
                                    width: w,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(5),
                                      gradient: LinearGradient(colors: [h.accentInk, end]),
                                    ),
                                  ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
