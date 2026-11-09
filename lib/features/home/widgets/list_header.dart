import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/rich_select.dart';
import 'home_formatting.dart';
import 'home_top_bar.dart';

const Map<SortOrder, HoloIcons> sortIcons = {
  SortOrder.newest: HoloIcons.newest,
  SortOrder.oldest: HoloIcons.oldest,
  SortOrder.nameAsc: HoloIcons.az,
  SortOrder.nameDesc: HoloIcons.za,
  SortOrder.longest: HoloIcons.longest,
  SortOrder.shortest: HoloIcons.shortest,
};

/// "ALL RECORDINGS … [Tags ▾] [Newest first ▾] ⋮" above the list, plus
/// the active tag chips row underneath.
class ListHeader extends StatelessWidget {
  const ListHeader({
    super.key,
    required this.label,
    required this.sort,
    required this.onSortChanged,
    required this.onMore,
    required this.tagCount,
    required this.activeTags,
    required this.onTags,
    required this.onRemoveTag,
    required this.onClearTags,
    this.onClearSmartList,
    required this.tagsButtonKey,
    this.tagsOpen = false,
  });

  final String label;
  final SortOrder sort;

  /// The "Newest first ▾" chip (C3 `RichSelect`, chip style) opens the rich
  /// menu anchored at the chip, as the design's sort control.
  final ValueChanged<SortOrder> onSortChanged;
  final VoidCallback onMore;

  /// Distinct tags in the library; the Tags button is hidden when 0.
  final int tagCount;
  final Set<String> activeTags;
  final VoidCallback onTags;
  final ValueChanged<String> onRemoveTag;
  final VoidCallback onClearTags;

  /// Shown as "Clear" next to the label when a smart list is open.
  final VoidCallback? onClearSmartList;
  final GlobalKey tagsButtonKey;

  /// The tag popover is showing: the Tags button reads "Tags ⌃" on a fill.
  final bool tagsOpen;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final n = activeTags.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.homeSide, HoloSpace.s2, HoloSpace.s2, HoloSpace.s1),
          child: LayoutBuilder(
            builder: (context, c) {
              final title = Semantics(
                header: true,
                child: Text(
                  label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type.sectionLabel,
                ),
              );
              final labelRow = Row(
                children: [
                  Flexible(child: title),
                  if (onClearSmartList != null)
                    _ClearPill(label: 'Clear', semantics: 'Clear list “$label”', onTap: onClearSmartList!),
                ],
              );
              final tagsLabel = n > 0 ? 'Tags · $n' : 'Tags';
              Widget tagsButton({required bool icon}) => _HeaderButton(
                key: tagsButtonKey,
                icon: icon ? HoloIcons.tag : null,
                label: tagsLabel,
                semantics: n > 0 ? 'Filter by tag, $n on' : 'Filter by tag',
                active: n > 0,
                chevron: true,
                open: tagsOpen,
                onTap: onTags,
              );
              Widget sortChip({required bool icon}) => RichSelect<SortOrder>(
                // Quiet text chip; `icon` gives the bare
                // glyph on the chip and the tinted tile in the menu (C3).
                style: RichSelectStyle.textChip,
                title: 'Sort recordings',
                semanticLabel: 'Sort', // RichSelect adds the value: "Sort: Newest first"
                items: [
                  for (final s in SortOrder.values)
                    RichSelectItem(value: s, label: s.label, icon: icon ? sortIcons[s] : null),
                ],
                value: sort,
                onChanged: onSortChanged,
              );
              final more = HomeBarButton(
                icon: HoloIcons.more,
                label: 'More list options',
                onTap: onMore,
                color: h.textSubtle,
              );
              // Natural widths: Tags = 8 + 16 icon + 4 + text + 4 + 14 + 8
              // (max 160); the sort chip = 8 + 20 glyph + 6 + text + 6 + 16 + 8.
              final tagsText = tagCount > 0 ? _textWidth(context, tagsLabel, type.caption) : 0.0;
              final sortText = _textWidth(context, sort.label, type.caption.copyWith(fontWeight: FontWeight.w500));
              final tagsW = tagCount > 0 ? math.min(160.0, 54 + tagsText) : 0.0;
              final labelMin = math.min(72.0, _textWidth(context, label.toUpperCase(), type.sectionLabel));
              if (labelMin + tagsW + 64 + sortText + HoloSpace.touchTarget <= c.maxWidth) {
                return Row(
                  children: [
                    Expanded(child: labelRow),
                    if (tagCount > 0) tagsButton(icon: true),
                    sortChip(icon: true),
                    more,
                  ],
                );
              }
              // Large text on a narrow phone: the label shares its line with
              // ⋮ (always 48 dp, always on screen); Tags and Sort move to a
              // second line, right aligned, without their icons. If they still
              // don't fit they share it in proportion to their natural widths
              // and ellipsize.
              final tagsFlex = tagCount > 0 ? math.min(160 - 20, 34 + tagsText).round() : 0;
              final sortFlex = (38 + sortText).round();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: labelRow),
                      more,
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (tagCount > 0) Flexible(flex: tagsFlex, child: tagsButton(icon: false)),
                      Flexible(flex: sortFlex, child: sortChip(icon: false)),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
        if (n > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.homeSide, 0, HoloSpace.s3, HoloSpace.s1),
            child: Wrap(
              spacing: HoloSpace.s2,
              runSpacing: HoloSpace.s1,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final t in activeTags) _TagChip(tag: t, onRemove: () => onRemoveTag(t)),
                _ClearPill(label: 'Clear', semantics: 'Clear all tag filters', onTap: onClearTags),
              ],
            ),
          ),
      ],
    );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({
    super.key,
    required this.icon,
    required this.label,
    required this.semantics,
    required this.onTap,
    this.active = false,
    this.open = false,
    this.chevron = false,
  });

  /// Null at large text on a narrow phone (the header's compact layout).
  final HoloIcons? icon;
  final String label;
  final String semantics;
  final VoidCallback onTap;
  final bool active;
  final bool chevron;
  final bool open;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final ink = active ? h.accentText : h.textSubtle;
    return HoloPressable(
      semanticLabel: semantics,
      onTap: onTap,
      scale: .96,
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44, maxWidth: 160),
        // `#view-library .hm-tags-btn`: padding 0 s2, gap 4, 14 chevron.
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
        // An unfilled text chip (design); the ink carries "on". While its
        // popover is open it sits on the `surface` fill.
        decoration: open ? BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.pill)) : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[HoloIcon(icon!, size: 16, color: ink), const SizedBox(width: 4)],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: h.textStyles.caption.copyWith(color: ink),
              ),
            ),
            if (chevron) ...[
              const SizedBox(width: 4),
              HoloIcon(open ? HoloIcons.chevUp : HoloIcons.chevDown, size: 14, color: ink),
            ],
          ],
        ),
      ),
    );
  }
}

