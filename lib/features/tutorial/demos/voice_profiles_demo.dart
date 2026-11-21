// Help demo: save a speaker's voice to a voice profile from a transcript,
// then rename that speaker (D1, D3). One 14 s loop of every real step, as
// the design's hvLoop (v2-settings.js, HANDOFF §6.16):
// - The finger holds a Speaker B line: the transcript goes into select mode
//   with that line ticked, and the select bar shows "Save as voice clip ·
//   From Speaker B". It taps the second Speaker B line (2 lines selected),
//   then Save as voice clip.
// - The add-a-clip tray rises (trayOpen spring, over the strong scrim) on
//   "Keep the best part" (the real VoiceTrimmer: both passages, 17.0 s):
//   the finger drags the end handle in, 17.0 s → 8.0 s, then taps Next.
// - The tray's content cross-fades to "Save to" (back arrow, "Whose voice is
//   this 8 s clip?", the radio rows, Back / Save): the finger taps Sarah
//   ("14 s left", so 8 s fits; her row lights with a ✓ and Save turns on),
//   then Save.
// - The tray sinks and select mode ends. Then the rename question, as the
//   app asks it after a voice save (D3.1): "Rename Speaker B to Sarah?"
//   (Keep Speaker B / Rename) fades and scales in (.96 → 1) over its scrim.
//   The finger taps Rename.
// - The dialog goes, every Speaker B line and the chip read Sarah, and the
//   toast "Speaker B is now Sarah · Clip saved to Sarah" (with Undo) comes
//   in. A pause, then the page fades and it starts over.
// The one-time consent reminder before the first save is left out (D3
// note 26). Unlike the prototype, the second line keeps the app demo's
// longer text: the phone-width stage fits it.
// Reduced motion: the last frame, still (Sarah on the lines, the toast up),
// with the touch mark on the line that was held.
//
// Real widgets: the recording page chrome (DemoRecordingPage), SpeakerChip,
// EditableSegmentTile (in select mode), RecordingSelectBar, the tray's own
// chrome (DemoTray), VoiceTrimmer (its window and held handle driven by the
// demo clock), HoloPrimaryButton / HoloTonalButton, SpeakerAvatar, voiceSec,
// ConfirmDialog (embedded and centred, not pushed as a route, as the
// Speakers demo) and the app's toast (DemoToast). Drawn to match (private
// in add_clip_flow.dart): the Save to step's `_Opt` radio rows, `_OptList`
// bleed and `_Footer` (voice_profiles_demo_tray.dart).

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/glass_toasts.dart' show ToastKind;
import '../../../core/widgets/holo_icon.dart';
import '../../transcription/screens/recording_select_bar.dart';
import '../../transcription/widgets/editable_segment_tile.dart';
import '../../transcription/widgets/recording_trays.dart' show SpeakerAvatar;
import '../../transcription/widgets/transcript_states.dart' show HoloPrimaryButton, HoloTonalButton, orderedSpeakerColors;
import '../../transcription/widgets/waveform_scrubber.dart' show waveformBars;
import '../../voices/widgets/voice_bar.dart' show voiceSec;
import '../../voices/widgets/voice_trimmer.dart';
import 'chat_demo.dart' show DemoFind;
import 'demo_kit.dart';
import 'recording_page_demo.dart';

part 'voice_profiles_demo_tray.dart';

class VoiceProfilesDemo extends StatelessWidget {
  const VoiceProfilesDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: a finger holds a Speaker B line, taps a second one, then taps Save as voice clip. In Keep the '
      'best part it drags the end handle in, from 17.0 s to 8.0 s, and taps Next. In Save to it picks Sarah, '
      'who has 14 s left, and taps Save. holo asks Rename Speaker B to Sarah? The finger taps Rename, holo '
      'says Speaker B is now Sarah, and every Speaker B line reads Sarah.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: _StageState._period),
        keyFrame: _StageState._still,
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
  late final TabController _tabs = TabController(length: 3, vsync: this, initialIndex: 1);
  final _position = ValueNotifier(Duration.zero);
  final _line = GlobalKey();
  final _line2 = GlobalKey();
  final _bar = GlobalKey();
  final _handle = GlobalKey();
  final _next = GlobalKey();
  final _sarah = GlobalKey();
  final _save = GlobalKey();
  final _dialog = GlobalKey();

  static const _duration = Duration(minutes: 24, seconds: 12);
  static const _person = 'Sarah';
  static const _heldId = 2, _secondId = 4;
  static List<TranscriptSegment> _lines(String b) => [
        demoSegment(1, 'A', 'Mike', 4, 9, 'Let’s start with the launch date.'),
        // The two picked lines: 12 s + 5 s, the 17 s the trimmer opens on.
        demoSegment(_heldId, 'B', b, 9, 21, 'May 12 works if QA gets the full week.'),
        demoSegment(3, 'A', 'Mike', 21, 26, 'Good. Can you send the plan?'),
        demoSegment(_secondId, 'B', b, 26, 31, 'Sure, I’ll share it by Friday.'),
      ];
  static final _before = _lines('B');
  static final _after = _lines(_person);

