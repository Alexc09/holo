import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import 'glass_surface.dart';
import 'glass_toasts.dart';
import 'toast_painters.dart';
import 'toast_placement.dart' show toastGlobalRectOf;

// ---------------------------------------------------------------------------
// One capsule: enter, stack position, swipe, timer, exit.
// ---------------------------------------------------------------------------

enum _EnterMode { pending, plain, origin }

class ToastCard extends StatefulWidget {
  const ToastCard({
    super.key,
    required this.toast,
    required this.controller,
    required this.index,
    required this.leaving,
    required this.expanded,
    required this.expandedY,
    required this.frontSize,
    required this.solid,
    required this.paused,
    required this.originRectOf,
    required this.onSize,
    required this.onExited,
    required this.onHeld,
    required this.onTap,
  });

  final HoloToast toast;
  final GlassToasts controller;
  final int index;
  final bool leaving;
  final bool expanded;
  final double expandedY;

  /// The front toast's size; behind cards (collapsed) take it, content hidden.
  final Size? frontSize;
  final bool solid;
  final bool paused;
  final Rect? Function(HoloToast) originRectOf;
  final ValueChanged<Size> onSize;
  final VoidCallback onExited;
  final ValueChanged<bool> onHeld;
  final VoidCallback onTap;

  @override
  State<ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<ToastCard> with TickerProviderStateMixin {
  static const _radius = BorderRadius.all(Radius.circular(22));
  static const _originIn = ToastMotion.originIn;
  static const _originOut = ToastMotion.originOut;
  static const _fling = HoloSpring(0.3);
  static const _widthSpring = HoloSpring(0.38, 0.1);

  // Stack position (y, scale) and the finger's offset (x, dy).
  late final SpringValue _y;
  late final SpringValue _s;
  late final SpringValue _x;
  late final SpringValue _dy;

  // Enter: plain rise (e) or growing out of an origin (o). 1 at rest.
  late final SpringValue _e;
  late final SpringValue _o;

  late final AnimationController _fade;
  late final AnimationController _content;
  late final AnimationController _dragOpacity;
  late final AnimationController _drop;

  /// The visible time AND the Undo ring (1 → 0, linear): one controller, so
  /// the ring can never disagree with the timer.
  late final AnimationController _life;

  _EnterMode _mode = _EnterMode.pending;
  Offset _originDelta = Offset.zero;
  Size _originSize = Size.zero;
  bool _reduce = false;
  bool _flinging = false;
  bool _dragged = false;
  bool _exitStarted = false;
  bool _exited = false;

  int? _pointer;
  Offset _start = Offset.zero;
  Axis? _axis;
  bool _onButton = false;
  VelocityTracker? _tracker;

  double get _stackY => widget.expanded ? widget.expandedY : -HoloSpace.s2 * widget.index;
  double get _stackScale => widget.expanded ? 1 : 1 - 0.06 * widget.index;

  @override
  void initState() {
    super.initState();
    _y = SpringValue(vsync: this, initialValue: _stackY, spring: HoloMotion.toastStack);
    _s = SpringValue(vsync: this, initialValue: _stackScale, spring: HoloMotion.toastStack);
    _x = SpringValue(vsync: this);
    _dy = SpringValue(vsync: this);
    _e = SpringValue(vsync: this, initialValue: 1, spring: HoloMotion.toastIn);
    _o = SpringValue(vsync: this, initialValue: 1, spring: _originIn);
    _fade = AnimationController(vsync: this, value: 0, animationBehavior: AnimationBehavior.preserve);
    _content = AnimationController(vsync: this, value: 1, animationBehavior: AnimationBehavior.preserve);
    _dragOpacity = AnimationController(vsync: this, value: 1, animationBehavior: AnimationBehavior.preserve);
    _drop = AnimationController(vsync: this, value: 0, animationBehavior: AnimationBehavior.preserve);
    _life = AnimationController(
      vsync: this,
      value: 1,
      duration: widget.toast.duration,
      animationBehavior: AnimationBehavior.preserve,
    )..addStatusListener((s) {
        if (s == AnimationStatus.dismissed && !widget.leaving) widget.controller.dismiss(widget.toast.id);
      });
    SchedulerBinding.instance.addPostFrameCallback((_) => _begin());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = context.reduceMotion;
    _syncTimer();
  }

  @override
  void didUpdateWidget(ToastCard old) {
    super.didUpdateWidget(old);
    if (old.toast.contentId != widget.toast.contentId) {
      _life
        ..stop()
        ..duration = widget.toast.duration
        ..value = 1;
    }
    if (old.index != widget.index || old.expanded != widget.expanded || old.expandedY != widget.expandedY) {
      _retargetStack();
    }
    if (!old.leaving && widget.leaving) _startExit(wasFront: old.index == 0);
    _syncTimer();
  }

  @override
  void dispose() {
    for (final s in [_y, _s, _x, _dy, _e, _o]) {
      s.dispose();
    }
    _fade.dispose();
    _content.dispose();
    _dragOpacity.dispose();
    _drop.dispose();
    _life.dispose();
    super.dispose();
  }

  // ---- Enter ----

  void _begin() {
    if (!mounted) return;
    if (widget.leaving) {
      _finish();
      return;
    }
    if (_reduce) {
      _mode = _EnterMode.plain;
      _fade.animateTo(1, duration: HoloMotion.reducedMotionFade);
    } else if (_measureOrigin()) {
      _mode = _EnterMode.origin;
      _o
        ..set(0)
        ..to(1, spring: _originIn);
      _fade.value = 1;
      _content.duration = ToastMotion.originContent;
      _content.forward(from: 0);
    } else {
      _mode = _EnterMode.plain;
      _e
        ..set(0)
        ..to(1, spring: HoloMotion.toastIn);
      _fade.animateTo(1, duration: HoloMotion.xs, curve: HoloMotion.out);
      _content.duration = ToastMotion.plainContent;
      _content.forward(from: 0);
    }
    setState(() {});
    _syncTimer();
  }

  /// Measures the origin relative to this capsule's resting box.
  bool _measureOrigin() {
    final me = toastGlobalRectOf(context.findRenderObject());
    final origin = widget.originRectOf(widget.toast);
    if (me == null || origin == null) return false;
    // Grow out of the origin's edge that faces the toast (the Record pill's
    // top), as a thin sliver just outside it, never on top of it: starting
    // over the pill hid its dot and label for ~80 ms (Q2 #14).
    final (delta, seedSize) = ToastMotion.seed(origin, me);
    _originDelta = delta;
    _originSize = seedSize;
    return true;
  }

  void _retargetStack() {
    if (_pointer != null && _axis != null) return;
    _y.to(_stackY, spring: HoloMotion.toastStack, jump: _reduce);
    _s.to(_stackScale, spring: HoloMotion.toastStack, jump: _reduce);
  }

  // ---- Timer ----

  void _syncTimer() {
    if (!mounted) return;
    final hold = widget.paused || widget.leaving || _mode == _EnterMode.pending || _pointer != null;
    if (hold) {
      if (_life.isAnimating) _life.stop();
      return;
    }
    // Only a finished timer stays put. Flutter empties the ring one frame
    // before it reports the end (dismissed, which closes the toast), so a
    // pause in that frame leaves it at 0 unfinished: resume it like any other
    // (QA 1.1.8 bug 3: such a toast stayed for 16 minutes, Undo and all).
    if (_life.isAnimating || _life.isDismissed) return;
    final ms = widget.toast.duration.inMilliseconds;
    // Never resume with less than 400 ms left.
    final floor = ms <= 0 ? 0.0 : (400 / ms).clamp(0.0, 1.0);
    _life.reverse(from: math.max(_life.value, floor));
  }

  // ---- Exit ----

  void _startExit({required bool wasFront}) {
    if (_exitStarted) return;
    _exitStarted = true;
    _life.stop();
    // Let go only of this card's own hold, and after this frame: this runs in
    // didUpdateWidget, inside the host's build, where the host can't rebuild.
    if (_pointer != null) {
      final onHeld = widget.onHeld;
      SchedulerBinding.instance.addPostFrameCallback((_) => onHeld(false));
    }
    if (_flinging) return; // the throw is already carrying it off
    if (_mode == _EnterMode.pending) {
      _finish();
      return;
    }
    if (_reduce) {
      _fade.animateTo(0, duration: const Duration(milliseconds: 120)).whenCompleteOrCancel(_finish);
      return;
    }
    if (wasFront && !_dragged && _measureOrigin()) {
      // Back into the origin: clip + translate on a short spring, content first.
      _mode = _EnterMode.origin;
      _o.to(0, spring: _originOut);
      _content.animateTo(0, duration: ToastMotion.originContentOut, curve: HoloMotion.out);
      _fade
          .animateTo(0, duration: ToastMotion.originFadeOut, curve: ToastMotion.originFadeOutCurve)
          .whenCompleteOrCancel(_finish);
      return;
    }
    // Leave the way it came: 180 ms fade + 8 dp drop.
    _drop.animateTo(1, duration: HoloMotion.toastExit, curve: HoloMotion.out);
    _fade.animateTo(0, duration: HoloMotion.toastExit, curve: HoloMotion.out).whenCompleteOrCancel(_finish);
  }

  void _finish() {
    if (_exited) return;
    _exited = true;
    if (mounted) widget.onExited();
  }

  // ---- Gestures (raw pointers: never blocks the Undo/action button) ----

  void _onDown(PointerDownEvent e) {
    if (_pointer != null || widget.leaving) return;
    _pointer = e.pointer;
    _start = e.position;
    _axis = null;
    _tracker = VelocityTracker.withKind(e.kind)..addPosition(e.timeStamp, e.position);
    widget.onHeld(true);
    _syncTimer();
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _pointer || _onButton || widget.leaving) return;
    _tracker?.addPosition(e.timeStamp, e.position);
    final d = e.position - _start;
    if (_axis == null) {
      if (d.distance < 10) return;
      _axis = d.dx.abs() > d.dy.abs() ? Axis.horizontal : Axis.vertical;
      _dragged = true;
      _x.stop();
      _dy.stop();
      widget.controller.setDragging(widget.toast.id);
    }
    final w = context.size?.width ?? 300;
    if (_axis == Axis.horizontal) {
      _x.set(d.dx);
      _dragOpacity.value = math.max(0.35, 1 - d.dx.abs() / (w * 1.2));
    } else {
      // Down follows 1:1; up resists (rubber band).
      _dy.set(d.dy >= 0 ? d.dy : rubberBand(d.dy, 120));
    }
  }