class _ClearPill extends StatelessWidget {
  const _ClearPill({required this.label, required this.semantics, required this.onTap});
  final String label;
  final String semantics;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return HoloPressable(
      semanticLabel: semantics,
      onTap: onTap,
      scale: .96,
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HoloIcon(HoloIcons.close, size: 16, color: h.textSubtle),
            const SizedBox(width: 4),
            Text(label, style: h.textStyles.caption.copyWith(color: h.textSubtle)),
          ],
        ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({required this.tag, required this.onRemove});
  final String tag;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return HoloPressable(
      semanticLabel: 'Remove tag filter $tag',
      onTap: onRemove,
      scale: .96,
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: const BoxConstraints(minHeight: 36, maxWidth: 200),
        padding: const EdgeInsets.fromLTRB(HoloSpace.s3, 0, HoloSpace.s2, 0),
        decoration: BoxDecoration(color: h.accentSoft, borderRadius: BorderRadius.circular(HoloRadius.pill)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                tag,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: h.textStyles.chip.copyWith(color: h.accentText),
              ),
            ),
            const SizedBox(width: 4),
            HoloIcon(HoloIcons.close, size: 16, color: h.accentText),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tags ▾ popover: glass, under the button, a search
// field, every tag as a chip (multi-select, the list updates live), Clear / Done.
// ---------------------------------------------------------------------------

Future<void> showTagsPopover(
  BuildContext context, {
  required GlobalKey anchor,
  required Map<String, int> tagCounts,
  required Set<String> selected,
  required ValueChanged<String> onToggle,
  required VoidCallback onClear,
  double dockHeight = 0,
}) {
  final box = anchor.currentContext?.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  Rect? rect;
  if (box != null && box.attached) {
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    rect = topLeft & box.size;
  }
  return Navigator.of(context).push(
    _TagsPopoverRoute(
      anchor: rect,
      tagCounts: tagCounts,
      selected: Set<String>.from(selected),
      onToggle: onToggle,
      onClear: onClear,
      dockHeight: dockHeight,
    ),
  );
}

class _TagsPopoverRoute extends PopupRoute<void> {
  _TagsPopoverRoute({
    required this.anchor,
    required this.tagCounts,
    required this.selected,
    required this.onToggle,
    required this.onClear,
    required this.dockHeight,
  });

