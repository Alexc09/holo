import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/widgets.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import 'content_column.dart';
import 'holo_screen_background.dart';

/// How the header separates from content scrolled under it.
enum ScrollHeaderStyle {
  /// Home and the recording page (`.home-bar` veil): a progressive blur +
  /// fade to the page colour, opacity driven by the offset over
  /// `fadeDistance`.
  blur,

  /// Settings, Usage, Help, Library and every other back-arrow page
  /// (`.topbar`): an opaque bar with a hard bottom edge (content never shows
  /// under it) and a 1 px `glassLine` hairline (`box-shadow: 0 1px 0`) once
  /// the list is scrolled past 4 px, fading in over 220 ms. No blur at all.
  hairline,
}

/// The top bar that is clear at scroll 0 and gains a veil (a progressive blur and a fade to the page
/// colour) as content scrolls under it.
/// The veil's opacity is a pure function of the scroll offset (0 → 1 over
/// [fadeDistance]).
///
/// Put it at the TOP of the page, over the scroll view (a `Stack` with the
/// list underneath, list padded by [ScrollBlurHeader.heightOf]):
///
/// ```dart
/// Stack(children: [
///   ListView(controller: c, padding: EdgeInsets.only(top: ScrollBlurHeader.heightOf(context))),
///   ScrollBlurHeader(controller: c, child: HomeBarRow()),
/// ])
/// ```
///
/// It starts at the screen's top edge and pads itself by the status bar, so
/// the veil runs behind the status bar (full-bleed) and the tint lines up with
/// the page's [HoloScreenBackground] glow.
///
/// [bottom] (e.g. the recording page's sticky Summary · Transcript · Chat
/// tabs once pinned) sits under the bar inside the SAME veil:
/// header and tabs share one veil, never two glass bands.
///
/// [style] [ScrollHeaderStyle.hairline] is the Settings-type bar: opaque
/// ground + hairline, no veil (see the enum).
///
/// Performance: nothing is painted at scroll 0 (no `BackdropFilter` in the
/// tree); once scrolled, one shader backdrop pass whose work is limited to the
/// 52 px fade strip (see [ScrollBlurVeil]).
class ScrollBlurHeader extends StatefulWidget {
  const ScrollBlurHeader({
    super.key,
    required this.controller,
    required this.child,
    this.bottom,
    this.fadeDistance = 48,
    this.barHeight = HoloSpace.topBar,
    this.style = ScrollHeaderStyle.blur,
  });

  /// [ScrollHeaderStyle.blur] (Home, recording page) or
  /// [ScrollHeaderStyle.hairline] (Settings-type pages).
  final ScrollHeaderStyle style;

  /// Offset past which the hairline shows (> 4).
  static const double hairlineAfter = 4;

  /// The scroll view under the header. Its offset drives the veil.
  final ScrollController controller;

  /// The bar content (☰ · title · 🔍 · ⚙). Laid out at least [barHeight]
  /// tall; it grows with large text.
  final Widget child;

  /// Optional pinned row under the bar, inside the same veil.
  final Widget? bottom;

  /// Scroll distance over which the veil fades in (48 px).
  final double fadeDistance;
  final double barHeight;

  /// Status bar + bar height: the top padding for the list underneath
  /// (without [bottom]).
  static double heightOf(BuildContext context, {double barHeight = HoloSpace.topBar}) =>
      MediaQuery.viewPaddingOf(context).top + barHeight;

  /// Veil opacity for a scroll [offset].
  static double progressFor(double offset, [double fadeDistance = 48]) =>
      fadeDistance <= 0 ? (offset > 0 ? 1 : 0) : (offset / fadeDistance).clamp(0.0, 1.0);

  @override
  State<ScrollBlurHeader> createState() => _ScrollBlurHeaderState();
}

