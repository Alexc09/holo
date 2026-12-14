// Gesture-driven sheet with detents.
// Not a DraggableScrollableSheet: that one snaps with a
// fixed tween, no velocity hand-off and no projection.
//
// - One unbounded AnimationController holds the sheet's top in px. The sheet
//   is always laid out at its full height and only translated, so dragging
//   never relays out the content.
// - Drag from the handle/header (and, optionally, the body when it is scrolled
//   to the top): 1:1, rubber band above the top detent (dimension H·.25) and
//   below the lowest (H·.4) unless it can be dismissed.
// - Release: snap to the detent nearest the momentum-projected point, on a
//   spring (.42) that carries the finger's velocity; bounce .12 only after a
//   flick (> 700 px/s). Dismiss when the projection passes 45 % of the lowest
//   visible height (only if `dismissible`). A sheet that isn't dismissible
//   but has `onPulledDown` follows the finger 1:1 below the lowest detent and
//   calls it when released more than half that height down (the recorder
//   then tucks itself away, as on Back); a smaller pull snaps back.
// - Material: glass at the lower detents; between 60 % and 100 % of the way to
//   the top detent the fill lerps to opaque, and the live BackdropFilter is
//   removed once it is (no pop, no blur cost at full height).
// - Android back at a higher detent collapses one step; at the lowest it calls
//   `onBackAtLowest` (the recorder collapses to its slim bar — never a discard
//   prompt on a reflex gesture), else dismisses (if dismissible), else lets the
//   route pop.
// - Reduced motion: entrance is a 150 ms fade at rest; detent changes (a
//   drag release, a tap, Back) jump, so nothing riding `expansion` (the
//   recorder's controls) slides.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import 'content_column.dart';
import 'full_screen_overlay.dart' show BackdropSnapshot, HoloGrabHandle, HoloPanelSurface;
import 'grow_from.dart';
import 'holo_screen_background.dart';
import 'toast_host.dart' show ToastAnchor;

/// Drives and observes a [SpringSheet]. Create one per sheet (or let the sheet
/// make its own and reach it with [SpringSheet.of]).
class SpringSheetController {
  _SpringSheetState? _state;

  final ValueNotifier<double> _expansion = ValueNotifier<double>(0);
  final ValueNotifier<int> _detent = ValueNotifier<int>(0);

  /// 0 at the lowest detent → 1 at the highest (clamped). Feed it to an
  /// `AnimatedBuilder` for per-frame transforms (recorder orb ×1→1.5 etc.).
  ValueListenable<double> get expansion => _expansion;

  /// Index of the detent the sheet rests at (or is heading to).
  ValueListenable<int> get detent => _detent;

  /// The sheet's current top offset in px from the top of its area, live.
  double get offset => _state?._y.value ?? 0;

  /// The sheet's current left (= right) inset in px on a wide screen: the
  /// content column's side band at the lower detents, 0 once it is full
  /// screen (see [SpringSheet]).
  double get inset => _state == null ? 0 : _state!._insetAt(_state!._y.value);

  bool get isAttached => _state != null;

  /// Springs to detent [index] (index into `SpringSheet.detents`).
  Future<void> animateTo(int index) => _state?._snapTo(index) ?? Future<void>.value();

  /// Plays the exit and then calls `onDismissed`.
  ///
  /// - default: slides off the bottom on `sheetClose` (.3).
  /// - [sinkBy]: sinks that many px instead (recorder Stop: 72) — combine with
  ///   [fade] to fade out while sinking.
  /// - [velocity]: px/s handed to the exit spring (a flick).
  Future<void> close({double? sinkBy, bool fade = false, double velocity = 0, HoloSpring? spring}) =>
      _state?._close(sinkBy: sinkBy, fade: fade, velocity: velocity, spring: spring) ?? Future<void>.value();

  void dispose() {
    _expansion.dispose();
    _detent.dispose();
  }
}

