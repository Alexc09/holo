import 'package:flutter/widgets.dart';

import '../theme/holo_motion.dart';

/// Reduced motion (Android "Remove animations", read through
/// `MediaQuery.disableAnimationsOf`).
///
/// The rule for every component: movement becomes a plain
/// fade of at most 150 ms, springs jump to their target, loops stop. Data that
/// is live (waveform, progress) keeps updating.
///
/// Note: with the system setting on, Flutter also shortens every
/// `AnimationController` that uses the default `AnimationBehavior.normal` to
/// 5 % of its duration, so those fades are effectively instant. Create the
/// controller with `animationBehavior: AnimationBehavior.preserve` when the
/// 150 ms fade itself must be visible.
extension HoloMotionContext on BuildContext {
  /// True when the user asked for reduced motion. Registers a MediaQuery
  /// dependency, so the widget rebuilds when the setting changes.
  bool get reduceMotion => MediaQuery.maybeDisableAnimationsOf(this) ?? false;

  /// [normal] as is, or capped at [HoloMotion.reducedMotionFade] (150 ms)
  /// under reduced motion. Use for the fade that replaces a movement.
  Duration motionDuration(Duration normal) {
    if (!reduceMotion) return normal;
    return normal < HoloMotion.reducedMotionFade ? normal : HoloMotion.reducedMotionFade;
  }

  /// [distance] (px of travel, scale delta, …) as is, or 0 under reduced
  /// motion, so the same animation degrades to a fade without a second code
  /// path: `Offset(0, context.motionDistance(8) * (1 - t))`.
  double motionDistance(double distance) => reduceMotion ? 0 : distance;
}
