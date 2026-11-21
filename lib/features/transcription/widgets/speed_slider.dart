import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/glass_surface.dart';
import 'recording_player.dart' show RecordingPlayer, SpeedScale;

/// Hold the player's speed chip = the speed slider: at the 400 ms hold (light
/// haptic) a narrow glass card opens beside the chip with Settings › Models &
/// defaults › Parallel chunks' slider turned upright (NumberSlider's 28 dp
/// gradient track, white thumb, detent dots, glass value bubble and springs;
/// not its power-up at the top end): 3× at the
/// top and 0.1× at the bottom, in 0.1 steps plus 0.75× and 1.25×. Dots mark
/// the tap cycle's speeds (0.5, 0.75, 1, 1.25, 1.5, 2); the thumb snaps onto
/// one within 0.05, with a selection tick (the only stops that tick). The
/// speed ("1.3×") rolls in a bubble beside the thumb, clear of the finger,
/// and the audio follows as it moves.
///
/// Like the Home row's hold menu: still holding, slide up (faster) or down
/// (slower) and let go to close. Let go without sliding and it stays open for
/// taps and drags on the track; a tap outside, [SpeedSliderSpec.idle] without
/// a touch, or leaving the page closes it.
///
/// Placement: right of the chip (left of it if there is no room), its thumb
/// level with the finger where the screen allows, else kept 8 dp under the
/// status bar and 12 dp above the bottom inset. The track is
/// [SpeedSliderSpec.trackLength] tall, shorter where the screen is short (the
/// "Speed" title goes first). Open: fade + a 6 dp rise from .96, 180 ms
/// ease-out; reduced motion: a 120 ms fade. Close: a 120 ms fade.
abstract final class SpeedSliderSpec {
  static const double width = 128;
  static const double radius = 22;
  static const double padding = HoloSpace.s3;

  /// NumberSlider's track: 28 dp thick, a 24 dp thumb 2 dp inside it; the
  /// thumb's centre travels between 14 dp from either end.
  static const double thumb = 28;

  /// Track ↔ the value bubble beside it (NumberSlider's 8 dp above it).
  static const double bubbleGap = 8;

  /// The "Speed" title row, and the gap under it.
  static const double titleHeight = 24;
  static const double titleGap = 4;

  /// The "3×" and "0.1×" rows above and below the track.
  static const double endLabelHeight = 18;

  /// The track's length where it fits: about 12 dp (2 mm) per 0.1 step.
  static const double trackLength = 360;

  /// The shortest track (very short screens).
  static const double minTrackLength = 80;

  /// Below this much track, the title row is left out to make room.
  static const double titleNeedsTrack = 200;

  /// Hold this long on the speed chip (the Home row's hold menu's 400 ms).
  static const Duration holdDelay = Duration(milliseconds: 400);

  /// Card ↔ chip.
  static const double gap = 8;

  /// Card ↔ the screen's sides and bottom inset; the finger's slide room ends
  /// this far from the screen's top and bottom.
  static const double edge = 12;

  /// Card top ↔ the status bar.
  static const double topGap = 8;

  /// Left open (no slide): closes after this long without a touch.
  static const Duration idle = Duration(seconds: 5);

  static const double rise = 6;
  static const double fromScale = .96;
  static const Duration open = Duration(milliseconds: 180);
  static const Duration openReduced = Duration(milliseconds: 120);
  static const Duration close = Duration(milliseconds: 120);

  static double _chrome(bool title) =>
      2 * padding + 2 * endLabelHeight + thumb + (title ? titleHeight + titleGap : 0);

  /// The track's length and whether the title shows, for a screen with
  /// [height] dp between the status bar and the bottom inset.
  static ({double length, bool title}) fit(double height) {
    final room = height - topGap - edge;
    final withTitle = room - _chrome(true);
    if (withTitle >= titleNeedsTrack) return (length: withTitle.clamp(minTrackLength, trackLength), title: true);
    return (length: (room - _chrome(false)).clamp(minTrackLength, trackLength), title: false);
  }

