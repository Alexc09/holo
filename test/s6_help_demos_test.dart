// D26: "How to use holo" pages with live mini demos.
//
// - The tip checklist: every quick trick in the app has a tip (add new
//   tricks to HelpTrick).
// - Every page builds in light and midnight, 1.0× and 2.0× text, 320 and
//   411 dp wide, LTR and RTL, with no overflow, at several points of its loop.
// - Each demo's clock advances; only the page on screen ticks; the leaving
//   page and a backgrounded app stop.
// - Reduced motion: a still key frame with the finger's touch mark.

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
import 'package:holo/features/settings/widgets/settings_kit.dart' show HoloButton;
import 'package:holo/core/widgets/confirm_dialog.dart';
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/features/transcription/screens/recording_select_bar.dart';
import 'package:holo/features/transcription/widgets/transcript_states.dart' show HoloPrimaryButton;
import 'package:holo/features/transcription/widgets/transcript_tab.dart' show SpeakerChip;
import 'package:holo/features/tutorial/demos/demo_kit.dart';
import 'package:holo/features/tutorial/demos/name_speakers_demo.dart';
import 'package:holo/features/tutorial/demos/voice_profiles_demo.dart';
import 'package:holo/features/tutorial/pictures/how_it_knows_picture.dart';
import 'package:holo/features/tutorial/screens/tutorial_screen.dart';
import 'package:holo/features/voices/widgets/voice_trimmer.dart';
import 'package:holo/features/voices/widgets/who_is_in.dart' show WhoIsInBody;

import 'support/app_harness.dart';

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

/// The pager's Next (a demo may show its own Next button, e.g. Voice
/// profiles' trimmer).
final _nextButton = find.widgetWithText(HoloButton, 'Next');