  void _onUp(PointerEvent e, {required bool cancelled}) {
    if (e.pointer != _pointer) return;
    final axis = _axis;
    final onButton = _onButton;
    _pointer = null;
    _axis = null;
    _onButton = false;
    widget.onHeld(false);
    widget.controller.setDragging(null);
    // The finger outlived the card (it left mid-drag): nothing left to move.
    if (!mounted) return;
    if (axis == null) {
      if (!cancelled && !onButton && !widget.leaving) widget.onTap();
      _syncTimer();
      return;
    }
    final v = _tracker?.getVelocity().pixelsPerSecond ?? Offset.zero;
    _tracker = null;
    final w = context.size?.width ?? 300;
    final x = _x.value, y = _dy.value;
    final throwX = axis == Axis.horizontal && (x + projectMomentum(v.dx)).abs() > w * 0.42;
    final throwY = axis == Axis.vertical && y + projectMomentum(v.dy) > 44;
    if (throwX || throwY) {
      _flinging = true;
      widget.controller.dismiss(widget.toast.id);
      _exitStarted = true;
      if (_reduce) {
        _fade.animateTo(0, duration: const Duration(milliseconds: 120)).whenCompleteOrCancel(_finish);
        return;
      }
      if (throwX) {
        _x.to((x + projectMomentum(v.dx)).sign * (w + 60), spring: _fling, velocity: v.dx);
      } else {
        _dy.to(y + 120, spring: _fling, velocity: v.dy);
      }
      _fade.animateTo(0, duration: HoloMotion.m, curve: HoloMotion.out).whenCompleteOrCancel(_finish);
      return;
    }
    // Not far enough: spring home, carrying the finger's velocity.
    _x.to(0, spring: HoloMotion.toastSwipeBack, velocity: v.dx, jump: _reduce);
    _dy.to(0, spring: HoloMotion.toastSwipeBack, velocity: v.dy, jump: _reduce);
    _dragOpacity.animateTo(1, duration: HoloMotion.xs, curve: HoloMotion.out);
    _retargetStack();
    _syncTimer();
  }

