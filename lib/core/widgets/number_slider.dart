import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';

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
    setState(() {
      _rollDir = v > _value ? 1 : -1;
      _value = v;
    });
    // One selection tick per step, throttled (32 ms).
    final now = Duration(microseconds: DateTime.now().microsecondsSinceEpoch);
    if (now - _lastHaptic > const Duration(milliseconds: 32)) {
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

  String _text(int v) => widget.unit == null ? '$v' : '$v ${widget.unit}';

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final up = _snap(_value + widget.step);
    final down = _snap(_value - widget.step);

    final header = Padding(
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
          child: AnimatedBuilder(
            animation: Listenable.merge([_pos.animation, _drag]),
            builder: (context, _) => _TrackPaint(
              frac: _pos.value,
              span: _span,
              steps: _range ~/ widget.step,
              dragT: _dragCurve.value,
              bubble: _Bubble(
                value: _value,
                unit: widget.unit,
                direction: _rollDir,
              ),
            ),
          ),
        ),
      );
    });

    Widget body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [header, track],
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
      value: _text(_value),
      increasedValue: up != _value ? _text(up) : null,
      decreasedValue: down != _value ? _text(down) : null,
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
  });

  final double frac;
  final double span;
  final int steps;
  final double dragT;
  final Widget bubble;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final px = frac.clamp(-0.04, 1.04) * span;
    final dots = steps <= 24 ? steps : 0;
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
                child: _Dots(count: dots, color: h.onGradient.withValues(alpha: 0.6)),
              ),
            ),
          ),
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
  const _Bubble({required this.value, required this.unit, required this.direction});

  final int value;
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
          final incoming = child.key == ValueKey(value);
          final from = incoming ? 0.6 * direction : -0.6 * direction;
          return FadeTransition(
            opacity: anim,
            child: SlideTransition(
              position: Tween(begin: Offset(0, from), end: Offset.zero).animate(anim),
              child: child,
            ),
          );
        },
        child: Text('$value', key: ValueKey(value), style: numStyle),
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