  /// The card's height around a track [length] long.
  static double cardHeight(double length, {required bool title}) => _chrome(title) + length;

  /// Card top → the top of the track's box (the thumb's centre at 3× is
  /// [thumb] / 2 below it).
  static double trackTop({required bool title}) => padding + (title ? titleHeight + titleGap : 0) + endLabelHeight;

  /// 0–1 along the track for speed [v] (0.1× = 0, 3× = 1).
  static double frac(double v) => (v - SpeedScale.min) / (SpeedScale.max - SpeedScale.min);

  /// The speed at [frac] along the track, snapped onto [SpeedScale.values].
  static double at(double frac) =>
      SpeedScale.snap(SpeedScale.min + frac.clamp(0.0, 1.0) * (SpeedScale.max - SpeedScale.min));

  /// Track box top → the thumb's centre at speed [v].
  static double thumbY(double v, double length) => thumb / 2 + (1 - frac(v)) * length;
}

/// One speed slider at a time, in the app's overlay.
class SpeedSlider {
  SpeedSlider._(
    this._onChanged,
    double speed, {
    required this.length,
    required this.title,
    required double above,
    required double below,
  }) : value = ValueNotifier(SpeedScale.round(speed)) {
    // Speed per dp each way: the track's, 1:1 with the finger, or more where
    // the finger has less room to the screen's top or bottom than the rest
    // of the range needs, so 0.1× and 3× stay in reach.
    const range = SpeedScale.max - SpeedScale.min;
    final from = value.value;
    _up = math.max(range / length, (SpeedScale.max - from) / math.max(above, 1));
    _down = math.max(range / length, (from - SpeedScale.min) / math.max(below, 1));
  }

  final ValueChanged<double> _onChanged;
  late final double _up;
  late final double _down;

  /// The track's length (dp) and whether the "Speed" title shows.
  final double length;
  final bool title;

  /// The speed shown (the player follows through [_onChanged]).
  final ValueNotifier<double> value;

  /// Where the holding finger has put the thumb (0–1 from 0.1× to 3×,
  /// beyond while it overshoots); null when it isn't sliding.
  final ValueNotifier<double?> live = ValueNotifier(null);

  /// Set while it fades out.
  final ValueNotifier<bool> closing = ValueNotifier(false);

  OverlayEntry? _entry;
  Timer? _idle;
  late final double _slideFrom = value.value;
  bool _slid = false;

  static SpeedSlider? _current;

  /// The open slider, if any (tests).
  static SpeedSlider? get current => _current;

  bool get isOpen => _entry != null && !closing.value;

  /// Opens the slider beside [anchor] (the chip's global rect) at [speed];
  /// [onChanged] gets every new speed as it moves. [finger]: where the hold
  /// is (global): the thumb opens level with it. Only [release] (the holding
  /// finger came up) starts the idle close, so a screen reader's long press
  /// leaves it open until a tap outside.
  static SpeedSlider show(
    BuildContext context, {
    required Rect anchor,
    required double speed,
    required ValueChanged<double> onChanged,
    Offset? finger,
  }) {
    _current?._remove();
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final fit = SpeedSliderSpec.fit(size.height - pad.vertical);
    final y = finger?.dy ?? anchor.center.dy;
    final s = SpeedSlider._(
      onChanged,
      speed,
      length: fit.length,
      title: fit.title,
      above: y - SpeedSliderSpec.edge,
      below: size.height - pad.bottom - SpeedSliderSpec.edge - y,
    );
    HoloHaptics.light();
    s._entry = OverlayEntry(builder: (_) => _SpeedSliderLayer(slider: s, anchor: anchor, fingerY: y));
    Overlay.of(context).insert(s._entry!);
    _current = s;
    return s;
  }

  /// A new speed (snapped and on the grid already): shown, played, and a
  /// selection tick when it lands on one of the tap cycle's speeds
  /// ([RecordingPlayer.speeds]: 0.5, 0.75, 1, 1.25, 1.5, 2), none between.
  void set(double speed) {
    if (!isOpen || speed == value.value) return;
    if (RecordingPlayer.speeds.contains(speed)) HoloHaptics.selection();
    value.value = speed;
    _onChanged(speed);
  }

