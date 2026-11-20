import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, PathMetric;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart' show GestureDisposition, OneSequenceGestureRecognizer, PointerDeviceKind, PrimaryPointerGestureRecognizer, kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/settings/providers/custom_models_provider.dart';
import '../../features/settings/widgets/add_key.dart';
import '../config/custom_models.dart';
import '../motion/motion.dart';
import '../services/key_health.dart';
import '../theme/holo_theme_ext.dart';
import '../utils/constants.dart';
import '../utils/pricing.dart';
import 'creature.dart';
import 'holo_icon.dart';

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

// ---------------------------------------------------------------------------
// Hold for price.

/// A row's price: USD per 1M tokens ([RichSelectPrice.tokens]) or per audio
/// minute ([RichSelectPrice.perMinute]), the provider (line 1 after the name),
/// an optional ready sentence ([estimate], e.g. "About $0.04 for this
/// recording"; see [aboutCostSentence]) and an optional quiet last line
/// ([note], "Price set by OpenRouter").
@immutable
class RichSelectPrice {
  const RichSelectPrice.tokens({required double this.input, required double this.output, this.provider, this.estimate, this.note})
    : perMinute = null;

  const RichSelectPrice.perMinute(double this.perMinute, {this.provider, this.estimate, this.note}) : input = null, output = null;

  /// USD per 1M input tokens.
  final double? input;

  /// USD per 1M output tokens.
  final double? output;

  /// USD per minute of audio (speech-to-text).
  final double? perMinute;
  final String? provider;
  final String? estimate;
  final String? note;

  RichSelectPrice _withProvider(String? p) => provider != null || p == null
      ? this
      : perMinute != null
      ? RichSelectPrice.perMinute(perMinute!, provider: p, estimate: estimate, note: note)
      : RichSelectPrice.tokens(input: input!, output: output!, provider: p, estimate: estimate, note: note);
}

/// The bubble's lines: [head] ("GPT-6 Luna · OpenAI"), the rate parts
/// (joined by " · ", each kept on one line), an accent estimate line
/// ('' when none; for per-minute prices the estimate is a rate part) and a
/// quiet [note] line ('' when none).
typedef RichSelectPriceLines = ({String head, List<String> rate, String estimate, String note});

/// "$3", "$0.10", "$0.006": whole dollars bare, exact cents with 2
/// decimals, anything finer to 3 significant digits.
String formatUsdRate(num v) {
  final n = v.toDouble();
  if (!n.isFinite) return '';
  String plain(double d) => d == d.roundToDouble() ? d.toInt().toString() : d.toString();
  if (n == n.roundToDouble()) return '\$${plain(n)}';
  if ((n * 100 - (n * 100).round()).abs() < 1e-9) return '\$${n.toStringAsFixed(2)}';
  return '\$${plain(double.parse(n.toStringAsPrecision(3)))}';
}

/// "name · provider", then the rates. Null without a price.
RichSelectPriceLines? richSelectPriceLines(String name, RichSelectPrice? p) {
  if (p == null) return null;
  final provider = p.provider;
  final hasProvider = provider != null && provider.isNotEmpty;
  // "Claude Sonnet 5.5 (Bedrock)" + "Bedrock" → "Claude Sonnet 5.5 · Bedrock", not the provider twice.
  var shown = name;
  final tail = hasProvider ? RegExp(r'\s*\(([^()]*)\)$').firstMatch(name) : null;
  final inBrackets = tail?[1]?.trim().toLowerCase() ?? '';
  if (tail != null && inBrackets.isNotEmpty && provider!.toLowerCase().contains(inBrackets)) shown = name.substring(0, tail.start);
  final head = [shown, if (hasProvider) provider].join(' · ');
  final est = p.estimate != null && p.estimate!.isNotEmpty ? p.estimate! : null;
  final note = p.note ?? '';
  if (p.perMinute != null) {
    return (head: head, rate: ['${formatUsdRate(p.perMinute!)} per minute of audio', ?est], estimate: '', note: note);
  }
  if (p.input == null && p.output == null) return null;
  return (
    head: head,
    rate: ['${formatUsdRate(p.input ?? 0)} per 1M input tokens', '${formatUsdRate(p.output ?? 0)} per 1M output tokens'],
    estimate: est ?? '',
    note: note,
  );
}

/// The same words for screen readers: "$2 per 1M
/// input tokens, $10 per 1M output tokens. About $0.04 for this recording".
String richSelectPriceText(String name, RichSelectPrice? p) {
  final l = richSelectPriceLines(name, p);
  if (l == null) return '';
  return [l.rate.join(', '), if (l.estimate.isNotEmpty) l.estimate, if (l.note.isNotEmpty) l.note].join('. ');
}

/// "About $0.04 for this recording" / "Less than $0.01 per question on this
/// recording", for [RichSelectPrice.estimate].
String aboutCostSentence(double usd, String tail) {
  if (usd < 0.01) return 'Less than \$0.01 $tail';
  final parts = usd.toStringAsFixed(2).split('.');
  final whole = parts.first.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return 'About \$$whole.${parts.last} $tail';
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

  bool get _enabled => widget.onChanged != null && widget.items.isNotEmpty;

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
    if (picked != null && picked.value != widget.value) widget.onChanged?.call(picked.value);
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

// ---------------------------------------------------------------------------
// The menu route.

class _RichMenuRoute<T> extends PopupRoute<_Picked<T>> {
  _RichMenuRoute({
    required this.field,
    required this.items,
    required this.selected,
    required this.title,
    required this.label,
    required this.reduceMotion,
    required this.dark,
    required this.onPick,
    required this.capturedThemes,
    this.fullWidth = false,
    this.searchHint,
    this.place,
    this.canAddKey = false,
  });

  final Rect field;

  /// Where the menu is placed against, when not [field] (the menu still
  /// grows from [field]): see `showRichSelectMenu` `bar`.
  final Rect? place;
  final List<RichSelectItem<T>> items;
  final int selected;
  final String? title;
  final String? label;
  final bool reduceMotion;
  final bool dark;
  final ValueChanged<int> onPick;
  final CapturedThemes capturedThemes;
  final bool fullWidth;
  final String? searchHint;

  /// The caller handles "Add key" ([RichSelect.onAddKey]).
  final bool canAddKey;

  @override
  Color? get barrierColor => null; // the scrim below fades with its own curve

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Close menu';

  @override
  Duration get transitionDuration => reduceMotion ? HoloMotion.tabFade : HoloMotion.menuOpen;

  @override
  Duration get reverseTransitionDuration => reduceMotion ? HoloMotion.tabFade : HoloMotionFixes.menuClose;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final mq = MediaQuery.of(context);
    final menu = _RichMenu<T>(
      items: items,
      selected: selected,
      title: title,
      label: label,
      searchHint: searchHint,
      onPick: (i) {
        onPick(i);
        Navigator.of(context).pop(_Picked(items[i].value));
      },
      onAddKey: canAddKey ? (i) => Navigator.of(context).pop(_Picked(items[i].value, addKey: true)) : null,
      pickDelay: reduceMotion ? Duration.zero : const Duration(milliseconds: 190),
    );
    return capturedThemes.wrap(
      _MenuPlacement(
        field: place ?? field,
        padding: mq.padding + EdgeInsets.only(bottom: mq.viewInsets.bottom),
        fullWidth: fullWidth,
        child: _GrowFrom(animation: animation, field: field, enabled: !reduceMotion, child: menu),
      ),
    );
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final scrim = CurvedAnimation(parent: animation, curve: HoloMotion.out, reverseCurve: const FlippedCurve(HoloMotion.out));
    // Closing: the menu stays opaque for the first 55 % of the exit, then fades.
    // Opening: no fade unless reduced motion.
    final menuOpacity = _MenuOpacity(animation, fadeIn: reduceMotion);
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: FadeTransition(
              opacity: scrim,
              child: ColoredBox(color: const Color(0xFF000000).withValues(alpha: dark ? 0.48 : 0.28)),
            ),
          ),
        ),
        FadeTransition(opacity: menuOpacity, child: child),
      ],
    );
  }
}

