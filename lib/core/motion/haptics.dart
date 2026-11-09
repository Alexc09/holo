import 'package:flutter/services.dart';

/// The four haptics the app uses. Fire them only on
/// a real user action, on the same frame as the visual change it confirms
/// (a switch flipping, a slider step, a row lifting) — never on page open or
/// on something the app did by itself.
abstract final class HoloHaptics {
  /// Lift, switch flip, snap.
  static Future<void> light() => HapticFeedback.lightImpact();

  /// One slider step, a picker row.
  static Future<void> selection() => HapticFeedback.selectionClick();

  /// A commit: drop onto a folder, a destructive confirm.
  static Future<void> medium() => HapticFeedback.mediumImpact();

  /// Medium, then light 40 ms later.
  static Future<void> success() async {
    await HapticFeedback.mediumImpact();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    await HapticFeedback.lightImpact();
  }
}
