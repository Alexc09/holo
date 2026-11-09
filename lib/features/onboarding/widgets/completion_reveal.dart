// The completion reveal: onboarding slides
// off to the left while black comes in from the right; Home renders under
// the black for 450 ms and is snapshotted; the snapshot rises in as a card
// (.59 → .72) behind a diagonal veil, holds, dips (.67, darker) and zooms to
// full screen as its corners square off. Then the real Home takes over.
// A tap anywhere jumps to the zoom. Only the still snapshot animates, never
// the live Home. Reduced motion never gets here (the screen goes straight
// to Home after the spinner).

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/holo_tokens.dart';

// Timeline, ms from the start of the push.
const _push = 270.0;
const _holdEnd = _push + 450; // 720: card starts
const _cardDur = 1100.0; // → 1820
const _veilStart = _holdEnd + 50; // 770
const _veilDur = 470.0;
const _dipStart = _holdEnd + _cardDur + 250; // 2070
const _dipDur = 320.0;
const _zoomStart = _dipStart + _dipDur; // 2390
const _zoomDur = 150.0;
const _brightBackDur = 200.0;
const _total = 2600.0; // zoom start + brightness back + a frame

class CompletionReveal extends StatefulWidget {
  const CompletionReveal({
    super.key,
    required this.active,
    required this.home,
    required this.onDone,
    required this.child,
  });

  /// Starts the reveal when it turns true.
  final bool active;

  /// Builds the Home preview that is rendered once and snapshotted.
  final WidgetBuilder home;

  /// The reveal finished (or the snapshot failed): show the real Home.
  final VoidCallback onDone;

  /// The onboarding underneath.
  final Widget child;

  @override
  State<CompletionReveal> createState() => _CompletionRevealState();
}

class _CompletionRevealState extends State<CompletionReveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  final _homeKey = GlobalKey();
  ui.Image? _image;
  bool _capturing = false;
  bool _skip = false;
  bool _done = false;

  double get _ms => _c.value * _total;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))
      ..addListener(_tick)
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) _finish();
      });
    if (widget.active) _c.forward();
  }

  @override
  void didUpdateWidget(CompletionReveal old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    _image?.dispose();
    super.dispose();
  }

  void _tick() {
    if (_image == null && !_capturing && _ms >= _holdEnd - 20) _capture();
  }

  void _capture() {
    _capturing = true;
    // Wait for the frame in flight so Home has painted.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ro = _homeKey.currentContext?.findRenderObject();
      ui.Image? img;
      if (ro is RenderRepaintBoundary && ro.hasSize) {
        try {
          img = ro.toImageSync(pixelRatio: MediaQuery.devicePixelRatioOf(context));
        } catch (_) {
          img = null;
        }
      }
      if (img == null) {
        _finish();
        return;
      }
      setState(() => _image = img);
      if (_skip) _jumpToZoom();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onTap() {
    if (_done) return;
    if (_image == null) {
      _skip = true;
      return;
    }
    _jumpToZoom();
  }

  void _jumpToZoom() {
    if (_ms >= _zoomStart) return;
    _c.value = _zoomStart / _total;
    _c.forward();
  }

  void _finish() {
    if (_done) return;
    _done = true;
    widget.onDone();
  }

  static double _seg(double ms, double start, double dur, Curve curve) =>
      curve.transform(((ms - start) / dur).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final w = MediaQuery.sizeOf(context).width;
        final ms = _ms;
        final push = _seg(ms, 0, _push, HoloMotion.inOut);
        final img = _image;

        Widget? card;
        if (img != null) {
          final rise = _seg(ms, _holdEnd, _cardDur, HoloMotion.out);
          final dip = _seg(ms, _dipStart, _dipDur, HoloMotion.inOut);
          final zoom = _seg(ms, _zoomStart, _zoomDur, HoloMotion.inOut);
          final back = _seg(ms, _zoomStart, _brightBackDur, HoloMotion.out);
          final scale = ms < _dipStart
              ? .59 + .13 * rise
              : ms < _zoomStart
                  ? .72 - .05 * dip
                  : .67 + .33 * zoom;
          final dim = .12 * (ms < _zoomStart ? dip : 1 - back);
          final radius = 46 * (1 - zoom);
          final v = -.2 + 1.4 * _seg(ms, _veilStart, _veilDur, HoloMotion.inOut);

          Widget face = ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: Stack(fit: StackFit.expand, children: [
              RawImage(image: img, fit: BoxFit.fill),
              if (dim > 0) ColoredBox(color: HoloShared.black.withValues(alpha: dim)),
            ]),
          );
          if (v < 1.2) {
            final a = (v - .18).clamp(0.0, 1.0), b = v.clamp(0.0, 1.0);
            face = ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => HoloTheme.cssLinearGradient(
                [HoloShared.black, HoloShared.black, HoloShared.black.withValues(alpha: 0), HoloShared.black.withValues(alpha: 0)],
                155,
                [0, a, b <= a ? a + .0001 : b, 1],
              ).createShader(rect),
              child: face,
            );
          }
          card = Opacity(
            opacity: ms < _holdEnd + _cardDur ? rise : 1,
            child: Transform.scale(scale: scale, child: face),
          );
        }

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: HoloTheme.overlayStyleFor(dark: true),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Transform.translate(
                offset: Offset(-w * push, 0),
                child: IgnorePointer(child: ExcludeSemantics(child: widget.child)),
              ),
              Transform.translate(
                offset: Offset(w * (1 - push), 0),
                child: Semantics(
                  label: 'Opening holo',
                  liveRegion: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _onTap,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Home paints once under the black, to be snapshotted.
                        if (img == null)
                          RepaintBoundary(
                            key: _homeKey,
                            child: IgnorePointer(child: ExcludeSemantics(child: Builder(builder: widget.home))),
                          ),
                        // Its own bar style, so Home's (painted below) doesn't win.
                        AnnotatedRegion<SystemUiOverlayStyle>(
                          value: HoloTheme.overlayStyleFor(dark: true),
                          child: const ColoredBox(color: HoloShared.revealBackdrop),
                        ),
                        ?card,
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
