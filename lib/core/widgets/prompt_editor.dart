import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../features/transcription/services/placeholder_examples.dart';
import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import 'content_column.dart';
import 'holo_icon.dart';
import 'rich_select.dart' show GlassBubble, HoldBubbleLayout, HoldRecognizer;

/// `{x}` (what the editor shows) ⇄ `{{x}}` (what v1 stores and the AI
/// services fill in). Only the given placeholder names are converted, so any
/// other braces the user typed survive unchanged.
abstract final class PromptPlaceholders {
  /// Summary prompt placeholders.
  static const summary = ['transcript', 'speakers'];

  /// Tag prompt placeholders. TagService fills both `{{allowed_tags}}` (the
  /// design's token, offered as a chip) and the v1 `{{tags}}` (still shown
  /// tinted as `{tags}` in stored prompts, but no chip: see [legacy]).
  static const tagging = ['transcript', 'allowed_tags', 'tags'];

  /// The Local summary prompt (rough_notes.dart fills it for each part).
  static const roughNotes = ['max_points'];

  /// Names still converted and tinted, but not offered as insert chips.
  static const legacy = {'tags'};

  /// Stored → shown: `{{transcript}}` → `{transcript}`.
  static String toDisplay(String stored, List<String> names) {
    if (names.isEmpty) return stored;
    return stored.replaceAllMapped(_doubled(names), (m) => '{${m[1]}}');
  }

  /// Shown → stored: `{transcript}` → `{{transcript}}`. A `{{transcript}}` the
  /// user typed in full is kept as is.
  static String toStored(String display, List<String> names) {
    if (names.isEmpty) return display;
    return display.replaceAllMapped(_single(names), (m) => '{{${m[1]}}}');
  }

  static RegExp _doubled(List<String> names) => RegExp(r'\{\{(' + names.map(RegExp.escape).join('|') + r')\}\}');
  static RegExp _single(List<String> names) =>
      RegExp(r'(?<!\{)\{(' + names.map(RegExp.escape).join('|') + r')\}(?!\})');
}

/// Asks before resetting; return true to reset. Show [PromptDiffView] in it.
typedef PromptResetConfirm = Future<bool> Function(BuildContext context, String currentStored, String defaultStored);

/// The calm prompt editor.
///
/// 15.5/1.55 text on a surface card, 3 lines tall, grows to 8 then scrolls
/// with soft edge fades; `{placeholders}` are tinted in place. Chips under the
/// field insert a placeholder at the caret. Footer: character count, swapped
/// for "Saved ✓" 600 ms after typing stops; Reset (when [defaultValue] is
/// given and differs) and Expand (a full-screen editor on the same text).
///
/// Values in and out are the STORED form (`{{transcript}}`); the field shows
/// `{transcript}` (see [PromptPlaceholders]).
///
/// [onSaved] runs 600 ms after the last keystroke, right away after a reset,
/// and once more on dispose if a save was still pending. Changing [value] from
/// outside (an Undo after reset, a settings import) replaces the text.
///
/// Reset: [confirmReset] decides (S4 wires the morphing tray + [PromptDiffView]);
/// without it a plain dialog with the diff asks. After a reset [onReset] gets
/// the text that was there before, for the "Prompt reset · Undo" toast.
class PromptEditor extends StatefulWidget {
  const PromptEditor({
    super.key,
    required this.value,
    required this.onSaved,
    this.placeholders = PromptPlaceholders.summary,
    this.defaultValue,
    this.confirmReset,
    this.onReset,
    this.title = 'Prompt',
    this.showTitle = false,
    this.hintText,
    this.autofocus = false,
  });

  final String value;
  final ValueChanged<String> onSaved;
  final List<String> placeholders;
  final String? defaultValue;
  final PromptResetConfirm? confirmReset;
  final ValueChanged<String>? onReset;

  /// Used for the full-screen editor heading and semantics ("Summary prompt").
  final String title;

  /// Also draw [title] above the box as the design's field label (`.field
  /// label`: 14/500 `text`, 6 dp gap), e.g. the summarize tray's
  /// "Instructions". Off where the page draws its own label (Settings).
  final bool showTitle;
  final String? hintText;
  final bool autofocus;

