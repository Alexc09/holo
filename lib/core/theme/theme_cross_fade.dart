import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'holo_motion.dart';

/// Theme switch: one quiet 260 ms
/// cross-fade of the whole screen.
///
/// When [themeKey] changes, the last frame of [child] is snapshotted before
/// the new theme is laid out, shown on top, and faded out over the new theme
/// once its first frame is up. With Android "Remove animations" on (or if the
/// snapshot fails) the theme simply swaps.
class ThemeCrossFade extends StatefulWidget {
  const ThemeCrossFade({super.key, required this.themeKey, required this.child});

  final Object themeKey;
  final Widget child;

  @override
  State<ThemeCrossFade> createState() => _ThemeCrossFadeState();
}

class _ThemeCrossFadeState extends State<ThemeCrossFade> with SingleTickerProviderStateMixin {
  final _boundary = GlobalKey();
  late final AnimationController _fade;
  late final Animation<double> _opacity;
  ui.Image? _old;

  @override
  void initState() {
    super.initState();
    // Not on first use: without a theme change that would be in [dispose],
    // too late for a ticker.
    _fade = AnimationController(vsync: this, duration: HoloMotion.navIn)
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) _clear();
      });
    _opacity = ReverseAnimation(CurvedAnimation(parent: _fade, curve: HoloMotion.nav));
  }

  @override
  void didUpdateWidget(ThemeCrossFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.themeKey == widget.themeKey) return;
    if (SemanticsBinding.instance.disableAnimations) {
      // Swap instantly (build runs next; no setState needed here).
      _fade.stop();
      _old?.dispose();
      _old = null;
      return;
    }
    // Called during build, before the new theme reaches layout and paint, so
    // the boundary still holds the old frame.
    final box = _boundary.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary || !box.hasSize) return;
    final ui.Image shot;
    try {
      shot = box.toImageSync(pixelRatio: View.of(context).devicePixelRatio);
    } catch (_) {
      return;
    }
    _old?.dispose();
    _old = shot;
    _fade.value = 0;
    // Start once the new theme's (heavier) first frame is on screen, so the
    // whole 260 ms is visible.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && _old == shot) _fade.forward(from: 0);
    });
  }

  void _clear() {
    if (_old == null) return;
    _fade.stop();
    final old = _old;
    if (mounted) {
      setState(() => _old = null);
    } else {
      _old = null;
    }
    old?.dispose();
  }

  @override
  void dispose() {
    _fade.dispose();
    _old?.dispose();
    _old = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final old = _old;
    return Stack(
      textDirection: TextDirection.ltr,
      fit: StackFit.expand,
      children: [
        RepaintBoundary(key: _boundary, child: widget.child),
        if (old != null)
          IgnorePointer(
            child: ExcludeSemantics(
              child: FadeTransition(
                opacity: _opacity,
                child: RawImage(image: old, fit: BoxFit.fill),
              ),
            ),
          ),
      ],
    );
  }
}
