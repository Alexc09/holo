import 'package:flutter/material.dart';

import '../motion/reduced_motion.dart';
import '../theme/holo_motion.dart';
import '../widgets/holo_screen_background.dart';

/// The calm fade used for every screen change.
///
/// - Incoming screen: opacity 0 → 1, rises 8 px, scale .985 → 1, 260 ms on
///   `HoloMotion.nav`. Back: 200 ms, ease-out (it leaves at once).
/// - No double exposure: the outgoing page's content is gone within the
///   first ~40 % and the incoming one starts just after, so two pages' text
///   is never legible on top of each other (Q2 #12). The ground (theme
///   background + glow) stays put: the page underneath is covered by its own
///   `HoloScreenBackground`, not faded with Opacity.
/// - No side slide, no growing from the tapped row.
/// - Reduced motion: the same opacity hand-off inside 150 ms; nothing moves.
///
/// Plug it into `ThemeData.pageTransitionsTheme` for every platform so plain
/// `MaterialPageRoute`s (licence page, dialogs pushed as pages) match; go_router
/// routes use [HoloPage], which uses the same builder whatever the theme says.
class HoloPageTransitionsBuilder extends PageTransitionsBuilder {
  const HoloPageTransitionsBuilder();

  /// `PageTransitionsTheme` with this builder for every platform.
  static const PageTransitionsTheme theme = PageTransitionsTheme(
    builders: <TargetPlatform, PageTransitionsBuilder>{
      TargetPlatform.android: HoloPageTransitionsBuilder(),
      TargetPlatform.iOS: HoloPageTransitionsBuilder(),
      TargetPlatform.macOS: HoloPageTransitionsBuilder(),
      TargetPlatform.windows: HoloPageTransitionsBuilder(),
      TargetPlatform.linux: HoloPageTransitionsBuilder(),
      TargetPlatform.fuchsia: HoloPageTransitionsBuilder(),
    },
  );

  @override
  Duration get transitionDuration => HoloMotion.navIn;

  @override
  Duration get reverseTransitionDuration => HoloMotion.navBack;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return HoloPageTransition(
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      child: child,
    );
  }
}

/// A go_router / Navigator 2 page that always uses [HoloPageTransitionsBuilder].
///
/// It is a Material page route underneath, so a Material route below it dims
/// while it is pushed, and it dims when another one is pushed over it. A
/// non-Material route on top (the `/record` sheet) leaves it undimmed.
class HoloPage<T> extends Page<T> {
  const HoloPage({
    required this.child,
    this.maintainState = true,
    this.fullscreenDialog = false,
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
  });

  final Widget child;
  final bool maintainState;
  final bool fullscreenDialog;

  @override
  Route<T> createRoute(BuildContext context) => _HoloPageRoute<T>(page: this);
}

class _HoloPageRoute<T> extends PageRoute<T> with MaterialRouteTransitionMixin<T> {
  _HoloPageRoute({required HoloPage<T> page})
      : super(settings: page, fullscreenDialog: page.fullscreenDialog);

  HoloPage<T> get _page => settings as HoloPage<T>;

  static const _builder = HoloPageTransitionsBuilder();

  @override
  Widget buildContent(BuildContext context) => _page.child;

  @override
  bool get maintainState => _page.maintainState;

  @override
  Duration get transitionDuration => _builder.transitionDuration;

  @override
  Duration get reverseTransitionDuration => _builder.reverseTransitionDuration;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _builder.buildTransitions<T>(this, context, animation, secondaryAnimation, child);
  }

  @override
  String get debugLabel => '${super.debugLabel}(${_page.name})';
}

