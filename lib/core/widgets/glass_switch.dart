import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';

/// The holo glass switch.
///
/// 52×32 pill track inside a 48 dp tall hit box. Off: `raisedHigh` with an inset
/// line; on: the accent gradient with a soft glow. The glass knob springs
/// across (response .2, bounce .1), stretches 20 % toward the middle while
/// pressed, and can be dragged (rubber-band past the ends; the projected
/// release point decides the side). Light haptic on every change.
///
/// [onChanged] null = disabled (45 % opacity). A settings row that toggles the
/// switch when tapped should call `onChanged(!value)` itself; the knob then
/// springs from wherever it is.
///
/// Reduced motion: the knob jumps and only the track colour fades (120 ms).
class GlassSwitch extends StatefulWidget {
  const GlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    this.focusNode,
    this.autofocus = false,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// What the switch controls, e.g. "Auto summary". Leave null when the
  /// surrounding row already labels it with `MergeSemantics`.
  final String? semanticLabel;
  final FocusNode? focusNode;
  final bool autofocus;

  static const double trackWidth = 52;
  static const double trackHeight = 32;
  static const double _knob = 26;
  static const double _inset = 3;
  static const double travel = trackWidth - _knob - 2 * _inset; // 20
  static const double _stretch = 0.2;
  static const double _shift = _knob * _stretch / 2; // 2.6

  @override
  State<GlassSwitch> createState() => _GlassSwitchState();
}

class _GlassSwitchState extends State<GlassSwitch> with TickerProviderStateMixin {
  late final SpringValue _x = SpringValue(
    vsync: this,
    initialValue: widget.value ? GlassSwitch.travel : 0,
    spring: HoloMotion.switchKnob,
  );
  // 0 = resting, 1 = fully stretched (pressed).
  late final SpringValue _press = SpringValue(vsync: this, spring: const HoloSpring(0.16));
  late final AnimationController _on = AnimationController(
    vsync: this,
    duration: HoloMotion.s,
    value: widget.value ? 1 : 0,
  );
  late final CurvedAnimation _onCurve = CurvedAnimation(
    parent: _on,
    curve: HoloMotion.out,
    reverseCurve: const FlippedCurve(HoloMotion.out),
  );

  bool _dragging = false;
  bool _dragEnded = false;
  double _dragStartX = 0;
  bool _focused = false;

  bool get _enabled => widget.onChanged != null;

  @override
  void didUpdateWidget(GlassSwitch old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _render(animate: true);
  }

  @override
  void dispose() {
    _x.dispose();
    _press.dispose();
    _onCurve.dispose();
    _on.dispose();
    super.dispose();
  }

  void _render({required bool animate, double? velocity}) {
    final reduce = context.reduceMotion;
    _on.duration = reduce ? HoloMotion.tabFade : HoloMotion.s;
    if (widget.value) {
      _on.forward();
    } else {
      _on.reverse();
    }
    if (_dragging) return;
    final target = widget.value ? GlassSwitch.travel : 0.0;
    _press.to(0, spring: HoloMotion.switchKnob, jump: reduce || !animate);
    _x.to(target, velocity: velocity, jump: reduce || !animate);
  }

  void _toggle() {
    if (!_enabled) return;
    HoloHaptics.light();
    widget.onChanged!(!widget.value);
  }

  void _pressDown() {
    if (!_enabled || context.reduceMotion) return;
    final target = widget.value ? GlassSwitch.travel - GlassSwitch._shift : GlassSwitch._shift;
    _press.to(1);
    _x.to(target, spring: const HoloSpring(0.16));
  }

  void _release() {
    // A drag that just ended already sprang the knob to its chosen side.
    if (_dragging || _dragEnded) {
      _dragEnded = false;
      return;
    }
    _press.to(0, spring: HoloMotion.switchKnob);
    _x.to(widget.value ? GlassSwitch.travel : 0);
  }

  void _dragStart(DragStartDetails d) {
    if (!_enabled) return;
    _dragging = true;
    _x.stop();
    _dragStartX = _x.value - d.localPosition.dx;
  }

  void _dragUpdate(DragUpdateDetails d) {
    if (!_dragging) return;
    final raw = _dragStartX + d.localPosition.dx;
    _x.set(rubberClamp(raw, 0, GlassSwitch.travel, 14));
  }

