// Help demo: hold a speaker's name to hear them (D24), then rename Speaker B
// to Ben and merge the two (D23).
//
// The stage shows the recording page scrolled past its header, on the
// Transcript tab (see recording_page_demo.dart). The flow runs from the
// speaker chips (172 dp) to the toasts and the tray at the bottom of the
// phone, more than the 435 dp window, so the stage shows the phone from the
// tabs' bottom edge (164 dp) to its bottom, a little smaller (DemoPhone
// view). The mini-player sits above that window. As the real page:
// - Hold Ben's chip: the clip is VoicePreview.clipFor (Ben's longest line
//   from its start, 5 s): the mini-player plays it (pause icon, time runs),
//   that line takes the now-playing tint, Ben's chip and names light up with
//   the pulsing dot, and the toast says "Playing Ben · 5 s". After the clip
//   the player pauses and goes back to where it was.
// - Tap Speaker B: the rename tray rises from below (trayOpen spring) over
//   the strong scrim with "Speaker B" selected (an unnamed speaker's field
//   reads as its chip, never a bare "B"); "Ben" is typed over it.
// - Save: the tray sinks and its scrim lifts (160 ms); a beat later the
//   "Same person?" dialog fades and scales in (.96 → 1, 220 ms) over its
//   own scrim.
// - Merge: the dialog goes (160 ms); once saved, Speaker B's chip is gone
//   and B's line has joined Ben's (TranscriptTurns: ≤ 1.5 s apart), with
//   the "merged" toast and its Undo ring.
//
// Real widgets: the page chrome, SpeakerChip (with VoicePlayingDot) in
// SpeakerChipRow, TranscriptToolsRow, EditableSegmentTile lines, ConfirmDialog
// with the app's copy (embedded and centred, not pushed as a route), the
// tray's own chrome (DemoTray: MorphingTrayPanel, MorphingTrayHeader, its
// body padding), TrayButton, and the app's toast (DemoToast, moving
// as the host moves it). Stand-ins: the
// rename field (the real one is an autofocused TextField inside a
// MorphingTray route; this draws its focused look and the typing), the
// tray's "Save voice to a profile" row (recording_trays' private
// _SaveVoiceRow, drawn the same) and no
// keyboard (on a phone the tray rides above it; the short stage has no room
// for both).

import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/glass_toasts.dart' show ToastKind;
import '../../../core/widgets/holo_icon.dart';
import '../../home/widgets/tray_pieces.dart' show TrayButton;
import '../../transcription/services/voice_preview.dart';
import '../../transcription/widgets/transcript_states.dart' show orderedSpeakerColors;
import '../../transcription/widgets/transcript_tab.dart' show segmentIndexAt;
import 'demo_kit.dart';
import 'recording_page_demo.dart';

class SpeakersDemo extends StatelessWidget {
  const SpeakersDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: a finger holds the name Ben and a 5-second clip plays. Then it renames Speaker B to Ben, '
      'holo asks Same person?, and Merge makes them one speaker.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: 13800),
        keyFrame: _StageState._mergeTap,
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
  final _previewing = ValueNotifier<String?>(null);
  final _chipBen = GlobalKey();
  final _chipB = GlobalKey();
  final _save = GlobalKey();
  final _dialog = GlobalKey();

  static const _duration = Duration(minutes: 18, seconds: 5);
  static final _lines = [
    demoSegment(1, 'A', 'Ben', 4, 11, 'Let’s go through the budget first.'),
    demoSegment(2, 'B', 'B', 11, 17, 'Sorry, my mic cut out.'),
    demoSegment(3, 'A', 'Ben', 20, 26, 'No problem. Travel is the big one.'),
  ];
  // After the merge B's line has joined Ben's (they touch); the third line
  // starts 3 s later, so it stays its own.
  static final _merged = [
    demoSegment(1, 'A', 'Ben', 4, 17, 'Let’s go through the budget first. Sorry, my mic cut out.'),
    _lines[2],
  ];
  static final _clip = VoicePreview.clipFor(_lines, 'A')!;
  static final _clipMs = (_clip.endMs - _clip.startMs).toDouble();

