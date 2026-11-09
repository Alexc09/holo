// Grow-from-origin geometry plus the small route base shared by the C2
// overlays (full-screen overlay, morphing tray, spring sheet).
//
// Grows from the control that opened it: the surface starts as a
// box the size of its source control, at the control's position, and opens
// out to its resting rect. The content is translated with the box and clipped
// to it (never scaled, so text never squashes); the content itself fades in
// between 16 % and 60 % of the way (see [GrowFrom.contentOpacity]).

import 'dart:ui' show lerpDouble;

import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../theme/holo_motion.dart';

/// Paints [child] growing out of [origin] (a rect in global, logical
/// coordinates — use [GrowFrom.rectOf] on the control that opened it).
///
/// [progress] 0 = the child is a box exactly over [origin]; 1 = the child at
/// its own laid-out rect. Values past 1 (a spring overshooting) extrapolate.
/// Only paint is affected: layout and hit testing stay at the resting rect, so
/// it is cheap (one clip + one translation, no relayout per frame).
///
/// With a null [origin], or at progress 1 exactly, the child paints untouched.
///
/// Works as a route transition too:
/// ```dart
/// PageRouteBuilder(
///   opaque: false,
///   transitionsBuilder: (context, animation, _, child) => GrowFrom(
///     origin: originRect,
///     progress: CurvedAnimation(parent: animation, curve: HoloMotion.out,
///         reverseCurve: FlippedCurve(HoloMotion.out)),
///     child: child,
///   ),
///   ...
/// )
/// ```
class GrowFrom extends SingleChildRenderObjectWidget {
  const GrowFrom({
    super.key,
    required this.origin,
    required this.progress,
    this.originRadius = 16,
    this.radius = 0,
    super.child,
  });

  /// Where the surface comes from, in global logical coordinates.
  final Rect? origin;

  /// 0 → at [origin], 1 → at rest.
  final Animation<double> progress;

  /// Corner radius of the box while it sits over the origin (pill = half the
  /// origin height; pass `origin.shortestSide / 2` for round buttons).
  final double originRadius;

  /// Corner radius at rest (the surface's own radius, e.g. 34 for the
  /// overlay card, 32 for the tray).
  final double radius;

  /// The global rect of the render box behind [context], or null when it is
  /// not laid out / no longer attached. Call it on the control that opens the
  /// surface (an `IconButton`'s `context`, a row's `GlobalKey.currentContext`).
  static Rect? rectOf(BuildContext? context) {
    final ro = context?.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
    return ro.localToGlobal(Offset.zero) & ro.size;
  }

  /// Opacity for the surface's content at grow [progress]: 0 until 16 %, then
  /// in by 60 %. Running the grow in
  /// reverse (shrink back into the origin) makes the content leave first.
  static double contentOpacity(double progress) => ((progress - 0.16) / (0.6 - 0.16)).clamp(0.0, 1.0);

  @override
  RenderGrowFrom createRenderObject(BuildContext context) =>
      RenderGrowFrom(origin: origin, progress: progress, originRadius: originRadius, radius: radius);

  @override
  void updateRenderObject(BuildContext context, RenderGrowFrom renderObject) {
    renderObject
      ..origin = origin
      ..progress = progress
      ..originRadius = originRadius
      ..radius = radius;
  }
}

/// Render object behind [GrowFrom].
class RenderGrowFrom extends RenderProxyBox {
  RenderGrowFrom({
    required Rect? origin,
    required Animation<double> progress,
    required double originRadius,
    required double radius,
  }) {
    _origin = origin;
    _progress = progress;
    _originRadius = originRadius;
    _radius = radius;
  }

  Rect? _origin;
  set origin(Rect? v) {
    if (v == _origin) return;
    _origin = v;
    markNeedsPaint();
  }

