import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_mic.dart';
import 'package:holo/features/home/widgets/home_empty_state.dart';

// The empty-state glass mic is still everywhere (user, 2026-11-10): just the
// mic, no sound rings, no sway, no breathing bars, no drag, no ticker.
void main() {
  test('rest pose is the README three-quarter view', () {
    expect(GlassMic.restTurn, closeTo(-12.53, 0.01));
    expect(GlassMic.restTilt, -6);
  });

  Widget host(HoloThemeId theme, {double size = GlassMic.large, VoidCallback? onFirst}) => MaterialApp(
        theme: AppTheme.fromMode(theme),
        home: Scaffold(body: Center(child: GlassMic(size: size, onFirstVisible: onFirst))),
      );

  double turnOf(WidgetTester t) =>
      math.asin(t.widget<Transform>(find.byKey(GlassMic.turnKey)).transform.storage[8].clamp(-1.0, 1.0)) * 180 / math.pi;
  double tiltOf(WidgetTester t) =>
      math.asin(t.widget<Transform>(find.byKey(GlassMic.tiltKey)).transform.storage[6].clamp(-1.0, 1.0)) * 180 / math.pi;

  for (final theme in [HoloThemeId.light, HoloThemeId.pastel, HoloThemeId.darkGlass, HoloThemeId.midnight]) {
    testWidgets('renders in ${theme.name} at every size, in the same box as before', (tester) async {
      for (final m in [GlassMic.large, GlassMic.short, GlassMic.small]) {
        await tester.pumpWidget(host(theme, size: m));
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
        expect(tester.getSize(find.byType(GlassMic)), Size(3.1 * m, 2.5 * m));
      }
    });
  }

  for (final m in [GlassMic.large, GlassMic.short, GlassMic.small]) {
    testWidgets('still at size $m: rest pose, no frames scheduled, a drag does nothing', (tester) async {
      await tester.pumpWidget(host(HoloThemeId.pastel, size: m));
      expect(turnOf(tester), closeTo(GlassMic.restTurn, 1e-3));
      expect(tiltOf(tester), closeTo(GlassMic.restTilt, 1e-3));
      await tester.pump(const Duration(seconds: 2));
      expect(turnOf(tester), closeTo(GlassMic.restTurn, 1e-3));
      expect(tester.binding.hasScheduledFrame, isFalse, reason: 'nothing animates');

      final g = await tester.startGesture(tester.getCenter(find.byType(GlassMic)));
      await g.moveBy(const Offset(40, 0));
      await g.moveBy(const Offset(40, 20));
      await tester.pump();
      expect(turnOf(tester), closeTo(GlassMic.restTurn, 1e-3));
      expect(tiltOf(tester), closeTo(GlassMic.restTilt, 1e-3));
      await g.up();
    });
  }

  testWidgets('home no-recordings state: the mic is still, the beckon still fires once', (tester) async {
    var shown = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.pastel),
      home: Scaffold(body: Center(child: HomeEmptyState(onImport: () {}, onMicShown: () => shown++, short: false))),
    ));
    await tester.pump(const Duration(seconds: 2));
    expect(turnOf(tester), closeTo(GlassMic.restTurn, 1e-3));
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'no ticker running');
    expect(shown, 1);
    await tester.pump(const Duration(milliseconds: 500));
    expect(shown, 1);
    expect(find.text('Record is right below'), findsNothing, reason: 'removed (user, 2026-11-10)');
    expect(find.text('Import audio'), findsOneWidget);
  });

  testWidgets('small empty state (empty folder, filter, search): the same still mic', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.midnight),
      home: const Scaffold(body: Center(child: SmallEmptyState(title: 'This folder is empty', body: 'x'))),
    ));
    await tester.pump(const Duration(seconds: 2));
    expect(tester.widget<GlassMic>(find.byType(GlassMic)).size, GlassMic.small);
    expect(turnOf(tester), closeTo(GlassMic.restTurn, 1e-3));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
