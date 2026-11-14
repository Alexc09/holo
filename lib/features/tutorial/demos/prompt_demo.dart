// Help demo: hold a placeholder chip under a prompt to see what it becomes,
// then tap it to put it in the prompt (Settings › Prompts).
//
// The stage shows the top of Settings › Prompts on the 384 × 683 DemoPhone:
// the page chrome, the "Summary prompt" card with a short prompt the reader
// has typed ("Summarize this meeting between "), its placeholder chips, the
// footer, and the top of the "Tagging prompt" card. As the real editor:
// - Hold "+ {speakers}": the chip presses to .95 after the 100 ms in-list
//   delay; at 450 ms the glass bubble fades in (160 ms, rising 4 dp) 8 dp
//   above the chip, centred on it and kept 12 dp inside the screen edges:
//   "{speakers}", its one-line description and the example "Hannah,
//   Marcus". Letting go fades it out (120 ms).
// - Tap "+ {speakers}": "{speakers}" goes in at the end (the field isn't
//   focused, so there is no caret), tinted; the count goes from 31 to 41
//   characters, and 600 ms later "Saved ✓" fades in for 1.8 s.
// - Hold "+ {transcript}": its bubble shows the example meeting, one line
//   per speaker turn. Let go; the loop rests, then the added "{speakers}"
//   fades away and it starts over.
//
// Real widgets: SettingsScaffold (BackBar, PageTitle "Prompts"),
// SettingsPanel, FieldLabel, PlaceholderExampleBubble with
// PlaceholderExamples (the same examples as the app, so they can't drift),
// HoldBubbleLayout, and the whole Tagging prompt card (PromptEditor). Stand-ins
// for prompt_editor.dart's private parts of the Summary card: the field
// (`_PromptField` + `_PromptController`'s tinting, unfocused), the chips
// (`_Chips`, with their PressScale driven by the clock), and the footer
// (`_Stat` + `_FootButton`). Nothing here scrolls anything: the bubble is
// placed from a measured rect, never with ensureVisible.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/prompt_editor.dart';
import '../../../core/widgets/rich_select.dart' show HoldBubbleLayout;
import '../../settings/providers/settings_provider.dart' show SettingsState;
import '../../settings/widgets/settings_kit.dart';
import '../../transcription/services/placeholder_examples.dart';
import 'demo_kit.dart';

class PromptDemo extends StatelessWidget {
  const PromptDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: under a prompt, a finger holds the {speakers} button and a bubble shows what it becomes: '
      'Hannah, Marcus. It lets go, then taps the button, and {speakers} is added to the prompt. '
      'Then it holds {transcript} and the bubble shows the transcript, one line per speaker.';

  /// What the reader has typed before the demo starts.
  static const typed = 'Summarize this meeting between ';

  @override
  Widget build(BuildContext context) => DemoLoop(
    period: const Duration(milliseconds: _T.period),
    keyFrame: _T.speakersBubble + 600,
    active: active,
    semanticsLabel: semantics,
    builder: (context, clock) => _Stage(clock: clock),
  );
}

/// The timeline (ms).
abstract final class _T {
  static const period = 10400;
  // Hold {speakers}; the bubble at 450 ms, let go at 3300.
  static const speakersDown = 1000.0, speakersBubble = speakersDown + 450, speakersUp = 3300.0;
  // Tap {speakers}: up 120 ms after down, inserted then; "Saved ✓" 600 ms later.
  static const tapDown = 4000.0, tapUp = tapDown + 120, saved = tapUp + 600, savedOff = saved + 1800;
  // Hold {transcript}.
  static const transcriptDown = 5500.0, transcriptBubble = transcriptDown + 450, transcriptUp = 8300.0;
  // The added placeholder fades away before the loop starts over.
  static const resetA = 9600.0, resetB = 10000.0;
}

