import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/glass_surface.dart';
import 'home_formatting.dart';

/// Where the finger is during a drag.
sealed class DropTarget {
  const DropTarget();
}

class FolderTarget extends DropTarget {
  const FolderTarget(this.folder, this.rect);
  final String folder;
  final Rect rect;
}

class RowTarget extends DropTarget {
  const RowTarget(this.recordingId, this.rect);
  final String recordingId;
  final Rect rect;
}

/// Long-hold drag of one or more rows onto a folder chip or another row.
/// Built on the row's long-press recognizer plus an
/// `OverlayEntry` ghost: the ghost tracks the finger 1:1 from where it was
/// grabbed, lifts to 1.03 with a shadow, tilts ≤ 3° from horizontal speed;
/// targets puff to 1.06; a drop shrinks the ghost into the target; a release
/// over nothing springs home; a release without moving hands back to Home
/// (select mode: toggles the row). Outside select mode a hold opens the
/// slide-to-pick menu instead (D33, D35).
class RowDragController {
  RowDragController({
    required this.vsync,
    required this.overlayOf,
    required this.scrollController,
    required this.chipRects,
    required this.rowRects,
    required this.onTarget,
    required this.onDropFolder,
    required this.onDropRow,
    required this.onRelease,
    required this.onFinished,
  });

  final TickerProvider vsync;
  final OverlayState Function() overlayOf;
  final ScrollController scrollController;
  /// Current global rects of the folder chips (folder → rect).
  final Map<String, Rect> Function() chipRects;
  /// Current global rects of the rows (recording id → rect).
  final Map<String, Rect> Function() rowRects;
  /// Hover changed (for chip puff / count); null = nothing under the finger.
  final ValueChanged<DropTarget?> onTarget;
  final Future<void> Function(List<String> ids, String folder) onDropFolder;
  final Future<void> Function(List<String> ids, String otherId) onDropRow;
  /// Hold and release without moving (< 8 dp).
  final void Function(String id) onRelease;
  /// Drag ended one way or another (lift state can be cleared).
  final VoidCallback onFinished;

  static const slop = 8.0;
  static const edgeZone = 72.0;
  static const maxAutoScroll = 1200.0; // dp/s

  OverlayEntry? _entry;
  _GhostFrame? _frame;
  List<String> _ids = const [];
  Rect _home = Rect.zero;
  Offset _grab = Offset.zero;
  Offset _start = Offset.zero;
  Offset _finger = Offset.zero;
  double _maxDistance = 0;
  DropTarget? _target;
  Widget? _ghostChild;
  String? _tip;
  bool _tipOk = true;
  Ticker? _autoScroll;
  Duration _lastTick = Duration.zero;
  double _vx = 0;
  bool _ending = false;

  bool get active => _entry != null;

  /// [rowRect] is the pressed row's global rect; [ghost] paints the lifted row.
  void start({
    required List<String> ids,
    required Rect rowRect,
    required Offset finger,
    required Widget ghost,
    required BuildContext context,
  }) {
    if (_entry != null) return;
    HoloHaptics.light();
    _ids = ids;
    _home = rowRect;
    _grab = finger - rowRect.topLeft;
    _start = finger;
    _finger = finger;
    _maxDistance = 0;
    _target = null;
    _ghostChild = ghost;
    _tip = null;
    _ending = false;
    _frame = _GhostFrame(rect: rowRect, scale: 1, tilt: 0, opacity: 1);
    _entry = OverlayEntry(builder: (ctx) => _Ghost(controller: this, reduce: MediaQuery.disableAnimationsOf(ctx)));
    overlayOf().insert(_entry!);
    _lift();
    _autoScroll = vsync.createTicker(_tick)..start();
    _lastTick = Duration.zero;
  }

  final ValueNotifier<int> _repaint = ValueNotifier(0);
  void _set(_GhostFrame f) {
    _frame = f;
    _repaint.value++;
  }

  AnimationController? _liftAnim;
  void _lift() {
    _liftAnim?.dispose();
    final c = AnimationController(vsync: vsync, duration: HoloMotion.s);
    _liftAnim = c;
    final curve = CurvedAnimation(parent: c, curve: HoloMotion.out);
    c.addListener(() {
      if (_frame == null || _ending) return;
      _set(_frame!.copyWith(scale: 1 + .03 * curve.value));
    });
    c.forward();
  }

  void move(Offset finger) {
    if (_entry == null || _ending) return;
    final prev = _finger;
    _finger = finger;
    _maxDistance = math.max(_maxDistance, (finger - _start).distance);
    _vx = _vx * .7 + (finger.dx - prev.dx) * .3;
    _place();
    _hitTest();
  }

