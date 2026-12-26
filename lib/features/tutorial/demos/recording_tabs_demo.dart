// Help demo: inside a recording, tap Transcript, then tap a line to play
// from it (D26 "Summary, Transcript, Chat" and "Tap a line"), then hold the
// player's speed chip and slide to 1.7× (speed_demo.dart, cross-faded in).
//
// The stage shows the top of the phone (DemoPhone window 0–435 dp) on the
// recording page scrolled past its header (see recording_page_demo.dart):
// top bar, mini-player, sticky tabs, and the tab under them. As the real page: a tab tap swaps the panel at once and fades
// the new one in over 120 ms (QuietTabView); the Transcript tab picks up the
// Summary tab's collapse, so its speaker chips show first; a line tap plays
// from it: the mini-player turns to pause and its time runs, and the line
// takes the now-playing tint, bar and "Playing" (EditableSegmentTile's own
// 300 ms change).
//
// Real widgets: the page chrome (RecordingTopBar, MiniPlayerBar,
// RecordingTabsBar with a TabController whose index and offset the clock
// sets), SummaryTab with a fixture summary, TranscriptToolsRow,
// SpeakerChipRow + SpeakerChip, EditableSegmentTile lines. Stand-ins: none
// on screen; the list's scroll offset is fixed (a Padding, not a ListView).

import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../transcription/widgets/summary_tab.dart';
import '../../transcription/widgets/transcript_tab.dart' show segmentIndexAt;
import '../../transcription/widgets/transcript_states.dart' show orderedSpeakerColors;
import 'demo_kit.dart';
import 'recording_page_demo.dart';
import 'speed_demo.dart';

class RecordingTabsDemo extends StatelessWidget {
  const RecordingTabsDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: a finger taps the Transcript tab, then taps the second line. That line lights up and plays from there. '
      'Then it holds the speed chip on the player, a speed slider opens beside it, and the finger slides up to 1.7× and lets go.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: 10400),
        keyFrame: 3700,
        active: active,
        semanticsLabel: semantics,
        builder: (context, clock) => _Stage(clock: clock),
      );
}

class _Stage extends StatefulWidget {
  const _Stage({required this.clock});
  final DemoClock clock;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  final _position = ValueNotifier(Duration.zero);
  final _tabBar = GlobalKey();
  final _line2 = GlobalKey();

  static const _labels = ['Summary', 'Transcript', 'Chat'];
  static const _duration = Duration(minutes: 32, seconds: 5);
  static final _lines = [
    demoSegment(1, 'megan', 'Megan', 842, 856, 'Where are we on the launch?'),
    demoSegment(2, 'ben', 'Ben', 856, 871, 'QA needs a full week first.'),
    demoSegment(3, 'megan', 'Megan', 871, 885, 'Then we move it to May 12. I’ll tell the team today.'),
    demoSegment(4, 'ben', 'Ben', 885, 893, 'Sounds good to me.'),
  ];
  static final _summary = Transcript(
    id: 't-weekly',
    recordingId: 'weekly',
    fullText: '',
    createdAt: DateTime(2026),
    summaryStatus: SummaryStatus.idle,
    summaryModel: AppConstants.anthropicSonnet,
    summaryAt: DateTime.now(),
    summaryJson: '{"overview": "Megan and Ben moved the launch to May 12 so QA gets a full week first. '
        'Megan tells the team today.", '
        '"points": ["QA needs a full week before launch.", "The new date is May 12."], '
        '"decisions": ["Launch on May 12."]}',
  );

  // Timeline (ms).
  static const _tabUp = 1220.0; // the Transcript tap lifts
  static const _lineUp = 3220.0; // the line tap lifts
  static const _toSpeed = 5000.0, _back = 10000.0; // the speed scene's cross-fades (300 ms)
  static const _reset = 9600.0; // back to the start (under the speed scene)

  @override
  void dispose() {
    _tabs.dispose();
    _position.dispose();
    super.dispose();
  }

  /// Puts the tab bar at [pos] (0 = Summary, 1 = Transcript) without
  /// animating: index first, then the offset within ±0.5 of it.
  void _setTab(double pos) {
    final i = pos < .5 ? 0 : 1;
    if (_tabs.index != i) _tabs.index = i;
    final off = (pos - i).clamp(-1.0, 1.0);
    if (_tabs.offset != off) _tabs.offset = off;
  }

