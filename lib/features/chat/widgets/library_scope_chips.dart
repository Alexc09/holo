import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../home/widgets/holo_context_sheet.dart';
import '../../home/widgets/home_formatting.dart' show plural;
import '../services/library_ask.dart';

/// Where "Ask across recordings" can look: All · the search filters (when
/// any is set) · Last 7 days · Last 30 days.
List<LibraryScope> libraryScopeOptions({LibraryScope? filters}) => [
  const LibraryScope.all(),
  if (filters != null && !filters.isAll) filters,
  const LibraryScope.days(7),
  const LibraryScope.days(30),
];

/// The scopes as one row of choice chips (search's Ask row; the Ask screen
/// uses [LibraryLookInChips]). A 44 dp tap target around a 36 dp pill, as search's filter chips;
/// each chip is as wide as its label (max 200 dp).
class LibraryScopeChips extends StatelessWidget {
  const LibraryScopeChips({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.padding = EdgeInsets.zero,
  });

  final List<LibraryScope> options;
  final LibraryScope selected;
  final ValueChanged<LibraryScope> onSelect;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    Widget chip(LibraryScope s) {
      final on = s == selected;
      return HoloPressable(
        semanticLabel: 'Look in: ${s.label}',
        selected: on,
        onTap: () => onSelect(s),
        scale: .96,
        focusRadius: HoloRadius.pill,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Container(
            // No alignment: an aligned Container grows to its max width, so
            // every chip was 200 dp. The Row sizes the chip to its text and
            // still centres it in the 36 dp pill.
            constraints: const BoxConstraints(minHeight: 36, maxWidth: 200),
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
            decoration: BoxDecoration(
              color: on ? h.pill : h.surface,
              borderRadius: BorderRadius.circular(HoloRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    s.chipLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: h.textStyles.secondary.copyWith(color: on ? h.onPill : h.textMuted, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Sized by its chips (not a fixed 44 dp), so large text isn't clipped.
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: Row(
        children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) const SizedBox(width: HoloSpace.s2),
            chip(options[i]),
          ],
        ],
      ),
    );
  }
}

/// The Ask screen's "Look in" row: All · Folder ▾ · Tag ▾ · (search's
/// speaker) · Last 7 days · Last 30 days. Folder ▾ and Tag ▾ open the same
/// lists as search's filter chips; a pick makes a filters scope that
/// combines with the other ("Work · budget"). A set filter shows its value
/// with ✕, which removes just that part. All and the days chips clear them.
/// The Folder chip always shows; with only the Default folder it explains
/// how to make one. With no tags the Tag chip is hidden (unless the scope
/// already has one, so it can be removed).
class LibraryLookInChips extends StatelessWidget {
  const LibraryLookInChips({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.folders,
    required this.tagCounts,
    this.speaker,
    this.padding = EdgeInsets.zero,
  });

  final LibraryScope selected;
  final ValueChanged<LibraryScope> onSelect;

  /// The user's folders, Default first (folderProvider).
  final List<String> folders;

  /// Tags in use and how many recordings each would add to the line under
  /// the chips (within the chosen folder; [libraryTagCounts]).
  final Map<String, int> tagCounts;

  /// A "Said by" filter that came from search, offered as its own chip.
  final String? speaker;
  final EdgeInsets padding;

  LibraryScope? get _filters => selected.kind == LibraryScopeKind.filters && !selected.isAll ? selected : null;

  /// The Tag ▾ list (r11): only tags with recordings in the scope, so a
  /// folder doesn't offer tags none of its recordings have; the picked tag
  /// stays, so it can still be seen and changed.
  Map<String, int> get _tagsOffered => {
        for (final e in tagCounts.entries)
          if (e.value > 0 || e.key == _filters?.tag) e.key: e.value,
      };