  void _place() {
    final f = _frame;
    if (f == null) return;
    final topLeft = _finger - _grab;
    final tilt = (_vx / 6).clamp(-3.0, 3.0) * math.pi / 180;
    _set(f.copyWith(rect: topLeft & _home.size, tilt: tilt));
  }

  void _hitTest() {
    if (_maxDistance < slop) return;
    DropTarget? hit;
    for (final e in chipRects().entries) {
      if (e.key.isEmpty) continue; // "All" is never a target
      if (e.value.inflate(4).contains(_finger)) {
        hit = FolderTarget(e.key, e.value);
        break;
      }
    }
    if (hit == null) {
      for (final e in rowRects().entries) {
        if (_ids.contains(e.key)) continue;
        if (e.value.contains(_finger)) {
          hit = RowTarget(e.key, e.value);
          break;
        }
      }
    }
    final changed = switch ((hit, _target)) {
      (FolderTarget a, FolderTarget b) => a.folder != b.folder,
      (RowTarget a, RowTarget b) => a.recordingId != b.recordingId,
      (null, null) => false,
      _ => true,
    };
    if (changed) {
      _target = hit;
      if (hit != null) HoloHaptics.selection();
      onTarget(hit);
    }
  }

  /// Tip text shown next to the ghost ("Move to Study · 2 recordings").
  void setTip(String? text, {bool ok = true}) {
    _tip = text;
    _tipOk = ok;
    _repaint.value++;
  }

  void _tick(Duration elapsed) {
    if (_entry == null || _ending || !scrollController.hasClients) return;
    final dt = _lastTick == Duration.zero ? 0.0 : (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dt <= 0 || _maxDistance < slop) return;
    final pos = scrollController.position;
    final ctx = scrollController.position.context.storageContext;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null) return;
    final top = box.localToGlobal(Offset.zero).dy;
    final bottom = top + box.size.height;
    double speed = 0;
    if (_finger.dy < top + edgeZone) {
      speed = -maxAutoScroll * ((top + edgeZone - _finger.dy) / edgeZone).clamp(0, 1);
    } else if (_finger.dy > bottom - edgeZone) {
      speed = maxAutoScroll * ((_finger.dy - (bottom - edgeZone)) / edgeZone).clamp(0, 1);
    }
    if (speed == 0) return;
    final next = (pos.pixels + speed * dt).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if (next != pos.pixels) {
      pos.jumpTo(next);
      _hitTest();
    }
  }

  Future<void> end(Offset finger, Velocity velocity) async {
    if (_entry == null || _ending) return;
    _finger = finger;
    _ending = true;
    _autoScroll?.dispose();
    _autoScroll = null;
    final ids = _ids;
    if (_maxDistance < slop) {
      await _springHome();
      _remove();
      onRelease(ids.first);
      return;
    }
    final t = _target;
    _target = null;
    onTarget(null);
    if (t is FolderTarget) {
      await _shrinkInto(t.rect);
      _remove();
      await onDropFolder(ids, t.folder);
      return;
    }
    if (t is RowTarget) {
      await _shrinkInto(t.rect);
      _remove();
      await onDropRow(ids, t.recordingId);
      return;
    }
    await _springHome(velocity: velocity.pixelsPerSecond);
    _remove();
  }

  void cancel() {
    if (_entry == null) return;
    _ending = true;
    _autoScroll?.dispose();
    _autoScroll = null;
    _target = null;
    onTarget(null);
    _springHome().then((_) => _remove());
  }

  Future<void> _springHome({Offset velocity = Offset.zero}) async {
    final f = _frame;
    if (f == null) return;
    final reduce = MediaQuery.disableAnimationsOf(overlayOf().context);
    if (reduce) {
      _set(f.copyWith(rect: _home, scale: 1, tilt: 0));
      return;
    }
    final x = SpringValue(vsync: vsync, initialValue: f.rect.left, spring: HoloMotion.rowLift);
    final y = SpringValue(vsync: vsync, initialValue: f.rect.top, spring: HoloMotion.rowLift);
    final s = SpringValue(vsync: vsync, initialValue: f.scale, spring: const HoloSpring(.3));
    void sync() => _set(_frame!.copyWith(rect: Offset(x.value, y.value) & _home.size, scale: s.value, tilt: 0));
    x.animation.addListener(sync);
    y.animation.addListener(sync);
    s.animation.addListener(sync);
    await Future.wait([
      x.to(_home.left, velocity: velocity.dx),
      y.to(_home.top, velocity: velocity.dy),
      s.to(1),
    ]);
    x.dispose();
    y.dispose();
    s.dispose();
  }

  Future<void> _shrinkInto(Rect target) async {
    final f = _frame;
    if (f == null) return;
    HoloHaptics.medium();
    final reduce = MediaQuery.disableAnimationsOf(overlayOf().context);
    final c = AnimationController(vsync: vsync, duration: reduce ? HoloMotion.reducedMotionFade : HoloMotion.s);
    final curve = CurvedAnimation(parent: c, curve: HoloMotion.out);
    final from = f.rect;
    final to = Rect.fromCenter(center: target.center, width: from.width * .2, height: from.height * .2);
    c.addListener(() {
      final k = curve.value;
      _set(f.copyWith(
        rect: reduce ? from : Rect.lerp(from, to, k)!,
        scale: 1,
        tilt: 0,
        opacity: 1 - k,
      ));
    });
    await c.forward();
    c.dispose();
  }

  void _remove() {
    _liftAnim?.dispose();
    _liftAnim = null;
    _entry?.remove();
    _entry = null;
    _frame = null;
    _ghostChild = null;
    _tip = null;
    _ending = false;
    onFinished();
  }

  void dispose() {
    _autoScroll?.dispose();
    _liftAnim?.dispose();
    _entry?.remove();
    _entry = null;
    _repaint.dispose();
  }
}

