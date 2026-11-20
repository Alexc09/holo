// Help demo: save a speaker's voice to a voice profile from a transcript
// (D1). One 9 s loop, as the design's hvLoop (v2-settings.js):
// - The finger holds a Speaker B line: the transcript goes into select mode
//   with that line ticked.
// - The add-a-clip tray rises (trayOpen spring, over the strong scrim) on
//   "Keep the best part" (the real VoiceTrimmer, as in the app: the 12.0 s
//   readout over the wave, two handles): the finger drags the end handle
//   in, 12.0 s → 8.0 s, then taps Next.
// - The tray's content cross-fades to "Save to" (back arrow, "Whose voice is
//   this 8 s clip?", the radio rows, Back / Save): the finger taps Sarah
//   ("14 s left", so 8 s fits; her row lights with a ✓ and Save turns on),
//   then Save.
// - The tray sinks, select mode ends, the toast "Clip saved to Sarah ·
//   Speaker B is now Sarah" (with Undo) comes in, and Speaker B's chip and
//   lines become Sarah. A pause, then the page fades and it starts over.
// Reduced motion: the end state as a still (Sarah on the lines, the toast),
// with the touch mark on the line that was held.
//
// Real widgets: the recording page chrome (DemoRecordingPage), SpeakerChip,
// EditableSegmentTile (in select mode), the tray's own chrome (DemoTray),
// VoiceTrimmer (its window and held handle driven by the demo clock),
// HoloPrimaryButton / HoloTonalButton, SpeakerAvatar, voiceSec and the app's
// toast (DemoToast). Drawn to match (private in add_clip_flow.dart): the
// Save to step's `_Opt` radio rows, `_OptList` bleed and `_Footer`.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/glass_toasts.dart' show ToastKind;
import '../../../core/widgets/holo_icon.dart';
import '../../transcription/widgets/editable_segment_tile.dart';
import '../../transcription/widgets/recording_trays.dart' show SpeakerAvatar;
import '../../transcription/widgets/transcript_states.dart' show HoloPrimaryButton, HoloTonalButton, orderedSpeakerColors;
import '../../transcription/widgets/waveform_scrubber.dart' show waveformBars;
import '../../voices/widgets/voice_bar.dart' show voiceSec;
import '../../voices/widgets/voice_trimmer.dart';
import 'demo_kit.dart';
import 'recording_page_demo.dart';

class VoiceProfilesDemo extends StatelessWidget {
  const VoiceProfilesDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: a finger holds a Speaker B line. In Keep the best part it drags the end handle in, from '
      '12.0 s to 8.0 s, and taps Next. In Save to it picks Sarah, who has 14 s left, and taps Save. '
      'holo says Clip saved to Sarah, and Speaker B becomes Sarah.';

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
  final _handle = GlobalKey();
  final _next = GlobalKey();
  final _sarah = GlobalKey();
  final _save = GlobalKey();

  static const _duration = Duration(minutes: 24, seconds: 12);
  static const _person = 'Sarah';
  static List<TranscriptSegment> _lines(String b) => [
        demoSegment(1, 'A', 'Mike', 4, 9, 'Let’s start with the launch date.'),
        // The held line is the 12 s passage the trimmer opens on.
        demoSegment(2, 'B', b, 9, 21, 'May 12 works if QA gets the full week.'),
        demoSegment(3, 'A', 'Mike', 21, 26, 'Good. Can you send the plan?'),
        demoSegment(4, 'B', b, 26, 31, 'Sure, I’ll share it by Friday.'),
      ];
  static final _before = _lines('B');
  static final _after = _lines(_person);