/// Menu opacity: during the exit 1 until the raw value drops below .45, then
/// linear to 0; during the enter 1 (or the curve, for the reduced-motion fade).
class _MenuOpacity extends Animation<double> with AnimationWithParentMixin<double> {
  _MenuOpacity(this.parent, {required this.fadeIn});

  @override
  final Animation<double> parent;
  final bool fadeIn;

  @override
  double get value {
    final v = parent.value;
    if (parent.status == AnimationStatus.reverse || parent.status == AnimationStatus.dismissed) {
      return fadeIn ? v : (v / 0.45).clamp(0.0, 1.0);
    }
    return fadeIn ? HoloMotion.out.transform(v) : 1.0;
  }
}

/// Places the menu (laid out once, at its final height):
/// - under the field when it fits there, else above it when it fits there;
/// - else, when the roomier side still holds at least half the safe area,
///   on that side, ending 8 dp from the field and scrolling inside (the
///   chat composer chip's long menu stays above the chip);
/// - else pinned 8 dp under the safe top at full height (it then covers a
///   mid-screen field rather than being squeezed into a short list).
/// Safe area = 8 dp under the top inset to 16 dp above the bottom inset.
/// At least 300 dp wide (chips: full width), centred on the field, 12 dp
/// inside the screen edges.
class _MenuPlacement extends SingleChildRenderObjectWidget {
  const _MenuPlacement({required this.field, required this.padding, required this.fullWidth, required super.child});

  final Rect field;
  final EdgeInsets padding;
  final bool fullWidth;

  @override
  _RenderMenuPlacement createRenderObject(BuildContext context) =>
      _RenderMenuPlacement(field: field, padding: padding, fullWidth: fullWidth);

  @override
  void updateRenderObject(BuildContext context, _RenderMenuPlacement r) => r
    ..field = field
    ..padding = padding
    ..fullWidth = fullWidth;
}

class _RenderMenuPlacement extends RenderShiftedBox {
  _RenderMenuPlacement({required this._field, required this._padding, required this._fullWidth}) : super(null);

  static const double _pad = 12;
  static const double _gap = 8;

  Rect _field;
  set field(Rect v) {
    if (v == _field) return;
    _field = v;
    markNeedsLayout();
  }

  EdgeInsets _padding;
  set padding(EdgeInsets v) {
    if (v == _padding) return;
    _padding = v;
    markNeedsLayout();
  }

  bool _fullWidth;
  set fullWidth(bool v) {
    if (v == _fullWidth) return;
    _fullWidth = v;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final c = child;
    if (c == null) return;
    final top0 = _padding.top + _gap;
    final bot0 = size.height - _padding.bottom - 16; // 16 dp clear of the bottom edge
    final full = math.max(160.0, bot0 - top0);
    final w = _fullWidth ? size.width - _pad * 2 : math.min(size.width - _pad * 2, math.max(_field.width, 300.0));
    BoxConstraints within(double maxH) => BoxConstraints(minWidth: w, maxWidth: w, maxHeight: maxH);

    final below = bot0 - (_field.bottom + _gap);
    final above = _field.top - _gap - top0;
    final roomier = math.max(above, below);
    final double top;
    if (roomier >= full / 2) {
      // One layout, capped at the roomier side: a short menu comes out at its
      // own height (then under the field when it fits there, else above),
      // a long one at the cap. Never a full-height pass first: that briefly
      // makes the list taller, its scroll range shorter, and a list scrolled
      // near its end gets clamped up for good (the hold-for-price jump).
      c.layout(within(roomier), parentUsesSize: true);
      final h = c.size.height;
      final under = h < roomier ? h <= below : below > above;
      top = under ? _field.bottom + _gap : _field.top - _gap - h;
    } else {
      c.layout(within(full), parentUsesSize: true);
      if (c.size.height <= below) {
        top = _field.bottom + _gap;
      } else if (c.size.height <= above) {
        top = _field.top - _gap - c.size.height;
      } else {
        top = top0;
      }
    }
    final left = (_field.left + (_field.width - c.size.width) / 2).clamp(_pad, math.max(_pad, size.width - _pad - c.size.width)).toDouble();
    (c.parentData! as BoxParentData).offset = Offset(left, top.clamp(top0, math.max(top0, bot0 - c.size.height)).toDouble());
  }
}

/// Grows its child out of [field]: a translate from
/// the field's centre plus a rounded clip that opens from the field's size to
/// the full menu, both on the route animation (ease-out; flipped on exit).
class _GrowFrom extends SingleChildRenderObjectWidget {
  const _GrowFrom({required this.animation, required this.field, required this.enabled, required super.child});

  final Animation<double> animation;
  final Rect field;
  final bool enabled;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGrowFrom(
    CurvedAnimation(parent: animation, curve: HoloMotion.out, reverseCurve: const FlippedCurve(HoloMotion.out)),
    field,
    enabled,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderGrowFrom r) {
    r
      ..field = field
      ..enabled = enabled;
  }
}

class _RenderGrowFrom extends RenderProxyBox {
  _RenderGrowFrom(this._t, this.field, this.enabled);

