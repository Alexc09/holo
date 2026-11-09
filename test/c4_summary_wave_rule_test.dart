import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/transcription/widgets/summary_wave_rule.dart';

void main() {
  setUpAll(() => VisibilityDetectorController.instance.updateInterval = Duration.zero);

  const ruleKey = ValueKey('rule');

  Widget host({
    HoloThemeId theme = HoloThemeId.light,
    bool reduceMotion = false,
    bool tickers = true,
    double width = 372,
  }) =>
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: MaterialApp(
          theme: AppTheme.fromMode(theme),
          home: Scaffold(
            body: TickerMode(
              enabled: tickers,
              child: Center(
                child: SizedBox(
                  width: width,
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Summary'),
                      SizedBox(height: 12),
                      SummaryWaveRule(key: ruleKey),
                      SizedBox(height: 12),
                      Text('Overview'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  SummaryWavePainter painterOf(WidgetTester t) =>
      t.widget<CustomPaint>(find.byKey(SummaryWaveRule.waveKey, skipOffstage: false)).painter! as SummaryWavePainter;
  AnimationController flowOf(WidgetTester t) => painterOf(t).phase as AnimationController;

  Future<ui.Image> render(CustomPainter p, Size size) async {
    final rec = ui.PictureRecorder();
    p.paint(Canvas(rec), size);
    return rec.endRecording().toImage(size.width.ceil(), size.height.ceil());
  }

  testWidgets('drifts in one seamless 8 s loop and the paint changes between frames', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump(const Duration(seconds: 2));
    final flow = flowOf(tester);
    expect(flow.isAnimating, isTrue);
    expect(flow.value, closeTo(.25, .01));
    await tester.pump(const Duration(seconds: 8));
    expect(flow.value, closeTo(.25, .01));

    // Two moments of the loop paint different pixels.
    const size = Size(200, SummaryWaveRule.height);
    final colors = HoloThemeId.light.palette.gradientAi;
    await tester.runAsync(() async {
      final a = await render(SummaryWavePainter(phase: const AlwaysStoppedAnimation(0), colors: colors), size);
      final b = await render(SummaryWavePainter(phase: const AlwaysStoppedAnimation(.3), colors: colors), size);
      final pa = (await a.toByteData())!.buffer.asUint8List();
      final pb = (await b.toByteData())!.buffer.asUint8List();
      var differ = 0;
      for (var i = 0; i < pa.length; i++) {
        if (pa[i] != pb[i]) differ++;
      }
      expect(differ, greaterThan(100));
      a.dispose();
      b.dispose();
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('the rule stays straight: coloured pixels sit in the 3 dp band at every phase', (tester) async {
    const size = Size(200, 9); // taller canvas than the rule: the line is centred, nothing paints outside 3 dp
    const top = 3, bottom = 6;
    await tester.runAsync(() async {
      for (final phase in [0.0, .15, .3, .45, .6, .75, .9]) {
        final img = await render(
            SummaryWavePainter(phase: AlwaysStoppedAnimation(phase), colors: HoloThemeId.light.palette.gradientAi),
            size);
        final data = (await img.toByteData())!;
        final w = size.width.toInt();
        for (var y = 0; y < size.height.toInt(); y++) {
          for (var x = 0; x < w; x++) {
            final alpha = data.getUint8((y * w + x) * 4 + 3);
            if (y < top || y >= bottom) {
              expect(alpha, 0, reason: 'phase=$phase x=$x y=$y outside band');
            } else if (x > 2 && x < w - 3) {
              expect(alpha, 255, reason: 'phase=$phase x=$x y=$y gap in line');
            }
          }
        }
        img.dispose();
      }
    });
  });

  testWidgets('reduce motion: the flat static rule, no ticker', (tester) async {
    await tester.pumpWidget(host(reduceMotion: true));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(SummaryWaveRule.waveKey), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    final box = tester.widget<Container>(find.descendant(of: find.byKey(ruleKey), matching: find.byType(Container)));
    final deco = box.decoration! as BoxDecoration;
    expect(deco.gradient, isA<LinearGradient>());
    expect((deco.gradient! as LinearGradient).colors, HoloThemeId.light.palette.gradientAi);
    expect(deco.borderRadius, BorderRadius.circular(2));
    expect(tester.getSize(find.byKey(ruleKey)).height, SummaryWaveRule.height);

    // Turning it off again starts the wave; back on, it is static once more.
    await tester.pumpWidget(host());
    await tester.pump(const Duration(milliseconds: 100));
    expect(flowOf(tester).isAnimating, isTrue);
    await tester.pumpWidget(host(reduceMotion: true));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(SummaryWaveRule.waveKey), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('a muted ticker stops it and unmuting resumes in place', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(host(tickers: false));
    final flow = flowOf(tester);
    expect(flow.isAnimating, isFalse);
    final held = flow.value;
    await tester.pump(const Duration(seconds: 3));
    expect(flow.value, held);
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pumpWidget(host());
    await tester.pump(const Duration(seconds: 1));
    expect(flow.isAnimating, isTrue);
    expect(flow.value, closeTo(held + 1 / 8, .01));
  });

  testWidgets('backgrounding the app stops it, coming back resumes', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump(const Duration(seconds: 1));
    final binding = tester.binding;
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    expect(flowOf(tester).isAnimating, isFalse);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(flowOf(tester).isAnimating, isTrue);
  });

  testWidgets('off screen stops it', (tester) async {
    final scroll = ScrollController();
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.light),
      home: Scaffold(
        body: ListView(
          controller: scroll,
          children: const [SummaryWaveRule(), SizedBox(height: 3000)],
        ),
      ),
    ));
    await tester.pump();
    expect(flowOf(tester).isAnimating, isTrue);
    // Scrolled just past the top: still built (cache extent), but unseen.
    scroll.jumpTo(100);
    await tester.pump();
    await tester.pump();
    expect(flowOf(tester).isAnimating, isFalse);
    scroll.jumpTo(0);
    await tester.pump();
    await tester.pump();
    expect(flowOf(tester).isAnimating, isTrue);
  });

  testWidgets('keeps the 3 dp box with no overflow, in every theme and at narrow widths', (tester) async {
    for (final theme in HoloThemeId.values) {
      for (final width in [372.0, 120.0, 4.0]) {
        for (final rm in [false, true]) {
          await tester.pumpWidget(host(theme: theme, width: width, reduceMotion: rm));
          for (var i = 0; i < 3; i++) {
            await tester.pump(const Duration(milliseconds: 700));
          }
          expect(tester.takeException(), isNull, reason: '${theme.name} $width rm=$rm');
          expect(tester.getSize(find.byKey(ruleKey)), Size(width, SummaryWaveRule.height));
          if (!rm) expect(painterOf(tester).colors, theme.palette.gradientAi);
        }
      }
    }
  });
}