Future<void> _next(WidgetTester tester) async {
  await tester.tap(_nextButton);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump(const Duration(milliseconds: 800));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
        HelpTrick.saveVoice: 'Save a speaker\'s voice to a voice profile from a transcript; holo asks to rename the speaker, with Undo (D1, D3)',
        HelpTrick.whoIsIn: 'Pick who\'s in a recording before transcribing; matching speakers get the name (D1)',
        HelpTrick.chatCitations: 'Chat answers; tap a citation to jump there',
        HelpTrick.newChat: 'New chat clears, with Undo (D22)',
        HelpTrick.askAcross: 'Ask across recordings from search; pick a folder or tag; reopen from search to follow up',
        HelpTrick.holdModelPrice: 'Hold a model in a picker for its price',
        HelpTrick.holdPlaceholder: 'Hold a placeholder chip under a prompt for what it becomes; tap inserts it',
        HelpTrick.jumpButton: 'Jump to top/bottom on long transcripts and chats (D16/D21)',
        HelpTrick.costLink: r'The "$X spent ›" link in the player row (D9)',
        HelpTrick.backgroundWork: 'Background transcription + done notification',
        HelpTrick.holdTranscribe: 'Hold Transcribe or Transcribe again: Transcribe with… lists every speech model; the pick becomes the default (1.1.8)',
      };
      expect(HelpTrick.values.toSet(), expected.keys.toSet(), reason: 'a trick without a checklist line, or the reverse');
      // D1: Voice profiles right after Speakers (pages 7 and 8 of 14 since
      // On this phone became page 2, 1.1.8), then
      // Name speakers.
      final titles = helpPages.map((p) => p.title).toList();
      expect(titles.indexOf('Voice profiles'), titles.indexOf('Speakers') + 1);
      expect(titles.indexOf('Name speakers'), titles.indexOf('Voice profiles') + 1);
      final covered = [for (final p in helpPages) for (final t in p.tips) ?t.trick];
      for (final trick in HelpTrick.values) {
        expect(covered.where((t) => t == trick).length, 1, reason: '${expected[trick]}: needs exactly one tip');
      }
    });

    test('pages: 6 to 14, each with a title and tips', () {
      expect(helpPages.length, inInclusiveRange(6, 14));
      for (final p in helpPages) {
        expect(p.title.trim(), isNotEmpty);
        expect(p.tips, isNotEmpty, reason: p.title);
        for (final t in p.tips) {
          expect(t.text.trim(), isNotEmpty, reason: '${p.title} › ${t.title}');
        }
      }
    });
  });

  // 2026-11-21: Voice profiles was one page of 9 long tips; now two short
  // pages (making profiles, then naming speakers with them).
  test('the voice pages and On this phone stay short: at most 5 tips, each at most 40 words', () {
    for (final title in ['On this phone', 'Voice profiles', 'Name speakers']) {
      final page = helpPages.firstWhere((p) => p.title == title);
      expect(page.tips.length, lessThanOrEqualTo(5), reason: title);
      for (final t in page.tips) {
        expect(t.text.split(RegExp(r'\s+')).where((w) => w != '›').length, lessThanOrEqualTo(40), reason: '$title › ${t.title}');
      }
    }
  });

  group('every page builds without overflow', () {
    for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
      for (final scale in [1.0, 2.0]) {
        for (final width in [320.0, 411.0]) {
          for (final dir in TextDirection.values) {
            testWidgets('${theme.name} · $scale× · $width dp · ${dir.name}', (tester) async {
              await _phone(tester, width);
              final db = memoryDb();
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
      final db = memoryDb();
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
          await tester.tap(_nextButton);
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
      final db = memoryDb();
      await tester.pumpWidget(_app(db));
      await tester.pump();
      for (var i = 0; i < helpPages.length; i++) {
        if (i > 0) {
          // The leaving page stops while it slides out.
          await tester.tap(_nextButton);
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
      final db = memoryDb();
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
      final db = memoryDb();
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
      final db = memoryDb();
      await tester.pumpWidget(_app(db, reduceMotion: true));
      await tester.pump();
      for (var i = 0; i < helpPages.length; i++) {
        if (i > 0) {
          await tester.tap(_nextButton);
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
      final db = memoryDb();
      await tester.pumpWidget(_app(db, reduceMotion: true));
      await tester.pump();
      for (var i = 0; i < helpPages.length; i++) {
        if (i > 0) {
          await tester.tap(_nextButton);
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

  // QA1 (2026-11-21): the Voice profiles demo drew a one-handle stand-in
  // trimmer reading "10 s" mid-drag while its alt text said "8 seconds".
  // D3: every real step, from select mode to the rename question.
  group('voice profiles demo', () {
    testWidgets('select two lines, the real trimmer (17.0 s → 8.0 s), Save to Sarah, then “Rename Speaker B to Sarah?”, as its alt text says',
        (tester) async {
      await _phone(tester, 411);
      final db = memoryDb();
      await tester.pumpWidget(_app(db, child: const Scaffold(body: VoiceProfilesDemo())));
      await tester.pump();
      RecordingSelectBar bar() => tester.widget<RecordingSelectBar>(find.byType(RecordingSelectBar));
      await tester.pump(const Duration(milliseconds: 1500)); // 1500: held, select mode
      expect(bar().count, 1);
      expect(bar().clipFrom, 'Speaker B');
      expect(find.text('From Speaker B'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1000)); // 2500: the second line
      expect(bar().count, 2);

      await tester.pump(const Duration(milliseconds: 1100)); // 3600: the tray is up, before the drag
      expect(find.byType(VoiceTrimmer), findsOneWidget);
      TrimWindow window() => tester.widget<VoiceTrimmer>(find.byType(VoiceTrimmer)).window;
      expect(window().lengthMs, 17000);
      expect(find.text('17.0 s'), findsOneWidget);
      expect(find.text('Speaker B · 2 passages · 0:17. Drag the handles to keep the clearest part.'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1200)); // 4800: after the drag
      expect(window().startMs, 0, reason: 'the start handle stays');
      expect(window().endMs, 8000, reason: 'the end handle came in');
      expect(find.text('8.0 s'), findsOneWidget);
      expect(VoiceProfilesDemo.semantics, contains('from 17.0 s to 8.0 s'));

      // Save to, as the real step: the sub, the radio rows, Back / Save; Save
      // turns on once Sarah is picked, then the finger taps it.
      HoloPrimaryButton save() => tester.widget<HoloPrimaryButton>(find.widgetWithText(HoloPrimaryButton, 'Save'));
      await tester.pump(const Duration(milliseconds: 900)); // 5700: Save to, nothing picked
      expect(find.text('Save to'), findsOneWidget);
      expect(find.text('Whose voice is this 8 s clip?'), findsOneWidget);
      for (final t in ['New person', 'Sarah', '14 s left', 'Mike', '18 s left', 'Back']) {
        expect(find.descendant(of: find.byType(DemoTray), matching: find.text(t)), findsOneWidget, reason: t);
      }
      expect(save().enabled, isFalse);
      await tester.pump(const Duration(milliseconds: 500)); // 6200: Sarah picked
      expect(save().enabled, isTrue);

      // The rename question (D3.1), then every line reads Sarah.
      await tester.pump(const Duration(milliseconds: 1600)); // 7800: saved, the dialog is up
      expect(find.byType(RecordingSelectBar), findsNothing, reason: 'select mode ended');
      final dialog = tester.widget<ConfirmDialog>(find.byType(ConfirmDialog));
      expect(
        (dialog.title, dialog.message, dialog.cancelLabel, dialog.confirmLabel, dialog.icon),
        ('Rename Speaker B to Sarah?', 'Every Speaker B line in this transcript will show as Sarah.', 'Keep Speaker B', 'Rename', HoloIcons.edit),
      );
      expect(find.text('Speaker B'), findsWidgets);
      await tester.pump(const Duration(milliseconds: 1700)); // 9500: renamed
      expect(find.text('Speaker B is now Sarah'), findsOneWidget);
      expect(find.text('Clip saved to Sarah'), findsOneWidget);
      expect(find.text('Speaker B'), findsNothing);
      expect(VoiceProfilesDemo.semantics, contains('Rename Speaker B to Sarah?'));
      expect(VoiceProfilesDemo.semantics, contains('picks Sarah, who has 14 s left, and taps Save'));
      await _teardown(tester, db);
    });
  });

  group('name speakers demo', () {
    testWidgets('hold Transcribe → Transcribe with… → Any known speakers? (the real body, Gemini’s cost line and Why?) → Stop transcribing → the named transcript, as its alt text says',
        (tester) async {
      await _phone(tester, 411);
      final db = memoryDb();
      await tester.pumpWidget(_app(db, child: const Scaffold(body: NameSpeakersDemo())));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500)); // the untranscribed recording
      expect(find.text('Not transcribed yet'), findsOneWidget);
      expect(find.textContaining('Gemini 3.5 Transcribe'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1300)); // 1800: the hold opened the menu
      await tester.pump();
      expect(find.text('Transcribe with…'), findsOneWidget);
      expect(find.text('Also becomes the default in Settings › Models & defaults.'), findsOneWidget);

      WhoIsInBody body() => tester.widget<WhoIsInBody>(find.byType(WhoIsInBody));
      const sentence = 'Asks Gemini Flash who’s speaking in each piece';
      await tester.pump(const Duration(milliseconds: 1400)); // 3200: the tray is up, nobody picked
      expect(find.text('Transcribe with…'), findsNothing);
      expect(find.text('Any known speakers?'), findsOneWidget);
      expect(body().picked, isEmpty);
      expect(find.text('$sentence.'), findsOneWidget);
      expect(find.text('Why?'), findsOneWidget);
      for (final t in ['Sarah', 'Mike', 'Emily', 'Nobody I’ve saved', 'Transcribe']) {
        expect(find.descendant(of: find.byType(DemoTray), matching: find.text(t)), findsOneWidget, reason: t);
      }
      await tester.pump(const Duration(milliseconds: 1600)); // 4800: Sarah and Mike ticked
      expect(body().picked, {'sarah', 'mike'});
      expect(find.textContaining(RegExp('^$sentence · about \\\$[0-9.]+ more\$')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1400)); // 6200: transcribing
      expect(find.text('Stop transcribing'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1800)); // 8000: transcribed
      expect(find.text('Stop transcribing'), findsNothing);
      expect(find.text('Matched from voice profiles · wrong? Rename or merge'), findsOneWidget);
      expect(tester.widgetList<SpeakerChip>(find.byType(SpeakerChip)).map((c) => c.matchedFrom).toList(), ['Mike', 'Sarah']);
      // Not the hidden tray's line ("…they stay Speaker A, B and so on").
      expect(find.textContaining(RegExp('^Speaker ')), findsNothing);
      expect(NameSpeakersDemo.semantics, contains('ticks Sarah and Mike'));
      await _teardown(tester, db);
    });
  });
  // D3: the still under Name speakers › “How it knows who’s who”.
  group('how it knows picture', () {
    test('only that tip has it', () {
      final tips = [for (final p in helpPages) for (final t in p.tips) if (t.picture != null) '${p.title} › ${t.title}'];
      expect(tips, ['Name speakers › How it knows who’s who']);
    });

    for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
      for (final dir in TextDirection.values) {
        testWidgets('${theme.name} · ${dir.name}: fits a 280 dp tip column at 2.0× text, and describes itself', (tester) async {
          final handle = tester.ensureSemantics();
          await _phone(tester, 320);
          final db = memoryDb();
          await tester.pumpWidget(_app(
            db,
            theme: theme,
            textScale: 2,
            dir: dir,
            child: const Scaffold(body: Center(child: SizedBox(width: 280, child: HowItKnowsPicture()))),
          ));
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(find.bySemanticsLabel(HowItKnowsPicture.semantics), findsOneWidget);
          for (final t in ['Sarah', 'Mike', 'Recording', 'AI listens', 'Speaker A']) {
            expect(find.text(t), findsWidgets, reason: t);
          }
          expect(HowItKnowsPicture.semantics, isNot(contains('Gemini')), reason: 'no model names');
          handle.dispose();
          await _teardown(tester, db);
        });
      }
    }

    testWidgets('sits right under its tip on the Name speakers page', (tester) async {
      await _phone(tester, 411, height: 2400);
      final db = memoryDb();
      await tester.pumpWidget(_app(db, reduceMotion: true));
      await tester.pump();
      while (_title(tester) != 'Name speakers') {
        await tester.tap(_nextButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }
      final tip = tester.getRect(find.textContaining('holo sends a short clip of each person you ticked'));
      final picture = tester.getRect(find.byType(HowItKnowsPicture));
      final next = tester.getRect(find.text('When holo isn’t sure'));
      expect(picture.top, greaterThan(tip.bottom));
      expect(picture.bottom, lessThan(next.top));
      await _teardown(tester, db);
    });
  });
}
