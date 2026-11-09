import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/holo_motion.dart';
import 'package:vesper/core/widgets/dust_dissolve.dart';

void main() {
  group('timing math', () {
    test('front moves linearly over the first 65 %, then rests past the edge', () {
      expect(dustFrontPosition(0), closeTo(-0.10, 1e-12));
      expect(dustFrontPosition(DustDissolve.frontEnd / 2), closeTo(0.5, 1e-12));
      expect(dustFrontPosition(DustDissolve.frontEnd), closeTo(1.10, 1e-12));
      expect(dustFrontPosition(1), closeTo(1.10, 1e-12));
      // linear: equal steps
      final a = dustFrontPosition(0.1) - dustFrontPosition(0.0);
      final b = dustFrontPosition(0.5) - dustFrontPosition(0.4);
      expect(a, closeTo(b, 1e-12));
    });

    test('grain count is ~1 per 95 px², 120 … 1,500', () {
      expect(dustGrainCount(const Size(10, 10)), 120);
      expect(dustGrainCount(const Size(361, 72)), (361 * 72 / 95).round());
      expect(dustGrainCount(const Size(412, 900)), DustDissolve.maxGrains);
    });

    test('every grain starts during the front, lives ≤ 35 %, and is gone by the end', () {
      for (final size in [const Size(361, 72), const Size(412, 800)]) {
        final f = DustField(size, totalMs: 460, random: math.Random(1));
        for (var i = 0; i < f.count; i++) {
          final o = i * DustField.stride;
          final start = f.data[o + 2], life = f.data[o + 3];
          expect(start, inInclusiveRange(0, DustDissolve.frontEnd));
          expect(life, lessThanOrEqualTo(0.35 + 1e-6));
          expect(start + life, lessThanOrEqualTo(1 + 1e-6));
          expect(f.data[o + 5], inInclusiveRange(-45, -35)); // drifts up
        }
        expect(f.aliveAt(1.001), 0);
        expect(f.aliveAt(0.4), greaterThan(0));
      }
    });

    test('left grains go before right grains (left → right)', () {
      final f = DustField(const Size(400, 400), totalMs: 460, random: math.Random(2));
      double meanStart(bool left) {
        var s = 0.0, n = 0;
        for (var i = 0; i < f.count; i++) {
          final o = i * DustField.stride;
          if ((f.data[o] < 100) == left && (f.data[o] < 100 || f.data[o] > 300)) {
            s += f.data[o + 2];
            n++;
          }
        }
        return s / n;
      }

      expect(meanStart(true), lessThan(meanStart(false)));
    });

    test('the duration never exceeds the 500 ms cap', () {
      expect(HoloMotion.dustMax, const Duration(milliseconds: 500));
      expect(DustDissolve.detailDuration, lessThanOrEqualTo(HoloMotion.dustMax));
    });
  });

  Widget host(DustDissolveController c, {bool reduceMotion = false, Duration? duration, VoidCallback? onTap}) =>
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: Scaffold(
            body: Center(
              child: DustDissolve(
                controller: c,
                duration: duration ?? HoloMotion.dustMax,
                child: GestureDetector(
                  onTap: onTap,
                  child: Container(width: 300, height: 80, color: Colors.blue, child: const Text('Row')),
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets('reduced motion: 200 ms fade, then both callbacks and done', (tester) async {
    final c = DustDissolveController();
    await tester.pumpWidget(host(c, reduceMotion: true));
    final events = <String>[];
    var done = false;
    c.dissolve(onGap: () => events.add('gap'), onFrontPassed: () => events.add('front')).then((_) => done = true);
    await tester.pump();
    expect(c.isDissolving, isTrue);
    expect(find.byType(CustomPaint).evaluate().where((e) => (e.widget as CustomPaint).painter is DustPainter), isEmpty,
        reason: 'no particles under reduced motion');
    await tester.pump(const Duration(milliseconds: 100));
    final fade = tester.widget<FadeTransition>(
        find.descendant(of: find.byType(DustDissolve), matching: find.byType(FadeTransition)).first);
    expect(fade.opacity.value, inExclusiveRange(0, 1));
    expect(events, isEmpty);
    await tester.pump(const Duration(milliseconds: 110));
    await tester.pump();
    expect(events, ['gap', 'front']);
    expect(done, isTrue);
    expect(c.isDone, isTrue);
  });

  testWidgets('dust: snapshot + painter, gap before front, done within the duration', (tester) async {
    final c = DustDissolveController();
    var taps = 0;
    await tester.pumpWidget(host(c, duration: DustDissolve.detailDuration, onTap: () => taps++));
    final times = <String, Duration>{};
    var elapsed = Duration.zero;
    var done = false;
    c.dissolve(onGap: () => times['gap'] = elapsed, onFrontPassed: () => times['front'] = elapsed).then((_) => done = true);

    await tester.pump(); // frame → post-frame snapshot
    await tester.pump(); // painter mounted, controller started
    expect(
      find.byWidgetPredicate((w) => w is CustomPaint && w.painter is DustPainter),
      findsOneWidget,
    );
    // Hidden from touch and semantics while it dissolves.
    await tester.tap(find.byType(DustDissolve), warnIfMissed: false);
    expect(taps, 0);

    const step = Duration(milliseconds: 10);
    while (!done && elapsed < const Duration(milliseconds: 700)) {
      await tester.pump(step);
      elapsed += step;
    }
    expect(done, isTrue);
    expect(elapsed, lessThanOrEqualTo(const Duration(milliseconds: 480)));
    expect(times['gap']!, lessThan(times['front']!));
    expect(times['front']!.inMilliseconds, closeTo(460 * DustDissolve.frontEnd, 20));
    expect(
      find.byWidgetPredicate((w) => w is CustomPaint && w.painter is DustPainter),
      findsNothing,
      reason: 'painter and snapshot gone when done',
    );
    // The content stays hidden but keeps its size (the caller closes the gap).
    expect(tester.getSize(find.byType(DustDissolve)), const Size(300, 80));
  });

  testWidgets('dissolve twice returns the same run; disposing mid-run completes it', (tester) async {
    final c = DustDissolveController();
    await tester.pumpWidget(host(c));
    var gaps = 0;
    var done = false;
    c.dissolve(onGap: () => gaps++).then((_) => done = true);
    c.dissolve(onGap: () => gaps++);
    await tester.pump(); // snapshot
    await tester.pump(); // controller's first tick
    await tester.pump(const Duration(milliseconds: 250));
    expect(gaps, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(done, isTrue);
    expect(c.isAttached, isFalse);
  });
}
