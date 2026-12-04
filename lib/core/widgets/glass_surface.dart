import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../theme/holo_theme_ext.dart';

/// The holo glass material: a
/// translucent fill over a backdrop blur, a 1 px bright top edge, a 1 px
/// hairline ring and a soft shadow drawn OUTSIDE the shape.
///
/// Use it only for floating chrome over content (Record pill, toasts, trays,
/// overlay card, menus, the sticky tab bar). Never on list rows or settings
/// cards.
///
/// Solid (opaque `background`, no `BackdropFilter`) when any of:
/// - "Reduce transparency" is on or the OS asks for high contrast
///   (`context.holo.glass.solid`);
/// - [solid] is true;
/// - it sits inside another glass surface (never glass on glass). Every
///   non-solid [GlassSurface] marks its subtree with [GlassScope]; wrap your
///   own blurred surfaces (e.g. a sheet that uses a pre-blurred snapshot) in a
///   [GlassScope] so glass placed inside them turns solid too.
///
/// Performance: the blur sits in a [RepaintBoundary];
/// when [opacity] is 0 no `BackdropFilter` is built at all (an invisible
/// filter still blurs every frame). If a [BackdropGroup] is above, the filter
/// joins it (`BackdropFilter.grouped`) so sibling glass shares one backdrop
/// read, unless [shareBackdrop] is false. Glass that can OVERLAP other glass
/// (stacked toasts) must pass false: filters sharing a backdrop key read the
/// backdrop once, so the front one would not blur the glass behind it.
class GlassSurface extends StatefulWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(HoloRadius.sheet)),
    this.strong = false,
    this.solid = false,
    this.opacity = 1,
    this.padding,
    this.fill,
    this.shadow,
    this.edge = true,
    this.ringColor,
    this.solidRingColor,
    this.shareBackdrop = true,
  });

  /// Join an ancestor [BackdropGroup]'s shared backdrop read. False for glass
  /// that overlaps other glass (Flutter: filters that overlap must not share
  /// a backdrop key).
  final bool shareBackdrop;

  final Widget child;

  /// Shape. Sheets pass top-only corners.
  final BorderRadius borderRadius;

  /// Big surfaces (sheets, trays, overlay card, drawer, toasts): the stronger
  /// fill (84 % / 82 %) and blur (σ 16). Chrome uses the default (62 % / 58 %,
  /// σ 12).
  final bool strong;

  /// Force the solid variant (e.g. a menu shown over an open sheet when the
  /// two are not in the same subtree).
  final bool solid;

  /// 0..1. At 0 the surface is not painted and no blur is built. Drive it from
  /// an animation for glass that appears (the blur ramps with it).
  final double opacity;

  final EdgeInsetsGeometry? padding;

  /// Overrides the glass fill (non-solid only).
  final Color? fill;

  /// Overrides the shadow; `const []` for none. Default: `glass.shadow`.
  final List<BoxShadow>? shadow;

  /// Draw the 1 px top highlight.
  final bool edge;

  /// Hairline ring colour; default `glass.line`.
  final Color? ringColor;

  /// Ring colour in the solid variant; default [ringColor] / `glass.line`.
  final Color? solidRingColor;

  /// True when [context] sits inside a non-solid glass surface (or a
  /// [GlassScope]); glass placed there must be solid.
  static bool isOverGlass(BuildContext context) => GlassScope.isOverGlass(context);

  /// Whether a [GlassSurface] built at [context] with [solid] would render
  /// solid. Lets callers pick matching text colours.
  static bool resolvesSolid(BuildContext context, {bool solid = false}) =>
      solid || context.holo.glass.solid || GlassScope.isOverGlass(context);

  @override
  State<GlassSurface> createState() => _GlassSurfaceState();

  Widget _build(BuildContext context, GlobalKey childKey) {
    final holo = context.holo;
    final g = holo.glass;
    final isSolid = resolvesSolid(context, solid: solid);
    final shadows = shadow ?? g.shadow;
    final ring = isSolid ? (solidRingColor ?? ringColor ?? g.line) : (ringColor ?? g.line);
    final color = isSolid ? holo.background : (fill ?? (strong ? g.fillStrong : g.fill));

    // The wrappers around the child change at opacity 0 and 1 (blur, Opacity).
    // The key moves the child instead of building it again, so its state stays
    // and its semantics nodes keep their ids and parents. Rebuilt, a fading
    // menu's GlobalKey-ed items kept their ids under new parent nodes, and
    // iOS then lost their parents and placed them at the screen's top-left.
    Widget content = KeyedSubtree(key: childKey, child: child);
    if (padding != null) content = Padding(padding: padding!, child: content);

    Widget body = CustomPaint(
      painter: _GlassFacePainter(
        radius: borderRadius,
        textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
        fill: color,
        edge: edge ? g.edge : null,
        ring: ring,
      ),
      child: isSolid ? content : GlassScope(child: content),
    );

    final visible = opacity > 0;
    if (!isSolid && visible) {
      final sigma = strong ? HoloBlur.strong : HoloBlur.chrome;
      // Tile mode left to the engine (mirror for backdrops): Impeller clips a
      // backdrop's input to the clip, and clamp smears the edge rows.
      final filter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma);
      body = RepaintBoundary(
        child: ClipRRect(
          borderRadius: borderRadius,
          child: shareBackdrop && BackdropGroup.of(context) != null
              ? BackdropFilter.grouped(filter: filter, child: body)
              : BackdropFilter(filter: filter, child: body),
        ),
      );
    } else {
      body = ClipRRect(borderRadius: borderRadius, child: body);
    }

    if (shadows.isNotEmpty) {
      body = CustomPaint(
        painter: _OuterShadowPainter(
          radius: borderRadius,
          textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
          shadows: shadows,
        ),
        child: body,
      );
    }

    if (opacity >= 1) return body;
    // Opacity 0 skips painting; the subtree has no BackdropFilter then.
    return Opacity(opacity: opacity.clamp(0.0, 1.0), child: body);
  }
}