  // ---- Build ----

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = widget.toast;
    final behind = !widget.expanded && widget.index > 0 && widget.frontSize != null;

    Widget surface(Widget? child) => _toastSurface(holo, t.kind, solid: widget.solid, child: child);

    Widget capsule;
    if (behind) {
      capsule = SizedBox.fromSize(size: widget.frontSize, child: surface(null));
    } else {
      final body = AnimatedSwitcher(
        duration: _reduce ? HoloMotion.reducedMotionFade : HoloMotion.m,
        reverseDuration: _reduce ? HoloMotion.reducedMotionFade : HoloMotion.xs,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.center,
          children: [...previous, ?current],
        ),
        transitionBuilder: (child, a) => _ReplaceTransition(
          animation: a,
          incoming: child.key == ValueKey(t.contentId),
          reduce: _reduce,
          child: child,
        ),
        child: _ToastBody(
          key: ValueKey(t.contentId),
          toast: t,
          ring: _life,
          reduce: _reduce,
          onButtonDown: () => _onButton = true,
          onUndo: () => widget.controller.runUndo(t.id),
          onAction: () => widget.controller.runAction(t.id),
        ),
      );
      // Never Duration.zero (as morphing_tray.dart): a zero-length controller
      // completes synchronously inside RenderAnimatedSize.performLayout and
      // re-dirties it (assert), e.g. a "Model saved" toast while a tray
      // resizes under reduced motion (D3 Change model).
      final widthDur = _reduce ? const Duration(milliseconds: 1) : SpringCurve.recommendedDuration(_widthSpring);
      capsule = surface(
        AnimatedSize(
          duration: widthDur,
          curve: _reduce ? Curves.linear : SpringCurve(_widthSpring, widthDur),
          alignment: Alignment.center,
          child: _SizeReporter(
            onSize: widget.onSize,
            child: AnimatedBuilder(
              animation: _content,
              child: body,
              builder: (context, child) {
                final raw = _content.value;
                final c = ToastMotion.content(raw, origin: _mode == _EnterMode.origin);
                var w = child!;
                final sigma = _reduce ? 0.0 : ToastMotion.maxBlur * (1 - c);
                if (sigma > 0.05) w = ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma), child: w);
                if (_mode == _EnterMode.origin && c < 1) w = Opacity(opacity: c.clamp(0.0, 1.0), child: w);
                return w;
              },
            ),
          ),
        ),
      );
    }

    capsule = Semantics(
      container: true,
      liveRegion: false,
      onDismiss: () => widget.controller.dismiss(t.id),
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _onDown,
        onPointerMove: _onMove,
        onPointerUp: (e) => _onUp(e, cancelled: false),
        onPointerCancel: (e) => _onUp(e, cancelled: true),
        child: capsule,
      ),
    );
    if (behind) capsule = ExcludeSemantics(child: capsule);

    // The translate is the outermost render object on purpose: a spread card
    // is moved above its resting box, and only a Transform hit-tests by where
    // its child is drawn. Anything around it (this IgnorePointer was) checks
    // its own, resting box first, so the upper cards' Undo, swipe and tap
    // fell through to the page (QA 1.1.8).
    capsule = IgnorePointer(ignoring: widget.leaving && !_flinging, child: capsule);

    return AnimatedBuilder(
      animation: Listenable.merge([
        _y.animation,
        _s.animation,
        _x.animation,
        _dy.animation,
        _e.animation,
        _o.animation,
        _fade,
        _dragOpacity,
        _drop,
      ]),
      child: capsule,
      builder: (context, child) {
        final e = _mode == _EnterMode.plain ? _e.value : 1.0;
        final o = _mode == _EnterMode.origin ? _o.value : 1.0;
        // From its origin the sliver fades in over the first quarter, so it
        // never starts as a hard dark band.
        final seedFade = _mode == _EnterMode.origin ? ToastMotion.seedFade(o) : 1.0;
        final opacity =
            (_mode == _EnterMode.pending ? 0.0 : _fade.value * _dragOpacity.value * seedFade).clamp(0.0, 1.0);
        final dx = _x.value + _originDelta.dx * (1 - o);
        final dy = _y.value + _dy.value + ToastMotion.drop * _drop.value + ToastMotion.rise * (1 - e) + _originDelta.dy * (1 - o);

        var w = child!;
        if (_mode == _EnterMode.origin && o < 0.999) {
          w = ClipPath(clipper: ToastOriginClipper(_originSize, o), child: w);
        }
        if (opacity < 1) w = Opacity(opacity: opacity, child: w);
        if (_mode == _EnterMode.plain && (e - 1).abs() > 0.0005) {
          w = Transform.scale(scale: ToastMotion.plainScale + (1 - ToastMotion.plainScale) * e, alignment: Alignment.bottomCenter, child: w);
        }
        if ((_s.value - 1).abs() > 0.0005) {
          w = Transform.scale(scale: _s.value, alignment: Alignment.topCenter, child: w);
        }
        return Transform.translate(offset: Offset(dx, dy), child: w);
      },
    );
  }
}