  /// The Expand screen's "Done" button.
  static const Key doneKey = ValueKey('prompt-editor-done');

  @override
  State<PromptEditor> createState() => _PromptEditorState();
}

class _PromptEditorState extends State<PromptEditor> {
  late final _PromptController _ctrl = _PromptController(
    text: PromptPlaceholders.toDisplay(widget.value, widget.placeholders),
  );
  final FocusNode _focus = FocusNode(debugLabel: 'PromptEditor');
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<bool> _saved = ValueNotifier(false);

  late String _lastStored;
  Timer? _saveTimer;
  Timer? _hideTimer;

  String get _stored => PromptPlaceholders.toStored(_ctrl.text, widget.placeholders);

  @override
  void initState() {
    super.initState();
    _lastStored = widget.value;
    _ctrl.addListener(_onText);
    _focus.addListener(() => setState(() {}));
  }

  @override
  void didUpdateWidget(PromptEditor old) {
    super.didUpdateWidget(old);
    if (widget.value != _lastStored && widget.value != _stored) {
      _saveTimer?.cancel();
      _lastStored = widget.value;
      final display = PromptPlaceholders.toDisplay(widget.value, widget.placeholders);
      _ctrl.value = TextEditingValue(text: display, selection: TextSelection.collapsed(offset: display.length));
    }
  }

  @override
  void dispose() {
    if (_saveTimer?.isActive ?? false) {
      _saveTimer!.cancel();
      final s = _stored;
      if (s != _lastStored) widget.onSaved(s);
    }
    _hideTimer?.cancel();
    _ctrl.dispose();
    _focus.dispose();
    _scroll.dispose();
    _saved.dispose();
    super.dispose();
  }

  void _onText() {
    final s = _stored;
    if (s == _lastStored) return;
    setState(() {}); // count + Reset state
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), _save);
  }

  void _save() {
    final s = _stored;
    if (s == _lastStored) return;
    _lastStored = s;
    widget.onSaved(s);
    _showSaved();
  }

  void _showSaved() {
    _saved.value = true;
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 1800), () => _saved.value = false);
  }

  void _insert(String name) {
    final tok = '{$name}';
    final v = _ctrl.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    final text = v.text.replaceRange(sel.start, sel.end, tok);
    _ctrl.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: sel.start + tok.length));
    HoloHaptics.light();
  }

  Future<void> _reset() async {
    final def = widget.defaultValue;
    if (def == null) return;
    final before = _stored;
    if (before == def) return;
    final ok = await (widget.confirmReset ?? _defaultConfirm)(context, before, def);
    if (!ok || !mounted) return;
    _saveTimer?.cancel();
    final display = PromptPlaceholders.toDisplay(def, widget.placeholders);
    _lastStored = def;
    _ctrl.value = TextEditingValue(text: display, selection: TextSelection.collapsed(offset: display.length));
    widget.onSaved(def);
    HoloHaptics.success();
    widget.onReset?.call(before);
  }

  Future<bool> _defaultConfirm(BuildContext context, String before, String def) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset to default?'),
        content: SingleChildScrollView(child: PromptDiffView(before: before, after: def)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Reset')),
        ],
      ),
    );
    return ok ?? false;
  }

  void _expand() {
    // A Material route, so the page underneath is covered during the
    // hand-off; the theme gives it HoloPageTransitionsBuilder (same timing).
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => _FullEditor(
        controller: _ctrl,
        title: widget.title,
        hintText: widget.hintText,
        placeholders: widget.placeholders,
        saved: _saved,
        onInsert: _insert,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final focused = _focus.hasFocus;
    final canReset = widget.defaultValue != null && _stored != widget.defaultValue;
    final field = AnimatedContainer(
      duration: HoloMotion.xs,
      curve: HoloMotion.out,
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: focused ? h.accentText : h.line, width: focused ? 1.5 : 1),
        boxShadow: focused ? [BoxShadow(color: h.accent.withValues(alpha: 0.16), spreadRadius: 4)] : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: _EdgeFades(
          scroll: _scroll,
          child: _PromptField(
            controller: _ctrl,
            focusNode: _focus,
            scroll: _scroll,
            hintText: widget.hintText,
            semanticLabel: widget.title,
            autofocus: widget.autofocus,
            minLines: 3,
            maxLines: 8,
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showTitle) ...[
          // The field already carries the title as its semantics label.
          ExcludeSemantics(
            child: Text(widget.title, style: h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w500)),
          ),
          const SizedBox(height: 6),
        ],
        field,
        if (widget.placeholders.isNotEmpty) ...[
          const SizedBox(height: HoloSpace.s2),
          _Chips(names: widget.placeholders, onInsert: _insert),
        ],
        const SizedBox(height: HoloSpace.s2),
        Row(
          children: [
            Expanded(child: _Stat(count: _ctrl.text.length, saved: _saved)),
            if (widget.defaultValue != null)
              _FootButton(icon: HoloIcons.history, label: 'Reset', semanticLabel: 'Reset to default', onTap: canReset ? _reset : null),
            _FootButton(icon: HoloIcons.expand, label: 'Expand', semanticLabel: 'Expand ${widget.title} editor', onTap: _expand),
          ],
        ),
      ],
    );
  }
}