  final Rect? anchor;
  final Map<String, int> tagCounts;
  final Set<String> selected;
  final ValueChanged<String> onToggle;
  final VoidCallback onClear;
  final double dockHeight;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => 'Close tag filter';
  @override
  Duration get transitionDuration => const Duration(milliseconds: 180);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 120);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    return _TagsPopover(
      anchor: anchor,
      tagCounts: tagCounts,
      initial: selected,
      onToggle: onToggle,
      onClear: onClear,
      dockHeight: dockHeight,
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final curved = CurvedAnimation(
      parent: animation,
      curve: HoloMotion.out,
      reverseCurve: const FlippedCurve(HoloMotion.out),
    );
    final fade = FadeTransition(opacity: curved, child: child);
    if (reduce) return fade;
    final size = MediaQuery.sizeOf(context);
    final ox = anchor == null ? .5 : ((anchor!.center.dx) / size.width).clamp(0.0, 1.0);
    final up = _TagsPopover.opensUp(context, anchor, dockHeight);
    return AnimatedBuilder(
      animation: curved,
      builder: (_, c) => Transform.translate(
        offset: Offset(0, (up ? 4 : -4) * (1 - curved.value)),
        child: Transform.scale(
          scale: .97 + .03 * curved.value,
          alignment: Alignment(ox * 2 - 1, up ? 1 : -1),
          child: c,
        ),
      ),
      child: fade,
    );
  }
}

class _TagsPopover extends StatefulWidget {
  const _TagsPopover({
    required this.anchor,
    required this.tagCounts,
    required this.initial,
    required this.onToggle,
    required this.onClear,
    this.dockHeight = 0,
  });
  final Rect? anchor;
  final Map<String, int> tagCounts;
  final Set<String> initial;
  final ValueChanged<String> onToggle;
  final VoidCallback onClear;

  /// Height of Home's bottom dock (Record pill, bottom inset included): the
  /// card ends 8 dp above it, so the pill never peeks out under its edge.
  final double dockHeight;

  /// Space kept clear under the card: 16 dp above the bottom inset, or 8 dp
  /// above the dock when that is taller.
  static double _bottomGap(BuildContext context, double dock) =>
      math.max(MediaQuery.paddingOf(context).bottom + 16, dock + 8);

  /// Room for the card's content below / above [anchor] (6 dp gap, the
  /// bottom gap / 16 dp to the safe top, less the card's own s3 padding).
  static (double, double) _room(BuildContext context, Rect a, double dock) {
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    return (
      size.height - a.bottom - 6 - _bottomGap(context, dock) - 2 * HoloSpace.s3,
      a.top - 6 - pad.top - 16 - 2 * HoloSpace.s3,
    );
  }

  /// Large text pushes the Tags button down the screen: when less than 320 dp
  /// is left below it and there is more room above, the card opens above it.
  static bool opensUp(BuildContext context, Rect? a, double dock) {
    if (a == null) return false;
    final (below, above) = _room(context, a, dock);
    return below < 320 && above > below;
  }

  @override
  State<_TagsPopover> createState() => _TagsPopoverState();
}

class _TagsPopoverState extends State<_TagsPopover> {
  late final Set<String> _on = Set<String>.from(widget.initial);
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    // `.htp`: 300 wide, never wider than the screen less 12 a side.
    final w = size.width - 24 < 300 ? size.width - 24 : 300.0;
    final a = widget.anchor;
    final top = a == null ? pad.top + HoloSpace.topBar : a.bottom + 6;
    final left = a == null ? (size.width - w) / 2 : (a.right + 4 - w).clamp(12.0, size.width - w - 12);
    // `.htp`: as tall as the screen allows below the button, less 16 (this
    // bounds the content, so the card's own s3 padding comes off too).
    final dock = widget.dockHeight;
    final up = _TagsPopover.opensUp(context, a, dock);
    final maxH =
        (up
                ? _TagsPopover._room(context, a!, dock).$2
                : size.height - top - _TagsPopover._bottomGap(context, dock) - 2 * HoloSpace.s3)
            .clamp(160.0, double.infinity);

