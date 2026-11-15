// Usage page charts: recorded time as bars (days / weeks / months, grow-in
// unless reduced motion) and the By provider / By task bars, plus the motion
// helpers the page uses when the period changes (TweenedValue, FadeSwap).
//
// Period change (user, 2026-11-10: "abrupt, like the whole page re-renders"):
// numbers and bars MORPH to the new values over HoloMotion.m (300 ms) with
// HoloMotion.inOut (on-screen change of value, so ease-in-out); words that
// change cross-fade over HoloMotion.s (220 ms) ease-out. Everything retargets
// from where it is, so quick taps never queue. Reduced motion: instant.

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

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

/// How long every number and bar on the usage page takes to morph to a new
/// period's value: 300 ms, or nothing under reduced motion.
Duration usageMorphDuration(BuildContext context) => context.reduceMotion ? Duration.zero : HoloMotion.m;

/// Shows [value] eased from its previous value (300 ms, HoloMotion.inOut). A
/// new value mid-way retargets from where the number is, so quick period taps
/// never queue. No animation on first build or under reduced motion.
class TweenedValue extends StatelessWidget {
  const TweenedValue({super.key, required this.value, required this.builder});
  final double value;
  final Widget Function(BuildContext context, double value) builder;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween<double>(end: value),
    duration: usageMorphDuration(context),
    curve: HoloMotion.inOut,
    builder: (context, v, _) => builder(context, v),
  );
}

/// Eases [child]'s height to its new size over the morph (300 ms
/// HoloMotion.inOut, top-anchored). Reduced motion: the height just changes
/// (AnimatedSize asserts at a zero duration, so it isn't used at all).
class MorphSize extends StatelessWidget {
  const MorphSize({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => context.reduceMotion
      ? child
      : AnimatedSize(duration: HoloMotion.m, curve: HoloMotion.inOut, alignment: Alignment.topCenter, child: child);
}

/// Cross-fades to a [child] with a new key (220 ms ease-out; instant under
/// reduced motion). The leaving child is laid over the slot and takes no
/// space, so the new child sizes the slot at once (an AnimatedSize around it
/// eases the height). [fill]: the leaving child keeps the slot's width (text
/// that wraps); otherwise its own width (a one-line label).
class FadeSwap extends StatelessWidget {
  const FadeSwap({super.key, required this.child, this.fill = true});
  final Widget child;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final dir = Directionality.of(context);
    return AnimatedSwitcher(
      duration: context.reduceMotion ? Duration.zero : HoloMotion.s,
      switchInCurve: HoloMotion.out,
      switchOutCurve: HoloMotion.out,
      transitionBuilder: (child, a) => FadeTransition(opacity: a, child: child),
      // Every child sits in a Positioned carrying its entry's key, so it keeps
      // its element (and state) when it turns from current to leaving. An
      // all-null Positioned is not positioned: the current child sizes the slot.
      layoutBuilder: (current, previous) => Stack(
        clipBehavior: Clip.none,
        alignment: AlignmentDirectional.topStart,
        children: [
          for (final p in previous)
            fill
                ? Positioned(key: p.key, top: 0, left: 0, right: 0, child: p)
                : Positioned.directional(key: p.key, textDirection: dir, top: 0, start: 0, child: p),
          if (current != null) Positioned(key: current.key, child: current),
        ],
      ),
      child: child,
    );
  }
}

/// Recorded time as bars (days, weeks or months), the accent gradient running
/// up the chart. The peak bar is full strength with its value above it; the
/// rest sit at 45 %. Empty buckets show a 2 px stub so the baseline reads.
/// Axis labels thin out (anchored on the newest bar) until they fit, at any
/// text size. Bars grow in over 300 ms on open. New data (another period)
/// MORPHS the chart: a bar for the same day / week / month slides and resizes
/// into its new slot, new bars grow from the baseline, gone ones sink and
/// fade, the peak label slides and counts to its new value, and the axis
/// labels cross-fade (300 ms HoloMotion.inOut, retargeted from wherever the
/// bars are when another change lands). Reduced motion: simply there.
class RecordedChart extends StatefulWidget {
  const RecordedChart({super.key, required this.size, required this.buckets, required this.today});
  final TimeBucketSize size;
  final List<TimeBucket> buckets;
  final DateTime today;