/// A bottom sheet the finger drives, with detents.
///
/// Put it in a full-screen area (a non-opaque route's page, or a `Stack` over
/// Home); it fills its constraints and translates itself. Detents are visible
/// fractions of that area's height minus the top safe area (unless
/// [coverStatusBar]), ascending, e.g. `[0.5, 1.0]`.
///
/// The sheet is laid out at full height at every detent: content near the top
/// is what shows at a low detent (keep primary controls there), the rest is
/// below the screen edge until it is expanded.
///
/// Wide screens: the sheet is as wide as the pages' content column
/// ([HoloLayout]); going full screen (top detent ≥ 1) its ground widens to
/// the whole screen with the full-screen fade, while the content stays in the
/// column.
class SpringSheet extends StatefulWidget {
  const SpringSheet({
    super.key,
    this.controller,
    this.detents = const [0.5, 1.0],
    this.initialDetent = 0,
    this.header,
    required this.child,
    this.showHandle = true,
    this.dragFromBody = true,
    this.dismissible = true,
    this.onDismissed,
    this.onBackAtLowest,
    this.onPulledDown,
    this.onDetentChanged,
    this.animateIn = true,
    this.enterFrom = 1.0,
    this.enterSpring = HoloMotion.sheetOpen,
    this.settleSpring = const HoloSpring(0.42),
    this.flickVelocity = 700,
    this.flickBounce = 0.12,
    this.scrimColor,
    this.backdrop,
    this.solidAtTop = true,
    this.coverStatusBar = false,
    this.borderRadius = HoloRadius.sheet,
  }) : assert(detents.length > 0);

  final SpringSheetController? controller;

  /// Visible fractions (0..1] of the available height, ascending.
  final List<double> detents;
  final int initialDetent;

  /// Drag region above the body (title row, buttons stay tappable). The grab
  /// handle is drawn above it when [showHandle].
  final Widget? header;
  final Widget child;
  final bool showHandle;

  /// Pulling the body down while it is scrolled to the top drags the sheet.
  /// The body's scrollable should use `AlwaysScrollableScrollPhysics(parent:
  /// ClampingScrollPhysics())`. Off for the recorder (drag only from the top).
  final bool dragFromBody;

  /// Dragging below the lowest detent can dismiss. The recorder passes false
  /// ("dragging never discards").
  final bool dismissible;

  /// After the exit has played (drag dismiss, scrim tap, back, `close()`).
  final VoidCallback? onDismissed;

  /// Android back at the lowest detent. See the file header.
  final VoidCallback? onBackAtLowest;

  /// Released more than half the lowest visible height below the lowest
  /// detent (only when not [dismissible]). The sheet doesn't close itself:
  /// the owner does (the recorder collapses to its bar, as on Back).
  final VoidCallback? onPulledDown;
  final ValueChanged<int>? onDetentChanged;

  final bool animateIn;

  /// Entrance start, as a fraction of the resting visible height below the
  /// rest position (1 = from fully off screen; the recorder uses .22 under
  /// its ghost).
  final double enterFrom;
  final HoloSpring enterSpring;

  /// Spring after a release / detent change (bounce added only after a flick).
  final HoloSpring settleSpring;
  final double flickVelocity;
  final double flickBounce;

  /// Optional dim behind the sheet, fading with how far the sheet is in. A
  /// tap on it dismisses (if [dismissible]).
  final Color? scrimColor;

  /// A pre-blurred snapshot of what is under the sheet (see
  /// `BackdropSnapshot.capture`). When set, the glass shows it instead of a
  /// live `BackdropFilter` (the recorder must not re-blur Home every
  /// frame for an hour). Not owned: the caller disposes it.
  final BackdropSnapshot? backdrop;

  /// Lerp glass → opaque over the last 40 % towards the top detent.
  final bool solidAtTop;

  /// Let the top detent reach under the status bar (the content then pads
  /// itself). Default: the sheet stops below it.
  final bool coverStatusBar;
  final double borderRadius;

  /// The controller of the sheet around [context].
  static SpringSheetController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_SheetScope>();
    assert(scope != null, 'SpringSheet.of() called outside a SpringSheet');
    return scope!.controller;
  }

  @override
  State<SpringSheet> createState() => _SpringSheetState();
}

class _SpringSheetState extends State<SpringSheet> with TickerProviderStateMixin {
  late final AnimationController _y = AnimationController.unbounded(vsync: this);

  /// Overall opacity (reduced-motion entrance/exit, fading close).
  late final AnimationController _fade = AnimationController(
    vsync: this,
    value: 1,
    duration: HoloMotion.reducedMotionFade,
    animationBehavior: AnimationBehavior.preserve,
  );

  SpringSheetController? _ownController;
  SpringSheetController get _controller => widget.controller ?? (_ownController ??= SpringSheetController());

