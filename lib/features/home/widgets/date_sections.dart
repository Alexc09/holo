import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/glass_surface.dart';
import 'home_formatting.dart' show plural;

/// Clips a sliver (the pinned date label) so nothing of it paints above
/// [barHeight] from the viewport's top: the rows scroll under the transparent
/// top bar, but the label being pushed out by the next section is cut off at
/// the bar's bottom edge instead of showing over the bar.
class SliverClipBelowBar extends SingleChildRenderObjectWidget {
  const SliverClipBelowBar({super.key, required this.barHeight, required Widget sliver}) : super(child: sliver);

  final double barHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderSliverClipBelowBar(barHeight);

  @override
  void updateRenderObject(BuildContext context, RenderSliverClipBelowBar renderObject) {
    renderObject.barHeight = barHeight;
  }
}

class RenderSliverClipBelowBar extends RenderProxySliver {
  RenderSliverClipBelowBar(this._barHeight);

  double _barHeight;
  set barHeight(double v) {
    if (v == _barHeight) return;
    _barHeight = v;
    markNeedsPaint();
  }

  final LayerHandle<ClipRectLayer> _clip = LayerHandle<ClipRectLayer>();

  /// How many px of the top of the label were cut off in the last paint
  /// (0 when nothing was). Read by tests; the clip itself may be a plain
  /// canvas clip with no layer to inspect.
  @visibleForTesting
  double debugLastClipTop = 0;

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null || !child.geometry!.visible) return;
    final viewport = RenderAbstractViewport.maybeOf(this);
    var top = 0.0;
    if (viewport is RenderObject) {
      final origin = MatrixUtils.transformPoint(getTransformTo(viewport), Offset.zero);
      top = _barHeight - origin.dy;
    }
    debugLastClipTop = top.clamp(0, double.infinity);
    if (top <= 0) {
      _clip.layer = null;
      context.paintChild(child, offset);
      return;
    }
    final extent = child.geometry!.paintExtent;
    if (top >= extent) return;
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Rect.fromLTWH(0, top, constraints.crossAxisExtent, extent - top),
      (ctx, o) => ctx.paintChild(child, o),
      oldLayer: _clip.layer,
    );
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
}

/// Sticky date header: "October · 17 recordings" (the count is
/// spelled out so it never reads as a date). While pinned over the rows it
/// gets the page colour at 82 % over strong glass, so rows don't show
/// through, plus a [fadeHeight] fade from the page colour under it so the
/// cut-off row title beneath doesn't show as loose fragments; in flow it sits
/// on the page like a label. Wrap it in [SliverClipBelowBar] so the
/// pushed-out label stops at the top bar's edge.
class DateSectionHeader extends SliverPersistentHeaderDelegate {
  const DateSectionHeader({required this.title, required this.count});

  final String title;
  final int count;

  /// `.r-sec-h`: padding 10 _ 8 around a 12/1.2 line.
  static const double height = 32;

  /// `.r-sec-h::after`: 10 px, solid page colour for the first 4 px.
  static const double fadeHeight = 10;
  static const Key fadeKey = ValueKey('date-section-fade');