class _GhostFrame {
  const _GhostFrame({required this.rect, required this.scale, required this.tilt, required this.opacity});
  final Rect rect;
  final double scale;
  final double tilt;
  final double opacity;
  _GhostFrame copyWith({Rect? rect, double? scale, double? tilt, double? opacity}) => _GhostFrame(
        rect: rect ?? this.rect,
        scale: scale ?? this.scale,
        tilt: tilt ?? this.tilt,
        opacity: opacity ?? this.opacity,
      );
}

class _Ghost extends StatelessWidget {
  const _Ghost({required this.controller, required this.reduce});
  final RowDragController controller;
  final bool reduce;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return ValueListenableBuilder<int>(
      valueListenable: controller._repaint,
      builder: (context, _, _) {
        final f = controller._frame;
        final child = controller._ghostChild;
        if (f == null || child == null) return const SizedBox.shrink();
        final tip = controller._tip;
        final size = MediaQuery.sizeOf(context);
        // An OverlayEntry sits above the route's Material: without one of its
        // own, the tip's Text gets the yellow debug underline.
        return IgnorePointer(
          child: Material(
            type: MaterialType.transparency,
            child: Stack(
              children: [
                Positioned(
                  left: f.rect.left,
                  top: f.rect.top,
                  width: f.rect.width,
                  height: f.rect.height,
                  child: Opacity(
                    opacity: f.opacity.clamp(0, 1),
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.identity()
                        ..scaleByDouble(f.scale, f.scale, 1, 1)
                        ..rotateZ(reduce ? 0 : f.tilt),
                      child: Material(
                        color: Colors.transparent,
                        child: Container(
                          decoration: BoxDecoration(
                            color: h.isDark ? h.surface : h.background,
                            borderRadius: BorderRadius.circular(HoloRadius.panel),
                            boxShadow: h.shadowFloating,
                          ),
                          // The border is painted on top so the row keeps its
                          // full height (an inset border cut 2 dp off the tile).
                          foregroundDecoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(HoloRadius.panel),
                            border: Border.all(color: h.glass.line),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ),
                if (tip != null && f.opacity > .5)
                  Positioned(
                    left: (f.rect.left + 16).clamp(12.0, size.width - 12),
                    top: math.max(12, f.rect.top - 44),
                    child: GlassSurface(
                      strong: true,
                      borderRadius: BorderRadius.circular(HoloRadius.pill),
                      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: size.width - 48),
                        child: Text(
                          tip,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: h.textStyles.caption.copyWith(
                            color: controller._tipOk ? h.text : h.textSubtle,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// "Move to Study · 2 recordings" · "Already in Study" · "New folder with …".
String dragTipFor(DropTarget target, {required int count, required bool alreadyThere, String? otherTitle}) {
  switch (target) {
    case FolderTarget(:final folder):
      return alreadyThere ? 'Already in $folder' : 'Move to $folder · ${plural(count, 'recording')}';
    case RowTarget():
      return 'New folder with ${otherTitle ?? 'this recording'}';
  }
}