  late Animation<double> _progress;
  set progress(Animation<double> v) {
    if (identical(v, _progress)) return;
    if (attached) _progress.removeListener(markNeedsPaint);
    _progress = v;
    if (attached) _progress.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  late double _originRadius;
  set originRadius(double v) {
    if (v == _originRadius) return;
    _originRadius = v;
    markNeedsPaint();
  }

  late double _radius;
  set radius(double v) {
    if (v == _radius) return;
    _radius = v;
    markNeedsPaint();
  }

  final LayerHandle<ClipRRectLayer> _clip = LayerHandle<ClipRRectLayer>();

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _progress.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _progress.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final t = _progress.value;
    final origin = _origin;
    if (child == null || origin == null || t == 1 || !hasSize || size.isEmpty) {
      _clip.layer = null;
      super.paint(context, offset);
      return;
    }
    final topLeft = localToGlobal(Offset.zero);
    final rest = topLeft & size;
    final current = Rect.lerp(origin, rest, t)!;
    // Content rides the box's centre; the box clips it to its current size.
    final delta = current.center - rest.center;
    final local = current.shift(-topLeft);
    final r = lerpDouble(_originRadius, _radius, t.clamp(0.0, 1.0))!.clamp(0.0, local.shortestSide / 2);
    _clip.layer = context.pushClipRRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      RRect.fromRectAndRadius(local, Radius.circular(r)),
      (ctx, o) => ctx.paintChild(child!, o + delta),
      oldLayer: _clip.layer,
    );
  }
}

/// Springs an (unbounded) [controller] to [target] with [spring], starting
/// from its current value and [velocity] (units/s; defaults to the current
/// velocity, so an interrupted motion carries on).
///
/// Unlike `SpringValue.to`, the rest tolerance is in the controller's own
/// units ([distanceTolerance], default half a pixel), so a pixel-valued spring
/// finishes when it looks finished instead of creeping towards 0.001 px.
TickerFuture springController(
  AnimationController controller,
  double target,
  HoloSpring spring, {
  double? velocity,
  double distanceTolerance = 0.5,
}) {
  final v = velocity ?? (controller.isAnimating ? controller.velocity : 0.0);
  return controller.animateWith(
    SpringSimulation(
      spring.description,
      controller.value,
      target,
      v,
      snapToEnd: true,
      tolerance: Tolerance(distance: distanceTolerance, velocity: distanceTolerance * 20),
    ),
  );
}

/// Base route for surfaces that run their own entrance and exit on springs
/// (C2's full-screen overlay, morphing tray and spring sheet).
///
/// The route itself appears and disappears instantly (zero transition
/// durations); the page inside animates and calls [finish] when its exit has
/// played. Non-opaque, so the page underneath stays painted; the modal barrier
/// is invisible but still blocks touches and semantics below.
abstract class HoloSelfAnimatedRoute<T> extends PopupRoute<T> {
  HoloSelfAnimatedRoute({super.settings});

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  bool get opaque => false;

  @override
  bool get maintainState => true;

  bool _finished = false;

  /// True once [finish] ran (the exit has played).
  bool get isFinished => _finished;

  /// While [covering] is true the routes underneath go offstage: they stop
  /// painting and their tickers pause (`TickerMode` off), exactly as under an
  /// opaque page. Use it only while this route paints an opaque stand-in for
  /// them (the full-screen overlay's snapshot), and switch it off before the
  /// exit starts revealing them again.
  void setCovering(bool covering) {
    if (!isActive || overlayEntries.isEmpty) return;
    overlayEntries.first.opaque = covering;
  }

  /// Removes the route with [result] after the page's own exit animation.
  /// Pops when this route is on top; otherwise (something was pushed over it
  /// meanwhile, e.g. an action opened a tray) removes just this route.
  void finish([T? result]) {
    if (_finished) return;
    _finished = true;
    final nav = navigator;
    if (nav == null || !isActive) return;
    setCovering(false);
    if (isCurrent) {
      nav.pop<T>(result);
    } else {
      nav.removeRoute<T>(this, result);
    }
  }
}
