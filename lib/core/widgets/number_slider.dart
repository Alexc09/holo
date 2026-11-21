import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import '../theme/holo_tokens.dart' show HoloPalette;
import 'rolling_ticker.dart';

/// Number slider, style A "track" (D-S1: A only, no ruler, no
/// style toggle).
///
/// A 28 dp accent-gradient track with detent dots (≤ 24 steps), a glass value
/// bubble above the thumb whose digits roll, a selection haptic per step,
/// tap-anywhere-to-jump on a spring, and 1:1 dragging with rubber-band ends.
///
/// The caller sets the range ([min]..[max], e.g. Parallel chunks keeps v1's
/// 1–15). [onChanged] fires once per gesture, when the value is committed
/// (finger up, tap, key press, TalkBack adjust); [onChanging] fires on every
/// step while dragging.
///
/// Semantics: a slider with value, increased/decreased values and
/// increase/decrease actions. Keyboard: arrows ±[step], Page Up/Down ±10 %,
/// Home/End. Reduced motion: the thumb jumps and digits swap instantly.
class NumberSlider extends StatefulWidget {
  const NumberSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.onChanging,
    this.step = 1,
    this.label,
    this.unit,
    this.showRange = true,
    this.focusNode,
    this.powerUp = false,
    this.format,
    this.caption,
    this.ends,
    this.semanticHint,
  }) : assert(max > min && step > 0);

  final int value;
  final int min;
  final int max;
  final int step;
  final ValueChanged<int>? onChanged;
  final ValueChanged<int>? onChanging;

  /// Shown above the track on the left ("Parallel chunks") and used as the
  /// semantics label.
  final String? label;

  /// Optional unit after the number ("min", "x").
  final String? unit;

  /// The "1–15" range hint on the right of the label row.
  final bool showRange;
  final FocusNode? focusNode;

  /// Easter egg (Parallel chunks only; deliberately not in Help): when the
  /// user moves it from below [max] up to [max] (drag, tap, key), the track
  /// flashes, sparks burst from the thumb, a light haptic fires, and the fill
  /// stays a blue → violet → purple gradient with a few twinkling sparkles
  /// while it is at [max]. Opening at [max] (or an outside change to it) shows
  /// the normal bar; below [max] it fades back; nothing is stored, so leaving
  /// the screen resets it. Off by default, so other sliders are unchanged.
  final bool powerUp;

  /// The number as shown (bubble, live line, semantics), e.g. tenths as
  /// "0.5"; default the plain integer.
  final String Function(int value)? format;

  /// Effect words for a value ("Balanced"). When set, the row above the
  /// track is the live line "0.5 · Balanced" (digits roll) instead of
  /// [label] and the range, and the semantics value carries the words.
  final String Function(int value)? caption;

  /// Low / high labels under the track; each brightens (opacity 0.55 → 1)
  /// over the last 60 % of travel toward its end.
  final (String, String)? ends;

  /// What the setting does, read after the value (the slider's description).
  final String? semanticHint;

  @override
  State<NumberSlider> createState() => _NumberSliderState();
}

class _NumberSliderState extends State<NumberSlider> with TickerProviderStateMixin {
  static const double _thumb = 28; // thumb (24) + 2 px inset each side
  static const double _nearSlop = 22;

  late int _value;
  late int _committed;
  late final SpringValue _pos = SpringValue(vsync: this, initialValue: _frac(_value), spring: HoloMotion.sliderTrack);
  late final AnimationController _drag = AnimationController(vsync: this, duration: HoloMotion.xs);
  late final CurvedAnimation _dragCurve = CurvedAnimation(
    parent: _drag,
    curve: HoloMotion.out,
    reverseCurve: const FlippedCurve(HoloMotion.out),
  );

  double _width = 1;
  double _grabOffset = 0;
  bool _dragging = false;
  bool _focused = false;
  int _rollDir = 1;
  Duration _lastHaptic = Duration.zero;
  int _burst = 0; // bumped each time the user takes a powerUp slider to max
  // powerUp look on: only after the user took it to max during this visit
  // (opening at max shows the normal bar); off again below max. Not stored.
  bool _lit = false;

  @override
  void initState() {
    super.initState();
    _value = _snap(widget.value);
    _committed = _value;
  }

  int get _range => widget.max - widget.min;
  bool get _enabled => widget.onChanged != null;
  double get _span => (_width - _thumb).clamp(1, double.infinity);

  double _frac(int v) => (v - widget.min) / _range;