  /// `.r-sec + .r-sec { margin-top: s2 }`: the gap above every section but
  /// the first (it scrolls away; the label still pins under the bar).
  static const double gapAbove = HoloSpace.s2;
  static const double pinnedTint = .82;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final h = context.holo;
    final type = h.textStyles;
    // Exactly [height]: a persistent header's child is only given a max
    // extent, and a child shorter than minExtent trips a debug assert.
    final label = Container(
      height: height,
      alignment: Alignment.bottomLeft,
      padding: const EdgeInsets.fromLTRB(HoloSpace.homeSide, 0, HoloSpace.homeSide, 8),
      // Too wide for one line (large text, "Earlier this month · 120
      // recordings"): the whole label shrinks to the width instead of
      // overflowing or cutting the count. Height is left free, as before.
      child: OverflowBox(
        maxHeight: double.infinity,
        alignment: Alignment.bottomLeft,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.bottomLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Semantics(
                header: true,
                child: Text(title,
                    style: type.caption
                        .copyWith(fontWeight: FontWeight.w600, color: h.textMuted, letterSpacing: .24, height: 1.2)),
              ),
              const SizedBox(width: HoloSpace.s2),
              ExcludeSemantics(child: Text('·', style: HoloType.tabular(type.caption.copyWith(height: 1.2)))),
              const SizedBox(width: HoloSpace.s2),
              Text(plural(count, 'recording'), style: HoloType.tabular(type.caption.copyWith(height: 1.2))),
            ],
          ),
        ),
      ),
    );
    if (!overlapsContent) {
      return DecoratedBox(
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: h.glass.line))),
        child: label,
      );
    }
    // The fade paints below the header's extent, over the rows (the header
    // sliver paints after them).
    return Stack(
      clipBehavior: Clip.none,
      children: [
        GlassSurface(
          strong: true,
          borderRadius: BorderRadius.zero,
          edge: false,
          shadow: const [],
          ringColor: Colors.transparent,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: h.background.withValues(alpha: pinnedTint),
              border: Border(bottom: BorderSide(color: h.glass.line)),
            ),
            child: label,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: height,
          height: fadeHeight,
          child: IgnorePointer(
            child: DecoratedBox(
              key: fadeKey,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [h.background, h.background, h.background.withValues(alpha: 0)],
                  stops: const [0, 4 / fadeHeight, 1],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  bool shouldRebuild(DateSectionHeader old) => old.title != title || old.count != count;
}

/// One jump point for the fast scroller.
class ScrollAnchor {
  const ScrollAnchor({required this.offset, required this.label});
  final double offset;
  final String label;
}

/// Fast scroll: a slim thumb on the right edge that shows while
/// the list moves and hides 1.2 s later; dragging it steps from section to
/// section and names the month in a glass bubble.
class FastScroller extends StatefulWidget {
  const FastScroller({
    super.key,
    required this.controller,
    required this.anchors,
    required this.top,
    required this.bottom,
  });

  final ScrollController controller;
  /// Sorted by offset; computed lazily when a drag starts.
  final List<ScrollAnchor> Function() anchors;
  final double top;
  final double bottom;

  static const double thumbHeight = 44;

  @override
  State<FastScroller> createState() => _FastScrollerState();
}

class _FastScrollerState extends State<FastScroller> {
  bool _on = false;
  bool _drag = false;
  Timer? _hide;
  List<ScrollAnchor> _anchors = const [];
  String _label = '';
  double _dragStartY = 0;
  double _dragStartThumb = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(FastScroller old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    _hide?.cancel();
    super.dispose();
  }

  void _onScroll() {
    if (!widget.controller.hasClients) return;
    final pos = widget.controller.position;
    // Only once the content is ≥ 3 screens tall.
    if (pos.maxScrollExtent < pos.viewportDimension * 2) return;
    if (!_on) setState(() => _on = true);
    setState(() {});
    _hide?.cancel();
    if (!_drag) _hide = Timer(const Duration(milliseconds: 1200), () => mounted ? setState(() => _on = false) : null);
  }

  double get _trackH => widget.bottom - widget.top;
  double get _max => widget.controller.hasClients ? widget.controller.position.maxScrollExtent.clamp(1, double.infinity) : 1;
  double get _thumbY => widget.controller.hasClients
      ? (widget.controller.offset / _max).clamp(0, 1) * (_trackH - FastScroller.thumbHeight)
      : 0;

  ScrollAnchor? _labelAt(double offset) {
    ScrollAnchor? best;
    for (final a in _anchors) {
      if (a.offset <= offset + 1) {
        best = a;
      } else {
        break;
      }
    }
    return best ?? (_anchors.isEmpty ? null : _anchors.first);
  }

  void _start(DragStartDetails d) {
    _anchors = widget.anchors();
    _hide?.cancel();
    _dragStartY = d.globalPosition.dy;
    _dragStartThumb = _thumbY;
    setState(() {
      _drag = true;
      _on = true;
      _label = _labelAt(widget.controller.offset)?.label ?? '';
    });
  }

  void _update(DragUpdateDetails d) {
    final ty = (_dragStartThumb + d.globalPosition.dy - _dragStartY).clamp(0.0, _trackH - FastScroller.thumbHeight);
    final want = ty / (_trackH - FastScroller.thumbHeight) * _max;
    final a = _labelAt(want);
    if (a == null) return;
    widget.controller.jumpTo(a.offset.clamp(0, _max));
    if (a.label != _label) {
      HoloHaptics.selection();
      setState(() => _label = a.label);
    }
  }

  void _end() {
    setState(() => _drag = false);
    _hide = Timer(const Duration(milliseconds: 1200), () => mounted ? setState(() => _on = false) : null);
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final reduce = context.reduceMotion;
    final y = _thumbY;
    return Positioned(
      right: 2,
      top: widget.top,
      bottom: MediaQuery.sizeOf(context).height - widget.bottom,
      width: 28,
      child: IgnorePointer(
        ignoring: !_on,
        child: AnimatedOpacity(
          duration: reduce ? HoloMotion.reducedMotionFade : HoloMotion.navIn,
          curve: HoloMotion.out,
          opacity: _on ? 1 : 0,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                right: 8,
                top: 0,
                bottom: 0,
                child: AnimatedOpacity(
                  duration: HoloMotion.s,
                  opacity: _drag ? 1 : 0,
                  child: Container(width: 2, color: h.text.withValues(alpha: .08)),
                ),
              ),
              Positioned(
                right: 0,
                top: y,
                child: Semantics(
                  label: 'Fast scroll',
                  slider: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragStart: _start,
                    onVerticalDragUpdate: _update,
                    onVerticalDragEnd: (_) => _end(),
                    onVerticalDragCancel: _end,
                    child: SizedBox(
                      width: 28,
                      height: FastScroller.thumbHeight,
                      child: Center(
                        child: AnimatedContainer(
                          duration: HoloMotion.xs,
                          curve: HoloMotion.out,
                          width: _drag ? 10 : 6,
                          height: 36,
                          decoration: BoxDecoration(
                            color: _drag ? h.palette.gradientAccent.first : h.text.withValues(alpha: .38),
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_drag && _label.isNotEmpty)
                Positioned(
                  right: 36,
                  top: y + FastScroller.thumbHeight / 2 - 20,
                  child: GlassSurface(
                    strong: true,
                    borderRadius: BorderRadius.circular(HoloRadius.pill),
                    padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: 10),
                    child: Text(
                      _label,
                      style: HoloType.tabular(h.textStyles.barTitle.copyWith(fontSize: 16, fontWeight: FontWeight.w700)),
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
