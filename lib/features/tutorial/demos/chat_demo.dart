// Help demo: tap a source number in a chat answer to jump to that line of the
// transcript, then New chat clears the chat and Undo brings it back (D22).
//
// Laid out on the 384 × 683 DemoPhone: the recording page's Chat tab
// scrolled to the end, and the stage shows it from the pinned tabs (116 dp,
// under the top bar and mini-player) down to the composer's text line
// ([_view] dp, a little smaller). As the real page (transcript_viewer_screen,
// chat_screen):
// - the tabs pin with their 16 dp fade; "This chat · 4 messages" pins under
//   them; the newest answer ends 16 dp above the list's bottom padding,
//   which clears the composer (12 dp from the edges); earlier messages run
//   up under the pinned chrome;
// - a source number: the tab label moves to Transcript (120 ms), the chat and
//   composer go at once, the Transcript tab fades in (120 ms) and glides the
//   cited line to 16 dp under the tabs (420 ms spring), lit as a deep link,
//   with its one pulse; tapping Chat brings the chat back where it was, and
//   the composer fades in (220 ms);
// - New chat: the confirm dialog (scrim + fade/scale .96 → 1, 220 ms in,
//   160 ms out), centred on the screen; Clear chat: the list glides to the
//   empty state ("What would you like to know?", ending above the composer),
//   and the "Chat cleared" toast with its Undo ring sits 12 dp above the
//   composer; Undo: the toast goes and the messages rise back in (RiseIn:
//   300 ms, 12 dp).
//
// Real widgets: the page chrome (DemoRecordingPage: RecordingTopBar,
// MiniPlayerBar, RecordingTabsBar), ChatBar, UserBubble, AiAnswer
// (CitationMarker, Sources, Report), ChatComposer (model chip included),
// EditableSegmentTile lines, ConfirmDialog with the Chat tab's copy,
// ChatEmptyState, the toast face (DemoToast → ToastFace). Stand-ins: the
// list's scroll offsets and glides are set from the clock (no
// ScrollController); after Clear the real list first jumps back to the page
// top (header in view) for a frame and then glides down to the empty state:
// here the empty state glides up into place with the tabs pinned. The way
// back from the Transcript tab is a tap on Chat (the app's Back is the
// system gesture, which the stage can't show).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/services/key_health.dart' show hasKeyProvider;
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/glass_toasts.dart' show ToastKind;
import '../../../core/widgets/holo_icon.dart';
import '../../chat/screens/chat_screen.dart' show ChatBar;
import '../../chat/widgets/chat_bubbles.dart';
import '../../chat/widgets/chat_composer.dart';
import '../../chat/widgets/chat_empty_state.dart';
import '../../chat/widgets/citation_layout.dart';
import '../../transcription/widgets/editable_segment_tile.dart';
import '../../transcription/widgets/transcript_states.dart' show orderedSpeakerColors;
import 'demo_kit.dart';
import 'recording_page_demo.dart' show DemoRecordingPage;

class ChatDemo extends StatelessWidget {
  const ChatDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: a finger taps the number 1 in a chat answer and the Transcript tab opens at Megan’s line. '
      'It taps Chat to go back, then New chat and Clear chat, and Undo brings the chat back.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: 10200),
        keyFrame: _T.citeDown,
        active: active,
        semanticsLabel: semantics,
        builder: (context, clock) => _Stage(clock: clock),
      );
}

/// The timeline (ms).
abstract final class _T {
  static const citeDown = 1300.0;
  static const cite = citeDown + 120; // the tap lands on release
  static const glideA = cite + 40, glideB = glideA + 420;
  static const backDown = 3650.0, back = backDown + 120;
  static const newDown = 5000.0, newChat = newDown + 120;
  static const clearDown = 6300.0, clear = clearDown + 120;
  static const cleared = clear + 80; // the rows are gone (DB)
  static const toast = cleared + 100;
  static const undoDown = 8400.0, undo = undoDown + 120;
}

const _title = 'Weekly sync';
const _question0 = 'Who is doing what next?';
const _answer0 = 'Ben will tell the design team today, and Megan will update the plan and send it round.';
const _question = 'What did Megan decide?';
const _answer = 'Megan moved the launch to May 12 so QA gets a full week.';
const _cost = 0.01;

final _model = AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.anthropicSonnet);

final _lines = [
  demoSegment(0, 'ben', 'Ben', 31, 41, 'Where are we on the launch date?'),
  demoSegment(1, 'megan', 'Megan', 42, 51, 'Let’s move the launch to May 12 so QA gets a full week.'),
  demoSegment(2, 'ben', 'Ben', 52, 58, 'Works for me. I’ll tell the design team today.'),
  demoSegment(3, 'megan', 'Megan', 59, 68, 'Great. I’ll update the plan and send it round.'),
  demoSegment(4, 'ben', 'Ben', 69, 75, 'And the press kit can wait a week.'),
  demoSegment(5, 'megan', 'Megan', 76, 84, 'Fine by me. Let’s check in again on Thursday.'),
];