  final Animation<double> _t;
  Rect field;
  bool enabled;
  static const double _radius = 26;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _t.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _t.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final v = _t.value;
    if (!enabled || v >= 1 || child == null) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final me = localToGlobal(Offset.zero) & size;
    final d = (field.center - me.center) * (1 - v);
    final ix = math.max(0.0, (size.width - field.width) / 2) * (1 - v);
    final iy = math.max(0.0, (size.height - field.height) / 2) * (1 - v);
    final r0 = math.min(field.height, field.width) / 2;
    final r = r0 + (_radius - r0) * v;
    final clip = RRect.fromRectAndRadius(Rect.fromLTRB(ix, iy, size.width - ix, size.height - iy), Radius.circular(r));
    layer = context.pushTransform(needsCompositing, offset, Matrix4.translationValues(d.dx, d.dy, 0), (context, offset) {
      context.pushClipRRect(needsCompositing, offset, Offset.zero & size, clip, super.paint);
    }, oldLayer: layer is TransformLayer ? layer as TransformLayer : null);
  }
}

// ---------------------------------------------------------------------------
// The menu itself.

class _RichMenu<T> extends StatefulWidget {
  const _RichMenu({
    required this.items,
    required this.selected,
    required this.title,
    required this.label,
    required this.onPick,
    required this.pickDelay,
    this.searchHint,
    this.onAddKey,
  });

  final List<RichSelectItem<T>> items;
  final int selected;
  final String? title;
  final String? label;
  final ValueChanged<int> onPick;
  final Duration pickDelay;

  /// "Add key" on a needs-key row (closes the menu). Null: no pill.
  final ValueChanged<int>? onAddKey;

  /// Non-null: the filter field ([RichSelect.searchHint]).
  final String? searchHint;

  @override
  State<_RichMenu<T>> createState() => _RichMenuState<T>();
}

class _RichMenuState<T> extends State<_RichMenu<T>> with SingleTickerProviderStateMixin, _PriceBubbleHost<_RichMenu<T>> {
  late int _selected = widget.selected;
  late int _active = _selected >= 0 ? _selected : _next(-1, 1);
  late final List<GlobalKey> _keys = List.generate(widget.items.length, (_) => GlobalKey());
  final FocusNode _focus = FocusNode(debugLabel: 'RichSelect menu');
  bool _picking = false;
  bool _keyboard = false;
  final _scroll = ScrollController();
  final _column = GlobalKey();
  static const double _listPadTop = 4;

  /// The list has scrolled: the 1 dp `lineStrong` hairline under the title.
  final _scrolled = ValueNotifier(false);

  // Search: the query, the field's focus (arrows / Enter / Esc still drive
  // the list from it), and the card height before filtering, kept so the
  // card doesn't shrink and jump while results narrow down.
  final _query = TextEditingController();
  late final FocusNode _searchFocus = FocusNode(debugLabel: 'RichSelect search', onKeyEvent: _onSearchKey);
  final _card = GlobalKey();
  double? _cardHeight;

  bool _visible(int i) {
    final q = _query.text.trim().toLowerCase();
    return q.isEmpty || widget.items[i].label.toLowerCase().contains(q);
  }