/// The capsule: strong glass, 22 dp corners, a shadow tinted by the kind,
/// and the top specular line.
Widget _toastSurface(HoloTheme holo, ToastKind kind, {required bool solid, Widget? child}) => GlassSurface(
      strong: true,
      solid: solid,
      shareBackdrop: false,
      borderRadius: _ToastCardState._radius,
      shadow: [
        HoloTheme.cssShadow(0, 14, 34, -12, toastToneOf(holo, kind).withValues(alpha: 0.42)),
        ...holo.glass.shadow,
      ],
      solidRingColor: holo.lineStrong,
      child: CustomPaint(
        foregroundPainter: ToastTopSpecularPainter(holo.glass.edge),
        child: child ?? const SizedBox.expand(),
      ),
    );

/// A toast's way in and out, in one place: the host moves its toasts with
/// it, and so do the Help demos, so both look the same.
abstract final class ToastMotion {
  /// Growing out of its origin (Home's Record pill, or the given control),
  /// and back into it.
  static const originIn = HoloSpring(0.42, 0.12);
  static const originOut = HoloSpring(0.26);

  /// Height of the sliver the capsule grows from at its origin's edge.
  static const double seedHeight = 12;

  /// The content's un-blur on the way in (and its fade, from an origin).
  static const plainContent = Duration(milliseconds: 280);
  static const originContent = Duration(milliseconds: 340);