/// Tints `{tokens}` (accent text on an accent tint) inside the text.
class _PromptController extends TextEditingController {
  _PromptController({super.text});

  static final _token = RegExp(r'\{[A-Za-z0-9_.-]+\}');

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    if (withComposing && value.isComposingRangeValid) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }
    final h = context.holo;
    final tok = style?.copyWith(color: h.accentText, backgroundColor: h.accent.withValues(alpha: 0.16));
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _token.allMatches(text)) {
      if (m.start > last) spans.add(TextSpan(text: text.substring(last, m.start)));
      spans.add(TextSpan(text: m[0], style: tok));
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    return TextSpan(style: style, children: spans);
  }
}

class _PromptField extends StatelessWidget {
  const _PromptField({
    required this.controller,
    required this.focusNode,
    required this.scroll,
    required this.hintText,
    required this.semanticLabel,
    required this.autofocus,
    this.minLines,
    this.maxLines,
    this.expands = false,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final ScrollController scroll;
  final String? hintText;
  final String semanticLabel;
  final bool autofocus;
  final int? minLines;
  final int? maxLines;
  final bool expands;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final style = h.textStyles.promptEditor;
    return Semantics(
      label: semanticLabel,
      textField: true,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        scrollController: scroll,
        autofocus: autofocus,
        minLines: expands ? null : minLines,
        maxLines: expands ? null : maxLines,
        expands: expands,
        keyboardType: TextInputType.multiline,
        textCapitalization: TextCapitalization.sentences,
        textAlignVertical: TextAlignVertical.top,
        style: style,
        cursorColor: h.text,
        decoration: InputDecoration(
          isCollapsed: true,
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          hintText: hintText,
          hintStyle: style.copyWith(color: h.textSubtle),
        ),
      ),
    );
  }
}

/// 28 dp fades at the top/bottom edge while there is more text that way.
class _EdgeFades extends StatelessWidget {
  const _EdgeFades({required this.scroll, required this.child});

  final ScrollController scroll;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        (context as Element).markNeedsBuild();
        return false;
      },
      child: ListenableBuilder(
        listenable: scroll,
        child: child,
        builder: (context, child) {
          var top = false, bottom = false;
          if (scroll.hasClients && scroll.positions.length == 1 && scroll.position.hasContentDimensions) {
            final p = scroll.position;
            top = p.pixels > 2;
            bottom = p.pixels < p.maxScrollExtent - 2;
          }
          // Always the same tree (a ShaderMask), so the TextField keeps its state.
          return LayoutBuilder(builder: (context, c) {
            final f = (28 / math.max(c.maxHeight, 56)).clamp(0.0, 0.5);
            return ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  top ? const Color(0x00000000) : const Color(0xFF000000),
                  const Color(0xFF000000),
                  const Color(0xFF000000),
                  bottom ? const Color(0x00000000) : const Color(0xFF000000),
                ],
                stops: [0, f, 1 - f, 1],
              ).createShader(rect),
              child: child,
            );
          });
        },
      ),
    );
  }
}