  int _snap(num v) {
    final steps = ((v - widget.min) / widget.step).round();
    return (widget.min + steps * widget.step).clamp(widget.min, widget.max);
  }

  int _valueAt(double frac) => _snap(widget.min + frac.clamp(0.0, 1.0) * _range);

  @override
  void didUpdateWidget(NumberSlider old) {
    super.didUpdateWidget(old);
    final v = _snap(widget.value);
    if (!_dragging && (v != _value || old.min != widget.min || old.max != widget.max)) {
      _value = v;
      _committed = v;
      if (v != widget.max) _lit = false;
      _pos.to(_frac(v), jump: context.reduceMotion);
    }
  }

  @override
  void dispose() {
    _pos.dispose();
    _dragCurve.dispose();
    _drag.dispose();
    super.dispose();
  }

  void _show(int v) {
    if (v == _value) return;
    final poweredUp = widget.powerUp && v == widget.max;
    setState(() {
      _rollDir = v > _value ? 1 : -1;
      _value = v;
      if (v != widget.max) _lit = false;
      if (poweredUp) {
        _lit = true;
        _burst++;
      }
    });
    // One selection tick per step, throttled (32 ms); a light impact on power-up.
    final now = Duration(microseconds: DateTime.now().microsecondsSinceEpoch);
    if (poweredUp) {
      _lastHaptic = now;
      HoloHaptics.light();
    } else if (now - _lastHaptic > const Duration(milliseconds: 32)) {
      _lastHaptic = now;
      HoloHaptics.selection();
    }
    widget.onChanging?.call(v);
  }

  void _commit() {
    if (_value == _committed) return;
    _committed = _value;
    widget.onChanged?.call(_value);
  }

  double _fracAt(double dx) => (dx - _thumb / 2) / _span;

  void _tapUp(TapUpDetails d) {
    if (!_enabled) return;
    final fx = _fracAt(d.localPosition.dx).clamp(0.0, 1.0);
    final v = _valueAt(fx);
    _show(v);
    _pos.to(_frac(v), spring: const HoloSpring(0.3), jump: context.reduceMotion);
    _commit();
  }

  void _dragStart(DragStartDetails d) {
    if (!_enabled) return;
    final fx = _fracAt(d.localPosition.dx);
    final near = (fx - _pos.value).abs() * _span < _nearSlop;
    _grabOffset = near ? _pos.value - fx : 0;
    _dragging = true;
    _drag.forward();
    if (!near) {
      // Grabbed away from the thumb: it jumps to the finger, then tracks it.
      _show(_valueAt(fx));
      _pos.to(fx.clamp(0.0, 1.0), spring: const HoloSpring(0.3), jump: context.reduceMotion);
    } else {
      _pos.stop();
    }
  }

  void _dragUpdate(DragUpdateDetails d) {
    if (!_dragging) return;
    final raw = _fracAt(d.localPosition.dx) + _grabOffset;
    final fx = rubberClamp(raw * _span, 0, _span, 40) / _span;
    if (_pos.isAnimating) {
      // Still catching up with the finger after a jump: follow on a tight spring.
      _pos.to(fx, spring: const HoloSpring(0.12));
    } else {
      _pos.set(fx);
    }
    _show(_valueAt(raw));
  }