  void _onQuery() {
    setState(() {
      _keyboard = false;
      final first = _next(-1, 1);
      _active = _visible(_active) && widget.items[_active].enabled ? _active : first;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  KeyEventResult _onSearchKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter) {
      return _onKey(node, e);
    }
    return KeyEventResult.ignored;
  }

  String _typed = '';
  DateTime _typedAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Hold for price: one bubble at a time, over the held (or keyboard-active) row.
  static const Duration _holdDelay = Duration(milliseconds: 450);
  static const double _holdSlop = 10;
  Timer? _holdTimer;
  int? _holdPointer;
  Offset? _holdStart;
  int? _priceRow;

  /// Wins the held pointer once the bubble shows, so the list's scroll drag
  /// (and the row's tap) lose it: a held finger that drifts never scrolls.
  _HoldClaimRecognizer? _holdClaim;

  @override
  void initState() {
    super.initState();
    if (widget.searchHint != null) _query.addListener(_onQuery);
    // `.vi-rs-menu.is-scrolled`: scrollTop > 0.
    _scroll.addListener(() => _scrolled.value = _scroll.offset > 0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.searchHint != null) _cardHeight = _card.currentContext?.size?.height;
      _focus.requestFocus();
      final i = _selected >= 0 ? _selected : -1;
      final ctx = i >= 0 ? _keys[i].currentContext : null;
      // Only a menu that still overflows scrolls: centre the selected row,
      // then snap so no row or group label is cut under the title.
      if (ctx == null || !_scroll.hasClients || _scroll.position.maxScrollExtent <= 0) return;
      // Only the menu's own list, never a page it sits in.
      _scroll.position.ensureVisible(ctx.findRenderObject()!, alignment: 0.5);
      final snapped = _snapToRow(_scroll.offset);
      if (snapped != _scroll.offset) _scroll.jumpTo(snapped);
    });
  }

  /// [offset] moved to the nearest row / group-label edge (scroll padding
  /// included), so the list's top edge never cuts one in half.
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
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    _scrolled.dispose();
    _scroll.dispose();
    _holdTimer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  RichSelectPriceLines? _linesFor(int i) {
    if (i < 0 || i >= widget.items.length) return null;
    final it = widget.items[i];
    return richSelectPriceLines(it.label, it.price?._withProvider(it.group));
  }

  bool _showPrice(int i) {
    if (!_showBubble(_keys[i].currentContext?.findRenderObject(), _linesFor(i))) return false;
    setState(() => _priceRow = i);
    return true;
  }

  void _hidePrice() {
    if (_priceRow == null) return;
    setState(() => _priceRow = null);
    _hideBubble();
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdStart = null;
  }

  /// Raw pointer events of a row that has a price. A hold of 450 ms (moving
  /// less than 10 dp) shows the bubble and claims the pointer, so neither the
  /// list's scroll nor the row's tap gets that press; releasing hides it.
  void _onHoldPointer(int i, PointerEvent e) {
    if (e is PointerDownEvent) {
      if (_holdPointer != null && _holdPointer != e.pointer) {
        // A second finger: drop the hold.
        _cancelHold();
        _hidePrice();
        return;
      }
      if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryMouseButton) return;
      _hidePrice();
      if (_linesFor(i) == null) return;
      _holdPointer = e.pointer;
      _holdStart = e.position;
      _holdTimer?.cancel();
      _holdTimer = Timer(_holdDelay, () {
        _holdTimer = null;
        if (mounted && !_picking && _showPrice(i)) {
          _holdClaim?.claim(e.pointer);
          HoloHaptics.light();
        }
      });
    } else if (e.pointer != _holdPointer) {
      return;
    } else if (e is PointerMoveEvent) {
      if (_holdTimer != null && _holdStart != null && (e.position - _holdStart!).distance > _holdSlop) _cancelHold();
    } else if (e is PointerUpEvent || e is PointerCancelEvent) {
      _holdPointer = null;
      _cancelHold();
      _hidePrice();
    }
  }

  static final Set<LogicalKeyboardKey> _modifiers = {
    LogicalKeyboardKey.shift, LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight, //
    LogicalKeyboardKey.control, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.alt, LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.meta, LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.metaRight,
  };

  int _next(int from, int dir) {
    for (var i = from + dir; i >= 0 && i < widget.items.length; i += dir) {
      if (widget.items[i].enabled && _visible(i)) return i;
    }
    return from;
  }

  void _setActive(int i) {
    if (i < 0 || i >= widget.items.length) return;
    setState(() {
      _active = i;
      _keyboard = true;
    });
    final ctx = _keys[i].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    }
  }

  /// Taps on each needs-key row so far: a change nudges its Add key pill.
  final Map<int, int> _nudges = {};

  /// [byKey]: Enter / Space / a screen reader's activate, which on a
  /// needs-key row opens Add key; a tap there picks nothing and nudges the
  /// pill (light haptic; the pill skips the bounce under reduced motion).
  void _choose(int i, {bool byKey = false}) {
    if (_picking || i < 0 || i >= widget.items.length || !widget.items[i].enabled || !_visible(i)) return;
    if (widget.items[i].needsKey) {
      if (byKey && widget.onAddKey != null) {
        _addKey(i);
      } else {
        HoloHaptics.light();
        setState(() => _nudges[i] = (_nudges[i] ?? 0) + 1);
      }
      return;
    }
    _picking = true;
    _cancelHold();
    _hidePrice();
    HoloHaptics.selection();
    setState(() => _selected = i);
    if (widget.pickDelay == Duration.zero) {
      widget.onPick(i);
    } else {
      Timer(widget.pickDelay, () {
        if (mounted) widget.onPick(i);
      });
    }
  }

  void _addKey(int i) {
    final add = widget.onAddKey;
    if (_picking || add == null) return;
    _picking = true;
    _cancelHold();
    _hidePrice();
    add(i);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final n = widget.items.length;
    // Price bubble: "i", Shift+F10 or the menu key toggles it on the active
    // row; Esc hides it (a second Esc closes the menu); other keys hide it.
    if (_priceRow != null && k == LogicalKeyboardKey.escape) {
      _hidePrice();
      return KeyEventResult.handled;
    }
    final keys = HardwareKeyboard.instance;
    final wantPrice =
        (k == LogicalKeyboardKey.keyI && !keys.isMetaPressed && !keys.isControlPressed && !keys.isAltPressed) ||
        (k == LogicalKeyboardKey.f10 && keys.isShiftPressed) ||
        k == LogicalKeyboardKey.contextMenu;
    if (wantPrice && _linesFor(_active) != null) {
      if (e is KeyDownEvent) {
        if (_priceRow == _active) {
          _hidePrice();
        } else {
          _showPrice(_active);
        }
      }
      return KeyEventResult.handled;
    }
    if (_priceRow != null && !_modifiers.contains(k)) _hidePrice();
    if (k == LogicalKeyboardKey.arrowDown) {
      _setActive(_next(_active, 1));
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _setActive(_next(_active, -1));
    } else if (k == LogicalKeyboardKey.home) {
      _setActive(_next(-1, 1));
    } else if (k == LogicalKeyboardKey.end) {
      _setActive(_next(n, -1));
    } else if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.numpadEnter) {
      _choose(_active, byKey: true);
    } else if (k == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
    } else if (!_searchFocus.hasFocus && e.character != null && e.character!.trim().isNotEmpty && e.character!.length == 1) {
      // Typeahead: letters within 600 ms build a prefix.
      final now = DateTime.now();
      final ch = e.character!.toLowerCase();
      _typed = now.difference(_typedAt) > const Duration(milliseconds: 600) ? ch : _typed + ch;
      _typedAt = now;
      final start = _typed.length == 1 ? _active + 1 : math.max(0, _active);
      for (var j = 0; j < n; j++) {
        final i = (start + j) % n;
        final it = widget.items[i];
        if (it.enabled && _visible(i) && it.label.toLowerCase().startsWith(_typed)) {
          _setActive(i);
          break;
        }
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final g = h.glass;
    final type = h.textStyles;
    final n = widget.items.length;

    // With large text, a row whose name and price don't fit side by side
    // stacks the price under the name. Decided for the whole menu (the
    // widest name + price) so the prices line up; at normal text the price
    // stays on the right.
    double? stackAbove;
    if (MediaQuery.textScalerOf(context).scale(16) > 16) {
      for (final it in widget.items) {
        // A needs-key row shows its Add key pill instead.
        if (it.meta == null || (it.needsKey && widget.onAddKey != null)) continue;
        final w =
            _textWidth(context, it.label, RichMenuRow.titleStyle(type)) +
            HoloSpace.s3 +
            _textWidth(context, it.meta!, RichMenuRow.metaStyle(type));
        if (stackAbove == null || w > stackAbove) stackAbove = w;
      }
    }

    final rows = <Widget>[];
    String? group;
    for (var i = 0; i < n; i++) {
      final it = widget.items[i];
      if (!_visible(i)) continue;
      if (it.group != null && it.group != group) {
        rows.add(RichSelectGroupHeading(it.group!, first: rows.isEmpty));
      }
      group = it.group;
      rows.add(
        KeyedSubtree(
          key: _keys[i],
          child: RichMenuRow<T>(
            item: it,
            index: i,
            count: n,
            stackAbove: stackAbove,
            selected: i == _selected,
            // The held row (price bubble) is tinted like the active row.
            active: (_keyboard && i == _active) || i == _priceRow,
            onTap: () => _choose(i),
            onActivate: () => _choose(i, byKey: true),
            onAddKey: widget.onAddKey == null ? null : () => _addKey(i),
            nudge: _nudges[i] ?? 0,
            priceHint: switch (richSelectPriceText(it.label, it.price?._withProvider(it.group))) {
              '' => null,
              final s => s,
            },
            onHoldPointer: it.price == null ? null : (e) => _onHoldPointer(i, e),
          ),
        ),
      );
    }

    final list = Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: Semantics(
        label: widget.label,
        explicitChildNodes: true,
        child: NotificationListener<ScrollUpdateNotification>(
          // The bubble is placed once; a scrolling list takes it (and a pending hold) away.
          onNotification: (_) {
            _cancelHold();
            _hidePrice();
            return false;
          },
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(8, _listPadTop, 8, 8),
            physics: const ClampingScrollPhysics(),
            child: RawGestureDetector(
              gestures: {
                _HoldClaimRecognizer: GestureRecognizerFactoryWithHandlers<_HoldClaimRecognizer>(
                  () => _HoldClaimRecognizer(debugOwner: this),
                  (r) => _holdClaim = r,
                ),
              },
              child: Column(key: _column, crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
            ),
          ),
        ),
      ),
    );

    final hint = widget.searchHint;
    final empty = hint != null && rows.isEmpty;
    Widget card = DecoratedBox(
      key: _card,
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
          if (widget.title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text(widget.title!, style: type.barTitle.copyWith(fontSize: 16), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          if (hint != null)
            _SearchField(controller: _query, focusNode: _searchFocus, hint: hint, onSubmitted: () => _choose(_active, byKey: true)),
          if (empty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Text(_noMatches(hint), style: type.secondary.copyWith(color: h.textSubtle)),
            )
          else if (widget.title != null || hint != null)
            // `.vi-rs-menu.is-scrolled .vi-rs-head`: once rows scroll beneath
            // the title, a 1 dp `lineStrong` line right under it, over the
            // list, faded in over 160 ms ease-out.
            Flexible(
              child: Stack(
                children: [
                  list,
                  Positioned(
                    left: 0,
                    top: 0,
                    right: 0,
                    height: 1,
                    child: IgnorePointer(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _scrolled,
                        builder: (context, on, _) => AnimatedOpacity(
                          opacity: on ? 1 : 0,
                          duration: context.reduceMotion ? Duration.zero : HoloMotion.xs,
                          curve: HoloMotion.out,
                          child: ColoredBox(color: h.lineStrong),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Flexible(child: list),
        ],
      ),
    );
    // Searching: keep the card at its unfiltered height (within the room the
    // placement gives it, which shrinks when the keyboard opens), so the
    // card doesn't jump or flip sides while the results narrow down.
    final lockH = _cardHeight;
    if (hint != null && lockH != null) {
      final inner = card;
      card = LayoutBuilder(
        builder: (context, c) => ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.min(lockH, c.maxHeight)),
          child: inner,
        ),
      );
    }
    card = ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: g.solid
          ? card
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: g.blurStrong, sigmaY: g.blurStrong),
              child: card,
            ),
    );
    return _bubbleHost(
      Material(
        type: MaterialType.transparency,
        // CSS-style outer shadow only: a BoxShadow would also paint under the
        // translucent glass and show through as a dark band at the bottom.
        child: OutsetShadow(
          radius: 26,
          shadows: [HoloTheme.cssShadow(0, 24, 48, -16, h.palette.shadowInk.withValues(alpha: 0.40)), ...g.shadow],
          child: card,
        ),
      ),
    );
  }
}