  /// Still holding after the long press: the finger moved [dy] from where the
  /// hold began (up is negative = faster), 1:1 with the track, or faster
  /// toward a screen edge too near to fit the rest of the range.
  void slideBy(double dy) {
    if (!isOpen) return;
    if (!_slid && dy.abs() < 4) return;
    _slid = true;
    final raw = _slideFrom - dy * (dy < 0 ? _up : _down);
    live.value = SpeedSliderSpec.frac(raw);
    set(SpeedScale.snap(raw.clamp(SpeedScale.min, SpeedScale.max)));
  }

  /// The holding finger came up: after a slide it closes; else it stays open
  /// for taps and drags, closing after [SpeedSliderSpec.idle] untouched.
  void release() {
    if (!isOpen) return;
    live.value = null;
    if (_slid) {
      close();
      return;
    }
    _armIdle();
  }

  /// A touch on the card: the idle close waits.
  void _touched() => _idle?.cancel();

  void _armIdle() {
    _idle?.cancel();
    _idle = Timer(SpeedSliderSpec.idle, close);
  }

  /// Fades it out and removes it.
  void close() {
    if (!isOpen) return;
    _idle?.cancel();
    closing.value = true;
  }

  /// Gone at once (the chip left the screen).
  void dismiss() => _remove();

  void _remove() {
    _idle?.cancel();
    _entry?.remove();
    _entry = null;
    if (_current == this) _current = null;
  }
}

class _SpeedSliderLayer extends StatefulWidget {
  const _SpeedSliderLayer({required this.slider, required this.anchor, required this.fingerY});

  final SpeedSlider slider;
  final Rect anchor;
  final double fingerY;

  @override
  State<_SpeedSliderLayer> createState() => _SpeedSliderLayerState();
}

class _SpeedSliderLayerState extends State<_SpeedSliderLayer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: SpeedSliderSpec.open,
    reverseDuration: SpeedSliderSpec.close,
    // A reduced-motion fade must really take its time (Flutter shortens
    // `normal` controllers under "Remove animations").
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _started = false;

  @override
  void initState() {
    super.initState();
    widget.slider.closing.addListener(_onClosing);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (context.reduceMotion) _c.duration = SpeedSliderSpec.openReduced;
    _c.forward();
  }

  Future<void> _onClosing() async {
    if (!widget.slider.closing.value) return;
    await _c.reverse().orCancel.catchError((_) {
      // The slider was torn down mid-close: nothing is left to wait for.
    }, test: (e) => e is TickerCanceled);
    widget.slider._remove();
  }

  @override
  void dispose() {
    widget.slider.closing.removeListener(_onClosing);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final slider = widget.slider;
    final pad = MediaQuery.paddingOf(context);
    final reduce = context.reduceMotion;
    final curve = CurvedAnimation(parent: _c, curve: HoloMotion.out);
    final card = AnimatedBuilder(
      animation: curve,
      builder: (context, child) {
        final t = curve.value;
        if (reduce) return Opacity(opacity: t, child: child);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * SpeedSliderSpec.rise),
            child: Transform.scale(
              scale: SpeedSliderSpec.fromScale + (1 - SpeedSliderSpec.fromScale) * t,
              alignment: Alignment.centerLeft,
              child: child,
            ),
          ),
        );
      },
      child: ValueListenableBuilder<bool>(
        valueListenable: slider.closing,
        builder: (context, closing, child) => IgnorePointer(ignoring: closing, child: child),
        child: SpeedSliderCard(
          speed: slider.value,
          live: slider.live,
          length: slider.length,
          title: slider.title,
          onChanged: (v) {
            slider._touched();
            slider.set(v);
          },
          onTouchEnd: slider._armIdle,
        ),
      ),
    );

    // An OverlayEntry sits above the route's Material: without one of its
    // own, Text gets the yellow debug underline.
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              container: true,
              label: 'Close speed slider',
              button: true,
              onTap: slider.close,
              child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: slider.close),
            ),
          ),
          Positioned.fill(
            child: CustomSingleChildLayout(
              delegate: _SpeedSliderPlacement(
                anchor: widget.anchor,
                padding: pad,
                // Card top → the thumb at the opening speed, so it opens
                // level with the finger.
                thumb: SpeedSliderSpec.trackTop(title: slider.title) +
                    SpeedSliderSpec.thumbY(slider._slideFrom, slider.length),
                fingerY: widget.fingerY,
              ),
              child: card,
            ),
          ),
        ],
      ),
    );
  }
}

