import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/motion/motion.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/router/holo_page_transitions.dart';
import 'package:holo/core/theme/motion.dart';
import 'package:visibility_detector/visibility_detector.dart';

/// Every named spring in holo_motion.dart (Dart has no reflection: add new
/// ones here so the damping rule keeps covering them).
const springs = <String, HoloSpring>{
  'pressSpring': HoloMotion.pressSpring,
  'sheetOpen': HoloMotion.sheetOpen,
  'sheetClose': HoloMotion.sheetClose,
  'trayOpen': HoloMotion.trayOpen,
  'trayClose': HoloMotion.trayClose,
  'toastIn': HoloMotion.toastIn,
  'toastStack': HoloMotion.toastStack,
  'toastSwipeBack': HoloMotion.toastSwipeBack,
  'overlayCardIn': HoloMotion.overlayCardIn,
  'overlayCardGrowFrom': HoloMotion.overlayCardGrowFrom,
  'overlayCardOut': HoloMotion.overlayCardOut,
  'switchKnob': HoloMotion.switchKnob,
  'sliderTrack': HoloMotion.sliderTrack,
  'sliderRuler': HoloMotion.sliderRuler,
  'menuRowPress': HoloMotion.menuRowPress,
  'recorderLevel': HoloMotion.recorderLevel,
  'rowLift': HoloMotion.rowLift,
};

/// Control springs whose own design value bounces above the .15 rule
/// (holo_motion.dart: "slider A thumb … .18").
const bounceWhitelist = {'sliderTrack'};

/// An enter curve must move most of the way early (strong ease-out); an
/// ease-in would sit near 0 here.
void expectEaseOutEnter(String name, Curve c) {
  expect(c.transform(0), closeTo(0, 1e-9), reason: '$name start');
  expect(c.transform(1), closeTo(1, 1e-9), reason: '$name end');
  expect(c.transform(0.25), greaterThan(0.5), reason: '$name starts slowly (ease-in)');
}

/// A curve used in a REVERSE slot plays with t going 1 → 0. It must leave at
/// once: after the first quarter of the exit it is already more than halfway.
void expectEaseOutExit(String name, Curve reverseCurve) {
  expect(reverseCurve.transform(1), closeTo(1, 1e-9), reason: '$name start');
  expect(reverseCurve.transform(0), closeTo(0, 1e-9), reason: '$name end');
  expect(1 - reverseCurve.transform(0.75), greaterThan(0.5), reason: '$name exit hangs (ease-in)');
}

double dampingRatio(SpringDescription d) => d.damping / (2 * math.sqrt(d.stiffness * d.mass));

/// Time for a spring from 0 → 1 to stay within 1 % of the target.
double settleSeconds(HoloSpring s) {
  final sim = s.simulate(0, 1);
  double last = 0;
  for (var t = 0.0; t < 3; t += 0.001) {
    if ((sim.x(t) - 1).abs() > 0.01) last = t;
  }
  return last;
}

