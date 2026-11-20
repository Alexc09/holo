import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/number_slider.dart';

import 'support/app_harness.dart';

/// The Parallel chunks easter egg: NumberSlider(powerUp: true) at max.
void main() {
  List<String> recordHaptics(WidgetTester tester) {
    final haptics = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    return haptics;
  }

  Widget host({required int initial, bool powerUp = true, ValueChanged<int>? onChanged}) {
    var value = initial;
    return StatefulBuilder(
      builder: (context, setState) => NumberSlider(
        value: value,
        min: 1,
        max: 15,
        label: 'Parallel chunks',
        powerUp: powerUp,
        onChanged: (v) {
          setState(() => value = v);
          onChanged?.call(v);
        },
      ),
    );
  }

  // The power-up fill painter (private type): its public `fx` holds the
  // `on`, `burst` and `time` animations.
  Finder powerPaint() => find.descendant(
        of: find.byType(NumberSlider),
        matching: find.byWidgetPredicate((w) => w is CustomPaint && w.foregroundPainter != null),
      );
  dynamic fx(WidgetTester tester) => (tester.widget<CustomPaint>(powerPaint()).foregroundPainter as dynamic).fx;
  double on(WidgetTester tester) => (fx(tester).on as Animation<double>).value;
  AnimationController burst(WidgetTester tester) => fx(tester).burst as AnimationController;
  AnimationController time(WidgetTester tester) => fx(tester).time as AnimationController;

  Future<void> tapValue(WidgetTester tester, int v) async {
    final track = find.descendant(of: find.byType(NumberSlider), matching: find.byType(GestureDetector)).first;
    final r = tester.getRect(track);
    await tester.tapAt(Offset(r.left + 14 + (r.width - 28) * (v - 1) / 14, r.bottom - 14));
    await tester.pump(); // the frame that starts the animations
  }

  testWidgets('(a) a slider without powerUp is unchanged at max: no power layers, no ticker', (tester) async {
    final haptics = recordHaptics(tester);
    await tester.pumpWidget(testApp(host(initial: 14, powerUp: false)));
    await tapValue(tester, 15);
    await tester.pump(const Duration(milliseconds: 100));
    expect(powerPaint(), findsNothing);
    expect(haptics, ['HapticFeedbackType.selectionClick'], reason: 'the usual step tick, no power-up impact');
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'nothing loops');
  });

  testWidgets('(b) reaching 15 by hand: haptic, burst, gradient and sparkles; dropping below fades and stops the ticker',
      (tester) async {
    final haptics = recordHaptics(tester);
    await tester.pumpWidget(testApp(host(initial: 10)));
    expect(on(tester), 0);
    expect(time(tester).isAnimating, isFalse);

    await tapValue(tester, 15);
    await tester.pump();
    expect(haptics.last, 'HapticFeedbackType.lightImpact');
    await tester.pump(const Duration(milliseconds: 200));
    expect(burst(tester).value, inExclusiveRange(0, 1), reason: 'the burst is playing');
    expect(on(tester), greaterThan(0.5), reason: 'the gradient is fading in (240 ms)');
    expect(time(tester).isAnimating, isTrue);

    await tester.pump(const Duration(milliseconds: 600));
    expect(on(tester), 1);
    expect(burst(tester).isAnimating, isFalse, reason: 'the burst is one-shot (560 ms)');
    final t0 = time(tester).value;
    await tester.pump(const Duration(seconds: 3));
    expect(time(tester).isAnimating, isTrue, reason: 'sparkles keep drifting at 15');
    expect(time(tester).value, isNot(t0));

    await tapValue(tester, 12);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(on(tester), inExclusiveRange(0, 1), reason: 'quick fade out');
    expect(time(tester).isAnimating, isFalse, reason: 'the loop stops below 15');
    await tester.pump(const Duration(seconds: 2));
    expect(on(tester), 0);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'no ticker left running');

    // Up to 15 by hand again: the burst replays.
    await tapValue(tester, 15);
    await tester.pump(const Duration(milliseconds: 200));
    expect(burst(tester).value, inExclusiveRange(0, 1));
    expect(haptics.where((h) => h == 'HapticFeedbackType.lightImpact'), hasLength(2));
  });

  testWidgets('(c) opening at 15 (the default) shows the normal bar; an outside change to 15 does too; '
      'leaving and coming back resets it', (tester) async {
    final haptics = recordHaptics(tester);
    await tester.pumpWidget(testApp(host(initial: 15)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(on(tester), 0, reason: 'normal bar: no gradient, no sparkles');
    expect(burst(tester).value, 0);
    expect(time(tester).isAnimating, isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(haptics, isEmpty);

    // A tap at 15 while already at 15 changes nothing.
    await tapValue(tester, 15);
    await tester.pump(const Duration(milliseconds: 300));
    expect(on(tester), 0);

    // From below, by hand: it lights up.
    await tapValue(tester, 14);
    await tester.pump(const Duration(milliseconds: 300));
    await tapValue(tester, 15);
    await tester.pump(const Duration(milliseconds: 300));
    expect(on(tester), 1);
    expect(time(tester).isAnimating, isTrue);

    // Leave the screen and come back at 15: normal bar again (nothing stored).
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(testApp(host(initial: 15)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(on(tester), 0);
    expect(time(tester).isAnimating, isFalse);

    // A saved value arriving later (settings load) from 6 to 15: still normal, no haptic.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(testApp(const NumberSlider(value: 6, min: 1, max: 15, powerUp: true, onChanged: null)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(testApp(const NumberSlider(value: 15, min: 1, max: 15, powerUp: true, onChanged: null)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(on(tester), 0);
    expect(burst(tester).value, 0);
    expect(time(tester).isAnimating, isFalse);
    expect(haptics.where((h) => h == 'HapticFeedbackType.lightImpact'), hasLength(1), reason: 'only the hand move to 15');
  });

  testWidgets('(d) reduced motion: static gradient after a move to 15, no burst, nothing animating', (tester) async {
    await tester.pumpWidget(testApp(host(initial: 15), reduceMotion: true));
    await tester.pump();
    expect(on(tester), 0, reason: 'opening at 15: normal bar');
    expect(time(tester).isAnimating, isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pumpWidget(const SizedBox()); // fresh tree for the next case
    await tester.pumpWidget(testApp(host(initial: 10), reduceMotion: true));
    await tester.pump();
    await tapValue(tester, 15);
    await tester.pump();
    expect(on(tester), 1, reason: 'no fade, it just shows');
    expect(burst(tester).value, 0);
    expect(burst(tester).isAnimating, isFalse);
    expect(time(tester).isAnimating, isFalse);
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'no running animation');
  });

  testWidgets('scrolled far away in a lazy list (like the settings ListView): the slider and its ticker go away',
      (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(testApp(ListView(
      controller: scroll,
      children: [host(initial: 14), const SizedBox(height: 3000)],
    )));
    await tapValue(tester, 15);
    await tester.pump(const Duration(milliseconds: 100));
    expect(time(tester).isAnimating, isTrue);
    scroll.jumpTo(2000);
    await tester.pump();
    expect(find.byType(NumberSlider), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('the gradient comes from the theme: each theme its own colours, from its own accent', (tester) async {
    final seen = <HoloThemeId, List<Color>>{};
    for (final theme in [HoloThemeId.light, HoloThemeId.pastelCandy, HoloThemeId.midnight]) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(testApp(host(initial: 14), theme: theme));
      await tapValue(tester, 15);
      await tester.pump(const Duration(milliseconds: 300));
      final colors = ((tester.widget<CustomPaint>(powerPaint()).foregroundPainter as dynamic).colors as List).cast<Color>();
      expect(colors, hasLength(3));
      final accentHue = HSLColor.fromColor(theme.palette.accent).hue;
      for (final c in colors.take(2)) {
        expect(HSLColor.fromColor(c).hue, closeTo(accentHue, 1.5), reason: '$theme: deep and mid stops are its accent');
      }
      // White thumb and stars stay readable: no stop is too light.
      for (final c in colors) {
        expect(HSLColor.fromColor(c).lightness, lessThanOrEqualTo(0.62), reason: '$theme');
      }
      seen[theme] = colors;
    }
    expect(seen[HoloThemeId.light], isNot(seen[HoloThemeId.pastelCandy]));
    expect(seen[HoloThemeId.light], isNot(seen[HoloThemeId.midnight]));
    expect(seen[HoloThemeId.pastelCandy], isNot(seen[HoloThemeId.midnight]));
  });

  testWidgets('renders in dark and light themes at font 2.0 without overflow', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final theme in [HoloThemeId.light, HoloThemeId.darkGlass, HoloThemeId.midnight]) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(testApp(host(initial: 14), theme: theme));
      await tapValue(tester, 15);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(on(tester), 1);
    }
  });
}
