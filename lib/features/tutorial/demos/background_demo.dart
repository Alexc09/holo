// Help demo: holo keeps transcribing while you're in another app. Its
// notification shows how far along it is, then "Transcript ready" arrives;
// tapping that opens the recording.
//
// The top of the phone (DemoPhone, the top 530 dp, a little smaller). As the app and Android
// behave (BackgroundWorkKeeper, background_transcription_manager,
// MainActivity.postJobNotification):
// - The transcription runs under a low-importance foreground-service
//   notification: no pop-up and no status-bar icon, so the finger pulls the
//   shade down to see it. It sits under "Silent", collapsed as Android 16
//   draws it (no app-name line, no time: showWhen is off): title "holo",
//   the text from transcriptionNotificationText ('Transcribing “Weekly
//   sync” · 32% · 1/4 parts') and the ⌄ expand button; no progress bar,
//   updated at most once a second. While the transcript isn't saved yet it
//   carries a "Stop transcribing" button (BackgroundWorkKeeper
//   composeButtons, 1.1.8), which Android shows only when the card is
//   expanded: the finger taps ⌄ and the button shows under the text. It goes
//   once the transcript is saved, just before "Transcript ready".
// - When the job ends, "Transcript ready" (title) / "Weekly sync" (text) is
//   posted on the holo_jobs channel (default importance: it sounds, no
//   pop-up) and shows above the silent section, expanded as the shade's top
//   notification ("holo" header, no time, ⌃). The service lingers 3 s
//   (stopGrace), so the running one is still there when the finger taps.
//   Manage and Clear all sit under the cards.
// - The tap opens the recording, growing out of the card (Android's
//   launch-from-notification animation): a transcript with no summary yet
//   opens on the Transcript tab, at the top of the page.
//
// Real widgets: the app's notification texts (transcriptionNotificationText,
// BackgroundWorkKeeper.title, JobNotifications' "Transcript ready" with the
// title), HoloLogo for the notification's small icon (ic_stat_holo is the
// same mark), and the recording page at its top (recording_top_demo.dart:
// RecordingTopBar, PlayerCardView, TagChips, RecordingTabsBar,
// TranscriptToolsRow, SpeakerChipRow, EditableSegmentTile). Stand-ins: the
// phone's home screen (a plain wallpaper and app tiles), the status bar, and
// the notification shade (quick-settings tiles, the sheet, the "Silent"
// header and the cards): all drawn by Android, copied in shape and colour
// from an Android 16 emulator, nothing of Android's own.

import 'package:flutter/material.dart';

import '../../../core/config/app_text.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../../core/widgets/holo_screen_background.dart';
import '../../transcription/services/background_transcription_manager.dart';
import '../../transcription/services/transcription_service.dart';
import '../../transcription/widgets/transcript_states.dart' show orderedSpeakerColors;
import 'demo_kit.dart';
import 'recording_page_demo.dart' show DemoTranscriptPanel, demoChip, demoLine;
import 'recording_top_demo.dart';

part 'background_demo_iphone.dart';

class BackgroundDemo extends StatelessWidget {
  const BackgroundDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: on the phone’s home screen, a finger pulls down the notifications. holo’s shows Weekly sync being transcribed, part by part. '
      'The finger expands it, and it has a Stop transcribing button. '
      'Transcript ready arrives, the button goes, the finger taps Transcript ready, and the recording opens.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: 10800),
        keyFrame: _T.tapDown,
        active: active,
        semanticsLabel: semantics,
        builder: (context, clock) => _Stage(clock: clock),
      );
}

/// The timeline (ms).
abstract final class _T {
  static const pullDown = 700.0, pullEnd = 1300.0; // the shade follows the finger
  static const expandDown = 2100.0, expanded = expandDown + 120; // ⌄ on holo's card
  static const saved = 4700.0; // the transcript is saved: Stop transcribing goes
  static const ready = 4800.0; // the job is done: "Transcript ready" posted
  static const tapDown = 6150.0, open = tapDown + 120;
  static const back = 10200.0; // fade back to the home screen (300 ms)
}