  // Timeline (ms), as hvLoop.
  static const _period = 14000;
  static const _holdDown = 800.0, _holdB = 1300.0; // hold the line; select mode at the end
  static const _secondTap = 2050.0; // ticked on release
  static const _clipTap = 2850.0;
  static const _trayUp = _clipTap + 200;
  static const _dragA = 3850.0, _dragB = 4550.0; // the end handle, 17 s → 8 s
  static const _nextTap = 5100.0;
  static const _stepAt = _nextTap + 150; // Keep the best part → Save to
  static const _sarahTap = 5900.0; // Sarah's row lights, Save turns on
  static const _saveTap = 6550.0;
  static const _saved = _saveTap + 200; // the tray sinks, select mode ends
  static const _dialogIn = 7100.0;
  static const _renameTap = 8400.0;
  static const _renamed = _renameTap + 120; // the dialog goes
  static const _named = 8700.0; // Speaker B → Sarah, the toast
  static const _toastOut = 12600.0;
  static const _resetA = 13500.0, _resetB = 13750.0;

  /// Reduced motion: the end state, toast up.
  static const _still = 10000.0;

  static const _passages = 2;
  static const _clipMs = 17000, _keptMs = 8000;

  /// The window starts at the tabs' bottom edge: chips down to the select
  /// bar, the toasts and the tray (16 above the bottom), as the Speakers demo.
  static const _windowTop = DemoRecordingPage.tabsTop + DemoRecordingPage.tabsHeight;
  static final _view = DemoPhone.screen.height - _windowTop;

  static final _trayIn = SpringCurve(HoloMotion.trayOpen, const Duration(milliseconds: 520));
  static final _trayOut = SpringCurve(HoloMotion.trayClose, const Duration(milliseconds: 400));

  static bool _isClipButton(Widget w) => w is HoloTonalButton && w.label == 'Save as voice clip';
  static bool _isRename(Widget w) => w is Text && w.data == 'Rename';

