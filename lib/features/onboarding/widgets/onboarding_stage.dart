// Steps push like a native stack:
// forward, the new page slides in from the right while the old one shifts
// left 30 % and dims; back is the mirror. 380 ms on the drawer curve (one
// controller, both pages run forward on it, so no reversed ease). A change
// mid-push finishes the running one at once. Reduced motion: the old page
// fades out over 160 ms on top of the new one.

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/holo_tokens.dart';

class OnboardingStage extends StatefulWidget {
  const OnboardingStage({super.key, required this.pageId, required this.forward, required this.child});

  /// Identity of [child]; a new id pushes.
  final String pageId;
  final bool forward;
  final Widget child;

  @override
  State<OnboardingStage> createState() => _OnboardingStageState();
}

class _Entry {
  _Entry(this.id, this.child);
  final String id;
  Widget child;
}

class _OnboardingStageState extends State<OnboardingStage> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 380))
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed && _out != null) setState(() => _out = null);
    });
  late _Entry _in = _Entry(widget.pageId, widget.child);
  _Entry? _out;
  bool _forward = true;
  bool _fade = false;

  @override
  void didUpdateWidget(OnboardingStage old) {
    super.didUpdateWidget(old);
    if (widget.pageId == _in.id) {
      _in.child = widget.child;
      return;
    }
    // Interrupted: the running push finishes at once.
    _out = _Entry(_in.id, _in.child);
    _in = _Entry(widget.pageId, widget.child);
    _forward = widget.forward;
    _fade = context.reduceMotion;
    _c.duration = _fade ? HoloMotion.xs : const Duration(milliseconds: 380);
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dimBase = HoloShared.black.withValues(alpha: context.holo.isDark ? .42 : .14);
    final shadow = [
      BoxShadow(
        color: HoloShared.black.withValues(alpha: .22),
        offset: const Offset(-18, 0),
        blurRadius: 36,
        spreadRadius: -12,
      ),
    ];

    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      return AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final out = _out;
          final t = HoloMotion.drawer.transform(_c.value);
          // Every page keeps the same wrapper chain whether or not a push is
          // running, so its state (a half-typed key) survives the push.
          Widget slot(_Entry e, {required bool active, double x = 0, double dim = 0, double opacity = 1, bool lifted = false}) {
            return KeyedSubtree(
              key: ValueKey(e.id),
              child: Opacity(
                opacity: opacity,
                child: Transform.translate(
                  offset: Offset(x, 0),
                  child: DecoratedBox(
                    decoration: BoxDecoration(boxShadow: lifted ? shadow : null),
                    child: Stack(fit: StackFit.expand, children: [
                      IgnorePointer(
                        ignoring: !active,
                        child: ExcludeSemantics(excluding: !active, child: RepaintBoundary(child: e.child)),
                      ),
                      IgnorePointer(child: ColoredBox(color: dimBase.withValues(alpha: dimBase.a * dim))),
                    ]),
                  ),
                ),
              ),
            );
          }

          if (out == null) return Stack(fit: StackFit.expand, children: [slot(_in, active: true)]);
          if (_fade) {
            return Stack(fit: StackFit.expand, children: [
              slot(_in, active: true),
              slot(out, active: false, opacity: 1 - _c.value),
            ]);
          }
          // Forward: the new page on top, in from the right; back: the old
          // page on top, out to the right.
          if (_forward) {
            return Stack(fit: StackFit.expand, children: [
              slot(out, active: false, x: -.3 * w * t, dim: t),
              slot(_in, active: true, x: (1 - t) * w, lifted: true),
            ]);
          }
          return Stack(fit: StackFit.expand, children: [
            slot(_in, active: true, x: -.3 * w * (1 - t), dim: 1 - t),
            slot(out, active: false, x: t * w, lifted: true),
          ]);
        },
      );
    });
  }
}
