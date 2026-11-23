import 'dart:async';

import 'package:flutter/gestures.dart' show PointerSignalEvent;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/holo_motion.dart';
import '../theme/holo_theme_ext.dart';
import 'content_column.dart';
import 'glass_toasts.dart';
import 'toast_card.dart';
import 'toast_placement.dart';
import 'toast_queue.dart';

export 'toast_card.dart' show ToastFace, ToastMotion, ToastOriginClipper;
export 'toast_placement.dart' show ToastAnchor, ToastRoom;

/// Draws the [GlassToasts] queue above the whole app. Install it ONCE, in
/// `MaterialApp.builder`, around the navigator:
///
/// ```dart
/// builder: (context, child) => ToastHost(child: child ?? const SizedBox.shrink()),
/// ```
///
/// It sits above every route and dialog (z-order: dialogs 50,
/// toasts 60), so a toast survives pushes and pops. It reads
/// [glassToastsProvider] unless [controller] is given (tests).
///
/// Placement: the capsule's bottom sits 24 dp above the gesture bar, above
/// the keyboard, or 12 dp above the top-most visible [ToastAnchor] (Record
/// pill, composer, an open sheet). Over a `ToastAnchor(solid: true)` (sheets,
/// the recorder) and under reduce transparency the capsule is solid.
class ToastHost extends ConsumerStatefulWidget {
  const ToastHost({super.key, required this.child, this.controller});

  final Widget child;
  final GlassToasts? controller;

  @override
  ConsumerState<ToastHost> createState() => _ToastHostState();
}

class _ToastHostState extends ConsumerState<ToastHost> with ToastPlacementHost<ToastHost> {
  GlassToasts? _controller;
  final ToastQueue _queue = ToastQueue();
  final Map<int, Size> _sizes = {};
  late final AppLifecycleListener _lifecycle;

  bool _appActive = true;
  bool _held = false;

  /// A spread stack folds itself after this long with no touch on it: a
  /// toast's normal life. Folding goes on with each toast's own countdown.
  static const _spreadIdle = HoloMotion.toastVisibleAi;
  Timer? _spreadTimer;

  /// Fingers down on the toasts: the spread stack never folds under one.
  int _pointersOnToasts = 0;

  /// Frame time of the last new toast content: a tap within 250 ms of it
  /// doesn't dismiss it (the tap that caused the toast).
  Duration _lastShown = Duration.zero;

  GlassToasts get _c => _controller!;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (s) {
      final active = s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
      if (active != _appActive && mounted) setState(() => _appActive = active);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attach(widget.controller ?? ref.read(glassToastsProvider));
  }

  @override
  void didUpdateWidget(ToastHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    _attach(widget.controller ?? ref.read(glassToastsProvider));
  }

  void _attach(GlassToasts c) {
    if (identical(c, _controller)) return;
    _controller?.removeListener(_sync);
    _controller = c;
    c.addListener(_sync);
    _sync();
  }

