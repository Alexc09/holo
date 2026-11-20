import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import '../theme/holo_tokens.dart';
import 'content_column.dart';
import 'glass_surface.dart';
import 'glass_toasts.dart';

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

/// Marks a widget toasts should sit above (and, with [origin], grow out of).
///
/// - Home's Record pill: `ToastAnchor(origin: true, child: pill)` — toasts
///   rise above it and grow out of it when no explicit origin is given.
/// - A composer / selection bar: `ToastAnchor(child: bar)`.
/// - A sheet, tray, drawer or the recorder: `ToastAnchor(solid: true, child:
///   sheetBody)` — toasts sit above its resting top edge and turn solid (no
///   glass on glass). If it leaves less than 140 dp above, the toast stays at
///   the bottom (solid).
///
/// Only anchors on a visible route count (a route covered by an opaque page
/// has `TickerMode` off). The edge is read when a toast is shown, when
/// anchors appear/disappear and when an anchor changes size, not every frame,
/// so a sheet being dragged does not drag the toast with it.
class ToastAnchor extends StatefulWidget {
  const ToastAnchor({
    super.key,
    required this.child,
    this.origin = false,
    this.solid = false,
    this.gap = 12,
  });

  final Widget child;

  /// Gap above the default origin (Home's Record pill): the toast
  /// bottom (safe + 92) minus the pill's top (safe + 66).
  static const double dockGap = 26;

  /// The default origin toasts grow out of (Home's Record pill).
  final bool origin;

  /// The anchored surface is glass/a sheet: toasts above it become solid.
  final bool solid;

  /// Space between the anchor's top edge and the toast.
  final double gap;

  @override
  State<ToastAnchor> createState() => _ToastAnchorState();
}

class _ToastAnchorState extends State<ToastAnchor> {
  _ToastHostState? _host;
  bool _tickerOn = true;

  /// The route this anchor is on (a tray's or sheet's own route, or a page).
  ModalRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final host = context.getInheritedWidgetOfExactType<_ToastHostScope>()?.state;
    _tickerOn = TickerMode.valuesOf(context).enabled;
    _route = ModalRoute.of(context);
    if (host != _host) {
      _host?._removeAnchor(this);
      _host = host;
      _host?._addAnchor(this);
    } else {
      _host?._anchorsChanged();
    }
  }

  @override
  void didUpdateWidget(ToastAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _host?._anchorsChanged();
  }

  @override
  void dispose() {
    _host?._removeAnchor(this);
    super.dispose();
  }

  /// Global rect, or null when not showing.
  Rect? get globalRect {
    if (!mounted || !_tickerOn) return null;
    return _globalRectOf(context.findRenderObject());
  }

  // A size change re-reads the edge (a tray growing as its chips load, a
  // composer gaining a line); a move alone (a sheet being dragged) doesn't.
  @override
  Widget build(BuildContext context) => NotificationListener<SizeChangedLayoutNotification>(
        onNotification: (_) {
          _host?._anchorsChanged();
          return false;
        },
        child: SizeChangedLayoutNotifier(child: widget.child),
      );
}

Rect? _globalRectOf(RenderObject? ro) {
  if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
  final r = ro.localToGlobal(Offset.zero) & ro.size;
  if (r.isEmpty || !r.isFinite) return null;
  return r;
}

class _ToastHostScope extends InheritedWidget {
  const _ToastHostScope({required this.state, required super.child});
  final _ToastHostState state;

  @override
  bool updateShouldNotify(_ToastHostScope oldWidget) => false;
}

class _Entry {
  _Entry(this.toast, this.index);
  HoloToast toast;
  int index;
  bool leaving = false;
}

class _ToastHostState extends ConsumerState<ToastHost> {
  GlassToasts? _controller;
  final Map<int, _Entry> _entries = {};

  /// Ids in paint order, front (newest) first.
  final List<int> _z = [];
  final Map<int, Size> _sizes = {};
  final Set<int> _announced = {};
  final Set<_ToastAnchorState> _anchors = {};
  late final AppLifecycleListener _lifecycle;

  bool _appActive = true;
  bool _held = false;
  double _anchorLift = 0;

  /// The route of the anchor that sets [_anchorLift] (null with no lift).
  ModalRoute<Object?>? _liftRoute;

  static const double _dockGap = ToastAnchor.dockGap;
  bool _overSolid = false;
  bool _placementScheduled = false;

  /// The front capsule's global rect while one shows, else null. Read by
  /// [ToastRoom].
  final ValueNotifier<Rect?> _frontRect = ValueNotifier(null);