  @override
  void dispose() {
    _tabs.dispose();
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock;
    final h = context.holo;

    final named = t.within(_named, _resetB);
    final lines = named ? _after : _before;
    final selecting = t.within(_holdB, _saved);
    final picked = {_heldId, if (t.after(_secondTap + 100)) _secondId};
    final colors = orderedSpeakerColors(context, _before);
    Color color(TranscriptSegment s) => colors[s.speakerId] ?? h.speakerColorAt(0);
    final page = t.ms < _resetA ? 1.0 : (t.ms < _resetB ? 1 - t.span(_resetA, _resetB) : t.span(_resetB, _resetB + 250));

    // The tray rises after Save as voice clip and sinks once saved.
    final trayY = t.ms < _saved ? 1 - t.span(_trayUp, _trayUp + 520, _trayIn) : t.span(_saved, _saved + 400, _trayOut);
    final trayScrim = t.ms < _saved
        ? t.span(_trayUp, _trayUp + HoloMotion.s.inMilliseconds)
        : 1 - t.span(_saved, _saved + HoloMotion.xs.inMilliseconds);
    // The rename question and its scrim: in over HoloMotion.s, out over .xs.
    final dialog = t.ms < _renamed
        ? t.span(_dialogIn, _dialogIn + HoloMotion.s.inMilliseconds)
        : 1 - t.span(_renamed, _renamed + HoloMotion.xs.inMilliseconds);
    final cut = t.span(_dragA, _dragB, HoloMotion.inOut); // 0 → 1: the window shrinks to 8 s
    final step = t.span(_stepAt, _stepAt + 180); // 0 trim, 1 save to
    final sarahPicked = t.span(_sarahTap, _sarahTap + 120);

    // A tap's finger: in at [from], over to [to], down at [at].
    FingerMove tap(DemoAnchor from, DemoAnchor to, double at) =>
        FingerMove(from: from, to: to, inA: at - 450, moveA: at - 400, moveB: at - 100, downA: at, outA: at + 200);
    DemoAnchor near(GlobalKey key, [Offset by = const Offset(20, 50)]) => DemoAnchor.key(key, nudge: by);

    return Stack(
      children: [
        DemoPhone(
          top: _windowTop,
          view: _view,
          child: Stack(
            children: [
              Opacity(
                opacity: page,
                child: DemoRecordingPage(
                  tabs: _tabs,
                  playing: false,
                  position: _position,
                  duration: _duration,
                  title: 'Launch plan',
                  body: DemoOverflow(
                    child: DemoTranscriptPanel(
                      chips: [demoChip(lines[0], color(lines[0])), demoChip(lines[1], color(lines[1]))],
                      lines: [
                        for (final s in lines)
                          KeyedSubtree(
                            key: switch (s.id) { _heldId => _line, _secondId => _line2, _ => null },
                            child: EditableSegmentTile(
                              key: ValueKey(s.id),
                              segment: s,
                              speakerColor: color(s),
                              editMode: false,
                              selectMode: selecting,
                              isSelected: selecting && picked.contains(s.id),
                              searchQuery: '',
                              onTapTimestamp: () {},
                              onLongPressSelect: () {},
                              onToggleSelect: () {},
                              onTextEdited: (_) {},
                              onSpeakerTap: () {},
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              // transcript_viewer_screen: the select bar floats while select
              // mode is on (no fade in the app).
              if (selecting)
                Positioned(
                  left: HoloSpace.screenSide,
                  right: HoloSpace.screenSide,
                  bottom: HoloSpace.s3,
                  child: KeyedSubtree(
                    key: _bar,
                    child: RecordingSelectBar(
                      count: picked.length,
                      total: lines.length,
                      onClose: () {},
                      onSelectAll: () {},
                      onCopy: () {},
                      clipFrom: 'Speaker B',
                      onSaveClip: (_) {},
                    ),
                  ),
                ),
              _Scrim(color: h.scrimStrong, t: trayScrim),
              // Stays mounted (invisible at rest) so the finger's anchors
              // read their keys while it fades out.
              Positioned(
                left: HoloSpace.s4,
                right: HoloSpace.s4,
                bottom: HoloSpace.s4,
                child: Visibility.maintain(
                  visible: trayY < 1,
                  child: FractionalTranslation(
                    // Its own height plus 48 below the stage, as MorphingTray.
                    translation: Offset(0, trayY * 1.25),
                    child: _AddClipTray(
                      step: step,
                      cut: cut,
                      held: t.within(_dragA - 50, _dragB + 50),
                      picked: sarahPicked,
                      handleKey: _handle,
                      nextKey: _next,
                      sarahKey: _sarah,
                      saveKey: _save,
                      speakerColor: color(_before[1]),
                      otherColor: color(_before[0]),
                    ),
                  ),
                ),
              ),
              _Scrim(color: h.scrim, t: dialog),
              Positioned.fill(
                child: Center(
                  child: Visibility.maintain(
                    visible: dialog > 0,
                    child: Opacity(
                      opacity: dialog.clamp(0.0, 1.0),
                      child: Transform.scale(
                        scale: .96 + .04 * dialog,
                        child: ConfirmDialog(
                          key: _dialog,
                          title: 'Rename Speaker B to $_person?',
                          message: 'Every Speaker B line in this transcript will show as $_person.',
                          confirmLabel: 'Rename',
                          cancelLabel: 'Keep Speaker B',
                          icon: HoloIcons.edit,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              DemoToastSlot(
                child: DemoToast(
                  message: 'Speaker B is now $_person',
                  sub: 'Clip saved to $_person',
                  kind: ToastKind.success,
                  undo: true,
                  ring: 1 - t.span(_named + 100, _named + 5100, Curves.linear),
                  clock: t,
                  inAt: _named,
                  outAt: _toastOut,
                ),
              ),
            ],
          ),
        ),
        Positioned.fill(
          child: DemoFingerLayer(
            clock: t,
            moves: [
              if (t.still)
                // The still frame marks where it all starts: the held line.
                FingerMove(from: DemoAnchor.key(_line), inA: 0, moveA: 0, moveB: 0, downA: 0, outA: _period.toDouble())
              else ...[
                FingerMove(
                  from: DemoAnchor.key(_line, nudge: const Offset(40, 60)),
                  to: DemoAnchor.key(_line, nudge: const Offset(30, 0)),
                  inA: 300,
                  moveA: 350,
                  moveB: 700,
                  downA: _holdDown,
                  holdB: _holdB,
                  outA: _holdB + 150,
                ),
                tap(near(_line2, const Offset(30, 50)), DemoAnchor.key(_line2), _secondTap),
                tap(DemoFind(_bar, _isClipButton, nudge: const Offset(20, 50)), DemoFind(_bar, _isClipButton), _clipTap),
                FingerMove(
                  from: DemoAnchor.key(_handle, nudge: const Offset(30, 50)),
                  to: DemoAnchor.key(_handle),
                  inA: _dragA - 500,
                  moveA: _dragA - 450,
                  moveB: _dragA - 150,
                  downA: _dragA - 50,
                  holdB: _dragA,
                  // The anchor rides on the handle as it moves in.
                  dragTo: DemoAnchor.key(_handle),
                  dragA: _dragA,
                  dragB: _dragB,
                  outA: _dragB + 100,
                ),
                tap(near(_next), DemoAnchor.key(_next), _nextTap),
                tap(near(_sarah, const Offset(30, 50)), DemoAnchor.key(_sarah), _sarahTap),
                tap(near(_save), DemoAnchor.key(_save), _saveTap),
                FingerMove(
                  from: DemoFind(_dialog, _isRename, nudge: const Offset(-30, 60)),
                  to: DemoFind(_dialog, _isRename),
                  inA: _renameTap - 700,
                  moveA: _renameTap - 650,
                  moveB: _renameTap - 150,
                  downA: _renameTap,
                  outA: _renameTap + 250,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A route's barrier: [color] at [t].
class _Scrim extends StatelessWidget {
  const _Scrim({required this.color, required this.t});
  final Color color;
  final double t;

  @override
  Widget build(BuildContext context) {
    if (t <= 0) return const SizedBox.shrink();
    return Positioned.fill(child: ColoredBox(color: color.withValues(alpha: color.a * t.clamp(0.0, 1.0))));
  }
}