/// Right of the chip (left of it if it doesn't fit), the thumb level with the
/// finger, inside the status bar, the bottom inset and the screen's sides.
class _SpeedSliderPlacement extends SingleChildLayoutDelegate {
  _SpeedSliderPlacement({required this.anchor, required this.padding, required this.thumb, required this.fingerY});

  final Rect anchor;
  final EdgeInsets padding;

  /// Card top → the thumb's centre.
  final double thumb;
  final double fingerY;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints.loose(
        Size(math.min(SpeedSliderSpec.width, constraints.maxWidth - 2 * SpeedSliderSpec.edge), constraints.maxHeight),
      );

  @override
  Offset getPositionForChild(Size size, Size child) {
    var left = anchor.right + SpeedSliderSpec.gap;
    if (left + child.width > size.width - SpeedSliderSpec.edge) left = anchor.left - SpeedSliderSpec.gap - child.width;
    left = math.max(left, SpeedSliderSpec.edge);
    final minTop = padding.top + SpeedSliderSpec.topGap;
    final maxTop = math.max(minTop, size.height - padding.bottom - SpeedSliderSpec.edge - child.height);
    return Offset(left, (fingerY - thumb).clamp(minTop, maxTop));
  }

  @override
  bool shouldRelayout(_SpeedSliderPlacement old) =>
      old.anchor != anchor || old.padding != padding || old.thumb != thumb || old.fingerY != fingerY;
}

/// The speed slider's glass card: "Speed" (if [title]), "3×", Parallel
/// chunks' slider upright for [speed] with the value bubble beside the
/// thumb, "0.1×". [live]: the holding finger's thumb position while it slides
/// from the chip. Taps and drags on the track set the speed ([onChanged],
/// snapped and on the grid); a screen reader steps it to the next speed
/// (increase / decrease).
class SpeedSliderCard extends StatelessWidget {
  const SpeedSliderCard({
    super.key,
    required this.speed,
    required this.onChanged,
    this.live,
    this.onTouchEnd,
    this.length = SpeedSliderSpec.trackLength,
    this.title = true,
  });

  final ValueListenable<double> speed;
  final ValueListenable<double?>? live;
  final ValueChanged<double> onChanged;

  /// A tap or drag on the track ended.
  final VoidCallback? onTouchEnd;
  final double length;
  final bool title;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final t = h.textStyles;
    // NumberSlider's label and range caption styles.
    final caption = HoloType.tabular(t.caption.copyWith(fontWeight: FontWeight.w400));
    Widget end(String text) => ExcludeSemantics(
          child: SizedBox(
            height: SpeedSliderSpec.endLabelHeight,
            child: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: SpeedSliderSpec.thumb,
                child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: Text(text, style: caption))),
              ),
            ),
          ),
        );
    return GlassSurface(
      strong: true,
      borderRadius: BorderRadius.circular(SpeedSliderSpec.radius),
      padding: const EdgeInsets.all(SpeedSliderSpec.padding),
      // The hold menu's shadow (`0 18px 40px -14px shadowInk 40 %`).
      shadow: [
        BoxShadow(
          color: h.palette.shadowInk.withValues(alpha: .4),
          offset: const Offset(0, 18),
          blurRadius: 40,
          spreadRadius: -14,
        ),
      ],
      child: SizedBox(
        width: SpeedSliderSpec.width - 2 * SpeedSliderSpec.padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title) ...[
              ExcludeSemantics(
                child: SizedBox(
                  height: SpeedSliderSpec.titleHeight,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Speed',
                      style: t.secondary.copyWith(color: h.text, fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: SpeedSliderSpec.titleGap),
            ],
            end(SpeedScale.label(SpeedScale.max)),
            _Track(speed: speed, live: live, length: length, onChanged: onChanged, onTouchEnd: onTouchEnd),
            end(SpeedScale.label(SpeedScale.min)),
          ],
        ),
      ),
    );
  }
}