/// The calm-fade transition itself. Public so non-page surfaces (a custom
/// route, the `/record` host) can reuse it.
///
/// One page's content hands over to the other's, never both at once:
/// - push (t 0 → 1): the page underneath is covered by the screen ground in
///   t 0–.4 ([coverInCurve]); the incoming page fades in from t .2
///   ([enterCurve]) while it rises and settles.
/// - pop (t 1 → 0): the leaving page is gone by t .6 ([exitCurve], the first
///   40 % of the 200 ms); the page underneath is uncovered from t .8
///   ([coverOutCurve]).
///
/// [fadeOnly] drops the rise, the scale and the cover (used for the
/// non-opaque `/record` page, whose sheet brings its own movement and leaves
/// Home visible).
class HoloPageTransition extends StatefulWidget {
  const HoloPageTransition({
    super.key,
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
    this.fadeOnly = false,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;
  final bool fadeOnly;

  /// Key of the ground layer that covers a page while another is on top
  /// (exposed for tests).
  static const coverKey = ValueKey<String>('holo-page-cover');

  /// Incoming page opacity / rise on push (forward). Starts at t .2, when the
  /// page underneath is already mostly covered.
  static const Curve enterCurve = Interval(0.2, 1, curve: HoloMotion.nav);

  /// Leaving page opacity on pop (reverse, t 1 → 0): ease-out and gone within
  /// the first 40 %.
  /// CurvedAnimation keeps the forward curve when a push is reversed half-way,
  /// so an interrupted push never jumps.
  static const Curve exitCurve = Interval(0.6, 1, curve: FlippedCurve(HoloMotion.out));

  /// Cover over the page underneath while it is being covered (forward).
  static const Curve coverInCurve = Interval(0, 0.4, curve: HoloMotion.out);

  /// Cover over the page underneath while it is uncovered on pop (reverse,
  /// t 1 → 0): stays until the leaving page is nearly gone (t .8), then lifts
  /// with an ease-out.
  static const Curve coverOutCurve = Interval(0, 0.8, curve: FlippedCurve(HoloMotion.nav));

  static double get _rmPush =>
      HoloMotion.reducedMotionFade.inMicroseconds / HoloMotion.navIn.inMicroseconds;
  static double get _rmPop =>
      HoloMotion.reducedMotionFade.inMicroseconds / HoloMotion.navBack.inMicroseconds;

  /// Reduced motion: the same hand-off, all inside 150 ms, nothing moving.
  static final Curve reducedEnterCurve = Interval(0.2 * _rmPush, _rmPush, curve: HoloMotion.out);
  static final Curve reducedExitCurve =
      Interval(1 - 0.4 * _rmPop, 1, curve: const FlippedCurve(HoloMotion.out));
  static final Curve reducedCoverInCurve = Interval(0, 0.4 * _rmPush, curve: HoloMotion.out);
  static final Curve reducedCoverOutCurve =
      Interval(1 - _rmPop, 1 - 0.2 * _rmPop, curve: const FlippedCurve(HoloMotion.out));

  /// Plain fade for [fadeOnly] routes (nothing underneath is covered).
  static const Curve fadeCurve = HoloMotion.nav;
  static const Curve fadeReverseCurve = FlippedCurve(HoloMotion.nav);

  @override
  State<HoloPageTransition> createState() => _HoloPageTransitionState();
}

class _HoloPageTransitionState extends State<HoloPageTransition> {
  late List<CurvedAnimation> _curves;
  late CurvedAnimation _enter, _enterReduced, _cover, _coverReduced, _fade;

  @override
  void initState() {
    super.initState();
    _initCurves();
  }

  @override
  void didUpdateWidget(HoloPageTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation ||
        oldWidget.secondaryAnimation != widget.secondaryAnimation) {
      _disposeCurves();
      _initCurves();
    }
  }

  void _initCurves() {
    CurvedAnimation c(Animation<double> parent, Curve curve, Curve reverse) =>
        CurvedAnimation(parent: parent, curve: curve, reverseCurve: reverse);
    final p = widget.animation, s = widget.secondaryAnimation;
    _enter = c(p, HoloPageTransition.enterCurve, HoloPageTransition.exitCurve);
    _enterReduced = c(p, HoloPageTransition.reducedEnterCurve, HoloPageTransition.reducedExitCurve);
    _cover = c(s, HoloPageTransition.coverInCurve, HoloPageTransition.coverOutCurve);
    _coverReduced =
        c(s, HoloPageTransition.reducedCoverInCurve, HoloPageTransition.reducedCoverOutCurve);
    _fade = c(p, HoloPageTransition.fadeCurve, HoloPageTransition.fadeReverseCurve);
    _curves = [_enter, _enterReduced, _cover, _coverReduced, _fade];
  }

  void _disposeCurves() {
    for (final c in _curves) {
      c.dispose();
    }
  }

  @override
  void dispose() {
    _disposeCurves();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = context.reduceMotion;
    if (widget.fadeOnly) {
      return FadeTransition(opacity: reduce ? _enterReduced : _fade, child: widget.child);
    }
    final enter = reduce ? _enterReduced : _enter;
    // Same tree in both modes, so toggling reduced motion keeps page state.
    return FadeTransition(
      opacity: enter,
      child: AnimatedBuilder(
        animation: enter,
        builder: (context, child) {
          final t = reduce ? 1.0 : enter.value;
          return Transform.translate(
            offset: Offset(0, HoloMotion.navRise * (1 - t)),
            child: Transform.scale(
              scale: HoloMotion.navScale + (1 - HoloMotion.navScale) * t,
              child: child,
            ),
          );
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            // While another page is on top, this page's content is covered by
            // the same screen ground it is drawn on (theme background + glow),
            // so only content cross-fades and the ground never flickers. At
            // opacity 0 nothing is painted; it never takes touches.
            Positioned.fill(
              child: IgnorePointer(
                child: FadeTransition(
                  key: HoloPageTransition.coverKey,
                  opacity: reduce ? _coverReduced : _cover,
                  child: const HoloScreenBackground(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