/// "Search folders" → "No folders match"; anything else → "No matches".
String _noMatches(String hint) {
  final m = RegExp(r'^Search (.+)$').firstMatch(hint.trim());
  return m == null ? 'No matches' : 'No ${m.group(1)} match';
}

/// The menu's 44 dp filter field (the Home tags popover's search look).
class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.focusNode, required this.hint, required this.onSubmitted});

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;

  /// The keyboard's search key: picks the first match (or the active row).
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return Container(
      height: 44,
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 4), // edges line up with the rows' fill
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
              controller: controller,
              focusNode: focusNode,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => onSubmitted(),
              style: type.secondary.copyWith(color: h.text),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                hintText: hint,
                hintStyle: type.secondary.copyWith(color: h.textSubtle),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// The price bubble (shared by the menu rows and [HoldForPrice]).

/// One price bubble per host, drawn in the nearest [Overlay] above the host's
/// route. In 160 ms ease-out (fade + rise 4 dp), out 120 ms; reduced motion
/// fades only.
mixin _PriceBubbleHost<W extends StatefulWidget> on State<W>, TickerProvider {
  final OverlayPortalController _bubblePortal = OverlayPortalController(debugLabel: 'Price bubble');
  late final AnimationController _bubbleCtl;
  late final CurvedAnimation _bubbleAnim;
  Rect? _bubbleRect;
  RichSelectPriceLines? _bubbleLines;
  bool _bubbleOn = false;

  bool get bubbleShowing => _bubbleOn;

  @override
  void initState() {
    super.initState();
    _bubbleCtl =
        AnimationController(vsync: this, duration: const Duration(milliseconds: 160), reverseDuration: const Duration(milliseconds: 120))
          ..addStatusListener((s) {
            if (s == AnimationStatus.dismissed && !_bubbleOn && _bubblePortal.isShowing) _bubblePortal.hide();
          });
    _bubbleAnim = CurvedAnimation(parent: _bubbleCtl, curve: HoloMotion.out, reverseCurve: HoloMotion.out.flipped);
  }

  @override
  void dispose() {
    _bubbleAnim.dispose();
    _bubbleCtl.dispose();
    super.dispose();
  }

  /// Shows [lines] over [row] (a laid-out box). False when nothing to show.
  bool _showBubble(RenderObject? row, RichSelectPriceLines? lines) {
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    if (lines == null || row is! RenderBox || !row.attached || !row.hasSize || overlay is! RenderBox) return false;
    final rect = MatrixUtils.transformRect(row.getTransformTo(overlay), Offset.zero & row.size);
    setState(() {
      _bubbleOn = true;
      _bubbleRect = rect;
      _bubbleLines = lines;
    });
    _bubblePortal.show();
    _bubbleCtl.forward(from: 0); // a previous bubble goes at once
    return true;
  }

  void _hideBubble() {
    if (!_bubbleOn) return;
    setState(() => _bubbleOn = false);
    _bubbleCtl.reverse(); // reduced motion still fades
  }

  Widget _bubbleHost(Widget child) => OverlayPortal(
    controller: _bubblePortal,
    overlayChildBuilder: (context) {
      final rect = _bubbleRect;
      final lines = _bubbleLines;
      if (rect == null || lines == null) return const SizedBox.shrink();
      return IgnorePointer(
        child: ExcludeSemantics(
          // The row's semantics hint already says this.
          child: CustomSingleChildLayout(
            delegate: HoldBubbleLayout(
              row: rect,
              top: MediaQuery.paddingOf(context).top + 4,
              t: _bubbleAnim,
              rise: context.reduceMotion ? 0 : 4,
            ),
            child: FadeTransition(
              opacity: _bubbleAnim,
              child: RichPriceBubble(lines: lines),
            ),
          ),
        ),
      );
    },
    child: child,
  );
}

