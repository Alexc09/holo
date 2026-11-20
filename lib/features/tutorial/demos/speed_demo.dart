// Help demo scene: hold the player's speed chip for the speed slider, slide
// up to 1.7× and let go ("The player" tip). RecordingTabsDemo plays it after
// the line tap, cross-fading from the playing transcript.
//
// The recording at its top (recording_top_demo.dart), zoomed out so the
// whole slider fits (the stage shows the phone's top [DemoSpeedScene.view]
// dp). As the real chip and SpeedSlider on this 384 × 683 phone:
// - At the 400 ms hold the card opens right of the chip (fade + a 6 dp rise
//   from .96, 180 ms ease-out), placed as SpeedSlider.show places it: its
//   thumb level with the finger where it fits, else 8 dp under the top.
// - Still holding, the finger slides up past the 4 dp slop and the speed
//   follows at SpeedSlider's rate (the track's, or faster when the room
//   above the chip is short), snapped onto the slider's stops; the thumb
//   follows the finger, and the value bubble and the chip show each speed.
// - Letting go closes it (120 ms fade); the thumb settles and the chip keeps
//   1.7×. The player keeps playing, faster from then on.
//
// Real widgets: DemoRecordingTop (PlayerCardView with its speed chip, …) and
// SpeedSliderCard (its track, dots, thumb and bubble, fed the speed and the
// finger's thumb position as SpeedSlider feeds them). Stand-ins: the overlay
// layer around the card (SpeedSlider's private layer: the same placement and
// open and close motion).

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../transcription/widgets/recording_player.dart' show SpeedScale;
import '../../transcription/widgets/speed_slider.dart';
import 'chat_demo.dart' show DemoFind;
import 'demo_kit.dart';
import 'recording_top_demo.dart';

class DemoSpeedScene extends StatefulWidget {
  const DemoSpeedScene({super.key, required this.clock, required this.from, required this.playFrom});

  final DemoClock clock;

  /// Where the player is at [playFrom] (ms on [clock]); it plays on from there.
  final Duration from;
  final double playFrom;

  // The timeline (ms on the loop's clock).
  static const fingerIn = 5600.0;
  static const holdDown = 6300.0;
  static const open = holdDown + 400; // SpeedSliderSpec.holdDelay
  static const slideA = 7100.0, slideB = 8100.0;
  static const release = 8700.0;

  /// The speed the finger slides to.
  static const target = 1.7;

  /// How much of the phone's height the stage shows, from its top: the
  /// whole slider card.
  static const double view = 500;

  @override
  State<DemoSpeedScene> createState() => _DemoSpeedSceneState();
}

