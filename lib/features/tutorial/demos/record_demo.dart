// Help demo: tap Record and the recorder opens as the app opens it: the
// Record pill's gradient grows into the half-height sheet (RecorderGhost,
// 400 ms), the sheet fades in under it and its content after; the timer
// runs; Stop & save sinks the sheet while the gradient shrinks back into the
// pill (300 ms); the new recording is on top of Home and "Saved to Default"
// shows with Open. Auto-transcribe is off by default, so the row says Not
// transcribed and the toast has no "· transcribing".
//
// Real widgets: Home as [DemoHome] lays it out (with the Record pill's
// RecordPillBody), RecorderGhost with RecordPillFace, HoloPanelSurface with
// the sheet's strong glass, HoloGrabHandle, RecorderHeader,
// RecorderTitleField, OrbRing (small: the phone is under 800 dp tall) with
// RecorderOrb, RollingTicker with recorderClock, the status line's
// recorderStatusText, RecorderControls, the toast ([DemoToast]). Layout from
// RecordingScreen.build (same tokens): the sheet's top at 30 % of the
// screen, the 28 dp handle box, the content centred between the header and
// the controls (16 / 12 / 16 / 8 dp padding). Stand-ins: the SpringSheet
// route itself (its open and sink are drawn from the clock: one clock per
// page) and the free-space part of the status line (no storage lookup).
// Shown: the phone zoomed out to the sheet's 478 dp ([DemoPhone.view]).

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloGrabHandle, HoloPanelSurface;
import '../../../core/widgets/glass_toasts.dart' show ToastKind;
import '../../../core/widgets/orb_ring_painter.dart';
import '../../../core/widgets/rolling_ticker.dart';
import '../../home/widgets/record_dock.dart' show RecordPillFace;
import '../../recording/widgets/recorder_controls.dart';
import '../../recording/widgets/recorder_format.dart';
import '../../recording/widgets/recorder_ghost.dart';
import '../../recording/widgets/recorder_header.dart';
import '../../recording/widgets/recorder_orb.dart';
import '../../recording/widgets/recorder_title_field.dart';
import 'demo_home.dart';
import 'demo_kit.dart';

class RecordDemo extends StatelessWidget {
  const RecordDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: a finger taps Record and the recorder rises out of the button. The timer runs, the finger taps '
      'Stop & save, the recorder shrinks back into the button, and the new recording appears at the top of the list.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: 8600),
        keyFrame: 4100,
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

class _StageState extends State<_Stage> with TickerProviderStateMixin {
  // Never fed: the level ring and the orb stay at rest. Made in initState:
  // a lazy first touch in dispose() would make a ticker on a dead element.
  late final RecorderLevel _level;
  final _pill = GlobalKey();
  final _stop = GlobalKey();

  static final _rows = <DemoHomeRow>[
    (demoRecording('r1', 'Weekly sync', minutes: 32), demoTranscript('r1', 'Launch moves to May 12 so QA gets a full week.')),
    (demoRecording('r2', 'Call with Sam', minutes: 9, hour: 8), demoTranscript('r2', 'Sam can start the design review on Monday.')),
    (demoRecording('r3', 'Lecture: memory', minutes: 47, daysAgo: 1), demoTranscript('r3', 'Sleep moves new memories into long-term storage.')),
  ];

  // What Stop & save leaves on Home: today's default title, 3 seconds long.
  static final _saved = () {
    final r = demoRecording('r-new', '', minutes: 0, hour: 10);
    return r.copyWith(title: recorderDefaultTitle(r.createdAt), durationMs: 3000, isTranscribed: false);
  }();

  static const _folder = 'Default';

  // The recorder's half detent (RecordingScreen `_halfDetent`).
  static const _half = 0.7;
  static const _view = 683 * _half;

  // Timeline (ms). The tap lands at _open; Stop & save at _stop.
  static const _open = 1000.0, _stopAt = 4200.0;
  static final _openMs = RecorderGhost.openDuration.inMilliseconds;
  static final _closeMs = RecorderGhost.closeDuration.inMilliseconds;

