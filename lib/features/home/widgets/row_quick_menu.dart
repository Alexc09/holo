import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/holo_icon.dart';

/// What the slide-to-pick menu offers, in order.
enum QuickMenuItem { select, rename, move, tags, share, delete }

/// Long-press on a Home row = "Slide to pick" (D33):
/// at the 400 ms hold (light haptic) a
/// compact glass menu opens next to the row: Select · Rename · Move to
/// folder · Tags · Share, a divider, Delete in red. Still holding, slide over
/// the items (a selection tick each) and let go on one to run it; let go
/// elsewhere and the menu stays open for taps. A tap outside or Back closes
/// it.
///
/// Placement: above the row if it fits under the status bar (8 dp from the
/// row), else below; at least 8 dp under the status bar and 12 dp above the
/// gesture inset; centred on the finger, 12 dp inside the screen edges.
/// Open: fade + a 6 dp rise from .96 (origin at the finger, on the row's
/// side), 180 ms ease-out; reduced motion: a 120 ms fade. Close: a 120 ms
/// fade (100 ms under reduced motion). Delete runs at once; the other items
/// run once the menu has gone, so their tray grows out of the row.
abstract final class QuickMenuSpec {
  static const double width = 196;
  static const double padding = 6;
  static const double gap = 2;
  static const double radius = 22;
  static const double itemMinHeight = 44;
  static const double itemRadius = 16;
  static const double iconSize = 20;

  /// Menu ↔ row.
  static const double rowGap = 8;

  /// Menu ↔ the screen's sides, and its bottom ↔ the gesture inset.
  static const double edge = 12;

  /// Menu top ↔ the status bar.
  static const double topGap = 8;

  static const double rise = 6;
  static const double fromScale = .96;
  static const Duration open = Duration(milliseconds: 180);
  static const Duration openReduced = Duration(milliseconds: 120);
  static const Duration close = Duration(milliseconds: 120);
  static const Duration closeReduced = Duration(milliseconds: 100);

  static const List<(QuickMenuItem, HoloIcons, String)> items = [
    (QuickMenuItem.select, HoloIcons.select, 'Select'),
    (QuickMenuItem.rename, HoloIcons.rename, 'Rename'),
    (QuickMenuItem.move, HoloIcons.folderMove, 'Move to folder'),
    (QuickMenuItem.tags, HoloIcons.tag, 'Tags'),
    (QuickMenuItem.share, HoloIcons.share, 'Share'),
    (QuickMenuItem.delete, HoloIcons.trash, 'Delete'),
  ];
}

/// One slide-to-pick menu at a time, in the app's overlay. Notifies when it
/// opens or starts closing (Home tints the source row `surface` meanwhile).
class RowQuickMenu extends ChangeNotifier {
  RowQuickMenu({required this.vsync});

  final TickerProvider vsync;

  OverlayEntry? _entry;
  AnimationController? _in;
  AnimationController? _out;
  String? _id;
  bool _closing = false;
  ValueChanged<QuickMenuItem>? _onPick;
  final Map<QuickMenuItem, GlobalKey> _keys = {for (final i in QuickMenuItem.values) i: GlobalKey()};

  /// The item under the finger while it is still down.
  final ValueNotifier<QuickMenuItem?> hot = ValueNotifier(null);

  bool get isOpen => _entry != null && !_closing;

  /// The recording whose menu is open (null while closed or closing).
  String? get openId => isOpen ? _id : null;

  /// Opens the menu for row [id] (its global [rowRect]) at the [finger].
  /// [onPick] runs the chosen item.
  void show(
    BuildContext context, {
    required String id,
    required String title,
    required Rect rowRect,
    required Offset finger,
    required ValueChanged<QuickMenuItem> onPick,
  }) {
    _remove();
    final reduce = context.reduceMotion;
    HoloHaptics.light();
    _id = id;
    _closing = false;
    _onPick = onPick;
    hot.value = null;
    // preserve: a reduced-motion fade must really take its 120 ms (Flutter
    // shortens `normal` controllers to 5 % under "Remove animations").
    final cin = AnimationController(
      vsync: vsync,
      duration: reduce ? QuickMenuSpec.openReduced : QuickMenuSpec.open,
      animationBehavior: AnimationBehavior.preserve,
    );
    final cout = AnimationController(
      vsync: vsync,
      duration: reduce ? QuickMenuSpec.closeReduced : QuickMenuSpec.close,
      animationBehavior: AnimationBehavior.preserve,
    );
    _in = cin;
    _out = cout;
    final opening = reduce ? cin : CurvedAnimation(parent: cin, curve: HoloMotion.out);
    final closing = CurvedAnimation(parent: cout, curve: HoloMotion.out);
    _entry = OverlayEntry(
      builder: (_) => _QuickMenuLayer(
        menu: this,
        title: title,
        rowRect: rowRect,
        finger: finger,
        move: reduce ? kAlwaysCompleteAnimation : opening,
        opacity: _MenuOpacity(opening, closing),
      ),
    );
    Overlay.of(context).insert(_entry!);
    cin.forward();
    notifyListeners();
  }