void main() {
  group('HoloMotion tokens', () {
    test('routine durations stay at or under 400 ms; core ones under 300 ms', () {
      const routine = {
        'press': HoloMotion.press,
        'xs': HoloMotion.xs,
        's': HoloMotion.s,
        'm': HoloMotion.m,
        'navIn': HoloMotion.navIn,
        'navBack': HoloMotion.navBack,
        'tabFade': HoloMotion.tabFade,
        'menuOpen': HoloMotion.menuOpen,
        'menuClose': HoloMotion.menuClose,
        'toastExit': HoloMotion.toastExit,
        'reducedMotionFade': HoloMotion.reducedMotionFade,
      };
      routine.forEach((name, d) {
        expect(d.inMilliseconds, lessThanOrEqualTo(300), reason: name);
      });
      expect(HoloMotion.l.inMilliseconds, 400, reason: 'l is the hard cap');
      expect(HoloMotion.press.inMilliseconds, 120);
      expect(HoloMotion.reducedMotionFade.inMilliseconds, lessThanOrEqualTo(150));
    });

    test('exits run at 70–80 % of the enter (menuClose corrected to 160 ms)', () {
      double ratio(Duration exit, Duration enter) => exit.inMicroseconds / enter.inMicroseconds;
      expect(ratio(HoloMotion.navBack, HoloMotion.navIn), inInclusiveRange(0.7, 0.8));
      expect(HoloMotionFixes.menuClose.inMilliseconds, 160);
      expect(ratio(HoloMotionFixes.menuClose, HoloMotion.menuOpen), inInclusiveRange(0.7, 0.8));
      expect(HoloMotionFixes.rowPressScale, 0.985);
    });

    test('screen push constants match motion_tokens.json "nav"', () {
      expect(HoloMotion.navIn.inMilliseconds, 260);
      expect(HoloMotion.navBack.inMilliseconds, 200);
      expect(HoloMotion.navRise, 8);
      expect(HoloMotion.navScale, 0.985);
      expect(HoloMotion.navUnderOpacity, 0.6);
      expect(HoloMotion.pressScale, 0.97);
    });

    test('no ease-in on enter curves; inOut only starts slow by design', () {
      expectEaseOutEnter('out', HoloMotion.out);
      expectEaseOutEnter('nav', HoloMotion.nav);
      expectEaseOutEnter('drawer', HoloMotion.drawer);
      // inOut starts slowly on purpose: it is only for things already on
      // screen moving to a new place, never for enters or exits.
      expect(HoloMotion.inOut.transform(0.25), lessThan(0.25));
    });
  });

  group('HoloSpring', () {
    springs.forEach((name, s) {
      test('$name: damping ratio = 1 − bounce, stiffness = (2π/response)²', () {
        final d = s.description;
        expect(d.mass, 1);
        expect(d.stiffness, closeTo(math.pow(2 * math.pi / s.response, 2), 1e-6));
        expect(dampingRatio(d), closeTo(math.max(0.05, 1 - s.bounce), 1e-9));
      });

      test('$name: only a flick may bounce (≤ .15)', () {
        if (bounceWhitelist.contains(name)) {
          expect(s.bounce, lessThanOrEqualTo(0.2), reason: '$name whitelisted, still small');
        } else {
          expect(s.bounce, lessThanOrEqualTo(0.15), reason: name);
        }
      });
    });

    test('press spring settles in about 120 ms', () {
      expect(settleSeconds(HoloMotion.pressSpring), lessThan(0.16));
    });

    test('critically damped springs never overshoot', () {
      for (final s in springs.values.where((s) => s.bounce == 0)) {
        final sim = s.simulate(0, 1);
        for (var t = 0.0; t < 2; t += 0.002) {
          expect(sim.x(t), lessThanOrEqualTo(1 + 1e-6));
        }
      }
    });
  });

  group('AppMotion compat shim', () {
    test('old durations map onto the new scale (≤ 300 ms)', () {
      expect(AppMotion.quick, HoloMotion.xs);
      expect(AppMotion.standard, HoloMotion.s);
      expect(AppMotion.page, HoloMotion.navIn);
      expect(AppMotion.expressive, HoloMotion.m);
      for (final d in [AppMotion.quick, AppMotion.standard, AppMotion.page, AppMotion.expressive, AppMotion.crossFade]) {
        expect(d.inMilliseconds, lessThanOrEqualTo(300));
      }
    });

    test('old enter curves are ease-out', () {
      expectEaseOutEnter('spring', AppMotion.spring);
      expectEaseOutEnter('springSoft', AppMotion.springSoft);
      expectEaseOutEnter('decelerate', AppMotion.decelerate);
      expectEaseOutEnter('glide', AppMotion.glide);
    });

    test('exit and reverse curves leave at once (no ease-in exits)', () {
      expectEaseOutExit('exit', AppMotion.exit);
      expectEaseOutExit('sheet.reverseCurve', AppMotion.sheet.reverseCurve!);
      expectEaseOutExit('dialog.reverseCurve', AppMotion.dialog.reverseCurve!);
      expectEaseOutEnter('sheet.curve', AppMotion.sheet.curve!);
      expectEaseOutEnter('dialog.curve', AppMotion.dialog.curve!);
      expect(AppMotion.sheet.duration!.inMilliseconds, lessThanOrEqualTo(300));
      expect(AppMotion.sheet.reverseDuration!, lessThan(AppMotion.sheet.duration!));
      expect(AppMotion.dialog.reverseDuration!, lessThan(AppMotion.dialog.duration!));
    });
  });

  group('gesture physics', () {
    test('projection matches Apple (v/1000 · .998/(1−.998))', () {
      expect(projectMomentum(1000), closeTo(499, 1e-6));
      expect(projectMomentum(-500), closeTo(-249.5, 1e-6));
      expect(projectMomentum(0), 0);
    });

    test('rubber band resists progressively and never exceeds the raw drag', () {
      const dim = 400.0;
      final a = rubberBand(50, dim), b = rubberBand(100, dim), c = rubberBand(400, dim);
      expect(a, greaterThan(0));
      expect(a, lessThan(50));
      expect(b - a, lessThan(a), reason: 'second 50 px moves less than the first');
      expect(c, lessThan(dim * 0.55));
      expect(rubberBand(-50, dim), -a);
      expect(rubberClamp(120, 0, 100, dim), closeTo(100 + rubberBand(20, dim), 1e-9));
      expect(rubberClamp(50, 0, 100, dim), 50);
    });

    test('snap picks the target the flick is heading to', () {
      const snaps = [0.0, 300.0, 600.0];
      expect(snapTarget(100, 0, snaps), 0);
      expect(snapTarget(100, 800, snaps), 600, reason: '100 + 399 → 499, nearest 600');
      expect(snapTarget(500, -900, snaps), 0);
    });

    test('only a flick earns bounce', () {
      expect(releaseSpring(HoloMotion.sheetOpen, 200).bounce, 0);
      expect(releaseSpring(HoloMotion.sheetOpen, -1200).bounce, 0.15);
      expect(releaseSpring(HoloMotion.sheetOpen, 1200).response, HoloMotion.sheetOpen.response);
    });
  });

  group('SpringValue', () {
    testWidgets('springs from the current value and velocity; jump skips it', (tester) async {
      final spring = SpringValue(vsync: const TestVSync(), spring: HoloMotion.sheetOpen);
      spring.to(100);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final mid = spring.value;
      expect(mid, greaterThan(0));
      expect(mid, lessThan(100));
      expect(spring.velocity, greaterThan(0));
      // Interrupt: retarget mid-flight; it starts where it is, no jump.
      spring.to(0);
      await tester.pump();
      expect((spring.value - mid).abs(), lessThan(5));
      await tester.pump(const Duration(seconds: 2));
      expect(spring.value, 0);
      expect(spring.isAnimating, isFalse);

      spring.to(42, jump: true);
      expect(spring.value, 42);
      expect(spring.isAnimating, isFalse);
      spring.dispose();
    });
  });

  group('SpringCurve (implicit widgets)', () {
    test('exact endpoints, settles inside 1.2 × response, no visible overshoot', () {
      for (final spring in [HoloMotion.trayOpen, HoloMotion.sheetOpen, HoloMotion.switchKnob]) {
        final d = SpringCurve.recommendedDuration(spring);
        expect(d.inMicroseconds, (spring.response * 1.2e6).round());
        final c = SpringCurve(spring, d);
        expect(c.transform(0), closeTo(0, 1e-9));
        expect(c.transform(1), closeTo(1, 1e-9));
        var max = 0.0;
        for (var t = 0.0; t <= 1; t += 0.001) {
          max = math.max(max, c.transform(t));
        }
        expect(max, lessThan(1.01), reason: 'bounce ≤ .15 stays under 1 %');
        expectEaseOutEnter('SpringCurve ${spring.response}', c);
      }
    });
  });

  group('reduced motion helper', () {
    testWidgets('caps durations at 150 ms and zeroes distances', (tester) async {
      late BuildContext normal, reduced;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [
          Builder(builder: (c) {
            normal = c;
            return const SizedBox();
          }),
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Builder(builder: (c) {
              reduced = c;
              return const SizedBox();
            }),
          ),
        ]),
      ));
      expect(normal.reduceMotion, isFalse);
      expect(normal.motionDuration(HoloMotion.navIn), HoloMotion.navIn);
      expect(normal.motionDistance(8), 8);
      expect(reduced.reduceMotion, isTrue);
      expect(reduced.motionDuration(HoloMotion.navIn), HoloMotion.reducedMotionFade);
      expect(reduced.motionDuration(HoloMotion.tabFade), HoloMotion.tabFade);
      expect(reduced.motionDistance(8), 0);
    });
  });

  group('calm page transition', () {
    test('builder uses the design durations', () {
      const b = HoloPageTransitionsBuilder();
      expect(b.transitionDuration, HoloMotion.navIn);
      expect(b.reverseTransitionDuration, HoloMotion.navBack);
      for (final p in TargetPlatform.values) {
        expect(HoloPageTransitionsBuilder.theme.builders[p], isA<HoloPageTransitionsBuilder>());
      }
    });

    test('every reverse curve in the transitions is ease-out in time', () {
      // The enter waits until t .2 (page underneath covered), then eases out.
      const enter = HoloPageTransition.enterCurve as Interval;
      expect(enter.begin, 0.2);
      expectEaseOutEnter('page enter', enter.curve);
      expectEaseOutExit('page exit', HoloPageTransition.exitCurve);
      expectEaseOutExit('page fade-only exit', HoloPageTransition.fadeReverseCurve);
      // Reduced motion: done by 150 ms of the 260 ms push / 200 ms pop.
      expect(HoloPageTransition.reducedEnterCurve.transform(150 / 260 + 1e-6), closeTo(1, 1e-9));
      expect(HoloPageTransition.reducedCoverOutCurve.transform(1 - 150 / 200 - 1e-6), closeTo(0, 1e-9));
      expect(HoloPageTransition.reducedExitCurve.transform(1 - 150 / 200 - 1e-6), closeTo(0, 1e-9));
      expect(1 - HoloPageTransition.reducedExitCurve.transform(0.9), greaterThan(0.5),
          reason: 'reduced exit leaves at once');
    });

    // Q2 #12: two pages' text must never be legible on top of each other.
    // "Overlap" = the dimmer of the two contents' opacities at the same instant.
    double worstOverlap({
      required Curve incoming, // forward, t 0 → 1
      required Curve coverIn, // forward, over the page underneath
      required Curve leaving, // reverse, t 1 → 0
      required Curve coverOut, // reverse, over the page underneath
    }) {
      var worst = 0.0;
      for (var i = 0; i <= 1000; i++) {
        final t = i / 1000;
        worst = math.max(worst, math.min(incoming.transform(t), 1 - coverIn.transform(t)));
        worst = math.max(worst, math.min(leaving.transform(t), 1 - coverOut.transform(t)));
      }
      return worst;
    }

    test('no double exposure: content hands over, outgoing gone within the first 40 %', () {
      final normal = worstOverlap(
        incoming: HoloPageTransition.enterCurve,
        coverIn: HoloPageTransition.coverInCurve,
        leaving: HoloPageTransition.exitCurve,
        coverOut: HoloPageTransition.coverOutCurve,
      );
      final reduced = worstOverlap(
        incoming: HoloPageTransition.reducedEnterCurve,
        coverIn: HoloPageTransition.reducedCoverInCurve,
        leaving: HoloPageTransition.reducedExitCurve,
        coverOut: HoloPageTransition.reducedCoverOutCurve,
      );
      // ignore: avoid_print
      print('worst overlap: normal ${normal.toStringAsFixed(3)}, reduced ${reduced.toStringAsFixed(3)}');
      expect(normal, lessThan(0.06));
      expect(reduced, lessThan(0.06));
      // Push: the page underneath is fully covered at 40 % of the push.
      expect(HoloPageTransition.coverInCurve.transform(0.4), closeTo(1, 1e-9));
      expect(HoloPageTransition.coverInCurve.transform(0.2), greaterThan(0.9));
      // Pop (t runs 1 → 0): the leaving page is gone after 40 % of the pop.
      expect(HoloPageTransition.exitCurve.transform(0.6), closeTo(0, 1e-9));
      expect(HoloPageTransition.exitCurve.transform(0.8), lessThan(0.1));
      // …and the page coming back is fully uncovered at the end.
      expect(HoloPageTransition.coverOutCurve.transform(0), closeTo(0, 1e-9));
    });

    Widget app({bool reduce = false}) => MaterialApp(
          theme: ThemeData(pageTransitionsTheme: HoloPageTransitionsBuilder.theme),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('B'))),
                ),
                child: const Text('A'),
              ),
            ),
          ),
        );

    double opacityAbove(WidgetTester tester, String text) {
      final fades = tester.widgetList<FadeTransition>(
        find.ancestor(of: find.text(text, skipOffstage: false), matching: find.byType(FadeTransition)),
      );
      return fades.fold<double>(1, (v, f) => v * f.opacity.value);
    }

    /// How much of [text]'s page content shows: its route's opacity times
    /// what its ground cover leaves visible.
    double coverOver(WidgetTester tester, String text) {
      final transition = find
          .ancestor(of: find.text(text, skipOffstage: false), matching: find.byType(HoloPageTransition))
          .first;
      final cover = tester.widget<FadeTransition>(find.descendant(
          of: transition, matching: find.byKey(HoloPageTransition.coverKey), skipOffstage: false));
      return cover.opacity.value;
    }

    double visible(WidgetTester tester, String text) =>
        opacityAbove(tester, text) * (1 - coverOver(tester, text));

    testWidgets('push: fade + rise in 260 ms, A covered early; pop: B gone in 80 ms, back in 200 ms',
        (tester) async {
      await tester.pumpWidget(app());
      await tester.tap(find.text('A'));
      await tester.pump();
      var worst = 0.0;
      for (var ms = 0; ms < 260; ms += 10) {
        await tester.pump(const Duration(milliseconds: 10));
        if (ms == 50) {
          final early = opacityAbove(tester, 'B');
          expect(early, greaterThan(0));
          expect(early, lessThan(1));
          final rise = tester
              .widgetList<Transform>(find.ancestor(of: find.text('B'), matching: find.byType(Transform)))
              .map((t) => t.transform.getTranslation().y)
              .reduce(math.max);
          expect(rise, greaterThan(0));
          expect(rise, lessThanOrEqualTo(HoloMotion.navRise));
        }
        if (find.text('A').evaluate().isNotEmpty) {
          worst = math.max(worst, math.min(visible(tester, 'A'), visible(tester, 'B')));
        }
      }
      expect(worst, lessThan(0.06), reason: 'push double-exposes');
      expect(opacityAbove(tester, 'B'), closeTo(1, 1e-6));
      expect(coverOver(tester, 'A'), closeTo(1, 1e-9));
      expect(opacityAbove(tester, 'A'), closeTo(1, 1e-9), reason: 'no Opacity on the page underneath');
      await tester.pumpAndSettle();

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump();
      worst = 0;
      for (var ms = 0; ms < 200; ms += 10) {
        await tester.pump(const Duration(milliseconds: 10));
        if (find.text('B').evaluate().isEmpty) break;
        worst = math.max(worst, math.min(visible(tester, 'A'), visible(tester, 'B')));
        if (ms == 40) expect(opacityAbove(tester, 'B'), lessThan(0.3), reason: 'exit leaves at once');
        if (ms == 80) expect(opacityAbove(tester, 'B'), lessThan(0.02), reason: 'gone in the first 40 %');
      }
      expect(worst, lessThan(0.06), reason: 'pop double-exposes');
      await tester.pumpAndSettle();
      expect(find.text('B'), findsNothing);
      expect(coverOver(tester, 'A'), closeTo(0, 1e-9));
    });

    testWidgets('reduced motion: opacity hand-off done by 150 ms, nothing moves', (tester) async {
      await tester.pumpWidget(app(reduce: true));
      await tester.tap(find.text('A'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final moving = tester
          .widgetList<Transform>(find.ancestor(of: find.text('B'), matching: find.byType(Transform)))
          .where((t) => t.transform.getTranslation().y != 0 || t.transform.storage[0] != 1);
      expect(moving, isEmpty);
      await tester.pump(const Duration(milliseconds: 91));
      expect(opacityAbove(tester, 'B'), closeTo(1, 1e-9));
      expect(coverOver(tester, 'A'), closeTo(1, 1e-9));
      await tester.pumpAndSettle();
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 151));
      expect(coverOver(tester, 'A'), closeTo(0, 1e-9));
    });
  });

  group('PressScale', () {
    double scaleOf(WidgetTester tester) => tester
        .widget<Transform>(find.descendant(of: find.byType(PressScale), matching: find.byType(Transform)))
        .transform
        .storage[0];
    double opacityOf(WidgetTester tester) => tester
        .widget<Opacity>(find.descendant(of: find.byType(PressScale), matching: find.byType(Opacity)))
        .opacity;
    const box = ColoredBox(color: Color(0xFF000000), child: SizedBox(width: 100, height: 50));

    testWidgets('presses to .97 on pointer-down and still lets the child tap', (tester) async {
      var taps = 0;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: PressScale(child: GestureDetector(onTap: () => taps++, child: box))),
      ));
      final g = await tester.startGesture(tester.getCenter(find.byType(PressScale)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(scaleOf(tester), lessThan(0.98), reason: 'most of the travel in the first 40 ms');
      await tester.pump(const Duration(milliseconds: 120));
      expect(scaleOf(tester), closeTo(HoloMotion.pressScale, 0.003));
      await g.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(scaleOf(tester), closeTo(1, 0.003));
      expect(taps, 1);
    });

    testWidgets('does not steal long-press from the child', (tester) async {
      var longPresses = 0;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: PressScale(child: GestureDetector(onLongPress: () => longPresses++, child: box))),
      ));
      await tester.longPress(find.byType(PressScale));
      expect(longPresses, 1);
    });

    Widget list(ScrollController controller, {VoidCallback? onTap}) => Directionality(
          textDirection: TextDirection.ltr,
          child: ListView(
            controller: controller,
            children: [
              PressScale(
                scale: HoloMotionFixes.rowPressScale,
                child: GestureDetector(
                  onTap: onTap ?? () {},
                  child: const ColoredBox(color: Color(0xFF000000), child: SizedBox(height: 80)),
                ),
              ),
              const SizedBox(height: 2000),
            ],
          ),
        );

    testWidgets('in a list: waits 100 ms, then presses; a scroll releases it', (tester) async {
      final controller = ScrollController();
      await tester.pumpWidget(list(controller));
      final g = await tester.startGesture(const Offset(100, 40));
      await tester.pump(const Duration(milliseconds: 60));
      expect(scaleOf(tester), 1, reason: 'held back while a scroll may start');
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 160));
      expect(scaleOf(tester), closeTo(HoloMotionFixes.rowPressScale, 0.002));
      await g.moveBy(const Offset(0, -40));
      await g.moveBy(const Offset(0, -40));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(scaleOf(tester), closeTo(1, 0.003));
      expect(controller.offset, greaterThan(0));
      await g.up();
      await tester.pumpAndSettle();
    });

    testWidgets('in a list: a fling never flashes the row; a quick tap still dips', (tester) async {
      final controller = ScrollController();
      var taps = 0;
      await tester.pumpWidget(list(controller, onTap: () => taps++));
      final fling = await tester.startGesture(const Offset(100, 40));
      await tester.pump(const Duration(milliseconds: 16));
      await fling.moveBy(const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 16));
      await fling.up();
      var minScale = 1.0;
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        minScale = math.min(minScale, scaleOf(tester));
      }
      expect(minScale, 1, reason: 'no press during a fling');
      await tester.pumpAndSettle();
      controller.jumpTo(0);
      await tester.pump();

      final tap = await tester.startGesture(const Offset(100, 40));
      await tester.pump(const Duration(milliseconds: 30));
      await tap.up();
      minScale = 1.0;
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        minScale = math.min(minScale, scaleOf(tester));
      }
      expect(minScale, lessThan(0.99), reason: 'the tap still shows one dip');
      expect(scaleOf(tester), closeTo(1, 0.003));
      expect(taps, 1);
    });

    testWidgets('reduced motion: no scale, instant 80 % opacity; disabled never presses', (tester) async {
      Widget build({bool enabled = true}) => MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Center(child: PressScale(enabled: enabled, child: box)),
            ),
          );
      await tester.pumpWidget(build());
      final g = await tester.startGesture(tester.getCenter(find.byType(PressScale)));
      await tester.pump();
      expect(scaleOf(tester), 1);
      expect(opacityOf(tester), closeTo(HoloMotionFixes.reducedPressOpacity, 1e-9));
      await tester.pumpWidget(build(enabled: false));
      expect(opacityOf(tester), closeTo(1, 1e-9), reason: 'disabling mid-press releases');
      await g.up();
      await tester.pump();
      final g2 = await tester.startGesture(tester.getCenter(find.byType(PressScale)));
      await tester.pump();
      expect(opacityOf(tester), closeTo(1, 1e-9));
      await g2.up();
    });
  });

  group('WhenVisible', () {
    setUp(() => VisibilityDetectorController.instance.updateInterval = Duration.zero);

    testWidgets('mutes tickers once scrolled off screen', (tester) async {
      final controller = ScrollController();
      final changes = <bool>[];
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: ListView(controller: controller, children: [
          WhenVisible(onActiveChanged: changes.add, child: const SizedBox(key: Key('loop'), height: 50)),
          const SizedBox(height: 3000),
        ]),
      ));
      await tester.pump();
      bool tickersOn() => TickerMode.valuesOf(tester.element(find.byKey(const Key('loop'), skipOffstage: false))).enabled;
      expect(tickersOn(), isTrue);

      controller.jumpTo(200); // off screen, still inside the cache extent
      await tester.pump();
      await tester.pump();
      expect(tickersOn(), isFalse);
      expect(changes, [false]);

      controller.jumpTo(0);
      await tester.pump();
      await tester.pump();
      expect(tickersOn(), isTrue);
      expect(changes, [false, true]);
    });

    testWidgets('reports the app going to the background and back', (tester) async {
      final changes = <bool>[];
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: WhenVisible(onActiveChanged: changes.add, child: const SizedBox(width: 10, height: 10)),
      ));
      await tester.pump();
      // (No frames are produced while hidden, so tickers stop anyway; the
      // callback is for timers and other non-ticker work.)
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(changes, isEmpty, reason: 'inactive (shade pulled down) still counts as visible');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(changes, [false]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(changes, [false, true]);
    });
  });

  group('HoloScrollBehavior', () {
    Widget app({ScrollBehavior? behavior, bool material3 = true}) => MaterialApp(
          scrollBehavior: behavior,
          theme: ThemeData(platform: TargetPlatform.android, useMaterial3: material3),
          home: Scaffold(
            body: ListView(children: [for (var i = 0; i < 40; i++) SizedBox(height: 60, child: Text('row $i'))]),
          ),
        );

    Future<void> pullPastTop(WidgetTester tester) async {
      final g = await tester.startGesture(tester.getCenter(find.byType(ListView)));
      await g.moveBy(const Offset(0, 40));
      await g.moveBy(const Offset(0, 120));
      await tester.pump(const Duration(milliseconds: 50));
      await g.up();
      await tester.pumpAndSettle();
    }

    testWidgets('sanity: Material on Android stretches by default', (tester) async {
      await tester.pumpWidget(app());
      expect(find.byType(StretchingOverscrollIndicator), findsOneWidget);
    });

    for (final material3 in [true, false]) {
      testWidgets('builds no stretch and no glow on Android (Material ${material3 ? 3 : 2})',
          (tester) async {
        await tester.pumpWidget(app(behavior: const HoloScrollBehavior(), material3: material3));
        await pullPastTop(tester);
        expect(find.byType(StretchingOverscrollIndicator), findsNothing);
        expect(find.byType(GlowingOverscrollIndicator), findsNothing);
        // Content was not stretched or moved past the edge (clamping physics kept).
        expect(tester.getTopLeft(find.text('row 0')).dy, 0);
        final context = tester.element(find.byType(ListView));
        expect(ScrollConfiguration.of(context).getScrollPhysics(context), isA<ClampingScrollPhysics>());
      });
    }
  });

  group('route table', () {
    test('transcript paths carry only the given params', () {
      expect(HoloRoutes.transcript('r1'), '/transcript/r1');
      expect(HoloRoutes.transcript('r1', tab: RecordingTab.transcript, segment: 12, query: 'budget plan'),
          '/transcript/r1?tab=transcript&segment=12&q=budget+plan');
      expect(HoloRoutes.chat('r1'), '/transcript/r1?tab=chat');
      expect(HoloRoutes.chat('r1', ask: 'What next?'), '/transcript/r1?tab=chat&ask=What+next%3F');
      expect(HoloRoutes.settingsPage(SettingsPage.models), '/settings/models');
    });

    test('transcript args round-trip and infer the tab', () {
      final a = TranscriptRouteArgs.fromUri(
          'r1', Uri.parse(HoloRoutes.transcript('r1', segment: 3, query: 'budget')));
      expect(a.tab, RecordingTab.transcript);
      expect(a.segment, 3);
      expect(a.query, 'budget');
      final b = TranscriptRouteArgs.fromUri('r1', Uri.parse('/transcript/r1?ask=hi'));
      expect(b.tab, RecordingTab.chat);
      expect(b.ask, 'hi');
      final c = TranscriptRouteArgs.fromUri('r1', Uri.parse('/transcript/r1?tab=nope&segment=x'));
      expect(c.tab, isNull);
      expect(c.segment, isNull);
    });

    test('/chat/:id redirects to the Chat tab; unknown settings pages go to the index', () {
      expect(chatRedirect(Uri.parse('/chat/r1'), 'r1'), '/transcript/r1?tab=chat');
      expect(chatRedirect(Uri.parse('/chat/r1?ask=hi'), 'r1'), '/transcript/r1?tab=chat&ask=hi');
      expect(settingsPageRedirect('storage'), isNull);
      expect(settingsPageRedirect('nope'), HoloRoutes.settings);
      expect(SettingsPage.values.map((p) => p.name),
          ['appearance', 'keys', 'models', 'phone', 'tags', 'custom', 'prompts', 'voices', 'storage', 'about']);
    });

    test('Local inference opens only where the phone can run phone AI', () async {
      expect(await settingsPageRedirect('phone', phoneAiAvailable: () async => true), isNull);
      expect(await settingsPageRedirect('phone', phoneAiAvailable: () async => false), HoloRoutes.settings);
      // The host running the tests is no arm64 Android phone.
      expect(await settingsPageRedirect('phone'), HoloRoutes.settings);
    });

    test('onboarding replay flag', () {
      expect(HoloRoutes.isOnboardingReplay(Uri.parse(HoloRoutes.onboardingReplay)), isTrue);
      expect(HoloRoutes.isOnboardingReplay(Uri.parse('/onboarding')), isFalse);
    });
  });
}