  Future<void> _pickFolder(BuildContext context) => folders.length < 2 && _filters?.folder == null
      ? showHoloContextSheet(
          context,
          title: 'Folder',
          items: const [],
          body: Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s2, HoloSpace.s3, HoloSpace.s4),
            child: Text(
              'You only have the Default folder. Make a folder on Home to ask only its recordings.',
              style: context.holo.textStyles.body,
            ),
          ),
        )
      : showHoloContextSheet(
          context,
          title: 'Folder',
          items: [
            ContextSheetItem(
              icon: HoloIcons.library,
              label: 'Any folder',
              selected: _filters?.folder == null,
              onTap: () => onSelect(selected.withFilters(folder: null)),
            ),
            for (final f in folders)
              ContextSheetItem(
                icon: HoloIcons.folder,
                label: f,
                selected: _filters?.folder == f,
                onTap: () => onSelect(selected.withFilters(folder: f)),
              ),
          ],
        );

  // No tags in the scope (a folder whose recordings have none): the sheet
  // says so, as Folder ▾ does with one folder, and the chip stays put.
  Future<void> _pickTag(BuildContext context) => _tagsOffered.isEmpty
      ? showHoloContextSheet(
          context,
          title: 'Tag',
          items: const [],
          body: Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s2, HoloSpace.s3, HoloSpace.s4),
            child: Text('None of the recordings you’re looking in have tags.', style: context.holo.textStyles.body),
          ),
        )
      : showHoloContextSheet(
          context,
          title: 'Tag',
          items: [
            ContextSheetItem(
              icon: HoloIcons.tag,
              label: 'Any tag',
              selected: _filters?.tag == null,
              onTap: () => onSelect(selected.withFilters(tag: null)),
            ),
            for (final e in _tagsOffered.entries)
              ContextSheetItem(
                icon: HoloIcons.tag,
                label: e.key,
                sub: plural(e.value, 'recording'),
                selected: _filters?.tag == e.key,
                onTap: () => onSelect(selected.withFilters(tag: e.key)),
              ),
          ],
        );

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final f = _filters;
    final said = f?.speaker ?? speaker;
    final pill = BorderRadius.circular(HoloRadius.pill);

    Widget label(String text, bool on) => Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: h.textStyles.secondary.copyWith(color: on ? h.onPill : h.textMuted, fontWeight: FontWeight.w500),
        );

    // A 44 dp tap target around a 36 dp fill, as [LibraryScopeChips].
    Widget face({required bool on, required BorderRadius radius, required EdgeInsetsGeometry inner, required Widget child}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Container(
            constraints: const BoxConstraints(minHeight: 36, maxWidth: 200),
            padding: inner,
            decoration: BoxDecoration(color: on ? h.pill : h.surface, borderRadius: radius),
            child: child,
          ),
        );

    Widget scope(LibraryScope s) {
      final on = s == selected;
      return HoloPressable(
        semanticLabel: 'Look in: ${s.label}',
        selected: on,
        onTap: () => onSelect(s),
        scale: .96,
        focusRadius: HoloRadius.pill,
        child: face(
          on: on,
          radius: pill,
          inner: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: label(s.chipLabel, on))]),
        ),
      );
    }

    // Unset: "Folder ▾" opens the list. Set: "Work" (tap to change) and a
    // separate ✕ target that removes it.
    Widget filter({
      required HoloIcons icon,
      required String name,
      required String? value,
      required String what,
      required VoidCallback onOpen,
      required VoidCallback onRemove,
    }) {
      final on = value != null;
      final body = HoloPressable(
        semanticLabel: on ? 'Look in $what: $value. Change $what' : 'Look in: pick a $what',
        selected: on,
        onTap: onOpen,
        scale: on ? 1 : .96,
        focusRadius: HoloRadius.pill,
        child: face(
          on: on,
          radius: on ? const BorderRadiusDirectional.horizontal(start: Radius.circular(HoloRadius.pill)).resolve(Directionality.of(context)) : pill,
          inner: EdgeInsetsDirectional.only(start: HoloSpace.s4, end: on ? HoloSpace.s1 : HoloSpace.s3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HoloIcon(icon, size: 18, color: on ? h.onPill : h.textMuted),
              const SizedBox(width: 6),
              Flexible(child: label(value ?? name, on)),
              if (!on) ...[
                const SizedBox(width: 4),
                HoloIcon(HoloIcons.chevDown, size: 18, color: h.textMuted),
              ],
            ],
          ),
        ),
      );
      if (!on) return body;
      // One height for both parts, so large text leaves no step at the ✕.
      return IntrinsicHeight(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(child: body),
            HoloPressable(
              semanticLabel: 'Remove $what $value',
              onTap: onRemove,
              scale: 1,
              focusRadius: HoloRadius.pill,
              child: face(
                on: true,
                radius: const BorderRadiusDirectional.horizontal(end: Radius.circular(HoloRadius.pill)).resolve(Directionality.of(context)),
                inner: const EdgeInsetsDirectional.only(start: HoloSpace.s1, end: HoloSpace.s3),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 28),
                  child: Center(widthFactor: 1, child: HoloIcon(HoloIcons.close, size: 16, color: h.onPill)),
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Search's "Said by": off, a tap adds it back; on, a tap removes it.
    Widget speakerChip(String said, {required bool on}) {
      final name = TranscriptContext.nameFor(said, said);
      return HoloPressable(
        semanticLabel: on ? 'Look in: said by $name. Remove' : 'Look in: said by $name',
        selected: on,
        onTap: () => onSelect(selected.withFilters(speaker: on ? null : said)),
        scale: .96,
        focusRadius: HoloRadius.pill,
        child: face(
          on: on,
          radius: pill,
          inner: const EdgeInsetsDirectional.only(start: HoloSpace.s4, end: HoloSpace.s3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HoloIcon(HoloIcons.users, size: 18, color: on ? h.onPill : h.textMuted),
              const SizedBox(width: 6),
              Flexible(child: label(name, on)),
              if (on) ...[
                const SizedBox(width: 6),
                HoloIcon(HoloIcons.close, size: 16, color: h.onPill),
              ],
            ],
          ),
        ),
      );
    }

    // r11: the chip the scope last set (tag, else folder, else speaker,
    // else the picked scope chip) is scrolled fully into view, ✕ included;
    // a Tag chip from search sat half off the edge at 412 dp.
    final Object focus = f?.tag != null
        ? 'tag'
        : f?.folder != null
            ? 'folder'
            : f?.speaker != null
                ? 'said'
                : selected;
    final chips = <Widget>[
      scope(const LibraryScope.all()),
      filter(
        icon: HoloIcons.folder,
        name: 'Folder',
        value: f?.folder,
        what: 'folder',
        onOpen: () => _pickFolder(context),
        onRemove: () => onSelect(selected.withFilters(folder: null)),
      ),
      if (tagCounts.isNotEmpty || f?.tag != null)
        filter(
          icon: HoloIcons.tag,
          name: 'Tag',
          value: f?.tag,
          what: 'tag',
          onOpen: () => _pickTag(context),
          onRemove: () => onSelect(selected.withFilters(tag: null)),
        ),
      if (said != null) speakerChip(said, on: f?.speaker != null),
      scope(const LibraryScope.days(7)),
      scope(const LibraryScope.days(30)),
    ];

    final keys = <Object>[
      const LibraryScope.all(),
      'folder',
      if (tagCounts.isNotEmpty || f?.tag != null) 'tag',
      if (said != null) 'said',
      const LibraryScope.days(7),
      const LibraryScope.days(30),
    ];
    return _RevealRow(
      padding: padding,
      focus: keys.indexOf(focus),
      focusId: '$selected',
      chips: chips,
    );
  }
}

