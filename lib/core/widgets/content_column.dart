import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// holo on wide screens (tablets, a phone held sideways): every page's
/// content sits in one centred column about as wide as a large phone, and the
/// page's own ground (theme background + glow) runs on under both sides.
/// Phones in portrait are narrower than the column, so nothing changes there.
abstract final class HoloLayout {
  /// The widest a page's content gets, in dp. 640 is Material 3's bottom
  /// sheet width (so system sheets line up with the pages), a 7" tablet in
  /// portrait (600) keeps the phone layout as is, and body text still wraps
  /// at about 75-80 characters a line.
  static const double maxContentWidth = 640;

  /// The empty band on each side of the column for a screen [width] wide
  /// (0 when the screen is no wider than the column).
  static double sideInset(double width) => math.max(0.0, (width - maxContentWidth) / 2);
}

/// Lays [child] out in the centred content column ([HoloLayout]).
///
/// Below it, `MediaQuery` describes the column as the screen: its size is the
/// column's, and the left/right system insets (a camera cutout or a side
/// navigation bar on a phone held sideways) only count where they still reach
/// into the column. Top, bottom and the keyboard are untouched, so status bar,
/// gesture bar and keyboard padding work as on a phone.
///
/// The tree is the same whatever the width (only the numbers change), so
/// turning the device never rebuilds the page's state.
///
/// [HoloScreenBackground] puts every page's content in one, so pages get it
/// for free; use this directly only for content that is not under one.
class HoloContentColumn extends StatelessWidget {
  const HoloContentColumn({super.key, required this.child});

  final Widget child;

  /// Where the column sits on the screen the glow is drawn for: that
  /// screen's size and the column's left edge on it. Null outside a column
  /// (or where `MediaQuery` has since been changed to another "screen", e.g.
  /// a Help demo's phone).
  static ({Size screen, double left})? placementOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_ColumnScope>();
    if (scope == null || MediaQuery.sizeOf(context) != scope.column) return null;
    return (screen: scope.screen, left: scope.left);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final outer = placementOf(context);
    final side = HoloLayout.sideInset(mq.size.width);
    EdgeInsets trim(EdgeInsets e) =>
        e.copyWith(left: math.max(0.0, e.left - side), right: math.max(0.0, e.right - side));
    final data = side == 0
        ? mq
        : mq.copyWith(
            size: Size(mq.size.width - 2 * side, mq.size.height),
            padding: trim(mq.padding),
            viewPadding: trim(mq.viewPadding),
            viewInsets: trim(mq.viewInsets),
            systemGestureInsets: trim(mq.systemGestureInsets),
          );
    return _ColumnScope(
      screen: outer?.screen ?? mq.size,
      left: (outer?.left ?? 0) + side,
      column: data.size,
      child: MediaQuery(
        data: data,
        child: Padding(padding: EdgeInsets.symmetric(horizontal: side), child: child),
      ),
    );
  }
}

class _ColumnScope extends InheritedWidget {
  const _ColumnScope({required this.screen, required this.left, required this.column, required super.child});

  final Size screen;
  final double left;
  final Size column;

  @override
  bool updateShouldNotify(_ColumnScope old) => old.screen != screen || old.left != left || old.column != column;
}

/// A full-width bar inside a page (the pinned mini-player, the recording
/// tabs, a top bar's ground and hairline): on a wide screen its [background]
/// runs on under the content column's side bands to the screen edges, so the
/// bar never stops in a hard edge mid-screen, while [child] (the bar's
/// controls) stays in the column. On a phone it is [background] under [child].
///
/// The bar must span the column from its left edge (`left: 0, right: 0` in
/// the page). Nothing between it and the page may clip (a `Stack` above it
/// needs `clipBehavior: Clip.none` if any of its children overflow).
class HoloBleed extends StatelessWidget {
  const HoloBleed({super.key, required this.background, required this.child});

  final Widget background;
  final Widget child;

  /// How far a column-wide bar's ground runs past the column on the left and
  /// on the right (0, 0 outside a wide column).
  static ({double left, double right}) sidesOf(BuildContext context) {
    final p = HoloContentColumn.placementOf(context);
    if (p == null) return (left: 0, right: 0);
    return (left: p.left, right: math.max(0.0, p.screen.width - p.left - MediaQuery.sizeOf(context).width));
  }

  /// [ground] laid out across the whole screen width (place it with
  /// [sidesOf]): `MediaQuery` describes the full screen again, so a
  /// `HoloScreenBackground` in it lines up with the page's.
  static Widget ground(BuildContext context, Widget ground) {
    final p = HoloContentColumn.placementOf(context);
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: p == null ? mq : mq.copyWith(size: Size(p.screen.width, mq.size.height)),
      child: ground,
    );
  }

  @override
  Widget build(BuildContext context) {
    final sides = sidesOf(context);
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        Positioned(left: -sides.left, right: -sides.right, top: 0, bottom: 0, child: ground(context, background)),
        child,
      ],
    );
  }
}