  /// The route of the anchor lifting the published [_frontRect] (null when
  /// it sits at the bottom). Set together with it.
  ModalRoute<Object?>? _frontLiftRoute;
  bool _frontTopScheduled = false;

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
    _lifecycle.dispose();
    _frontRect.dispose();
    super.dispose();
  }

  // ---- Queue → entries ----

  void _sync() {
    final live = _c.toasts;
    final ids = <int>{};
    for (var i = 0; i < live.length; i++) {
      final t = live[i];
      ids.add(t.id);
      final e = _entries[t.id];
      if (e == null) {
        _entries[t.id] = _Entry(t, i);
        _z.insert(0, t.id);
      } else {
        e
          ..toast = t
          ..index = i
          ..leaving = false;
      }
      if (_announced.add(t.contentId)) {
        _lastShown = SchedulerBinding.instance.currentSystemFrameTimeStamp;
        _announce(t);
      }
    }
    for (final e in _entries.values) {
      if (!ids.contains(e.toast.id)) e.leaving = true;
    }
    if (live.isEmpty) _held = false;
    _schedulePlacement();
    if (mounted) setState(() {});
  }

  void _onExited(int id) {
    if (!mounted) return;
    setState(() {
      _entries.remove(id);
      _z.remove(id);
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

  // ---- Anchors / placement ----

  void _addAnchor(_ToastAnchorState a) {
    _anchors.add(a);
    _anchorsChanged();
  }

  void _removeAnchor(_ToastAnchorState a) {
    _anchors.remove(a);
    _anchorsChanged();
  }

  void _anchorsChanged() => _schedulePlacement();

  void _schedulePlacement() {
    if (_placementScheduled) return;
    _placementScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _placementScheduled = false;
      _updatePlacement();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _updatePlacement() {
    if (!mounted) return;
    final hostBox = context.findRenderObject();
    if (hostBox is! RenderBox || !hostBox.hasSize) return;
    final h = hostBox.size.height;
    var lift = 0.0;
    var solid = false;
    ModalRoute<Object?>? liftRoute;
    for (final a in _anchors) {
      final r = a.globalRect;
      if (r == null) continue;
      final top = hostBox.globalToLocal(r.topLeft).dy;
      if (top <= 0 || top >= h) continue;
      if (a.widget.solid) solid = true;
      // Over Home's Record pill toasts sit at safe + 92 px,
      // and the pill's top is at safe + 66: a 26 px gap.
      final l = h - top + (a.widget.origin ? _dockGap : a.widget.gap);
      if (l > h - 140) continue; // no room above a tall sheet: stay at the bottom
      if (l > lift) {
        lift = l;
        liftRoute = a._route;
      }
    }
    if (lift != _anchorLift || solid != _overSolid || liftRoute != _liftRoute) {
      setState(() {
        _anchorLift = lift;
        _overSolid = solid;
        _liftRoute = liftRoute;
      });
    }
  }

  /// The global rect a toast grows out of, or null.
  Rect? _originRectOf(HoloToast t) {
    if (t.origin != null) return _visible(_globalRectOf(t.origin!.currentContext?.findRenderObject()));
    if (_anchors.any((a) => a.widget.solid && a.globalRect != null)) return null;
    for (final a in _anchors) {
      if (!a.widget.origin) continue;
      final r = _visible(a.globalRect);
      if (r != null) return r;
    }
    return null;
  }

  Rect? _visible(Rect? r) {
    if (r == null) return null;
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    return screen.overlaps(r) ? r : null;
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

  void _onHeld(bool held) {
    if (held != _held) setState(() => _held = held);
  }

  void _onTapCard(HoloToast t) {
    if (_c.toasts.length > 1 && !_c.expanded) {
      _c.setExpanded(true);
    } else if (t.onTap != null) {
      _c.runTap(t.id);
    }
  }

  void _onSize(int id, Size s) {
    if (_sizes[id] == s || !mounted) return;
    setState(() => _sizes[id] = s);
  }

  // ---- Build ----

  @override
  Widget build(BuildContext context) {
    _scheduleFrontTop();
    return GlassToastsScope(
      controller: _c,
      child: _ToastHostScope(
        state: this,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _onAppPointerDown,
              child: widget.child,
            ),
            // Wide screens: toasts sit in the pages' content column.
            if (_entries.isNotEmpty) Positioned.fill(child: HoloContentColumn(child: _buildLayer(context))),
          ],
        ),
      ),
    );
  }

  /// Distance from the host's bottom edge to the front capsule's bottom.
  double _bottomOf(BuildContext context) {
    final pad = MediaQuery.viewPaddingOf(context);
    final insets = MediaQuery.viewInsetsOf(context);
    var bottom = pad.bottom + HoloSpace.s6;
    if (insets.bottom > 0) bottom = math.max(bottom, insets.bottom + HoloSpace.s3);
    return math.max(bottom, _anchorLift);
  }

  /// Publishes the front capsule's top edge after this frame's layout.
  void _scheduleFrontTop() {
    if (_frontTopScheduled) return;
    _frontTopScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _frontTopScheduled = false;
      if (!mounted) return;
      final live = _c.toasts;
      final size = live.isEmpty ? null : _sizes[live.first.id];
      final box = context.findRenderObject();
      Rect? rect;
      if (size != null && box is RenderBox && box.hasSize) {
        final lifted = _bottomOf(context);
        final bottom = box.localToGlobal(Offset(0, box.size.height - lifted)).dy;
        rect = Rect.fromLTRB(0, bottom - size.height, box.size.width, bottom);
        _frontLiftRoute = _anchorLift > 0 && lifted == _anchorLift ? _liftRoute : null;
      } else {
        _frontLiftRoute = null;
      }
      _frontRect.value = rect;
    });
  }

  Widget _buildLayer(BuildContext context) {
    final holo = context.holo;
    final bottom = _bottomOf(context);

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
    for (final id in _z.reversed) {
      final e = _entries[id]!;
      cards.add(_ToastCard(
        key: ValueKey(id),
        toast: e.toast,
        controller: _c,
        index: e.index,
        leaving: e.leaving,
        expanded: expanded,
        expandedY: expandedY[id] ?? 0,
        frontSize: e.index == 0 ? null : frontSize,
        solid: e.toast.solid || _overSolid,
        paused: paused || (accessible && e.toast.undo != null),
        originRectOf: _originRectOf,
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
        child: Stack(
          alignment: Alignment.bottomCenter,
          clipBehavior: Clip.none,
          children: cards,
        ),
      ),
    );
  }
}