/// The Look in chips in a sideways row, sized by its chips (not a fixed
/// 44 dp, so large text isn't clipped). When [focusId] changes (and on the
/// first frame) it scrolls just enough to show chip [focus] whole.
class _RevealRow extends StatefulWidget {
  const _RevealRow({required this.padding, required this.focus, required this.focusId, required this.chips});
  final EdgeInsets padding;
  final int focus;
  final String focusId;
  final List<Widget> chips;

  @override
  State<_RevealRow> createState() => _RevealRowState();
}

class _RevealRowState extends State<_RevealRow> {
  final _scroll = ScrollController();
  final _focusKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _reveal(animate: false);
  }

  @override
  void didUpdateWidget(_RevealRow old) {
    super.didUpdateWidget(old);
    if (old.focusId != widget.focusId) _reveal(animate: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _reveal({required bool animate}) => WidgetsBinding.instance.addPostFrameCallback((_) {
        final box = _focusKey.currentContext?.findRenderObject();
        final viewport = RenderAbstractViewport.maybeOf(box);
        if (!mounted || box == null || viewport == null || !_scroll.hasClients) return;
        final p = _scroll.position;
        // Chip at the start edge / at the end edge, with the row's padding.
        final atStart = viewport.getOffsetToReveal(box, 0).offset - widget.padding.left;
        final atEnd = viewport.getOffsetToReveal(box, 1).offset + widget.padding.right;
        // Already whole: stay. Wider than the screen: show its start.
        final target = (atEnd > atStart ? atStart : p.pixels.clamp(atEnd, atStart)).clamp(p.minScrollExtent, p.maxScrollExtent);
        if ((target - p.pixels).abs() < .5) return;
        if (!animate || context.reduceMotion) {
          p.jumpTo(target);
        } else {
          p.animateTo(target, duration: HoloMotion.m, curve: HoloMotion.out);
        }
      });

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: widget.padding,
        child: Row(
          children: [
            for (var i = 0; i < widget.chips.length; i++) ...[
              if (i > 0) const SizedBox(width: HoloSpace.s2),
              if (i == widget.focus) KeyedSubtree(key: _focusKey, child: widget.chips[i]) else widget.chips[i],
            ],
          ],
        ),
      );
}