  static const _typed = 'Ben';
  static const _confirmLabel = 'Merge';

  // Timeline (ms).
  static const _holdA = 500.0, _holdB = 1100.0; // hold Ben; the clip starts
  static double get _previewEnd => _holdB + _clipMs;
  static const _chipTap = 6800.0; // tap Speaker B (lifts at +120)
  static const _typeA = 7700.0; // "Ben", a letter every 200 ms
  static const _saveTap = 8600.0;
  static const _dialogIn = _saveTap + 120 + 300;
  static const _mergeTap = 10200.0;
  static const _mergedAt = 10750.0; // saved: the lines join, the toast comes
  static const _resetA = 13000.0, _resetB = 13250.0;

  /// The window starts at the tabs' bottom edge: chips (172 dp on the
  /// phone) down to the toasts and the tray (16 above the bottom).
  static const _windowTop = DemoRecordingPage.tabsTop + DemoRecordingPage.tabsHeight;
  static final _view = DemoPhone.screen.height - _windowTop;

  static final _trayIn = SpringCurve(HoloMotion.trayOpen, const Duration(milliseconds: 520));
  static final _trayOut = SpringCurve(HoloMotion.trayClose, const Duration(milliseconds: 400));

  @override
  void dispose() {
    _tabs.dispose();
    _position.dispose();
    _previewing.dispose();
    super.dispose();
  }

