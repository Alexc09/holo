// Shared pieces of the Help page mini demos (D26): a looping clock
// ([DemoLoop]), a themed frame that scales a fixed-size replica to fit
// ([DemoLoop] builds it), anchors that find a real widget's position at paint
// time ([DemoAnchor], [DemoAnchored]), the animated finger ([DemoFinger]) and
// a few stand-ins every demo shares (a glass toast, a dim scrim).
//
// The demos are pictures, not controls: the whole stage sits under
// IgnorePointer + ExcludeSemantics, and one Semantics label says what the
// animation shows. Only the visible page's clock runs, and it stops while the
// app is in the background. Reduced motion: no loop; the clock rests on the
// demo's key frame and the finger is drawn as a still mark at the touch point.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloRoundButton;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_screen_background.dart';
import '../../../core/widgets/morphing_tray.dart' show MorphingTray, MorphingTrayHeader, MorphingTrayPanel;
import '../../../core/widgets/toast_host.dart' show ToastFace, ToastMotion, ToastOriginClipper;

// ---------------------------------------------------------------------------
// Clock

/// The demo's time, in ms since the loop started, with timeline helpers.
@immutable
class DemoClock {
  const DemoClock(this.ms, {this.still = false});

  final double ms;

  /// Reduced motion: a single still frame ([ms] is the key frame).
  final bool still;

  /// 0 before [a], 1 after [b], eased in between.
  double span(double a, double b, [Curve curve = HoloMotion.out]) {
    if (ms <= a) return 0;
    if (ms >= b) return 1;
    return curve.transform((ms - a) / (b - a));
  }

  /// Rises over [a]..[b], holds, then falls over [c]..[d] (0 outside).
  double pulse(double a, double b, double c, double d, [Curve curve = HoloMotion.out]) =>
      ms < c ? span(a, b, curve) : 1 - span(c, d, curve);

  bool after(double a) => ms >= a;
  bool within(double a, double b) => ms >= a && ms < b;
}

typedef DemoBuilder = Widget Function(BuildContext context, DemoClock clock);

/// One demo: a looping clock of [period], drawn into a rounded, themed frame.
///
/// [builder] lays the replica out at [stage] (logical px) and the frame
/// scales it to the width it gets, so the picture is the same at any phone
/// width or text size. Text inside the stage is not scaled with the system
/// text size (the caption under it is, and carries the instruction alone).
class DemoLoop extends StatefulWidget {
  const DemoLoop({
    super.key,
    required this.period,
    required this.keyFrame,
    required this.semanticsLabel,
    required this.builder,
    this.active = true,
    this.stage = defaultStage,
  });

  /// A short phone screen, portrait (360 × 408, about 7:8). On a 384 dp
  /// phone (384 × 823) the frame is 344 × 390 dp: the tallest box that keeps
  /// every page's first tip whole above the footer at 1.0× text (a 9:16 box
  /// would be 611 dp tall and push all tips off screen).
  /// test/s6_help_demos_test.dart checks it. Real widgets lay out as on a
  /// 360 dp wide phone of this height: MediaQuery's size is the stage.
  static const Size defaultStage = Size(360, 408);

  final Duration period;

  /// The still frame shown under reduced motion (ms into the loop).
  final double keyFrame;

  /// "Animation: a finger holds the name Ben and a 5-second clip plays".
  final String semanticsLabel;
  final DemoBuilder builder;

  /// Only the page on screen runs its clock.
  final bool active;
  final Size stage;

  @override
  State<DemoLoop> createState() => DemoLoopState();
}

class DemoLoopState extends State<DemoLoop> with SingleTickerProviderStateMixin {
  late final AnimationController _clock;
  late final AppLifecycleListener _lifecycle;
  bool _foreground = true;
  bool _still = false;

  /// Whether the loop is ticking now.
  @visibleForTesting
  bool get running => _clock.isAnimating;

