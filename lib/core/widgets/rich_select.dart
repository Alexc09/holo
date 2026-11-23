import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, PathMetric;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart' show GestureDisposition, OneSequenceGestureRecognizer, PointerDeviceKind, PrimaryPointerGestureRecognizer, kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import 'creature.dart';
import 'holo_icon.dart';

part 'hold_for_price.dart';
part 'rich_menu_route.dart';

/// Where a [RichSelectItem.leading] is being drawn.
enum RichSelectSlot {
  /// The closed field (static).
  field,

  /// The closed field right after this item was picked (creatures hop once).
  picked,

  /// A row of the open menu (creatures idle).
  menu,
}

typedef RichSelectLeadingBuilder = Widget Function(BuildContext context, RichSelectSlot slot);

/// One option of a [RichSelect].
class RichSelectItem<T> {
  const RichSelectItem({
    required this.value,
    required this.label,
    this.sub,
    this.meta,
    this.leading,
    this.group,
    this.enabled = true,
    this.price,
    this.icon,
    this.needsKey = false,
    this.addKeyLabel,
  });

  final T value;

  /// Bold name ("GPT-6 Luna").
  final String label;

  /// One-line strength under the name ("Fastest · great for tags").
  final String? sub;

  /// Right-aligned, tabular ("$0.36/hr", "<1¢/hr"). Menu rows only.
  final String? meta;

  /// 36 dp icon slot (a [Creature] for models). Wins over [icon].
  final RichSelectLeadingBuilder? leading;

  /// A plain glyph instead of [leading]: in menu
  /// rows and the field a 36×36 r12 tile on `accentSoft` with the glyph 22 dp
  /// in `accentText`; on a chip trigger the bare glyph (18 dp, 16 on the text
  /// chip) in the chip's text colour.
  final HoloIcons? icon;

  bool get _hasLeading => leading != null || icon != null;

  /// Group heading; consecutive items with the same group share one heading.
  final String? group;
  final bool enabled;

  /// A model whose provider has no saved key: greyed out (icon, name, sub
  /// and ✓ at 50 %) and never picked. With the select's `onAddKey`, an
  /// "Add key" pill replaces [meta]; tapping the row nudges the pill, the
  /// pill (or Enter on the row) closes the menu and calls `onAddKey`. For
  /// screen readers the row is disabled and the pill is its own button
  /// ([addKeyLabel]). Unlike a disabled row it can still take keyboard focus.
  final bool needsKey;

  /// Screen readers' name for a [needsKey] row's Add key button ("Add an
  /// Anthropic key for Claude Opus 5.5"); null = "Add key for <label>".
  final String? addKeyLabel;

  /// Optional price: press and hold the row (450 ms) for a bubble with it;
  /// the same words are the row's semantics hint. Its provider defaults to
  /// [group].
  final RichSelectPrice? price;
}

/// The rich select.
///
/// Field: 36 dp icon, name, one-line sub, chevron. Tap (or ↓ / ↑ / Enter)
/// opens a floating glass menu that grows out of the field over a dim
/// (220 ms ease-out; closes back into it in 160 ms). Rows: icon, name, sub,
/// right-aligned meta, ✓ on the selected one. Picking draws the ✓ (200 ms),
/// gives a selection haptic, swaps the field's face, closes, then calls
/// [onChanged] (only when the value changed).
///
/// [value] is compared with `==` against the items; a value that is not in
/// [items] is shown blank ([placeholder]) and no row is ticked — model pickers
/// rely on this (a deleted custom model must not crash or show a
/// stale name).
///
/// Accessibility: the field is a button with `expanded`; rows are buttons in a
/// mutually exclusive group, `selected`, labelled "name, sub, meta, n of N";
/// headings are headers. Keyboard: ↑ ↓ Home End move, Enter/Space pick, Esc
/// closes, letters jump to a matching name.
///
/// Reduced motion: the menu fades in/out in 120 ms, no grow, creatures still.
///
/// [style] [RichSelectStyle.chip] draws the trigger as Home's chip instead of
/// the form field (the recorder's "Save to folder" chip); the menu still grows
/// out of it.
class RichSelect<T> extends StatefulWidget {
  const RichSelect({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    this.onChangedAsync,
    this.title,
    this.semanticLabel,
    this.placeholder = 'Choose…',
    this.style = RichSelectStyle.field,
    this.searchHint,
    this.searchThreshold = 8,
    this.onAddKey,
  });

