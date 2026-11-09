import 'package:flutter/material.dart';

/// The app-wide scroll behaviour: Material's, minus the overscroll effect.
///
/// Android 12+ / Material 3 stretches and zooms the content when you pull past
/// an edge (`StretchingOverscrollIndicator`); older Android draws a glow. The
/// design has no overscroll effect for lists (rubber-banding is only on its own
/// controls: the ruler slider, the switch knob, the onboarding pager), so both
/// are removed. Physics stay the platform's (clamping on Android): this only
/// changes what is painted at the edge. `OverscrollNotification`s are still
/// dispatched, so pull-to-dismiss sheets keep working.
///
/// Set once on `MaterialApp.router(scrollBehavior: const HoloScrollBehavior())`.
/// Screens must not bring the stretch back with their own `ScrollConfiguration`
/// or `StretchingOverscrollIndicator`.
class HoloScrollBehavior extends MaterialScrollBehavior {
  const HoloScrollBehavior();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) =>
      child;
}
