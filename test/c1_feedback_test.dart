import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/hairline_progress.dart';
import 'package:vesper/core/widgets/holo_screen_background.dart';
import 'package:vesper/core/widgets/rolling_ticker.dart';
import 'package:vesper/core/widgets/scroll_blur_header.dart';
import 'package:vesper/core/widgets/skeleton.dart';

Widget _wrap(Widget child, {bool disableAnimations = false, bool reduceTransparency = false}) => MaterialApp(
      theme: _theme(reduceTransparency),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: disableAnimations),
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    );

final _themes = <bool, ThemeData>{};
// One instance per variant: a fresh ThemeData on every pump would start
// MaterialApp's theme lerp and keep animations running.
ThemeData _theme(bool reduceTransparency) =>
    _themes[reduceTransparency] ??= AppTheme.fromMode(HoloThemeId.pastel, reduceTransparency: reduceTransparency);

void main() {
  group('RollingTicker', () {
    testWidgets('first build is instant; only a real change rolls', (tester) async {
      await tester.pumpWidget(_wrap(const RollingTicker('0:09')));
      expect(tester.hasRunningAnimations, isFalse, reason: 'never counts up on open');
      expect(find.bySemanticsLabel('0:09'), findsOneWidget);

      await tester.pumpWidget(_wrap(const RollingTicker('0:10')));
      await tester.pump();
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.hasRunningAnimations, isFalse, reason: 'roll ≤ 300 ms + stagger');
      expect(find.bySemanticsLabel('0:10'), findsOneWidget);

      await tester.pumpWidget(_wrap(const RollingTicker('0:10')));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse, reason: 'same value: nothing moves');
    });

    testWidgets('reduced motion swaps digits instantly', (tester) async {
      await tester.pumpWidget(_wrap(const RollingTicker(r'$0.12'), disableAnimations: true));
      await tester.pumpWidget(_wrap(const RollingTicker(r'$0.13'), disableAnimations: true));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('lines up on the text baseline and keeps tabular width', (tester) async {
      await tester.pumpWidget(_wrap(const Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [Text('Cost '), RollingTicker('1111'), RollingTicker('8888')],
      )));
      final a = tester.getSize(find.byType(RollingTicker).first);
      final b = tester.getSize(find.byType(RollingTicker).last);
      expect(a.width, closeTo(b.width, 0.01));
    });
  });

  group('HairlineProgress', () {
    testWidgets('shows the first value as is, springs on change', (tester) async {
      await tester.pumpWidget(_wrap(const SizedBox(width: 200, child: HairlineProgress(value: 0.3))));
      expect(tester.hasRunningAnimations, isFalse, reason: 'no grow-from-0 on open');
      await tester.pumpWidget(_wrap(const SizedBox(width: 200, child: HairlineProgress(value: 0.6))));
      await tester.pump();
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle();
    });

    testWidgets('indeterminate sweeps; reduced motion holds still', (tester) async {
      await tester.pumpWidget(_wrap(const SizedBox(width: 200, child: HairlineProgress())));
      await tester.pump();
      expect(tester.hasRunningAnimations, isTrue);

      await tester.pumpWidget(_wrap(const SizedBox(width: 200, child: HairlineProgress()), disableAnimations: true));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('disposing never-determinate bars is clean (H5)', (tester) async {
      for (final reduce in [false, true]) {
        await tester.pumpWidget(_wrap(const SizedBox(width: 200, child: HairlineProgress()), disableAnimations: reduce));
        await tester.pump();
        await tester.pumpWidget(_wrap(const SizedBox(width: 200), disableAnimations: reduce));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(tester.hasRunningAnimations, isFalse);
      }
    });

    testWidgets('reports a percentage to TalkBack', (tester) async {
      await tester.pumpWidget(_wrap(const SizedBox(
        width: 200,
        child: HairlineProgress(value: 0.31, semanticsLabel: 'Transcribing'),
      )));
      expect(tester.getSemantics(find.byType(HairlineProgress)), matchesSemantics(label: 'Transcribing', value: '31%'));
    });

    testWidgets('a short fill still shows the whole accent gradient (`.r-prog i` scaleX)', (tester) async {
      // Pastel gradient 8ED0F5 → F9C6D8 → BDEBD9. A 25 % fill must end on the
      // last stop, not on the first third of a track-wide gradient.
      await tester.pumpWidget(_wrap(const SizedBox(width: 200, child: HairlineProgress(value: 0.25, height: 6))));
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.descendant(of: find.byType(HairlineProgress), matching: find.byType(RepaintBoundary)).first,
      );
      final bytes = await tester.runAsync(() async {
        final img = await boundary.toImage();
        return (await img.toByteData())!;
      });
      int green(int x) => bytes!.getUint8((3 * 200 + x) * 4 + 1);
      expect(green(2), lessThan(215)); // starts on 8ED0F5 (G 208)
      expect(green(46), greaterThan(222)); // ends near BDEBD9 (G 235); old track-wide gradient gave ~204
    });
  });

  group('ScrollBlurHeader', () {
    Widget page(ScrollController c, {bool reduceTransparency = false}) => MaterialApp(
          theme: _theme(reduceTransparency),
          home: Scaffold(
            body: Stack(children: [
              ListView(controller: c, children: [for (var i = 0; i < 60; i++) SizedBox(height: 48, child: Text('Row $i'))]),
              ScrollBlurHeader(controller: c, child: const Center(child: Text('holo'))),
            ]),
          ),
        );

    testWidgets('clear at scroll 0, veil fades in with the offset, never a BackdropFilter', (tester) async {
      final c = ScrollController();
      await tester.pumpWidget(page(c));
      await tester.pump();
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ScrollBlurVeil), findsNothing);

      c.jumpTo(24);
      await tester.pump();
      expect(find.byType(ScrollBlurVeil), findsOneWidget);
      // The blur is a shader backdrop filter (Impeller only); the test
      // renderer has no Impeller, so this is the tint-only fallback, never
      // the old stepped blur bands.
      expect(ui.ImageFilter.isShaderFilterSupported, isFalse);
      expect(find.byType(BackdropFilter), findsNothing);
      final opacity = tester.widget<Opacity>(
        find.descendant(of: find.byType(ScrollBlurVeil), matching: find.byType(Opacity)).first,
      );
      expect(opacity.opacity, closeTo(0.5, 0.001), reason: 'driven by offset: 24 / 48');

      c.jumpTo(400);
      await tester.pump();
      expect(
        find.descendant(of: find.byType(ScrollBlurVeil), matching: find.byType(Opacity)),
        findsNothing,
        reason: 'fully in at ≥ 48 px',
      );
      expect(find.byType(BackdropFilter), findsNothing);
      // Tint: solid down to 52 px above the veil's bottom edge, then clear.
      final veilBox = tester.getRect(find.byType(ScrollBlurVeil));
      final mask = tester.widget<ShaderMask>(
        find.descendant(of: find.byType(ScrollBlurVeil), matching: find.byType(ShaderMask)),
      );
      expect(mask.blendMode, BlendMode.dstIn);
      expect(mask.shaderCallback(Offset.zero & veilBox.size), isA<Shader>());
      expect(veilBox.height, greaterThan(ScrollBlurVeil.fadeLength));
      c.jumpTo(0);
      await tester.pump();
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('opaque veil (recording page): solid ground with a hard edge, hairline, never a fade', (tester) async {
      Widget veil(double p) => MaterialApp(
            theme: _theme(false),
            home: Stack(children: [
              const Positioned(top: 0, left: 0, right: 0, height: 200, child: Text('row under the bar')),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 120,
                child: ScrollBlurVeil(progress: p, opaque: true),
              ),
            ]),
          );
      await tester.pumpWidget(veil(0));
      // Scoped to the veil: the route transition paints its own page ground.
      expect(
        find.descendant(of: find.byType(ScrollBlurVeil), matching: find.byType(HoloScreenBackground)),
        findsNothing,
        reason: 'nothing at scroll 0',
      );

      await tester.pumpWidget(veil(0.25));
      final ground = find.descendant(of: find.byType(ScrollBlurVeil), matching: find.byType(HoloScreenBackground));
      expect(ground, findsOneWidget);
      // Fully opaque from the first pixel of scroll: no Opacity or fade mask over the ground.
      expect(find.ancestor(of: ground, matching: find.byType(Opacity)), findsNothing);
      expect(find.descendant(of: find.byType(ScrollBlurVeil), matching: find.byType(ShaderMask)), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      // Hard bottom edge: the ground ends at the veil's box (120), nothing below.
      final veilBox = tester.getRect(find.byType(ScrollBlurVeil));
      expect(veilBox.bottom, 120);
      // 1 px hairline right under the bar, fading in with progress.
      final line = tester.widget<Opacity>(
        find.descendant(of: find.byType(ScrollBlurVeil), matching: find.byType(Opacity)),
      );
      expect(line.opacity, 0.25);
      final lineRect = tester.getRect(find.descendant(of: find.byType(Opacity), matching: find.byType(ColoredBox)).last);
      expect(lineRect.top, 120);
      expect(lineRect.height, 1);
    });

    testWidgets('reduce transparency: tint only, never a blur', (tester) async {
      final c = ScrollController();
      await tester.pumpWidget(page(c, reduceTransparency: true));
      c.jumpTo(200);
      await tester.pump();
      expect(find.byType(ScrollBlurVeil), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('hairline style (Settings): opaque ground once scrolled, 1 px line past 4 px, no blur', (tester) async {
      final c = ScrollController();
      await tester.pumpWidget(MaterialApp(
        theme: _theme(false),
        home: Scaffold(
          body: Stack(children: [
            ListView(controller: c, children: [for (var i = 0; i < 60; i++) SizedBox(height: 48, child: Text('Row $i'))]),
            ScrollBlurHeader(controller: c, style: ScrollHeaderStyle.hairline, child: const Center(child: Text('Settings'))),
          ]),
        ),
      ));
      final ground = find.descendant(of: find.byType(ScrollBlurHeader), matching: find.byType(HoloScreenBackground));
      double line() => tester
          .widget<AnimatedOpacity>(find.descendant(of: find.byType(ScrollBlurHeader), matching: find.byType(AnimatedOpacity)))
          .opacity;
      await tester.pump();
      expect(ground, findsNothing);
      expect(line(), 0);

      c.jumpTo(2);
      await tester.pump();
      expect(ground, findsOneWidget, reason: 'content under the bar is hidden at once');
      expect(line(), 0);

      c.jumpTo(120);
      await tester.pumpAndSettle();
      expect(line(), 1);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ScrollBlurVeil), findsNothing);
      final bar = tester.getRect(find.byType(ScrollBlurHeader));
      final hairline = tester.getRect(find.descendant(of: find.byType(ScrollBlurHeader), matching: find.byType(ColoredBox)).last);
      expect(hairline.height, 1);
      expect(hairline.top, bar.bottom, reason: 'box-shadow 0 1px 0: just below the bar');

      c.jumpTo(0);
      await tester.pumpAndSettle();
      expect(ground, findsNothing);
      expect(line(), 0);
    });

    test('progress is a pure function of offset', () {
      expect(ScrollBlurHeader.progressFor(-10), 0);
      expect(ScrollBlurHeader.progressFor(12), 0.25);
      expect(ScrollBlurHeader.progressFor(1000), 1);
    });
  });

  testWidgets('skeletons are static and read as one "Loading"', (tester) async {
    await tester.pumpWidget(_wrap(const SizedBox(
      width: 300,
      child: SkeletonGroup(fadeOut: true, children: [
        SkeletonLine.heading(),
        SkeletonLine(widthFactor: 0.9),
        SkeletonLine(width: 120),
        Row(children: [SkeletonCircle(), SizedBox(width: 12), Expanded(child: SkeletonBox(height: 38))]),
      ]),
    )));
    expect(tester.hasRunningAnimations, isFalse);
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
  });
}