  final List<RichSelectItem<T>> items;
  final T? value;
  final ValueChanged<T>? onChanged;

  /// In place of [onChanged] when a pick can still be refused (a
  /// confirmation the user cancels): completes with whether the value
  /// changed. False puts the field back on [value] (QA 1.1.8 B2: it kept
  /// showing the cancelled pick).
  final Future<bool> Function(T value)? onChangedAsync;

  /// "Add key" on a [RichSelectItem.needsKey] row: called with its value
  /// after the menu has closed (open that provider's key tray). Null: such
  /// rows show their meta and can't be acted on.
  final ValueChanged<T>? onAddKey;

  /// Optional heading at the top of the open menu ("Summary model").
  final String? title;

  /// What the field picks, for screen readers ("Summary model"); read as
  /// "Summary model: GPT-6 Luna".
  final String? semanticLabel;

  /// Field text when [value] is missing from [items].
  final String placeholder;

  /// How the closed trigger looks.
  final RichSelectStyle style;

  /// Opt-in search ("Search folders"): with more than [searchThreshold]
  /// items, the open menu gets a 44 dp filter field above the rows that
  /// filters labels as you type (case-insensitive). The empty state reads
  /// "No folders match" (the hint's noun) or "No matches". Null: no search.
  final String? searchHint;
  final int searchThreshold;

  @override
  State<RichSelect<T>> createState() => _RichSelectState<T>();
}

/// The closed trigger's look.
enum RichSelectStyle {
  /// The 56 dp bordered form field: 36 dp icon, name, sub line, chevron.
  field,

  /// Home's chip (the recorder's folder picker): a 36 dp
  /// pill on `surface`, no border, inside a 44 dp hit target; 20 dp icon slot
  /// (18 dp glyph), the name 14/500 (ellipsis, no sub line) and a 16 dp
  /// chevron, all in `text`. Sizes to its content, shrinks with ellipsis.
  /// Open: 1.5 dp `accentText` ring.
  chip,

  /// Home's sort trigger ("Newest first ⌄"): the
  /// quiet text chip — a 44 dp pill with no fill, 8 dp side padding, 16 dp
  /// glyph, the name 12/500 and a 16 dp chevron, all `textSubtle`. Open:
  /// 1.5 dp `accentText` ring. Sizes to its content.
  textChip,

  /// A plain form select that matches the text fields beside it (the
  /// key tray's Bedrock region): 48 dp min, `background`
  /// fill, 1 dp `lineStrong` border, r12, 16 dp inset, the label 16/400
  /// `text` (ellipsis, no icon or sub line), a 20 dp chevron. Open: 2 dp
  /// `focus` border (as a focused text field).
  input,
}

class _RichSelectState<T> extends State<RichSelect<T>> {
  bool _open = false;
  bool _picked = false;
  bool _hasPending = false;
  T? _pending;

  int get _selectedIndex {
    final v = _hasPending ? _pending : widget.value;
    if (v == null) return -1;
    return widget.items.indexWhere((i) => i.value == v);
  }

  bool get _enabled => (widget.onChanged != null || widget.onChangedAsync != null) && widget.items.isNotEmpty;

  @override
  void didUpdateWidget(RichSelect<T> old) {
    super.didUpdateWidget(old);
    if (_hasPending && widget.value == _pending) _hasPending = false;
  }