/// How much of the phone the stage shows, from the top.
const double _view = 530;

/// Where the job stands, a step per notification update (1 s apart): the
/// parts, then the merge.
const _steps = [
  (TranscriptionPhase.processing, .32, 1),
  (TranscriptionPhase.processing, .51, 2),
  (TranscriptionPhase.processing, .74, 3),
  (TranscriptionPhase.merging, .97, 4),
];

/// Shade colours (Android 16, light): the dark quick-settings area, the
/// light sheet, the cards on it, the lit and unlit tiles.
const _shadeTop = Color(0xFF000000);
const _sheet = Color(0xFFDCDCE2);
const _card = Color(0xFFE9E8EF);
const _tileOn = Color(0xFFDDE1F9);
const _tileOff = Color(0xFF2A2A2F);
const _ink = Color(0xFF1B1B1F);
const _inkMuted = Color(0xFF46464F);
const _iconCircle = Color(0xFF4A5D92);
const _expander = Color(0xFFD3D2DA);

class _Stage extends StatefulWidget {
  const _Stage({required this.clock});
  final DemoClock clock;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> with SingleTickerProviderStateMixin {
  final _readyCard = GlobalKey();
  final _expander = GlobalKey();
  final _position = ValueNotifier(Duration.zero);
  // A finished transcript with no summary yet opens on the Transcript tab.
  late final TabController _tabs = TabController(length: 3, vsync: this, initialIndex: 1);

  @override
  void dispose() {
    _tabs.dispose();
    _position.dispose();
    super.dispose();
  }

  RenderBox? _cardBox() {
    final r = _readyCard.currentContext?.findRenderObject();
    return r is RenderBox && r.attached && r.hasSize ? r : null;
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock;
    const screen = DemoPhone.screen;

    final shade = t.span(_T.pullDown, _T.pullEnd, Curves.linear);
    final step = _steps[((t.ms - _T.pullEnd) / 1000).floor().clamp(0, _steps.length - 1)];
    final running = transcriptionNotificationText(
      DemoWeeklySync.title,
      TranscriptionProgress(phase: step.$1, progress: step.$2, totalChunks: 4, completedChunks: step.$3),
      percent: (step.$2 * 100).round(),
    );
    final ready = t.span(_T.ready, _T.ready + 300);
    // The app grows out of the card (about 450 ms), then holds.
    final open = t.ms >= _T.open && t.ms < _T.back + 300;
    final grow = t.span(_T.open, _T.open + 450, Curves.easeInOutCubic);
    final home = t.ms >= _T.back ? t.span(_T.back, _T.back + 300) : 0.0;

    final colors = orderedSpeakerColors(context, DemoWeeklySync.lines);
    final page = DemoRecordingTop(
      tabs: _tabs,
      position: _position,
      cost: 0.14,
      panel: DemoTranscriptPanel(
        top: HoloSpace.s4,
        chips: [for (final s in DemoWeeklySync.lines.take(2)) demoChip(s, colors[s.speakerId]!)],
        lines: [for (final s in DemoWeeklySync.lines) demoLine(s, colors[s.speakerId]!)],
      ),
    );

    final phone = Stack(
      children: [
        const Positioned.fill(child: _HomeScreen()),
        if (shade > 0 && !(open && grow >= 1))
          Positioned.fill(
            child: _Shade(
              t: shade,
              cards: [
                if (ready > 0)
                  ClipRect(
                    child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: ready,
                      child: Opacity(
                        opacity: ready,
                        child: _Card(key: _readyCard, title: 'Transcript ready', text: DemoWeeklySync.title, expanded: true),
                      ),
                    ),
                  ),
              ],
              silent: [
                _Card(
                  title: BackgroundWorkKeeper.title,
                  text: running,
                  expanded: t.after(_T.expanded),
                  expanderKey: _expander,
                  action: t.ms < _T.saved ? AppText.stopTranscribing : null,
                ),
              ],
            ),
          ),
        if (open)
          Positioned.fill(
            child: DemoGrow(
              origin: _cardBox,
              t: grow,
              radius: 0,
              originRadiusMax: 24,
              child: ColoredBox(
                color: context.holo.background,
                child: Opacity(opacity: ((grow - .2) / .5).clamp(0.0, 1.0), child: HoloScreenBackground(child: page)),
              ),
            ),
          ),
        if (home > 0) Positioned.fill(child: Opacity(opacity: home, child: const _HomeScreen())),
      ],
    );

    return ExcludeFocus(
      child: Stack(
        children: [
          // The top of the phone, down to the recording's tabs once it opens.
          DemoPhone(view: _view, child: SizedBox.fromSize(size: screen, child: phone)),
          Positioned.fill(
            child: DemoFingerLayer(
              clock: t,
              moves: [
                // Pull the shade down from the top edge.
                FingerMove(
                  from: const DemoAnchor.at(.55, .02),
                  to: const DemoAnchor.at(.55, .03),
                  inA: 300,
                  moveA: 350,
                  moveB: 600,
                  downA: _T.pullDown,
                  holdB: _T.pullDown,
                  dragTo: const DemoAnchor.at(.55, .62),
                  dragA: _T.pullDown,
                  dragB: _T.pullEnd,
                  outA: _T.pullEnd + 100,
                ),
                // Expand holo's card: ⌄.
                FingerMove(
                  from: DemoAnchor.key(_expander, nudge: const Offset(-20, 90)),
                  to: DemoAnchor.key(_expander),
                  inA: 1500,
                  moveA: 1550,
                  moveB: 1950,
                  downA: _T.expandDown,
                  outA: _T.expanded + 100,
                ),
                // Tap "Transcript ready".
                FingerMove(
                  from: DemoAnchor.key(_readyCard, nudge: const Offset(30, 120)),
                  to: DemoAnchor.key(_readyCard, nudge: const Offset(30, 0)),
                  inA: 5500,
                  moveA: 5600,
                  moveB: 6000,
                  downA: _T.tapDown,
                  outA: _T.open + 100,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The status bar on the home screen and over the shade: the time on the
/// start side, signal, wifi and battery on the end side.
class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.color, this.date = false});
  final Color color;
  final bool date;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: color, height: 1);
    return SizedBox(
      height: 40,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            Text('9:41', style: style),
            if (date) ...[const SizedBox(width: 8), Text('Mon, May 4', style: style)],
            const Spacer(),
            Icon(Icons.wifi, size: 16, color: color),
            const SizedBox(width: 4),
            Icon(Icons.signal_cellular_alt, size: 16, color: color),
            const SizedBox(width: 4),
            Icon(Icons.battery_full, size: 16, color: color),
          ],
        ),
      ),
    );
  }
}

/// A phone home screen: a soft wash of the theme's accent and rows of
/// rounded app tiles.
class _HomeScreen extends StatelessWidget {
  const _HomeScreen();

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final tile = h.text.withValues(alpha: h.isDark ? .10 : .07);
    Widget row() => Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (var i = 0; i < 4; i++)
              Container(width: 56, height: 56, decoration: BoxDecoration(color: tile, borderRadius: BorderRadius.circular(18))),
          ],
        );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [h.accentSoft, h.background, h.accent.withValues(alpha: .18)],
        ),
      ),
      child: Column(
        children: [
          _StatusBar(color: h.text),
          const SizedBox(height: 120),
          row(),
          const SizedBox(height: HoloSpace.s6),
          row(),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s3, 0, HoloSpace.s3, HoloSpace.s6),
            child: row(),
          ),
        ],
      ),
    );
  }
}

