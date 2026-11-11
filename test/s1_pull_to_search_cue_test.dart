// D17: pull down at the top of Home → a "Pull to search" cue follows the
// finger; past the threshold it reads "Release to search" (one light haptic)
// and lifting the finger opens search. Fling momentum never opens it.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/features/home/widgets/home_greeting.dart';
import 'package:holo/features/home/widgets/home_top_bar.dart' show HomeSearchBar;
import 'package:holo/features/home/widgets/pull_search_cue.dart';
import 'package:holo/features/home/widgets/recording_list_tile.dart';

import 'screens/harness.dart';

void main() {
  late List<String> haptics;

  Future<void> run(WidgetTester tester, Future<void> Function() body) async {
    await loadAppFonts();
    try {
      await body();
    } finally {
      await ScreenHarness.finish(tester);
    }
  }

  Future<ScreenHarness> pumpHome(WidgetTester tester, {bool reducedMotion = false, String scenario = 'week'}) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, reducedMotion: reducedMotion, scenario: scenario);
    haptics = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    return h;
  }

  ScrollPosition homePosition(WidgetTester tester) => tester
      .state<ScrollableState>(find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first)
      .position;

  /// Pulled distance past the top (0 at rest).
  double pulled(WidgetTester tester) {
    final p = homePosition(tester);
    return (p.minScrollExtent - p.pixels).clamp(0, double.infinity).toDouble();
  }

  double cueOpacity(WidgetTester tester) {
    final f = find.descendant(of: find.byType(PullSearchCue), matching: find.byType(Opacity));
    return f.evaluate().isEmpty ? 0 : tester.widget<Opacity>(f.first).opacity;
  }

  double cueScale(WidgetTester tester) {
    final f = find.descendant(of: find.byType(PullSearchCue), matching: find.byType(Transform));
    return tester.widget<Transform>(f.first).transform.entry(0, 0);
  }

  /// Starts a finger on the greeting (not on a row: a still finger there
  /// would become the long-hold drag).
  Future<TestGesture> touch(WidgetTester tester) => tester.startGesture(tester.getCenter(find.byType(HomeGreeting)));

  /// Moves the finger down in small steps until the list is pulled [to] dp.
  Future<void> pullTo(WidgetTester tester, TestGesture g, double to) async {
    for (var i = 0; i < 200 && pulled(tester) < to; i++) {
      await g.moveBy(const Offset(0, 4));
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// Moves the finger up until the list is pulled at most [to] dp.
  Future<void> easeTo(WidgetTester tester, TestGesture g, double to) async {
    for (var i = 0; i < 200 && pulled(tester) > to; i++) {
      await g.moveBy(const Offset(0, -4));
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> springBack(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('a slow drag shows the cue growing; crossing the threshold reads "Release to search" with one haptic',
      (tester) async {
    await run(tester, () async {
      await pumpHome(tester);
      expect(find.byType(PullSearchCue), findsOneWidget);
      expect(find.text('Pull to search'), findsNothing, reason: 'hidden at rest');

      final g = await touch(tester);
      await pullTo(tester, g, 24);
      expect(find.text('Pull to search'), findsOneWidget);
      final o1 = cueOpacity(tester), s1 = cueScale(tester);
      await pullTo(tester, g, 56);
      final o2 = cueOpacity(tester), s2 = cueScale(tester);
      expect(o2, greaterThan(o1));
      expect(s2, greaterThan(s1));
      expect(s1, lessThan(1));
      expect(find.text('Release to search'), findsNothing);
      expect(haptics, isEmpty);
      expect(find.bySemanticsLabel('Pull to search'), findsOneWidget);

      await pullTo(tester, g, PullToSearch.threshold + 2);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Release to search'), findsOneWidget);
      expect(cueOpacity(tester), 1);
      expect(haptics, ['HapticFeedbackType.lightImpact']);

      // More pull past the line: no second buzz.
      await pullTo(tester, g, PullToSearch.threshold + 20);
      expect(haptics.length, 1);

      // Back above the line: the label reverts, no haptic.
      await easeTo(tester, g, PullToSearch.threshold - 20);
      expect(find.text('Pull to search'), findsOneWidget);
      expect(find.text('Release to search'), findsNothing);
      expect(haptics.length, 1);

      // Crossing it again buzzes once more.
      await pullTo(tester, g, PullToSearch.threshold + 2);
      expect(find.text('Release to search'), findsOneWidget);
      expect(haptics.length, 2);

      await easeTo(tester, g, 20);
      await g.up();
      await springBack(tester);
    });
  });

  testWidgets('Home covered by a route and unmounted without ever pulling: no errors', (tester) async {
    await run(tester, () async {
      final h = await pumpHome(tester);
      h.router.push(HoloRoutes.settings);
      await h.settle(900);
      h.router.pop();
      await h.settle(900);
      h.router.go(HoloRoutes.settings);
      await h.settle(900);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('releasing past the threshold opens search', (tester) async {
    await run(tester, () async {
      final h = await pumpHome(tester);
      final g = await touch(tester);
      await pullTo(tester, g, PullToSearch.threshold + 10);
      expect(find.byType(HomeSearchBar), findsNothing, reason: 'nothing opens while the finger is down');
      await g.up();
      await h.settle(600);
      expect(find.byType(HomeSearchBar), findsOneWidget);
      expect(haptics.length, 1, reason: 'only the arming haptic');
    });
  });

  testWidgets('releasing below the threshold springs back and leaves search closed', (tester) async {
    await run(tester, () async {
      final h = await pumpHome(tester);
      final g = await touch(tester);
      await pullTo(tester, g, PullToSearch.threshold - 20);
      expect(find.text('Pull to search'), findsOneWidget);
      await g.up();
      await springBack(tester);
      await h.settle(300);
      expect(find.byType(HomeSearchBar), findsNothing);
      expect(pulled(tester), 0);
      expect(find.text('Pull to search'), findsNothing);
      expect(haptics, isEmpty);
    });
  });

  testWidgets('a fast fling that overscrolls the top never shows the cue or opens search', (tester) async {
    await run(tester, () async {
      final h = await pumpHome(tester, scenario: 'many');
      final pos = homePosition(tester);
      expect(pos.maxScrollExtent, greaterThan(2000));
      await h.jumpScroll(1500);
      var deepest = 0.0;
      var sawCue = false;
      void watch() {
        deepest = deepest < -pos.pixels ? -pos.pixels : deepest;
      }

      pos.addListener(watch);
      await tester.fling(find.byType(CustomScrollView), const Offset(0, 300), 8000, warnIfMissed: false);
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (find.text('Release to search').evaluate().isNotEmpty || find.text('Pull to search').evaluate().isNotEmpty) {
          sawCue = true;
        }
      }
      pos.removeListener(watch);
      expect(deepest, greaterThan(PullToSearch.threshold), reason: 'the momentum really overscrolled past the line');
      expect(sawCue, isFalse);
      expect(find.byType(HomeSearchBar), findsNothing);
      expect(haptics, isEmpty);

      // A drag that starts down the list and runs past the top doesn't count either.
      await h.jumpScroll(60);
      final g = await touch(tester);
      await pullTo(tester, g, PullToSearch.threshold + 20);
      expect(find.text('Release to search'), findsNothing);
      await g.up();
      await springBack(tester);
      expect(find.byType(HomeSearchBar), findsNothing);
    });
  });

  // User report (2026-11-10): "sometimes when I drag down (maybe slower) the
  // search doesn't show". Causes: the line sat ~170-200 dp of finger travel
  // away (a slow, deliberate pull often stopped short), and the quick retry
  // after a short pull was ignored outright while the list sprang back
  // (~640 ms), because a pull had to start with the list exactly at rest.

  /// A finger drag from [from], [travel] dp straight down in [step] dp moves
  /// every [dtMs] ms, then lifted. True when search opened.
  Future<bool> dragDown(WidgetTester tester, ScreenHarness h, Offset from,
      {double travel = 170, double step = 2, int dtMs = 16}) async {
    final g = await tester.startGesture(from);
    for (var moved = 0.0; moved < travel; moved += step) {
      await g.moveBy(Offset(0, step));
      await tester.pump(Duration(milliseconds: dtMs));
    }
    await g.up();
    await h.settle(600);
    return find.byType(HomeSearchBar).evaluate().isNotEmpty;
  }

  Offset firstRow(WidgetTester tester) => tester.getCenter(find.byType(RecordingListTile).first);

  for (final scenario in ['first', 'week', 'many']) {
    testWidgets('$scenario list: a slow drag (60 dp/s) from a row, ~170 dp, opens search', (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester, scenario: scenario);
        expect(await dragDown(tester, h, firstRow(tester), step: 1), isTrue);
      });
    });
  }

  testWidgets('short list: a fast flick from the top that pulls past the line opens search', (tester) async {
    await run(tester, () async {
      final h = await pumpHome(tester, scenario: 'first');
      await tester.timedDragFrom(firstRow(tester), const Offset(0, 220), const Duration(milliseconds: 120));
      await h.settle(600);
      expect(find.byType(HomeSearchBar), findsOneWidget);
    });
  });

  testWidgets('long list: a fast flick from the top that pulls past the line opens search', (tester) async {
    await run(tester, () async {
      final h = await pumpHome(tester, scenario: 'many');
      await tester.timedDragFrom(tester.getCenter(find.byType(HomeGreeting)), const Offset(0, 220),
          const Duration(milliseconds: 120));
      await h.settle(600);
      expect(find.byType(HomeSearchBar), findsOneWidget);
    });
  });

  testWidgets('a short slow drag under the line springs back and opens nothing', (tester) async {
    await run(tester, () async {
      final h = await pumpHome(tester, scenario: 'week');
      expect(await dragDown(tester, h, firstRow(tester), travel: 90), isFalse);
      expect(pulled(tester), lessThan(1), reason: 'back at the top (the spring rests within 1/dpr)');
    });
  });

  testWidgets('a quick retry while the list still springs back from a short pull opens search', (tester) async {
    await run(tester, () async {
      final h = await pumpHome(tester, scenario: 'week');
      final g = await touch(tester);
      await pullTo(tester, g, PullToSearch.threshold - 24);
      await g.up();
      await tester.pump(const Duration(milliseconds: 150));
      expect(pulled(tester), greaterThan(5), reason: 'still springing back when the finger lands again');
      final g2 = await touch(tester);
      await pullTo(tester, g2, PullToSearch.threshold + 8);
      expect(find.text('Release to search'), findsOneWidget);
      await g2.up();
      await h.settle(600);
      expect(find.byType(HomeSearchBar), findsOneWidget);
    });
  });

  testWidgets('no recordings: pulling down opens search too (the top bar offers it)', (tester) async {
    await run(tester, () async {
      final h = await pumpHome(tester, scenario: 'empty');
      final g = await touch(tester);
      await pullTo(tester, g, PullToSearch.threshold + 8);
      expect(find.text('Release to search'), findsOneWidget);
      await g.up();
      await h.settle(600);
      expect(find.byType(HomeSearchBar), findsOneWidget);
    });
  });

  testWidgets('reduced motion: the cue only fades (no scale) and the haptic stays', (tester) async {
    await run(tester, () async {
      final h = await pumpHome(tester, reducedMotion: true);
      final g = await touch(tester);
      await pullTo(tester, g, 30);
      expect(cueOpacity(tester), inExclusiveRange(0, 1));
      expect(cueScale(tester), 1);
      await pullTo(tester, g, PullToSearch.threshold + 2);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Release to search'), findsOneWidget);
      expect(cueScale(tester), 1);
      expect(haptics, ['HapticFeedbackType.lightImpact']);
      await g.up();
      await h.settle(600);
      expect(find.byType(HomeSearchBar), findsOneWidget);
    });
  });

  for (final (name, dir) in const [('LTR', TextDirection.ltr), ('RTL', TextDirection.rtl)]) {
    testWidgets('2.0× text, $name, 320 dp wide: the armed cue fits without overflow', (tester) async {
      await loadAppFonts();
      final pull = PullToSearch(canStart: () => true, onOpen: () {});
      addTearDown(pull.dispose);
      tester.view.physicalSize = const Size(320 * 3, 800 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(320, 800), textScaler: TextScaler.linear(2)),
          child: Directionality(
            textDirection: dir,
            child: Scaffold(body: SizedBox(height: 200, child: PullSearchCue(pull: pull))),
          ),
        ),
      ));
      for (final (d, armed) in [(40.0, false), (PullToSearch.threshold + 10, true)]) {
        pull.distance.value = d;
        pull.armed.value = armed;
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);
        expect(find.text(armed ? 'Release to search' : 'Pull to search'), findsOneWidget);
        // The label sits on the same row as the icon, inside the screen.
        final label = tester.getRect(find.text(armed ? 'Release to search' : 'Pull to search'));
        expect(label.left, greaterThanOrEqualTo(0));
        expect(label.right, lessThanOrEqualTo(320));
      }
      pull.distance.value = 0;
      await tester.pump();
      expect(find.text('Release to search'), findsNothing);
    });
  }

  group('ring and arrow', () {
    Future<PullToSearch> pumpCue(WidgetTester tester, {bool reduce = false}) async {
      final pull = PullToSearch(canStart: () => true, onOpen: () {});
      addTearDown(pull.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
          child: child!,
        ),
        home: Scaffold(body: SizedBox(height: 200, child: PullSearchCue(pull: pull))),
      ));
      return pull;
    }

    PullCuePainter painter(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.descendant(of: find.byType(PullSearchCue), matching: find.byType(CustomPaint)))
        .map((c) => c.painter)
        .whereType<PullCuePainter>()
        .single;

    final searchIcon = find.byWidgetPredicate((w) => w is HoloIcon && w.icon == HoloIcons.search);

    Opacity iconFade(WidgetTester tester) =>
        tester.widget<Opacity>(find.ancestor(of: searchIcon, matching: find.byType(Opacity)).first);

    Transform iconScale(WidgetTester tester) =>
        tester.widget<Transform>(find.ancestor(of: searchIcon, matching: find.byType(Transform)).first);

    testWidgets('the ring fills 25 / 50 / 100 % with the pull; the arrow stretches and takes the accent',
        (tester) async {
      final pull = await pumpCue(tester);
      final p = <double, PullCuePainter>{};
      for (final f in [.25, .5, 1.0]) {
        pull.distance.value = PullToSearch.threshold * f;
        await tester.pump();
        p[f] = painter(tester);
        expect(p[f]!.progress, closeTo(f, 1e-9), reason: '$f');
        expect(find.byType(RepaintBoundary).evaluate().isNotEmpty, isTrue);
      }
      final pp = painter(tester);
      pull.distance.value = PullToSearch.threshold * .25;
      final short = pp.arrowLength;
      final muted = pp.inkColor;
      pull.distance.value = PullToSearch.threshold * .75;
      expect(pp.arrowLength, greaterThan(short));
      pull.distance.value = PullToSearch.threshold;
      expect(pp.inkColor, isNot(muted));
      expect(identical(p[.25], p[1.0]), isTrue, reason: 'one painter for the whole pull, no rebuild per frame');
    });

    testWidgets('arrow before the threshold, search icon after; pulling back reverses it', (tester) async {
      final pull = await pumpCue(tester);
      pull.distance.value = PullToSearch.threshold - 10;
      await tester.pump(const Duration(milliseconds: 400));
      expect(painter(tester).arrowOpacity, 1);
      expect(painter(tester).progress, lessThan(1));
      expect(searchIcon, findsNothing);

      pull.distance.value = PullToSearch.threshold + 4;
      pull.armed.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final mid = painter(tester);
      expect(mid.arrowTurn, isNot(0), reason: 'the arrow turns as it hands over');
      expect(iconFade(tester).opacity, inExclusiveRange(0, 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(painter(tester).arrowOpacity, 0);
      expect(painter(tester).progress, 1);
      expect(iconFade(tester).opacity, 1);
      expect(find.text('Release to search'), findsOneWidget);

      // Back below the line (the hysteresis lives in PullToSearch; here the
      // flag drops as it would there).
      pull.distance.value = PullToSearch.threshold * .6;
      pull.armed.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(painter(tester).arrowOpacity, inExclusiveRange(0, 1));
      expect(painter(tester).progress, inExclusiveRange(.6, 1), reason: 'the ring unfills smoothly');
      await tester.pump(const Duration(milliseconds: 400));
      expect(painter(tester).arrowOpacity, 1);
      expect(painter(tester).arrowTurn, 0);
      expect(painter(tester).progress, closeTo(.6, 1e-9));
      expect(searchIcon, findsNothing);
      expect(find.text('Pull to search'), findsOneWidget);
    });

    testWidgets('reduced motion: no stretch or turn, the icons crossfade, the ring still tracks the pull',
        (tester) async {
      final pull = await pumpCue(tester, reduce: true);
      pull.distance.value = PullToSearch.threshold * .25;
      await tester.pump();
      final short = painter(tester).arrowLength;
      expect(painter(tester).progress, closeTo(.25, 1e-9));
      pull.distance.value = PullToSearch.threshold * .75;
      await tester.pump();
      expect(painter(tester).arrowLength, short, reason: 'no stretch');
      expect(painter(tester).progress, closeTo(.75, 1e-9));

      pull.distance.value = PullToSearch.threshold + 4;
      pull.armed.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(painter(tester).arrowTurn, 0);
      expect(painter(tester).arrowOpacity, inExclusiveRange(0, 1));
      expect(iconFade(tester).opacity, inExclusiveRange(0, 1));
      expect(iconScale(tester).transform.entry(0, 0), 1);
      await tester.pump(const Duration(milliseconds: 400));
      expect(iconFade(tester).opacity, 1);
      expect(painter(tester).arrowTurn, 0);
    });
  });
}