  /// Where the loop is, in ms.
  @visibleForTesting
  double get ms => _clock.value * widget.period.inMilliseconds;

  @override
  void initState() {
    super.initState();
    _clock = AnimationController(vsync: this, duration: widget.period);
    final s = WidgetsBinding.instance.lifecycleState;
    _foreground = s == null || s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
    _lifecycle = AppLifecycleListener(onStateChange: (s) {
      _foreground = s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
      _sync();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = context.reduceMotion;
    _sync();
  }

  @override
  void didUpdateWidget(DemoLoop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.period != widget.period) _clock.duration = widget.period;
    _sync();
  }

  void _sync() {
    if (_still) {
      _clock.stop();
      _clock.value = (widget.keyFrame / widget.period.inMilliseconds).clamp(0.0, 1.0);
      return;
    }
    final run = widget.active && _foreground;
    if (run && !_clock.isAnimating) {
      _clock.repeat();
    } else if (!run && _clock.isAnimating) {
      _clock.stop(); // keeps its place; resumes from here
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final stage = widget.stage;
    final period = widget.period.inMilliseconds.toDouble();
    final frame = DecoratedBox(
      // On top: the stage's own fill would cover a background border.
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(HoloRadius.sheet),
        // A clear edge: the stage shares the page's background colour.
        border: Border.all(color: Color.lerp(h.lineStrong, h.textSubtle, .45)!, width: 1.5),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(HoloRadius.sheet - 1.5),
        child: ColoredBox(
          color: h.background,
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox.fromSize(
              size: stage,
              child: MediaQuery(
                // The picture keeps its own text size; the caption scales.
                // The stage is the screen: HoloScreenBackground and anything
                // else that reads the screen size see a phone of this size.
                data: MediaQuery.of(context).copyWith(
                  size: stage,
                  textScaler: TextScaler.noScaling,
                  padding: EdgeInsets.zero,
                  viewPadding: EdgeInsets.zero,
                  viewInsets: EdgeInsets.zero,
                ),
                child: HoloScreenBackground(
                  child: TickerMode(
                    enabled: _still || (widget.active && _foreground),
                    child: AnimatedBuilder(
                      animation: _clock,
                      builder: (context, _) => widget.builder(
                        context,
                        DemoClock(_still ? widget.keyFrame : _clock.value * period, still: _still),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      container: true,
      image: true,
      label: widget.semanticsLabel,
      child: ExcludeSemantics(
        child: IgnorePointer(
          // Real widgets that autofocus (a dialog's button) must not take focus here.
          child: ExcludeFocus(
            child: RepaintBoundary(
              child: AspectRatio(aspectRatio: stage.width / stage.height, child: frame),
            ),
          ),
        ),
      ),
    );
  }
}

/// A whole 9:16 phone screen at a typical phone width (384 × 683 dp),
/// laid out as the app lays it out and scaled to the stage's width (× .9375),
/// of which the stage shows a [window]-tall slice starting [top] dp down the
/// screen ("9:16, cropped to what fits"). Inside, the MediaQuery size is the
/// phone's, so rows wrap and docked chrome (the Record pill, a half-height
/// sheet, a bottom card) sits where it does on the phone, and the screen's
/// ambient background is painted for the whole phone. [top] may move during
/// the loop, but keep it still where the app itself holds still.
///
/// [view] zooms out instead: the stage shows [view] dp of the phone's height
/// (more than [window]), so the phone is drawn narrower than the stage and
/// centred, with the stage's background either side. For a page whose key
/// moment is taller than [window] (the recorder's half sheet, 478 dp).
class DemoPhone extends StatelessWidget {
  const DemoPhone({super.key, this.top = 0, this.view, required this.child});

  static const Size screen = Size(384, 683);

  /// Phone dp → stage px.
  static double get scale => DemoLoop.defaultStage.width / screen.width;

  /// How much of the phone's height the stage shows (435 dp).
  static double get window => DemoLoop.defaultStage.height / scale;

  /// [top] for a window on the bottom of the screen (248 dp).
  static double get bottom => screen.height - window;

  /// Phone dp → stage px for a [view]-tall window (or [scale]).
  static double scaleFor(double? view) => view == null ? scale : DemoLoop.defaultStage.height / view;

  /// Stage px left of the phone for a [view]-tall window (0 without one).
  static double insetFor(double? view) => (DemoLoop.defaultStage.width - screen.width * scaleFor(view)) / 2;

  final double top;
  final double? view;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final s = scaleFor(view);
    final maxTop = screen.height - DemoLoop.defaultStage.height / s;
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: screen.width,
        maxWidth: screen.width,
        minHeight: screen.height,
        maxHeight: screen.height,
        child: Transform.translate(
          offset: Offset(insetFor(view), 0),
          child: Transform.scale(
            scale: s,
            alignment: Alignment.topLeft,
            child: Transform.translate(
              offset: Offset(0, -top.clamp(0.0, maxTop)),
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(size: screen),
                child: HoloScreenBackground(child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Anchors

/// A point on the stage: the centre (or [align] point) of a real widget found
/// by [key], or a fixed spot given as fractions of the stage ([DemoAnchor.at],
/// measured from the start edge, so it mirrors in RTL). [nudge] moves it by
/// stage px (dx mirrors in RTL).
@immutable
class DemoAnchor {
  const DemoAnchor.key(GlobalKey this.key, {this.align = Alignment.center, this.nudge = Offset.zero})
      : fx = 0,
        fy = 0;
  const DemoAnchor.at(this.fx, this.fy, {this.nudge = Offset.zero})
      : key = null,
        align = Alignment.center;

  final GlobalKey? key;
  final Alignment align;
  final double fx, fy;
  final Offset nudge;

  /// The point in [stage]'s coordinates; null when [key] isn't laid out.
  Offset? resolve(RenderBox stage, TextDirection dir) {
    final rtl = dir == TextDirection.rtl;
    final n = Offset(rtl ? -nudge.dx : nudge.dx, nudge.dy);
    final k = key;
    if (k == null) {
      final s = stage.size;
      return Offset((rtl ? 1 - fx : fx) * s.width, fy * s.height) + n;
    }
    // A widget removed this frame is still registered but inactive during
    // paint, and reading its render object throws: treat it as gone.
    final ctx = k.currentContext;
    if (ctx is! Element || ctx.renderObject is! RenderBox) return null;
    final box = ctx.renderObject! as RenderBox;
    if (!box.attached || !box.hasSize) return null;
    final local = align.alongSize(box.size);
    final m = box.getTransformTo(stage);
    return MatrixUtils.transformPoint(m, local) + n;
  }
}

/// Paints [child] centred on a point that travels from [from] to [to]
/// ([travel] 0 → 1). Fill the stage with it (Positioned.fill): the anchors
/// are resolved against this box at paint time, after layout, so they follow
/// the real widgets wherever they are (RTL, large text, mid-animation).
class DemoAnchored extends SingleChildRenderObjectWidget {
  const DemoAnchored({super.key, required this.from, this.to, this.travel = 0, this.curve, super.child});

  final DemoAnchor from;
  final DemoAnchor? to;
  final double travel;

  /// Bends the path: the point is lifted by `curve * distance` at mid-travel
  /// (a finger moves in an arc, not a ruler line).
  final double? curve;

  @override
  RenderDemoAnchored createRenderObject(BuildContext context) =>
      RenderDemoAnchored(from, to, travel, curve ?? 0, Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, RenderDemoAnchored renderObject) {
    renderObject
      ..from = from
      ..to = to
      ..travel = travel
      ..bend = curve ?? 0
      ..dir = Directionality.of(context)
      ..markNeedsPaint();
  }
}

class RenderDemoAnchored extends RenderProxyBox {
  RenderDemoAnchored(this.from, this.to, this.travel, this.bend, this.dir);

  DemoAnchor from;
  DemoAnchor? to;
  double travel;
  double bend;
  TextDirection dir;

  @override
  void performLayout() {
    size = constraints.biggest;
    child?.layout(constraints.loosen(), parentUsesSize: true);
  }

  /// The current point, or null while an anchor isn't laid out.
  Offset? get point {
    final a = from.resolve(this, dir);
    if (a == null) return null;
    final t = to;
    if (t == null || travel <= 0) return a;
    final b = t.resolve(this, dir);
    if (b == null) return a;
    final p = Offset.lerp(a, b, travel)!;
    if (bend == 0) return p;
    final d = b - a;
    final lift = math.sin(math.pi * travel) * bend * d.distance;
    // Perpendicular, toward the top of the stage.
    final normal = d.distance == 0 ? Offset.zero : Offset(d.dy, -d.dx) / d.distance;
    return p + (normal.dy > 0 ? -normal : normal) * lift;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    final p = point;
    if (p == null) return;
    context.paintChild(c, offset + p - c.size.center(Offset.zero));
  }

  /// Where [paint] puts the child, so anchors on widgets inside it (a menu
  /// placed by an anchor) resolve where they are drawn.
  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final p = point;
    if (p == null) return;
    final o = p - child.size.center(Offset.zero);
    transform.translateByDouble(o.dx, o.dy, 0, 1);
  }
}

// ---------------------------------------------------------------------------
// Finger

/// The soft, translucent fingertip. [press] squeezes it (a tap), [hold] fills
/// a ring around it (a long press), [ripple] spreads a ring outward as it
/// lands, [opacity] brings it in and out. [mark] draws the still touch mark
/// used under reduced motion (a dot with a full ring).
class DemoFinger extends StatelessWidget {
  const DemoFinger({
    super.key,
    this.press = 0,
    this.hold = 0,
    this.ripple = 0,
    this.opacity = 1,
    this.mark = false,
  });

  final double press, hold, ripple, opacity;
  final bool mark;

  static const double size = 64;

  @override
  Widget build(BuildContext context) {
    if (opacity <= 0 && !mark) return const SizedBox.square(dimension: size);
    final h = context.holo;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _FingerPainter(
          dot: h.isDark ? Colors.white : h.text,
          ring: h.accentInk,
          press: press,
          hold: mark ? 0 : hold,
          ripple: mark ? 0 : ripple,
          opacity: mark ? 1 : opacity.clamp(0.0, 1.0),
          mark: mark,
        ),
      ),
    );
  }
}

class _FingerPainter extends CustomPainter {
  _FingerPainter({
    required this.dot,
    required this.ring,
    required this.press,
    required this.hold,
    required this.ripple,
    required this.opacity,
    required this.mark,
  });

  final Color dot, ring;
  final double press, hold, ripple, opacity;
  final bool mark;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    const r = 15.0;
    final fill = Paint()..color = dot.withValues(alpha: .26 * opacity);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = dot.withValues(alpha: .55 * opacity);
    final rr = r * (1 - .14 * press);
    if (ripple > 0 && ripple < 1) {
      canvas.drawCircle(
        c,
        r + 14 * ripple,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = ring.withValues(alpha: .5 * (1 - ripple) * opacity),
      );
    }
    canvas.drawCircle(c, rr, fill);
    canvas.drawCircle(c, rr, edge);
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = ring.withValues(alpha: opacity);
    if (mark) {
      canvas.drawCircle(c, r + 6, ringPaint..strokeWidth = 2);
    } else if (hold > 0) {
      canvas.drawCircle(
        c,
        r + 6,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = ring.withValues(alpha: .18 * opacity),
      );
      canvas.drawArc(Rect.fromCircle(center: c, radius: r + 6), -math.pi / 2, 2 * math.pi * hold.clamp(0.0, 1.0), false, ringPaint);
    }
  }

  @override
  bool shouldRepaint(_FingerPainter o) =>
      o.press != press || o.hold != hold || o.ripple != ripple || o.opacity != opacity || o.mark != mark || o.dot != dot || o.ring != ring;
}

/// One finger move on the timeline: it fades in at [from], travels to [to]
/// over [moveA]..[moveB], and then does its gesture.
///
/// - tap: press over [downA]..[downA]+120 and release with a ripple.
/// - hold: press at [downA], the ring fills until [holdB].
/// - drag: hold, then travel along [dragTo] over [dragA]..[dragB].
/// The finger fades out over [outA]..[outA]+200.
@immutable
class FingerMove {
  const FingerMove({
    required this.from,
    this.to,
    this.inA = 0,
    this.moveA = 0,
    this.moveB = 0,
    required this.downA,
    this.holdB,
    this.dragTo,
    this.dragA,
    this.dragB,
    required this.outA,
  });

  final DemoAnchor from;
  final DemoAnchor? to;
  final double inA, moveA, moveB, downA;
  final double? holdB;
  final DemoAnchor? dragTo;
  final double? dragA, dragB;
  final double outA;

  bool get isHold => holdB != null;
}

/// Draws [move] at [clock]; nothing outside its time window. Put it last in
/// the stage's Stack, inside Positioned.fill. Under reduced motion pass
/// [mark] to draw the still touch mark where the finger lands.
class DemoFingerLayer extends StatelessWidget {
  const DemoFingerLayer({super.key, required this.clock, required this.moves});

  final DemoClock clock;
  final List<FingerMove> moves;

  @override
  Widget build(BuildContext context) {
    final t = clock;
    FingerMove? m;
    for (final x in moves) {
      if (t.ms >= x.inA && t.ms < x.outA + 200) m = x;
    }
    if (m == null) return const SizedBox.shrink();
    final dragging = m.dragTo != null && m.dragA != null && t.after(m.dragA!);
    final upAt = m.isHold ? (m.dragB ?? m.holdB!) : m.downA + 120;
    final down = t.after(m.downA) && t.ms < upAt + (m.isHold ? 0 : 0);
    final press = down ? t.span(m.downA, m.downA + 90) : 1 - t.span(upAt, upAt + 120);
    final hold = m.isHold ? t.span(m.downA, m.holdB!, Curves.linear) * (t.ms < upAt + 1 ? 1 : 0) : 0.0;
    final ripple = m.isHold ? 0.0 : (t.within(upAt, upAt + 400) ? t.span(upAt, upAt + 400, Curves.easeOut) : 0.0);
    final opacity = t.span(m.inA, m.inA + 200) * (1 - t.span(m.outA, m.outA + 200));
    final DemoAnchor from;
    final DemoAnchor? to;
    final double travel;
    if (dragging) {
      from = m.to ?? m.from;
      to = m.dragTo;
      travel = t.span(m.dragA!, m.dragB!, HoloMotion.inOut);
    } else {
      from = m.from;
      to = m.to;
      travel = m.to == null ? 0 : t.span(m.moveA, m.moveB, HoloMotion.inOut);
    }
    return DemoAnchored(
      from: from,
      to: to,
      travel: travel,
      curve: dragging ? 0.08 : 0.12,
      child: DemoFinger(
        press: t.still ? 1 : press,
        hold: hold,
        ripple: ripple,
        opacity: opacity,
        mark: t.still,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared stand-ins

/// The app's toast ([ToastFace]: the host's capsule and body), coming in at
/// [inAt] and leaving from [outAt] (ms on [clock]: its time ran out, or Undo
/// or its action was tapped), moving as the host moves it ([ToastMotion]):
/// - with an [origin] (Home's Record pill, which every toast on Home grows
///   out of): a sliver at the pill's top edge grows into the capsule on the
///   originIn spring while its content fades in and un-blurs (340 ms, from
///   18 %); it leaves back into the pill (originOut, the content first, the
///   capsule fading over the last 40 % of 240 ms).
/// - without (any other page): it fades in (160 ms) and rises 16 dp from
///   .96 on the toastIn spring while its content un-blurs (280 ms); it leaves
///   with a 180 ms fade, dropping 8 dp.
/// The host's queue, timer and swipe are not here. [kind] defaults to what
/// the app infers from the message ([inferToastKind]); [undo] adds the Undo
/// pill whose ring drains with [ring]; [action] adds an action pill ("Open").
class DemoToast extends StatelessWidget {
  const DemoToast({
    super.key,
    required this.message,
    required this.clock,
    required this.inAt,
    this.outAt = double.infinity,
    this.origin,
    this.undo = false,
    this.sub,
    this.kind,
    this.action,
    this.ring = 1,
  });

  final String message;
  final String? sub;
  final bool undo;
  final ToastKind? kind;
  final String? action;
  final double ring;
  final DemoClock clock;
  final double inAt;
  final double outAt;
  final GlobalKey? origin;

  /// [spring]'s progress (0 → 1) [elapsed] ms after it started.
  static double _spring(HoloSpring spring, double elapsed) {
    final d = SpringCurve.recommendedDuration(spring);
    return SpringCurve(spring, d).transform((elapsed / d.inMilliseconds).clamp(0.0, 1.0));
  }

  static double _ms(Duration d) => d.inMilliseconds.toDouble();

  @override
  Widget build(BuildContext context) {
    final ms = clock.ms;
    if (ms < inAt) return const SizedBox.shrink();
    final out = ms - outAt; // ≥ 0 once it is leaving
    Widget face(double content, {required bool fromOrigin}) {
      final c = ToastMotion.content(content, origin: fromOrigin);
      return ToastFace(
        ring: ring,
        contentBlur: ToastMotion.maxBlur * (1 - c),
        contentOpacity: fromOrigin ? c : 1,
        toast: HoloToast(
          id: 0,
          contentId: 0,
          message: message,
          sub: sub,
          kind: kind ?? inferToastKind(message),
          duration: Duration.zero,
          undo: undo ? () {} : null,
          action: action == null ? null : ToastAction(action!, () {}),
        ),
      );
    }

    final pill = origin;
    if (pill != null) {
      final double o, content, fade;
      if (out < 0) {
        o = _spring(ToastMotion.originIn, ms - inAt);
        content = ((ms - inAt) / _ms(ToastMotion.originContent)).clamp(0.0, 1.0);
        fade = 1;
      } else {
        final back = _ms(SpringCurve.recommendedDuration(ToastMotion.originOut));
        if (out >= math.max(back, _ms(ToastMotion.originFadeOut))) return const SizedBox.shrink();
        o = 1 - _spring(ToastMotion.originOut, out);
        content = 1 - HoloMotion.out.transform((out / _ms(ToastMotion.originContentOut)).clamp(0.0, 1.0));
        fade = 1 - ToastMotion.originFadeOutCurve.transform((out / _ms(ToastMotion.originFadeOut)).clamp(0.0, 1.0));
      }
      return _DemoToastGrow(
        origin: pill,
        o: o,
        opacity: (fade * ToastMotion.seedFade(o)).clamp(0.0, 1.0),
        child: face(content, fromOrigin: true),
      );
    }

    final double e, content, fade, drop;
    if (out < 0) {
      e = _spring(HoloMotion.toastIn, ms - inAt);
      content = ((ms - inAt) / _ms(ToastMotion.plainContent)).clamp(0.0, 1.0);
      fade = HoloMotion.out.transform(((ms - inAt) / _ms(HoloMotion.xs)).clamp(0.0, 1.0));
      drop = 0;
    } else {
      if (out >= _ms(HoloMotion.toastExit)) return const SizedBox.shrink();
      e = 1;
      content = 1;
      drop = HoloMotion.out.transform(out / _ms(HoloMotion.toastExit));
      fade = 1 - drop;
    }
    if (fade <= 0) return const SizedBox.shrink();
    return Opacity(
      opacity: fade.clamp(0.0, 1.0),
      child: Transform.translate(
        offset: Offset(0, ToastMotion.rise * (1 - e) + ToastMotion.drop * drop),
        child: Transform.scale(
          scale: ToastMotion.plainScale + (1 - ToastMotion.plainScale) * e,
          alignment: Alignment.bottomCenter,
          child: face(content, fromOrigin: false),
        ),
      ),
    );
  }
}

/// Paints a toast growing out of [origin] as the host does: shifted from the
/// sliver at the origin's edge toward its place, clipped from the sliver's
/// size to the capsule ([ToastOriginClipper]), at [opacity]. The origin is
/// measured at paint time in the toast's own coordinates, so the scaled
/// phone doesn't skew it.
class _DemoToastGrow extends SingleChildRenderObjectWidget {
  const _DemoToastGrow({required this.origin, required this.o, required this.opacity, required super.child});
  final GlobalKey origin;
  final double o;
  final double opacity;

  @override
  _RenderDemoToastGrow createRenderObject(BuildContext context) => _RenderDemoToastGrow(origin, o, opacity);

  @override
  void updateRenderObject(BuildContext context, _RenderDemoToastGrow r) => r
    ..origin = origin
    ..o = o
    ..opacity = opacity;
}

class _RenderDemoToastGrow extends RenderProxyBox {
  _RenderDemoToastGrow(this._origin, this._o, this._opacity);

  GlobalKey _origin;
  set origin(GlobalKey v) {
    if (v == _origin) return;
    _origin = v;
    markNeedsPaint();
  }

  double _o;
  set o(double v) {
    if (v == _o) return;
    _o = v;
    markNeedsPaint();
  }

  double _opacity;
  set opacity(double v) {
    if (v == _opacity) return;
    _opacity = v;
    markNeedsPaint();
  }

  final _clip = LayerHandle<ClipPathLayer>();
  final _fade = LayerHandle<OpacityLayer>();

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    final alpha = (_opacity * 255).round();
    if (c == null || alpha <= 0) {
      _clip.layer = null;
      _fade.layer = null;
      return;
    }
    final box = _origin.currentContext?.findRenderObject();
    var shift = Offset.zero;
    Path? path;
    if (_o < 0.999 && box is RenderBox && box.attached && box.hasSize) {
      final rect = MatrixUtils.transformRect(box.getTransformTo(this), Offset.zero & box.size);
      final (delta, seed) = ToastMotion.seed(rect, Offset.zero & size);
      shift = delta * (1 - _o);
      path = ToastOriginClipper(seed, _o).getClip(size);
    }
    _fade.layer = context.pushOpacity(offset + shift, alpha, (context, offset) {
      if (path == null) {
        _clip.layer = null;
        context.paintChild(c, offset);
        return;
      }
      _clip.layer = context.pushClipPath(
        needsCompositing,
        offset,
        Offset.zero & size,
        path,
        (context, offset) => context.paintChild(c, offset),
        oldLayer: _clip.layer,
      );
    }, oldLayer: _fade.layer);
  }

  @override
  void dispose() {
    _clip.layer = null;
    _fade.layer = null;
    super.dispose();
  }
}

/// MorphingTray's first step, from the tray's own pieces: the glass panel
/// ([MorphingTrayPanel]), the header ([MorphingTrayHeader]: the grab handle,
/// the hidden back button, the centred [title], ✕) and the body padding
/// ([MorphingTray.bodyPadding]). The tray itself is a route, so the demos
/// can't show it; this is what it paints. [content] fades the content in as
/// GrowFrom does while the tray grows out of a control. [scrolls]: the body
/// sits in the tray's scroll view and takes what room is left (the slot must
/// bound the height).
class DemoTray extends StatelessWidget {
  const DemoTray({super.key, required this.title, required this.body, this.content = 1, this.scrolls = false, this.back = 0});
  final String title;
  final Widget body;
  final double content;
  final bool scrolls;

  /// The back arrow's opacity: 0 on a first step, 1 on a later one (the
  /// tray fades it in as it moves on).
  final double back;

  /// Finds the tray's ✕ for [DemoFind].
  static bool isClose(Widget w) => w is HoloRoundButton && w.icon == HoloIcons.close;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    Widget padded = Padding(padding: MorphingTray.bodyPadding(), child: body);
    if (scrolls) {
      padded = Flexible(child: SingleChildScrollView(physics: const NeverScrollableScrollPhysics(), child: padded));
    }
    return MorphingTrayPanel(
      child: Opacity(
        opacity: content.clamp(0.0, 1.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MorphingTrayHeader(
              // The first step: back is there but hidden.
              back: ExcludeSemantics(
                child: Opacity(
                  opacity: back.clamp(0.0, 1.0),
                  child: HoloRoundButton(icon: HoloIcons.back, semanticLabel: 'Back', iconColor: h.text, onTap: null),
                ),
              ),
              title: Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: h.textStyles.barTitle.copyWith(height: 1.3),
              ),
              onClose: () {},
            ),
            padded,
          ],
        ),
      ),
    );
  }
}

/// Bottom-centred slot for a [DemoToast]: by default where the host rests a
/// toast with nothing to sit above (24 dp up).
class DemoToastSlot extends StatelessWidget {
  const DemoToastSlot({super.key, required this.child, this.bottom = HoloSpace.s6});
  final Widget child;
  final double bottom;

  @override
  Widget build(BuildContext context) => Positioned(
        left: 16,
        right: 16,
        bottom: bottom,
        child: Center(child: child),
      );
}

/// A dim over the page while a card or dialog is up (stand-in for the
/// overlay's blurred snapshot).
class DemoScrim extends StatelessWidget {
  const DemoScrim({super.key, required this.t});
  final double t;

  @override
  Widget build(BuildContext context) {
    if (t <= 0) return const SizedBox.shrink();
    return Positioned.fill(child: ColoredBox(color: context.holo.overlayScrim.withValues(alpha: context.holo.overlayScrim.a * t)));
  }
}

// ---------------------------------------------------------------------------
// Fixture data

/// A recording row's data for the demos (never stored).
Recording demoRecording(String id, String title, {String folder = 'Default', int minutes = 18, int daysAgo = 0, int hour = 9}) {
  final now = DateTime.now();
  return Recording(
    id: id,
    title: title,
    folder: folder,
    audioFilePath: '',
    durationMs: minutes * 60000 + 5000,
    fileSize: 0,
    isTranscribed: true,
    createdAt: DateTime(now.year, now.month, now.day - daysAgo, hour, 5),
    jobStatus: JobStatus.idle,
  );
}

/// A transcript row whose summary's first line shows under the title.
Transcript demoTranscript(String recordingId, String summary) => Transcript(
      id: 't-$recordingId',
      recordingId: recordingId,
      fullText: '',
      summary: summary,
      createdAt: DateTime(2026),
      summaryStatus: SummaryStatus.idle,
    );

/// One transcript line for the demos.
TranscriptSegment demoSegment(int i, String speakerId, String name, int startS, int endS, String text) => TranscriptSegment(
      id: i,
      transcriptId: 'demo',
      speakerId: speakerId,
      speakerLabel: name,
      startMs: startS * 1000,
      endMs: endS * 1000,
      segmentText: text,
      orderIndex: i,
    );

/// Lets a column of rows run past the bottom of the stage, clipped (a list
/// that continues below the frame).
class DemoOverflow extends StatelessWidget {
  const DemoOverflow({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minHeight: 0,
          maxHeight: double.infinity,
          child: child,
        ),
      );
}
