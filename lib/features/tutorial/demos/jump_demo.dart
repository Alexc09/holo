// Help demo: flick a long transcript and the jump button shows up; tap it to
// glide to the end (D16, D26 "Jump to the end").
//
// The stage shows the bottom of the phone (DemoPhone.bottom, 248–683 dp) on
// the recording page scrolled past its header, Transcript tab (see
// recording_page_demo.dart): the lines under the finger and the button.
// As the real page: the list follows the finger, then coasts; the first
// fast flick shows the button at once (a fling ≥ 3000 px/s), rising 12 dp
// as its glass fades in (HoloMotion.s); a tap hides it (HoloMotion.xs) and
// glides the whole way to the end, easeInOutCubic over
// `JumpToEnd.glideFor(screens)`; the list ends 24 + 16 dp above the
// bottom, the button 16 dp from the end and the bottom.
//
// Real widgets: the page chrome, TranscriptToolsRow, SpeakerChipRow +
// SpeakerChip, EditableSegmentTile rows (forty fixture lines), and
// JumpToEndButton. Stand-ins: the scrolling (the list is a column moved by
// the clock, in dp, instead of a ScrollView driven by a finger; JumpToEnd
// itself shows from scroll notifications of a real drag).

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../transcription/widgets/jump_to_end.dart';
import '../../transcription/widgets/transcript_states.dart' show orderedSpeakerColors;
import 'demo_kit.dart';
import 'recording_page_demo.dart';

class JumpDemo extends StatelessWidget {
  const JumpDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: a finger flicks a long transcript up twice. A round arrow button appears at the bottom, '
      'and a tap on it glides to the end.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: 6800),
        keyFrame: 2800,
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
  final _button = GlobalKey();

  /// How far the list can scroll, once laid out.
  double? _max;

  /// The lines, built once per theme and direction (the same widget each
  /// frame, so only the offset changes).
  Widget? _list;
  Object? _listFor;

  static const _duration = Duration(minutes: 47, seconds: 12);
  static const _said = [
    ('megan', 'Megan', 'Okay, let’s get started.'),
    ('ben', 'Ben', 'First up, the launch checklist. Most of it is green now.'),
    ('sam', 'Sam', 'Design is done and the copy is nearly there.'),
    ('megan', 'Megan', 'What’s still open?'),
    ('ben', 'Ben', 'The final screenshots. I can send those by Thursday.'),
    ('sam', 'Sam', 'The press kit draft is in the shared folder, with last year’s for comparison.'),
    ('megan', 'Megan', 'Great. I’ll review it tonight.'),
    ('ben', 'Ben', 'QA asked for a full week this time, not three days.'),
    ('sam', 'Sam', 'Then the launch moves to May 12.'),
    ('megan', 'Megan', 'Agreed. Let’s tell the team today.'),
  ];
  static final _lines = [
    for (var i = 0; i < 40; i++)
      demoSegment(i + 1, _said[i % _said.length].$1, _said[i % _said.length].$2, i * 70, i * 70 + 9, _said[i % _said.length].$3),
  ];

  // Timeline (ms). A flick: the finger drags for 250 ms, then the list
  // coasts for 700.
  static const _flick1 = 500.0, _flick2 = 1500.0;
  static const _drag = 250.0, _coast = 700.0;
  /// The finger goes from 88 % to 43 % of the window; the list follows it.
  static final _dragBy = .45 * DemoPhone.window;
  static const _coastBy = 560.0;
  static const _tapUp = 2920.0; // the button tap lifts
  static const _resetA = 5700.0, _resetB = 5950.0;

  @override
  void dispose() {
    _tabs.dispose();
    _position.dispose();
    super.dispose();
  }

  static double _flicked(DemoClock t, double at) =>
      _dragBy * t.span(at, at + _drag, Curves.easeIn) + _coastBy * t.span(at + _drag, at + _drag + _coast, Curves.easeOutCubic);

  /// The finger for one flick: in, press, drag up, lift and fade.
  Widget _flickFinger(DemoClock t, double at) => Positioned.fill(
        child: DemoAnchored(
          from: const DemoAnchor.at(.66, .88),
          to: const DemoAnchor.at(.66, .43),
          travel: t.span(at, at + _drag, Curves.easeIn),
          curve: .04,
          child: DemoFinger(
            opacity: t.span(at - 200, at - 50) * (1 - t.span(at + _drag, at + _drag + 150)),
            press: t.span(at, at + 90) * (1 - t.span(at + _drag, at + _drag + 100)),
          ),
        ),
      );

