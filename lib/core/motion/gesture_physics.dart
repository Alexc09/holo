import 'dart:math' as math;

import '../theme/holo_motion.dart';

/// Where a flick would come to rest, in pixels from the release point
/// (Apple's projection from "Designing Fluid Interfaces").
///
/// [velocity] is in px/s (e.g. `details.velocity.pixelsPerSecond.dy`).
/// [decelerationRate] .998 matches normal scroll deceleration; .99 is snappier.
double projectMomentum(double velocity, [double decelerationRate = 0.998]) =>
    (velocity / 1000) * decelerationRate / (1 - decelerationRate);

/// Rubber-band resistance past an edge: the further past the bound, the less
/// the content follows. Returns the displayed overshoot for a raw [overshoot]
/// (signed, px). [dimension] is the size of the thing being dragged (sheet
/// height, track width).
double rubberBand(double overshoot, double dimension, [double constant = 0.55]) {
  if (overshoot == 0 || dimension <= 0) return 0;
  final a = overshoot.abs();
  return overshoot.sign * (a * dimension * constant) / (dimension + constant * a);
}

/// [value] inside [min]..[max] unchanged; beyond either end, rubber-banded.
double rubberClamp(
  double value,
  double min,
  double max,
  double dimension, [
  double constant = 0.55,
]) {
  if (value < min) return min + rubberBand(value - min, dimension, constant);
  if (value > max) return max + rubberBand(value - max, dimension, constant);
  return value;
}

/// Picks the snap point nearest to where the gesture is heading (current
/// [position] + projected momentum), not nearest to where the finger let go.
/// [snaps] must not be empty.
double snapTarget(
  double position,
  double velocity,
  List<double> snaps, [
  double decelerationRate = 0.998,
]) {
  assert(snaps.isNotEmpty);
  final projected = position + projectMomentum(velocity, decelerationRate);
  var best = snaps.first;
  for (final s in snaps.skip(1)) {
    if ((s - projected).abs() < (best - projected).abs()) best = s;
  }
  return best;
}

/// Speed (px/s) above which a release counts as a flick.
const double kFlickVelocity = 300;

/// The spring to settle with after a drag is released.
///
/// Only a flick may bounce: below [kFlickVelocity] this is
/// [base] unchanged (normally critically damped); above it, [base]'s response
/// with [flickBounce] (≤ .15) — unless [base] already bounces more.
HoloSpring releaseSpring(
  HoloSpring base,
  double velocity, {
  double flickBounce = 0.15,
}) {
  if (velocity.abs() <= kFlickVelocity) return base;
  return HoloSpring(base.response, math.max(base.bounce, flickBounce));
}
