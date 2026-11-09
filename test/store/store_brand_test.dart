// Play Store listing art, rendered from the app's own brand code: the
// Voice-bars mark (HoloLogoPainter), the Light theme's gradient tokens and
// the bundled Figtree face. Render-only; skipped unless HOLO_SCREENS is set.
//
// Run (writes into $HOLO_SHOTS_DIR):
//   HOLO_SHOTS_DIR=/abs/dir ./test/screens/run_screens.sh test/store/store_brand_test.dart
@Tags(['screens'])
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_theme_ext.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/holo_logo.dart';

import '../screens/harness.dart' show loadAppFonts, screensEnabled, shotsDir;

const _p = HoloPalette.light;

/// Renders [child] at [logical] size and writes `<name>.png` at [pixelRatio].
Future<void> _render(WidgetTester tester, String name, Size logical, Widget child, {double pixelRatio = 1}) async {
  final key = GlobalKey();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = logical;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.fromMode(HoloThemeId.light),
    // Material: no debug underline on bare Text.
    home: RepaintBoundary(
      key: key,
      child: Material(type: MaterialType.transparency, child: SizedBox.fromSize(size: logical, child: child)),
    ),
  ));
  await tester.pump();
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File('$shotsDir/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  });
}

/// The launcher/Play background: Light `gradientAccent`, bottom-left → top-right
/// (`x1=0 y1=1 → x2=1 y2=0`, stops 0 / .5 / 1).
class _AccentFill extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(Offset(0, size.height), Offset(size.width, 0), _p.gradientAccent, const [0, .5, 1]),
    );
  }

  @override
  bool shouldRepaint(_AccentFill old) => false;
}

/// The mark centred in a square of side [box] (design: 1024 canvas → translate 212, scale 25 = a 600 box;
/// adaptive 432 canvas → translate 96, scale 10 = a 240 box).
Widget _mark(double box) => Center(
      child: CustomPaint(size: Size.square(box), painter: HoloLogoPainter(color: _p.onGradient)),
    );

void main() {
  testWidgets('store icon + adaptive layers', skip: !screensEnabled, (tester) async {
    await loadAppFonts();
    // Play listing icon master: full-bleed square, no rounding, no shadow.
    await _render(
      tester,
      'icon-1024',
      const Size.square(1024),
      CustomPaint(painter: _AccentFill(), child: _mark(600)),
    );
    // Adaptive icon (108 dp canvas; 1024 master + 432 = xxxhdpi), same layout as the app's mipmaps.
    await _render(tester, 'adaptive-background-1024', const Size.square(1024), CustomPaint(painter: _AccentFill()));
    await _render(tester, 'adaptive-foreground-1024', const Size.square(1024), _mark(240 * 1024 / 432));
    await _render(tester, 'adaptive-background-432', const Size.square(432), CustomPaint(painter: _AccentFill()));
    await _render(tester, 'adaptive-foreground-432', const Size.square(432), _mark(240));
  });

  testWidgets('store feature graphic', skip: !screensEnabled, (tester) async {
    await loadAppFonts();
    // Rendered at 2× and downscaled to 1024×500 afterwards.
    await _render(tester, 'feature-graphic-2x', const Size(1024, 500), const _FeatureGraphic(), pixelRatio: 2);
  });
}

class _FeatureGraphic extends StatelessWidget {
  const _FeatureGraphic();

  @override
  Widget build(BuildContext context) {
    const white = Color(0xFFFFFFFF);
    final tagStyle = TextStyle(
      fontFamily: HoloFonts.display,
      fontSize: 50,
      fontWeight: FontWeight.w800,
      fontVariations: const [FontVariation.weight(800)],
      height: 1.0,
      letterSpacing: -.035 * 50,
      color: white,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        CustomPaint(painter: _AccentFill()),
        const CustomPaint(painter: _GlowAndBars()),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomPaint(size: const Size.square(76), painter: HoloLogoPainter(color: white)),
                  const SizedBox(width: 10),
                  Text(
                    'holo',
                    style: TextStyle(
                      fontFamily: HoloFonts.display,
                      fontSize: 76,
                      fontWeight: FontWeight.w700,
                      height: 1,
                      letterSpacing: -.02 * 76,
                      color: white,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 34),
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: 'Your conversations, ', style: tagStyle.copyWith(color: white.withValues(alpha: .78))),
                  TextSpan(text: 'remembered.', style: tagStyle),
                ]),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Soft AI-gradient glows plus a faint row of Voice bars along the bottom
/// (decoration only; it fades out before the edges).
class _GlowAndBars extends CustomPainter {
  const _GlowAndBars();

  @override
  void paint(Canvas canvas, Size size) {
    void glow(Offset c, double r, Color color, double a) => canvas.drawCircle(
          c,
          r,
          Paint()..shader = ui.Gradient.radial(c, r, [color.withValues(alpha: a), color.withValues(alpha: 0)]),
        );
    final ai = _p.gradientAi;
    glow(Offset(size.width * .12, size.height * .1), 360, ai[1], .55);
    glow(Offset(size.width * .9, size.height * .95), 420, ai[2], .6);
    glow(Offset(size.width * .55, size.height * .45), 300, const Color(0xFFFFFFFF), .08);

    // Bars: 3-unit stroke on a 24 grid like the mark, heights from two slow sines.
    const pitch = 22.0;
    final n = (size.width / pitch).floor();
    final x0 = (size.width - (n - 1) * pitch) / 2;
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 8;
    for (var i = 0; i < n; i++) {
      final x = x0 + i * pitch;
      final t = i / (n - 1);
      final h = 18 + 46 * (0.5 + 0.3 * math.sin(i * .55) + 0.2 * math.sin(i * 1.7 + 1)).clamp(0.0, 1.0);
      // Fade toward both sides so nothing sits hard on the edge.
      final edge = math.sin(math.pi * t);
      paint.color = Color.fromRGBO(255, 255, 255, .13 * edge);
      final cy = size.height - 52;
      canvas.drawLine(Offset(x, cy - h / 2), Offset(x, cy + h / 2), paint);
    }
  }

  @override
  bool shouldRepaint(_GlowAndBars old) => false;
}