CitedLine _cite(int n, TranscriptSegment s) => CitedLine(
      number: n,
      segmentId: s.id,
      orderIndex: s.orderIndex,
      startMs: s.startMs,
      speakerId: s.speakerId,
      speaker: TranscriptContext.displayName(s),
      text: s.segmentText,
    );

final _source = _cite(1, _lines[1]);

const _duration = Duration(minutes: 32, seconds: 5);

/// How much of the phone the stage shows: from the tabs' top (116) to the
/// composer's text line.
const double _view = 500;

class _Stage extends StatefulWidget {
  const _Stage({required this.clock});
  final DemoClock clock;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> with SingleTickerProviderStateMixin {
  final _answerKey = GlobalKey();
  final _tabsKey = GlobalKey();
  final _barKey = GlobalKey();
  final _dialogKey = GlobalKey();
  final _toastKey = GlobalKey();
  final _composerKey = GlobalKey();
  final _position = ValueNotifier(Duration.zero);
  late final TabController _tabs;

  /// The composer's height, measured after layout (the page does the same).
  double _composerH = 112;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this, initialIndex: 2);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _position.dispose();
    super.dispose();
  }

  void _measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final h = _composerKey.currentContext?.size?.height;
      if (!mounted || h == null || (h - _composerH).abs() < .5) return;
      setState(() => _composerH = h);
    });
  }

  @override
  Widget build(BuildContext context) {
    _measure();
    final t = widget.clock;
    final h = context.holo;
    const screen = DemoPhone.screen;

    // Which tab: Chat (2) → Transcript (1) on the citation, back on the Chat tap.
    final onTranscript = t.within(_T.cite, _T.back);
    final pos = 2 - (t.ms < _T.back ? t.span(_T.cite, _T.cite + 120, Curves.linear) : 1 - t.span(_T.back, _T.back + 120, Curves.linear));
    final index = pos.round();
    if (_tabs.index != index) _tabs.index = index;
    _tabs.offset = (pos - index).clamp(-1.0, 1.0);

    // The panel that comes in fades in over 120 ms (QuietTabView).
    final transcriptIn = t.span(_T.cite, _T.cite + 120);
    final chatIn = t.ms >= _T.back ? t.span(_T.back, _T.back + 120) : 1.0;
    // The composer leaves with the Chat tab and fades back in with it.
    final composer = onTranscript ? 0.0 : (t.ms >= _T.back ? t.span(_T.back, _T.back + 220) : 1.0);

    // Cleared until Undo: the empty state instead of the messages.
    final empty = t.within(_T.cleared, _T.undo);
    final dialog = t.ms < _T.clear ? t.span(_T.newChat, _T.newChat + 220) : 1 - t.span(_T.clear, _T.clear + 160);
    // The messages rise back in after Undo.
    final rise = t.ms >= _T.undo + 40 ? t.span(_T.undo + 40, _T.undo + 340) : 1.0;

    final colors = orderedSpeakerColors(context, _lines);
    final listBottom = _composerH + HoloSpace.s3 + HoloSpace.s4; // the list's bottom padding
    final composerTop = HoloSpace.s3 + _composerH;

    // The tab's list, under the page's chrome.
    final Widget list;
    if (onTranscript) {
      list = Opacity(opacity: transcriptIn, child: _transcript(t, colors));
    } else if (empty) {
      list = Stack(
        children: [
          Positioned(
            left: HoloSpace.s5,
            right: HoloSpace.s5,
            // The reveal: the list starts back at the page top and glides
            // down until the empty state ends above the composer.
            bottom: listBottom - 200 * (1 - t.span(_T.cleared, _T.cleared + 300)),
            child: ChatEmptyState(title: _title, hasSummary: true, suggestions: chatSuggestions(firstSpeaker: 'Ben'), onPick: (_) {}),
          ),
        ],
      );
    } else {
      list = Stack(
        children: [
          Positioned(
            left: HoloSpace.s5,
            right: HoloSpace.s5,
            bottom: listBottom,
            child: Opacity(
              opacity: chatIn * rise,
              child: Transform.translate(offset: Offset(0, 12 * (1 - rise)), child: DemoChatMessages(answerKey: _answerKey)),
            ),
          ),
          // "This chat" pins right under the tabs.
          Positioned(
            top: DemoRecordingPage.tabsTop + DemoRecordingPage.tabsHeight,
            left: 0,
            right: 0,
            child: Opacity(opacity: chatIn, child: ChatBar(key: _barKey, count: DemoChatMessages.count, onNewChat: () {})),
          ),
        ],
      );
    }

    final phone = Stack(
      children: [
        DemoRecordingPage(
          tabs: _tabs,
          playing: false,
          position: _position,
          duration: _duration,
          title: _title,
          tabBarKey: _tabsKey,
          body: list,
        ),
        if (composer > 0)
          Positioned(
            left: HoloSpace.s3,
            right: HoloSpace.s3,
            bottom: HoloSpace.s3,
            child: Opacity(opacity: composer, child: DemoChatComposer(key: _composerKey)),
          ),
        // The toast, 12 dp above the composer.
        DemoToastSlot(
          bottom: composerTop + HoloSpace.s3,
          child: KeyedSubtree(
            key: _toastKey,
            child: DemoToast(
              message: 'Chat cleared',
              kind: ToastKind.delete,
              undo: true,
              clock: t,
              inAt: _T.toast,
              outAt: _T.undo,
              // The Undo ring drains over the toast's 5 s.
              ring: 1 - t.span(_T.toast, _T.toast + 5000, Curves.linear),
            ),
          ),
        ),
        // The clear-chat dialog over its scrim, centred on the screen.
        if (dialog > 0) ...[
          Positioned.fill(child: ColoredBox(color: h.scrim.withValues(alpha: h.scrim.a * dialog))),
          Positioned.fill(
            child: Center(
              child: Opacity(
                opacity: dialog,
                child: Transform.scale(
                  scale: t.still ? 1 : .96 + .04 * dialog,
                  child: KeyedSubtree(
                    key: _dialogKey,
                    child: const ConfirmDialog(
                      title: 'Clear this chat?',
                      message: 'This removes every question and answer here. The transcript and summary stay. Past costs stay in API usage.',
                      confirmLabel: 'Clear chat',
                      destructive: true,
                      icon: HoloIcons.chat,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );

    return ExcludeFocus(
      child: Stack(
        children: [
          // From the tabs down to the composer's text line ([_view] dp of the
          // phone, a little smaller): the top bar and mini-player sit above.
          DemoPhone(
            top: DemoRecordingPage.tabsTop,
            view: _view,
            child: SizedBox.fromSize(size: screen, child: phone),
          ),
          Positioned.fill(
            child: DemoFingerLayer(
              clock: t,
              moves: [
                // The source number at the end of the answer.
                FingerMove(
                  from: DemoFind(_answerKey, (w) => w is CitationMarker, nudge: const Offset(30, 90)),
                  to: DemoFind(_answerKey, (w) => w is CitationMarker),
                  inA: 500,
                  moveA: 600,
                  moveB: 1150,
                  downA: _T.citeDown,
                  outA: _T.cite + 100,
                ),
                // The Chat tab.
                FingerMove(
                  from: DemoFind(_tabsKey, (w) => w is Text && w.data == 'Chat', nudge: const Offset(20, 120)),
                  to: DemoFind(_tabsKey, (w) => w is Text && w.data == 'Chat'),
                  inA: 3000,
                  moveA: 3100,
                  moveB: 3500,
                  downA: _T.backDown,
                  outA: _T.back + 100,
                ),
                // New chat.
                FingerMove(
                  from: DemoFind(_barKey, (w) => w is Text && w.data == 'New chat', nudge: const Offset(-30, 130)),
                  to: DemoFind(_barKey, (w) => w is Text && w.data == 'New chat'),
                  inA: 4300,
                  moveA: 4400,
                  moveB: 4850,
                  downA: _T.newDown,
                  outA: _T.newChat + 100,
                ),
                // Clear chat.
                FingerMove(
                  from: DemoFind(_dialogKey, (w) => w is Text && w.data == 'Clear chat', nudge: const Offset(-20, 90)),
                  to: DemoFind(_dialogKey, (w) => w is Text && w.data == 'Clear chat'),
                  inA: 5600,
                  moveA: 5700,
                  moveB: 6150,
                  downA: _T.clearDown,
                  outA: _T.clear + 100,
                ),
                // Undo on the toast.
                FingerMove(
                  from: DemoFind(_toastKey, (w) => w is Text && w.data == 'Undo', nudge: const Offset(10, 110)),
                  to: DemoFind(_toastKey, (w) => w is Text && w.data == 'Undo'),
                  inA: 7700,
                  moveA: 7800,
                  moveB: 8250,
                  downA: _T.undoDown,
                  outA: _T.undo + 100,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The Transcript tab after the jump: the cited line glides up to 16 dp
  /// under the pinned tabs, the line before it above (under the tabs).
  Widget _transcript(DemoClock t, Map<String, Color> colors) {
    const top = DemoRecordingPage.tabsTop + DemoRecordingPage.tabsHeight + HoloSpace.s4;
    final glide = 140 * (1 - t.span(_T.glideA, _T.glideB, SpringCurve(const HoloSpring(.55), const Duration(milliseconds: 420))));
    final arrived = t.after(_T.glideB);
    Widget line(TranscriptSegment s) => EditableSegmentTile(
          segment: s,
          speakerColor: colors[s.speakerId]!,
          editMode: false,
          selectMode: false,
          isSelected: false,
          searchQuery: '',
          deepLinked: s.id == _source.segmentId,
          deepArrived: arrived && s.id == _source.segmentId,
          onTapTimestamp: () {},
          onToggleSelect: () {},
          onTextEdited: (_) {},
          onSpeakerTap: () {},
        );
    return Stack(
      children: [
        Positioned(
          left: HoloSpace.s5,
          right: HoloSpace.s5,
          bottom: DemoPhone.screen.height - top - glide,
          child: line(_lines[0]),
        ),
        Positioned(
          left: HoloSpace.s5,
          right: HoloSpace.s5,
          top: top + glide,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final s in _lines.skip(1)) line(s)],
          ),
        ),
      ],
    );
  }
}

/// chat_screen's list items: the header line, then each message (each with
/// 16 dp below); the newest answer cites Megan's line. Lay it out ending at
/// the list's bottom padding: the earlier ones run up under the pinned chrome.
class DemoChatMessages extends StatelessWidget {
  const DemoChatMessages({super.key, this.answerKey});

  /// Keys the newest answer (its source number is a finger target).
  final GlobalKey? answerKey;

  /// "This chat · N messages".
  static const count = 4;

  @override
  Widget build(BuildContext context) {
    final t = context.holo.textStyles;
    final colors = orderedSpeakerColors(context, _lines);
    final header = '2 questions · ${ApiPricing.formatCost(_cost * 2)} so far · ${_model.displayName}';
    Widget item(Widget child) => Padding(padding: const EdgeInsets.only(bottom: HoloSpace.s4), child: child);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        item(Text.rich(HoloType.tabularDigits(header, t.caption), textAlign: TextAlign.center)),
        item(const UserBubble(text: _question0)),
        item(AiAnswer(
          speakerColors: colors,
          text: _answer0,
          sources: [_cite(1, _lines[3]), _cite(2, _lines[4])],
          onCite: (_) {},
          model: _model.displayName,
          costUsd: _cost,
          onReport: (_) {},
        )),
        item(const UserBubble(text: _question)),
        item(AiAnswer(
          key: answerKey,
          speakerColors: colors,
          text: _answer,
          sources: [_source],
          onCite: (_) {},
          model: _model.displayName,
          costUsd: _cost,
          onReport: (_) {},
        )),
      ],
    );
  }
}

/// The real chat composer, at rest, with Claude Sonnet 5.5 picked (its model
/// chip opens the chat model menu in the price demo).
class DemoChatComposer extends StatelessWidget {
  const DemoChatComposer({super.key, this.chipKey});

  /// Keys the composer's model chip ([ChatModelChip]).
  final GlobalKey? chipKey;

  static AIModel get model => _model;

  /// A 32-minute meeting's transcript, for the menu's per-question estimate.
  static const transcriptChars = 28800;

  @override
  Widget build(BuildContext context) => ProviderScope(
        // A demo with answers in it: no "No … key yet" under the box.
        overrides: [hasKeyProvider.overrideWith((ref, provider) => true)],
        child: ChatComposer(
          isSending: false,
          enabled: true,
          onSend: (_) {},
          onStop: () {},
          model: _model,
          onModelChanged: (_) {},
          transcriptChars: transcriptChars,
        ),
      );
}

/// The centre of the first widget under [key] that passes [test] (a private
/// piece of a real widget: the answer's source number, a dialog button's
/// label), found at paint time like [DemoAnchor.key].
class DemoFind extends DemoAnchor {
  const DemoFind(super.key, this.test, {super.nudge}) : super.key();

  final bool Function(Widget w) test;

  /// The render box of that widget, or null while it isn't laid out.
  RenderBox? box() {
    final root = key?.currentContext;
    if (root == null) return null;
    RenderBox? found;
    void visit(Element e) {
      if (found != null) return;
      if (test(e.widget)) {
        // Not findRenderObject(): it asserts on an element removed this
        // frame (still listed until the tree is finalized, after paint).
        final r = e.renderObject;
        if (r is RenderBox && r.attached && r.hasSize) {
          found = r;
          return;
        }
      }
      e.visitChildren(visit);
    }

    (root as Element).visitChildren(visit);
    return found;
  }

  @override
  Offset? resolve(RenderBox stage, TextDirection dir) {
    final b = box();
    if (b == null) return null;
    final rtl = dir == TextDirection.rtl;
    final n = Offset(rtl ? -nudge.dx : nudge.dx, nudge.dy);
    return MatrixUtils.transformPoint(b.getTransformTo(stage), b.size.center(Offset.zero)) + n;
  }
}