class _ScrollBlurHeaderState extends State<ScrollBlurHeader> {
  double _t = 0;
  double _offset = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());
  }

  @override
  void didUpdateWidget(ScrollBlurHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
      _onScroll();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    if (!mounted) return;
    final c = widget.controller;
    final offset = c.hasClients && c.positions.length == 1 && c.position.hasPixels ? c.position.pixels : 0.0;
    final t = ScrollBlurHeader.progressFor(offset, widget.fadeDistance);
    // Hairline style only cares about two thresholds; skip rebuilds between.
    final changed = widget.style == ScrollHeaderStyle.blur
        ? t != _t
        : (offset > 0) != (_offset > 0) ||
            (offset > ScrollBlurHeader.hairlineAfter) != (_offset > ScrollBlurHeader.hairlineAfter);
    _offset = offset;
    if (changed) {
      setState(() => _t = t);
    } else {
      _t = t;
    }
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.viewPaddingOf(context).top;
    final hairline = widget.style == ScrollHeaderStyle.hairline;
    // Wide screens: ground, veil and hairline run past the content column
    // to the screen edges; the bar's controls stay in the column.
    final bleed = HoloBleed.sidesOf(context);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Hairline style: the page's own ground (colour + glow) behind the
        // bar as soon as anything is under it, with a hard bottom edge. It is
        // instant on purpose: at offset 0 nothing is under the bar, and a
        // fade would let content show through.
        if (hairline && _offset > 0)
          Positioned(
            left: -bleed.left,
            right: -bleed.right,
            top: 0,
            bottom: 0,
            child: IgnorePointer(child: HoloBleed.ground(context, const _PageGround())),
          ),
        if (hairline)
          Positioned(
            left: -bleed.left,
            right: -bleed.right,
            bottom: -1,
            height: 1,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _offset > ScrollBlurHeader.hairlineAfter ? 1 : 0,
                duration: context.motionDuration(HoloMotion.s),
                curve: HoloMotion.out,
                child: ColoredBox(color: context.holo.glass.line),
              ),
            ),
          ),
        if (!hairline && _t > 0)
          Positioned(
            left: -bleed.left,
            right: -bleed.right,
            top: 0,
            // The veil runs 24 px past the bar so it never ends on a hard line.
            bottom: -ScrollBlurVeil.fadeExtent,
            child: IgnorePointer(child: HoloBleed.ground(context, ScrollBlurVeil(progress: _t))),
          ),
        Padding(
          padding: EdgeInsets.only(top: top),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(constraints: BoxConstraints(minHeight: widget.barHeight), child: widget.child),
              ?widget.bottom,
            ],
          ),
        ),
      ],
    );
  }
}

/// The page ground ([HoloScreenBackground]) clipped to this box; lines up
/// with the page's glow as long as the box starts at the screen's top edge.
class _PageGround extends StatelessWidget {
  const _PageGround();

  @override
  Widget build(BuildContext context) => ClipRect(
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minHeight: 0,
          maxHeight: MediaQuery.sizeOf(context).height,
          child: const HoloScreenBackground(),
        ),
      );
}

/// The header's backdrop on its own: the page's ground (colour + glow),
/// solid at the top and fading out (eased, 1 − x²) over its last 52 px, over a progressive
/// blur (blur 14, easing off from 55 % of the height to
/// nothing at the bottom edge). Fill the area from the screen's top edge down
/// to [fadeExtent] below the last pinned element; [progress] 0..1 is its
/// opacity (build nothing at 0; the parent should skip it, as
/// [ScrollBlurHeader] does).
///
/// The blur is ONE backdrop filter: Impeller's own σ 14 Gaussian, then a
/// fragment shader (`shaders/veil_blur.frag`) that fades the blurred image
/// out with a smooth mask, so `BackdropFilter`'s srcOver crossfades blurred
/// over sharp with no band edges. (Stacked blur bands of σ 14 / 7 / 3 tore
/// text lines and, with `TileMode.clamp` on Impeller, smeared the band edges:
/// text looked "stretched and zoomed in".) The mask also carries [progress],
/// so no `BackdropFilter` sits inside an `Opacity` layer.
///
/// Tint only (no blur) with reduced motion, reduce transparency, without
/// Impeller (`ImageFilter.isShaderFilterSupported`), or until the shader has
/// loaded. Assumes the veil starts at the screen's top edge.
///
/// [opaque]: the recording page (`.d-bar`). There the bar sits in normal
/// layout above the scroll area, so list text never shows under it, and the
/// mini-player hangs flush below it. The veil is then the page ground,
/// fully opaque, with a hard bottom edge (no fade, no blur) and a 1 px
/// `glassLine` hairline under it (`.is-scrolled { box-shadow: 0 1px 0 }`) that
/// fades in with [progress]. Size it to the bar exactly (no [fadeExtent]).
///
/// Use it directly when the pinned region is assembled differently (e.g.
/// behind a `SliverPersistentHeader`); keep it to ONE veil per screen.
class ScrollBlurVeil extends StatefulWidget {
  const ScrollBlurVeil({super.key, required this.progress, this.opaque = false});

  final double progress;

  /// Opaque ground + hairline, no fade below the bar (recording page).
  final bool opaque;

  /// How far the veil runs past the chrome it sits behind.
  static const double fadeExtent = 24;

  /// Length of the fade at the veil's bottom edge (veilEnd − 52).
  static const double fadeLength = 52;

