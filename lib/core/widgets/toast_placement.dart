import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import 'glass_toasts.dart';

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
  ToastPlacementHost? _host;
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
    return toastGlobalRectOf(context.findRenderObject());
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

/// Global rect of [ro], or null when it isn't laid out or is empty.
Rect? toastGlobalRectOf(RenderObject? ro) {
  if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
  final r = ro.localToGlobal(Offset.zero) & ro.size;
  if (r.isEmpty || !r.isFinite) return null;
  return r;
}

class _ToastHostScope extends InheritedWidget {
  const _ToastHostScope({required this.state, required super.child});
  final ToastPlacementHost state;

  @override
  bool updateShouldNotify(_ToastHostScope oldWidget) => false;
}

/// The anchor/lift placement half of the toast host's state: which
/// [ToastAnchor]s are showing, how far they lift the toasts, and the front
/// capsule's rect [ToastRoom] reads. `ToastHost`'s state mixes it in.
mixin ToastPlacementHost<T extends StatefulWidget> on State<T> {
  final Set<_ToastAnchorState> _anchors = {};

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

  /// The front toast's measured size, or null (no toast, not laid out yet).
  Size? get frontToastSize;

  /// Over a solid anchor (a sheet, the recorder): capsules turn solid.
  bool get overSolid => _overSolid;

  /// Wraps the host's subtree so its anchors and rooms find this host.
  Widget placementScope(Widget child) => _ToastHostScope(state: this, child: child);

  @override
  void dispose() {
    _frontRect.dispose();
    super.dispose();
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

  void _anchorsChanged() => schedulePlacement();

  void schedulePlacement() {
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
  Rect? originRectOf(HoloToast t) {
    if (t.origin != null) return _visible(toastGlobalRectOf(t.origin!.currentContext?.findRenderObject()));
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

  /// Distance from the host's bottom edge to the front capsule's bottom.
  double bottomOf(BuildContext context) {
    final pad = MediaQuery.viewPaddingOf(context);
    final insets = MediaQuery.viewInsetsOf(context);
    var bottom = pad.bottom + HoloSpace.s6;
    if (insets.bottom > 0) bottom = math.max(bottom, insets.bottom + HoloSpace.s3);
    return math.max(bottom, _anchorLift);
  }

  /// Publishes the front capsule's top edge after this frame's layout.
  void scheduleFrontTop() {
    if (_frontTopScheduled) return;
    _frontTopScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _frontTopScheduled = false;
      if (!mounted) return;
      final size = frontToastSize;
      final box = context.findRenderObject();
      Rect? rect;
      if (size != null && box is RenderBox && box.hasSize) {
        final lifted = bottomOf(context);
        final bottom = box.localToGlobal(Offset(0, box.size.height - lifted)).dy;
        rect = Rect.fromLTRB(0, bottom - size.height, box.size.width, bottom);
        _frontLiftRoute = _anchorLift > 0 && lifted == _anchorLift ? _liftRoute : null;
      } else {
        _frontLiftRoute = null;
      }
      _frontRect.value = rect;
    });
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
  ToastPlacementHost? _host;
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
