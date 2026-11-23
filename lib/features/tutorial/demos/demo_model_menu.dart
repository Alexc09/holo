// An open model menu for the Help demos: rich_menu_route's card (glass r26,
// the edge line, the title, the note under it, group labels, 8/4/8/8 list
// padding, its outset shadow) around the real [RichMenuRow]s. The real card
// only lives inside its popup route, so the demos draw it here. Opens
// scrolled as the real one does: the selected row centred, then snapped to
// a row edge. Used by the chat's "Chat model" menu (price_demo.dart) and
// "Transcribe with…" (name_speakers_demo.dart).

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show FlexParentData, RenderFlex;

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/widgets/rich_select.dart';

class DemoModelMenu extends StatefulWidget {
  const DemoModelMenu({
    super.key,
    required this.items,
    required this.title,
    required this.selectedId,
    this.note,
    this.footer,
    this.heldId,
    this.heldKey,
    this.selectedKey,
    this.press = 0,
    this.showing = false,
  });

  final List<RichSelectItem<AIModel>> items;
  final String title;

  /// The line under the title (`showRichSelectMenu` `note`).
  final String? note;

  /// Pinned under the list, outside its scroll.
  final Widget? footer;

  /// Today's pick: ticked, and centred when the menu opens.
  final String selectedId;

  /// A row a finger holds or taps ([heldKey] marks it); null: none.
  final String? heldId;
  final GlobalKey? heldKey;

  /// Marks the selected row (a finger tapping today's pick).
  final GlobalKey? selectedKey;

  /// The held row's press (0 → 1 = scale 1 → .985).
  final double press;

  /// The held row's price bubble is up (its tint).
  final bool showing;

  @override
  State<DemoModelMenu> createState() => _DemoModelMenuState();
}

class _DemoModelMenuState extends State<DemoModelMenu> {
  static const double _listPadTop = 4;
  final _scroll = ScrollController();
  final _column = GlobalKey();
  final _ownSelectedKey = GlobalKey();

  GlobalKey get _selectedKey => widget.selectedKey ?? _ownSelectedKey;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _selectedKey.currentContext;
      if (!mounted || ctx == null || !_scroll.hasClients || _scroll.position.maxScrollExtent <= 0) return;
      // Only this list: Scrollable.ensureVisible also scrolls every ancestor,
      // which snapped the Help page back to the top on each demo loop.
      _scroll.position.ensureVisible(ctx.findRenderObject()!, alignment: 0.5);
      final snapped = _snapToRow(_scroll.offset);
      if (snapped != _scroll.offset) _scroll.jumpTo(snapped);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// rich_menu_route `_snapToRow`.
  double _snapToRow(double offset) {
    final flex = _column.currentContext?.findRenderObject();
    if (flex is! RenderFlex) return offset;
    final max = _scroll.position.maxScrollExtent;
    var child = flex.firstChild;
    while (child != null) {
      final pd = child.parentData! as FlexParentData;
      final top = _listPadTop + pd.offset.dy, bottom = top + child.size.height;
      if (offset > top && offset < bottom) {
        final down = bottom - offset < offset - top && bottom <= max;
        return down ? bottom : top;
      }
      child = pd.nextSibling;
    }
    return offset;
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final g = h.glass;
    final type = h.textStyles;
    final items = widget.items;
    final rows = <Widget>[];
    String? group;
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      if (it.group != null && it.group != group) {
        rows.add(
          Padding(
            padding: EdgeInsets.fromLTRB(12, rows.isEmpty ? 4 : 12, 12, 4),
            child: Text(
              it.group!.toUpperCase(),
              style: type.caption.copyWith(fontSize: 7.5, fontWeight: FontWeight.w600, letterSpacing: 0.88, height: 16.5 / 7.5),
            ),
          ),
        );
      }
      group = it.group;
      final held = widget.heldId != null && it.value.id == widget.heldId;
      final selected = it.value.id == widget.selectedId;
      Widget row = RichMenuRow<AIModel>(
        item: it,
        index: i,
        count: items.length,
        selected: selected,
        active: held && widget.showing,
        onTap: () {},
      );
      if (held) row = Transform.scale(scale: 1 - (1 - HoloMotionFixes.rowPressScale) * widget.press, child: row);
      final key = held ? widget.heldKey : (selected ? _selectedKey : null);
      rows.add(KeyedSubtree(key: key, child: row));
    }

    Widget card = DecoratedBox(
      decoration: BoxDecoration(
        color: g.solid ? h.surface : g.fillStrong,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: g.line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!g.solid) Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 18), color: g.edge),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text(widget.title, style: type.barTitle.copyWith(fontSize: 16), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          // `.vp-rs-note`: 12/400/1.5 text-2, s5 sides, s2 below.
          if (widget.note != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s2),
              child: Text(
                widget.note!,
                style: type.caption.copyWith(fontWeight: FontWeight.w400, height: 1.5, color: h.textMuted),
              ),
            ),
          Flexible(
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(8, _listPadTop, 8, 8),
              physics: const ClampingScrollPhysics(),
              child: Column(key: _column, crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
            ),
          ),
          ?widget.footer,
        ],
      ),
    );
    card = ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: g.solid ? card : BackdropFilter(filter: ImageFilter.blur(sigmaX: g.blurStrong, sigmaY: g.blurStrong), child: card),
    );
    return OutsetShadow(
      radius: 26,
      shadows: [HoloTheme.cssShadow(0, 24, 48, -16, h.palette.shadowInk.withValues(alpha: 0.40)), ...g.shadow],
      child: card,
    );
  }
}
