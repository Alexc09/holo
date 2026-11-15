import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/holo_theme_ext.dart';
import '../theme/holo_tokens.dart';
import 'content_column.dart';

/// The full-bleed screen ground: the theme's `background` plus its ambient
/// glow layers, painted across the WHOLE screen (behind the status bar and
/// the gesture bar), and the theme's system-bar style.
///
/// Put it at the very root of a page, outside any `SafeArea`, and make the
/// page's `Scaffold` transparent:
/// ```dart
/// HoloScreenBackground(
///   child: Scaffold(backgroundColor: Colors.transparent, body: SafeArea(child: …)),
/// )
/// ```
/// Each page owns one (it is opaque), so pages stay opaque during the
/// route cross-fade. Glow geometry is relative to the screen size
/// (`MediaQuery.sizeOf`), so it lines up identically on every page; the
/// widget assumes it starts at the screen's top-left corner, or, inside a
/// [HoloContentColumn], at the column's top-left corner (it then paints the
/// glow of the whole screen, shifted, so a header's ground still lines up).
///
/// On a wide screen [child] is laid out in the centred content column
/// ([HoloContentColumn]) while the ground fills the whole screen, so every
/// page gets the tablet layout from here. [capContent] false hands [child]
/// the full width (a page whose own ground must stay full-bleed caps its
/// content itself).
class HoloScreenBackground extends StatelessWidget {
  const HoloScreenBackground({super.key, this.child, this.systemOverlay, this.capContent = true});

  final Widget? child;

  /// Whether [child] goes in the content column on wide screens.
  final bool capContent;

  /// Overrides the status/navigation bar style (e.g. onboarding scenes:
  /// `HoloTheme.overlayStyleFor(dark: scene.dark)`).
  final SystemUiOverlayStyle? systemOverlay;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final placement = HoloContentColumn.placementOf(context);
    final screen = placement?.screen ?? MediaQuery.sizeOf(context);
    final child = this.child;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemOverlay ?? holo.systemOverlay,
      child: CustomPaint(
        painter: _AmbientPainter(holo.background, holo.ambient, screen, placement?.left ?? 0),
        isComplex: true,
        // Keeps page repaints from re-painting the glow layers.
        child: RepaintBoundary(
          child: child == null
              ? const SizedBox.expand()
              : capContent
                  ? HoloContentColumn(child: child)
                  : child,
        ),
      ),
    );
  }
}

/// Paints the screen background: CSS
/// `radial-gradient(W% H% at X% Y%, color@strength 0%, transparent fade%)`
/// layers over a flat background. Each layer is an ellipse with radii
/// (W·screenWidth, H·screenHeight) centred at the glow's alignment. [left]
/// is where this box starts on that screen (a content column's left edge).
class _AmbientPainter extends CustomPainter {
  const _AmbientPainter(this.background, this.glows, this.screen, this.left);

  final Color background;
  final List<HoloGlow> glows;
  final Size screen;
  final double left;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.drawRect(bounds, Paint()..color = background);
    if (screen.isEmpty) return;
    // Later CSS layers sit underneath earlier ones: paint last → first.
    for (final g in glows.reversed) {
      final rx = g.widthFactor * screen.width;
      final ry = g.heightFactor * screen.height;
      if (rx <= 0 || ry <= 0 || g.strength <= 0) continue;
      final cx = (g.alignment.x + 1) / 2 * screen.width - left;
      final cy = (g.alignment.y + 1) / 2 * screen.height;
      canvas.save();
      canvas.clipRect(bounds);
      canvas.translate(cx, cy);
      canvas.scale(rx, ry);
      // In unit space the ellipse is a circle of radius 1.
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [g.color.withValues(alpha: g.strength), g.color.withValues(alpha: 0)],
          stops: [0, g.fade.clamp(0.001, 1.0)],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: 1));
      canvas.drawRect(Rect.fromLTRB(-cx / rx, -cy / ry, (size.width - cx) / rx, (size.height - cy) / ry), paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_AmbientPainter old) =>
      old.background != background || old.screen != screen || old.left != left || !identical(old.glows, glows);
}
