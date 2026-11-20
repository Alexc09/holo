// D26: "How to use holo" pages with live mini demos.
//
// - The tip checklist: every quick trick in the app has a tip (add new
//   tricks to HelpTrick).
// - Every page builds in light and midnight, 1.0× and 2.0× text, 320 and
//   411 dp wide, LTR and RTL, with no overflow, at several points of its loop.
// - Each demo's clock advances; only the page on screen ticks; the leaving
//   page and a backgrounded app stop.
// - Reduced motion: a still key frame with the finger's touch mark.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/tutorial/demos/demo_kit.dart';
import 'package:holo/features/tutorial/screens/tutorial_screen.dart';

import 'screens/harness.dart' show loadAppFonts;

final _themes = {for (final id in [HoloThemeId.light, HoloThemeId.midnight]) id: AppTheme.fromMode(id)};

Widget _app(
  AppDatabase db, {
  HoloThemeId theme = HoloThemeId.light,
  double textScale = 1,
  TextDirection dir = TextDirection.ltr,
  bool reduceMotion = false,
  Widget child = const TutorialScreen(),
}) {
  return ProviderScope(
    overrides: [databaseProvider.overrideWithValue(db)],
    child: MaterialApp(
      theme: _themes[theme],
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale), disableAnimations: reduceMotion),
          child: Directionality(textDirection: dir, child: child),
        ),
      ),
    ),
  );
}

Future<void> _phone(WidgetTester tester, double width, {double height = 800}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, height * 2);
  addTearDown(tester.view.reset);
}

Future<void> _teardown(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
  await tester.runAsync(db.close);
}

String? _title(WidgetTester tester) => tester.widget<Text>(find.byKey(TutorialScreen.titleKey)).data;

List<DemoLoopState> _loops(WidgetTester tester) => tester.stateList<DemoLoopState>(find.byType(DemoLoop)).toList();

