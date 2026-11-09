import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../theme/holo_motion.dart';
import 'motion_fixes.dart';
import 'reduced_motion.dart';

/// The one response to a tap: the child presses down to
/// [scale] (.97) the moment a finger lands and comes back on release, 120 ms
/// each way on the strong ease-out (`HoloMotion.press` / `.out`). The curve
/// covers ~85 % of the travel in the first 40 ms, so even a quick tap shows.
/// Either direction restarts from the current scale.
///
/// Purely visual. It listens to raw pointer events through a [Listener], so it
/// never enters the gesture arena: taps, long-presses, double-taps, drags and
/// `SelectableText` gestures still go to the child (or to whatever wraps this
/// widget) exactly as before. Put the `onTap` on your own `GestureDetector` /
/// `InkWell` inside or outside it.
///
/// Inside a scrollable the press waits `kPressTimeout` (100 ms, the same hold
/// Flutter's tap recognizer and iOS use) before it shows, so a row the finger
/// lands on does not flash when a scroll or fling starts; a tap released
/// sooner still dips once. The press lets go as soon as the finger travels
/// past the touch slop. Set [delayInScrollable] to false for buttons that
/// should respond on the very first frame even inside a list.
///
/// Set [enabled] to false to release it programmatically (e.g. when a
/// long-hold lift takes over the row).
///
/// Full-width rows use `HoloMotionFixes.rowPressScale` (.985). Do not wrap
/// transcript segments: their `Listener` tap seeks and the now-playing
/// highlight is the feedback.
///
/// Reduced motion: no scale; the child dips to 80 % opacity instantly.
class PressScale extends StatefulWidget {
  const PressScale({
    super.key,
    required this.child,
    this.enabled = true,
    this.scale = HoloMotion.pressScale,
    this.alignment = Alignment.center,
    this.delayInScrollable = true,
  });

  final Widget child;

  /// When false the child never presses; turning it off mid-press releases.
  final bool enabled;

  /// Pressed scale. The design uses .97 everywhere ([HoloMotion.pressScale]);
  /// large rows use .985.
  final double scale;

  /// Origin of the scale.
  final Alignment alignment;

  /// Hold the press for `kPressTimeout` when inside a `Scrollable`.
  final bool delayInScrollable;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> with SingleTickerProviderStateMixin {
  // 0 = at rest, 1 = fully pressed.
  late final AnimationController _press = AnimationController(vsync: this, duration: HoloMotion.press);
  int? _pointer;
  Offset _downPosition = Offset.zero;
  Timer? _delay; // waiting out kPressTimeout inside a scrollable
  Timer? _dip; // a quick tap released before the delay: hold the dip briefly

  @override
  void didUpdateWidget(PressScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && (_pointer != null || _press.value != 0)) _release();
  }

  @override
  void dispose() {
    _delay?.cancel();
    _dip?.cancel();
    _press.dispose();
    super.dispose();
  }

  void _onDown(PointerDownEvent e) {
    if (!widget.enabled || _pointer != null) return;
    if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryMouseButton) return;
    _pointer = e.pointer;
    _downPosition = e.position;
    _dip?.cancel();
    if (widget.delayInScrollable && Scrollable.maybeOf(context) != null) {
      _delay = Timer(kPressTimeout, _pressDown);
    } else {
      _pressDown();
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    final slop = MediaQuery.maybeGestureSettingsOf(context)?.touchSlop ?? kTouchSlop;
    if ((e.position - _downPosition).distance > slop) _release();
  }

  void _onUp(PointerUpEvent e) {
    if (e.pointer != _pointer) return;
    if (_delay?.isActive ?? false) {
      // Tapped faster than the scroll hold: still show one dip.
      _delay!.cancel();
      _pointer = null;
      _pressDown();
      _dip = Timer(HoloMotion.press, _release);
      return;
    }
    _release();
  }

  void _onCancel(PointerCancelEvent e) {
    if (e.pointer == _pointer) _release();
  }

  void _pressDown() {
    if (!mounted || !widget.enabled) return;
    _animateTo(1);
  }

  void _animateTo(double target) {
    if (context.reduceMotion) {
      _press.value = target;
    } else {
      _press.animateTo(target, curve: HoloMotion.out);
    }
  }

  void _release() {
    _delay?.cancel();
    _dip?.cancel();
    _pointer = null;
    if (!mounted) return;
    _animateTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = context.reduceMotion;
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onCancel,
      child: AnimatedBuilder(
        animation: _press,
        child: widget.child,
        builder: (context, child) {
          final t = _press.value;
          // Same tree shape either way, so toggling reduced motion keeps state.
          return Opacity(
            opacity: reduce ? 1 - (1 - HoloMotionFixes.reducedPressOpacity) * t : 1,
            child: Transform.scale(
              scale: reduce ? 1 : 1 - (1 - widget.scale) * t,
              alignment: widget.alignment,
              child: child,
            ),
          );
        },
      ),
    );
  }
}