    final q = _query.text.trim().toLowerCase();
    final entries = widget.tagCounts.entries.where((e) => q.isEmpty || e.key.toLowerCase().contains(q)).toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).pop(),
            child: const SizedBox.expand(),
          ),
        ),
        Positioned(
          left: left,
          top: up ? null : top,
          bottom: up ? size.height - a!.top + 6 : null,
          width: w,
          child: Semantics(
            container: true,
            scopesRoute: true,
            explicitChildNodes: true,
            label: 'Filter by tag',
            // The search TextField needs a Material ancestor (the popover is its own route).
            child: Material(
              type: MaterialType.transparency,
              child: GlassSurface(
                strong: true,
                borderRadius: BorderRadius.circular(HoloRadius.sheet),
                shadow: h.shadowFloating,
                padding: const EdgeInsets.all(HoloSpace.s3),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxH),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(HoloSpace.s1, 2, HoloSpace.s1, HoloSpace.s3),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Filter by tag', style: type.barTitle.copyWith(fontSize: 16)),
                            const SizedBox(height: 2),
                            Text(
                              'Shows recordings that have every tag you pick',
                              style: type.caption.copyWith(fontWeight: FontWeight.w400),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        height: 44,
                        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
                        decoration: BoxDecoration(
                          color: h.surface,
                          borderRadius: BorderRadius.circular(HoloRadius.panel),
                          border: Border.all(color: h.line),
                        ),
                        child: Row(
                          children: [
                            HoloIcon(HoloIcons.search, size: 18, color: h.textSubtle),
                            const SizedBox(width: HoloSpace.s2),
                            Expanded(
                              child: TextField(
                                controller: _query,
                                onChanged: (_) => setState(() {}),
                                style: type.secondary.copyWith(color: h.text),
                                decoration: InputDecoration(
                                  isCollapsed: true,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  filled: false,
                                  hintText: 'Search ${plural(widget.tagCounts.length, 'tag')}',
                                  hintStyle: type.secondary.copyWith(color: h.textSubtle),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Flexible(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.only(top: HoloSpace.s3),
                          child: entries.isEmpty
                              ? Padding(
                                  padding: const EdgeInsets.all(HoloSpace.s2),
                                  child: Text(
                                    'No tag called “${_query.text.trim()}”.',
                                    style: type.secondary.copyWith(color: h.textSubtle),
                                  ),
                                )
                              : Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    for (final e in entries)
                                      _PickChip(
                                        label: e.key,
                                        count: e.value,
                                        on: _on.contains(e.key),
                                        onTap: () {
                                          setState(() {
                                            if (!_on.remove(e.key)) _on.add(e.key);
                                          });
                                          widget.onToggle(e.key);
                                        },
                                      ),
                                  ],
                                ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: HoloSpace.s3),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _TextButton(
                              label: 'Clear',
                              enabled: _on.isNotEmpty,
                              onTap: () {
                                setState(_on.clear);
                                widget.onClear();
                              },
                            ),
                            _TextButton(label: 'Done', tonal: true, onTap: () => Navigator.of(context).pop()),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PickChip extends StatelessWidget {
  const _PickChip({required this.label, required this.count, required this.on, required this.onTap});
  final String label;
  final int count;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return HoloPressable(
      semanticLabel: '$label, ${plural(count, 'recording')}',
      selected: on,
      onTap: onTap,
      scale: .96,
      focusRadius: HoloRadius.pill,
      child: AnimatedContainer(
        duration: context.motionDuration(HoloMotion.xs),
        curve: HoloMotion.out,
        constraints: const BoxConstraints(minHeight: 36, maxWidth: 260),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
        decoration: BoxDecoration(color: on ? h.pill : h.surface, borderRadius: BorderRadius.circular(HoloRadius.pill)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                // `.chip`: 14 w500 in `--text-2`; the count sits 6 + 6 away.
                style: type.chip.copyWith(fontSize: 14, color: on ? h.onPill : h.textMuted),
              ),
            ),
            const SizedBox(width: HoloSpace.s3),
            Text(
              '$count',
              style: HoloType.tabular(type.caption).copyWith(color: on ? h.onPill.withValues(alpha: .7) : h.textSubtle),
            ),
          ],
        ),
      ),
    );
  }
}

class _TextButton extends StatelessWidget {
  const _TextButton({required this.label, required this.onTap, this.enabled = true, this.tonal = false});
  final String label;
  final VoidCallback onTap;
  final bool enabled;
  final bool tonal;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Opacity(
      opacity: enabled ? 1 : .45,
      child: HoloPressable(
        semanticLabel: label,
        onTap: enabled ? onTap : null,
        scale: .96,
        focusRadius: HoloRadius.pill,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 64),
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
          alignment: Alignment.center,
          // `.btn-tonal`: `--surface-2` fill, text ink; `.btn-text`: accent ink.
          decoration: tonal
              ? BoxDecoration(color: h.raised, borderRadius: BorderRadius.circular(HoloRadius.pill))
              : null,
          child: Text(
            label,
            style: h.textStyles.secondary.copyWith(color: tonal ? h.text : h.accentText, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}

/// One-line width of [text] in [style] at the current text scale.
double _textWidth(BuildContext context, String text, TextStyle style) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final w = tp.width;
  tp.dispose();
  return w;
}