  void _dragEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    _drag.reverse();
    final v = d.velocity.pixelsPerSecond.dx / _span; // relative velocity (frac/s)
    final pxV = d.velocity.pixelsPerSecond.dx;
    _pos.to(
      _frac(_value),
      velocity: v,
      spring: releaseSpring(const HoloSpring(0.34), pxV),
      jump: context.reduceMotion,
    );
    _commit();
  }

  void _dragCancel() {
    if (!_dragging) return;
    _dragging = false;
    _drag.reverse();
    _pos.to(_frac(_value), jump: context.reduceMotion);
    _commit();
  }

  void _stepBy(int delta) {
    if (!_enabled) return;
    final v = _snap(_value + delta);
    if (v == _value) return;
    _show(v);
    _pos.to(_frac(v), jump: true); // keyboard / TalkBack: no animation
    _commit();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final big = (_snap(widget.min + _range / 10) - widget.min).clamp(widget.step, _range);
    final k = e.logicalKey;
    int? delta;
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.arrowUp) delta = widget.step;
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowDown) delta = -widget.step;
    if (k == LogicalKeyboardKey.pageUp) delta = big;
    if (k == LogicalKeyboardKey.pageDown) delta = -big;
    if (k == LogicalKeyboardKey.home) delta = widget.min - _value;
    if (k == LogicalKeyboardKey.end) delta = widget.max - _value;
    if (delta == null) return KeyEventResult.ignored;
    _stepBy(delta);
    return KeyEventResult.handled;
  }

  String _num(int v) => widget.format?.call(v) ?? '$v';
  String _text(int v) => widget.unit == null ? _num(v) : '${_num(v)} ${widget.unit}';
  String _said(int v) => widget.caption == null ? _text(v) : '${_text(v)}, ${widget.caption!(v)}';

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final up = _snap(_value + widget.step);
    final down = _snap(_value - widget.step);

    final header = widget.caption != null
        ? Padding(
            padding: const EdgeInsets.only(bottom: HoloSpace.s1),
            child: Text.rich(
              TextSpan(children: [
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: RollingTicker(
                    _text(_value),
                    style: type.secondary.copyWith(color: h.text, fontWeight: FontWeight.w600),
                  ),
                ),
                TextSpan(text: ' · ${widget.caption!(_value)}'),
              ]),
              style: type.secondary.copyWith(color: h.textMuted),
            ),
          )
        : Padding(
      padding: const EdgeInsets.only(bottom: HoloSpace.s2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: widget.label == null
                ? const SizedBox.shrink()
                : Text(
                    widget.label!,
                    style: type.secondary.copyWith(color: h.text, fontWeight: FontWeight.w600),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
          if (widget.showRange)
            Text(
              '${widget.min}–${widget.max}${widget.unit == null ? '' : ' ${widget.unit}'}',
              style: HoloType.tabular(type.caption.copyWith(fontWeight: FontWeight.w400)),
            ),
        ],
      ),
    );

    final track = LayoutBuilder(builder: (context, c) {
      _width = c.maxWidth;
      Widget paint(_PowerFx? fx) => AnimatedBuilder(
            animation: Listenable.merge([_pos.animation, _drag]),
            builder: (context, _) => _TrackPaint(
              frac: _pos.value,
              span: _span,
              steps: _range ~/ widget.step,
              dragT: _dragCurve.value,
              fx: fx,
              bubble: _Bubble(
                text: _num(_value),
                unit: widget.unit,
                direction: _rollDir,
              ),
            ),
          );
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        dragStartBehavior: DragStartBehavior.down,
        onTapUp: _tapUp,
        onHorizontalDragStart: _dragStart,
        onHorizontalDragUpdate: _dragUpdate,
        onHorizontalDragEnd: _dragEnd,
        onHorizontalDragCancel: _dragCancel,
        child: SizedBox(
          // 42 dp of room for the bubble above the 28 dp track.
          height: 42 + 28,
          child: widget.powerUp
              ? _PowerUp(lit: _lit, burst: _burst, builder: paint)
              : paint(null),
        ),
      );
    });

    Widget body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        header,
        track,
        if (widget.ends != null)
          Padding(
            padding: const EdgeInsets.only(top: HoloSpace.s1),
            child: AnimatedBuilder(
              animation: _pos.animation,
              builder: (context, _) {
                final f = _pos.value.clamp(0.0, 1.0);
                final style = type.caption.copyWith(fontWeight: FontWeight.w400);
                double o(double toward) => 0.55 + 0.45 * ((toward - 0.4) / 0.6).clamp(0.0, 1.0);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Opacity(opacity: o(1 - f), child: Text(widget.ends!.$1, style: style))),
                    const SizedBox(width: HoloSpace.s3),
                    Expanded(
                      child: Opacity(
                        opacity: o(f),
                        child: Text(widget.ends!.$2, style: style, textAlign: TextAlign.end),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
      ],
    );
    if (_focused) {
      body = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(color: h.background, spreadRadius: 2),
            BoxShadow(color: h.focus, spreadRadius: 4),
          ],
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(color: h.background, borderRadius: BorderRadius.circular(18)),
          child: body,
        ),
      );
    }

    return Semantics(
      container: true,
      slider: true,
      enabled: _enabled,
      label: widget.label,
      hint: widget.semanticHint,
      value: _said(_value),
      increasedValue: up != _value ? _said(up) : null,
      decreasedValue: down != _value ? _said(down) : null,
      onIncrease: _enabled && up != _value ? () => _stepBy(widget.step) : null,
      onDecrease: _enabled && down != _value ? () => _stepBy(-widget.step) : null,
      child: ExcludeSemantics(
        child: Focus(
          focusNode: widget.focusNode,
          canRequestFocus: _enabled,
          onKeyEvent: _onKey,
          onFocusChange: (f) {
            final highlight = FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
            setState(() => _focused = f && highlight);
          },
          child: Opacity(opacity: _enabled ? 1 : 0.45, child: body),
        ),
      ),
    );
  }
}