  /// The finger moved while still holding: highlight the item under it.
  void hover(Offset global) {
    if (!isOpen) return;
    QuickMenuItem? under;
    for (final e in _keys.entries) {
      final box = e.value.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize) continue;
      final rect = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
      if (rect.contains(global)) {
        under = e.key;
        break;
      }
    }
    if (under == hot.value) return;
    hot.value = under;
    if (under != null) HoloHaptics.selection();
  }

  /// The finger came up: on an item it runs; elsewhere the menu stays open.
  void release() {
    final item = hot.value;
    hot.value = null;
    if (item != null && isOpen) pick(item);
  }

  /// Runs [item]: Delete at once while the menu fades; the rest once it has gone.
  Future<void> pick(QuickMenuItem item) async {
    if (!isOpen) return;
    final run = _onPick;
    if (item == QuickMenuItem.delete) {
      run?.call(item);
      await close();
      return;
    }
    await close();
    run?.call(item);
  }

  /// Fades the menu out and removes it.
  Future<void> close() async {
    if (!isOpen) return;
    _closing = true;
    hot.value = null;
    notifyListeners();
    final out = _out;
    if (out != null) {
      await out.forward().orCancel.catchError((_) {
        // The menu was torn down mid-fade: nothing is left to wait for.
      }, test: (e) => e is TickerCanceled);
    }
    if (!_disposed) _remove();
  }

  void _remove() {
    _entry?.remove();
    _entry = null;
    _in?.dispose();
    _out?.dispose();
    _in = null;
    _out = null;
    _onPick = null;
    final was = _id;
    _id = null;
    if (was != null && !_closing) notifyListeners();
    _closing = false;
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _entry?.remove();
    _entry = null;
    _in?.dispose();
    _out?.dispose();
    _in = null;
    _out = null;
    hot.dispose();
    super.dispose();
  }
}

/// Opening value × (1 − closing value).
class _MenuOpacity extends CompoundAnimation<double> {
  _MenuOpacity(Animation<double> opening, Animation<double> closing) : super(first: opening, next: closing);

  @override
  double get value => (first.value * (1 - next.value)).clamp(0.0, 1.0);
}

class _QuickMenuLayer extends StatelessWidget {
  const _QuickMenuLayer({
    required this.menu,
    required this.title,
    required this.rowRect,
    required this.finger,
    required this.move,
    required this.opacity,
  });

  final RowQuickMenu menu;
  final String title;
  final Rect rowRect;
  final Offset finger;
  final Animation<double> move;
  final Animation<double> opacity;

  @override
  Widget build(BuildContext context) {
    final card = AnimatedBuilder(
      animation: opacity,
      builder: (context, _) => QuickMenuCard(
        title: title,
        hot: menu.hot,
        itemKeys: menu._keys,
        opacity: opacity.value,
        ignoring: menu._closing,
        onPick: menu.pick,
      ),
    );

    // An OverlayEntry sits above the route's Material: without one of its
    // own, Text gets the yellow debug underline.
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              container: true,
              label: 'Close menu',
              button: true,
              onTap: menu.close,
              child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: menu.close),
            ),
          ),
          Positioned.fill(
            child: _QuickMenuPlacement(
              rowRect: rowRect,
              finger: finger,
              padding: MediaQuery.paddingOf(context),
              move: move,
              child: card,
            ),
          ),
        ],
      ),
    );
  }
}

