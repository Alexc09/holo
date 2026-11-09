import 'package:flutter/widgets.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/holo_tokens.dart';

/// The still glass orb inside the level ring: a
/// layered radial body in the record-blob colours, three swirl patches, a rim
/// light, a specular highlight and a soft shadow. The swirls are painted
/// still, with no rotation or tilt. Paused, a calm
/// layer fades in between the swirls and the rim.
/// Reduce transparency: a solid body, no swirls or highlight.
class RecorderOrb extends StatelessWidget {
  const RecorderOrb({super.key, required this.paused});

  final bool paused;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final reduce = context.reduceMotion;
    return ExcludeSemantics(
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: _OrbPainter(theme: h),
            foregroundPainter: h.solidGlass ? null : _OrbLightPainter(theme: h),
            // .orb-calm: surface@80 %, faded to .55 while paused (400 ms ease-out).
            child: AnimatedOpacity(
              opacity: paused ? 0.55 : 0,
              duration: reduce ? HoloMotion.reducedMotionFade : HoloMotion.l,
              curve: HoloMotion.out,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: (h.solidGlass ? h.surface : h.surface.withValues(alpha: 0.8)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

(Color, Color, Color) _blobs(HoloTheme theme) {
  final stops = theme.palette.gradientRecordOrb;
  final blob1 = stops.first;
  final blob2 = stops.length > 1 ? stops[1] : blob1;
  final blob3 = stops.length > 2 ? stops[2] : blob2;
  return (blob1, blob2, blob3);
}

/// Shadow, body and swirls: everything under the calm layer.
class _OrbPainter extends CustomPainter {
  _OrbPainter({required this.theme});

  final HoloTheme theme;

  @override
  void paint(Canvas canvas, Size size) {
    final (blob1, blob2, blob3) = _blobs(theme);
    const white = HoloShared.white;
    const black = HoloShared.black;
    final r = size.shortestSide / 2;
    final c = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: c, radius: r);

    // .orb-shadow: a soft ellipse under the orb (pre-feathered, no blur filter).
    final shadowRect = Rect.fromLTWH(size.width * 0.12, size.height * 0.9, size.width * 0.76, size.height * 0.24);
    canvas.drawOval(
      shadowRect,
      Paint()
        ..shader = RadialGradient(
          colors: [blob1.withValues(alpha: 0.34), blob1.withValues(alpha: 0)],
        ).createShader(shadowRect),
    );

    if (theme.solidGlass) {
      canvas.drawCircle(c, r, Paint()..color = blob1);
      return;
    }

    // .orb-body: radial-gradient(120% 120% at 35% 30%, mix(blob2 70%, white) 0,
    // blob1 62%, mix(blob1 78%, black@90%) 100%). CSS radii are 1.2 × the
    // box; Flutter's radius is a fraction of the shortest side, so 1.2.
    final focus = Offset(rect.left + size.width * 0.35, rect.top + size.height * 0.30);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          center: Alignment((focus.dx - c.dx) / r, (focus.dy - c.dy) / r),
          radius: 1.2,
          colors: [Color.lerp(white, blob2, 0.7)!, blob1, Color.lerp(black.withValues(alpha: 0.9), blob1, 0.78)!],
          stops: const [0, 0.62, 1],
        ).createShader(rect),
    );

    // .orb-swirl s1–s3: `#recorder .rec-orb > i { inset: 0 }` out-ranks the
    // swirls' own `inset: -30%` (specificity 1-1-1 vs 1-1-0), so each sits on
    // the orb box: elliptical radial-gradient(rx% ry% at x% y%, colour, transparent 70%).
    canvas.save();
    canvas.clipPath(Path()..addOval(rect));
    final box = rect;
    void swirl(double rx, double ry, double x, double y, Color color) {
      canvas.save();
      canvas.translate(box.left + box.width * x, box.top + box.height * y);
      canvas.scale(box.width * rx, box.height * ry);
      const unit = Rect.fromLTRB(-1, -1, 1, 1);
      canvas.drawRect(
        unit,
        Paint()
          ..shader = RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
            stops: const [0, 0.7],
          ).createShader(unit),
      );
      canvas.restore();
    }

    swirl(0.34, 0.30, 0.30, 0.35, blob2.withValues(alpha: 0.85));
    swirl(0.30, 0.34, 0.70, 0.60, blob3.withValues(alpha: 0.80));
    swirl(0.28, 0.26, 0.45, 0.75, Color.lerp(white, blob1, 0.6)!.withValues(alpha: 0.7));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OrbPainter old) => old.theme != theme;
}

/// Rim light, specular highlight and the 1 px edge: above the calm layer.
class _OrbLightPainter extends CustomPainter {
  _OrbLightPainter({required this.theme});

  final HoloTheme theme;

  @override
  void paint(Canvas canvas, Size size) {
    final (_, _, blob3) = _blobs(theme);
    const white = HoloShared.white;
    final r = size.shortestSide / 2;
    final c = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: c, radius: r);

    canvas.save();
    canvas.clipPath(Path()..addOval(rect));
    // .orb-rim: a bright inner top edge and a blob-3 glow along the bottom.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [blob3.withValues(alpha: 0.4), blob3.withValues(alpha: 0)],
          stops: const [0, 0.32],
        ).createShader(rect),
    );
    canvas.drawCircle(
      c.translate(0, 2),
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.center,
          colors: [white.withValues(alpha: 0.45), white.withValues(alpha: 0)],
        ).createShader(rect),
    );
    // .orb-spec: `.rec-orb > i { inset: 0 }` also out-ranks its
    // `inset: 9% 46% 58% 16%`, so it covers the whole orb:
    // radial-gradient(closest-side, white@85 % → 0) at opacity .8, the
    // lit-through centre. The −20° rotation is moot on a circle.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [white.withValues(alpha: 0.85 * 0.8), white.withValues(alpha: 0)],
        ).createShader(rect),
    );
    canvas.restore();

    canvas.drawCircle(
      c,
      r - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = white.withValues(alpha: 0.18),
    );
  }

  @override
  bool shouldRepaint(_OrbLightPainter old) => old.theme != theme;
}