const Duration _kHoldDelay = Duration(milliseconds: 450);
const double _kHoldSlop = 10;

/// Wins the gesture arena after a 450 ms still hold (moving > 10 dp first
/// rejects it), so the child's tap — and a scroll — never sees that press.
/// Public for the prompt chips' hold preview.
class HoldRecognizer extends PrimaryPointerGestureRecognizer {
  HoldRecognizer({super.debugOwner}) : super(deadline: _kHoldDelay, preAcceptSlopTolerance: _kHoldSlop, postAcceptSlopTolerance: null);

  VoidCallback? onHold;
  VoidCallback? onRelease;
  bool _held = false;

  // Winning by default (no competitor, e.g. a row without its own tap) must
  // not stop the hold timer; acceptance only counts once the hold fires
  // (as LongPressGestureRecognizer does).
  @override
  void acceptGesture(int pointer) {}

  @override
  void didExceedDeadline() {
    resolve(GestureDisposition.accepted);
    super.acceptGesture(primaryPointer!);
    _held = true;
    onHold?.call();
  }

  @override
  void handlePrimaryPointer(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (_held) {
        _held = false;
        onRelease?.call();
      } else {
        resolve(GestureDisposition.rejected);
      }
    }
  }

  @override
  void rejectGesture(int pointer) {
    super.rejectGesture(pointer);
    if (_held) {
      _held = false;
      onRelease?.call();
    }
  }

  @override
  String get debugDescription => 'hold for price';
}

/// Joins every pointer's arena without ever winning it on its own; [claim]
/// wins it (the menu calls it when a row's hold shows the bubble), so the
/// scroll drag and the row's tap lose that press. Unclaimed, it changes
/// nothing: a drag still wins by moving, and a tap still wins on release
/// (the row's tap recognizer is deeper, so it is first in the arena sweep).
class _HoldClaimRecognizer extends OneSequenceGestureRecognizer {
  _HoldClaimRecognizer({super.debugOwner});

  void claim(int pointer) => resolvePointer(pointer, GestureDisposition.accepted);

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) stopTrackingPointer(event.pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'hold claim';
}

/// Builds a [HoldForPrice.builder] row; [held] is true while its bubble shows.
typedef HoldForPriceBuilder = Widget Function(BuildContext context, bool held);

/// The tint a held row gets in a [RichSelect] menu (`text` at 7 %), for
/// [HoldForPrice.builder] rows to match. Transparent when not [held].
Color holdForPriceTint(BuildContext context, bool held) => context.holo.text.withValues(alpha: held ? 0.07 : 0);

/// Hold-for-price for a model row that is NOT inside a [RichSelect] menu
/// (e.g. the Summarize tray's plain model list). Wrap the whole tappable row:
/// a 450 ms hold (moving > 10 dp cancels) shows the glass price bubble right
/// above it (below when there is no room); releasing hides it, and the hold
/// never reaches the row's own tap (this wins the gesture arena). A normal
/// tap still goes to the row. The price text is added as the row's semantics
/// hint, and "i" / Shift+F10 / the menu key toggle the bubble while the row
/// (or something inside it) has focus; Esc hides it. With a null [price], or
/// one without rates, [child] is returned unchanged.
///
/// [HoldForPrice.builder] also hands the row a `held` flag (true while the
/// bubble shows), so it can tint itself the way held menu rows do; see
/// [holdForPriceTint].
class HoldForPrice extends StatefulWidget {
  const HoldForPrice({super.key, required Widget this.child, required this.name, required this.price}) : builder = null;

  /// [builder] gets `held` = true while the bubble shows (hold or keys).
  const HoldForPrice.builder({super.key, required HoldForPriceBuilder this.builder, required this.name, required this.price})
    : child = null;

  final Widget? child;
  final HoldForPriceBuilder? builder;

  /// Bubble line 1 before the provider ("Claude Sonnet 5.5").
  final String name;
  final RichSelectPrice? price;

  @override
  State<HoldForPrice> createState() => _HoldForPriceState();
}

class _HoldForPriceState extends State<HoldForPrice> with SingleTickerProviderStateMixin, _PriceBubbleHost<HoldForPrice> {
  RichSelectPriceLines? get _lines => richSelectPriceLines(widget.name, widget.price);

  void _show() {
    if (_showBubble(context.findRenderObject(), _lines)) HoloHaptics.light();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (bubbleShowing && k == LogicalKeyboardKey.escape) {
      _hideBubble();
      return KeyEventResult.handled;
    }
    final keys = HardwareKeyboard.instance;
    final want =
        (k == LogicalKeyboardKey.keyI && !keys.isMetaPressed && !keys.isControlPressed && !keys.isAltPressed) ||
        (k == LogicalKeyboardKey.f10 && keys.isShiftPressed) ||
        k == LogicalKeyboardKey.contextMenu;
    if (want) {
      if (bubbleShowing) {
        _hideBubble();
      } else {
        _showBubble(context.findRenderObject(), _lines);
      }
      return KeyEventResult.handled;
    }
    if (bubbleShowing && !_RichMenuState._modifiers.contains(k)) _hideBubble();
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final lines = _lines;
    final row = widget.builder?.call(context, bubbleShowing) ?? widget.child!;
    if (lines == null) return row;
    return Semantics(
      hint: richSelectPriceText(widget.name, widget.price),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        // While held, the recognizer owns the pointer, so an ancestor list
        // cannot scroll the row away from its bubble.
        child: RawGestureDetector(
          gestures: {
            HoldRecognizer: GestureRecognizerFactoryWithHandlers<HoldRecognizer>(
              () => HoldRecognizer(debugOwner: this),
              (r) => r
                ..onHold = _show
                ..onRelease = _hideBubble,
            ),
          },
          child: _bubbleHost(row),
        ),
      ),
    );
  }
}

/// Puts the price bubble 8 dp above the held row, centred on it and kept
/// 12 dp inside the screen; below the row when there is no room above. While
/// it fades in it rises 4 dp into place (drops 4 dp when below).
class HoldBubbleLayout extends SingleChildLayoutDelegate {
  HoldBubbleLayout({required this.row, required this.top, required this.t, required this.rise}) : super(relayout: t);

  final Rect row;
  final double top;
  final Animation<double> t;
  final double rise;