/// NumberSlider's track, upright: 1:1 drags with rubber-band ends, tap to
/// jump on a spring, the bubble rolling up or down, growing while dragged.
class _Track extends StatefulWidget {
  const _Track({required this.speed, required this.length, required this.onChanged, this.live, this.onTouchEnd});

  final ValueListenable<double> speed;
  final ValueListenable<double?>? live;
  final double length;
  final ValueChanged<double> onChanged;
  final VoidCallback? onTouchEnd;

  @override
  State<_Track> createState() => _TrackState();
}

class _TrackState extends State<_Track> with TickerProviderStateMixin {
  static const double _nearSlop = 22;

  late final SpringValue _pos = SpringValue(
    vsync: this,
    initialValue: SpeedSliderSpec.frac(widget.speed.value),
    spring: HoloMotion.sliderTrack,
  );
  late final AnimationController _drag = AnimationController(vsync: this, duration: HoloMotion.xs);
  late final CurvedAnimation _dragCurve = CurvedAnimation(
    parent: _drag,
    curve: HoloMotion.out,
    reverseCurve: const FlippedCurve(HoloMotion.out),
  );

  double _grabOffset = 0;
  bool _dragging = false;
  int _rollDir = 1;
  late double _shown = widget.speed.value;

  double get _span => widget.length;

  /// 0–1 along the track (bottom = 0.1×) under [dy] in the track box.
  double _fracAt(double dy) => 1 - (dy - SpeedSliderSpec.thumb / 2) / _span;

  @override
  void initState() {
    super.initState();
    widget.speed.addListener(_onSpeed);
    widget.live?.addListener(_onLive);
  }

  @override
  void dispose() {
    widget.speed.removeListener(_onSpeed);
    widget.live?.removeListener(_onLive);
    _pos.dispose();
    _dragCurve.dispose();
    _drag.dispose();
    super.dispose();
  }

  /// A new speed: the bubble rolls; outside a drag the thumb jumps there (a
  /// screen reader's step).
  void _onSpeed() {
    final v = widget.speed.value;
    if (v == _shown) return;
    setState(() {
      _rollDir = v > _shown ? 1 : -1;
      _shown = v;
    });
    if (!_dragging && widget.live?.value == null && !_pos.isAnimating) {
      _pos.to(SpeedSliderSpec.frac(v), jump: true);
    }
  }

  /// The finger holding the chip slides: the thumb follows 1:1 (rubber-band
  /// past the ends); when it lifts, the thumb settles on the speed.
  void _onLive() {
    final f = widget.live!.value;
    if (f == null) {
      _drag.reverse();
      _pos.to(SpeedSliderSpec.frac(_shown), spring: const HoloSpring(0.34), jump: context.reduceMotion);
      return;
    }
    _drag.forward();
    _pos.set(rubberClamp(f * _span, 0, _span, 40) / _span);
  }

  void _tapUp(TapUpDetails d) {
    final v = SpeedSliderSpec.at(_fracAt(d.localPosition.dy));
    widget.onChanged(v);
    _pos.to(SpeedSliderSpec.frac(v), spring: const HoloSpring(0.3), jump: context.reduceMotion);
    widget.onTouchEnd?.call();
  }