/// The pulled-down shade: the status row and four quick-settings tiles on
/// black, then the light sheet with [cards] and, under "Silent", [silent].
/// [t] 0 → 1 pulls it down from the top edge.
class _Shade extends StatelessWidget {
  const _Shade({required this.t, required this.cards, required this.silent});

  final double t;
  final List<Widget> cards;
  final List<Widget> silent;

  @override
  Widget build(BuildContext context) {
    Widget tile(IconData icon, String label, bool on, {bool more = true}) => Expanded(
          child: Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(color: on ? _tileOn : _tileOff, borderRadius: BorderRadius.circular(28)),
            child: Row(
              children: [
                Icon(icon, size: 20, color: on ? _ink : Colors.white),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, color: on ? _ink : Colors.white)),
                ),
                if (more) Icon(Icons.chevron_right, size: 18, color: on ? _ink : Colors.white),
              ],
            ),
          ),
        );
    // "Manage" and "Clear all" under the cards.
    Widget shadeButton(String label) => Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(20)),
          child: Text(label, style: const TextStyle(fontSize: 15, color: _ink)),
        );
    final shade = ColoredBox(
      color: _shadeTop,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _StatusBar(color: Colors.white, date: true),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Column(
              children: [
                Row(children: [tile(Icons.wifi, 'Internet', true), const SizedBox(width: 8), tile(Icons.bluetooth, 'Bluetooth', true)]),
                const SizedBox(height: 8),
                Row(children: [
                  tile(Icons.flashlight_on_outlined, 'Flashlight', false, more: false),
                  const SizedBox(width: 8),
                  tile(Icons.do_not_disturb_on_outlined, 'Modes', false),
                ]),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Expanded(
            child: Container(
              decoration: const BoxDecoration(color: _sheet, borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...cards,
                  if (cards.isNotEmpty) const SizedBox(height: 8),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Text('Silent', style: TextStyle(fontSize: 15, color: _ink)),
                  ),
                  ...silent,
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(children: [shadeButton('Manage'), const Spacer(), shadeButton('Clear all')]),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    // Pulled down from the top: the shade's bottom edge follows the finger
    // (its content stays put; the dark top fades in as it opens).
    return ClipRect(
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: t,
        child: Opacity(opacity: (t * 2).clamp(0.0, 1.0), child: shade),
      ),
    );
  }
}

/// One notification as the Android 16 shade draws it (showWhen off, so no
/// time). Collapsed: the small icon in its circle, the title and the text
/// (one line each) and the ⌄ expand button. [expanded] (the shade's top
/// notification): a "holo" header line with ⌃, then the title and the text,
/// and [action] (a notification button) under them as Android draws it: its
/// label in the accent ink, lined up with the text.
class _Card extends StatelessWidget {
  const _Card({super.key, required this.title, required this.text, this.expanded = false, this.action, this.expanderKey});

  final String title;
  final String text;
  final bool expanded;
  final String? action;
  final Key? expanderKey;

  @override
  Widget build(BuildContext context) {
    final icon = Container(
      width: 24,
      height: 24,
      decoration: const BoxDecoration(color: _iconCircle, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: const HoloLogo(size: 14, color: Colors.white),
    );
    final expander = Container(
      key: expanderKey,
      width: 24,
      height: 24,
      decoration: const BoxDecoration(color: _expander, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Icon(expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down, size: 18, color: _ink),
    );
    final lines = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, color: _ink, height: 1.35)),
        Text(text, maxLines: expanded ? 2 : 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: _inkMuted, height: 1.35)),
      ],
    );
    return Container(
      padding: EdgeInsets.fromLTRB(14, expanded ? 14 : 18, 12, expanded ? 16 : 18),
      decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(24)),
      child: expanded
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    icon,
                    const SizedBox(width: 12),
                    const Expanded(child: Text('holo', style: TextStyle(fontSize: 13, color: _inkMuted, height: 24 / 13))),
                    expander,
                  ],
                ),
                const SizedBox(height: 4),
                Padding(padding: const EdgeInsetsDirectional.only(start: 36, end: 4), child: lines),
                if (action != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 36, top: 12),
                    child: Text(
                      action!,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: _iconCircle, height: 20 / 14),
                    ),
                  ),
              ],
            )
          : Row(
              children: [
                icon,
                const SizedBox(width: 12),
                Expanded(child: lines),
                const SizedBox(width: 8),
                expander,
              ],
            ),
    );
  }
}