  double _height = 0; // available height (sheet area)
  double _top = 0; // y of the highest possible top (status bar inset)
  double _side = 0; // content column side band (wide screens)
  late int _detentIndex = widget.initialDetent.clamp(0, widget.detents.length - 1);
  bool _entered = false;
  bool _closing = false;
  bool _dragging = false;
  double _dragRaw = 0;
  double? _closeFrom;
  double? _closeTo;
  bool _closeFades = false;

  @override
  void initState() {
    super.initState();
    _controller._state = this;
    _controller._detent.value = _detentIndex;
    _y.addListener(_syncExpansion);
  }

  @override
  void didUpdateWidget(SpringSheet old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      (old.controller ?? _ownController)?._state = null;
      _controller._state = this;
    }
    // New detents (the recorder's half sheet when the phone turns): a
    // resting sheet moves to its detent's new place.
    if (!listEquals(old.detents, widget.detents) && _height > 0 && !_dragging && !_closing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_dragging && !_closing) _y.value = _yFor(_detentIndex);
      });
    }
  }

  @override
  void dispose() {
    _y.removeListener(_syncExpansion);
    if (_controller._state == this) _controller._state = null;
    _ownController?.dispose();
    _y.dispose();
    _fade.dispose();
    super.dispose();
  }

  bool get _rm => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  double get _available => math.max(1, _height - _top);
  double _yFor(int i) => _top + _available * (1 - widget.detents[i].clamp(0.0, 1.0));
  double get _yHigh => _yFor(widget.detents.length - 1);
  double get _yLow => _yFor(0);

  /// How opaque / full-screen the sheet is at [y]: 0 below 60 % of the way
  /// to the top detent, 1 there.
  double _solidAt(double y) => !widget.solidAtTop || (widget.detents.length < 2 && widget.detents.first < 1)
      ? 0.0
      : ((_expansionAt(y) - 0.6) / 0.4).clamp(0.0, 1.0);

  /// Left/right inset of the sheet's surface at [y] (see [SpringSheet]).
  double _insetAt(double y) => _side * (1 - (widget.detents.reduce(math.max) >= 1 ? _solidAt(y) : 0.0));

  double _expansionAt(double y) {
    final span = _yLow - _yHigh;
    if (span <= 0) return widget.detents.first >= 1 ? 1 : 0;
    return ((_yLow - y) / span).clamp(0.0, 1.0);
  }

  bool _syncScheduled = false;

  void _syncExpansion() {
    if (_height == 0) return;
    // Never notify listeners from inside build/layout (the sheet's own
    // LayoutBuilder sets the first value); defer to after the frame.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      if (_syncScheduled) return;
      _syncScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _syncScheduled = false;
        if (mounted) _controller._expansion.value = _expansionAt(_y.value);
      });
      return;
    }
    _controller._expansion.value = _expansionAt(_y.value);
  }

  void _setDetent(int i) {
    if (i == _detentIndex) return;
    setState(() => _detentIndex = i);
    _controller._detent.value = i;
    widget.onDetentChanged?.call(i);
  }

  void _layout(double height, double top) {
    final first = _height == 0;
    if (height == _height && top == _top) return;
    final oldRest = first ? null : _yFor(_detentIndex);
    _height = height;
    _top = top;
    if (first) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _enter());
      final rest = _yFor(_detentIndex);
      _y.value = widget.animateIn && !_rm
          ? rest + widget.enterFrom * (height - rest) + (widget.enterFrom >= 1 ? 24 : 0)
          : rest;
      if (widget.animateIn && _rm) _fade.value = 0;
    } else if (!_dragging && !_closing && oldRest != null && (_y.value - oldRest).abs() < 0.5) {
      // Rotation / insets changed while resting: stay on the detent.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_dragging && !_closing) _y.value = _yFor(_detentIndex);
      });
    }
  }

  void _enter() {
    if (!mounted || _entered) return;
    _entered = true;
    if (!widget.animateIn) return;
    if (_rm) {
      _fade.forward();
    } else {
      springController(_y, _yFor(_detentIndex), widget.enterSpring);
    }
  }

  Future<void> _snapTo(int index, {double velocity = 0}) async {
    if (_closing || !mounted) return;
    final i = index.clamp(0, widget.detents.length - 1);
    _setDetent(i);
    final target = _yFor(i);
    if (_rm) {
      _y.value = target; // stops any running settle
      return;
    }
    final base = widget.settleSpring;
    final s = velocity.abs() > widget.flickVelocity
        ? HoloSpring(base.response, math.max(base.bounce, widget.flickBounce))
        : base;
    final f = springController(_y, target, s, velocity: velocity);
    try {
      await f.orCancel;
    } on TickerCanceled {
      // interrupted by a drag or another snap
    }
  }

  Future<void> _close({double? sinkBy, bool fade = false, double velocity = 0, HoloSpring? spring}) async {
    if (_closing || !mounted) return;
    _closing = true;
    _dragging = false;
    setState(() {});
    try {
      if (_rm) {
        await _fade.reverse().orCancel;
      } else {
        final from = _y.value;
        final to = sinkBy != null ? from + sinkBy : _height + 24;
        _closeFrom = from;
        _closeTo = to;
        _closeFades = fade;
        await springController(_y, to, spring ?? HoloMotion.sheetClose, velocity: velocity).orCancel;
      }
    } on TickerCanceled {
      return;
    }
    if (mounted) widget.onDismissed?.call();
  }

  // ── Drag ──────────────────────────────────────────────────────────────────

  void _dragStart([DragStartDetails? _]) {
    if (_closing) return;
    _y.stop();
    _dragRaw = _y.value;
    setState(() => _dragging = true);
  }

  void _dragUpdate(double dy) {
    if (!_dragging) return;
    _dragRaw += dy;
    final high = _yHigh, low = _yLow;
    double y = _dragRaw;
    if (y < high) {
      y = high + rubberBand(y - high, _height * 0.25);
    } else if (y > low && !widget.dismissible && widget.onPulledDown == null) {
      y = low + rubberBand(y - low, _height * 0.4);
    }
    _y.value = y;
  }

  void _dragEnd(double velocity) {
    if (!_dragging) return;
    setState(() => _dragging = false);
    final y = _y.value;
    final projected = y + projectMomentum(velocity);
    final low = _yLow;
    final lowVisible = _height - low;
    if (widget.dismissible && y > low && projected > low + lowVisible * 0.45) {
      _close(velocity: math.max(velocity, 0));
      return;
    }
    if (!widget.dismissible && widget.onPulledDown != null && y > low + lowVisible * 0.5) {
      widget.onPulledDown!();
      return;
    }
    final ys = [for (var i = 0; i < widget.detents.length; i++) _yFor(i)];
    final target = snapTarget(y, velocity, ys);
    _snapTo(ys.indexOf(target), velocity: velocity);
  }

  // ── Back ──────────────────────────────────────────────────────────────────

  bool get _canPop => _detentIndex == 0 && widget.onBackAtLowest == null && !widget.dismissible;

  void _onBack() {
    if (_closing) return;
    if (_detentIndex > 0) {
      _snapTo(_detentIndex - 1);
    } else if (widget.onBackAtLowest != null) {
      widget.onBackAtLowest!();
    } else if (widget.dismissible) {
      _close();
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final mq = MediaQuery.of(context);
    final dragRegion = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: _dragStart,
      onVerticalDragUpdate: (d) => _dragUpdate(d.delta.dy),
      onVerticalDragEnd: (d) => _dragEnd(d.velocity.pixelsPerSecond.dy),
      onVerticalDragCancel: () => _dragEnd(0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showHandle) HoloGrabHandle(top: 8, active: _dragging),
          if (widget.showHandle) const SizedBox(height: HoloSpace.s1),
          ?widget.header,
        ],
      ),
    );

    Widget body = widget.child;
    if (widget.dragFromBody) {
      body = PullDownRelay(onStart: _dragStart, onUpdate: _dragUpdate, onEnd: _dragEnd, child: body);
    }

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        dragRegion,
        Expanded(child: body),
      ],
    );

    return _SheetScope(
      controller: _controller,
      child: PopScope<Object?>(
        canPop: _canPop,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _onBack();
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            _layout(constraints.maxHeight, widget.coverStatusBar ? 0 : mq.padding.top);
            _side = HoloLayout.sideInset(constraints.maxWidth);
            final sheetHeight = _available;
            final surface = AnimatedBuilder(
              animation: Listenable.merge([_y, _fade]),
              builder: (context, child) => _surface(h, child!),
              child: content,
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                if (widget.scrimColor != null)
                  ExcludeSemantics(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.dismissible ? () => _close() : null,
                      child: AnimatedBuilder(
                        animation: Listenable.merge([_y, _fade]),
                        builder: (_, _) {
                          return ColoredBox(color: _scrimTint(_y.value)!);
                        },
                      ),
                    ),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: _top,
                  height: sheetHeight,
                  child: AnimatedBuilder(
                    animation: Listenable.merge([_y, _fade]),
                    builder: (context, child) {
                      final y = _y.value;
                      var opacity = _fade.value;
                      if (_closeFades && _closeFrom != null && _closeTo != null && _closeTo != _closeFrom) {
                        opacity *= (1 - (y - _closeFrom!) / (_closeTo! - _closeFrom!)).clamp(0.0, 1.0);
                      }
                      Widget out = Transform.translate(offset: Offset(0, y - _top), child: child);
                      if (opacity < 1) out = Opacity(opacity: opacity, child: out);
                      return out;
                    },
                    // Toasts sit above the sheet's top edge, solid;
                    // a sheet too tall for that keeps them at the bottom.
                    child: IgnorePointer(ignoring: _closing, child: ToastAnchor(solid: true, child: surface)),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The scrim colour at sheet position [y] (null without a scrim).
  Color? _scrimTint(double y) {
    final c = widget.scrimColor;
    if (c == null) return null;
    final t = _height == 0 ? 0.0 : ((_height - y) / math.max(1, _height - _yLow)).clamp(0.0, 1.0);
    return c.withValues(alpha: c.a * t * _fade.value);
  }

  static bool _covers(BackdropSnapshot? snap, Size screen) =>
      snap != null &&
      snap.rect.left <= 0.5 &&
      snap.rect.top <= 0.5 &&
      snap.rect.right >= screen.width - 0.5 &&
      snap.rect.bottom >= screen.height - 0.5;

  Widget _surface(HoloTheme h, Widget child) {
    final y = _y.value;
    final solid = h.solidGlass;
    final m = _solidAt(y);
    // Full screen (`.recorder.is-full`): the screen ground with its glows
    // (`--bg-screen`) fades in over the glass and the corners go square.
    final toFull = widget.detents.reduce(math.max) >= 1 ? m : 0.0;
    // Wide screens: the surface leaves the content column for the whole
    // screen as it goes full screen; the content stays in the column.
    final inset = _insetAt(y);
    final radius = BorderRadius.vertical(top: Radius.circular(widget.borderRadius * (1 - toFull)));
    final glassFill = solid ? h.background : h.glass.fillStrong;
    // Solid themes paint an opaque base below instead (see `inner`).
    final fill = solid ? const Color(0x00000000) : glassFill.withValues(alpha: glassFill.a * (1 - m));
    final screen = MediaQuery.sizeOf(context);
    // The snapshot shows the page as it was when the sheet opened. Once the
    // screen turns it covers only part of the new screen, so the sheet blurs
    // live instead (turning back uses the snapshot again).
    final snap = _covers(widget.backdrop, screen) ? widget.backdrop : null;
    final showSnapshot = snap != null && !solid && m < 1;
    final liveBlur = !solid && snap == null && m < 1 ? h.glass.blurStrong : 0.0;

    // Stable structure (keyed content), so toggling the snapshot never
    // rebuilds the sheet's content.
    final inner = Stack(
      fit: StackFit.passthrough,
      children: [
        if (showSnapshot)
          Positioned(
            left: snap.rect.left - inset,
            top: snap.rect.top - y,
            width: snap.rect.width,
            height: snap.rect.height,
            child: IgnorePointer(child: RawImage(image: snap.image, fit: BoxFit.fill, filterQuality: FilterQuality.low)),
          ),
        // The snapshot was taken before the scrim; CSS backdrop-filter blurs
        // the dimmed page, so dim the snapshot by the same scrim.
        if (showSnapshot && widget.scrimColor != null)
          Positioned.fill(child: IgnorePointer(child: ColoredBox(color: _scrimTint(y)!))),
        if (solid) Positioned.fill(child: ColoredBox(color: h.background)),
        // Lined up with the screen (glow geometry is screen-relative).
        if (m > 0)
          Positioned(
            left: -inset,
            top: -y,
            width: screen.width,
            height: screen.height,
            child: IgnorePointer(child: Opacity(opacity: m, child: const HoloScreenBackground())),
          ),
        KeyedSubtree(
          key: const ValueKey<String>('sheet-content'),
          child: ColoredBox(
            color: fill,
            child: Padding(padding: EdgeInsets.symmetric(horizontal: _side - inset), child: child),
          ),
        ),
      ],
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: HoloPanelSurface(
        borderRadius: radius,
        fill: const Color(0x00000000),
        blurSigma: liveBlur,
        shadow: h.shadowFloating,
        child: inner,
      ),
    );
  }
}

class _SheetScope extends InheritedWidget {
  const _SheetScope({required this.controller, required super.child});
  final SpringSheetController controller;

  @override
  bool updateShouldNotify(_SheetScope old) => old.controller != controller;
}

/// Turns "pull down while scrolled to the top" on a scrollable [child] into
/// drag callbacks, so a sheet or tray can be dragged from its body.
///
/// The scrollable must report overscroll at the top: give it
/// `AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics())` (Android
/// default physics clamp, so this is the native feel). Only the nearest
/// scrollable (notification depth 0) is watched.
class PullDownRelay extends StatefulWidget {
  const PullDownRelay({
    super.key,
    required this.child,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback onStart;

  /// Finger delta in px (positive = down).
  final ValueChanged<double> onUpdate;

  /// Release velocity in px/s (positive = down).
  final ValueChanged<double> onEnd;
  final bool enabled;

  @override
  State<PullDownRelay> createState() => _PullDownRelayState();
}

class _PullDownRelayState extends State<PullDownRelay> {
  bool _pulling = false;

  bool _onNotification(ScrollNotification n) {
    if (!widget.enabled || n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (n is OverscrollNotification && n.dragDetails != null && n.overscroll < 0 && n.metrics.extentBefore == 0) {
      if (!_pulling) {
        _pulling = true;
        widget.onStart();
      }
      widget.onUpdate(-n.overscroll);
    } else if (n is ScrollUpdateNotification && _pulling && n.dragDetails != null && (n.scrollDelta ?? 0) > 0) {
      // Finger went back up while the sheet was pulled: give the sheet the
      // movement first (the content may also scroll a little; harmless).
      widget.onUpdate(-n.scrollDelta!);
    } else if (n is ScrollEndNotification && _pulling) {
      _pulling = false;
      widget.onEnd(n.dragDetails?.velocity.pixelsPerSecond.dy ?? 0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(onNotification: _onNotification, child: widget.child);
}

/// Pushes a [SpringSheet] in its own non-opaque route (the page underneath
/// stays visible). Completes after the sheet has closed. Inside [builder],
/// `SpringSheet.of(context).close()` closes it.
Future<void> showSpringSheet(
  BuildContext context, {
  required WidgetBuilder builder,
  WidgetBuilder? headerBuilder,
  List<double> detents = const [0.5, 1.0],
  int initialDetent = 0,
  bool dismissible = true,
  bool dragFromBody = true,
  Color? scrimColor,
  BackdropSnapshot? backdrop,
}) {
  return Navigator.of(context).push(
    _SpringSheetRoute(
      builder: builder,
      headerBuilder: headerBuilder,
      detents: detents,
      initialDetent: initialDetent,
      dismissible: dismissible,
      dragFromBody: dragFromBody,
      scrimColor: scrimColor,
      backdrop: backdrop,
    ),
  );
}

class _SpringSheetRoute extends HoloSelfAnimatedRoute<void> {
  _SpringSheetRoute({
    required this.builder,
    required this.headerBuilder,
    required this.detents,
    required this.initialDetent,
    required this.dismissible,
    required this.dragFromBody,
    required this.scrimColor,
    required this.backdrop,
  });

  final WidgetBuilder builder;
  final WidgetBuilder? headerBuilder;
  final List<double> detents;
  final int initialDetent;
  final bool dismissible;
  final bool dragFromBody;
  final Color? scrimColor;
  final BackdropSnapshot? backdrop;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: SpringSheet(
        detents: detents,
        initialDetent: initialDetent,
        dismissible: dismissible,
        dragFromBody: dragFromBody,
        scrimColor: scrimColor ?? context.holo.scrim,
        backdrop: backdrop,
        onDismissed: finish,
        header: headerBuilder == null ? null : Builder(builder: headerBuilder!),
        child: Builder(builder: builder),
      ),
    );
  }
}