  static const double _pad = 12;
  static const double _gap = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: math.max(0, constraints.maxWidth - _pad * 2), maxHeight: constraints.maxHeight);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final below = row.top - _gap - childSize.height < top;
    final double x = (row.center.dx - childSize.width / 2).clamp(_pad, math.max(_pad, size.width - _pad - childSize.width)).toDouble();
    final y = below ? row.bottom + _gap : row.top - _gap - childSize.height;
    final shift = rise * (1 - t.value) * (below ? -1 : 1);
    return Offset(x, y + shift);
  }

  @override
  bool shouldRelayout(HoldBubbleLayout old) => old.row != row || old.top != top || old.t != t || old.rise != rise;
}

/// The small glass bubble: bold "name · provider", the
/// rates joined by " · " (each part kept on one line), the estimate in accent.
/// Reduced transparency: solid surface, no blur. Public for the Help demo (D26).
class RichPriceBubble extends StatelessWidget {
  const RichPriceBubble({super.key, required this.lines});

  final RichSelectPriceLines lines;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final base = HoloType.tabular(type.caption.copyWith(fontWeight: FontWeight.w400, color: h.textMuted, height: 1.4));
    final sep = Text(' · ', style: base.copyWith(color: h.textSubtle));
    final rate = <Widget>[
      for (var i = 0; i < lines.rate.length; i++) ...[
        if (i > 0) sep,
        Text(lines.rate[i], style: base, softWrap: false, overflow: TextOverflow.ellipsis),
      ],
    ];
    Widget body = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            lines.head,
            style: HoloType.tabular(type.secondary.copyWith(fontWeight: FontWeight.w600, color: h.text, height: 1.4)),
          ),
          const SizedBox(height: 2),
          Wrap(children: rate),
          if (lines.estimate.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              lines.estimate,
              style: base.copyWith(color: h.accentText, fontWeight: FontWeight.w600),
            ),
          ],
          if (lines.note.isNotEmpty) ...[const SizedBox(height: 2), Text(lines.note, style: base.copyWith(color: h.textSubtle))],
        ],
      ),
    );
    return GlassBubble(child: body);
  }
}

/// The price bubble's glass shell (16 dp corners, top edge light, strong
/// blur, soft drop shadow) around [child]. Reduced transparency: solid
/// surface, no blur. Also the prompt chips' hold preview.
class GlassBubble extends StatelessWidget {
  const GlassBubble({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final g = h.glass;
    Widget body = DecoratedBox(
      decoration: BoxDecoration(
        color: g.solid ? h.surface : g.fillStrong,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: g.line),
      ),
      child: Stack(
        children: [
          child,
          if (!g.solid) Positioned(top: 0, left: 12, right: 12, height: 1, child: ColoredBox(color: g.edge)),
        ],
      ),
    );
    body = ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: g.solid
          ? body
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: g.blurStrong, sigmaY: g.blurStrong),
              child: body,
            ),
    );
    return OutsetShadow(
      radius: 16,
      shadows: [HoloTheme.cssShadow(0, 12, 28, -10, h.palette.shadowInk.withValues(alpha: 0.40))],
      child: body,
    );
  }
}

/// CSS `box-shadow` (outer): painted only outside the rounded rect, so a
/// translucent glass card is never darkened from below. Public for the Help demo.
class OutsetShadow extends StatelessWidget {
  const OutsetShadow({super.key, required this.radius, required this.shadows, required this.child});

  final double radius;
  final List<BoxShadow> shadows;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _OutsetShadowPainter(radius, shadows), child: child);
}

class _OutsetShadowPainter extends CustomPainter {
  _OutsetShadowPainter(this.radius, this.shadows);

