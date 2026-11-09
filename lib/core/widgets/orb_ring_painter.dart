import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../theme/holo_theme_ext.dart';

/// The recorder's one live level signal.
///
/// Feed it the raw mic amplitude (0..1, about every 120 ms) with [addSample].
/// It smooths that into [value] on ONE ticker, time-based and asymmetric like
/// a level meter (attack τ 50 ms, release τ 150 ms), so it moves the same at
/// 60 Hz and 120 Hz. Everything that echoes the voice reads [value]:
/// the ring ([OrbRing] / [OrbRingPainter]), the orb swell ([orbScale]) and
/// the Pause-button ring ([pauseRingScale]). They stay in step and cost one
/// ticker.
///
/// It also keeps the 56 bar heights for the ring in a fixed-length
/// [Float32List] (never resized):
/// height = rest + smoothed level × a seeded per-bar profile × a small
/// per-sample jitter. No rolling history goes round the ring (that reads as
/// rotation).
///
/// Paused: the level goes to 0, the bars settle to [rest] and dim to 35 %, then
/// the ticker stops. The ticker also stops by itself whenever everything has
/// settled (silence), and restarts on the next sample.
///
/// Reduced motion does not change any of this: the level is live data.
/// Only the orb swell and the Pause-ring scale turn off (pass
/// `reduceMotion` to the scale helpers).
///
/// `vsync` should be the recorder sheet's `TickerProviderStateMixin`, so the
/// ticker is muted with the route.
class RecorderLevel extends ChangeNotifier implements ValueListenable<double> {
  RecorderLevel({
    required TickerProvider vsync,
    this.barCount = 56,
    int seed = 7,
    this.attack = const Duration(milliseconds: 50),
    this.release = const Duration(milliseconds: 150),
  })  : assert(barCount > 0),
        _bars = Float32List(barCount),
        _profile = Float32List(barCount),
        _jitter = Float32List(barCount),
        _jitterTarget = Float32List(barCount),
        _random = math.Random(seed) {
    for (var i = 0; i < barCount; i++) {
      _profile[i] = 0.55 + 0.45 * _random.nextDouble();
      _bars[i] = rest;
    }
    _ticker = vsync.createTicker(_onTick);
  }

  /// Bars in the ring (the design uses 56).
  final int barCount;

  /// Smoothing time constant while the level rises.
  final Duration attack;

  /// Smoothing time constant while the level falls.
  final Duration release;

  /// Height of a bar at silence / paused (fraction of the bar length).
  static const double rest = 0.08;

  /// Ring opacity while paused (`#recorder.is-paused .rec-ring i`).
  static const double pausedOpacity = 0.35;

  /// How much a bar varies around its profile per sample (±).
  static const double jitterAmount = 0.35;

  static const double _jitterTau = 0.06; // s
  static const double _dimTau = 0.1; // s: ~300 ms to settle, like the CSS --dur-m fade
  static const double _epsilon = 1e-3;

  final Float32List _bars;
  final Float32List _profile;
  final Float32List _jitter;
  final Float32List _jitterTarget;
  final math.Random _random;
  late final Ticker _ticker;

  double _value = 0;
  double _target = 0;
  double _dim = 0;
  bool _paused = false;
  Duration _lastTick = Duration.zero;
  bool _disposed = false;

  /// The smoothed level, 0..1.
  @override
  double get value => _value;

  /// Bar heights, 0..1 of the bar length (at least [rest]). Read only; the
  /// list is reused every frame.
  Float32List get bars => _bars;

  /// 0 live … 1 paused: how far the ring has dimmed toward [pausedOpacity].
  double get dim => _dim;

  bool get paused => _paused;

  /// Pausing settles the bars to [rest] and dims the ring; resuming lets the
  /// next samples drive it again.
  set paused(bool value) {
    if (_paused == value) return;
    _paused = value;
    if (value) _target = 0;
    _wake();
  }

  /// A new mic amplitude (0..1). Ignored while [paused].
  void addSample(double amplitude) {
    if (_paused || _disposed) return;
    _target = amplitude.isNaN ? 0 : amplitude.clamp(0.0, 1.0);
    for (var i = 0; i < barCount; i++) {
      _jitterTarget[i] = _random.nextDouble() * 2 - 1;
    }
    _wake();
  }

