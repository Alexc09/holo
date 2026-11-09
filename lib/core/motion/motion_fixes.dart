/// Hand-written corrections on top of `holo_motion.dart`.
abstract final class HoloMotionFixes {
  /// Rich model menu close. The design's 200 ms is 91 % of the 220 ms open;
  /// exits run at 70–80 % of the enter. Use this instead of
  /// `HoloMotion.menuClose`.
  static const Duration menuClose = Duration(milliseconds: 160);

  /// Press scale for full-width rows (Home rows, settings rows, menu rows).
  /// .97 moves each edge of a 360 dp row about 5 dp, which reads heavy.
  /// Buttons, chips and the Record pill keep `HoloMotion.pressScale` (.97).
  static const double rowPressScale = 0.985;

  /// Reduced motion press: no scale, an instant dip to this opacity.
  static const double reducedPressOpacity = 0.8;
}
