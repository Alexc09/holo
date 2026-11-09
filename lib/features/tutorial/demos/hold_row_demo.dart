// Help demo, page "Hold or swipe": hold a recording and slide to pick from
// its menu; swipe one right to rename it; swipe one left to delete it, then
// Undo. As Home does it (HomeScreen with RowQuickMenu and RowSwipe; D33–D35,
// checked against the emulator):
//
// - Act 1, slide to pick: holding a row 400 ms opens its menu next to the
//   row (above it when it fits, 8 dp away, centred on the finger) with a
//   fade and a 6 dp rise from .96 (180 ms); the row turns `surface`. Still
//   holding, the finger slides up over Delete, Share and Tags (each tints as
//   it's under the finger) and lets go on Move to folder: the menu fades
//   (120 ms), then the Move tray grows out of the row over the strong scrim
//   (spring .4 / .08). A tap on Work shrinks it back into the row (240 ms)
//   and "Moved 1 recording to Work" comes up with Undo.
// - Act 2, swipe right: the row follows the finger over the flat accent
//   block (icon, then label); past 40 % the block deepens one step (120 ms).
//   Let go there and the row springs home (RowSwipeSpec.spring) while the
//   Rename recording tray grows out of it with the title selected; Cancel
//   shrinks it back.
// - Act 3, swipe left: the same over the red block; let go past 40 % and
//   the row slides the rest of the way off, the full red bar turns to dust
//   sweeping after it (DustPainter, mirrored like the app's `_dustMirror`),
//   at 60 % of the front's travel the gap closes (300 ms, the dust goes with
//   it) and "Deleted 1 recording" comes up with Undo, no confirm. Undo
//   brings the row back (the gap opens again, 300 ms).
// RTL mirrors the sides (swipe toward the end = Rename).
//
// Real widgets: Home ([DemoHome]: HomeTopBar, HomeGreeting, FolderChipRail
// with "+ New folder", ListHeader, RecordingListTile rows, the Record pill),
// QuickMenuCard (the menu itself), RowSwipeFrame + SwipeActionLayer (the
// swiped rows and their blocks), DustPainter + DustField (the dust),
// HoloPanelSurface, HoloGrabHandle, HoloRoundButton and TrayButton (the
// trays' chrome and buttons), the toast ([DemoToast]). Stand-ins, from the
// same tokens and geometry: the menu's placement and motion
// (`_QuickMenuPlacement` lays it out in global coordinates in the app's
// overlay), the trays' bodies (home_trays' `_MoveStep` / `_RenameStep` are
// private and need a live MorphingTray and the folder providers: same rows,
// padding and copy), the rename field (drawn focused with the title
// selected; a real TextField would autofocus) and the grow paint
// ([DemoGrow]). No keyboard: on a phone the rename tray rides 16 dp above
// it; the stage has no room for both. Shown: the lower part of the phone,
// a little smaller ([DemoPhone.view]), so the menu above the third row and
// the trays at the bottom both fit.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/dust_dissolve.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloGrabHandle, HoloPanelSurface, HoloRoundButton;
import '../../../core/widgets/glass_toasts.dart' show ToastKind;
import '../../../core/widgets/grow_from.dart' show GrowFrom;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart' show MorphingTray;
import '../../home/widgets/home_trays.dart' show TrayButton;
import '../../home/widgets/recording_list_tile.dart';
import '../../home/widgets/row_quick_menu.dart';
import '../../home/widgets/row_swipe.dart';
import 'chat_demo.dart' show DemoFind;
import 'demo_home.dart';
import 'demo_kit.dart';
import 'recording_top_demo.dart' show DemoGrow;

class HoldRowDemo extends StatelessWidget {
  const HoldRowDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: a finger holds a recording and a menu opens with Select, Rename, Move to folder, Tags, Share and Delete. '
      'Still holding, it slides onto Move to folder, lets go, and picks the Work folder. '
      'Then it swipes another recording right, and Rename recording opens with the title selected. '
      'Then it swipes a third one left: it turns to dust, and Undo brings it back.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: _T.period),
        keyFrame: _T.keyFrame,
        active: active,
        semanticsLabel: semantics,
        builder: (context, clock) => _Stage(clock: clock),
      );
}