  @override
  void dispose() {
    _controller?.removeListener(_sync);
    _spreadTimer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  // ---- Queue → entries ----

  void _sync() {
    final live = _c.toasts;
    _queue.sync(live, onNewContent: (t) {
      _lastShown = SchedulerBinding.instance.currentSystemFrameTimeStamp;
      _announce(t);
    });
    if (live.isEmpty) {
      _held = false;
      _pointersOnToasts = 0;
    }
    if (!_c.expanded) {
      _spreadTimer?.cancel();
      _spreadTimer = null;
    } else if (_spreadTimer == null) {
      _restartSpreadTimer();
    }
    schedulePlacement();
    if (mounted) setState(() {});
  }

  void _onExited(int id) {
    if (!mounted) return;
    setState(() {
      _queue.remove(id);
      _sizes.remove(id);
    });
  }

  void _announce(HoloToast t) {
    if (!mounted) return;
    final view = View.maybeOf(context);
    if (view == null) return;
    SemanticsService.sendAnnouncement(
      view,
      t.announcement,
      Directionality.maybeOf(context) ?? TextDirection.ltr,
      assertiveness: t.kind == ToastKind.error ? Assertiveness.assertive : Assertiveness.polite,
    );
  }

  @override
  Size? get frontToastSize {
    final live = _c.toasts;
    return live.isEmpty ? null : _sizes[live.first.id];
  }

  // ---- Gestures ----

  void _onAppPointerDown(PointerDownEvent _) {
    if (_c.toasts.isEmpty) return;
    final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    if (now - _lastShown < const Duration(milliseconds: 250)) return;
    if (_c.expanded) {
      _c.setExpanded(false);
    } else {
      _c.dismissPassive();
    }
  }

  void _restartSpreadTimer() {
    _spreadTimer?.cancel();
    _spreadTimer = Timer(_spreadIdle, _onSpreadIdle);
  }

  void _onSpreadIdle() {
    _spreadTimer = null;
    if (!mounted || !_c.expanded) return;
    // A finger on the stack, the app in the background, or a screen reader
    // (which keeps a spread stack up, as before): wait another round.
    final accessible = MediaQuery.maybeAccessibleNavigationOf(context) ?? false;
    if (_pointersOnToasts > 0 || _held || !_appActive || accessible) {
      _restartSpreadTimer();
      return;
    }
    _c.setExpanded(false);
  }

  /// Any touch on the spread stack (tap, scroll, drag) starts its idle time again.
  void _onToastsTouched() {
    if (_c.expanded) _restartSpreadTimer();
  }

  void _onHeld(bool held) {
    if (mounted && held != _held) setState(() => _held = held);
  }

  void _onTapCard(HoloToast t) {
    if (_c.toasts.length > 1 && !_c.expanded) {
      _c.setExpanded(true);
    } else if (t.onTap != null) {
      _c.runTap(t.id);
    }
  }

  void _pointerOffToasts() {
    if (_pointersOnToasts > 0) _pointersOnToasts--;
    _onToastsTouched();
  }

  void _onSize(int id, Size s) {
    if (_sizes[id] == s || !mounted) return;
    setState(() => _sizes[id] = s);
  }

  // ---- Build ----

  @override
  Widget build(BuildContext context) {
    scheduleFrontTop();
    return GlassToastsScope(
      controller: _c,
      child: placementScope(
        Stack(
          fit: StackFit.passthrough,
          children: [
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _onAppPointerDown,
              child: widget.child,
            ),
            // Wide screens: toasts sit in the pages' content column.
            if (_queue.entries.isNotEmpty) Positioned.fill(child: HoloContentColumn(child: _buildLayer(context))),
          ],
        ),
      ),
    );
  }

  Widget _buildLayer(BuildContext context) {
    final holo = context.holo;
    final bottom = bottomOf(context);

    final live = _c.toasts;
    final frontSize = live.isEmpty ? null : _sizes[live.first.id];
    final expanded = _c.expanded;
    final accessible = MediaQuery.maybeAccessibleNavigationOf(context) ?? false;
    final paused = expanded || _held || !_appActive;

    // Expanded: each card above the previous, 8 dp apart.
    final expandedY = <int, double>{};
    var acc = 0.0;
    for (final t in live) {
      expandedY[t.id] = -acc;
      acc += (_sizes[t.id]?.height ?? 56) + HoloSpace.s2;
    }

    final cards = <Widget>[];
    for (final id in _queue.z.reversed) {
      final e = _queue.entries[id]!;
      cards.add(ToastCard(
        key: ValueKey(id),
        toast: e.toast,
        controller: _c,
        index: e.index,
        leaving: e.leaving,
        expanded: expanded,
        expandedY: expandedY[id] ?? 0,
        frontSize: e.index == 0 ? null : frontSize,
        solid: e.toast.solid || overSolid,
        paused: paused || (accessible && e.toast.undo != null),
        originRectOf: originRectOf,
        onSize: (s) => _onSize(id, s),
        onExited: () => _onExited(id),
        onHeld: _onHeld,
        onTap: () => _onTapCard(e.toast),
      ));
    }

    return DefaultTextStyle(
      style: holo.textStyles.secondary,
      child: Padding(
        padding: EdgeInsets.fromLTRB(HoloSpace.s4, 0, HoloSpace.s4, bottom),
        // No BackdropGroup: stacked cards overlap, and filters that share a
        // backdrop key read it once, so the front card would not blur the
        // cards behind it. Each card does its own read (cards paint back to
        // front, so the front one sees the rest).
        child: Listener(
          onPointerDown: (_) {
            _pointersOnToasts++;
            _onToastsTouched();
          },
          onPointerMove: (_) => _onToastsTouched(),
          onPointerUp: (_) => _pointerOffToasts(),
          onPointerCancel: (_) => _pointerOffToasts(),
          onPointerSignal: (PointerSignalEvent _) => _onToastsTouched(),
          child: Stack(
            alignment: Alignment.bottomCenter,
            clipBehavior: Clip.none,
            children: cards,
          ),
        ),
      ),
    );
  }
}