class _DemoSpeedSceneState extends State<DemoSpeedScene> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  final _position = ValueNotifier(Duration.zero);
  final _speed = ValueNotifier(1.0);
  final _live = ValueNotifier<double?>(null);
  final _phone = GlobalKey();
  final _card = GlobalKey();

  /// The speed chip at 1× (phone dp), measured after layout.
  Rect? _chip;

  @override
  void dispose() {
    _tabs.dispose();
    _position.dispose();
    _speed.dispose();
    _live.dispose();
    super.dispose();
  }

  static bool _isChip(Widget w) => w is HoloPressable && (w.semanticLabel?.startsWith('Playback speed') ?? false);

  /// The chip's rect on the phone, while it shows 1× (as when the hold starts:
  /// the slider stays where it opened).
  void _measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _speed.value != 1) return;
      final chip = DemoFind(_card, _isChip).box();
      final phone = _phone.currentContext?.findRenderObject();
      if (chip == null || phone is! RenderBox || !phone.attached) return;
      final r = MatrixUtils.transformRect(chip.getTransformTo(phone), Offset.zero & chip.size);
      final old = _chip;
      if (old != null && (r.topLeft - old.topLeft).distance < .5 && (r.bottomRight - old.bottomRight).distance < .5) return;
      setState(() => _chip = r);
    });
  }

  @override
  Widget build(BuildContext context) {
    _measure();
    final t = widget.clock;
    const screen = DemoPhone.screen;
    const s = DemoSpeedScene.release;

    // The player plays on, at 1.7× after the slide.
    final played = math.max(0.0, t.ms - widget.playFrom) + (DemoSpeedScene.target - 1) * math.max(0.0, t.ms - s);
    _position.value = widget.from + Duration(milliseconds: played.round());

    final pad = MediaQuery.paddingOf(context);
    final fit = SpeedSliderSpec.fit(screen.height - pad.vertical);
    final chip = _chip;

    // The slide (SpeedSlider.slideBy): dp up from where the hold began, at
    // the speed per dp SpeedSlider works out for a hold at 1× here.
    var speed = 1.0;
    double? live;
    Widget? card;
    FingerMove? finger;
    if (chip != null) {
      final fingerY = chip.center.dy;
      const range = SpeedScale.max - SpeedScale.min;
      final up = math.max(range / fit.length, (SpeedScale.max - 1) / math.max(fingerY - SpeedSliderSpec.edge, 1));
      final dy = (DemoSpeedScene.target - 1) / up * t.span(DemoSpeedScene.slideA, DemoSpeedScene.slideB, HoloMotion.inOut);
      if (dy >= 4) {
        final raw = 1 + dy * up;
        speed = SpeedScale.snap(raw.clamp(SpeedScale.min, SpeedScale.max));
        if (t.ms < s) live = SpeedSliderSpec.frac(raw);
      }

      // SpeedSlider's placement: right of the chip (left if no room), the
      // thumb at 1× level with the finger, inside the top and bottom.
      const w = SpeedSliderSpec.width;
      final h = SpeedSliderSpec.cardHeight(fit.length, title: fit.title);
      var left = chip.right + SpeedSliderSpec.gap;
      if (left + w > screen.width - SpeedSliderSpec.edge) left = chip.left - SpeedSliderSpec.gap - w;
      left = math.max(left, SpeedSliderSpec.edge);
      final minTop = pad.top + SpeedSliderSpec.topGap;
      final maxTop = math.max(minTop, screen.height - pad.bottom - SpeedSliderSpec.edge - h);
      final thumb = SpeedSliderSpec.trackTop(title: fit.title) + SpeedSliderSpec.thumbY(1, fit.length);
      final top = (fingerY - thumb).clamp(minTop, maxTop);

      if (t.within(DemoSpeedScene.open, s + 120)) {
        // Open: 180 ms ease-out; close: the same curve back over 120 ms.
        final lin = t.ms < s ? t.span(DemoSpeedScene.open, DemoSpeedScene.open + 180, Curves.linear) : 1 - t.span(s, s + 120, Curves.linear);
        final k = HoloMotion.out.transform(lin.clamp(0.0, 1.0));
        card = Positioned(
          left: left,
          top: top,
          child: Opacity(
            opacity: k,
            child: Transform.translate(
              offset: Offset(0, (1 - k) * SpeedSliderSpec.rise),
              child: Transform.scale(
                scale: SpeedSliderSpec.fromScale + (1 - SpeedSliderSpec.fromScale) * k,
                alignment: Alignment.centerLeft,
                child: SpeedSliderCard(speed: _speed, live: _live, length: fit.length, title: fit.title, onChanged: (_) {}),
              ),
            ),
          ),
        );
      }

      final at = _PhonePoint(_phone, chip.center - Offset(0, dy));
      finger = FingerMove(
        from: _PhonePoint(_phone, chip.center + const Offset(40, 90)),
        to: at,
        inA: DemoSpeedScene.fingerIn,
        moveA: DemoSpeedScene.fingerIn + 100,
        moveB: DemoSpeedScene.fingerIn + 550,
        downA: DemoSpeedScene.holdDown,
        holdB: DemoSpeedScene.open,
        dragTo: at,
        dragA: DemoSpeedScene.open,
        dragB: s,
        outA: s + 100,
      );
    }
    // Before the card builds: it reads them as SpeedSlider's listeners do.
    _speed.value = speed;
    _live.value = live;

    return Stack(
      children: [
        DemoPhone(
          view: DemoSpeedScene.view,
          child: SizedBox.fromSize(
            key: _phone,
            size: screen,
            child: Stack(
              children: [
                DemoRecordingTop(tabs: _tabs, position: _position, cardKey: _card, playing: true, speed: speed),
                ?card,
              ],
            ),
          ),
        ),
        if (finger != null) Positioned.fill(child: DemoFingerLayer(clock: t, moves: [finger])),
      ],
    );
  }
}

/// A fixed point on the phone (dp from its top-left corner, as measured, so
/// already where RTL puts it), found through [key] on the phone's screen box.
class _PhonePoint extends DemoAnchor {
  const _PhonePoint(super.key, this.point) : super.key();

  final Offset point;

  @override
  Offset? resolve(RenderBox stage, TextDirection dir) {
    final ctx = key!.currentContext;
    if (ctx is! Element || ctx.renderObject is! RenderBox) return null;
    final box = ctx.renderObject! as RenderBox;
    if (!box.attached || !box.hasSize) return null;
    return MatrixUtils.transformPoint(box.getTransformTo(stage), point);
  }
}