  Future<void> _openMenu() async {
    if (_open || !_enabled) return;
    final box = context.findRenderObject() as RenderBox?;
    final nav = Navigator.of(context);
    final navBox = nav.context.findRenderObject() as RenderBox?;
    if (box == null || navBox == null || !box.hasSize) return;
    final field = box.localToGlobal(Offset.zero, ancestor: navBox) & box.size;
    HoloHaptics.light();
    setState(() => _open = true);
    final picked = await nav.push<_Picked<T>>(
      _RichMenuRoute<T>(
        field: field,
        items: widget.items,
        selected: _selectedIndex,
        title: widget.title,
        label: widget.semanticLabel ?? widget.title,
        searchHint: widget.items.length > widget.searchThreshold ? widget.searchHint : null,
        reduceMotion: context.reduceMotion,
        dark: context.holo.isDark,
        canAddKey: widget.onAddKey != null,
        onPick: (i) {
          if (!mounted) return;
          final v = widget.items[i].value;
          if (v != widget.value) {
            setState(() {
              _pending = v;
              _hasPending = true;
              _picked = true;
            });
          }
        },
        capturedThemes: InheritedTheme.capture(from: context, to: nav.context),
      ),
    );
    if (!mounted) return;
    setState(() => _open = false);
    if (picked != null && picked.addKey) {
      widget.onAddKey?.call(picked.value);
      return;
    }
    if (picked == null || picked.value == widget.value) return;
    final ask = widget.onChangedAsync;
    if (ask == null) {
      widget.onChanged?.call(picked.value);
      return;
    }
    if (await ask(picked.value) || !mounted) return;
    // Refused: back to the value it shows when nothing is pending.
    if (_hasPending && _pending == picked.value) setState(() => _hasPending = false);
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final i = _selectedIndex;
    final item = i >= 0 ? widget.items[i] : null;
    final reduce = context.reduceMotion;
    final input = widget.style == RichSelectStyle.input;
    final chip = !input && widget.style != RichSelectStyle.field;
    final quiet = widget.style == RichSelectStyle.textChip;

    final face = AnimatedSwitcher(
      duration: reduce ? Duration.zero : HoloMotion.s,
      reverseDuration: reduce ? Duration.zero : const Duration(milliseconds: 150),
      switchInCurve: HoloMotion.out,
      switchOutCurve: const FlippedCurve(HoloMotion.out),
      layoutBuilder: (current, previous) => Stack(alignment: AlignmentDirectional.centerStart, children: [...previous, ?current]),
      transitionBuilder: (child, anim) {
        final incoming = child.key == ValueKey(i);
        return AnimatedBuilder(
          animation: anim,
          child: child,
          builder: (context, child) => Opacity(
            opacity: anim.value,
            child: Transform.translate(offset: Offset(0, (1 - anim.value) * (incoming ? 6 : -6)), child: child),
          ),
        );
      },
      child: KeyedSubtree(
        key: ValueKey(i),
        child: input
            ? Text(
                item?.label ?? widget.placeholder,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: h.textStyles.body.copyWith(color: item == null ? h.textSubtle : h.text, fontWeight: FontWeight.w400),
              )
            : chip
            ? _ChipFace(
                item: item,
                placeholder: widget.placeholder,
                slot: _picked ? RichSelectSlot.picked : RichSelectSlot.field,
                quiet: quiet,
              )
            : _Face(item: item, placeholder: widget.placeholder, slot: _picked ? RichSelectSlot.picked : RichSelectSlot.field),
      ),
    );

    final chevron = AnimatedRotation(
      turns: _open ? 0.5 : 0,
      duration: reduce ? Duration.zero : HoloMotion.s,
      curve: HoloMotion.out,
      child: chip
          ? HoloIcon(HoloIcons.chevDown, size: 16, color: quiet ? h.textSubtle : h.text)
          : HoloIcon(HoloIcons.chevDown, size: 20, color: h.textSubtle),
    );

    // Chip: 36 dp pill, surface, no
    // border, 8 / 12 dp inline padding, 6 dp gaps; sizes to its content.
    // Text chip (`.hm-rs-sort`): the whole 44 dp pill, no fill, 8 dp padding.
    // Open: a 1.5 dp `accentText` ring inside the pill (`[aria-expanded]`).
    final chipBody = AnimatedContainer(
      duration: reduce ? Duration.zero : HoloMotion.xs,
      curve: HoloMotion.out,
      height: quiet ? 44 : 36,
      padding: quiet ? const EdgeInsets.symmetric(horizontal: HoloSpace.s2) : const EdgeInsetsDirectional.fromSTEB(8, 0, 12, 0),
      decoration: BoxDecoration(
        color: quiet ? h.surface.withValues(alpha: 0) : h.surface,
        borderRadius: BorderRadius.circular(HoloRadius.pill),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(HoloRadius.pill),
        border: Border.all(color: _open ? h.accentText : h.accentText.withValues(alpha: 0), width: 1.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: face),
          const SizedBox(width: 6),
          chevron,
        ],
      ),
    );