/// The timeline (ms).
abstract final class _T {
  // Act 1: hold h3 (the menu opens after the 400 ms hold), slide over the
  // items, let go on Move to folder, pick Work.
  static const in1 = 100.0, down1 = 500.0;
  static final menu = down1 + RecordingListTile.holdDelay.inMilliseconds;
  static const slideA = 1250.0, hop = 150.0;
  static const release1 = 2150.0;

  /// The menu fades for 120 ms, then the tray opens.
  static final tray1 = release1 + QuickMenuSpec.close.inMilliseconds;
  static const workDown = 3350.0, workUp = workDown + 120;

  /// The tray has shrunk into the row; the move is saved.
  static const moved = workUp + 260;
  static const movedOut = 5700.0;

  /// Reduced motion: the menu open, the finger on Move to folder.
  static const keyFrame = 2000.0;

  // Act 2: swipe h2 right past the lock; the rename tray; Cancel.
  static const in2 = 6000.0, down2 = 6250.0, drag2A = 6300.0, drag2B = 6750.0, release2 = 6950.0;
  static const cancelDown = 8050.0, cancelUp = cancelDown + 120;

  // Act 3: swipe h1 left past the lock; it slides off and turns to dust; Undo.
  static const in3 = 8700.0, down3 = 8950.0, drag3A = 9000.0, drag3B = 9400.0, release3 = 9600.0;
  static const undoDown = 11700.0, undoUp = undoDown + 120;

  static const period = 13600;
}