  void _dragStart(DragStartDetails d) {
    final f = _fracAt(d.localPosition.dy);
    final near = (f - _pos.value).abs() * _span < _nearSlop;
    _grabOffset = near ? _pos.value - f : 0;
    _dragging = true;
    _drag.forward();
    if (!near) {
      // Grabbed away from the thumb: it jumps to the finger, then tracks it.
      widget.onChanged(SpeedSliderSpec.at(f));
      _pos.to(f.clamp(0.0, 1.0), spring: const HoloSpring(0.3), jump: context.reduceMotion);
    } else {
      _pos.stop();
    }
  }

  void _dragUpdate(DragUpdateDetails d) {
    if (!_dragging) return;
    final raw = _fracAt(d.localPosition.dy) + _grabOffset;
    final f = rubberClamp(raw * _span, 0, _span, 40) / _span;
    if (_pos.isAnimating) {
      // Still catching up with the finger after a jump: follow on a tight spring.
      _pos.to(f, spring: const HoloSpring(0.12));
    } else {
      _pos.set(f);
    }
    widget.onChanged(SpeedSliderSpec.at(raw));
  }

  void _dragEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    _drag.reverse();
    // Up the screen is faster: a negative dy velocity raises the fraction.
    final pxV = -d.velocity.pixelsPerSecond.dy;
    _pos.to(
      SpeedSliderSpec.frac(_shown),
      velocity: pxV / _span,
      spring: releaseSpring(const HoloSpring(0.34), pxV),
      jump: context.reduceMotion,
    );
    widget.onTouchEnd?.call();
  }

  void _dragCancel() {
    if (!_dragging) return;
    _dragging = false;
    _drag.reverse();
    _pos.to(SpeedSliderSpec.frac(_shown), jump: context.reduceMotion);
    widget.onTouchEnd?.call();
  }

  @override
  Widget build(BuildContext context) {
    final v = _shown;
    final up = SpeedScale.next(v, 1);
    final down = SpeedScale.next(v, -1);
    return Semantics(
      slider: true,
      label: 'Playback speed',
      value: SpeedScale.label(v),
      increasedValue: SpeedScale.label(up),
      decreasedValue: SpeedScale.label(down),
      onIncrease: v < SpeedScale.max ? () => widget.onChanged(up) : null,
      onDecrease: v > SpeedScale.min ? () => widget.onChanged(down) : null,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onTapUp: _tapUp,
          onVerticalDragStart: _dragStart,
          onVerticalDragUpdate: _dragUpdate,
          onVerticalDragEnd: _dragEnd,
          onVerticalDragCancel: _dragCancel,
          child: SizedBox(
            height: _span + SpeedSliderSpec.thumb,
            child: AnimatedBuilder(
              animation: Listenable.merge([_pos.animation, _drag]),
              builder: (context, _) => _TrackPaint(
                frac: _pos.value,
                span: _span,
                dragT: _dragCurve.value,
                bubble: _Bubble(text: SpeedScale.label(v), direction: _rollDir),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// NumberSlider's track, fill, thumb and bubble for one frame, turned
/// upright (0.1× at the bottom), with dots at the tap cycle's speeds.
class _TrackPaint extends StatelessWidget {
  const _TrackPaint({required this.frac, required this.span, required this.dragT, required this.bubble});

  final double frac;
  final double span;
  final double dragT;
  final Widget bubble;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    // How far up from the bottom end the thumb is.
    final py = frac.clamp(-0.04, 1.04) * span;
    const black = Color(0xFF000000);
    // NumberSlider's 135° accent gradient turned with the track: 45°, from
    // the bottom (0.1×) up.
    final accent = h.accentGradient;
    final gradient = HoloTheme.cssLinearGradient(accent.colors, 45, accent.stops);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Track.
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 28,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: h.raisedHigh,
              borderRadius: BorderRadius.circular(HoloRadius.pill),
              border: Border.all(color: h.line),
            ),
            // Inner shade along the (turned) top edge.
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(HoloRadius.pill),
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.center,
                  colors: [
                    h.palette.shadowInk.withValues(alpha: 0.12),
                    h.palette.shadowInk.withValues(alpha: 0),
                  ],
                ),
              ),
              child: _Dots(color: h.textSubtle.withValues(alpha: 0.55)),
            ),
          ),
        ),
        // Fill: the accent gradient from the bottom up to the thumb's top edge.
        Positioned(
          left: 0,
          bottom: 0,
          width: 28,
          height: (py + 28).clamp(28, double.infinity),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: OverflowBox(
              alignment: Alignment.bottomCenter,
              maxHeight: span + 28,
              minHeight: span + 28,
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: gradient),
                child: _Dots(color: h.onGradient.withValues(alpha: 0.6)),
              ),
            ),
          ),
        ),
        // Thumb.
        Positioned(
          left: 2,
          bottom: 2 + py,
          width: 24,
          height: 24,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [const Color(0xFFFFFFFF), Color.lerp(const Color(0xFFFFFFFF), h.textSubtle, 0.14)!],
              ),
              boxShadow: [
                HoloTheme.cssShadow(0, 2, 6, -1, black.withValues(alpha: 0.32)),
                HoloTheme.cssShadow(0, 0, 0, 0.5, black.withValues(alpha: 0.10)),
              ],
            ),
          ),
        ),
        // Bubble: level with the thumb, 8 dp right of the track; grows 12 %
        // while dragging.
        Positioned(
          left: 28 + SpeedSliderSpec.bubbleGap,
          bottom: 14 + py - 15,
          height: 30,
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            child: Transform.scale(
              scale: 1 + 0.12 * dragT,
              alignment: Alignment.centerLeft,
              child: bubble,
            ),
          ),
        ),
      ],
    );
  }
}