    final fieldRadius = input ? HoloRadius.control : 18.0;
    final field = AnimatedContainer(
      duration: reduce ? Duration.zero : HoloMotion.xs,
      curve: HoloMotion.out,
      constraints: BoxConstraints(minHeight: input ? 48 : 56),
      padding: input ? const EdgeInsetsDirectional.fromSTEB(16, 0, 12, 0) : const EdgeInsetsDirectional.fromSTEB(8, 8, 12, 8),
      decoration: BoxDecoration(
        color: input ? h.background : h.surface,
        borderRadius: BorderRadius.circular(fieldRadius),
        border: input
            ? Border.all(color: _open ? h.focus : h.lineStrong, width: _open ? 2 : 1)
            : Border.all(color: _open ? h.accentText : h.line, width: _open ? 1.5 : 1),
      ),
      child: Row(
        children: [
          Expanded(child: face),
          const SizedBox(width: HoloSpace.s3),
          chevron,
        ],
      ),
    );

    final label = [if (widget.semanticLabel != null) widget.semanticLabel!, item?.label ?? widget.placeholder].join(': ');

    return Semantics(
      container: true,
      button: true,
      expanded: _open,
      enabled: _enabled,
      label: label,
      hint: item?.sub,
      onTap: _enabled ? _openMenu : null,
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          enabled: _enabled,
          mouseCursor: _enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowDown): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.arrowUp): ActivateIntent(),
          },
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                _openMenu();
                return null;
              },
            ),
          },
          child: Builder(
            builder: (context) {
              final focused = Focus.of(context).hasFocus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
              return Opacity(
                opacity: _enabled ? 1 : 0.45,
                child: PressScale(
                  enabled: _enabled,
                  scale: HoloMotionFixes.rowPressScale,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _openMenu,
                    child: () {
                      final ringed = DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(chip ? HoloRadius.pill : fieldRadius),
                          boxShadow: focused
                              ? [BoxShadow(color: h.background, spreadRadius: 2), BoxShadow(color: h.focus, spreadRadius: 4)]
                              : null,
                        ),
                        child: chip ? chipBody : field,
                      );
                      // The chip's 44 dp hit target around its 36 dp pill.
                      return chip
                          ? ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 44),
                              child: Center(widthFactor: 1, heightFactor: 1, child: ringed),
                            )
                          : ringed;
                    }(),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Opens the rich menu (the same grow-from, scrim, hold for price, ✓ draw and
/// close-then-return as a [RichSelect] field) from any control, e.g. the chat
/// composer's model chip. [anchor] is the control's GLOBAL rect
/// (`box.localToGlobal(Offset.zero) & box.size`); the menu grows from it and,
/// with [fullWidth] (default), spans the
/// screen minus 12 dp each side. Completes with the picked item's value after
/// the menu has closed (it may equal [value]; compare yourself), or null when
/// dismissed. Use [modelSelectItems] for a model menu.
///
/// [bar]: the GLOBAL rect of a bar the control sits in (the chat composer).
/// The menu is then placed 8 dp above or below the whole bar instead of the
/// control, so it never covers the bar; it still grows from [anchor].
///
/// [onAddKey]: see [RichSelect.onAddKey]; the menu then completes with null.
///
/// [footer]: pinned under the list, outside its scroll (it draws its own
/// top line); the menu stays open while it is used.
///
/// [note]: a line under the title (`.vp-rs-note`: 12/400/1.5 text-2), e.g.
/// "Also changes Settings › Models & defaults." when the pick is app-wide.
Future<T?> showRichSelectMenu<T>(
  BuildContext context, {
  required Rect anchor,
  required List<RichSelectItem<T>> items,
  T? value,
  String? title,
  String? semanticLabel,
  bool fullWidth = true,
  Rect? bar,
  ValueChanged<T>? onAddKey,
  Widget? footer,
  String? note,
}) async {
  final nav = Navigator.of(context);
  final navBox = nav.context.findRenderObject();
  if (navBox is! RenderBox || items.isEmpty) return null;
  final field = navBox.globalToLocal(anchor.topLeft) & anchor.size;
  final place = bar == null ? null : navBox.globalToLocal(Offset(anchor.left, bar.top)) & Size(anchor.width, bar.height);
  HoloHaptics.light();
  final picked = await nav.push<_Picked<T>>(
    _RichMenuRoute<T>(
      field: field,
      place: place,
      items: items,
      selected: value == null ? -1 : items.indexWhere((i) => i.value == value),
      title: title,
      label: semanticLabel ?? title,
      reduceMotion: context.reduceMotion,
      dark: context.holo.isDark,
      onPick: (_) {},
      canAddKey: onAddKey != null,
      capturedThemes: InheritedTheme.capture(from: context, to: nav.context),
      fullWidth: fullWidth,
      footer: footer,
      note: note,
    ),
  );
  if (picked != null && picked.addKey) {
    onAddKey?.call(picked.value);
    return null;
  }
  return picked?.value;
}

/// The chip's face: 20 dp icon slot, 6 dp gap, the name (one line, ellipsis).
/// An item's leading art for [slot]: its [RichSelectItem.leading] builder, or
/// its [RichSelectItem.icon] as a tinted tile ([chipIcon] null) or a bare
/// chip glyph ([chipIcon] = size, [chipColor]).
Widget _leadingOf(BuildContext context, RichSelectItem<dynamic> it, RichSelectSlot slot, {double? chipIcon, Color? chipColor}) {
  final b = it.leading;
  if (b != null) return b(context, slot);
  final h = context.holo;
  if (chipIcon != null) return HoloIcon(it.icon!, size: chipIcon, color: chipColor);
  return Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(color: h.accentSoft, borderRadius: BorderRadius.circular(HoloRadius.control)),
    alignment: Alignment.center,
    child: HoloIcon(it.icon!, size: 22, color: h.accentText),
  );
}

