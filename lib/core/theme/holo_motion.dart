// Motion tokens: durations, curves and springs.
import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/physics.dart';

/// A spring in (response, bounce) terms. response ≈ seconds for one oscillation; bounce 0 = critically damped.
class HoloSpring {
  const HoloSpring(this.response, [this.bounce = 0]);
  final double response;
  final double bounce;

  SpringDescription get description {
    final k = math.pow(2 * math.pi / response, 2).toDouble();
    final c = 4 * math.pi * math.max(0.05, 1 - bounce) / response;
    return SpringDescription(mass: 1, stiffness: k, damping: c);
  }

  /// SpringSimulation from [from] to [to] with an optional starting velocity (units per second).
  SpringSimulation simulate(double from, double to, [double velocity = 0]) =>
      SpringSimulation(description, from, to, velocity);
}

abstract final class HoloMotion {
  // Curves (no ease-in anywhere: things enter AND leave with an ease-out).
  static const out = Cubic(0.23, 1, 0.32, 1);
  static const inOut = Cubic(0.77, 0, 0.175, 1);
  static const drawer = Cubic(0.32, 0.72, 0, 1);
  static const nav = Cubic(0.22, 1, 0.36, 1);

  // Durations
  static const press = Duration(milliseconds: 120);
  static const xs = Duration(milliseconds: 160);
  static const s = Duration(milliseconds: 220);
  static const m = Duration(milliseconds: 300);
  static const l = Duration(milliseconds: 400);
  static const navIn = Duration(milliseconds: 260);
  static const navBack = Duration(milliseconds: 200);
  static const tabFade = Duration(milliseconds: 120);
  static const menuOpen = Duration(milliseconds: 220);
  static const menuClose = Duration(milliseconds: 200);
  static const toastExit = Duration(milliseconds: 180);
  static const dustMax = Duration(milliseconds: 500);
  static const creaturePick = Duration(milliseconds: 480);
  static const reducedMotionFade = Duration(milliseconds: 150);
  static const toastVisibleSuccess = Duration(milliseconds: 3200);
  static const toastVisibleInfo = Duration(milliseconds: 4000);
  static const toastVisibleAi = Duration(milliseconds: 5000);
  static const toastVisibleDelete = Duration(milliseconds: 5000);
  static const toastVisibleError = Duration(milliseconds: 6000);

  // Screen push: fade + 8 px rise + .985 → 1; the screen underneath fades to .6.
  static const navRise = 8.0;
  static const navScale = 0.985;
  static const navUnderOpacity = 0.6;

  // Press: one response per tap.
  static const pressScale = 0.97;

  // Springs
  /// tap press-down to scale .97 and back
  static const pressSpring = HoloSpring(0.12, 0);

  /// sheetOpen
  static const sheetOpen = HoloSpring(0.38, 0);

  /// sheetClose
  static const sheetClose = HoloSpring(0.3, 0);

  /// morphing tray rises; between steps its height/content morph with the same spring
  static const trayOpen = HoloSpring(0.32, 0.12);

  /// trayClose
  static const trayClose = HoloSpring(0.3, 0);

  /// rise 16px, .96 → 1, content un-blurs 6px → 0
  static const toastIn = HoloSpring(0.35, 0.15);

  /// stack/expand of up to 3 toasts, 8px gaps
  static const toastStack = HoloSpring(0.36, 0);

  /// toastSwipeBack
  static const toastSwipeBack = HoloSpring(0.42, 0.12);

  /// full-screen overlay card rises; page behind scales to .94 (response .5) and blurs ≤20
  static const overlayCardIn = HoloSpring(0.36, 0.08);

  /// overlayCardGrowFrom
  static const overlayCardGrowFrom = HoloSpring(0.36, 0.06);

  /// overlayCardOut
  static const overlayCardOut = HoloSpring(0.32, 0);

  /// knob stretches ~20% while pressed (response .16), springs across
  static const switchKnob = HoloSpring(0.2, 0.1);

  /// slider A thumb; tap-to-jump .36/.28; release .34/.22
  static const sliderTrack = HoloSpring(0.32, 0.18);

  /// slider B ruler; momentum snap response .34–.8, bounce .06 (.16 at the ends)
  static const sliderRuler = HoloSpring(0.4, 0.1);

  /// then back with .2 / .1
  static const menuRowPress = HoloSpring(0.12, 0);

  /// orb level ring follows the live input level
  static const recorderLevel = HoloSpring(0.28, 0.1);

  /// long-hold lift to 1.03 + drag follower lag
  static const rowLift = HoloSpring(0.3, 0.12);
}
