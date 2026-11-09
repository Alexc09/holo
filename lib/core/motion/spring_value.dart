import 'package:flutter/animation.dart';
import 'package:flutter/physics.dart';

import '../theme/holo_motion.dart';

/// A single number driven by a [HoloSpring].
///
/// Every [to] starts from the value and velocity currently on screen, so a
/// press released mid-way, or a sheet grabbed while it is still settling,
/// carries on smoothly instead of jumping or restarting.
///
/// The value is unbounded (pixels, a 0..1 progress, a scale — whatever the
/// caller needs). Listen to [animation] in an `AnimatedBuilder`.
///
/// Reduced motion: pass `jump: context.reduceMotion` (see
/// `reduced_motion.dart`) and the value lands on the target immediately.
class SpringValue {
  SpringValue({
    required TickerProvider vsync,
    double initialValue = 0,
    this.spring = const HoloSpring(0.35),
  }) : _controller = AnimationController.unbounded(vsync: vsync, value: initialValue);

  final AnimationController _controller;

  /// The spring used when [to] is called without one.
  HoloSpring spring;

  /// Listenable view of the value, for `AnimatedBuilder` / transitions.
  Animation<double> get animation => _controller;

  double get value => _controller.value;

  /// Current velocity in units per second (0 when at rest).
  double get velocity => _controller.isAnimating ? _controller.velocity : 0;

  bool get isAnimating => _controller.isAnimating;

  /// Springs to [target] from the current value.
  ///
  /// [velocity] overrides the starting velocity (units per second); pass a
  /// drag's release velocity here so there is no seam between the finger and
  /// the animation. Without it the current velocity is kept.
  ///
  /// [jump] skips the animation (reduced motion): the value is set to
  /// [target] and the returned future completes immediately.
  TickerFuture to(
    double target, {
    HoloSpring? spring,
    double? velocity,
    bool jump = false,
  }) {
    if (jump) {
      set(target);
      return TickerFuture.complete();
    }
    final s = spring ?? this.spring;
    return _controller.animateWith(SpringSimulation(
      s.description,
      _controller.value,
      target,
      velocity ?? this.velocity,
      snapToEnd: true,
    ));
  }

  /// Sets the value with no animation (e.g. 1:1 while a finger drags it).
  void set(double value) => _controller.value = value;

  void stop() => _controller.stop();

  void dispose() => _controller.dispose();
}