class _ChipFace<T> extends StatelessWidget {
  const _ChipFace({required this.item, required this.placeholder, required this.slot, required this.quiet});

  final RichSelectItem<T>? item;
  final String placeholder;
  final RichSelectSlot slot;

  /// [RichSelectStyle.textChip]: 12/500 `textSubtle`, 16 dp glyph.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final it = item;
    final color = quiet || it == null ? h.textSubtle : h.text;
    final style = quiet
        ? h.textStyles.caption.copyWith(fontWeight: FontWeight.w500, height: 1.2, color: color)
        : h.textStyles.secondary.copyWith(fontWeight: FontWeight.w500, height: 1.2, color: color);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (it != null && it._hasLeading) ...[
          SizedBox.square(
            dimension: 20,
            child: Center(
              child: _leadingOf(context, it, slot, chipIcon: quiet ? 16 : 18, chipColor: color),
            ),
          ),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(it?.label ?? placeholder, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: style),
        ),
      ],
    );
  }
}

class _Face<T> extends StatelessWidget {
  const _Face({required this.item, required this.placeholder, required this.slot});

  final RichSelectItem<T>? item;
  final String placeholder;
  final RichSelectSlot slot;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final it = item;
    return Row(
      children: [
        if (it != null && it._hasLeading) ...[
          SizedBox.square(dimension: 36, child: Center(child: _leadingOf(context, it, slot))),
          const SizedBox(width: HoloSpace.s3),
        ],
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                it?.label ?? placeholder,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: type.rowTitle.copyWith(height: 1.3, color: it == null ? h.textSubtle : h.text),
              ),
              if (it?.sub != null)
                Text(
                  it!.sub!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: type.caption.copyWith(fontWeight: FontWeight.w400, height: 1.3),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Picked<T> {
  const _Picked(this.value, {this.addKey = false});
  final T value;

  /// "Add key" on a needs-key row, not a pick.
  final bool addKey;
}

/// One row of the open menu. Public for the Help demo (D26), which draws the
/// menu from these rows.
class RichMenuRow<T> extends StatelessWidget {
  const RichMenuRow({
    super.key,
    required this.item,
    required this.index,
    required this.count,
    required this.selected,
    required this.active,
    required this.onTap,
    this.priceHint,
    this.onHoldPointer,
    this.stackAbove,
    this.onActivate,
    this.onAddKey,
    this.nudge = 0,
  });

  static TextStyle titleStyle(HoloType type) => type.rowTitle.copyWith(height: 1.3, fontWeight: FontWeight.w500);
  static TextStyle metaStyle(HoloType type) => HoloType.tabular(type.caption.copyWith(fontWeight: FontWeight.w400));

  /// The menu's widest name + gap + price ([_RichMenu]); when the row's text
  /// column is narrower, the price moves under the name. Null: never.
  final double? stackAbove;

  final RichSelectItem<T> item;
  final int index;
  final int count;
  final bool selected;
  final bool active;
  final VoidCallback onTap;

  /// The price in words (semantics hint), so nobody needs the hold.
  final String? priceHint;

  /// Raw pointer events for hold-for-price (rows with a price only).
  final ValueChanged<PointerEvent>? onHoldPointer;

  /// A screen reader's activate (default [onTap]). A needs-key row has none:
  /// screen readers reach its Add key pill as a separate button.
  final VoidCallback? onActivate;

  /// A [RichSelectItem.needsKey] row's Add key pill (null: no pill, the
  /// meta shows).
  final VoidCallback? onAddKey;

  /// Bumped on each tap of a needs-key row: the pill bounces once.
  final int nudge;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    // No key: the model fades to 50 % (its ✓ too), the Add key pill stays
    // full strength in the price's place; no hover / keyboard tint, no press.
    final nk = item.needsKey;
    final addKey = nk ? onAddKey : null;
    Widget faded(Widget w) => nk ? Opacity(opacity: 0.5, child: w) : w;
    final bg = selected
        ? h.accent.withValues(alpha: active && !nk ? 0.20 : 0.14)
        : active && !nk
        ? h.text.withValues(alpha: 0.07)
        : h.text.withValues(alpha: 0);
    final shownMeta = addKey != null ? null : item.meta;
    // "Needs a key. GPT-6 Luna, Ends Feb 2027 · …" ("Needs a key. Press
    // Enter to add it. …" with a keyboard): the sub's own "Needs a key"
    // isn't read twice.
    final sub = nk ? item.sub?.replaceFirst(RegExp(r'^Needs a key( · )?'), '') : item.sub;
    final label = [
      item.label,
      if (sub != null && sub.isNotEmpty) sub,
      ?shownMeta,
      '${index + 1} of $count',
    ].join(', ');
    Widget row = Opacity(
      opacity: item.enabled ? 1 : 0.45,
      child: PressScale(
        enabled: item.enabled && !nk,
        scale: HoloMotionFixes.rowPressScale,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: item.enabled ? onTap : null,
          // The row's Semantics below carries the tap (or, needs-key, none).
          excludeFromSemantics: true,
          child: AnimatedContainer(
            duration: HoloMotion.xs,
            curve: HoloMotion.out,
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 12, 8),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
            child: Row(
              children: [
                if (item._hasLeading) ...[
                  ExcludeSemantics(
                    child: faded(SizedBox.square(dimension: 36, child: Center(child: _leadingOf(context, item, RichSelectSlot.menu)))),
                  ),
                  const SizedBox(width: HoloSpace.s3),
                ],
                Expanded(
                  child: ExcludeSemantics(
                    child: faded(LayoutBuilder(
                    builder: (context, c) {
                      final titleStyle = RichMenuRow.titleStyle(type);
                      final metaStyle = RichMenuRow.metaStyle(type);
                      final meta = shownMeta;
                      // The name has priority: when the menu's names + prices
                      // don't fit side by side (large text, narrow phone), the
                      // price moves under the name and the name may wrap.
                      // Otherwise the name and its line wrap to 2 lines
                      // beside the price instead of being cut off.
                      final stack = meta != null && stackAbove != null && stackAbove! > c.maxWidth;
                      // No price column (e.g. the Summary language flags):
                      // the whole width is the text's, so let it wrap to 3.
                      final lines = stack || meta == null ? 3 : 2;
                      final text = Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.label, maxLines: lines, overflow: TextOverflow.ellipsis, style: titleStyle),
                          if (item.sub != null)
                            Text(
                              item.sub!,
                              maxLines: lines,
                              overflow: TextOverflow.ellipsis,
                              // "Needs a key · …" a step stronger (text-2).
                              style: type.caption.copyWith(fontWeight: FontWeight.w400, height: 1.3, color: nk ? h.textMuted : null),
                            ),
                          if (stack) Text(meta, style: metaStyle),
                        ],
                      );
                      if (meta == null || stack) return text;
                      return Row(
                        children: [
                          Expanded(child: text),
                          const SizedBox(width: HoloSpace.s3),
                          Text(meta, style: metaStyle, textAlign: TextAlign.right),
                        ],
                      );
                    },
                  )),
                  ),
                ),
                if (addKey != null) ...[
                  const SizedBox(width: HoloSpace.s3),
                  // Its own enabled button for screen readers: the row
                  // itself is disabled, so TalkBack can't activate it.
                  AddKeyPill(onTap: addKey, nudge: nudge, semanticLabel: item.addKeyLabel ?? 'Add key for ${item.label}'),
                ],
                const SizedBox(width: HoloSpace.s3),
                ExcludeSemantics(child: faded(_Check(on: selected, color: h.accentText))),
              ],
            ),
          ),
        ),
      ),
    );
    final hold = onHoldPointer;
    if (hold != null) {
      row = Listener(onPointerDown: hold, onPointerMove: hold, onPointerUp: hold, onPointerCancel: hold, child: row);
    }
    // A needs-key row is disabled and has no action of its own (it can't be
    // picked); its Add key pill is a separate, enabled button inside it, so
    // a screen reader can reach it. Enter on the row still opens Add key
    // (the menu's key handler), but only desktop says so: on a phone the
    // disabled row does nothing for TalkBack, the Add key button does (QA2 N4).
    if (nk) {
      final platform = Theme.of(context).platform;
      final keyboard = platform == TargetPlatform.macOS || platform == TargetPlatform.windows || platform == TargetPlatform.linux;
      return Semantics(
        container: true,
        selected: selected,
        inMutuallyExclusiveGroup: true,
        enabled: false,
        label: '${addKey != null && keyboard ? 'Needs a key. Press Enter to add it.' : 'Needs a key.'} $label',
        hint: priceHint,
        child: row,
      );
    }
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      enabled: item.enabled,
      label: label,
      hint: priceHint,
      onTap: item.enabled ? (onActivate ?? onTap) : null,
      child: ExcludeSemantics(child: row),
    );
  }
}