  // Timeline (ms).
  static const _period = 9500;
  static const _holdDown = 800.0, _holdB = 1300.0; // hold the line; select mode at the end
  static const _trayUp = 1450.0;
  static const _dragA = 2500.0, _dragB = 3200.0; // the right handle, 12 s → 8 s
  static const _nextTap = 3800.0;
  static const _stepAt = _nextTap + 120; // Keep the best part → Save to
  static const _sarahTap = 4700.0; // Sarah's row lights, Save turns on
  static const _saveTap = 5400.0;
  static const _saved = _saveTap + 200; // the tray sinks, select mode ends
  static const _named = _saved + 250; // Speaker B → Sarah
  static const _toastOut = 8700.0;
  static const _resetA = 9000.0, _resetB = 9250.0;

  /// Reduced motion: the end state, toast up.
  static const _still = 6500.0;

  static const _clipMs = 12000, _keptMs = 8000;

  /// The window starts at the tabs' bottom edge: chips down to the toasts
  /// and the tray (16 above the bottom), as the Speakers demo.
  static const _windowTop = DemoRecordingPage.tabsTop + DemoRecordingPage.tabsHeight;
  static final _view = DemoPhone.screen.height - _windowTop;

  static final _trayIn = SpringCurve(HoloMotion.trayOpen, const Duration(milliseconds: 520));
  static final _trayOut = SpringCurve(HoloMotion.trayClose, const Duration(milliseconds: 400));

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
    final colors = orderedSpeakerColors(context, _before);
    Color color(TranscriptSegment s) => colors[s.speakerId] ?? h.speakerColorAt(0);
    final page = t.ms < _resetA ? 1.0 : (t.ms < _resetB ? 1 - t.span(_resetA, _resetB) : t.span(_resetB, _resetB + 250));