  static const double barsHeight = 80;

  @override
  State<RecordedChart> createState() => _RecordedChartState();
}

/// One bar as drawn: its rect, the gradient fill's strength (1 peak, .45 the
/// rest, 0 none) and the empty-bucket stub's strength.
@immutable
class RecordedBar {
  const RecordedBar(this.rect, this.fill, this.stub);
  final Rect rect;
  final double fill;
  final double stub;

  /// Flat on the baseline, same fill: where an arriving bar grows from.
  RecordedBar get flat => RecordedBar(Rect.fromLTWH(rect.left, rect.bottom, rect.width, 0), fill, 0);

  /// Flat and clear: where a leaving bar goes.
  RecordedBar get gone => RecordedBar(Rect.fromLTWH(rect.left, rect.bottom, rect.width, 0), 0, 0);

  static RecordedBar lerp(RecordedBar a, RecordedBar b, double t) =>
      RecordedBar(Rect.lerp(a.rect, b.rect, t)!, lerpDouble(a.fill, b.fill, t)!, lerpDouble(a.stub, b.stub, t)!);
}

typedef _BarKey = (TimeBucketSize, DateTime);
typedef _Peak = ({double center, double minutes, double opacity});

_Peak _lerpPeak(_Peak a, _Peak b, double t) => (
  center: lerpDouble(a.center, b.center, t)!,
  minutes: lerpDouble(a.minutes, b.minutes, t)!,
  opacity: lerpDouble(a.opacity, b.opacity, t)!,
);

class _RecordedChartState extends State<RecordedChart> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: HoloMotion.m);
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: HoloMotion.inOut);

  /// The bars area at the last layout; bars are laid out in its pixels.
  Size? _area;

  /// The running morph: each bucket's bar (from, to).
  Map<_BarKey, (RecordedBar, RecordedBar)> _bars = const {};
  List<(RecordedBar, RecordedBar)> _pairs = const [];
  _Peak? _peakFrom, _peakTo;
  bool _started = false;

  List<int> get _values => [for (final b in widget.buckets) b.minutes];

  int? get _peak {
    final values = _values;
    if (values.isEmpty) return null;
    final top = values.reduce(math.max);
    return top > 0 ? values.lastIndexOf(top) : null;
  }

  /// Every bar of the current data, laid out in [area].
  Map<_BarKey, RecordedBar> _layout(Size area) {
    final values = _values;
    final n = values.length;
    if (n == 0) return const {};
    final rects = RecordedBarsPainter.barsFor(values, area);
    final peak = _peak;
    final slot = area.width / n;
    final bw = math.min(28.0, math.max(1.0, slot * .62));
    return {
      for (var i = 0; i < n; i++)
        (widget.size, widget.buckets[i].start): switch (rects[i]) {
          null => RecordedBar(Rect.fromLTWH(slot * i + (slot - bw) / 2, area.height - 2, bw, 2), 0, 1),
          final r => RecordedBar(r, i == peak ? 1 : .45, 0),
        },
    };
  }

  _Peak? _peakIn(Size area) {
    final peak = _peak;
    if (peak == null) return null;
    return (
      center: area.width / widget.buckets.length * (peak + .5),
      minutes: widget.buckets[peak].minutes.toDouble(),
      opacity: 1.0,
    );
  }

  /// Sets the morph from what is on screen now (nothing if [fromEmpty]) to the
  /// current data in [area]; [snap] puts everything straight at the end.
  void _morphTo(Size area, {bool fromEmpty = false, bool snap = false}) {
    final t = _t.value;
    final now = <_BarKey, RecordedBar>{};
    if (!fromEmpty) {
      for (final MapEntry(:key, value: (a, b)) in _bars.entries) {
        final bar = RecordedBar.lerp(a, b, t);
        if (bar.rect.height > .01) now[key] = bar;
      }
    }
    final next = _layout(area);
    _bars = {
      for (final k in {...now.keys, ...next.keys})
        k: snap && next[k] != null ? (next[k]!, next[k]!) : (now[k] ?? next[k]!.flat, next[k] ?? now[k]!.gone),
    };
    _pairs = _bars.values.toList();

    final peakNow = fromEmpty || _peakFrom == null || _peakTo == null ? null : _lerpPeak(_peakFrom!, _peakTo!, t);
    final peakNext = _peakIn(area);
    // On open (or a resize) the label is simply there; later it slides and counts.
    if (fromEmpty || snap) {
      _peakFrom = _peakTo = peakNext;
    } else {
      _peakFrom = peakNow ?? (peakNext == null ? null : (center: peakNext.center, minutes: peakNext.minutes, opacity: 0.0));
      _peakTo = peakNext ?? (peakNow == null ? null : (center: peakNow.center, minutes: peakNow.minutes, opacity: 0.0));
    }
  }

  static bool _sameBuckets(List<TimeBucket> a, List<TimeBucket> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // Grow in on open: the first layout lays the bars out from flat.
    if (context.reduceMotion) {
      _c.value = 1;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(RecordedChart old) {
    super.didUpdateWidget(old);
    final area = _area;
    if (area == null || (old.size == widget.size && _sameBuckets(old.buckets, widget.buckets))) return;
    _morphTo(area);
    if (context.reduceMotion) {
      _c.value = 1;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  String _axisLabel(int i) {
    final d = widget.buckets[i].start;
    if (widget.size == TimeBucketSize.day && widget.buckets.length <= 7) return 'SMTWTFS'[d.weekday % 7];
    if (widget.size == TimeBucketSize.month) {
      final m = DateFormat('MMM', 'en_US').format(d);
      return d.year == widget.today.year ? m : "$m '${d.year % 100}";
    }
    return DateFormat('MMM d', 'en_US').format(d);
  }

  String _spokenLabel(int i) {
    final d = widget.buckets[i].start;
    return switch (widget.size) {
      TimeBucketSize.day => DateFormat('EEEE, MMMM d', 'en_US').format(d),
      TimeBucketSize.week => 'Week of ${DateFormat('MMMM d', 'en_US').format(d)}',
      TimeBucketSize.month => DateFormat('MMMM y', 'en_US').format(d),
    };
  }

  List<int> get _strides => switch (widget.size) {
    TimeBucketSize.day => widget.buckets.length <= 7 ? const [1] : const [1, 7, 14, 28],
    TimeBucketSize.week => const [1, 2, 4, 8, 13, 26],
    TimeBucketSize.month => const [1, 2, 3, 6, 12, 24, 60],
  };

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final size = widget.size;
    final n = widget.buckets.length;
    if (n == 0) return const SizedBox.shrink();
    final values = _values;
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
    // One line of the peak style, kept with or without a peak so nothing jumps.
    final peakRow = measure('0', peakStyle).height + 4;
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
            final area = Size(w, RecordedChart.barsHeight);
            if (area != _area) {
              // First layout: grow in from flat. A resize: straight to the end.
              final first = _area == null;
              _area = area;
              _morphTo(area, fromEmpty: first, snap: !first);
            }
            final slot = w / n;
            final stride = _strides.firstWhere((k) => k * slot >= widest + 6, orElse: () => n);
            double left(double center, double width) => (center - width / 2).clamp(0.0, math.max(0.0, w - width));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: peakRow,
                  child: AnimatedBuilder(
                    animation: _t,
                    builder: (context, _) {
                      final from = _peakFrom, to = _peakTo;
                      if (from == null || to == null) return const SizedBox.shrink();
                      final p = _lerpPeak(from, to, _t.value);
                      final text = formatRecorded(Duration(minutes: p.minutes.round()));
                      final width = measure(text, peakStyle).width;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: left(p.center, width),
                            top: 0,
                            child: Opacity(
                              opacity: p.opacity.clamp(0.0, 1.0),
                              child: Text(text, style: peakStyle, maxLines: 1, softWrap: false),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                SizedBox(
                  height: RecordedChart.barsHeight,
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: RecordedBarsPainter(bars: _pairs, t: _t, stops: h.palette.gradientAccent, stub: h.line),
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: axisHeight,
                  child: FadeSwap(
                    child: SizedBox(
                      key: ValueKey('${labels.join('|')}/$stride'),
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

/// Paints the recorded-time bars at [t] of their morph: each (from, to) pair
/// lerped, the fill as the accent gradient and empty buckets as a stub.
class RecordedBarsPainter extends CustomPainter {
  RecordedBarsPainter({required this.bars, required this.t, required this.stops, required this.stub})
    : super(repaint: t);

  final List<(RecordedBar, RecordedBar)> bars;
  final Animation<double> t;
  final List<Color> stops;
  final Color stub;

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
    final fill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: stops.length > 1 ? stops : [stops.first, stops.first],
      ).createShader(Offset.zero & size);
    final stubPaint = Paint();
    for (final (a, b) in bars) {
      final bar = RecordedBar.lerp(a, b, t.value);
      final r = bar.rect;
      if (r.height <= 0) continue;
      if (bar.stub > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(r, Radius.circular(math.min(1.0, r.height / 2))),
          stubPaint..color = stub.withValues(alpha: stub.a * bar.stub.clamp(0.0, 1.0)),
        );
      }
      if (bar.fill > 0) {
        final radius = Radius.circular(math.min(r.width / 2, 4.0));
        canvas.drawRRect(
          RRect.fromRectAndCorners(r, topLeft: radius, topRight: radius),
          fill..color = Color.fromRGBO(0, 0, 0, bar.fill.clamp(0.0, 1.0)),
        );
      }
    }
  }

  @override
  bool shouldRepaint(RecordedBarsPainter old) =>
      old.bars != bars || old.t != t || old.stub != stub || old.stops != stops;
}

/// One bar of the By provider / By task chart.
typedef UsageBar = ({String label, double value});

/// Rows 48 apart: label and value on top, a 10 px track (radius 5) below,
/// bar = accentInk → (accentInk 62 % + acc-3); a non-zero value gets ≥ 4 px.
class UsageBars extends StatelessWidget {
  const UsageBars({super.key, required this.rows, required this.semanticLabel, this.unknown = const {}});
  final List<UsageBar> rows;
  final String semanticLabel;

  /// Labels of rows that include requests with no price: their amount reads
  /// "Cost unknown" / "$x + unknown" ([holoCost]).
  final Set<String> unknown;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final max = rows.fold<double>(0.0001, (m, r) => math.max(m, r.value));
    final acc3 = h.palette.gradientAccent.length > 2 ? h.palette.gradientAccent[2] : h.accentInk;
    final end = Color.lerp(acc3, h.accentInk, .62)!;
    final style = h.textStyles.secondary.copyWith(color: h.text);
    return Semantics(
      label: '$semanticLabel: ${rows.map((r) => '${r.label} ${holoCost(r.value, unknown: unknown.contains(r.label))}').join(', ')}',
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
                      // A new period: the amount counts and the bar slides
                      // to the new value (TweenedValue).
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: HoloSpace.s3,
                        children: [
                          Text(r.label, style: style),
                          TweenedValue(
                            value: r.value,
                            builder: (context, v) => Text(
                              holoCost(v, unknown: unknown.contains(r.label)),
                              style: style.copyWith(fontWeight: FontWeight.w600, fontFeatures: HoloFonts.tabular),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      TweenedValue(
                        value: r.value <= 0 ? 0 : r.value / max,
                        builder: (context, f) => LayoutBuilder(
                          builder: (context, c) {
                            final w = f <= 0 ? 0.0 : math.max(4.0, f * c.maxWidth);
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