/// Track, fill, dots, thumb and bubble for one frame.
class _TrackPaint extends StatelessWidget {
  const _TrackPaint({
    required this.frac,
    required this.span,
    required this.steps,
    required this.dragT,
    required this.bubble,
    this.fx,
  });

  final double frac;
  final double span;
  final int steps;
  final double dragT;
  final Widget bubble;

  /// The power-up layers (NumberSlider.powerUp), or null.
  final _PowerFx? fx;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final px = frac.clamp(-0.04, 1.04) * span;
    final dots = steps <= 24 ? steps : 0;
    final power = fx == null ? null : _powerColors(h.palette);
    const black = Color(0xFF000000);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Track.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 28,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: h.raisedHigh,
              borderRadius: BorderRadius.circular(HoloRadius.pill),
              border: Border.all(color: h.line),
            ),
            // Inner shade along the top edge.
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(HoloRadius.pill),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.center,
                  colors: [
                    h.palette.shadowInk.withValues(alpha: 0.12),
                    h.palette.shadowInk.withValues(alpha: 0),
                  ],
                ),
              ),
              child: _Dots(count: dots, color: h.textSubtle.withValues(alpha: 0.55)),
            ),
          ),
        ),
        // Fill: the accent gradient up to the thumb's right edge.
        Positioned(
          left: 0,
          bottom: 0,
          height: 28,
          width: (px + 28).clamp(28, double.infinity),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              maxWidth: span + 28,
              minWidth: span + 28,
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: h.accentGradient),
                child: fx == null
                    ? _Dots(count: dots, color: h.onGradient.withValues(alpha: 0.6))
                    : CustomPaint(
                        foregroundPainter: _PowerFillPainter(fx!, colors: power!),
                        child: _Dots(count: dots, color: h.onGradient.withValues(alpha: 0.6)),
                      ),
              ),
            ),
          ),
        ),
        // Power-up burst: halo and sparks around the thumb (unclipped).
        if (fx != null)
          Positioned(
            left: 14 + px - 48,
            bottom: 14 - 48,
            width: 96,
            height: 96,
            child: IgnorePointer(child: CustomPaint(painter: _PowerBurstPainter(fx!, colors: power!))),
          ),
        // Thumb.
        Positioned(
          left: 2 + px,
          bottom: 2,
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
        // Bubble: centred over the thumb, 8 dp above the track; grows 12 % while dragging.
        Positioned(
          left: 14 + px - 60,
          width: 120,
          bottom: 28 + 8,
          height: 30,
          child: Center(
            child: Transform.scale(
              scale: 1 + 0.12 * dragT,
              alignment: Alignment.bottomCenter,
              child: bubble,
            ),
          ),
        ),
      ],
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.color});

  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.expand();
    return CustomPaint(painter: _DotsPainter(count, color), child: const SizedBox.expand());
  }
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.count, this.color);

  final int count;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final w = size.width - 28; // dots sit inside 14 dp of padding each side
    final y = size.height / 2;
    for (var i = 0; i <= count; i++) {
      canvas.drawCircle(Offset(14 + w * i / count, y), 2, paint);
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.count != count || old.color != color;
}

/// The glass value bubble; its number rolls (up when the value grows).
class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, required this.unit, required this.direction});

  final String text;
  final String? unit;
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
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          number,
          if (unit != null) ...[
            const SizedBox(width: 3),
            Text(unit!, style: type.secondary.copyWith(color: h.textSubtle, fontWeight: FontWeight.w500)),
          ],
        ],
      ),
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

/// The power-up animations, shared by the fill and burst painters.
class _PowerFx {
  _PowerFx({required this.on, required this.burst, required this.time})
      : repaint = Listenable.merge([on, burst, time]);

  /// 0 = normal track, 1 = gradient and sparkles (fades in 240 ms, out 180 ms).
  final Animation<double> on;

  /// 0 → 1 once per power-up (560 ms); 0 or 1 means no burst on screen.
  final Animation<double> burst;

  /// 0 → 1 over [_PowerUpState._period], repeating while lit.
  final Animation<double> time;
  final Listenable repaint;
}

