import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/widgets/orb_ring_painter.dart';

void main() {
  group('smoothing math', () {
    test('time-based: two 8 ms steps equal one 16 ms step (60 vs 120 Hz)', () {
      const tau = 0.05;
      final once = RecorderLevel.smooth(0, 1, 0.016, tau);
      final twice = RecorderLevel.smooth(RecorderLevel.smooth(0, 1, 0.008, tau), 1, 0.008, tau);
      expect(twice, closeTo(once, 1e-12));
    });

    test('one time constant covers 1 − 1/e of the way', () {
      expect(RecorderLevel.smooth(0, 1, 0.05, 0.05), closeTo(1 - math.exp(-1), 1e-12));
    });

    test('zero dt changes nothing; zero tau jumps', () {
      expect(RecorderLevel.smooth(0.3, 1, 0, 0.05), 0.3);
      expect(RecorderLevel.smooth(0.3, 1, 0.01, 0), 1);
    });

    test('asymmetric meter: attack (50 ms) is faster than release (150 ms)', () {
      final up = RecorderLevel.smoothLevel(0, 1, 0.05);
      final down = 1 - RecorderLevel.smoothLevel(1, 0, 0.05);
      expect(up, closeTo(1 - math.exp(-1), 1e-9));
      expect(down, closeTo(1 - math.exp(-1 / 3), 1e-9));
      expect(up, greaterThan(down));
    });

    test('bar height stays within rest..1 for any input', () {
      for (final l in [-1.0, 0.0, 0.5, 1.0, 3.0]) {
        for (final j in [-1.0, 0.0, 1.0]) {
          final h = RecorderLevel.barHeight(l, 1, j);
          expect(h, inInclusiveRange(RecorderLevel.rest, 1.0));
        }
      }
      expect(RecorderLevel.barHeight(0, 0.8, 1), RecorderLevel.rest);
    });
  });

  group('orb + Pause ring echoes', () {
    test('read the same level; reduced motion and pause hold them still', () {
      expect(RecorderLevel.orbScale(0), closeTo(0.92, 1e-12));
      expect(RecorderLevel.orbScale(1), closeTo(1.02, 1e-12));
      expect(RecorderLevel.orbScale(0.5, paused: true), 0.9);
      expect(RecorderLevel.orbScale(0.5, reduceMotion: true), 0.92);
      expect(RecorderLevel.orbScale(1, paused: true, reduceMotion: true), 0.92);
      expect(RecorderLevel.pauseRingScale(1), closeTo(1.16, 1e-12));
      expect(RecorderLevel.pauseRingScale(1, paused: true), 1);
      expect(RecorderLevel.pauseRingScale(1, reduceMotion: true), 1);
    });
  });

  group('RecorderLevel buffers', () {
    late RecorderLevel level;
    setUp(() => level = RecorderLevel(vsync: const TestVSync()));
    tearDown(() => level.dispose());

    test('bar buffer is fixed-length and reused (no removeAt / growth)', () {
      final buf = level.bars;
      expect(buf.length, 56);
      for (var i = 0; i < 500; i++) {
        level.addSample((i % 10) / 10);
        level.step(1 / 120);
      }
      expect(identical(level.bars, buf), isTrue);
      expect(level.bars.length, 56);
      for (final b in level.bars) {
        expect(b, inInclusiveRange(RecorderLevel.rest, 1.0));
      }
    });

    test('a sample raises the smoothed value with the attack constant', () {
      level.addSample(1);
      level.step(0.05);
      expect(level.value, closeTo(1 - math.exp(-1), 1e-9));
    });

    test('out-of-range and NaN samples are clamped', () {
      level.addSample(5);
      for (var i = 0; i < 100; i++) {
        level.step(0.02);
      }
      expect(level.value, closeTo(1, 1e-6));
      level.addSample(double.nan);
      for (var i = 0; i < 100; i++) {
        level.step(0.02);
      }
      expect(level.value, closeTo(0, 1e-6));
    });

    test('pause: bars settle to rest, ring dims, samples ignored', () {
      level.addSample(0.9);
      for (var i = 0; i < 20; i++) {
        level.step(0.02);
      }
      expect(level.bars.any((b) => b > RecorderLevel.rest + 0.1), isTrue);
      level.paused = true;
      for (var i = 0; i < 200; i++) {
        level.step(0.02);
      }
      level.addSample(1);
      level.step(0.05);
      expect(level.value, 0);
      expect(level.dim, 1);
      for (final b in level.bars) {
        expect(b, closeTo(RecorderLevel.rest, 1e-6));
      }
      level.paused = false;
      level.addSample(1);
      level.step(0.05);
      expect(level.value, greaterThan(0.5));
    });

    test('notifies listeners on every step', () {
      var n = 0;
      level.addListener(() => n++);
      level.addSample(0.5);
      level.step(0.01);
      level.step(0.01);
      expect(n, 2);
    });
  });

  group('OrbRingPainter', () {
    test('shouldRepaint only when an input changes', () {
      final level = RecorderLevel(vsync: const TestVSync());
      addTearDown(level.dispose);
      OrbRingPainter p({Color color = const Color(0xFF112233), double orb = 112}) =>
          OrbRingPainter(level: level, color: color, orbDiameter: orb);
      expect(p().shouldRepaint(p()), isFalse);
      expect(p().shouldRepaint(p(color: const Color(0xFF445566))), isTrue);
      expect(p().shouldRepaint(p(orb: 92)), isTrue);
      final other = RecorderLevel(vsync: const TestVSync());
      addTearDown(other.dispose);
      expect(p().shouldRepaint(OrbRingPainter(level: other, color: const Color(0xFF112233))), isTrue);
    });

    test('paints without error at rest and at full level', () {
      final level = RecorderLevel(vsync: const TestVSync());
      addTearDown(level.dispose);
      final painter = OrbRingPainter(level: level, color: const Color(0xFF000000));
      void paintOnce() {
        final rec = ui.PictureRecorder();
        painter.paint(Canvas(rec), const Size.square(184));
        rec.endRecording().dispose();
      }

      paintOnce();
      level.addSample(1);
      for (var i = 0; i < 30; i++) {
        level.step(0.02);
      }
      paintOnce();
    });

    test('extent = orb + 2 × (gap + bar)', () {
      expect(OrbRingPainter.extentFor(112, 10, 26), 184);
      expect(OrbRingPainter.extentFor(92, 8, 20), 148);
    });
  });

  testWidgets('ring stays live under reduced motion and its ticker stops when settled', (tester) async {
    late RecorderLevel level;
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: _Host(onLevel: (l) => level = l),
      ),
    ));
    expect(find.byType(OrbRing), findsOneWidget);
    var repaints = 0;
    level.addListener(() => repaints++);

    level.addSample(0.8);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 100));
    expect(level.value, greaterThan(0.5));
    expect(repaints, greaterThan(0));

    // Silence: settles and the ticker stops (no frames scheduled).
    level.addSample(0);
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(level.value, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}

class _Host extends StatefulWidget {
  const _Host({required this.onLevel});
  final ValueChanged<RecorderLevel> onLevel;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> with SingleTickerProviderStateMixin {
  late final RecorderLevel level = RecorderLevel(vsync: this);

  @override
  void initState() {
    super.initState();
    widget.onLevel(level);
  }

  @override
  void dispose() {
    level.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(child: OrbRing(level: level));
}