class _GlassSurfaceState extends State<GlassSurface> {
  final _childKey = GlobalKey();

  @override
  Widget build(BuildContext context) => widget._build(context, _childKey);
}

/// Marks a subtree as sitting on glass: every [GlassSurface] inside renders
/// solid (never glass on glass). [GlassSurface] inserts one
/// automatically; use it yourself around custom blurred surfaces.
class GlassScope extends InheritedWidget {
  const GlassScope({super.key, required super.child});

  static bool isOverGlass(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassScope>() != null;

  @override
  bool updateShouldNotify(GlassScope oldWidget) => false;
}

/// Fill + CSS `inset 0 1px 0 edge` (a 1 px band along the top that follows
/// the corners) + a 1 px inner hairline ring.
class _GlassFacePainter extends CustomPainter {
  const _GlassFacePainter({
    required this.radius,
    required this.textDirection,
    required this.fill,
    required this.edge,
    required this.ring,
  });

  final BorderRadius radius;
  final TextDirection textDirection;
  final Color fill;
  final Color? edge;
  final Color ring;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = radius.resolve(textDirection).toRRect(Offset.zero & size);
    canvas.drawRRect(rrect, Paint()..color = fill);
    if (edge != null && edge!.a > 0) {
      final band = Path.combine(
        PathOperation.difference,
        Path()..addRRect(rrect),
        Path()..addRRect(rrect.shift(const Offset(0, 1))),
      );
      canvas.drawPath(band, Paint()..color = edge!);
    }
    if (ring.a > 0) {
      canvas.drawRRect(
        rrect.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = ring,
      );
    }
  }

  @override
  bool shouldRepaint(_GlassFacePainter old) =>
      old.radius != radius ||
      old.textDirection != textDirection ||
      old.fill != fill ||
      old.edge != edge ||
      old.ring != ring;
}

/// CSS-style outer box shadow: painted only OUTSIDE the shape, so it never
/// darkens a translucent fill (a plain `BoxShadow` paints under the box too).
class _OuterShadowPainter extends CustomPainter {
  const _OuterShadowPainter({
    required this.radius,
    required this.textDirection,
    required this.shadows,
  });

  final BorderRadius radius;
  final TextDirection textDirection;
  final List<BoxShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = radius.resolve(textDirection).toRRect(Offset.zero & size);
    var reach = 0.0;
    for (final s in shadows) {
      final r = s.blurRadius * 2 + s.spreadRadius.abs() + s.offset.distance;
      if (r > reach) reach = r;
    }
    final outside = Path.combine(
      PathOperation.difference,
      Path()..addRect(rrect.outerRect.inflate(reach + 2)),
      Path()..addRRect(rrect),
    );
    canvas.save();
    canvas.clipPath(outside);
    for (final s in shadows) {
      canvas.drawRRect(rrect.shift(s.offset).inflate(s.spreadRadius), s.toPaint());
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OuterShadowPainter old) =>
      old.radius != radius || old.textDirection != textDirection || !_sameShadows(old.shadows, shadows);

  static bool _sameShadows(List<BoxShadow> a, List<BoxShadow> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