  /// The centre of [_confirmLabel]'s dialog button (confirm_dialog's
  /// `_DialogButton`: 20 side padding, 64 minimum, 14/600), from the
  /// dialog's bottom end corner (24 padding).
  DemoAnchor _confirm(BuildContext context, {Offset by = Offset.zero}) {
    final h = context.holo;
    final p = TextPainter(
      text: TextSpan(text: _confirmLabel, style: h.textStyles.button.copyWith(fontSize: HoloFontSize.sm)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final w = (p.width + 2 * HoloSpace.s5).clamp(64.0, double.infinity);
    p.dispose();
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return DemoAnchor.key(
      _dialog,
      align: rtl ? Alignment.bottomLeft : Alignment.bottomRight,
      // Phone dp → stage px, then the finger's own offset.
      nudge: Offset(-(HoloSpace.s6 + w / 2), -(HoloSpace.s6 + HoloSpace.touchTarget / 2)) * DemoPhone.scaleFor(_view) + by,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock;
    final h = context.holo;

    final previewing = t.within(_holdB, _previewEnd);
    _previewing.value = previewing ? 'A' : null;
    _position.value = previewing ? Duration(milliseconds: _clip.startMs + (t.ms - _holdB).round()) : Duration.zero;
    final merged = t.within(_mergedAt, _resetB);
    final lines = merged ? _merged : _lines;
    final now = segmentIndexAt(lines, _position.value.inMilliseconds);
    final colors = orderedSpeakerColors(context, _lines);
    Color color(TranscriptSegment s) => colors[s.speakerId] ?? h.speakerColorAt(0);
    final page = t.ms < _resetA ? 1.0 : (t.ms < _resetB ? 1 - t.span(_resetA, _resetB) : t.span(_resetB, _resetB + 250));

    // The tray: rises with its scrim after the chip tap, sinks after Save.
    final saveUp = _saveTap + 120;
    final trayY = t.ms < saveUp ? 1 - t.span(_chipTap + 120, _chipTap + 640, _trayIn) : t.span(saveUp, saveUp + 400, _trayOut);
    final trayScrim = t.ms < saveUp
        ? t.span(_chipTap + 120, _chipTap + 120 + HoloMotion.s.inMilliseconds)
        : 1 - t.span(saveUp, saveUp + HoloMotion.xs.inMilliseconds);
    // The dialog and its scrim: in over HoloMotion.s, out over .xs.
    final mergeUp = _mergeTap + 120;
    final dialog = t.ms < mergeUp
        ? t.span(_dialogIn, _dialogIn + HoloMotion.s.inMilliseconds)
        : 1 - t.span(mergeUp, mergeUp + HoloMotion.xs.inMilliseconds);

    // The field: "Speaker B" selected as the tray opens, then "Ben" typed over it.
    final selected = t.ms < _typeA;
    final typed = selected ? 'Speaker B' : _typed.substring(0, (1 + (t.ms - _typeA) ~/ 200).clamp(1, _typed.length));

    return Stack(
      children: [
        // Everything happens between the speaker chips and the bottom of the
        // screen (the tray, the toasts), more than the stage's window: the
        // stage shows that whole slice of the phone, a little smaller.
        DemoPhone(
          top: _windowTop,
          view: _view,
          child: Stack(
            children: [
              Opacity(
                opacity: page,
                child: DemoRecordingPage(
                  tabs: _tabs,
                  playing: previewing,
                  position: _position,
                  duration: _duration,
                  body: DemoOverflow(
                    child: DemoTranscriptPanel(
                      chips: [
                        demoChip(_lines[0], color(_lines[0]), key: _chipBen, previewing: _previewing),
                        if (!merged) demoChip(_lines[1], color(_lines[1]), key: _chipB, previewing: _previewing),
                      ],
                      lines: [
                        for (final (i, s) in lines.indexed)
                          demoLine(s, color(s), key: ValueKey(s.id), nowPlaying: i == now, playing: previewing, previewing: _previewing),
                      ],
                    ),
                  ),
                ),
              ),
              DemoToastSlot(
                child: DemoToast(
                  message: 'Playing ${TranscriptContext.displayName(_lines[0])} · ${(_clipMs / 1000).round().clamp(1, 5)} s',
                  kind: ToastKind.success,
                  clock: t,
                  inAt: _holdB + 50,
                  outAt: _holdB + 3300,
                ),
              ),
              _Scrim(color: h.scrimStrong, t: trayScrim),
              // The tray and the dialog stay mounted (invisible at 0): the
              // finger's anchors read their keys while it fades out.
              Positioned(
                left: HoloSpace.s4,
                right: HoloSpace.s4,
                bottom: HoloSpace.s4,
                child: Visibility.maintain(
                  visible: trayY < 1,
                  child: FractionalTranslation(
                    // Its own height plus 48 below the stage, as MorphingTray.
                    translation: Offset(0, trayY * 1.25),
                    child: _RenameTray(text: typed, selected: selected, saveKey: _save),
                  ),
                ),
              ),
              _Scrim(color: h.scrim, t: dialog),
              Positioned.fill(
                child: Center(
                  child: Opacity(
                    opacity: dialog.clamp(0.0, 1.0),
                    child: Transform.scale(
                      scale: .96 + .04 * dialog,
                      child: ConfirmDialog(
                        key: _dialog,
                        title: 'Same person?',
                        message: '“Ben” is already a speaker here. Merge Speaker B into Ben so the transcript shows one person?',
                        confirmLabel: _confirmLabel,
                        cancelLabel: 'Keep separate',
                        icon: HoloIcons.merge,
                      ),
                    ),
                  ),
                ),
              ),
              DemoToastSlot(
                child: DemoToast(
                  message: 'Speaker B merged into Ben',
                  sub: 'One person in this transcript now',
                  kind: ToastKind.success,
                  undo: true,
                  ring: 1 - t.span(_mergedAt + 100, _mergedAt + 5100, Curves.linear),
                  clock: t,
                  inAt: _mergedAt + 50,
                  outAt: _resetA - 200,
                ),
              ),
            ],
          ),
        ),
        Positioned.fill(
          child: DemoFingerLayer(
            clock: t,
            moves: [
              FingerMove(
                from: DemoAnchor.key(_chipBen, nudge: const Offset(30, 70)),
                to: DemoAnchor.key(_chipBen),
                inA: 0,
                moveA: 50,
                moveB: 400,
                downA: _holdA,
                holdB: _holdB,
                outA: _holdB + 200,
              ),
              FingerMove(
                from: DemoAnchor.key(_chipB, nudge: const Offset(20, 70)),
                to: DemoAnchor.key(_chipB),
                inA: _chipTap - 500,
                moveA: _chipTap - 450,
                moveB: _chipTap - 100,
                downA: _chipTap,
                outA: _chipTap + 250,
              ),
              FingerMove(
                from: DemoAnchor.key(_save, nudge: const Offset(40, -40)),
                to: DemoAnchor.key(_save),
                inA: _saveTap - 450,
                moveA: _saveTap - 400,
                moveB: _saveTap - 100,
                downA: _saveTap,
                outA: _saveTap + 250,
              ),
              FingerMove(
                from: _confirm(context, by: const Offset(-30, 60)),
                to: _confirm(context),
                inA: _mergeTap - 600,
                moveA: _mergeTap - 550,
                moveB: _mergeTap - 150,
                downA: _mergeTap,
                outA: _mergeTap + 300,
              ),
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

/// showSpeakerRenameTray's TrayRenameStep ("Name" over the focused field, help
/// line, the "Save voice to a profile" row, Cancel · Save), inside the tray's own chrome ([DemoTray], "Rename speaker"). The field is
/// drawn, not a TextField: [text], all [selected] or with the caret after
/// it, at the app's input theme (56 dp, 16 inside, 1.5 accent border when
/// focused).
class _RenameTray extends StatelessWidget {
  const _RenameTray({required this.text, required this.selected, required this.saveKey});
  final String text;
  final bool selected;
  final GlobalKey saveKey;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return DemoTray(
      title: 'Rename speaker',
      body: Padding(
        // trayBody's own padding, inside the tray body's.
        padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s2, HoloSpace.s4, HoloSpace.s4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Name', style: type.caption.copyWith(color: h.textMuted)),
            const SizedBox(height: 6),
            Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
              decoration: BoxDecoration(
                color: h.surface,
                borderRadius: BorderRadius.circular(HoloRadius.control),
                border: Border.all(color: h.accentText, width: 1.5),
              ),
              alignment: AlignmentDirectional.centerStart,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    color: selected ? h.highlight : null,
                    child: Text(text, style: type.body),
                  ),
                  if (!selected) Container(width: 2, height: 22, margin: const EdgeInsetsDirectional.only(start: 1), color: h.accentText),
                ],
              ),
            ),
            const SizedBox(height: HoloSpace.s2),
            Text('Used everywhere in this recording.', style: type.caption),
            // _SaveVoiceRow, for a speaker with no voice profile match.
            Padding(
              padding: const EdgeInsets.only(top: HoloSpace.s3),
              child: Container(
                constraints: const BoxConstraints(minHeight: 52),
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
                child: Row(
                  children: [
                    HoloIcon(HoloIcons.voiceMark, size: 22, color: h.accentInk),
                    const SizedBox(width: HoloSpace.s3),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Save voice to a profile', style: type.body.copyWith(fontWeight: FontWeight.w500)),
                          Text('Pick part of their lines, so holo can name them next time', style: type.caption.copyWith(color: h.textSubtle)),
                        ],
                      ),
                    ),
                    const SizedBox(width: HoloSpace.s2),
                    HoloIcon(HoloIcons.chevRight, size: 20, color: h.textSubtle),
                  ],
                ),
              ),
            ),
            const SizedBox(height: HoloSpace.s4),
            Row(
              children: [
                TrayButton.tonal(label: 'Cancel', onTap: () {}),
                const SizedBox(width: HoloSpace.s2),
                TrayButton.primary(key: saveKey, label: 'Save', onTap: () {}),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