  /// Back to silence at once (a new recording).
  void reset() {
    _value = 0;
    _target = 0;
    _dim = _paused ? 1 : 0;
    for (var i = 0; i < barCount; i++) {
      _jitter[i] = 0;
      _jitterTarget[i] = 0;
      _bars[i] = rest;
    }
    _ticker.stop();
    notifyListeners();
  }

  /// One time-based smoothing step: `v += (target − v)·(1 − e^(−dt/τ))`.
  /// Frame-rate independent (two 8 ms steps == one 16 ms step).
  static double smooth(double current, double target, double dtSeconds, double tauSeconds) {
    if (dtSeconds <= 0) return current;
    if (tauSeconds <= 0) return target;
    return current + (target - current) * (1 - math.exp(-dtSeconds / tauSeconds));
  }

  /// [smooth] with the meter's asymmetry: [attack] τ when rising, [release]
  /// τ when falling.
  static double smoothLevel(
    double current,
    double target,
    double dtSeconds, {
    Duration attack = const Duration(milliseconds: 50),
    Duration release = const Duration(milliseconds: 150),
  }) {
    final tau = (target > current ? attack : release).inMicroseconds / 1e6;
    return smooth(current, target, dtSeconds, tau);
  }

  /// Bar height for a smoothed [level], a bar's [profile] (0..1) and its
  /// current [jitter] (−1..1).
  static double barHeight(double level, double profile, double jitter) {
    final h = level * profile * (1 + jitterAmount * jitter);
    return rest + (1 - rest) * h.clamp(0.0, 1.0);
  }

  /// Orb swell for a smoothed [level] (`.92 + min(1, lvl·1.4)·.1`,
  /// .9 paused). Under reduced motion the orb holds its static base
  /// of .92 (paused too), so it never changes size.
  static const double orbRestScale = 0.92;

  static double orbScale(double level, {bool paused = false, bool reduceMotion = false}) {
    if (reduceMotion) return orbRestScale;
    if (paused) return 0.9;
    return 0.92 + math.min(1.0, level * 1.4) * 0.1;
  }

  /// Pause-button ring scale (`1 + min(1, lvl·1.4)·.16`). 1 when
  /// paused or under reduced motion. If the recorder feels busy on the
  /// phone, this echo is the first to cut.
  static double pauseRingScale(double level, {bool paused = false, bool reduceMotion = false}) {
    if (paused || reduceMotion) return 1;
    return 1 + math.min(1.0, level * 1.4) * 0.16;
  }

  void _wake() {
    if (_disposed || _ticker.isActive) return;
    _lastTick = Duration.zero;
    _ticker.start();
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dt <= 0) return;
    step(dt);
  }

  /// Advances the smoothing by [dtSeconds] and notifies. The ticker calls
  /// this; tests can call it directly.
  @visibleForTesting
  void step(double dtSeconds) {
    _value = smoothLevel(_value, _target, dtSeconds, attack: attack, release: release);
    _dim = smooth(_dim, _paused ? 1 : 0, dtSeconds, _dimTau);
    var settled = (_value - _target).abs() < _epsilon && (_dim - (_paused ? 1 : 0)).abs() < _epsilon;
    for (var i = 0; i < barCount; i++) {
      final jt = _paused ? 0.0 : _jitterTarget[i];
      final j = smooth(_jitter[i], jt, dtSeconds, _jitterTau);
      _jitter[i] = j;
      if ((j - jt).abs() >= _epsilon) settled = false;
      _bars[i] = barHeight(_value, _profile[i], j);
    }
    if (settled) {
      _value = _target;
      _dim = _paused ? 1 : 0;
      for (var i = 0; i < barCount; i++) {
        _bars[i] = barHeight(_value, _profile[i], _jitter[i]);
      }
      _ticker.stop();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker.dispose();
    super.dispose();
  }
}

/// Paints the 56 radial bars around the record orb.
/// Each bar sits on a spoke, starts [gap] outside
/// the orb (so it never crosses it, even at the orb's largest swell) and grows
/// outward by `bars[i] × barLength`.
///
/// Repaints only when [level] notifies (`repaint:`), with no per-frame
/// allocation beyond the colour: the spoke vectors and the line buffer are
/// built once, and all bars go out in ONE `drawRawPoints(PointMode.lines)`
/// with a round-cap paint.
class OrbRingPainter extends CustomPainter {
  OrbRingPainter({
    required this.level,
    required this.color,
    this.orbDiameter = OrbRing.orbLarge,
    this.gap = OrbRing.gapLarge,
    this.barLength = OrbRing.barLengthLarge,
    this.barWidth = 2.5,
  })  : _unit = _spokes(level.barCount),
        _points = Float32List(level.barCount * 4),
        _paint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = barWidth,
        super(repaint: level);