  @override
  void initState() {
    super.initState();
    _level = RecorderLevel(vsync: this);
  }

  @override
  void dispose() {
    _level.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock;
    final h = context.holo;
    const screen = DemoPhone.screen;

    final open = t.span(_open, _open + _openMs, Curves.linear);
    final close = t.span(_stopAt, _stopAt + _closeMs, Curves.linear);
    final opened = t.after(_open);
    final closing = t.after(_stopAt);
    final gone = t.after(_stopAt + _closeMs);
    final sheetOn = opened && !gone;

    // The pill: pressed by the tap, gone while the recorder is up (opacity
    // over 220 ms, scale .92 over 300), back 240 ms after Stop.
    final pillPress = t.pulse(850, 940, 940, _open);
    final hideOut = t.span(_open, _open + 220, HoloMotion.out);
    final backIn = t.span(_stopAt + 240, _stopAt + 240 + 220, HoloMotion.out);
    final pillShown = !opened ? 1.0 : (closing ? backIn : 1 - hideOut);
    final pillScale = !opened ? 1.0 : (closing ? t.span(_stopAt + 240, _stopAt + 540, HoloMotion.out) : 1 - t.span(_open, _open + 300, HoloMotion.out));

    // The sheet fades in under the growing ghost, its content after; Stop
    // sinks it 72 dp and fades it.
    final reveal = closing ? 1 - HoloMotion.out.transform(close) : RecorderGhost.sheetReveal.transform(open);
    final content = closing ? 1.0 : RecorderGhost.contentReveal.transform(open);
    final sink = closing ? 72 * HoloMotion.out.transform(close) : 0.0;

    final seconds = !opened ? 0 : ((t.ms - _open) / 1000).floor().clamp(0, 3);
    final reset = t.ms >= 8250;
    final fade = 1 - t.pulse(7900, 8250, 8250, 8600);

    final pillBox = _pill.currentContext?.findRenderObject() as RenderBox?;
    final pillW = pillBox != null && pillBox.hasSize ? pillBox.size.width : 140.0;
    final pillRect = Rect.fromCenter(center: Offset(screen.width / 2, screen.height - HoloSpace.s5 - 28), width: pillW, height: 56);
    final sheetRect = Rect.fromLTWH(0, screen.height * (1 - _half), screen.width, screen.height * _half);

    final saved = gone && !reset;
    final rows = [if (saved) (_saved, null), ..._rows];

    final phone = Stack(
      children: [
        Positioned.fill(
          child: Opacity(
            opacity: fade,
            child: DemoHome(
              rows: rows,
              pillKey: _pill,
              pillShown: pillShown.clamp(0.0, 1.0),
              pillScale: pillScale,
              pillPress: pillPress,
              flowPhase: t.ms / 8000,
            ),
          ),
        ),
        if (sheetOn) ...[
          Positioned.fill(child: ColoredBox(color: h.scrim.withValues(alpha: h.scrim.a * reveal))),
          Positioned.fromRect(
            rect: sheetRect.translate(0, sink),
            child: Opacity(
              opacity: reveal,
              child: _Sheet(level: _level, seconds: seconds, folder: _folder, stopKey: _stop, content: content),
            ),
          ),
        ],
        if (opened && !t.after(_open + _openMs))
          RecorderGhost(
            progress: AlwaysStoppedAnimation(open),
            from: pillRect,
            to: sheetRect,
            closing: false,
            originFace: const RecordPillFace(),
          ),
        if (closing && !gone)
          RecorderGhost(
            progress: AlwaysStoppedAnimation(close),
            from: sheetRect,
            to: pillRect,
            closing: true,
          ),
        // Toasts sit above the Record pill and grow out of it: this one
        // once the ghost has landed in the pill (300 ms after Stop & save).
        Positioned(
          left: HoloSpace.s4,
          right: HoloSpace.s4,
          bottom: demoHomeToastBottom,
          child: Center(
            child: DemoToast(
              message: recorderSavedMessage(_folder, transcribing: false),
              kind: ToastKind.success,
              action: 'Open',
              ring: 1 - t.span(_stopAt + 300, 7600, Curves.linear),
              clock: t,
              inAt: _stopAt + 300,
              outAt: 7500,
              origin: _pill,
            ),
          ),
        ),
      ],
    );

    return Stack(
      children: [
        Positioned.fill(child: DemoPhone(top: screen.height - _view, view: _view, child: phone)),
        Positioned.fill(
          child: DemoFingerLayer(
            clock: t,
            moves: [
              FingerMove(
                from: DemoAnchor.key(_pill, nudge: const Offset(50, 70)),
                to: DemoAnchor.key(_pill),
                inA: 250,
                moveA: 350,
                moveB: 780,
                downA: 850,
                outA: 1100,
              ),
              FingerMove(
                from: DemoAnchor.key(_stop, nudge: const Offset(24, 80)),
                to: DemoAnchor.key(_stop),
                inA: 3450,
                moveA: 3550,
                moveB: 4000,
                downA: 4100,
                outA: 4350,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The recorder sheet at its half detent, as RecordingScreen lays it out:
/// the strong glass panel (24 dp top corners, floating shadow), the 28 dp
/// handle box and header, the content centred in what is left, and the
/// controls at the bottom. [content] is the content's fade-in
/// (RecorderGhost.contentReveal).
class _Sheet extends StatelessWidget {
  const _Sheet({
    required this.level,
    required this.seconds,
    required this.folder,
    required this.stopKey,
    required this.content,
  });

  final RecorderLevel level;
  final int seconds;
  final String folder;
  final GlobalKey stopKey;
  final double content;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final mq = MediaQuery.of(context);
    // `#recorder .rec-time { font-size: clamp(44px, 13vw, 54px) }`.
    final size = (mq.size.width * 0.13).clamp(44.0, 54.0);
    final timerStyle = HoloType.tabular(h.textStyles.timer).copyWith(fontSize: size, letterSpacing: -0.02 * size);
    final d = Duration(seconds: seconds);
    final solid = h.solidGlass;
    return HoloPanelSurface(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(HoloRadius.sheet)),
      fill: solid ? h.background : h.glass.fillStrong,
      blurSigma: solid ? 0 : h.glass.blurStrong,
      shadow: h.shadowFloating,
      child: Opacity(
        opacity: content.clamp(0.0, 1.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 28, child: Center(child: HoloGrabHandle(top: 0))),
            RecorderHeader(
              paused: false,
              folder: folder,
              folders: const ['Default', 'Work', 'Ideas'],
              onFolderChanged: (_) {},
              expanded: false,
              onToggleSize: () {},
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s5),
                  // Shrinks only if large text needs it (the app scrolls).
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: mq.size.width - 2 * HoloSpace.s5,
                          child: Center(child: RecorderTitleField(initialTitle: recorderDefaultTitle(_StageState._saved.createdAt), onChanged: (_) {})),
                        ),
                        const SizedBox(height: HoloSpace.s3),
                        OrbRing(
                          level: level,
                          orbDiameter: OrbRing.orbSmall,
                          gap: OrbRing.gapSmall,
                          barLength: OrbRing.barLengthSmall,
                          child: const RecorderOrb(paused: false),
                        ),
                        const SizedBox(height: HoloSpace.s3),
                        RollingTicker(recorderClock(d), style: timerStyle, duration: HoloMotion.s, semanticsLabel: recorderSpokenClock(d)),
                        const SizedBox(height: HoloSpace.s1),
                        Text(
                          recorderStatusText(paused: false),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: h.textStyles.secondary.copyWith(color: h.text),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s3, HoloSpace.s5, HoloSpace.s2),
              child: Stack(
                children: [
                  RecorderControls(
                    level: level,
                    paused: false,
                    enabled: true,
                    onDiscard: () {},
                    onPause: () {},
                    onStop: () {},
                  ),
                  // An empty twin of the three columns: its last cell is the
                  // Stop & save disc's 84 dp box (mirrors in RTL).
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: 84,
                    child: Row(
                      children: [
                        const Spacer(),
                        const Spacer(),
                        Expanded(child: SizedBox.expand(key: stopKey)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