class _Chips extends StatelessWidget {
  const _Chips({required this.names, required this.onInsert});

  final List<String> names;
  final ValueChanged<String> onInsert;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final names = [for (final n in this.names) if (!PromptPlaceholders.legacy.contains(n)) n];
    // Only the tagging prompt has {allowed_tags}; its {transcript} is plain text.
    final tagging = this.names.contains('allowed_tags');
    // Inside the field's tap region: tapping a chip keeps the caret and keyboard.
    return TextFieldTapRegion(
      child: Semantics(
        container: true,
        label: 'Insert a placeholder',
        // `.vi-chip`: a 36 pill inside a 44 tap target (4 dp transparent
        // edge, so neighbours sit 8 apart). The row's outer edges drop it
        // (`margin-inline: -4px`): pills line up with the field.
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final n in names)
                Semantics(
                  button: true,
                  label: 'Insert $n',
                  hint: PlaceholderExamples.of(n, tagging: tagging)?.description,
                  onTap: () => onInsert(n),
                  child: ExcludeSemantics(
                    child: _HoldExample(
                      example: PlaceholderExamples.of(n, tagging: tagging),
                      child: PressScale(
                        scale: 0.95,
                        child: GestureDetector(
                          key: ValueKey('prompt-chip-$n'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onInsert(n),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(n == names.first ? 0 : 4, 4, n == names.last ? 0 : 4, 4),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 36),
                              padding: const EdgeInsets.fromLTRB(10, 0, 12, 0),
                              decoration: BoxDecoration(
                                color: h.raised,
                                borderRadius: BorderRadius.circular(HoloRadius.pill),
                                border: Border.all(color: h.line),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  HoloIcon(HoloIcons.plus, size: 16, color: h.accentText),
                                  const SizedBox(width: 6),
                                  Text('{$n}', style: type.caption.copyWith(color: h.accentText, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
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

/// Press and hold a chip (450 ms; moving > 10 dp first cancels, so the row
/// still scrolls) for a glass bubble showing what the placeholder becomes:
/// `{name}`, one plain line, and the example in monospace (each line ≤ 2
/// rows, at most 4 lines then "…"). Light haptic on show; release hides it.
/// The hold wins the gesture arena, so it never inserts; a tap still does.
class _HoldExample extends StatefulWidget {
  const _HoldExample({required this.example, required this.child});

  final PlaceholderExample? example;
  final Widget child;

  @override
  State<_HoldExample> createState() => _HoldExampleState();
}

class _HoldExampleState extends State<_HoldExample> with SingleTickerProviderStateMixin {
  final OverlayPortalController _portal = OverlayPortalController(debugLabel: 'Placeholder example');
  late final AnimationController _ctl;
  late final CurvedAnimation _anim;
  Rect? _rect;
  bool _on = false;

  @override
  void initState() {
    super.initState();
    // Same timing as the price bubble: in 160 ms (fade + rise 4), out 120.
    _ctl = AnimationController(vsync: this, duration: const Duration(milliseconds: 160), reverseDuration: const Duration(milliseconds: 120))
      ..addStatusListener((s) {
        if (s == AnimationStatus.dismissed && !_on && _portal.isShowing) _portal.hide();
      });
    _anim = CurvedAnimation(parent: _ctl, curve: HoloMotion.out, reverseCurve: HoloMotion.out.flipped);
  }

  @override
  void dispose() {
    _anim.dispose();
    _ctl.dispose();
    super.dispose();
  }

  void _show() {
    final chip = context.findRenderObject();
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    if (chip is! RenderBox || !chip.hasSize || overlay is! RenderBox) return;
    setState(() {
      _on = true;
      _rect = MatrixUtils.transformRect(chip.getTransformTo(overlay), Offset.zero & chip.size);
    });
    _portal.show();
    _ctl.forward(from: 0);
    HoloHaptics.light();
  }

  void _hide() {
    if (!_on) return;
    setState(() => _on = false);
    _ctl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final ex = widget.example;
    if (ex == null) return widget.child;
    return RawGestureDetector(
      gestures: {
        HoldRecognizer: GestureRecognizerFactoryWithHandlers<HoldRecognizer>(
          () => HoldRecognizer(debugOwner: this),
          (r) => r
            ..onHold = _show
            ..onRelease = _hide,
        ),
      },
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (context) {
          final rect = _rect;
          if (rect == null) return const SizedBox.shrink();
          final mq = MediaQuery.of(context);
          final top = mq.padding.top + 4;
          return IgnorePointer(
            child: ExcludeSemantics(
              // The chip's semantics hint carries the description.
              child: LayoutBuilder(builder: (context, c) {
                // Never taller than the roomier side (above the chip, or
                // below it down to the keyboard), so big text still fits.
                final above = rect.top - 8 - top;
                final below = c.maxHeight - math.max(mq.padding.bottom, mq.viewInsets.bottom) - 4 - rect.bottom - 8;
                return CustomSingleChildLayout(
                  delegate: HoldBubbleLayout(row: rect, top: top, t: _anim, rise: context.reduceMotion ? 0 : 4),
                  child: FadeTransition(
                    opacity: _anim,
                    child: PlaceholderExampleBubble(example: ex, maxHeight: math.max(120, math.max(above, below))),
                  ),
                );
              }),
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// The hold bubble's content (public for tests): bold `{name}`, the plain
/// description, then the example in monospace on a faint inset, cut off at
/// [maxHeight] (large text).
class PlaceholderExampleBubble extends StatelessWidget {
  const PlaceholderExampleBubble({super.key, required this.example, this.maxHeight = double.infinity});

  final PlaceholderExample example;
  final double maxHeight;

  static const int maxLines = 4;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final mono = type.caption.copyWith(fontFamily: 'monospace', fontWeight: FontWeight.w400, color: h.text, height: 1.4);
    final lines = example.example.split('\n');
    final shown = lines.length > maxLines ? lines.sublist(0, maxLines) : lines;
    return Material(
      type: MaterialType.transparency,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 360, maxHeight: maxHeight),
        child: GlassBubble(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('{${example.name}}', style: type.secondary.copyWith(fontWeight: FontWeight.w600, color: h.accentText, height: 1.4)),
                const SizedBox(height: 2),
                Text(example.description, style: type.caption.copyWith(fontWeight: FontWeight.w400, color: h.textMuted, height: 1.4)),
                const SizedBox(height: 8),
                Flexible(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: h.text.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(10)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      // Clips instead of overflowing when the bubble is
                      // capped; nothing scrolls, the finger is down.
                      child: SingleChildScrollView(
                        physics: const NeverScrollableScrollPhysics(),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final l in shown) Text(l, maxLines: 2, overflow: TextOverflow.ellipsis, style: mono),
                            if (lines.length > maxLines) Text('…', style: mono.copyWith(color: h.textSubtle)),
                          ],
                        ),
                      ),
                    ),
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

/// "1,234 characters", swapped for "Saved ✓" (plain fade) after a save.
class _Stat extends StatelessWidget {
  const _Stat({required this.count, required this.saved});

  final int count;
  final ValueListenable<bool> saved;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final dur = context.reduceMotion ? Duration.zero : HoloMotion.s;
    final text = '${NumberFormat.decimalPattern().format(count)} character${count == 1 ? '' : 's'}';
    return ValueListenableBuilder<bool>(
      valueListenable: saved,
      builder: (context, on, _) => Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          AnimatedOpacity(
            opacity: on ? 0 : 1,
            duration: dur,
            curve: HoloMotion.out,
            child: Text(text, maxLines: 1, style: HoloType.tabular(type.caption.copyWith(fontWeight: FontWeight.w400))),
          ),
          Semantics(
            liveRegion: true,
            child: AnimatedOpacity(
              opacity: on ? 1 : 0,
              duration: dur,
              curve: HoloMotion.out,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(on ? 'Saved' : '', style: type.caption.copyWith(color: h.success, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 4),
                  HoloIcon(HoloIcons.check, size: 14, color: h.success),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FootButton extends StatelessWidget {
  const _FootButton({required this.icon, required this.label, required this.semanticLabel, required this.onTap});

  final HoloIcons icon;
  final String label;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final color = onTap == null ? h.textSubtle : h.accentText;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: semanticLabel,
      onTap: onTap,
      child: ExcludeSemantics(
        child: PressScale(
          enabled: onTap != null,
          scale: 0.96,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HoloIcon(icon, size: 16, color: color),
                  const SizedBox(width: 6),
                  Text(label, style: h.textStyles.secondary.copyWith(color: color, fontWeight: FontWeight.w500)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Expand screen: same controller, chips on top, the field fills the page.
class _FullEditor extends StatefulWidget {
  const _FullEditor({
    required this.controller,
    required this.title,
    required this.hintText,
    required this.placeholders,
    required this.saved,
    required this.onInsert,
  });

  final TextEditingController controller;
  final String title;
  final String? hintText;
  final List<String> placeholders;
  final ValueListenable<bool> saved;
  final ValueChanged<String> onInsert;

  @override
  State<_FullEditor> createState() => _FullEditorState();
}

class _FullEditorState extends State<_FullEditor> {
  final ScrollController _scroll = ScrollController();
  final FocusNode _focus = FocusNode(debugLabel: 'PromptEditor full');

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_rebuild);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      final n = widget.controller.text.length;
      widget.controller.selection = TextSelection.collapsed(offset: n);
    });
  }

  void _rebuild() => setState(() {});

  @override
  void dispose() {
    widget.controller.removeListener(_rebuild);
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Scaffold(
      backgroundColor: h.background,
      // Wide screens: the editor sits in the content column.
      body: HoloContentColumn(
        child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s4, 4, HoloSpace.s4, HoloSpace.s3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 48,
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: h.textStyles.barTitle),
                      ),
                    ),
                    const SizedBox(width: HoloSpace.s2),
                    PressScale(
                      scale: 0.96,
                      child: Semantics(
                        button: true,
                        label: 'Done',
                        onTap: () => Navigator.of(context).maybePop(),
                        child: GestureDetector(
                          onTap: () => Navigator.of(context).maybePop(),
                          child: Container(
                            key: PromptEditor.doneKey,
                            constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              gradient: h.accentGradient,
                              borderRadius: BorderRadius.circular(HoloRadius.pill),
                            ),
                            child: ExcludeSemantics(
                              child: Text('Done', style: h.textStyles.button.copyWith(color: h.onGradient)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.placeholders.isNotEmpty) ...[
                const SizedBox(height: HoloSpace.s2),
                _Chips(names: widget.placeholders, onInsert: widget.onInsert),
              ],
              const SizedBox(height: HoloSpace.s2),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: h.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: h.accentText, width: 1.5),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: _EdgeFades(
                      scroll: _scroll,
                      child: _PromptField(
                        controller: widget.controller,
                        focusNode: _focus,
                        scroll: _scroll,
                        hintText: widget.hintText,
                        semanticLabel: widget.title,
                        autofocus: false,
                        expands: true,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: HoloSpace.s2),
              // `.vi-pe-foot`: 44 tall.
              SizedBox(
                height: HoloSpace.touchTargetMin,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: _Stat(count: widget.controller.text.length, saved: widget.saved),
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

// ---------------------------------------------------------------------------
// Reset preview: a line diff.

enum PromptDiffKind { same, removed, added, skipped }

class PromptDiffLine {
  const PromptDiffLine(this.kind, this.text);
  final PromptDiffKind kind;

  /// The line; for [PromptDiffKind.skipped] "… 5 unchanged lines".
  final String text;

  @override
  bool operator ==(Object other) => other is PromptDiffLine && other.kind == kind && other.text == text;
  @override
  int get hashCode => Object.hash(kind, text);
  @override
  String toString() => '${kind.name}: $text';
}

/// Line diff (LCS) from [before] to [after], as the reset tray
/// shows it: unchanged runs longer than 4 lines collapse to 2 lines of
/// context each side plus "… n unchanged lines".
List<PromptDiffLine> promptLineDiff(String before, String after) {
  final a = before.split('\n'), b = after.split('\n');
  final n = a.length, m = b.length;
  final out = <PromptDiffLine>[];
  if (n * m > 250000) {
    return [
      for (final l in a) PromptDiffLine(PromptDiffKind.removed, l),
      for (final l in b) PromptDiffLine(PromptDiffKind.added, l),
    ];
  }
  final l = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      l[i][j] = a[i] == b[j] ? l[i + 1][j + 1] + 1 : math.max(l[i + 1][j], l[i][j + 1]);
    }
  }
  final raw = <PromptDiffLine>[];
  var i = 0, j = 0;
  while (i < n || j < m) {
    if (i < n && j < m && a[i] == b[j]) {
      raw.add(PromptDiffLine(PromptDiffKind.same, a[i]));
      i++;
      j++;
    } else if (j < m && (i >= n || l[i][j + 1] >= l[i + 1][j])) {
      raw.add(PromptDiffLine(PromptDiffKind.added, b[j]));
      j++;
    } else {
      raw.add(PromptDiffLine(PromptDiffKind.removed, a[i]));
      i++;
    }
  }
  for (var k = 0; k < raw.length;) {
    if (raw[k].kind != PromptDiffKind.same) {
      out.add(raw[k]);
      k++;
      continue;
    }
    var e = k;
    while (e < raw.length && raw[e].kind == PromptDiffKind.same) {
      e++;
    }
    final run = raw.sublist(k, e);
    if (run.length > 4) {
      final head = k == 0 ? <PromptDiffLine>[] : run.sublist(0, 2);
      final tail = e == raw.length ? <PromptDiffLine>[] : run.sublist(run.length - 2);
      final skipped = run.length - head.length - tail.length;
      out
        ..addAll(head)
        ..add(PromptDiffLine(PromptDiffKind.skipped, '… $skipped unchanged line${skipped == 1 ? '' : 's'}'))
        ..addAll(tail);
    } else {
      out.addAll(run);
    }
    k = e;
  }
  return out;
}

/// The reset preview: legend ("Removed" struck through, "Added" in accent)
/// and the line diff in a scrolling card (≤ 280 dp tall). Pass stored or
/// shown text; it is converted to the shown `{x}` form for [placeholders].
class PromptDiffView extends StatelessWidget {
  const PromptDiffView({
    super.key,
    required this.before,
    required this.after,
    this.placeholders = PromptPlaceholders.summary,
  });

  final String before;
  final String after;
  final List<String> placeholders;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final lines = promptLineDiff(
      PromptPlaceholders.toDisplay(before, placeholders),
      PromptPlaceholders.toDisplay(after, placeholders),
    );
    final base = type.secondary.copyWith(height: 1.5);
    Widget line(PromptDiffLine l) {
      final (style, bg) = switch (l.kind) {
        PromptDiffKind.removed => (
            base.copyWith(
              color: h.textSubtle,
              decoration: TextDecoration.lineThrough,
              decorationColor: h.danger.withValues(alpha: 0.7),
            ),
            h.danger.withValues(alpha: 0.08),
          ),
        PromptDiffKind.added => (base.copyWith(color: h.accentText), h.accent.withValues(alpha: 0.12)),
        _ => (base.copyWith(color: h.textMuted), null),
      };
      final prefix = switch (l.kind) {
        PromptDiffKind.removed => 'Removed: ',
        PromptDiffKind.added => 'Added: ',
        _ => '',
      };
      return Semantics(
        label: '$prefix${l.text}',
        child: ExcludeSemantics(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: bg == null ? null : BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
            child: Text(l.text.isEmpty ? ' ' : l.text, style: style),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.only(bottom: HoloSpace.s2),
            child: Row(
              children: [
                Text('Removed', style: type.caption.copyWith(decoration: TextDecoration.lineThrough, decorationColor: h.danger)),
                const SizedBox(width: HoloSpace.s4),
                Text('Added', style: type.caption.copyWith(color: h.accentText)),
              ],
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: h.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: h.line),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(HoloSpace.s3),
              child: Semantics(
                label: 'Changes to the prompt',
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final l in lines) line(l)]),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