  final RecorderLevel level;
  final Color color;
  final double orbDiameter;
  final double gap;
  final double barLength;
  final double barWidth;

  final Float32List _unit; // cos, sin per bar (bar 0 points up, clockwise)
  final Float32List _points;
  final Paint _paint;

  static final Map<int, Float32List> _spokeCache = {};

  static Float32List _spokes(int n) => _spokeCache.putIfAbsent(n, () {
        final u = Float32List(n * 2);
        for (var i = 0; i < n; i++) {
          final a = -math.pi / 2 + i * 2 * math.pi / n;
          u[i * 2] = math.cos(a);
          u[i * 2 + 1] = math.sin(a);
        }
        return u;
      });

  /// The square box the ring needs: orb + gap + bar on both sides.
  static double extentFor(double orbDiameter, double gap, double barLength) =>
      orbDiameter + 2 * (gap + barLength);

  @override
  void paint(Canvas canvas, Size size) {
    final bars = level.bars;
    final n = bars.length;
    final cx = size.width / 2, cy = size.height / 2;
    // Round caps add half the width at each end; inset so a bar's visible
    // length matches the CSS bar (border-radius inside its own box).
    final half = barWidth / 2;
    final r0 = orbDiameter / 2 + gap + half;
    for (var i = 0; i < n; i++) {
      final ux = _unit[i * 2], uy = _unit[i * 2 + 1];
      final r1 = math.max(r0, orbDiameter / 2 + gap + bars[i] * barLength - half);
      final o = i * 4;
      _points[o] = cx + ux * r0;
      _points[o + 1] = cy + uy * r0;
      _points[o + 2] = cx + ux * r1;
      _points[o + 3] = cy + uy * r1;
    }
    final opacity = 1 - (1 - RecorderLevel.pausedOpacity) * level.dim;
    _paint.color = color.withValues(alpha: color.a * opacity);
    canvas.drawRawPoints(ui.PointMode.lines, _points, _paint);
  }

  @override
  bool shouldRepaint(OrbRingPainter old) =>
      old.level != level ||
      old.color != color ||
      old.orbDiameter != orbDiameter ||
      old.gap != gap ||
      old.barLength != barLength ||
      old.barWidth != barWidth;
}

/// The ring as a widget: a fixed square box with the bars in a
/// [RepaintBoundary], and the orb ([child], built by the recorder) centred
/// underneath them.
///
/// Sizes from the design: [orbLarge]/[gapLarge]/[barLengthLarge]
/// (112 / 10 / 26) on normal phones, the `Small` set (92 / 8 / 20) on short
/// screens. The full-screen recorder scales the whole thing with a
/// `Transform` (orb ×1.5), so don't change these per frame.
///
/// Colour defaults to `color-mix(text 62 %, accent-ink)`.
class OrbRing extends StatelessWidget {
  const OrbRing({
    super.key,
    required this.level,
    this.orbDiameter = orbLarge,
    this.gap = gapLarge,
    this.barLength = barLengthLarge,
    this.color,
    this.child,
  });

  static const double orbLarge = 112, gapLarge = 10, barLengthLarge = 26;
  static const double orbSmall = 92, gapSmall = 8, barLengthSmall = 20;

  final RecorderLevel level;
  final double orbDiameter;
  final double gap;
  final double barLength;
  final Color? color;

  /// The orb, laid out at [orbDiameter] in the centre.
  final Widget? child;

  /// The design's bar colour for a theme.
  static Color defaultColor(HoloTheme t) => Color.lerp(t.accentInk, t.text, 0.62)!;

  @override
  Widget build(BuildContext context) {
    final extent = OrbRingPainter.extentFor(orbDiameter, gap, barLength);
    return SizedBox.square(
      dimension: extent,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (child != null) SizedBox.square(dimension: orbDiameter, child: child),
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: OrbRingPainter(
                  level: level,
                  color: color ?? defaultColor(context.holo),
                  orbDiameter: orbDiameter,
                  gap: gap,
                  barLength: barLength,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