  /// The centre of the "Transcript" label, from the tab bar's start edge
  /// (QuietTabs: 12 bar padding, 12 tab padding, 2 between tabs).
  DemoAnchor _transcriptTab(BuildContext context) {
    final h = context.holo;
    final style = h.textStyles.rowTitle.copyWith(letterSpacing: -0.16);
    double width(String s) {
      final p = TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr, maxLines: 1)..layout();
      final w = p.width;
      p.dispose();
      return w;
    }

    final x = HoloSpace.s3 + HoloSpace.s3 + width(_labels[0]) + HoloSpace.s3 + 2 + HoloSpace.s3 + width(_labels[1]) / 2;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // The bar's top edge: its 16 dp fade hangs below the 48 dp row. Nudges
    // are stage px: phone dp × DemoPhone.scale.
    return DemoAnchor.key(
      _tabBar,
      align: rtl ? Alignment.topRight : Alignment.topLeft,
      nudge: Offset(x, DemoRecordingPage.tabsHeight / 2) * DemoPhone.scale,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock;
    final h = context.holo;

    // The tap moves the index at once; the labels' colours follow over the
    // tab fade, and the new panel fades in over it (the old one is gone).
    final onTranscript = t.within(_tabUp, _reset);
    final fade = HoloMotion.tabFade.inMilliseconds;
    _setTab(t.pulse(_tabUp, _tabUp + fade, _reset, _reset + fade));
    final fadeIn = onTranscript ? t.span(_tabUp, _tabUp + fade) : (t.ms < _tabUp ? 1.0 : t.span(_reset, _reset + fade));
    final playing = t.within(_lineUp, _reset);
    final from = _lines[1].startMs;
    // Plays from the line until the loop goes back to Summary, then parks
    // at the start again.
    _position.value = playing ? Duration(milliseconds: from + (t.ms - _lineUp).round()) : Duration.zero;
    final now = segmentIndexAt(_lines, _position.value.inMilliseconds);
    final colors = orderedSpeakerColors(context, _lines);
    Color color(TranscriptSegment s) => colors[s.speakerId] ?? h.speakerColorAt(0);

    final Widget panel = onTranscript
        ? DemoTranscriptPanel(
            chips: [for (final s in _lines.take(2)) demoChip(s, color(s))],
            lines: [
              for (final (i, s) in _lines.indexed)
                demoLine(s, color(s), key: i == 1 ? _line2 : ValueKey(s.id), nowPlaying: i == now, playing: playing),
            ],
          )
        : Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s5, DemoRecordingPage.panelTop, HoloSpace.s5, 0),
            child: SummaryTab(
              transcript: _summary,
              segments: _lines,
              hasTranscript: true,
              isTranscribing: false,
              task: null,
              models: AppConstants.anthropicFallbackModels,
              onGenerate: () {},
              onAskFollowUp: () {},
            ),
          );

    final tab = _transcriptTab(context);
    final speed = t.pulse(_toSpeed, _toSpeed + 300, _back, _back + 300);
    final tabs = Stack(
      children: [
        // The phone's top: the bar, the mini-player, the tabs and the lines.
        DemoPhone(
          child: DemoRecordingPage(
            tabs: _tabs,
            tabBarKey: _tabBar,
            playing: playing,
            position: _position,
            duration: _duration,
            body: DemoOverflow(
              child: Opacity(
                opacity: fadeIn,
                child: KeyedSubtree(key: ValueKey(onTranscript), child: panel),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: DemoFingerLayer(
            clock: t,
            moves: [
              FingerMove(
                from: const DemoAnchor.at(.62, .9),
                to: tab,
                inA: 400,
                moveA: 450,
                moveB: 1000,
                downA: _tabUp - 120,
                outA: 1500,
              ),
              FingerMove(
                from: DemoAnchor.key(_line2, nudge: const Offset(40, 60)),
                to: DemoAnchor.key(_line2, nudge: const Offset(10, 8)),
                inA: 2300,
                moveA: 2400,
                moveB: 2950,
                downA: _lineUp - 120,
                outA: 4000,
              ),
            ],
          ),
        ),
      ],
    );
    return Stack(
      children: [
        if (speed < 1) Opacity(opacity: 1 - speed, child: tabs),
        // Kept laid out under the tabs scene (it measures the speed chip).
        Opacity(
          opacity: speed,
          child: DemoSpeedScene(clock: t, from: Duration(milliseconds: _lines[1].startMs), playFrom: _lineUp),
        ),
      ],
    );
  }
}
