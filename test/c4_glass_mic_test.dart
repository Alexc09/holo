import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/glass_mic.dart';
import 'package:visibility_detector/visibility_detector.dart';

void main() {
  setUpAll(() => VisibilityDetectorController.instance.updateInterval = Duration.zero);

  group('motion math', () {
    test('rest pose is the README three-quarter view', () {
      expect(GlassMic.restTurn, closeTo(-12.53, 0.01));
      expect(GlassMic.restTilt, -6);
    });

    test('idle turn stays within ±16°, total turn clamped to ±40°', () {
      for (var p = 0.0; p < 2 * math.pi; p += 0.05) {
        expect(GlassMic.idleTurn(p).abs(), lessThanOrEqualTo(16 + 1e-9));
      }
      expect(GlassMic.shownTurn(math.pi / 2, 100), 40);
      expect(GlassMic.shownTurn(-math.pi / 2, -100), -40);
    });

    test('bars breathe .8 → 1.06 over 2.8 s, alternating, staggered', () {
      expect(GlassMic.breatheScale(0, 0), closeTo(0.8, 1e-9));
      expect(GlassMic.breatheScale(2.8, 0), closeTo(1.06, 1e-9));
      expect(GlassMic.breatheScale(5.6, 0), closeTo(0.8, 1e-9));
      expect(GlassMic.breatheScale(0.35, 1), closeTo(0.8, 1e-9));
      for (var t = 0.0; t < 12; t += 0.07) {
        for (var b = 0; b < 3; b++) {
          expect(GlassMic.breatheScale(t, b), inInclusiveRange(0.8 - 1e-9, 1.06 + 1e-9));
        }
      }
    });

    test('rings ripple .56 → 1 with a fade in and out, the second half a period later', () {
      final start = GlassMic.ringAt(0, 0);
      expect(start.scale, closeTo(0.56, 1e-9));
      expect(start.opacity, closeTo(0, 1e-9));
      expect(GlassMic.ringAt(4.2 * 0.18, 0).opacity, closeTo(0.8, 1e-9));
      expect(GlassMic.ringAt(4.2 - 1e-6, 0).opacity, lessThan(0.01));
      expect(GlassMic.ringAt(2.1, 1).scale, closeTo(0.56, 1e-9));
      for (var t = 0.0; t < 9; t += 0.05) {
        final r = GlassMic.ringAt(t, t.floor() % 2);
        expect(r.scale, inInclusiveRange(0.56 - 1e-9, 1 + 1e-9));
        expect(r.opacity, inInclusiveRange(-1e-9, 0.8 + 1e-9));
      }
    });

    test('ease back has no overshoot and settles within ~1 s', () {
      var v = 30.0;
      for (var i = 0; i < 60; i++) {
        final next = GlassMic.easeBack(v, 0, 1 / 60);
        expect(next, lessThan(v));
        expect(next, greaterThanOrEqualTo(0));
        v = next;
      }
      expect(v, lessThan(30 * math.exp(-1 / 0.32) + 1e-6));
    });
  });

  Widget host(HoloThemeId theme, {double size = GlassMic.large, bool reduceMotion = false, VoidCallback? onFirst}) =>
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: MaterialApp(
          theme: AppTheme.fromMode(theme),
          home: Scaffold(body: Center(child: GlassMic(size: size, onFirstVisible: onFirst))),
        ),
      );

  double turnOf(WidgetTester t) =>
      math.asin(t.widget<Transform>(find.byKey(GlassMic.turnKey)).transform.storage[8].clamp(-1.0, 1.0)) * 180 / math.pi;
  double tiltOf(WidgetTester t) =>
      math.asin(t.widget<Transform>(find.byKey(GlassMic.tiltKey)).transform.storage[6].clamp(-1.0, 1.0)) * 180 / math.pi;

  for (final theme in [HoloThemeId.light, HoloThemeId.pastel, HoloThemeId.darkGlass, HoloThemeId.midnight]) {
    testWidgets('renders in ${theme.name} at every size', (tester) async {
      for (final m in [GlassMic.large, GlassMic.short, GlassMic.small]) {
        await tester.pumpWidget(host(theme, size: m));
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
        expect(tester.getSize(find.byType(GlassMic)), GlassMic.stageSize(m));
      }
    });
  }

  testWidgets('reduced motion: still three-quarter view, no ticker, no drag', (tester) async {
    await tester.pumpWidget(host(HoloThemeId.darkGlass, reduceMotion: true));
    await tester.pump(const Duration(seconds: 2));
    expect(turnOf(tester), closeTo(GlassMic.restTurn, 1e-3));
    expect(tiltOf(tester), closeTo(GlassMic.restTilt, 1e-3));
    expect(tester.binding.hasScheduledFrame, isFalse);

    final g = await tester.startGesture(tester.getCenter(find.byType(GlassMic)));
    await g.moveBy(const Offset(40, 0));
    await g.moveBy(const Offset(40, 20));
    await tester.pump();
    expect(turnOf(tester), closeTo(GlassMic.restTurn, 1e-3));
    await g.up();
  });

  testWidgets('idle: it turns gently and the loops keep frames coming', (tester) async {
    await tester.pumpWidget(host(HoloThemeId.pastel));
    final first = turnOf(tester);
    expect(first, closeTo(GlassMic.restTurn, 1e-3), reason: 'starts from the rest pose (no jump)');
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(turnOf(tester), isNot(closeTo(first, 0.2)));
    expect(turnOf(tester).abs(), lessThanOrEqualTo(16 + 1e-6));
    expect(tester.binding.hasScheduledFrame, isTrue);
  });

  testWidgets('drag turns and tilts, then it eases back without overshoot', (tester) async {
    await tester.pumpWidget(host(HoloThemeId.light));
    await tester.pump(const Duration(milliseconds: 16));
    final before = turnOf(tester);
    final g = await tester.startGesture(tester.getCenter(find.byType(GlassMic)));
    await g.moveBy(const Offset(20, 0));
    await g.moveBy(const Offset(60, -30)); // right and up
    await tester.pump(const Duration(milliseconds: 16));
    final held = turnOf(tester);
    expect(held, greaterThan(before + 10));
    expect(tiltOf(tester), greaterThan(GlassMic.restTilt + 3));

    // Far beyond the limit: never past ±40°.
    await g.moveBy(const Offset(600, 0));
    await tester.pump(const Duration(milliseconds: 16));
    expect(turnOf(tester), closeTo(GlassMic.maxTurn, 1e-3));

    await g.up();
    var prevTilt = tiltOf(tester);
    for (var i = 0; i < 180; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final tilt = tiltOf(tester);
      expect(tilt, lessThanOrEqualTo(prevTilt + 1e-6), reason: 'tilt only falls back, never overshoots');
      expect(tilt, greaterThanOrEqualTo(GlassMic.restTilt - 1e-6));
      prevTilt = tilt;
    }
    expect(tiltOf(tester), closeTo(GlassMic.restTilt, 0.05));
    expect(turnOf(tester).abs(), lessThanOrEqualTo(16.1), reason: 'back on the idle sway');
  });

  testWidgets('app in the background: the ticker stops; onFirstVisible fires once', (tester) async {
    var first = 0;
    await tester.pumpWidget(host(HoloThemeId.opal, onFirst: () => first++));
    await tester.pump(const Duration(milliseconds: 100));
    expect(first, 1);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final frozen = turnOf(tester);
    expect(tester.binding.hasScheduledFrame, isFalse);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    expect(turnOf(tester), closeTo(frozen, 0.01), reason: 'resumes where it stopped');
    await tester.pump(const Duration(milliseconds: 500));
    expect(first, 1);
  });
}