class _Stage extends StatefulWidget {
  const _Stage({required this.clock});
  final DemoClock clock;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> {
  final _rowKeys = {'h1': GlobalKey(), 'h2': GlobalKey(), 'h3': GlobalKey()};
  final _frameKeys = {'h1': GlobalKey(), 'h2': GlobalKey()};
  final _itemKeys = {for (final i in QuickMenuItem.values) i: GlobalKey()};
  final _hot = ValueNotifier<QuickMenuItem?>(null);
  final _work = GlobalKey();
  final _cancel = GlobalKey();
  final _toastKey = GlobalKey();
  final _dustKey = GlobalKey();

  // The dust: a snapshot of the slid-off red bar, taken the frame after it
  // is complete (as DustDissolve does), and its grains.
  ui.Image? _dustImage;
  DustField? _dustField;
  bool _capturing = false;

  static final _rows = <DemoHomeRow>[
    (demoRecording('h1', 'Weekly sync', minutes: 32), demoTranscript('h1', 'Launch moves to May 12 so QA gets a full week.')),
    (demoRecording('h2', 'Call with Sam', minutes: 9, hour: 8), demoTranscript('h2', 'Sam can start the design review on Monday.')),
    (demoRecording('h3', 'Lecture: memory', minutes: 47, daysAgo: 1), demoTranscript('h3', 'Sleep moves new memories into long-term storage.')),
    (demoRecording('h4', 'Design review', minutes: 25, daysAgo: 2, hour: 14), demoTranscript('h4', 'The new onboarding ships behind a flag first.')),
  ];

  static const _folders = ['Default', 'Work', 'Ideas'];

  /// The stage shows the phone from [_top] down to its bottom.
  static const double _view = 520;
  static double get _top => DemoPhone.screen.height - _view;
  static double get _s => DemoPhone.scaleFor(_view);

  /// Where the finger holds the row: 30 % of the way from the centre to the
  /// end edge (the menu centres on it).
  static const double _holdX = .3;

  /// How far each swipe drags the row before letting go (past the lock:
  /// 40 % of 384 = 154 dp).
  static const double _swipeTo = 236;

  /// Where a swiping finger lands, from the row's centre toward where it
  /// starts (dp).
  static const double _swipeGrab = 110;

  static const _trayGrow = HoloSpring(0.4, 0.08);
  static final _trayGrowMs = SpringCurve.recommendedDuration(_trayGrow).inMilliseconds.toDouble();
  static final _swipeMs = SpringCurve.recommendedDuration(RowSwipeSpec.spring).inMilliseconds.toDouble();
  static final _swipeSpring = SpringCurve(RowSwipeSpec.spring, SpringCurve.recommendedDuration(RowSwipeSpec.spring));

  @override
  void dispose() {
    _hot.dispose();
    _dropDust();
    super.dispose();
  }

  void _dropDust() {
    _dustImage?.dispose();
    _dustImage = null;
    _dustField = null;
  }

  /// MorphingTray's grow out of its origin: the spring in from [open], 240 ms
  /// ease-out back into it from [close].
  double _grow(DemoClock t, double open, double close) {
    if (t.ms < close) {
      final lin = t.span(open, open + _trayGrowMs, Curves.linear);
      return lin >= 1 ? 1 : SpringCurve(_trayGrow, Duration(milliseconds: _trayGrowMs.round())).transform(lin);
    }
    return 1 - t.span(close, close + HoloMotion.s.inMilliseconds + 20, HoloMotion.out);
  }

  /// Its scrim: HoloMotion.s in, .xs out.
  double _scrim(DemoClock t, double open, double close) => t.ms < close
      ? t.span(open, open + HoloMotion.s.inMilliseconds)
      : 1 - t.span(close, close + HoloMotion.xs.inMilliseconds, const FlippedCurve(HoloMotion.out));

  /// A swipe's distance (dp) at [ms]: dragged to [_swipeTo] over [a]..[b],
  /// held to [up], then sprung to [to].
  double _swiped(double ms, double a, double b, double up, double to) {
    final c = DemoClock(ms);
    if (ms < a) return 0;
    if (ms < up) return _swipeTo * c.span(a, b, HoloMotion.inOut);
    return _swipeTo + (to - _swipeTo) * c.span(up, up + _swipeMs, _swipeSpring);
  }

  void _captureDust() {
    if (_capturing || _dustImage != null) return;
    _capturing = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _capturing = false;
      if (!mounted) return;
      final box = _dustKey.currentContext?.findRenderObject();
      if (box is! RenderRepaintBoundary || !box.hasSize || box.size.isEmpty) return;
      try {
        _dustImage = box.toImageSync(pixelRatio: math.min(MediaQuery.devicePixelRatioOf(context), 2.0));
        _dustField = DustField(box.size, totalMs: HoloMotion.dustMax.inMilliseconds.toDouble(), random: math.Random(7));
      } catch (_) {
        _dropDust();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock;
    final h = context.holo;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final width = DemoPhone.screen.width;
    final lockPx = RowSwipeSpec.lockPx(width);
    final holdAlign = Alignment(rtl ? -_holdX : _holdX, 0);

    // --- Act 1 ---------------------------------------------------------------
    final menuOpen = t.within(_T.menu, _T.release1 + QuickMenuSpec.close.inMilliseconds);
    final menuIn = t.span(_T.menu, _T.menu + QuickMenuSpec.open.inMilliseconds);
    final menuOut = t.span(_T.release1, _T.release1 + QuickMenuSpec.close.inMilliseconds);
    // The finger crosses into each hop's item halfway along it.
    QuickMenuItem? hot;
    const hops = [QuickMenuItem.delete, QuickMenuItem.share, QuickMenuItem.tags, QuickMenuItem.move];
    if (t.still) {
      hot = QuickMenuItem.move;
    } else if (t.within(_T.slideA, _T.release1)) {
      final i = ((t.ms - _T.slideA) / _T.hop + .5).floor();
      hot = i <= 0 ? null : hops[math.min(i, hops.length) - 1];
    }
    _hot.value = hot;
    // The source row is `surface` while its menu is open (an AnimatedContainer, HoloMotion.xs).
    final tint = t.ms < _T.release1 ? t.span(_T.menu, _T.menu + HoloMotion.xs.inMilliseconds) : 1 - t.span(_T.release1, _T.release1 + HoloMotion.xs.inMilliseconds);
    final grow1 = _grow(t, _T.tray1, _T.workUp);
    final scrim1 = _scrim(t, _T.tray1, _T.workUp);
    final tray1On = t.within(_T.tray1, _T.workUp + 260);
    final movedToast = t.pulse(_T.moved, _T.moved + 300, _T.movedOut - 300, _T.movedOut);

    // --- Act 2 ---------------------------------------------------------------
    double d2(double ms) => _swiped(ms, _T.drag2A, _T.drag2B, _T.release2, 0);
    final grow2 = _grow(t, _T.release2, _T.cancelUp);
    final scrim2 = _scrim(t, _T.release2, _T.cancelUp);
    final tray2On = t.within(_T.release2, _T.cancelUp + 260);

    // --- Act 3 ---------------------------------------------------------------
    double d3(double ms) => _swiped(ms, _T.drag3A, _T.drag3B, _T.release3, width);
    final offEnd = _T.release3 + _swipeMs;
    final dustA = offEnd + 16; // the snapshot is taken the frame after
    // DustDissolve's onGap: 60 % of the front's travel. Home then collapses
    // the row (AnimatedSize, HoloMotion.m), which takes the dust with it, and
    // shows the toast.
    final gap = dustA + HoloMotion.dustMax.inMilliseconds * DustDissolve.frontEnd * DustDissolve.gapAt;
    final deletedToast = t.ms < _T.undoUp ? t.span(gap + 16, gap + 316) : 1 - t.span(_T.undoUp, _T.undoUp + HoloMotion.xs.inMilliseconds);
    final mirror = !rtl; // went off to the left: the dust sweeps leftward
    if (t.ms < _T.release3 || t.ms > _T.undoUp) _dropDust();
    final dusting = t.within(dustA, gap) && !t.still;
    if (dusting) _captureDust();
    final h1Height = t.ms < gap ? 1.0 : (t.ms < _T.undoUp ? 1 - t.span(gap, gap + HoloMotion.m.inMilliseconds) : t.span(_T.undoUp, _T.undoUp + HoloMotion.m.inMilliseconds));

    // Rows as Home wraps them. Past the lock the block deepens (the layer's
    // own 120 ms colour change).
    Widget swiped(String id, Widget row, double dp, bool toEnd) {
      final x = (toEnd != rtl ? 1.0 : -1.0) * dp;
      return KeyedSubtree(
        key: _frameKeys[id],
        child: RowSwipeFrame(offset: x, full: dp >= lockPx, child: row),
      );
    }

    final home = DemoHome(
      rows: _rows,
      folders: _folders,
      rowKeys: _rowKeys,
      rowWrap: (i, id, row) {
        switch (id) {
          case 'h3':
            return ColoredBox(color: h.surface.withValues(alpha: tint), child: row);
          case 'h2':
            return swiped(id, row, d2(t.ms), true);
          case 'h1':
            // Off its place from the release until Undo brings it back.
            final off = t.within(_T.release3, _T.undoUp);
            final frame = swiped(id, row, t.ms < _T.undoUp ? d3(t.ms) : 0, false);
            final image = _dustImage, field = _dustField;
            final showDust = dusting && image != null && field != null;
            // HomeScreen: flip( DustDissolve( flip( row ) ) ).
            final body = Transform.flip(
              flipX: mirror && off,
              child: Stack(
                fit: StackFit.passthrough,
                children: [
                  Opacity(
                    opacity: showDust || t.within(gap, _T.undoUp) ? 0 : 1,
                    child: RepaintBoundary(
                      key: _dustKey,
                      child: Transform.flip(flipX: mirror && off, child: frame),
                    ),
                  ),
                  if (showDust)
                    Positioned.fill(
                      child: CustomPaint(
                        painter: DustPainter(
                          progress: AlwaysStoppedAnimation(t.span(dustA, dustA + HoloMotion.dustMax.inMilliseconds, Curves.linear)),
                          image: image,
                          field: field,
                          color: h.solidGlass ? h.textMuted : Color.lerp(h.surface, h.text, .7)!,
                          solid: h.solidGlass,
                        ),
                      ),
                    ),
                ],
              ),
            );
            return ClipRect(child: Align(alignment: Alignment.topCenter, heightFactor: h1Height.clamp(0.0, 1.0), child: body));
        }
        return row;
      },
    );

    final phone = Stack(
      children: [
        Positioned.fill(child: home),
        // Act 1's menu, 8 dp above the row, centred on the finger.
        if (menuOpen)
          Positioned.fill(
            child: DemoAnchored(
              from: DemoAnchor.key(_rowKeys['h3']!, align: Alignment(holdAlign.x, -1), nudge: const Offset(0, -QuickMenuSpec.rowGap)),
              child: SizedBox(
                width: QuickMenuSpec.width,
                child: FractionalTranslation(
                  translation: const Offset(0, -.5),
                  child: Transform(
                    alignment: Alignment.bottomCenter,
                    transform: Matrix4.translationValues(0, t.still ? 0 : QuickMenuSpec.rise * (1 - menuIn), 0)
                      ..scaleByDouble(t.still ? 1 : QuickMenuSpec.fromScale + (1 - QuickMenuSpec.fromScale) * menuIn, t.still ? 1 : QuickMenuSpec.fromScale + (1 - QuickMenuSpec.fromScale) * menuIn, 1, 1),
                    child: QuickMenuCard(
                      title: _rows[2].$1.title,
                      hot: _hot,
                      itemKeys: _itemKeys,
                      opacity: t.still ? 1 : (menuIn * (1 - menuOut)).clamp(0.0, 1.0),
                      onPick: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        // The trays over their scrim.
        if (scrim1 > 0 && !t.still) _Scrim(t: scrim1),
        if (scrim2 > 0 && !t.still) _Scrim(t: scrim2),
        if (tray1On && !t.still)
          _TraySlot(
            origin: _rowKeys['h3']!,
            grow: grow1,
            closing: t.ms >= _T.workUp,
            child: _Tray(title: 'Move 1 recording', content: GrowFrom.contentOpacity(grow1), body: _MoveBody(workKey: _work)),
          ),
        if (tray2On && !t.still)
          _TraySlot(
            origin: _rowKeys['h2']!,
            grow: grow2,
            closing: t.ms >= _T.cancelUp,
            child: _Tray(title: 'Rename recording', content: GrowFrom.contentOpacity(grow2), body: _RenameBody(title: _rows[1].$1.title, cancelKey: _cancel)),
          ),
        // Toasts sit above the Record pill.
        Positioned(
          left: HoloSpace.s4,
          right: HoloSpace.s4,
          bottom: demoDockHeight - HoloSpace.s3 + HoloSpace.s2,
          child: Center(
            child: movedToast > 0
                ? DemoToast(
                    message: 'Moved 1 recording to Work',
                    kind: ToastKind.success,
                    undo: true,
                    ring: 1 - t.span(_T.moved, _T.moved + 5000, Curves.linear),
                    t: movedToast,
                  )
                : KeyedSubtree(
                    key: _toastKey,
                    child: DemoToast(
                      message: 'Deleted 1 recording',
                      kind: ToastKind.delete,
                      undo: true,
                      ring: 1 - t.span(gap, gap + 5000, Curves.linear),
                      t: deletedToast,
                    ),
                  ),
          ),
        ),
      ],
    );

    final fade = 1 - t.pulse(_T.period - 700, _T.period - 350, _T.period - 350, _T.period.toDouble());

    // Fingers (stage px).
    final s = _s;
    DemoAnchor item(QuickMenuItem i) => DemoAnchor.key(_itemKeys[i]!);
    final hold = DemoAnchor.key(_rowKeys['h3']!, align: holdAlign);

    Widget slideFinger() {
      DemoAnchor from;
      DemoAnchor? to;
      var travel = 0.0;
      if (t.still) {
        from = item(QuickMenuItem.move);
      } else if (t.ms < _T.slideA) {
        from = DemoAnchor.key(_rowKeys['h3']!, align: holdAlign, nudge: const Offset(30, 110));
        to = hold;
        travel = t.span(_T.in1 + 50, _T.in1 + 380, HoloMotion.inOut);
      } else {
        final path = [hold, for (final i in hops) item(i)];
        final k = ((t.ms - _T.slideA) / _T.hop).clamp(0.0, hops.length.toDouble());
        final i = math.min(k.floor(), hops.length - 1);
        from = path[i];
        to = path[i + 1];
        travel = (k - i).clamp(0.0, 1.0);
      }
      return DemoAnchored(
        from: from,
        to: to,
        travel: travel,
        curve: 0,
        child: DemoFinger(
          press: t.still ? 1 : t.span(_T.down1, _T.down1 + 90) * (1 - t.span(_T.release1, _T.release1 + 120)),
          hold: t.ms < _T.release1 ? t.span(_T.down1, _T.menu, Curves.linear) : 0,
          opacity: t.span(_T.in1, _T.in1 + 200) * (1 - t.span(_T.release1 + 50, _T.release1 + 250)),
          mark: t.still,
        ),
      );
    }

    Widget swipeFinger(String id, bool toEnd, double inA, double down, double a, double b, double up) {
      final dir = toEnd ? 1.0 : -1.0; // + = toward the end (nudges mirror in RTL)
      return DemoAnchored(
        from: DemoAnchor.key(_frameKeys[id]!, nudge: Offset(-dir * _swipeGrab * s, 0)),
        to: DemoAnchor.key(_frameKeys[id]!, nudge: Offset((-dir * _swipeGrab + dir * _swipeTo) * s, 0)),
        travel: t.span(a, b, HoloMotion.inOut),
        curve: 0,
        child: DemoFinger(
          press: t.span(down, down + 90) * (1 - t.span(up, up + 120)),
          opacity: t.span(inA, inA + 200) * (1 - t.span(up + 50, up + 250)),
        ),
      );
    }

    return Opacity(
      opacity: fade,
      child: Stack(
        children: [
          Positioned.fill(child: DemoPhone(top: _top, view: _view, child: phone)),
          if (t.still || t.within(_T.in1, _T.release1 + 250)) Positioned.fill(child: slideFinger()),
          if (t.within(_T.in2, _T.release2 + 250)) Positioned.fill(child: swipeFinger('h2', true, _T.in2, _T.down2, _T.drag2A, _T.drag2B, _T.release2)),
          if (t.within(_T.in3, _T.release3 + 250)) Positioned.fill(child: swipeFinger('h1', false, _T.in3, _T.down3, _T.drag3A, _T.drag3B, _T.release3)),
          Positioned.fill(
            child: DemoFingerLayer(
              clock: t,
              moves: [
                FingerMove(
                  from: DemoAnchor.key(_work, nudge: const Offset(30, 100)),
                  to: DemoAnchor.key(_work),
                  inA: _T.workDown - 600,
                  moveA: _T.workDown - 500,
                  moveB: _T.workDown - 100,
                  downA: _T.workDown,
                  outA: _T.workDown + 300,
                ),
                FingerMove(
                  from: DemoAnchor.key(_cancel, nudge: const Offset(20, 100)),
                  to: DemoAnchor.key(_cancel),
                  inA: _T.cancelDown - 600,
                  moveA: _T.cancelDown - 500,
                  moveB: _T.cancelDown - 100,
                  downA: _T.cancelDown,
                  outA: _T.cancelDown + 300,
                ),
                FingerMove(
                  from: DemoFind(_toastKey, (w) => w is Text && w.data == 'Undo', nudge: const Offset(10, 90)),
                  to: DemoFind(_toastKey, (w) => w is Text && w.data == 'Undo'),
                  inA: _T.undoDown - 600,
                  moveA: _T.undoDown - 500,
                  moveB: _T.undoDown - 100,
                  downA: _T.undoDown,
                  outA: _T.undoDown + 300,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// MorphingTray's scrim (scrimStrong).
class _Scrim extends StatelessWidget {
  const _Scrim({required this.t});
  final double t;

  @override
  Widget build(BuildContext context) {
    final c = context.holo.scrimStrong;
    return Positioned.fill(child: ColoredBox(color: c.withValues(alpha: c.a * t.clamp(0.0, 1.0))));
  }
}

/// Where MorphingTray puts the tray (16 dp in from the sides and the bottom:
/// no keyboard, no gesture inset here), growing out of [origin].
class _TraySlot extends StatelessWidget {
  const _TraySlot({required this.origin, required this.grow, required this.closing, required this.child});
  final GlobalKey origin;
  final double grow;
  final bool closing;
  final Widget child;

  @override
  Widget build(BuildContext context) => Positioned(
        left: HoloSpace.s4,
        right: HoloSpace.s4,
        bottom: MorphingTray.keyboardGap,
        child: Opacity(
          // Closing: the tray goes once it is nearly in the row.
          opacity: closing ? (grow / .06).clamp(0.0, 1.0) : 1,
          child: DemoGrow(
            origin: () {
              final r = origin.currentContext?.findRenderObject();
              return r is RenderBox ? r : null;
            },
            t: grow,
            radius: HoloRadius.tray,
            originRadiusMax: 20,
            child: child,
          ),
        ),
      );
}

/// MorphingTray's chrome for one step: the glass panel (r32, its shadow),
/// the grab handle, the header row (hidden back, centred title, ✕) and the
/// body padding (20 / 4 / 20 / 20).
class _Tray extends StatelessWidget {
  const _Tray({required this.title, required this.content, required this.body});
  final String title;

  /// GrowFrom.contentOpacity of the grow.
  final double content;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return HoloPanelSurface(
      borderRadius: BorderRadius.circular(HoloRadius.tray),
      fill: h.solidGlass ? h.background : h.glass.fillStrong,
      blurSigma: h.solidGlass ? 0 : h.glass.blurStrong,
      shadow: [
        if (h.isDark)
          HoloTheme.cssShadow(0, 28, 56, -16, h.palette.shadowInk.withValues(alpha: .7))
        else
          HoloTheme.cssShadow(0, 24, 48, -16, h.text.withValues(alpha: .3)),
        ...h.glass.shadow,
      ],
      child: Opacity(
        opacity: content.clamp(0.0, 1.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const HoloGrabHandle(top: 10),
            Padding(
              padding: const EdgeInsets.fromLTRB(HoloSpace.s2, HoloSpace.s1, HoloSpace.s2, HoloSpace.s1),
              child: Row(
                children: [
                  const SizedBox(width: HoloSpace.touchTarget),
                  const SizedBox(width: HoloSpace.s1),
                  Expanded(
                    child: Text(
                      title,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: h.textStyles.barTitle.copyWith(height: 1.3),
                    ),
                  ),
                  const SizedBox(width: HoloSpace.s1),
                  HoloRoundButton(icon: HoloIcons.close, semanticLabel: 'Close', iconColor: h.textMuted, onTap: () {}),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s1, HoloSpace.s5, HoloSpace.s5),
              child: body,
            ),
          ],
        ),
      ),
    );
  }
}

/// home_trays `_MoveStep` for one recording in Default: the folders (the one
/// it's in says "Already here"), "New folder…", and the hint.
class _MoveBody extends StatelessWidget {
  const _MoveBody({required this.workKey});
  final GlobalKey workKey;

  @override
  Widget build(BuildContext context) {
    final type = context.holo.textStyles;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s1, HoloSpace.s3, HoloSpace.s3),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _OptRow(icon: HoloIcons.folder, label: 'Default', help: 'Already here', trailing: '4'),
          _OptRow(key: workKey, icon: HoloIcons.folder, label: 'Work', trailing: '0'),
          const _OptRow(icon: HoloIcons.folder, label: 'Ideas', trailing: '0'),
          const _OptRow(icon: HoloIcons.folderPlus, label: 'New folder…', chevron: true),
          const SizedBox(height: HoloSpace.s1),
          Text(
            'Or select recordings on Home and drag them onto a folder.',
            style: type.caption.copyWith(fontWeight: FontWeight.w400),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

/// home_trays `_OptRow`: 52 dp, icon 20, label 15, help caption, count.
class _OptRow extends StatelessWidget {
  const _OptRow({super.key, required this.icon, required this.label, this.help, this.trailing, this.chevron = false});
  final HoloIcons icon;
  final String label;
  final String? help;
  final String? trailing;
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
      child: Row(
        children: [
          HoloIcon(icon, size: 20, color: h.textMuted),
          const SizedBox(width: HoloSpace.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: type.body.copyWith(fontSize: 15)),
                if (help != null) Text(help!, style: type.caption.copyWith(fontWeight: FontWeight.w400)),
              ],
            ),
          ),
          if (trailing != null) Text(trailing!, style: HoloType.tabular(type.meta)),
          if (chevron) HoloIcon(HoloIcons.chevRight, size: 20, color: h.textSubtle),
        ],
      ),
    );
  }
}

/// home_trays `_RenameStep` in `_trayBody`: "Title" over the field (focused,
/// the whole title selected), then Cancel · Save.
class _RenameBody extends StatelessWidget {
  const _RenameBody({required this.title, required this.cancelKey});
  final String title;
  final GlobalKey cancelKey;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s2, HoloSpace.s4, HoloSpace.s4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Title', style: type.caption.copyWith(color: h.textMuted)),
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
            child: Container(color: h.highlight, child: Text(title, maxLines: 1, style: type.body)),
          ),
          const SizedBox(height: HoloSpace.s4),
          Row(
            children: [
              TrayButton.tonal(key: cancelKey, label: 'Cancel', onTap: () {}),
              const SizedBox(width: HoloSpace.s2),
              TrayButton.primary(label: 'Save', onTap: () {}),
            ],
          ),
        ],
      ),
    );
  }
}
