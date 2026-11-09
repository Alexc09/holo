import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/holo_icon.dart';

/// A small round glass button that offers a jump to the top or the bottom of
/// a long list once the user has scrolled a long way towards it (D16).
///
/// Wraps the list itself ([child], driven by [controller]). Only the user's
/// own drags and the flings that follow them count: a programmatic scroll
/// (a citation glide, following the playing line) starts without drag
/// details and leaves the scroll direction idle, so it never shows it.
class JumpToEnd extends StatefulWidget {
  const JumpToEnd({super.key, required this.controller, required this.bottom, required this.child, this.onJump});

  final ScrollController controller;

  /// Gap between the button and the bottom of this widget (above the bottom
  /// bars and the safe area).
  final double bottom;

  /// Called on a tap, before the list moves.
  final VoidCallback? onJump;
  final Widget child;

  /// A run of this many screens in one direction shows the button.
  static const double runScreens = 1.5;

  /// Lists shorter than this many screens never show it.
  static const double minScreens = 3;

  /// A fling at least this fast (px/s) shows it at once.
  static const double flingVelocity = 3000;

  /// Hides this long after scrolling stops.
  static const Duration idle = Duration(milliseconds: 1600);

  /// Closer than this to the end it points at, it hides.
  static const double endSlack = 48;

  /// While shown, scrolling back this far swaps the direction.
  static const double swapAfter = 48;

  /// A tap animates the whole way, longer for a longer way: [HoloMotion.m]
  /// (300 ms) for one screen or less, times the square root of the screens
  /// beyond that, never over this.
  static const Duration maxGlide = Duration(milliseconds: 1000);

  /// How long a tap's glide over [screens] screens runs.
  static Duration glideFor(double screens) => Duration(
      milliseconds: (HoloMotion.m.inMilliseconds * math.sqrt(math.max(screens, 1))).round().clamp(0, maxGlide.inMilliseconds));

  @override
  State<JumpToEnd> createState() => _JumpToEndState();
}

class _JumpToEndState extends State<JumpToEnd> {
  bool _shown = false;
  bool _down = true;
  bool _turnAnimates = false;
  // A user drag (and the fling after it) is moving the list.
  bool _user = false;
  double _run = 0;
  int _runSign = 0;
  Duration? _lastFlingAt;
  Timer? _idle;
  int _jumpSerial = 0;

  @override
  void dispose() {
    _idle?.cancel();
    super.dispose();
  }

  void _show(bool down) {
    if (_shown && _down == down) return;
    setState(() {
      _turnAnimates = _shown;
      _shown = true;
      _down = down;
    });
  }

  void _hide() {
    _idle?.cancel();
    if (_shown) setState(() => _shown = false);
  }

  void _resetRun() {
    _run = 0;
    _runSign = 0;
    _lastFlingAt = null;
  }

  static bool _longEnough(ScrollMetrics m) =>
      m.maxScrollExtent - m.minScrollExtent + m.viewportDimension >= JumpToEnd.minScreens * m.viewportDimension;

  static bool _atEnd(ScrollMetrics m, bool down) =>
      down ? m.pixels >= m.maxScrollExtent - JumpToEnd.endSlack : m.pixels <= m.minScrollExtent + JumpToEnd.endSlack;

