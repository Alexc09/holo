import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_theme_ext.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/home/widgets/record_dock.dart';

void main() {
  Widget host({
    HoloThemeId theme = HoloThemeId.light,
    bool reduceMotion = false,
    bool tickers = true,
    bool hidden = false,
  }) =>
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: MaterialApp(
          theme: AppTheme.fromMode(theme),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: TickerMode(
                enabled: tickers,
                child: RecordDock(onRecord: (_) {}, hidden: hidden, selection: null),
              ),
            ),
          ),
        ),
      );

  RecordPillFlowPainter painterOf(WidgetTester t) =>
      t.widget<CustomPaint>(find.byKey(RecordDock.flowKey)).painter! as RecordPillFlowPainter;
  AnimationController flowOf(WidgetTester t) => painterOf(t).phase as AnimationController;

  testWidgets('flows in one seamless 8 s loop by default', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump(const Duration(seconds: 2));
    final flow = flowOf(tester);
    expect(flow.isAnimating, isTrue);
    expect(painterOf(tester).enabled, isTrue);
    expect(flow.value, closeTo(.25, .01));
    await tester.pump(const Duration(seconds: 8));
    expect(flow.value, closeTo(.25, .01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduce motion stops it on the static design gradient, and it resumes after', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump(const Duration(seconds: 1));
    expect(flowOf(tester).isAnimating, isTrue);

    await tester.pumpWidget(host(reduceMotion: true));
    await tester.pump(const Duration(seconds: 1));
    final flow = flowOf(tester);
    expect(flow.isAnimating, isFalse);
    expect(flow.value, 0);
    expect(painterOf(tester).enabled, isFalse);
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pumpWidget(host());
    await tester.pump(const Duration(milliseconds: 100));
    expect(flowOf(tester).isAnimating, isTrue);
  });

  testWidgets('reduce motion from the first frame never starts the controller', (tester) async {
    await tester.pumpWidget(host(reduceMotion: true));
    await tester.pump(const Duration(seconds: 1));
    expect(flowOf(tester).isAnimating, isFalse);
    expect(flowOf(tester).value, 0);
  });

  testWidgets('a muted ticker (route covered, offstage tab) stops it and unmuting resumes in place',
      (tester) async {
    await tester.pumpWidget(host());
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(host(tickers: false));
    final flow = flowOf(tester);
    expect(flow.isAnimating, isFalse);
    final held = flow.value;
    await tester.pump(const Duration(seconds: 3));
    expect(flow.value, held);

    await tester.pumpWidget(host());
    await tester.pump(const Duration(seconds: 1));
    expect(flow.isAnimating, isTrue);
    expect(flow.value, closeTo(held + 1 / 8, .01));
  });

  testWidgets('the recorder sheet (pill hidden) stops it', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(host(hidden: true));
    expect(flowOf(tester).isAnimating, isFalse);
    await tester.pumpWidget(host());
    await tester.pump(const Duration(milliseconds: 100));
    expect(flowOf(tester).isAnimating, isTrue);
  });

  testWidgets('backgrounding the app stops it, coming back resumes', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump(const Duration(seconds: 1));
    final binding = tester.binding;
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      binding.handleAppLifecycleStateChanged(s);
    }
    expect(flowOf(tester).isAnimating, isFalse);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(flowOf(tester).isAnimating, isTrue);
  });

  testWidgets('the pill keeps its size and paints in every theme', (tester) async {
    await tester.pumpWidget(host(reduceMotion: true));
    final still = tester.getSize(find.bySemanticsLabel('Record'));
    expect(still.height, 56);
    for (final theme in HoloThemeId.values) {
      await tester.pumpWidget(host(theme: theme));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 700));
      }
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.bySemanticsLabel('Record')), still);
    }
  });

  // Q2 #11: the end colours used to meet mid-pill and go grey (Opal: blue +
  // peach → #B8BDCE-ish). The flow must never be much greyer than the
  // design's own static gradient.
  testWidgets('no grey phase: the flow stays about as colourful as the static design', (tester) async {
    const size = Size(150, 56);
    Future<double> leastChroma(CustomPainter p) async {
      final rec = ui.PictureRecorder();
      p.paint(Canvas(rec), size);
      final img = await rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
      final data = (await img.toByteData())!;
      var lo = 255;
      for (var y = 8; y < size.height - 8; y += 8) {
        for (var x = 30; x < size.width - 30; x += 4) {
          final i = (y * size.width.toInt() + x) * 4;
          final r = data.getUint8(i), g = data.getUint8(i + 1), b = data.getUint8(i + 2);
          lo = math.min(lo, math.max(r, math.max(g, b)) - math.min(r, math.min(g, b)));
        }
      }
      img.dispose();
      return lo.toDouble();
    }

    await tester.runAsync(() async {
      for (final theme in HoloThemeId.values) {
        final colors = theme.palette.gradientAccent;
        final still = await leastChroma(_StaticGradient(colors));
        var worst = 255.0;
        for (var k = 0; k < 32; k++) {
          final flow = RecordPillFlowPainter(
            phase: AlwaysStoppedAnimation(k / 32),
            colors: colors,
            radius: BorderRadius.circular(999),
            enabled: true,
          );
          worst = math.min(worst, await leastChroma(flow));
        }
        expect(worst, greaterThanOrEqualTo(math.min(still - 8, still * .85)), reason: '${theme.name}: static $still');
      }
    });
  });
}

class _StaticGradient extends CustomPainter {
  _StaticGradient(this.colors);
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..shader = HoloTheme.cssLinearGradient(colors, 135, const [0, .55, 1]).createShader(rect));
  }

  @override
  bool shouldRepaint(_StaticGradient old) => false;
}