Future<void> _next(WidgetTester tester) async {
  await tester.tap(find.text('Next'));
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump(const Duration(milliseconds: 800));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('tip checklist', () {
    test('every quick trick has a tip', () {
      // The 15 tricks D26 asked for, then "+ New folder" and the D33–D37
      // rows and menus (2026-11-08): hold = slide-to-pick, swipe right =
      // Rename, swipe left = Delete with Undo, the recording page ⋮. Gone:
      // the hold card (Share / Organize / Actions) and drag-to-folder by
      // hold (D35). A new gesture or trick adds a line here, a HelpTrick
      // value and a tip.
      const expected = {
        HelpTrick.record: 'Record from the Home Record pill; stop or discard',
        HelpTrick.pullToSearch: 'Pull down at the top of Home to search (D17)',
        HelpTrick.newFolderChip: 'The "+ New folder" chip at the end of the Home folder rail opens the New folder tray',
        HelpTrick.slideToPick: 'Hold a recording row: slide-to-pick menu (Select · Rename · Move · Tags · Share | Delete) (D33)',
        HelpTrick.swipeRename: 'Swipe a row right: Rename (full swipe opens the tray, short leaves the button) (D34)',
        HelpTrick.swipeDelete: 'Swipe a row left: Delete with dust and Undo, no confirm (D34/D35)',
        HelpTrick.recordingTabs: 'Summary / Transcript / Chat tabs',
        HelpTrick.tapLine: 'Tap a transcript line to play from there',
        HelpTrick.speedSlider: 'Hold the player\'s speed chip for the speed slider; slide to any speed',
        HelpTrick.moreMenu: 'The recording page ⋮ menu (D37)',
        HelpTrick.speakerPreview: 'Hold a speaker name for 5 s of their voice (D24)',
        HelpTrick.renameMerge: 'Rename speakers; the same name offers a merge (D23)',
        HelpTrick.matchSpeakers: 'Match speakers in long recordings',
        HelpTrick.chatCitations: 'Chat answers; tap a citation to jump there',
        HelpTrick.newChat: 'New chat clears, with Undo (D22)',
        HelpTrick.askAcross: 'Ask across recordings from search; pick a folder or tag; reopen from search to follow up',
        HelpTrick.holdModelPrice: 'Hold a model in a picker for its price',
        HelpTrick.holdPlaceholder: 'Hold a placeholder chip under a prompt for what it becomes; tap inserts it',
        HelpTrick.jumpButton: 'Jump to top/bottom on long transcripts and chats (D16/D21)',
        HelpTrick.costLink: r'The "$X spent ›" link in the player row (D9)',
        HelpTrick.backgroundWork: 'Background transcription + done notification',
      };
      expect(HelpTrick.values.toSet(), expected.keys.toSet(), reason: 'a trick without a checklist line, or the reverse');
      final covered = [for (final p in helpPages) for (final t in p.tips) ?t.trick];
      for (final trick in HelpTrick.values) {
        expect(covered.where((t) => t == trick).length, 1, reason: '${expected[trick]}: needs exactly one tip');
      }
    });

    test('pages: 6 to 11, each with a title and tips', () {
      expect(helpPages.length, inInclusiveRange(6, 11));
      for (final p in helpPages) {
        expect(p.title.trim(), isNotEmpty);
        expect(p.tips, isNotEmpty, reason: p.title);
        for (final t in p.tips) {
          expect(t.text.trim(), isNotEmpty, reason: '${p.title} › ${t.title}');
        }
      }
    });
  });

  group('every page builds without overflow', () {
    for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
      for (final scale in [1.0, 2.0]) {
        for (final width in [320.0, 411.0]) {
          for (final dir in TextDirection.values) {
            testWidgets('${theme.name} · $scale× · $width dp · ${dir.name}', (tester) async {
              await _phone(tester, width);
              final db = AppDatabase.forTesting(NativeDatabase.memory());
              await tester.pumpWidget(_app(db, theme: theme, textScale: scale, dir: dir));
              await tester.pump();
              for (var i = 0; i < helpPages.length; i++) {
                if (i > 0) await _next(tester);
                expect(_title(tester), helpPages[i].title);
                // Sample the loop: a full period in 400 ms steps.
                final loop = _loops(tester).single;
                final steps = (loop.widget.period.inMilliseconds / 400).ceil();
                for (var s = 0; s < steps; s++) {
                  await tester.pump(const Duration(milliseconds: 400));
                  expect(tester.takeException(), isNull, reason: '${helpPages[i].title} at ${loop.ms.round()} ms');
                }
              }
              await _teardown(tester, db);
            });
          }
        }
      }
    }
  });

  group('stage', () {
    test('a short portrait phone screen, the same for every page', () {
      expect(DemoLoop.defaultStage, const Size(360, 408));
      expect(DemoLoop.defaultStage.aspectRatio, lessThan(1), reason: 'portrait');
    });

    testWidgets('on a 384 × 823 phone each page\'s first tip stays above the footer', (tester) async {
      await loadAppFonts(); // Real line breaks (Ahem wraps much sooner).
      tester.view.devicePixelRatio = 2.8125;
      tester.view.physicalSize = const Size(384 * 2.8125, 823 * 2.8125);
      addTearDown(tester.view.reset);
      // Status bar and gesture bar, as on the emulator at 450 dpi (128 and 68 px).
      const insets = EdgeInsets.only(top: 128 / 2.8125, bottom: 68 / 2.8125);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(
        db,
        reduceMotion: true,
        child: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(padding: insets, viewPadding: insets),
            child: const TutorialScreen(),
          ),
        ),
      ));
      await tester.pump();
      for (var i = 0; i < helpPages.length; i++) {
        if (i > 0) {
          await tester.tap(find.text('Next'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        }
        final loop = _loops(tester).single;
        expect(loop.widget.stage, DemoLoop.defaultStage, reason: helpPages[i].title);
        final demo = tester.getRect(find.byType(DemoLoop));
        expect(demo.width, closeTo(344, .5));
        expect(demo.height, closeTo(344 * 408 / 360, .5));
        final tip = tester.getRect(find.text(helpPages[i].tips.first.text));
        final footer = tester.getRect(find.byType(HelpDots)).top - HoloSpace.s3;
        expect(tip.bottom, lessThanOrEqualTo(footer), reason: '${helpPages[i].title}: first tip ends at ${tip.bottom}, footer at $footer');
      }
      await _teardown(tester, db);
    });
  });

  group('motion', () {
    testWidgets('each demo advances; only the page on screen ticks', (tester) async {
      await _phone(tester, 411);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(db));
      await tester.pump();
      for (var i = 0; i < helpPages.length; i++) {
        if (i > 0) {
          // The leaving page stops while it slides out.
          await tester.tap(find.text('Next'));
          await tester.pump(const Duration(milliseconds: 40));
          expect(_loops(tester).every((l) => !l.running), isTrue, reason: 'page $i leaving');
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pump(const Duration(milliseconds: 800));
        }
        final loops = _loops(tester);
        expect(loops, hasLength(1), reason: 'only the visible page has a demo');
        final loop = loops.single;
        expect(loop.running, isTrue, reason: helpPages[i].title);
        final before = loop.ms;
        await tester.pump(const Duration(milliseconds: 300));
        expect(loop.ms, isNot(before), reason: '${helpPages[i].title} advances');
      }
      await _teardown(tester, db);
    });

    testWidgets('pauses while the app is in the background', (tester) async {
      await _phone(tester, 411);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(db));
      await tester.pump(const Duration(milliseconds: 300));
      final loop = _loops(tester).single;
      expect(loop.running, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(loop.running, isFalse);
      final at = loop.ms;
      await tester.pump(const Duration(seconds: 1));
      expect(loop.ms, at);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(loop.running, isTrue);
      await _teardown(tester, db);
    });

    testWidgets('an inactive demo holds still', (tester) async {
      await _phone(tester, 411);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(db, child: Material(child: ListView(children: [helpPages.first.demo(false)]))));
      await tester.pump(const Duration(milliseconds: 500));
      final loop = _loops(tester).single;
      expect(loop.running, isFalse);
      expect(loop.ms, 0);
      await _teardown(tester, db);
    });
  });

  group('reduced motion', () {
    testWidgets('each page shows its still key frame with the touch mark', (tester) async {
      await _phone(tester, 411);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(db, reduceMotion: true));
      await tester.pump();
      for (var i = 0; i < helpPages.length; i++) {
        if (i > 0) {
          await tester.tap(find.text('Next'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300)); // the 150 ms cross-fade
        }
        final loop = _loops(tester).single;
        expect(loop.running, isFalse, reason: helpPages[i].title);
        expect(loop.ms, closeTo(loop.widget.keyFrame, .5));
        await tester.pump(const Duration(seconds: 2));
        expect(loop.ms, closeTo(loop.widget.keyFrame, .5), reason: 'no loop under reduced motion');
        final marks = tester.widgetList<DemoFinger>(find.byType(DemoFinger)).where((f) => f.mark);
        expect(marks, isNotEmpty, reason: '${helpPages[i].title}: the key frame marks the touch point');
        expect(tester.takeException(), isNull);
      }
      await _teardown(tester, db);
    });
  });

  group('accessibility', () {
    testWidgets('each demo describes itself; the picture takes no taps', (tester) async {
      final handle = tester.ensureSemantics();
      await _phone(tester, 411);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(db, reduceMotion: true));
      await tester.pump();
      for (var i = 0; i < helpPages.length; i++) {
        if (i > 0) {
          await tester.tap(find.text('Next'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300)); // the 150 ms cross-fade
        }
        final loop = _loops(tester).single;
        expect(loop.widget.semanticsLabel, startsWith('Animation: '));
        expect(find.bySemanticsLabel(loop.widget.semanticsLabel), findsOneWidget, reason: helpPages[i].title);
        final ignore = find.descendant(of: find.byType(DemoLoop), matching: find.byType(IgnorePointer));
        expect(tester.widgetList<IgnorePointer>(ignore).any((w) => w.ignoring), isTrue);
      }
      handle.dispose();
      await _teardown(tester, db);
    });
  });
}