  /// Back into the origin: the content goes first, then the capsule fades
  /// over the last 40 % of 240 ms.
  static const originContentOut = Duration(milliseconds: 100);
  static const originFadeOut = Duration(milliseconds: 240);
  static const originFadeOutCurve = Interval(0.6, 1, curve: HoloMotion.out);

  /// Plain way in: rises [rise] dp and scales up from [plainScale]
  /// (bottom-centred); out: fades and drops [drop] dp (HoloMotion.toastExit).
  static const double rise = 16;
  static const double plainScale = 0.96;
  static const double drop = 8;

  /// The content's blur at the start of the way in.
  static const double maxBlur = 6;

  /// The content's progress (0 → 1) from its controller's raw value.
  static double content(double raw, {required bool origin}) =>
      origin ? const Interval(0.18, 1, curve: HoloMotion.out).transform(raw) : HoloMotion.out.transform(raw);

  /// The sliver the capsule ([me]) grows from: its offset from the
  /// capsule's centre and its size, just outside the [origin]'s edge that
  /// faces the capsule (the Record pill's top), never on top of it:
  /// starting over the pill hid its dot and label for ~80 ms (Q2 #14).
  static (Offset, Size) seed(Rect origin, Rect me) {
    final below = origin.center.dy > me.center.dy;
    final seed = Offset(origin.center.dx, below ? origin.top - seedHeight / 2 : origin.bottom + seedHeight / 2);
    return (seed - me.center, Size(math.min(origin.width, me.width), seedHeight));
  }