    // The tray rises after the hold and sinks once Sarah is tapped.
    final trayY = t.ms < _saved ? 1 - t.span(_trayUp, _trayUp + 520, _trayIn) : t.span(_saved, _saved + 400, _trayOut);
    final scrim = t.ms < _saved
        ? t.span(_trayUp, _trayUp + HoloMotion.s.inMilliseconds)
        : 1 - t.span(_saved, _saved + HoloMotion.xs.inMilliseconds);
    final cut = t.span(_dragA, _dragB, HoloMotion.inOut); // 0 → 1: the window shrinks to 8 s
    final step = t.span(_stepAt, _stepAt + 180); // 0 trim, 1 save to
    final picked = t.span(_sarahTap, _sarahTap + 120);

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
                            key: s.id == 2 ? _line : null,
                            child: EditableSegmentTile(
                              key: ValueKey(s.id),
                              segment: s,
                              speakerColor: color(s),
                              editMode: false,
                              selectMode: selecting,
                              isSelected: selecting && s.id == 2,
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
              _Scrim(color: h.scrimStrong, t: scrim),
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
                      picked: picked,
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
              DemoToastSlot(
                child: DemoToast(
                  message: 'Clip saved to $_person',
                  sub: 'Speaker B is now $_person',
                  kind: ToastKind.success,
                  undo: true,
                  ring: 1 - t.span(_saved + 200, _saved + 5200, Curves.linear),
                  clock: t,
                  inAt: _saved + 100,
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
                FingerMove(
                  from: DemoAnchor.key(_next, nudge: const Offset(20, 50)),
                  to: DemoAnchor.key(_next),
                  inA: _nextTap - 450,
                  moveA: _nextTap - 400,
                  moveB: _nextTap - 100,
                  downA: _nextTap,
                  outA: _nextTap + 200,
                ),
                FingerMove(
                  from: DemoAnchor.key(_sarah, nudge: const Offset(30, 50)),
                  to: DemoAnchor.key(_sarah),
                  inA: _sarahTap - 450,
                  moveA: _sarahTap - 400,
                  moveB: _sarahTap - 100,
                  downA: _sarahTap,
                  outA: _sarahTap + 200,
                ),
                FingerMove(
                  from: DemoAnchor.key(_save, nudge: const Offset(20, 50)),
                  to: DemoAnchor.key(_save),
                  inA: _saveTap - 450,
                  moveA: _saveTap - 400,
                  moveB: _saveTap - 100,
                  downA: _saveTap,
                  outA: _saveTap + 200,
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

/// The add-a-clip tray on its last two steps: "Keep the best part" (the
/// real trimmer, its sub, Play selection and the Cancel / Next footer, as
/// add_clip_flow.dart's first step from a transcript) cross-fading to "Save
/// to" at [step]. [cut] 0 → 1 drags the window's end in from 12.0 s to
/// 8.0 s, the end handle drawn [held] meanwhile; [picked] lights Sarah's row
/// (and turns Save on).
class _AddClipTray extends StatelessWidget {
  const _AddClipTray({
    required this.step,
    required this.cut,
    required this.held,
    required this.picked,
    required this.handleKey,
    required this.nextKey,
    required this.sarahKey,
    required this.saveKey,
    required this.speakerColor,
    required this.otherColor,
  });

  final double step, cut, picked;
  final bool held;
  final GlobalKey handleKey, nextKey, sarahKey, saveKey;
  final Color speakerColor, otherColor;

  static final _peaks = waveformBars('voice-profiles-demo', count: 64);

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    // The window covers the whole passage, then its end comes in by a third.
    final window = TrimWindow(
      sourceMs: _StageState._clipMs,
      endMs: (_StageState._clipMs - (_StageState._clipMs - _StageState._keptMs) * cut).round(),
    );
    final trim = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: HoloSpace.s3),
          child: Text('Speaker B · 1 passage · 0:12. Drag the handles to keep the clearest part.', style: type.secondary),
        ),
        VoiceTrimmer(
          window: window,
          peaks: _peaks,
          onChanged: (_) {},
          held: held ? TrimHandle.end : null,
          endHandleKey: handleKey,
        ),
        const SizedBox(height: HoloSpace.s3),
        Center(child: HoloTonalButton(label: 'Play selection', icon: HoloIcons.play, onTap: () {})),
        // The tray's pinned footer (16 above it, the body's padding below).
        const SizedBox(height: HoloSpace.s4),
        Row(
          children: [
            Expanded(child: HoloTonalButton(label: 'Cancel', expand: true, onTap: () {})),
            const SizedBox(width: HoloSpace.s2),
            Expanded(child: KeyedSubtree(key: nextKey, child: HoloPrimaryButton(label: 'Next', expand: true, onTap: () {}))),
          ],
        ),
      ],
    );
    // add_clip_flow.dart `_SaveToBody`: the sub, then the radio rows.
    final kept = _StageState._keptMs;
    final saveTo = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: HoloSpace.s3),
          child: Text('Whose voice is this ${voiceSec(kept)} clip?', style: type.secondary),
        ),
        _Bleed(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _OptRow(lead: HoloIcon(HoloIcons.plus, size: 22, color: h.textMuted), label: 'New person'),
              const SizedBox(height: 2),
              KeyedSubtree(
                key: sarahKey,
                child: _OptRow(
                  lead: SpeakerAvatar(name: _StageState._person, color: speakerColor, size: 36),
                  label: _StageState._person,
                  help: '${voiceSec(14000)} left',
                  on: picked,
                ),
              ),
              const SizedBox(height: 2),
              _OptRow(
                lead: SpeakerAvatar(name: 'Mike', color: otherColor, size: 36),
                label: 'Mike',
                help: '${voiceSec(18000)} left',
              ),
            ],
          ),
        ),
        const SizedBox(height: HoloSpace.s4),
        Row(
          children: [
            Expanded(child: HoloTonalButton(label: 'Back', expand: true, onTap: () {})),
            const SizedBox(width: HoloSpace.s2),
            Expanded(
              child: KeyedSubtree(
                key: saveKey,
                child: HoloPrimaryButton(label: 'Save', expand: true, enabled: picked >= 1, onTap: () {}),
              ),
            ),
          ],
        ),
      ],
    );
    return DemoTray(
      title: step < .5 ? 'Keep the best part' : 'Save to',
      back: step,
      // The tray's height goes from the trimmer's to Save to's as the steps
      // cross-fade (MorphingTray morphs its size between steps).
      body: _MorphHeight(
        t: step,
        children: [
          Visibility.maintain(visible: step < 1, child: Opacity(opacity: 1 - step, child: trim)),
          Visibility.maintain(visible: step > 0, child: Opacity(opacity: step, child: saveTo)),
        ],
      ),
    );
  }
}