/// Owns the power-up controllers (NumberSlider.powerUp). One repeating
/// controller drives the sparkles, only while [lit] with motion allowed; it
/// pauses with TickerMode (covered routes) and goes away with the slider when a
/// lazy list (the settings ListView) scrolls it out of its cache extent. No
/// VisibilityDetector: Parallel chunks defaults to 15, so it would sit on every
/// Models & defaults page and leave its 500 ms timer pending in widget tests.
/// Painters repaint off the controllers, so nothing rebuilds per frame.
class _PowerUp extends StatefulWidget {
  const _PowerUp({required this.lit, required this.burst, required this.builder});

  /// At max after the user took it there this visit: gradient and sparkles.
  final bool lit;

  /// Changes each time the user takes the slider to max: play the burst.
  final int burst;
  final Widget Function(_PowerFx fx) builder;

  @override
  State<_PowerUp> createState() => _PowerUpState();
}

class _PowerUpState extends State<_PowerUp> with TickerProviderStateMixin {
  static const _period = Duration(seconds: 14);

  late final AnimationController _on = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    reverseDuration: const Duration(milliseconds: 180),
    value: widget.lit ? 1 : 0,
  );
  late final AnimationController _burst = AnimationController(vsync: this, duration: const Duration(milliseconds: 560));
  late final AnimationController _time = AnimationController(vsync: this, duration: _period);
  late final _PowerFx _fx = _PowerFx(on: _on, burst: _burst, time: _time);
  bool _reduce = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = context.reduceMotion;
    _sync();
  }

  @override
  void didUpdateWidget(_PowerUp old) {
    super.didUpdateWidget(old);
    if (widget.lit && widget.burst != old.burst && !_reduce) _burst.forward(from: 0);
    if (widget.lit != old.lit) {
      if (_reduce) {
        _on.value = widget.lit ? 1 : 0;
      } else if (widget.lit) {
        _on.forward();
      } else {
        _on.reverse();
      }
    }
    _sync();
  }

  void _sync() {
    if (_reduce) {
      // Static gradient and still sparkles: nothing runs.
      _on.value = widget.lit ? 1 : 0;
      _burst.value = 0;
    }
    final run = widget.lit && !_reduce;
    if (run && !_time.isAnimating) {
      _time.repeat();
    } else if (!run && _time.isAnimating) {
      _time.stop();
    }
  }

  @override
  void dispose() {
    _on.dispose();
    _burst.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_fx);
}

/// The power-up gradient from the theme's own colours: a deep shade of
/// [HoloPalette.accent] → a richer accent → a lighter accent turned toward the
/// theme's second gradient colour (or 30° toward violet when that hue is
/// close to the accent, as in the blue themes). Lightness stays in a mid band
/// and saturation has a floor, so the white thumb and stars read on every
/// theme, pastels included. The middle stop also tints the burst.
List<Color> _powerColors(HoloPalette p) {
  final a = HSLColor.fromColor(p.accent);
  final second = HSLColor.fromColor(p.gradientAccent.length > 1 ? p.gradientAccent[1] : p.accent);
  final turn = ((second.hue - a.hue + 540) % 360) - 180; // signed, -180..180
  final endHue = (turn.abs() >= 20 ? second.hue : a.hue + 30) % 360;
  final lift = p.isDark ? .04 : 0.0;
  Color tone(double hue, double minSat, double light) => HSLColor.fromAHSL(
        1,
        hue,
        math.max(a.saturation, minSat).clamp(0.0, .9),
        light + lift,
      ).toColor();
  return [tone(a.hue, .7, .34), tone(a.hue, .65, .46), tone(endHue, .6, .56)];
}

/// A four-point star of arm length [r] at [c].
void _star(Canvas canvas, Offset c, double r, Paint paint) {
  final i = r * 0.28;
  final path = Path()
    ..moveTo(c.dx, c.dy - r)
    ..lineTo(c.dx + i, c.dy - i)
    ..lineTo(c.dx + r, c.dy)
    ..lineTo(c.dx + i, c.dy + i)
    ..lineTo(c.dx, c.dy + r)
    ..lineTo(c.dx - i, c.dy + i)
    ..lineTo(c.dx - r, c.dy)
    ..lineTo(c.dx - i, c.dy - i)
    ..close();
  canvas.drawPath(path, paint);
}