  /// From an origin, the sliver fades in over the first quarter of the grow,
  /// so it never starts as a hard dark band.
  static double seedFade(double o) => (o / 0.25).clamp(0.0, 1.0);
}

/// One toast at rest, drawn as the host draws it (the capsule and its body:
/// icon tile, message, sub, Undo with its ring or the action pill), without
/// the host's queue, timer or motion. For the Help demos; [ring] is the Undo
/// time left (1 → 0).
class ToastFace extends StatelessWidget {
  const ToastFace({super.key, required this.toast, this.ring = 1, this.contentBlur = 0, this.contentOpacity = 1});

  final HoloToast toast;
  final double ring;

  /// Blurs the content (not the capsule), as a toast does while it comes in.
  final double contentBlur;

  /// Fades the content (not the capsule), as a toast growing out of its
  /// origin does.
  final double contentOpacity;

  @override
  Widget build(BuildContext context) {
    Widget body = _ToastBody(
      toast: toast,
      ring: AlwaysStoppedAnimation(ring.clamp(0.0, 1.0)),
      reduce: context.reduceMotion,
      onButtonDown: () {},
      onUndo: () {},
      onAction: () {},
    );
    if (contentBlur > 0.05) {
      body = ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: contentBlur, sigmaY: contentBlur), child: body);
    }
    if (contentOpacity < 1) body = Opacity(opacity: contentOpacity.clamp(0.0, 1.0), child: body);
    return _toastSurface(context.holo, toast.kind, solid: toast.solid, child: body);
  }
}

/// Clip from the origin's size (centred, round) to the capsule (radius 22).
class ToastOriginClipper extends CustomClipper<Path> {
  ToastOriginClipper(this.origin, this.t);
  final Size origin;
  final double t;

  @override
  Path getClip(Size size) {
    final k = t.clamp(0.0, 1.2);
    final w = ui.lerpDouble(math.min(origin.width, size.width), size.width, k)!.clamp(0.0, size.width);
    final h = ui.lerpDouble(math.min(origin.height, size.height), size.height, k)!.clamp(0.0, size.height);
    final r0 = math.min(origin.width, origin.height) / 2;
    final r = ui.lerpDouble(r0, 22, k.clamp(0.0, 1.0))!;
    final rect = Rect.fromCenter(center: size.center(Offset.zero), width: w, height: h);
    return Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(math.min(r, h / 2))));
  }

  @override
  bool shouldReclip(ToastOriginClipper old) => old.t != t || old.origin != origin;
}

/// Replace in place: the old body slides 10 dp up and fades (160 ms), the new
/// one slides in from 10 dp below and un-blurs, starting at 25 % (300 ms).
/// AnimatedSwitcher runs outgoing children 1 → 0, so the ease-out is applied
/// to the elapsed fraction here (never an ease-in exit).
class _ReplaceTransition extends AnimatedWidget {
  const _ReplaceTransition({
    required Animation<double> animation,
    required this.incoming,
    required this.reduce,
    required this.child,
  }) : super(listenable: animation);