  bool _onNotification(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollStartNotification) {
      _idle?.cancel();
      _user = n.dragDetails != null;
      if (!_user) _resetRun();
    } else if (n is UserScrollNotification) {
      _user = n.direction != ScrollDirection.idle;
      if (_user) {
        _idle?.cancel();
        _jumpSerial++; // a touch takes over from a jump in progress
      }
    } else if (n is ScrollUpdateNotification) {
      _onUpdate(n);
    } else if (n is ScrollEndNotification) {
      _idle?.cancel();
      _idle = Timer(JumpToEnd.idle, () {
        if (!mounted) return;
        _resetRun();
        _hide();
      });
    }
    return false;
  }

  void _onUpdate(ScrollUpdateNotification n) {
    final m = n.metrics;
    if (_shown && (_atEnd(m, _down) || !_longEnough(m))) _hide();
    final delta = n.scrollDelta ?? 0;
    // The bounce past an edge runs against the gesture: not a reversal.
    if (!_user || delta == 0 || m.outOfRange) {
      _lastFlingAt = null;
      return;
    }
    _idle?.cancel();
    final sign = delta > 0 ? 1 : -1;
    if (sign != _runSign) {
      _runSign = sign;
      _run = 0;
    }
    _run += delta.abs();
    final down = sign > 0;
    if (!_longEnough(m) || _atEnd(m, down)) return;

    var fast = false;
    if (n.dragDetails == null) {
      // The fling after the drag: its speed between two frames.
      final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
      final last = _lastFlingAt;
      _lastFlingAt = now;
      if (last != null && now > last) {
        fast = delta.abs() / ((now - last).inMicroseconds / 1e6) >= JumpToEnd.flingVelocity;
      }
    } else {
      _lastFlingAt = null;
    }

    if (_shown ? _down != down && _run >= JumpToEnd.swapAfter : fast || _run >= JumpToEnd.runScreens * m.viewportDimension) {
      _show(down);
    }
  }

  Future<void> _jump() async {
    final c = widget.controller;
    if (!_shown || !c.hasClients) return;
    final down = _down;
    final serial = ++_jumpSerial;
    HoloHaptics.light();
    _hide();
    _resetRun();
    widget.onJump?.call();
    final p = c.position;
    double end() => down ? p.maxScrollExtent : p.minScrollExtent;
    bool stale() => !mounted || serial != _jumpSerial || !c.hasClients;

    // Stops a fling still running (and leaves the direction idle).
    p.jumpTo(p.pixels);
    if (context.reduceMotion) {
      p.jumpTo(end());
    } else {
      // The whole way, so the list is seen to travel; rows build as they
      // pass, a few dozen a frame at most even for thousands of lines.
      // ScrollController positions are ScrollPositionWithSingleContext.
      final glide = _GlideToEnd(
        p as ScrollActivityDelegate,
        vsync: p.context.vsync,
        from: p.pixels,
        end: end,
        duration: JumpToEnd.glideFor((end() - p.pixels).abs() / p.viewportDimension),
      );
      p.beginActivity(glide);
      await glide.done;
      if (stale() || !glide.arrived) return; // a touch stopped it
    }
    // A lazy list only estimates its length until its last rows are built:
    // follow the real end for a few frames.
    for (var i = 0; i < 4 && down; i++) {
      await SchedulerBinding.instance.endOfFrame;
      if (stale() || (p.maxScrollExtent - p.pixels).abs() < .5) return;
      p.jumpTo(p.maxScrollExtent);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduce = context.reduceMotion;
    return Stack(
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollNotification>(onNotification: _onNotification, child: widget.child),
        PositionedDirectional(
          end: HoloSpace.screenSide,
          bottom: widget.bottom,
          child: IgnorePointer(
            ignoring: !_shown,
            child: ExcludeSemantics(
              excluding: !_shown,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: _shown ? 1 : 0),
                // Exits run shorter than the entrance.
                duration: reduce ? HoloMotion.reducedMotionFade : (_shown ? HoloMotion.s : HoloMotion.xs),
                curve: HoloMotion.out,
                builder: (context, v, _) => JumpToEndButton(
                  shown: v,
                  down: _down,
                  onTap: _jump,
                  turnDuration: _turnAnimates && !reduce ? HoloMotion.s : Duration.zero,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The jump button itself at [shown] (0 hidden … 1 shown: it rises 12 dp and
/// its glass fades in), pointing down or up. [JumpToEnd] animates [shown];
/// the Help demos (D26) drive it from their clock.
class JumpToEndButton extends StatelessWidget {
  const JumpToEndButton({super.key, required this.shown, required this.down, required this.onTap, this.turnDuration = Duration.zero});

  final double shown;
  final bool down;
  final VoidCallback onTap;

  /// How long a change of [down] turns the arrow.
  final Duration turnDuration;

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      offset: Offset(0, context.motionDistance(12) * (1 - shown)),
      child: HoloPressable(
        onTap: onTap,
        semanticLabel: down ? 'Jump to bottom' : 'Jump to top',
        focusRadius: HoloSpace.touchTargetMin / 2,
        // At 0 the glass paints nothing and builds no blur.
        child: GlassSurface(
          opacity: shown,
          borderRadius: BorderRadius.circular(HoloRadius.pill),
          child: SizedBox.square(
            dimension: HoloSpace.touchTargetMin,
            child: Center(
              child: AnimatedRotation(
                turns: down ? .5 : 0,
                duration: turnDuration,
                curve: HoloMotion.out,
                child: HoloIcon(HoloIcons.arrowUp, size: 20, color: context.holo.accentInk),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Glides a scroll position to an end that may still move: a lazy list only
/// estimates its length until its last rows are built, and a chat grows while
/// an answer streams. The animation runs t from 0 to 1 on the curve, and each
/// frame covers the curve's share of what is left to the end as it is now, so
/// a changed estimate only bends the rest of the way: the list never steps
/// back and lands on the real end without a snap. A touch stops it as it
/// stops any animateTo: the position starts holding, which disposes this.
class _GlideToEnd extends DrivenScrollActivity {
  _GlideToEnd(super.delegate, {required super.vsync, required this.from, required this.end, required super.duration})
      : _at = from,
        super(from: 0, to: 1, curve: Curves.easeInOutCubic);

  final double from;
  final double Function() end;
  double _at;
  double _t = 0;

  /// Ran to the end (not stopped by a touch or another scroll).
  bool get arrived => _t == 1;

  @override
  bool applyMoveTo(double value) {
    final share = value >= 1 ? 1.0 : (value - _t) / (1 - _t);
    _t = value;
    _at += (end() - _at) * share;
    return delegate.setPixels(_at).abs() < precisionErrorTolerance;
  }

  // In pixels per second, not t per second (a drag carries it over).
  @override
  double get velocity => (end() - from) * super.velocity;
}