/// Sparkle seeds: x and y (0–1 of the track), size, drift laps and twinkles
/// per period (whole numbers, so the loop wraps seamlessly), phase.
const _sparkles = <(double, double, double, int, int, double)>[
  (0.05, 0.36, 2.6, 1, 6, 0.10),
  (0.16, 0.68, 1.8, 2, 8, 0.55),
  (0.28, 0.30, 3.2, 1, 5, 0.80),
  (0.40, 0.64, 2.0, 1, 9, 0.30),
  (0.52, 0.42, 2.8, 2, 7, 0.65),
  (0.63, 0.72, 1.7, 1, 8, 0.05),
  (0.75, 0.32, 2.4, 1, 6, 0.45),
  (0.87, 0.60, 3.0, 2, 5, 0.90),
];

/// The power-up fill: gradient, sheen, sparkles and the burst flash sweep.
/// Drawn over the accent fill, full track width (the fill clip cuts it).
class _PowerFillPainter extends CustomPainter {
  _PowerFillPainter(this.fx, {required this.colors}) : super(repaint: fx.repaint);

  final _PowerFx fx;
  /// From [_powerColors]: deep, mid, light.
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final on = fx.on.value;
    if (on <= 0) return;
    final rect = Offset.zero & size;
    final faded = [for (final c in colors) c.withValues(alpha: on)];
    canvas.drawRect(
      rect,
      Paint()..shader = LinearGradient(colors: faded, stops: const [0, .55, 1]).createShader(rect),
    );
    // Soft sheen along the top edge.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.center,
          colors: [const Color(0xFFFFFFFF).withValues(alpha: .18 * on), const Color(0x00FFFFFF)],
        ).createShader(rect),
    );

    final t = fx.time.value;
    final paint = Paint();
    for (final (x0, y0, r, laps, twinkles, phase) in _sparkles) {
      final x = -6 + (size.width + 12) * ((x0 + t * laps) % 1);
      final y = size.height * (y0 + 0.06 * math.sin(2 * math.pi * (t * laps * 2 + phase)));
      final tw = 0.5 + 0.5 * math.sin(2 * math.pi * (t * twinkles + phase));
      paint.color = const Color(0xFFFFFFFF).withValues(alpha: on * (0.3 + 0.7 * tw));
      _star(canvas, Offset(x, y), r * (0.75 + 0.25 * tw), paint);
    }

    // Burst: a white flash sweeps left to right while the whole track lifts.
    final b = fx.burst.value;
    if (b > 0 && b < 1) {
      final fade = 1 - b;
      canvas.drawRect(rect, Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: .16 * fade * on));
      final cx = -60 + (size.width + 120) * Curves.easeOutCubic.transform(b);
      final band = Rect.fromLTWH(cx - 45, 0, 90, size.height);
      canvas.drawRect(
        band,
        Paint()
          ..shader = LinearGradient(colors: [
            const Color(0x00FFFFFF),
            const Color(0xFFFFFFFF).withValues(alpha: .6 * fade * on),
            const Color(0x00FFFFFF),
          ]).createShader(band),
      );
    }
  }

  @override
  bool shouldRepaint(_PowerFillPainter old) => old.fx != fx || !listEquals(old.colors, colors);
}

/// The power-up burst around the thumb: a violet halo and ten sparks flying
/// out, 560 ms. Nothing outside a burst.
class _PowerBurstPainter extends CustomPainter {
  _PowerBurstPainter(this.fx, {required this.colors}) : super(repaint: fx.burst);

  final _PowerFx fx;
  /// From [_powerColors]: deep, mid, light.
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final b = fx.burst.value;
    if (b <= 0 || b >= 1) return;
    final c = size.center(Offset.zero);
    final e = Curves.easeOutCubic.transform(b);
    final fade = 1 - b;
    final violet = colors[1];
    final haloR = 12 + 24 * e;
    canvas.drawCircle(
      c,
      haloR,
      Paint()
        ..shader = RadialGradient(colors: [violet.withValues(alpha: .5 * fade), violet.withValues(alpha: 0)])
            .createShader(Rect.fromCircle(center: c, radius: haloR)),
    );
    final paint = Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: fade);
    final glow = Paint()..color = violet.withValues(alpha: .7 * fade);
    for (var i = 0; i < 10; i++) {
      final a = 2 * math.pi * i / 10 + 0.3;
      final reach = i.isEven ? 1.0 : 0.72;
      final p = c + Offset(math.cos(a), math.sin(a)) * (14 + 30 * e * reach);
      final r = (i.isEven ? 3.4 : 2.4) * (1 - 0.5 * b);
      _star(canvas, p, r + 1.2, glow);
      _star(canvas, p, r, paint);
    }
  }

  @override
  bool shouldRepaint(_PowerBurstPainter old) => old.fx != fx || !listEquals(old.colors, colors);
}