  /// blur(14px) at full strength.
  static const double sigma = 14;

  /// Positions along the fade (0 = its top, 1 = the veil's bottom edge) where
  /// the tint's eased alpha (1 − x²) is sampled.
  static const List<double> _fadeXs = [0, .25, .5, .75, 1];

  /// Fraction of the veil's height where the blur mask starts to fall (55 %).
  static const double rampStart = .55;

  @override
  State<ScrollBlurVeil> createState() => _ScrollBlurVeilState();
}

/// Loads `shaders/veil_blur.frag` once per app run.
abstract final class _VeilBlurProgram {
  static ui.FragmentProgram? program;
  static Future<ui.FragmentProgram?>? _loading;

  static Future<ui.FragmentProgram?> load() => _loading ??= ui.FragmentProgram.fromAsset('shaders/veil_blur.frag')
      .then<ui.FragmentProgram?>((p) => program = p, onError: (Object e) {
        // No shader: the veil keeps its tint without the blur; logged since the asset should load.
        if (kDebugMode) debugPrint('[ScrollBlurVeil] veil_blur.frag not loaded: $e');
        return null;
      });
}

class _ScrollBlurVeilState extends State<ScrollBlurVeil> {
  // Device check: 1 = the blur mask as red on the left half.
  static const double _debug = 0;

  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    if (!ui.ImageFilter.isShaderFilterSupported) return;
    final ready = _VeilBlurProgram.program;
    if (ready != null) {
      _shader = ready.fragmentShader();
    } else {
      _VeilBlurProgram.load().then((p) {
        if (mounted && p != null) setState(() => _shader = p.fragmentShader());
      });
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  ui.ImageFilter _filter(ui.FragmentShader s, Size size, double mix) {
    // Floats 0..1 are u_size and the sampler is the (blurred) backdrop: both
    // set by the engine.
    s
      ..setFloat(2, size.width)
      ..setFloat(3, 0)
      ..setFloat(4, size.height)
      ..setFloat(5, ScrollBlurVeil.rampStart)
      ..setFloat(6, mix)
      ..setFloat(7, _debug);
    return ui.ImageFilter.compose(
      outer: ui.ImageFilter.shader(s),
      inner: ui.ImageFilter.blur(sigmaX: ScrollBlurVeil.sigma, sigmaY: ScrollBlurVeil.sigma),
    );
  }

  @override
  Widget build(BuildContext context) {
    final progress = widget.progress;
    if (progress <= 0) return const SizedBox.shrink();
    if (widget.opaque) {
      // Instant ground on purpose: a fading ground would let text show through.
      return Stack(clipBehavior: Clip.none, children: [
        const Positioned.fill(child: RepaintBoundary(child: _PageGround())),
        Positioned(
          left: 0,
          right: 0,
          bottom: -1,
          height: 1,
          child: Opacity(
            opacity: progress,
            child: ColoredBox(color: context.holo.glass.line),
          ),
        ),
      ]);
    }
    final shader = _shader;
    final blurOn = shader != null && !context.holo.glass.solid && !context.reduceMotion;
    return LayoutBuilder(builder: (context, box) {
      final h = box.maxHeight.isFinite ? box.maxHeight : 0.0;
      final w = box.maxWidth.isFinite ? box.maxWidth : 0.0;
      if (h <= 0 || w <= 0) return const SizedBox.shrink();
      final solidUntil = ((h - ScrollBlurVeil.fadeLength) / h).clamp(0.0, 1.0);
      // Eased fade (alpha = 1 − x² over the last 52 px): denser right under
      // the bar, so a row pushed under it is masked out, still reaching 0
      // smoothly at the edge (no band).
      final fadeStops = [for (final x in ScrollBlurVeil._fadeXs) solidUntil + (1 - solidUntil) * x];
      final tint = ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => ui.Gradient.linear(
          r.topCenter,
          r.bottomCenter,
          [
            const Color(0xFF000000),
            for (final x in ScrollBlurVeil._fadeXs) Color.fromRGBO(0, 0, 0, 1 - x * x),
          ],
          [0, ...fadeStops],
        ),
        child: const _PageGround(),
      );
      final fadedTint = progress >= 1 ? tint : Opacity(opacity: progress, child: tint);
      if (!blurOn) return RepaintBoundary(child: fadedTint);
      return RepaintBoundary(
        child: Stack(children: [
          Positioned.fill(
            child: ClipRect(
              child: BackdropFilter(
                filter: _filter(shader, Size(w, h), progress),
                child: const SizedBox.expand(),
              ),
            ),
          ),
          Positioned.fill(child: fadedTint),
        ]),
      );
    });
  }
}
