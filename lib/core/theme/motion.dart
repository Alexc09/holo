import 'package:flutter/animation.dart';

import 'holo_motion.dart';

/// Deprecated compatibility layer for v1 call sites.
///
/// Every old `AppMotion` name now points at a holo token:
/// quick 160 · standard 220 · expressive 300 · page 260 ms; ease-out for enter
/// AND exit, no ease-in. Screens move to `HoloMotion` (`holo_motion.dart`)
/// and `lib/core/motion/` as they are rebuilt; this file is deleted in Phase 4
/// once nothing imports it. Do not add new names here.
abstract final class AppMotion {
  // ── Durations ──────────────────────────────────────────────────────────────

  /// Small state changes (chips, checkboxes, icon swaps). → `HoloMotion.xs`
  static const Duration quick = HoloMotion.xs;

  /// Most transitions. → `HoloMotion.s`
  static const Duration standard = HoloMotion.s;

  /// Larger travel (expand/collapse, selection mode). → `HoloMotion.m`
  static const Duration expressive = HoloMotion.m;

  /// Scroll glides and page-view moves (screen changes use the calm fade).
  /// → `HoloMotion.navIn`
  static const Duration page = HoloMotion.navIn;

  /// One half of a cross-fade. → `HoloMotion.s`
  static const Duration crossFade = HoloMotion.s;

  // ── Curves ─────────────────────────────────────────────────────────────────

  /// Was a long, soft spring curve; now the strong ease-out.
  static const Curve spring = HoloMotion.out;

  /// Was a looser spring curve; now the strong ease-out.
  static const Curve springSoft = HoloMotion.out;

  /// Settling into place. → `HoloMotion.out`
  static const Curve decelerate = HoloMotion.out;

  /// Large surfaces, scroll glides, page-view moves. → `HoloMotion.drawer`
  static const Curve glide = HoloMotion.drawer;

  /// Something already on screen moving to a new place. → `HoloMotion.inOut`
  static const Curve emphasized = HoloMotion.inOut;

  /// For REVERSE slots only (`switchOutCurve`, `reverseCurve`): the strong
  /// ease-out, flipped so that an animation running 1 → 0 leaves at once.
  /// (v1 used `easeInCubic` here, which made exits hang.)
  static const Curve exit = FlippedCurve(HoloMotion.out);

  /// Looping pulses only. Idle loops are cut outside
  /// onboarding and the empty state. Kept only so the remaining v1 call sites
  /// compile: a constant cannot stop their `repeat()`, so each screen package
  /// removes its loops when it rebuilds the screen.
  static const Curve breathe = Curves.easeInOut;

  /// One half-cycle of a looping pulse (loop only, not a transition).
  static const Duration pulse = Duration(milliseconds: 1800);

  // ── Styles ─────────────────────────────────────────────────────────────────

  /// `showModalBottomSheet(sheetAnimationStyle:)`: 300 ms in on the drawer
  /// curve, 220 ms out (≈ 73 %), ease-out both ways.
  static const AnimationStyle sheet = AnimationStyle(
    duration: HoloMotion.m,
    curve: HoloMotion.drawer,
    reverseDuration: HoloMotion.s,
    reverseCurve: FlippedCurve(HoloMotion.drawer),
  );

  /// `showDialog(animationStyle:)`: 220 ms in, 160 ms out, ease-out both ways.
  static const AnimationStyle dialog = AnimationStyle(
    duration: HoloMotion.s,
    curve: HoloMotion.out,
    reverseDuration: HoloMotion.xs,
    reverseCurve: FlippedCurve(HoloMotion.out),
  );
}