  void _dragEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    _dragEnded = true;
    final v = d.velocity.pixelsPerSecond.dx;
    final want = _x.value + projectMomentum(v, 0.99) > GlassSwitch.travel / 2;
    _press.to(0, spring: HoloMotion.switchKnob);
    if (want != widget.value && _enabled) {
      HoloHaptics.light();
      widget.onChanged!(want);
    }
    // Spring to the side the gesture chose, carrying the finger's velocity.
    _x.to(want ? GlassSwitch.travel : 0, velocity: v, jump: context.reduceMotion);
  }

  void _dragCancel() {
    if (!_dragging) return;
    _dragging = false;
    _release();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final p = h.palette;
    final accent2 = p.gradientAccent.length > 1 ? p.gradientAccent[1] : p.accent;
    final trackOff = BoxDecoration(
      color: h.raisedHigh,
      borderRadius: BorderRadius.circular(HoloRadius.pill),
      border: Border.all(color: h.lineStrong),
    );

    final track = AnimatedBuilder(
      animation: Listenable.merge([_onCurve, _x.animation, _press.animation]),
      builder: (context, _) {
        final on = _onCurve.value;
        final press = _press.value.clamp(0.0, 1.0);
        final sx = 1 + GlassSwitch._stretch * press;
        final sy = 1 - 0.04 * press;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            // Off track + its inner shade.
            Positioned.fill(
              child: DecoratedBox(
                decoration: trackOff,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(HoloRadius.pill),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.center,
                      colors: [
                        (p.shadowInk).withValues(alpha: 0.10),
                        p.shadowInk.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // On: the accent gradient + glow, faded in.
            if (on > 0)
              Positioned.fill(
                child: Opacity(
                  opacity: on,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: h.switchTrackGradient,
                      borderRadius: BorderRadius.circular(HoloRadius.pill),
                      boxShadow: [HoloTheme.cssShadow(0, 4, 14, -6, accent2.withValues(alpha: 0.6))],
                    ),
                  ),
                ),
              ),
            Positioned(
              left: GlassSwitch._inset + _x.value,
              top: GlassSwitch._inset,
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(sx, sy, 1),
                child: _Knob(pressed: press > 0.5),
              ),
            ),
          ],
        );
      },
    );

    Widget visual = SizedBox(
      width: GlassSwitch.trackWidth,
      height: GlassSwitch.trackHeight,
      child: track,
    );
    if (_focused) {
      visual = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(HoloRadius.pill),
          boxShadow: [
            BoxShadow(color: h.background, spreadRadius: 2),
            BoxShadow(color: h.focus, spreadRadius: 4),
          ],
        ),
        child: visual,
      );
    }

    return Semantics(
      container: true,
      toggled: widget.value,
      enabled: _enabled,
      label: widget.semanticLabel,
      onTap: _enabled ? _toggle : null,
      child: FocusableActionDetector(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        enabled: _enabled,
        mouseCursor: _enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            _toggle();
            return null;
          }),
        },
        child: Listener(
          onPointerDown: (_) => _pressDown(),
          onPointerUp: (_) => _release(),
          onPointerCancel: (_) => _release(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            dragStartBehavior: DragStartBehavior.down,
            onTap: _toggle,
            onHorizontalDragStart: _enabled ? _dragStart : null,
            onHorizontalDragUpdate: _enabled ? _dragUpdate : null,
            onHorizontalDragEnd: _enabled ? _dragEnd : null,
            onHorizontalDragCancel: _dragCancel,
            child: Opacity(
              opacity: _enabled ? 1 : 0.45,
              child: SizedBox(
                height: HoloSpace.touchTarget,
                width: GlassSwitch.trackWidth,
                child: Center(child: visual),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The glass knob: white → slightly shaded, soft drop shadow, specular lens
/// on the upper left that widens while pressed.
class _Knob extends StatelessWidget {
  const _Knob({required this.pressed});

  final bool pressed;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    const white = Color(0xFFFFFFFF);
    final shade = Color.lerp(white, h.textSubtle, 0.14)!;
    const black = Color(0xFF000000);
    return SizedBox.square(
      dimension: GlassSwitch._knob,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [white, shade],
          ),
          boxShadow: [
            HoloTheme.cssShadow(0, 3, 8, -2, black.withValues(alpha: 0.32)),
            HoloTheme.cssShadow(0, 0, 0, 0.5, black.withValues(alpha: 0.10)),
          ],
        ),
        child: Stack(
          children: [
            Positioned(
              left: 4,
              right: pressed ? 4 : 7,
              top: 2.5,
              height: 10,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(HoloRadius.pill),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [white.withValues(alpha: 0.95), white.withValues(alpha: 0)],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