/// NumberSlider's detent dots, at the tap cycle's speeds.
class _Dots extends StatelessWidget {
  const _Dots({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _DotsPainter(color), child: const SizedBox.expand());
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final l = size.height - 28; // dots sit inside 14 dp of padding each end
    final x = size.width / 2;
    for (final s in RecordingPlayer.speeds) {
      canvas.drawCircle(Offset(x, 14 + l * (1 - SpeedSliderSpec.frac(s))), 2, paint);
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.color != color;
}

/// NumberSlider's glass value bubble; its text rolls (up when the speed grows).
class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, required this.direction});

  final String text;
  final int direction;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final g = h.glass;
    final type = h.textStyles;
    final numStyle = HoloType.tabular(type.secondary.copyWith(color: h.text, fontWeight: FontWeight.w700));
    final reduce = context.reduceMotion;
    final number = ClipRect(
      child: AnimatedSwitcher(
        duration: reduce ? Duration.zero : const Duration(milliseconds: 260),
        switchInCurve: HoloMotion.out,
        switchOutCurve: const FlippedCurve(HoloMotion.out),
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.center, children: [...previous, ?current]),
        transitionBuilder: (child, anim) {
          final incoming = child.key == ValueKey(text);
          final from = incoming ? 0.6 * direction : -0.6 * direction;
          return FadeTransition(
            opacity: anim,
            child: SlideTransition(
              position: Tween(begin: Offset(0, from), end: Offset.zero).animate(anim),
              child: child,
            ),
          );
        },
        child: Text(text, key: ValueKey(text), style: numStyle),
      ),
    );
    Widget content = Container(
      constraints: const BoxConstraints(minWidth: 44),
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: g.solid ? h.raised : g.fillStrong,
        borderRadius: BorderRadius.circular(HoloRadius.pill),
        border: Border.all(color: g.line),
      ),
      child: Center(widthFactor: 1, child: number),
    );
    if (!g.solid) {
      content = ClipRRect(
        borderRadius: BorderRadius.circular(HoloRadius.pill),
        child: BackdropFilter(filter: ImageFilter.blur(sigmaX: g.blur, sigmaY: g.blur), child: content),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(HoloRadius.pill),
        boxShadow: [HoloTheme.cssShadow(0, 6, 16, -6, h.palette.shadowInk.withValues(alpha: 0.35))],
      ),
      child: content,
    );
  }
}