/// Room at the end of a scroll view so its last row can scroll clear of a
/// toast.
///
/// Toasts float over content. While one covers this scroll view's end, this
/// spacer grows by the overlap (+12 dp), so scrolling to the end lifts the last
/// row above the capsule; if the reader was already at the end, the list
/// glides up. It shrinks back when the toast leaves. Put it right after the
/// last row, before any trailing padding:
///
/// ```dart
/// ListView(children: [...rows, const ToastRoom()])
/// CustomScrollView(slivers: [..., const SliverToBoxAdapter(child: ToastRoom())])
/// ```
///
/// Only acts on the current route, in a downward vertical scroll view.
class ToastRoom extends StatefulWidget {
  const ToastRoom({super.key});

  /// Space between the last row and the capsule.
  static const double gap = 12;

  @override
  State<ToastRoom> createState() => _ToastRoomState();
}

class _ToastRoomState extends State<ToastRoom> with SingleTickerProviderStateMixin {
  ValueNotifier<Rect?>? _toast;
  _ToastHostState? _host;
  ModalRoute<Object?>? _route;
  bool _current = true;
  bool _rm = false;

  /// The room being shown: [_room], or on its way down to it from [_from].
  double _room = 0;
  double _from = 0;
  late final AnimationController _shrink = AnimationController(vsync: this, duration: HoloMotion.s);

  double get _height =>
      _shrink.isAnimating ? ui.lerpDouble(_from, _room, HoloMotion.out.transform(_shrink.value))! : _room;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    _current = _route?.isCurrent ?? true;
    _rm = context.reduceMotion;
    _host = context.getInheritedWidgetOfExactType<_ToastHostScope>()?.state;
    final toast = _host?._frontRect;
    if (toast != _toast) {
      _toast?.removeListener(_measure);
      _toast = toast?..addListener(_measure);
    }
    SchedulerBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void dispose() {
    _toast?.removeListener(_measure);
    _shrink.dispose();
    super.dispose();
  }