class _Stage extends StatefulWidget {
  const _Stage({required this.clock});
  final DemoClock clock;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> {
  final _stack = GlobalKey();
  final _speakers = GlobalKey();
  final _transcript = GlobalKey();

  /// The chips' rects in the phone's coordinates (the bubble's `row`).
  final Map<GlobalKey, Rect> _rects = {};

  void _measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final stack = _stack.currentContext?.findRenderObject();
      if (stack is! RenderBox || !stack.hasSize) return;
      var changed = false;
      for (final k in [_speakers, _transcript]) {
        final box = k.currentContext?.findRenderObject();
        if (box is! RenderBox || !box.attached || !box.hasSize) continue;
        final r = MatrixUtils.transformRect(box.getTransformTo(stack), Offset.zero & box.size);
        if (_rects[k] != r) {
          _rects[k] = r;
          changed = true;
        }
      }
      if (changed) setState(() {});
    });
  }

  /// One hold: the press (0 → 1) and the bubble (0 → 1) at [down] .. [up].
  (double, double) _hold(double down, double up) {
    final t = widget.clock;
    final press = t.ms < up ? t.span(down + 100, down + 220) : 1 - t.span(up, up + 120);
    final bubble = t.ms < up ? t.span(down + 450, down + 610) : 1 - t.span(up, up + 120);
    return (t.within(down, up + 120) ? press : 0, t.within(down + 450, up + 120) ? bubble : 0);
  }

  @override
  Widget build(BuildContext context) {
    _measure();
    final t = widget.clock;
    const screen = DemoPhone.screen;

    final (speakersPress, speakersBubble) = _hold(_T.speakersDown, _T.speakersUp);
    final (transcriptPress, transcriptBubble) = _hold(_T.transcriptDown, _T.transcriptUp);
    // The tap: pressed after the in-list delay, released at once (a short dip).
    final tapPress = t.within(_T.tapDown, _T.tapUp + 120)
        ? (t.ms < _T.tapUp ? t.span(_T.tapDown + 100, _T.tapUp) : 1 - t.span(_T.tapUp, _T.tapUp + 120))
        : 0.0;
    final inserted = t.after(_T.tapUp) && t.ms < _T.resetB;
    final tokenOpacity = 1 - t.span(_T.resetA, _T.resetB);
    final saved = t.pulse(_T.saved, _T.saved + 220, _T.savedOff, _T.savedOff + 220);

    final text = inserted ? '${PromptDemo.typed}{speakers}' : PromptDemo.typed;

    final page = SettingsScaffold(
      barTitle: 'Settings',
      title: 'Prompts',
      children: [
        SettingsPanel(
          bottom: HoloSpace.s4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const FieldLabel('Summary prompt'),
              _DemoPromptField(text: text, tokenOpacity: tokenOpacity),
              const SizedBox(height: HoloSpace.s2),
              _DemoChips(
                keys: {'speakers': _speakers, 'transcript': _transcript},
                press: {'speakers': math.max(speakersPress, tapPress), 'transcript': transcriptPress},
              ),
              const SizedBox(height: HoloSpace.s2),
              _DemoFooter(count: text.length, saved: saved),
            ],
          ),
        ),
        SettingsPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const FieldLabel('Tagging prompt'),
              PromptEditor(
                title: 'Tagging prompt',
                value: SettingsState.defaultTagPrompt,
                placeholders: PromptPlaceholders.tagging,
                defaultValue: SettingsState.defaultTagPrompt,
                onSaved: _ignore,
              ),
            ],
          ),
        ),
      ],
    );

    Widget bubble(GlobalKey chip, String name, double v) {
      final rect = _rects[chip];
      final ex = PlaceholderExamples.of(name, tagging: false);
      if (v <= 0 || rect == null || ex == null) return const SizedBox.shrink();
      // As the real overlay: the roomier side caps the height, 4 dp from the top.
      const top = 4.0;
      final above = rect.top - 8 - top;
      final below = screen.height - 4 - rect.bottom - 8;
      return Positioned.fill(
        child: CustomSingleChildLayout(
          delegate: HoldBubbleLayout(row: rect, top: top, t: AlwaysStoppedAnimation(v), rise: t.still ? 0 : 4),
          child: Opacity(
            opacity: v.clamp(0.0, 1.0),
            child: PlaceholderExampleBubble(example: ex, maxHeight: math.max(120, math.max(above, below))),
          ),
        ),
      );
    }

    return Stack(
      children: [
        DemoPhone(
          child: SizedBox.fromSize(
            size: screen,
            child: Stack(
              key: _stack,
              children: [
                Positioned.fill(child: page),
                bubble(_speakers, 'speakers', speakersBubble),
                bubble(_transcript, 'transcript', transcriptBubble),
              ],
            ),
          ),
        ),
        // On the stage, not the phone: the finger keeps its own size.
        Positioned.fill(
          child: DemoFingerLayer(
            clock: t,
            moves: [
              // Hold {speakers} until its bubble has had its moment.
              FingerMove(
                from: DemoAnchor.key(_speakers, nudge: const Offset(30, 110)),
                to: DemoAnchor.key(_speakers, nudge: _onChip),
                inA: 300,
                moveA: 400,
                moveB: 850,
                downA: _T.speakersDown,
                holdB: _T.speakersBubble,
                dragTo: DemoAnchor.key(_speakers, nudge: _onChip),
                dragA: _T.speakersBubble,
                dragB: _T.speakersUp,
                outA: _T.speakersUp + 100,
              ),
              // Lift a little, then tap it.
              FingerMove(
                from: DemoAnchor.key(_speakers, nudge: const Offset(14, 40)),
                to: DemoAnchor.key(_speakers, nudge: _onChip),
                inA: 3500,
                moveA: 3550,
                moveB: 3850,
                downA: _T.tapDown,
                outA: _T.tapUp + 300,
              ),
              // Hold {transcript}.
              FingerMove(
                from: DemoAnchor.key(_transcript, nudge: const Offset(20, 100)),
                to: DemoAnchor.key(_transcript, nudge: _onChip),
                inA: 4800,
                moveA: 4900,
                moveB: 5350,
                downA: _T.transcriptDown,
                holdB: _T.transcriptBubble,
                dragTo: DemoAnchor.key(_transcript, nudge: _onChip),
                dragA: _T.transcriptBubble,
                dragB: _T.transcriptUp,
                outA: _T.transcriptUp + 100,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

void _ignore(String _) {}

/// Where the finger touches a chip (stage px): its lower right, still on the
/// pill, so most of the name stays readable.
const _onChip = Offset(22, 9);

/// prompt_editor `_PromptField` (3 to 8 lines, 16/14 padding, the
/// promptEditor style) in the unfocused card (surface, 1 dp line, r18), with
/// `_PromptController`'s tint on `{tokens}`. [tokenOpacity] fades the tokens
/// (the loop's reset).
class _DemoPromptField extends StatefulWidget {
  const _DemoPromptField({required this.text, required this.tokenOpacity});

  final String text;
  final double tokenOpacity;

  @override
  State<_DemoPromptField> createState() => _DemoPromptFieldState();
}

class _DemoPromptFieldState extends State<_DemoPromptField> {
  late final _TintController _ctrl = _TintController(text: widget.text)..tokenOpacity = widget.tokenOpacity;

  @override
  void didUpdateWidget(_DemoPromptField old) {
    super.didUpdateWidget(old);
    if (old.tokenOpacity != widget.tokenOpacity) _ctrl.tokenOpacity = widget.tokenOpacity;
    if (_ctrl.text != widget.text) {
      _ctrl.text = widget.text;
    } else if (old.tokenOpacity != widget.tokenOpacity) {
      _ctrl.repaint();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final style = h.textStyles.promptEditor;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: h.line),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: TextField(
          controller: _ctrl,
          readOnly: true,
          showCursor: false,
          enableInteractiveSelection: false,
          minLines: 3,
          maxLines: 8,
          textAlignVertical: TextAlignVertical.top,
          style: style,
          decoration: const InputDecoration(
            isCollapsed: true,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          ),
        ),
      ),
    );
  }
}

/// prompt_editor `_PromptController.buildTextSpan`: accent text on a 16 %
/// accent tint for each `{token}`.
class _TintController extends TextEditingController {
  _TintController({super.text});

  static final _token = RegExp(r'\{[A-Za-z0-9_.-]+\}');
  double tokenOpacity = 1;

  void repaint() => notifyListeners();

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final h = context.holo;
    final a = tokenOpacity.clamp(0.0, 1.0);
    final tok = style?.copyWith(
      color: h.accentText.withValues(alpha: h.accentText.a * a),
      backgroundColor: h.accent.withValues(alpha: 0.16 * a),
    );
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

/// prompt_editor `_Chips` for the summary prompt: a 36 dp pill in a 44 dp
/// target (4 dp edge; none on the row's outer ends), "+" and `{name}` in
/// accent. [press] (0 → 1) is each chip's PressScale (1 → .95). [keys] mark
/// each chip's whole target (what `_HoldExample` measures).
class _DemoChips extends StatelessWidget {
  const _DemoChips({required this.keys, required this.press});

  final Map<String, GlobalKey> keys;
  final Map<String, double> press;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    const names = PromptPlaceholders.summary;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Row(
        children: [
          for (final n in names)
            KeyedSubtree(
              key: keys[n],
              child: Transform.scale(
                scale: 1 - .05 * (press[n] ?? 0),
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
                        Text(
                          '{$n}',
                          style: type.caption.copyWith(color: h.accentText, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// prompt_editor's footer: `_Stat` ("41 characters", swapped for "Saved ✓"
/// by [saved] 0 → 1) and the Reset and Expand `_FootButton`s (the prompt
/// differs from the default, so Reset is on).
class _DemoFooter extends StatelessWidget {
  const _DemoFooter({required this.count, required this.saved});

  final int count;
  final double saved;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final s = saved.clamp(0.0, 1.0);
    final text = '${NumberFormat.decimalPattern().format(count)} character${count == 1 ? '' : 's'}';
    Widget button(HoloIcons icon, String label) => Container(
      constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HoloIcon(icon, size: 16, color: h.accentText),
          const SizedBox(width: 6),
          Text(
            label,
            style: type.secondary.copyWith(color: h.accentText, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
    return Row(
      children: [
        Expanded(
          child: Stack(
            alignment: AlignmentDirectional.centerStart,
            children: [
              Opacity(
                opacity: 1 - s,
                child: Text(text, maxLines: 1, style: HoloType.tabular(type.caption.copyWith(fontWeight: FontWeight.w400))),
              ),
              if (s > 0)
                Opacity(
                  opacity: s,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Flexible: never wider than the room (test fonts are wide).
                      Flexible(
                        child: Text(
                          'Saved',
                          maxLines: 1,
                          overflow: TextOverflow.clip,
                          style: type.caption.copyWith(color: h.success, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 4),
                      HoloIcon(HoloIcons.check, size: 14, color: h.success),
                    ],
                  ),
                ),
            ],
          ),
        ),
        button(HoloIcons.history, 'Reset'),
        button(HoloIcons.expand, 'Expand'),
      ],
    );
  }
}