  Widget _buildList(BuildContext context) {
    final h = context.holo;
    final colors = orderedSpeakerColors(context, _lines);
    Color color(TranscriptSegment s) => colors[s.speakerId] ?? h.speakerColorAt(0);
    final firsts = <String, TranscriptSegment>{};
    for (final s in _lines) {
      firsts.putIfAbsent(s.speakerId, () => s);
    }
    return RepaintBoundary(
      child: DemoTranscriptPanel(
        chips: [for (final s in firsts.values) demoChip(s, color(s))],
        lines: [for (final s in _lines) demoLine(s, color(s), key: ValueKey(s.id))],
        // transcript_tab's last item (24) and the list's bottom padding (16).
        tail: const [SizedBox(height: HoloSpace.s6 + HoloSpace.s4)],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock;
    final h = context.holo;
    final stamp = (h, Directionality.of(context));
    if (_list == null || _listFor != stamp) {
      _list = _buildList(context);
      _listFor = stamp;
    }

    // dp scrolled by the flicks; the tap's glide then runs to the end.
    final flicked = _flicked(t, _flick1) + _flicked(t, _flick2);
    final max = _max;
    final screens = max == null ? 1.0 : (max - flicked) / DemoPhone.screen.height;
    final glideMs = JumpToEnd.glideFor(screens).inMilliseconds;
    final glide = t.span(_tapUp, _tapUp + glideMs, Curves.easeInOutCubic);
    final atStart = t.ms >= _resetB;
    final page = t.ms < _resetA ? 1.0 : (t.ms < _resetB ? 1 - t.span(_resetA, _resetB) : t.span(_resetB, _resetB + 250));
    // The first fling is fast enough to show it at once (HoloMotion.s); the
    // tap hides it (HoloMotion.xs).
    final shown = t.span(_flick1 + _drag, _flick1 + _drag + HoloMotion.s.inMilliseconds) *
        (1 - t.span(_tapUp, _tapUp + HoloMotion.xs.inMilliseconds));

    return Stack(
      children: [
        // The bottom of the phone: the lines under the finger and the button.
        DemoPhone(
          top: DemoPhone.bottom,
          child: Stack(
            children: [
              Opacity(
                opacity: page,
                child: DemoRecordingPage(
                  tabs: _tabs,
                  playing: false,
                  position: _position,
                  duration: _duration,
                  body: _Scrolled(
                    offset: atStart ? 0 : flicked,
                    toEnd: atStart ? 0 : glide,
                    onMax: (m) => _max = m,
                    child: _list!,
                  ),
                ),
              ),
              // JumpToEnd's place: 16 from the end and the bottom (the list's
              // bottom padding with no bar under it).
              PositionedDirectional(
                end: HoloSpace.screenSide,
                bottom: HoloSpace.s4,
                child: KeyedSubtree(key: _button, child: JumpToEndButton(shown: shown, down: true, onTap: () {})),
              ),
            ],
          ),
        ),
        if (t.within(_flick1 - 200, _flick1 + _drag + 150)) _flickFinger(t, _flick1),
        if (t.within(_flick2 - 200, _flick2 + _drag + 150)) _flickFinger(t, _flick2),
        Positioned.fill(
          child: DemoFingerLayer(
            clock: t,
            moves: [
              FingerMove(
                from: DemoAnchor.key(_button, nudge: const Offset(-50, -70)),
                to: DemoAnchor.key(_button),
                inA: _tapUp - 720,
                moveA: _tapUp - 670,
                moveB: _tapUp - 240,
                downA: _tapUp - 120,
                outA: _tapUp + 180,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Shows [child] (laid out at its full height) scrolled down by [offset] dp,
/// then [toEnd] of the way on to its end; reports how far it can scroll.
class _Scrolled extends SingleChildRenderObjectWidget {
  const _Scrolled({required this.offset, required this.toEnd, required this.onMax, required super.child});

  final double offset, toEnd;
  final ValueChanged<double> onMax;

  @override
  _RenderScrolled createRenderObject(BuildContext context) => _RenderScrolled(offset, toEnd, onMax);

  @override
  void updateRenderObject(BuildContext context, _RenderScrolled renderObject) {
    renderObject
      ..offset = offset
      ..toEnd = toEnd
      ..onMax = onMax;
  }
}

class _RenderScrolled extends RenderProxyBox {
  _RenderScrolled(this._offset, this._toEnd, this.onMax);

  double _offset, _toEnd;
  ValueChanged<double> onMax;

  set offset(double v) {
    if (v == _offset) return;
    _offset = v;
    markNeedsPaint();
  }

  set toEnd(double v) {
    if (v == _toEnd) return;
    _toEnd = v;
    markNeedsPaint();
  }

  double _max = 0;

  @override
  void performLayout() {
    size = constraints.biggest;
    final c = child;
    if (c == null) return;
    c.layout(BoxConstraints.tightFor(width: size.width), parentUsesSize: true);
    final m = (c.size.height - size.height).clamp(0.0, double.infinity);
    if (m != _max) {
      _max = m;
      onMax(m);
    }
  }

  double get _scrolled {
    final from = _offset.clamp(0.0, _max);
    return from + (_max - from) * _toEnd;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    context.pushClipRect(needsCompositing, offset, Offset.zero & size, (context, offset) {
      context.paintChild(c, offset + Offset(0, -_scrolled));
    });
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) => transform.translateByDouble(0.0, -_scrolled, 0.0, 1.0);
}