  void _measure() {
    if (!mounted) return;
    final toast = _toast?.value;
    final liftedBy = _host?._frontLiftRoute;
    final scrollable = Scrollable.maybeOf(context);
    final box = context.findRenderObject();
    final viewport = scrollable?.context.findRenderObject();
    if (toast == null ||
        !_current ||
        // Lifted above another route's tray or sheet (still closing over this
        // page): it covers that surface, not these rows. Measuring it scrolled
        // short pages ~300 dp down after a tray's Save (QA1 B2).
        (liftedBy != null && _route != null && liftedBy != _route) ||
        scrollable == null ||
        scrollable.axisDirection != AxisDirection.down ||
        box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        viewport is! RenderBox ||
        !viewport.hasSize) {
      _set(0, glide: false);
      return;
    }
    final pos = scrollable.position;
    if (!pos.hasContentDimensions || !pos.hasPixels) return;
    final vpTop = viewport.localToGlobal(Offset.zero).dy;
    final vpBottom = viewport.localToGlobal(Offset(0, viewport.size.height)).dy;
    // A toast outside this scroll view (e.g. above an overlay card) covers
    // none of it.
    if (toast.bottom <= vpTop || toast.top >= vpBottom) {
      _set(0, glide: false);
      return;
    }
    // Where this spacer's top (the end of the rows) would sit when scrolled to
    // the end without any room.
    final maxWithout = math.max(0.0, pos.maxScrollExtent - box.size.height);
    final end = box.localToGlobal(Offset.zero).dy - (maxWithout - pos.pixels);
    final overlap = end - (toast.top - ToastRoom.gap);
    if (overlap <= 0) {
      _set(0, glide: false);
      return;
    }
    // A list that doesn't scroll yet also needs its empty space below the end.
    final slack = maxWithout > 0 ? 0.0 : math.max(0.0, vpBottom - end);
    // Glide only a reader scrolled to the end. A page that fit without
    // scrolling is at its top: gliding it pushed the person page's header
    // under the app bar while the toast showed (QA2 B2').
    _set(overlap + slack, glide: pos.pixels > 0 && pos.pixels >= pos.maxScrollExtent - 8);
  }

  void _set(double room, {required bool glide}) {
    if ((room - _room).abs() < 0.5) return;
    if (room > _room) {
      // Grows at once: it is below the end, so nothing visible moves.
      _shrink.stop();
      setState(() => _room = room);
      if (!glide) return;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final pos = Scrollable.maybeOf(context)?.position;
        if (pos == null || !pos.hasContentDimensions) return;
        if (_rm) {
          pos.jumpTo(pos.maxScrollExtent);
        } else {
          pos.animateTo(pos.maxScrollExtent, duration: HoloMotion.m, curve: HoloMotion.out);
        }
      });
    } else {
      // Shrinks smoothly, so a reader at the end isn't jolted down.
      _from = _height;
      setState(() => _room = room);
      if (_rm) return;
      _shrink.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _shrink,
        builder: (_, _) => SizedBox(width: double.infinity, height: _height),
      );
}

// ---------------------------------------------------------------------------
// One capsule: enter, stack position, swipe, timer, exit.
// ---------------------------------------------------------------------------

enum _EnterMode { pending, plain, origin }