  final bool incoming;
  final bool reduce;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final a = (listenable as Animation<double>).value;
    if (reduce) return Opacity(opacity: a.clamp(0.0, 1.0), child: child);
    if (incoming) {
      final c = const Interval(0.25, 1, curve: HoloMotion.out).transform(a);
      if (c >= 1) return child;
      final sigma = 4 * (1 - c);
      return Opacity(
        opacity: c,
        child: Transform.translate(
          offset: Offset(0, 10 * (1 - c)),
          child: sigma > 0.05
              ? ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma), child: child)
              : child,
        ),
      );
    }
    final p = HoloMotion.out.transform((1 - a).clamp(0.0, 1.0));
    return IgnorePointer(
      child: Opacity(
        opacity: 1 - p,
        child: Transform.translate(offset: Offset(0, -10 * p), child: child),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Body: icon tile · message (+ sub) · action pill / Undo with ring.
// ---------------------------------------------------------------------------

class _ToastBody extends StatelessWidget {
  const _ToastBody({
    super.key,
    required this.toast,
    required this.ring,
    required this.reduce,
    required this.onButtonDown,
    required this.onUndo,
    required this.onAction,
  });

  final HoloToast toast;
  final Animation<double> ring;
  final bool reduce;
  final VoidCallback onButtonDown;
  final VoidCallback onUndo;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = toast;
    final hasButton = t.hasAction;
    final textStyle = holo.textStyles.secondary;
    final msg = textStyle.copyWith(
      fontSize: HoloFontSize.sm,
      fontWeight: FontWeight.w600,
      height: 1.35,
      color: holo.text,
    );
    final sub = textStyle.copyWith(fontSize: HoloFontSize.xs, height: 1.35, color: holo.textMuted);

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(10, 8, hasButton ? 8 : HoloSpace.s4, 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ToastIcon(kind: t.kind, animate: !reduce),
            const SizedBox(width: HoloSpace.s3),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Up to 4 lines each: next to a wide button ("Open settings")
                  // at 360 dp, 2 cut the storage toast mid-word.
                  Text(t.message, style: msg, maxLines: 4, overflow: TextOverflow.ellipsis),
                  if (t.sub != null) ...[
                    const SizedBox(height: 1),
                    Text(t.sub!, style: sub, maxLines: 4, overflow: TextOverflow.ellipsis),
                  ],
                ],
              ),
            ),
            if (hasButton) ...[
              const SizedBox(width: HoloSpace.s3),
              Listener(
                onPointerDown: (_) => onButtonDown(),
                child: _ToastButton(
                  label: t.undo != null ? t.undoLabel : t.action!.label,
                  ring: t.undo != null ? ring : null,
                  onPressed: t.undo != null ? onUndo : onAction,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ToastButton extends StatelessWidget {
  const _ToastButton({required this.label, required this.ring, required this.onPressed});

  final String label;
  final Animation<double>? ring;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final ink = holo.accentText;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onPressed,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: PressScale(
          child: Container(
            constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin, minWidth: HoloSpace.touchTargetMin),
            padding: EdgeInsetsDirectional.only(start: ring != null ? HoloSpace.s3 : HoloSpace.s4, end: HoloSpace.s4),
            decoration: ShapeDecoration(shape: const StadiumBorder(), color: ink.withValues(alpha: 0.10)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (ring != null) ...[
                  SizedBox.square(
                    dimension: 18,
                    child: RepaintBoundary(child: CustomPaint(painter: ToastUndoRingPainter(ring!, ink))),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  maxLines: 1,
                  style: holo.textStyles.secondary.copyWith(
                    fontSize: HoloFontSize.sm,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// Reports its child's size after layout (post-frame, only when it changes).
class _SizeReporter extends SingleChildRenderObjectWidget {
  const _SizeReporter({required this.onSize, super.child});
  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSizeReporter(onSize);

  @override
  void updateRenderObject(BuildContext context, _RenderSizeReporter renderObject) => renderObject.onSize = onSize;
}

class _RenderSizeReporter extends RenderProxyBox {
  _RenderSizeReporter(this.onSize);
  ValueChanged<Size> onSize;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _last) return;
    _last = size;
    final s = size;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (attached) onSize(s);
    });
  }
}