/// The "Add key" pill of a greyed "Needs a key" model row (menus and the
/// Summarize tray): 32 dp pill on `accentSoft`, 12 dp sides, "Add key"
/// 12/600 in `accentText`, always full strength. Each change of [nudge]
/// bounces it once (1 → 1.08 → 1 over 260 ms, ease-out; none under reduced
/// motion). [tapHeight]: the hit area's height around the pill (the tray's
/// 44 dp button). [semanticLabel]: a button for screen readers ("Add an
/// Anthropic key for Claude Opus 5.5"); null = silent (the menu row speaks).
class AddKeyPill extends StatefulWidget {
  const AddKeyPill({super.key, required this.onTap, this.nudge = 0, this.tapHeight = 32, this.semanticLabel});

  final VoidCallback onTap;
  final int nudge;
  final double tapHeight;
  final String? semanticLabel;

  @override
  State<AddKeyPill> createState() => _AddKeyPillState();
}

class _AddKeyPillState extends State<AddKeyPill> with SingleTickerProviderStateMixin {
  late final AnimationController _bounce = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
  static final _scale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 1, end: 1.08), weight: 1),
    TweenSequenceItem(tween: Tween(begin: 1.08, end: 1), weight: 1),
  ]).chain(CurveTween(curve: HoloMotion.out));

  @override
  void didUpdateWidget(AddKeyPill old) {
    super.didUpdateWidget(old);
    if (widget.nudge != old.nudge && !context.reduceMotion) _bounce.forward(from: 0);
  }

  @override
  void dispose() {
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final pill = Container(
      constraints: const BoxConstraints(minHeight: 32),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
      decoration: BoxDecoration(color: h.accentSoft, borderRadius: BorderRadius.circular(HoloRadius.pill)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Add key',
            maxLines: 1,
            softWrap: false,
            style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w600, color: h.accentText, height: 1.2),
          ),
        ],
      ),
    );
    final hit = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: widget.tapHeight),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: ScaleTransition(scale: _bounce.drive(_scale), child: pill),
        ),
      ),
    );
    final label = widget.semanticLabel;
    if (label == null) return ExcludeSemantics(child: hit);
    // Its own node (never merged into a disabled row around it).
    return Semantics(
      container: true,
      button: true,
      enabled: true,
      label: label,
      onTap: widget.onTap,
      child: ExcludeSemantics(child: hit),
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

/// The ✓: drawn in over 200 ms when a row becomes selected (stroke reveal).
class _Check extends StatelessWidget {
  const _Check({required this.on, required this.color});

  final bool on;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final reduce = context.reduceMotion;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: on ? 1 : 0),
      duration: on && !reduce ? HoloMotion.s - const Duration(milliseconds: 20) : Duration.zero,
      curve: HoloMotion.out,
      builder: (context, t, _) => CustomPaint(size: const Size.square(20), painter: _CheckPainter(t, color)),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter(this.t, this.color);

  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0) return;
    final s = size.width / 24;
    final path = Path()
      ..moveTo(5 * s, 12.5 * s)
      ..lineTo(9.5 * s, 17 * s)
      ..lineTo(19 * s, 7.5 * s);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (t >= 1) {
      canvas.drawPath(path, paint);
      return;
    }
    final out = Path();
    for (final PathMetric m in path.computeMetrics()) {
      out.addPath(m.extractPath(0, m.length * t), Offset.zero);
    }
    canvas.drawPath(out, paint);
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.t != t || old.color != color;
}

// ---------------------------------------------------------------------------
// Model pickers.

/// A model menu's provider heading ("OPENROUTER", "BEDROCK"): the RichSelect
/// menu draws one above each group, and the Summarize tray reuses it so the
/// same model under two providers (Claude via Anthropic and via Bedrock)
/// reads as two choices. [first] = top of the list (less space above).
class RichSelectGroupHeading extends StatelessWidget {
  const RichSelectGroupHeading(this.label, {super.key, this.first = false});
  final String label;
  final bool first;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, first ? 4 : 12, 12, 4),
          child: Text(
            label.toUpperCase(),
            // `.vi-rs-group`: 11 px / 650, 0.08 em tracking, all-small-caps.
            // Inter here has no small caps, so (like the browser) draw
            // scaled capitals: 7.5 px caps (measured:
            // "OPENROUTER" 58 dp wide, 5 dp tall) with the 11 px
            // tracking (0.88) and line box (16.5).
            style: context.holo.textStyles.caption
                .copyWith(fontSize: 7.5, fontWeight: FontWeight.w600, letterSpacing: 0.88, height: 16.5 / 7.5),
          ),
        ),
      );
}