/// A Save to radio row, drawn as add_clip_flow.dart's `_Opt` (radio): 52 dp
/// min, the lead (22 dp icon or 36 dp avatar), 16/500 label, 12 help;
/// accent-soft with a ✓ at the end when [on] (0 → 1).
class _OptRow extends StatelessWidget {
  const _OptRow({required this.lead, required this.label, this.help, this.on = 0});
  final Widget lead;
  final String label;
  final String? help;
  final double on;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final o = on.clamp(0.0, 1.0);
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
      decoration: BoxDecoration(
        color: h.accentSoft.withValues(alpha: h.accentSoft.a * o),
        borderRadius: BorderRadius.circular(HoloRadius.control),
      ),
      child: Row(
        children: [
          lead,
          const SizedBox(width: HoloSpace.s3),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: h.textStyles.body.copyWith(fontWeight: FontWeight.w500, color: h.text),
                ),
                if (help != null)
                  Text(help!, style: HoloType.tabular(h.textStyles.caption.copyWith(fontWeight: FontWeight.w400))),
              ],
            ),
          ),
          if (o > 0) ...[
            const SizedBox(width: HoloSpace.s3),
            Opacity(opacity: o, child: HoloIcon(HoloIcons.check, size: 20, color: h.accentText)),
          ],
        ],
      ),
    );
  }
}

/// `.opt-list`'s bleed: lays its child out [HoloSpace.s3] wider on each side
/// (CSS `margin: 0 -12px`), as add_clip_flow.dart's `_OptList`.
class _Bleed extends SingleChildRenderObjectWidget {
  const _Bleed({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBleed();
}

class _RenderBleed extends RenderShiftedBox {
  _RenderBleed() : super(null);

  static const _b = HoloSpace.s3;

  @override
  void performLayout() {
    final c = child!;
    final w = constraints.maxWidth + 2 * _b;
    c.layout(constraints.copyWith(minWidth: w, maxWidth: w), parentUsesSize: true);
    (c.parentData! as BoxParentData).offset = const Offset(-_b, 0);
    size = constraints.constrain(Size(constraints.maxWidth, c.size.height));
  }
}

/// Two children laid out at the full width, top-aligned on each other; its
/// height goes from the first's ([t] 0) to the second's ([t] 1), clipped.
class _MorphHeight extends MultiChildRenderObjectWidget {
  const _MorphHeight({required this.t, required super.children});
  final double t;

  @override
  _RenderMorphHeight createRenderObject(BuildContext context) => _RenderMorphHeight(t);

  @override
  void updateRenderObject(BuildContext context, _RenderMorphHeight renderObject) => renderObject.t = t;
}

class _RenderMorphHeight extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, StackParentData>, RenderBoxContainerDefaultsMixin<RenderBox, StackParentData> {
  _RenderMorphHeight(this._t);
  double _t;
  set t(double v) {
    if (v == _t) return;
    _t = v;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! StackParentData) child.parentData = StackParentData();
  }

  @override
  void performLayout() {
    final w = constraints.maxWidth;
    final heights = <double>[];
    for (var c = firstChild; c != null; c = childAfter(c)) {
      c.layout(BoxConstraints.tightFor(width: w), parentUsesSize: true);
      heights.add(c.size.height);
    }
    final a = heights.isEmpty ? 0.0 : heights.first, b = heights.isEmpty ? 0.0 : heights.last;
    size = constraints.constrain(Size(w, a + (b - a) * _t.clamp(0.0, 1.0)));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      context.pushClipRect(needsCompositing, offset, Offset.zero & size, defaultPaint);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