class _ToastCard extends StatefulWidget {
  const _ToastCard({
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
  State<_ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<_ToastCard> with TickerProviderStateMixin {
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
  void didUpdateWidget(_ToastCard old) {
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
    final me = _globalRectOf(context.findRenderObject());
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
    if (_life.isAnimating || _life.value <= 0) return;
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
    widget.onHeld(false);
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
      final widthDur = _reduce ? Duration.zero : SpringCurve.recommendedDuration(_widthSpring);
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

    return IgnorePointer(
      ignoring: widget.leaving && !_flinging,
      child: AnimatedBuilder(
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
      ),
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
        HoloTheme.cssShadow(0, 14, 34, -12, _toneOf(holo, kind).withValues(alpha: 0.42)),
        ...holo.glass.shadow,
      ],
      solidRingColor: holo.lineStrong,
      child: CustomPaint(
        foregroundPainter: _TopSpecularPainter(holo.glass.edge),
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

Color _toneOf(HoloTheme holo, ToastKind kind) => switch (kind) {
      ToastKind.success => holo.success,
      ToastKind.delete || ToastKind.error => holo.danger,
      ToastKind.info => holo.accentText,
      ToastKind.ai => holo.palette.gradientAi.first,
    };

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
            _ToastIcon(kind: t.kind, animate: !reduce),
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
                    child: RepaintBoundary(child: CustomPaint(painter: _UndoRingPainter(ring!, ink))),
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

/// The Undo countdown: a track plus the time left, from 12 o'clock clockwise
/// (r 7.5 in a 20 box, stroke 2.4).
class _UndoRingPainter extends CustomPainter {
  _UndoRingPainter(this.left, this.color) : super(repaint: left);
  final Animation<double> left;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 20;
    final c = size.center(Offset.zero);
    final r = 7.5 * k;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4 * k;
    canvas.drawCircle(c, r, p..color = color.withValues(alpha: 0.22));
    final sweep = 2 * math.pi * left.value.clamp(0.0, 1.0);
    if (sweep <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      sweep,
      false,
      p
        ..color = color
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_UndoRingPainter old) => old.color != color || old.left != left;
}

/// `.toast::before`: a 1 px specular line along the top, fading to the sides
/// (14 % → 86 %).
class _TopSpecularPainter extends CustomPainter {
  const _TopSpecularPainter(this.edge);
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0) return;
    final rect = Rect.fromLTWH(size.width * 0.14, 0, size.width * 0.72, 1);
    final c = edge.withValues(alpha: edge.a * 0.9);
    canvas.drawRect(
      rect,
      Paint()..shader = ui.Gradient.linear(rect.centerLeft, rect.centerRight, [c.withValues(alpha: 0), c, c.withValues(alpha: 0)], const [0, 0.5, 1]),
    );
  }

  @override
  bool shouldRepaint(_TopSpecularPainter old) => old.edge != edge;
}

// ---------------------------------------------------------------------------
// Kind icon: 32 dp tile + a one-shot gesture on arrival (never a loop).
// ---------------------------------------------------------------------------

class _ToastIcon extends StatefulWidget {
  const _ToastIcon({required this.kind, required this.animate});
  final ToastKind kind;
  final bool animate;

  @override
  State<_ToastIcon> createState() => _ToastIconState();
}

class _ToastIconState extends State<_ToastIcon> with SingleTickerProviderStateMixin {
  /// Longest gesture: the AI bars (140 ms stagger + 620 ms).
  static const _total = 760.0;
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _total.round()),
    value: widget.animate ? 0 : 1,
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final ai = widget.kind == ToastKind.ai;
    final tone = _toneOf(holo, widget.kind);
    final glyph = ai ? HoloShared.white : tone;

    final tile = DecoratedBox(
      decoration: ai
          ? BoxDecoration(
              gradient: holo.aiGradient,
              borderRadius: BorderRadius.circular(11),
              boxShadow: [HoloTheme.cssShadow(0, 4, 12, -4, tone.withValues(alpha: 0.6))],
            )
          : BoxDecoration(
              color: tone.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: tone.withValues(alpha: 0.18)),
            ),
      child: CustomPaint(
        foregroundPainter: ai ? _InsetTopEdgePainter(HoloShared.white.withValues(alpha: 0.35), 11) : null,
        child: SizedBox.square(
          dimension: 32,
          child: Center(
            child: SizedBox.square(
              dimension: 20,
              child: CustomPaint(painter: _GlyphPainter(widget.kind, _c, glyph)),
            ),
          ),
        ),
      ),
    );

    if (widget.kind != ToastKind.error) return RepaintBoundary(child: tile);
    // "!" tile shakes 3× ≤ 4 dp (360 ms after 60 ms).
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        child: tile,
        builder: (context, child) => Transform.translate(
          offset: Offset(_kf(_ms(_c.value) - 60, 360, const [(0, 0), (.17, -4), (.33, 4), (.5, -3), (.67, 3), (.83, -1), (1, 0)]), 0),
          child: child,
        ),
      ),
    );
  }
}

double _ms(double t) => t * _ToastIconState._total;

/// CSS keyframes with `animation-timing-function: ease-out` (the curve applies
/// per segment). [ms] is time since the gesture's start.
double _kf(double ms, double duration, List<(double, double)> frames) {
  if (ms <= 0) return frames.first.$2;
  final t = ms / duration;
  if (t >= 1) return frames.last.$2;
  for (var i = 0; i < frames.length - 1; i++) {
    final (a, va) = frames[i];
    final (b, vb) = frames[i + 1];
    if (t <= b) {
      final local = b == a ? 1.0 : (t - a) / (b - a);
      return va + (vb - va) * HoloMotion.out.transform(local.clamp(0.0, 1.0));
    }
  }
  return frames.last.$2;
}