  final double radius;
  final List<BoxShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    var reach = 0.0;
    for (final s in shadows) {
      reach = math.max(reach, s.blurRadius * 2 + s.spreadRadius.abs() + s.offset.distance);
    }
    canvas.save();
    canvas.clipPath(Path.combine(PathOperation.difference, Path()..addRect(rrect.outerRect.inflate(reach + 2)), Path()..addRRect(rrect)));
    for (final s in shadows) {
      // Not `s.toPaint()`: flutter_test's `debugDisableShadows` strips that
      // blur, which made the screen renders show a hard band. Devices always
      // blur, so paint the blur explicitly and renders match the phone.
      final paint = Paint()
        ..color = s.color
        ..maskFilter = s.blurSigma > 0 ? MaskFilter.blur(BlurStyle.normal, s.blurSigma) : null;
      canvas.drawRRect(rrect.shift(s.offset).inflate(s.spreadRadius), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OutsetShadowPainter old) => old.radius != radius || !listEquals(old.shadows, shadows);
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

/// Group headings in menu order (short provider names, shown upper-case):
/// text menus show OpenAI · Anthropic ·
/// Gemini · OpenRouter · Bedrock · Custom models, speech menus OpenAI · Gemini · Meta · Deepgram
/// (one order serves both).
const List<String> kModelGroups = ['OpenAI', 'Anthropic', 'Gemini', 'OpenRouter', 'Bedrock', 'Meta', 'Deepgram', 'Custom models'];

/// Group order of the speech-to-text menu: Gemini first (the default since
/// 1.1.2; OpenAI's transcription models end in Feb 2027).
const List<String> kSpeechModelGroups = ['Gemini', 'OpenAI', 'Meta', 'Deepgram', 'Custom models'];

/// A model's line under its name in a menu: its strength ("Fastest · great
/// for tags"), led by "Needs a key" when its provider has no saved key (the
/// row is then greyed and can't be picked: [RichSelectItem.needsKey]) and by
/// the model's notice ("Ends Feb 2027").
String modelSubLine(AIModel m, {bool needsKey = false}) =>
    [if (needsKey) 'Needs a key', ?m.notice, m.strengthLabel].join(' · ');

/// Screen readers' name for the Add key button of [m]'s greyed row: "Add an
/// Anthropic key for Claude Opus 5.5" (an OpenAI-compatible model: its
/// address's host).
String addKeySemanticLabel(AIModel m) {
  final provider = m.apiProvider.perModelKey ? CustomModelStore.serviceLabel(m) : m.apiProvider.longLabel;
  return 'Add ${RegExp('^[AEIOU]').hasMatch(provider) ? 'an' : 'a'} $provider key for ${m.displayName}';
}

/// The providers with no saved key, for [modelSelectItems]' `needsKey`
/// (empty while settings load, so nothing flashes "Needs a key").
/// OpenAI-compatible models have a key each: see [modelNeedsKey].
Set<ApiProvider> keylessProviders(WidgetRef ref) => {
  for (final p in ApiProvider.keyed)
    if (!ref.watch(hasKeyProvider(p))) p,
};

/// Whether [m] still needs a key: its provider is in [keyless], or, for an
/// OpenAI-compatible custom model, no key is saved for its address (e.g.
/// after a restore, which never brings keys back).
bool modelNeedsKey(AIModel m, Set<ApiProvider> keyless) =>
    m.apiProvider.perModelKey ? CustomModelKeys.keyForModel(m.id) == null : keyless.contains(m.apiProvider);

/// Menu items for [models]: grouped by provider in [groups] order (default [kModelGroups]; custom =
/// not a built-in id), each with its creature, strength line and
/// cost per hour. Order inside a group is kept. Every model with a known rate
/// gets a hold-for-price ([modelPrice]); [estimate] adds the caller's sentence
/// (from D3's ApiPricing estimators, via [aboutCostSentence]). [needsKey]
/// marks models whose provider has no key ([modelSubLine]; greyed, not
/// pickable: [RichSelectItem.needsKey]); custom models count through their
/// provider's key (Bedrock, OpenRouter) or, OpenAI-compatible, their own.
List<RichSelectItem<AIModel>> modelSelectItems(
  List<AIModel> models, {
  String? Function(AIModel model)? estimate,
  bool Function(AIModel model)? needsKey,
  List<String> groups = kModelGroups,
}) {
  final builtIn = {for (final m in AppConstants.availableModels) m.id, for (final m in AppConstants.transcriptionModels) m.id};
  String groupOf(AIModel m) => builtIn.contains(m.id) ? (ApiProvider.fromId(m.provider)?.label ?? m.providerLabel) : 'Custom models';
  int rank(String g) {
    final i = groups.indexOf(g);
    return i < 0 ? groups.length : i;
  }

  final indexed = [for (var i = 0; i < models.length; i++) (i, models[i])];
  indexed.sort((a, b) {
    final r = rank(groupOf(a.$2)).compareTo(rank(groupOf(b.$2)));
    return r != 0 ? r : a.$1.compareTo(b.$1);
  });
  return [
    for (final (_, m) in indexed)
      RichSelectItem<AIModel>(
        value: m,
        label: m.displayName,
        sub: modelSubLine(m, needsKey: needsKey?.call(m) ?? false),
        needsKey: needsKey?.call(m) ?? false,
        addKeyLabel: (needsKey?.call(m) ?? false) ? addKeySemanticLabel(m) : null,
        meta: switch (ApiPricing.formatCostPerHour(m.id)) {
          '' => null,
          final s => s,
        },
        group: groupOf(m),
        price: modelPrice(m, estimate: estimate?.call(m)),
        leading: (context, slot) => Creature.model(
          m,
          size: slot == RichSelectSlot.menu ? 36 : 32,
          motion: switch (slot) {
            RichSelectSlot.menu => CreatureMotion.idle,
            RichSelectSlot.picked => CreatureMotion.hop,
            RichSelectSlot.field => CreatureMotion.still,
          },
        ),
      ),
  ];
}

/// [m]'s rates from [ApiPricing] (per audio minute for speech-to-text, per 1M
/// tokens otherwise, custom models included), with its short provider name
/// ("OpenAI", "Gemini", "OpenRouter", "Bedrock", "Meta" — as the design's
/// bubble line 1); null when the id has no known rate. Speech-to-text without
/// an [estimate] gets the hour figure: "About $0.36 for an hour of audio".
/// Built-in OpenRouter models add "Price set by OpenRouter", custom models
/// "Price you entered".
RichSelectPrice? modelPrice(AIModel m, {String? estimate}) {
  final provider = ApiProvider.fromId(m.provider)?.label ?? m.providerLabel;
  // A custom model's rates are the ones the user typed in the tray.
  final note = CustomModelStore.providerOf(m.id) != null
      ? 'Price you entered'
      : m.provider == ApiProvider.openrouter.id
          ? 'Price set by OpenRouter'
          : null;
  final perMinute = ApiPricing.transcriptionPricing[m.id];
  if (perMinute != null) {
    return RichSelectPrice.perMinute(
      perMinute,
      provider: provider,
      estimate: estimate ?? aboutCostSentence(perMinute * 60, 'for an hour of audio'),
      note: note,
    );
  }
  final rates = ApiPricing.chatRates(m.id);
  if (rates == null) return null;
  return RichSelectPrice.tokens(input: rates.$1, output: rates.$2, provider: provider, estimate: estimate, note: note);
}

/// The model in [models] with [value]'s id, or null (shown blank) when it is
/// missing — e.g. a custom model that was deleted.
AIModel? matchModel(List<AIModel> models, AIModel? value) {
  if (value == null) return null;
  for (final m in models) {
    if (m.id == value.id) return m;
  }
  return null;
}

/// A [RichSelect] of models. Reads [allModelsProvider] (built-in + custom)
/// unless [models] is given (e.g. `AppConstants.transcriptionModels`).
/// Compares by id; a [value] that is not in the list shows [placeholder].
/// Models whose provider has no saved key say "Needs a key", are greyed and
/// can't be picked; their Add key opens that provider's key tray.
class ModelSelect extends ConsumerWidget {
  const ModelSelect({
    super.key,
    required this.value,
    required this.onChanged,
    this.models,
    this.title,
    this.semanticLabel,
    this.placeholder = 'Choose a model',
    this.priceEstimate,
    this.groups = kModelGroups,
  });

  final AIModel? value;
  final ValueChanged<AIModel>? onChanged;
  final List<AIModel>? models;
  final String? title;
  final String? semanticLabel;
  final String placeholder;

  /// Optional estimate sentence per model for the hold-for-price bubble,
  /// e.g. `(m) => aboutCostSentence(ApiPricing.estimateSummaryCost(...).costUsd, 'for this recording')`.
  final String? Function(AIModel model)? priceEstimate;

  /// Group order of the menu ([kSpeechModelGroups] for speech to text).
  final List<String> groups;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<AIModel> list = models ?? ref.watch(allModelsProvider);
    final keyless = keylessProviders(ref);
    return RichSelect<AIModel>(
      items: modelSelectItems(list,
          estimate: priceEstimate, needsKey: (m) => modelNeedsKey(m, keyless), groups: groups),
      value: matchModel(list, value),
      onChanged: onChanged,
      title: title,
      semanticLabel: semanticLabel ?? title,
      placeholder: placeholder,
      onAddKey: (m) => openAddKey(context, m, origin: context),
    );
  }
}
