import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/physics.dart';

import '../theme/holo_motion.dart';

/// A [HoloSpring] squeezed into a [Curve], for implicit widgets
/// (`AnimatedContainer`, `AnimatedSize`, …) that only take a curve and a
/// duration.
///
/// Use it for discrete, tap-triggered changes such as the tray height between
/// steps. It is NOT interruptible with velocity: for a sheet, drag or swipe use
/// `SpringValue` on an unbounded controller in pixels.
///
/// The curve samples the spring over t ∈ [0, 1] scaled to [duration], so it
/// looks like the real spring when [duration] ≈ [recommendedDuration]
/// (1.2 × response). The leftover at t = 1 is corrected out linearly, so
/// `transform(0) == 0` and `transform(1) == 1` exactly.
class SpringCurve extends Curve {
  SpringCurve(this.spring, this.duration)
      : _simulation = SpringSimulation(
          SpringDescription.withDampingRatio(
            mass: 1,
            stiffness: math.pow(2 * math.pi / spring.response, 2).toDouble() *
                math.pow(duration.inMicroseconds / Duration.microsecondsPerSecond, 2).toDouble(),
            ratio: math.max(0.05, 1 - spring.bounce),
          ),
          0,
          1,
          0,
        ) {
    _residual = 1 - _simulation.x(1);
  }

  final HoloSpring spring;

  /// The duration the implicit widget is given.
  final Duration duration;

  final SpringSimulation _simulation;
  late final double _residual;

  /// 1.2 × response: long enough for a critically damped spring to settle to
  /// about 0.5 %.
  static Duration recommendedDuration(HoloSpring spring) =>
      Duration(microseconds: (spring.response * 1.2 * Duration.microsecondsPerSecond).round());

  @override
  double transformInternal(double t) => _simulation.x(t) + _residual * t;
}