/// The slide-to-pick menu's glass card: Select · Rename · Move to folder ·
/// Tags · Share, a hairline, Delete in red; [hot] tints the item under the
/// finger. Home's overlay paints it ([RowQuickMenu.show]), and so does the
/// Help demo, so both look the same. [itemKeys] key the items (hover hit
/// tests, the demo's finger).
class QuickMenuCard extends StatelessWidget {
  const QuickMenuCard({
    super.key,
    required this.title,
    required this.hot,
    required this.onPick,
    this.itemKeys = const {},
    this.opacity = 1,
    this.ignoring = false,
  });

  final String title;
  final ValueListenable<QuickMenuItem?> hot;
  final ValueChanged<QuickMenuItem> onPick;
  final Map<QuickMenuItem, GlobalKey> itemKeys;
  final double opacity;

  /// Closing: taps go through.
  final bool ignoring;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return IgnorePointer(
      ignoring: ignoring,
      child: GlassSurface(
        strong: true,
        borderRadius: BorderRadius.circular(QuickMenuSpec.radius),
        padding: const EdgeInsets.all(QuickMenuSpec.padding),
        opacity: opacity,
        // `0 18px 40px -14px shadowInk 40 %` (the glass edge + ring are the
        // surface's own).
        shadow: [
          BoxShadow(
            color: h.palette.shadowInk.withValues(alpha: .4),
            offset: const Offset(0, 18),
            blurRadius: 40,
            spreadRadius: -14,
          ),
        ],
        child: Semantics(
          container: true,
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: 'Actions for “$title”',
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, (item, icon, label)) in QuickMenuSpec.items.indexed) ...[
                  if (i > 0) const SizedBox(height: QuickMenuSpec.gap),
                  if (item == QuickMenuItem.delete) ...[
                    // `.hm-qm-sep`: 1 dp line, 4 dp above/below, s3 from the sides.
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: HoloSpace.s3),
                      child: ColoredBox(color: h.line, child: const SizedBox(height: 1)),
                    ),
                    const SizedBox(height: QuickMenuSpec.gap),
                  ],
                  _QuickItem(
                    key: itemKeys[item],
                    icon: icon,
                    label: label,
                    danger: item == QuickMenuItem.delete,
                    hot: hot,
                    item: item,
                    onTap: () => onPick(item),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickItem extends StatefulWidget {
  const _QuickItem({
    super.key,
    required this.icon,
    required this.label,
    required this.danger,
    required this.hot,
    required this.item,
    required this.onTap,
  });

  final HoloIcons icon;
  final String label;
  final bool danger;
  final ValueListenable<QuickMenuItem?> hot;
  final QuickMenuItem item;
  final VoidCallback onTap;

  @override
  State<_QuickItem> createState() => _QuickItemState();
}

class _QuickItemState extends State<_QuickItem> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final ink = widget.danger ? h.danger : h.text;
    final iconInk = widget.danger ? h.danger : h.textMuted;
    return Semantics(
      container: true,
      button: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: ValueListenableBuilder<QuickMenuItem?>(
          valueListenable: widget.hot,
          builder: (context, hot, child) => AnimatedContainer(
            duration: context.motionDuration(HoloMotion.xs),
            curve: HoloMotion.out,
            constraints: const BoxConstraints(minHeight: QuickMenuSpec.itemMinHeight),
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
            decoration: BoxDecoration(
              // `.is-hot` / `:active`: text @ 10 %.
              color: hot == widget.item || _pressed ? h.text.withValues(alpha: .10) : h.text.withValues(alpha: 0),
              borderRadius: BorderRadius.circular(QuickMenuSpec.itemRadius),
            ),
            child: child,
          ),
          child: Row(
            children: [
              HoloIcon(widget.icon, size: QuickMenuSpec.iconSize, color: iconInk),
              const SizedBox(width: HoloSpace.s3),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    widget.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    // Menu rows: 16/500 (`.opt-label`).
                    style: h.textStyles.body.copyWith(color: ink, fontWeight: FontWeight.w500),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lays the menu out once (196 dp wide, capped at the room between the
/// status bar and the gesture inset), places it per [QuickMenuSpec] and
/// paints the open motion (rise + scale from the finger) around it.
class _QuickMenuPlacement extends SingleChildRenderObjectWidget {
  const _QuickMenuPlacement({
    required this.rowRect,
    required this.finger,
    required this.padding,
    required this.move,
    required super.child,
  });

  final Rect rowRect;
  final Offset finger;
  final EdgeInsets padding;
  final Animation<double> move;

  @override
  _RenderQuickMenuPlacement createRenderObject(BuildContext context) =>
      _RenderQuickMenuPlacement(rowRect: rowRect, finger: finger, padding: padding, move: move);

  @override
  void updateRenderObject(BuildContext context, _RenderQuickMenuPlacement r) => r
    ..rowRect = rowRect
    ..finger = finger
    ..padding = padding
    ..move = move;
}

class _RenderQuickMenuPlacement extends RenderShiftedBox {
  _RenderQuickMenuPlacement({
    required this._rowRect,
    required this._finger,
    required this._padding,
    required this._move,
  }) : super(null);

  Rect _rowRect;
  set rowRect(Rect v) {
    if (v == _rowRect) return;
    _rowRect = v;
    markNeedsLayout();
  }

  Offset _finger;
  set finger(Offset v) {
    if (v == _finger) return;
    _finger = v;
    markNeedsLayout();
  }

  EdgeInsets _padding;
  set padding(EdgeInsets v) {
    if (v == _padding) return;
    _padding = v;
    markNeedsLayout();
  }

  Animation<double> _move;
  set move(Animation<double> v) {
    if (v == _move) return;
    if (attached) _move.removeListener(markNeedsPaint);
    _move = v;
    if (attached) _move.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  bool _above = true;
  Offset _origin = Offset.zero;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _move.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _move.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final c = child;
    if (c == null) return;
    final top = _padding.top + QuickMenuSpec.topGap;
    final bottom = size.height - _padding.bottom - QuickMenuSpec.edge;
    final w = math.min(QuickMenuSpec.width, size.width - QuickMenuSpec.edge * 2);
    c.layout(
      BoxConstraints(minWidth: w, maxWidth: w, maxHeight: math.max(0.0, bottom - top)),
      parentUsesSize: true,
    );
    final h = c.size.height;
    // Above the row if it fits under the status bar, else below.
    _above = _rowRect.top - h - QuickMenuSpec.rowGap >= top;
    var y = _above ? _rowRect.top - h - QuickMenuSpec.rowGap : _rowRect.bottom + QuickMenuSpec.rowGap;
    y = y.clamp(top, math.max(top, bottom - h)).toDouble();
    final x = (_finger.dx - w / 2)
        .clamp(QuickMenuSpec.edge, math.max(QuickMenuSpec.edge, size.width - w - QuickMenuSpec.edge))
        .toDouble();
    (c.parentData! as BoxParentData).offset = Offset(x, y);
    _origin = Offset(_finger.dx - x, _above ? h : 0);
  }

  /// The open motion, in the child's own coordinates.
  Matrix4 get _motion {
    final t = _move.value;
    if (t >= 1) return Matrix4.identity();
    final s = QuickMenuSpec.fromScale + (1 - QuickMenuSpec.fromScale) * t;
    final dy = (_above ? QuickMenuSpec.rise : -QuickMenuSpec.rise) * (1 - t);
    return Matrix4.identity()
      ..translateByDouble(_origin.dx, _origin.dy + dy, 0, 1)
      ..scaleByDouble(s, s, 1, 1)
      ..translateByDouble(-_origin.dx, -_origin.dy, 0, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    final at = offset + (c.parentData! as BoxParentData).offset;
    final m = _motion;
    if (_move.value >= 1) {
      layer = null;
      context.paintChild(c, at);
      return;
    }
    layer = context.pushTransform(needsCompositing, at, m, (context, offset) => context.paintChild(c, offset),
        oldLayer: layer is TransformLayer ? layer as TransformLayer : null);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final o = (child.parentData! as BoxParentData).offset;
    transform
      ..translateByDouble(o.dx, o.dy, 0, 1)
      ..multiply(_motion);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null) return false;
    final o = (c.parentData! as BoxParentData).offset;
    final m = Matrix4.translationValues(o.dx, o.dy, 0)..multiply(_motion);
    return result.addWithPaintTransform(
      transform: m,
      position: position,
      hitTest: (result, position) => c.hitTest(result, position: position),
    );
  }
}