/// The four toast glyphs (assets/icons/ui/toast-*.svg, 24 grid, stroke 2.2,
/// dots 2.8) and the AI Voice bars, painted so each can make its one gesture.
class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.kind, this.t, this.color) : super(repaint: t);

  final ToastKind kind;
  final Animation<double> t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    canvas.save();
    canvas.scale(s);
    final ms = _ms(t.value);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    final dot = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round
      ..color = color;

    switch (kind) {
      case ToastKind.success:
        // ✓ draws itself: 360 ms ease-out after 90 ms.
        final p = HoloMotion.out.transform(((ms - 90) / 360).clamp(0.0, 1.0));
        if (p > 0) {
          final check = Path()
            ..moveTo(6.5, 12.6)
            ..lineTo(10.2, 16.3)
            ..lineTo(17.5, 8.1);
          final m = check.computeMetrics().first;
          canvas.drawPath(m.extractPath(0, m.length * p), stroke);
        }
      case ToastKind.delete:
        final bin = Path()
          ..moveTo(7.3, 9.6)
          ..lineTo(16.7, 9.6)
          ..lineTo(16.0, 18.5)
          ..arcToPoint(const Offset(14.4, 20.0), radius: const Radius.circular(1.6))
          ..lineTo(9.6, 20.0)
          ..arcToPoint(const Offset(8.0, 18.5), radius: const Radius.circular(1.6))
          ..close()
          ..moveTo(10.6, 12.6)
          ..lineTo(10.6, 16.9)
          ..moveTo(13.4, 12.6)
          ..lineTo(13.4, 16.9);
        canvas.drawPath(bin, stroke);
        // Lid lifts and tilts −24° (pivot at its left hinge) and settles: 560 ms after 80 ms.
        final local = ms - 80;
        final deg = _kf(local, 560, const [(0, 0), (.4, -24), (1, 0)]);
        final lift = _kf(local, 560, const [(0, 0), (.4, -1), (1, 0)]);
        canvas.save();
        const pivot = Offset(6.62, 7.1);
        canvas.translate(pivot.dx, pivot.dy + lift);
        canvas.rotate(deg * math.pi / 180);
        canvas.translate(-pivot.dx, -pivot.dy);
        final lid = Path()
          ..moveTo(5.6, 7.1)
          ..lineTo(18.4, 7.1)
          ..moveTo(10, 7.1)
          ..lineTo(10, 5.7)
          ..quadraticBezierTo(10, 5.0, 10.7, 5.0)
          ..lineTo(13.3, 5.0)
          ..quadraticBezierTo(14, 5.0, 14, 5.7)
          ..lineTo(14, 7.1);
        canvas.drawPath(lid, stroke);
        canvas.restore();
      case ToastKind.error:
        canvas.drawLine(const Offset(12, 7.4), const Offset(12, 13.2), stroke);
        canvas.drawLine(const Offset(12, 16.8), const Offset(12.01, 16.8), dot);
      case ToastKind.info:
        // "i" rises 3 dp and fades in: 320 ms after 60 ms.
        final p = HoloMotion.out.transform(((ms - 60) / 320).clamp(0.0, 1.0));
        if (p > 0) {
          canvas.translate(0, 3 * (1 - p));
          final a = color.a * p;
          stroke.color = color.withValues(alpha: a);
          dot.color = color.withValues(alpha: a);
          canvas.drawLine(const Offset(12, 11), const Offset(12, 16.6), stroke);
          canvas.drawLine(const Offset(12, 7.6), const Offset(12.01, 7.6), dot);
        }
      case ToastKind.ai:
        // Voice bars bounce once: scaleY 1 → .45 → 1.18 → 1, 620 ms, 70 ms stagger.
        final bar = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..color = color;
        const bars = [(6.5, 10.5, 15.5), (12.0, 4.5, 19.5), (17.5, 8.0, 17.0)];
        for (var i = 0; i < bars.length; i++) {
          final (x, y1, y2) = bars[i];
          final k = _kf(ms - 70.0 * i, 620, const [(0, 1), (.3, .45), (.6, 1.18), (1, 1)]);
          final cy = (y1 + y2) / 2, half = (y2 - y1) / 2 * k;
          canvas.drawLine(Offset(x, cy - half), Offset(x, cy + half), bar);
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.kind != kind || old.color != color || old.t != t;
}

/// CSS `inset 0 1px 0 <color>` on a rounded box: a 1 px band along the top.
class _InsetTopEdgePainter extends CustomPainter {
  const _InsetTopEdgePainter(this.color, this.radius);
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rr = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRRect(rr), Path()..addRRect(rr.shift(const Offset(0, 1)))),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_InsetTopEdgePainter old) => old.color != color || old.radius != radius;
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
