// D3 notes 1–6 (HANDOFF §6.16): after a speaker's voice is saved from the
// transcript, holo asks "Rename Speaker B to Sarah?" instead of renaming at
// once. [AfterVoiceSave] runs every answer on an in-memory database; the two
// dialogs are checked with their real wording and buttons.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/full_screen_overlay.dart' show HoloPressable;
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/features/transcription/screens/after_voice_save.dart';
import 'package:holo/features/transcription/screens/recording_actions.dart';
import 'package:holo/features/transcription/services/rename_after_voice_save.dart';
import 'package:holo/features/voices/models/voice_matches.dart';
import 'package:holo/features/voices/widgets/add_clip_flow.dart' show AddClipResult;

import 'support/app_harness.dart';
import 'support/seed.dart';

const _rid = 'r-vs';
const _tid = 't-vs';

typedef _Toast = (String message, String? sub);

void main() {
  group('AfterVoiceSave', () {
    late AppDatabase db;
    late List<String> clipUndos;
    late List<_Toast> toasts;
    late List<Future<void> Function()?> undos;
    late List<String> asked;

    setUp(() {
      db = memoryDb();
      clipUndos = [];
      toasts = [];
      undos = [];
      asked = [];
    });
    tearDown(() => db.close());

    Future<void> seed(List<SeedLine> lines, {VoiceMatches? matches}) async {
      await seedRecording(db, _rid, title: 'Launch chat');
      await seedTranscript(db, _rid, id: _tid, lines: lines);
      if (matches != null) await db.saveVoiceMatches(_tid, matches.encode());
    }

    AddClipResult saved(String name, {bool newPerson = false}) => AddClipResult(
          profileId: 'p-$name',
          profileName: name,
          clipId: 'c1',
          newPerson: newPerson,
          undo: () async => clipUndos.add(name),
        );

    Future<void> run(
      AddClipResult result, {
      String speakerId = 'B',
      bool rename = false,
      SamePersonAnswer? samePerson,
    }) async {
      await AfterVoiceSave(
        actions: RecordingActions(db, _rid, invalidate: (_) {}),
        transcript: (await db.getTranscriptForRecording(_rid))!,
        askRename: (SpeakerRenameOffer o) async {
          asked.add('Rename ${o.shownAs} to ${o.to}?');
          return rename;
        },
        askSamePerson: ({required was, required into}) async {
          asked.add('Same person? $was → $into');
          return samePerson;
        },
        toast: (message, {sub, undo}) {
          toasts.add((message, sub));
          undos.add(undo);
        },
        stillOpen: () => true,
      ).run(speakerId, result);
    }

    Future<List<(String, String)>> rows() async => [for (final s in await db.getSegments(_tid)) (s.speakerId, s.speakerLabel)];

    const twoSpeakers = <SeedLine>[
      ('A', 'Emily', 0, 4000, 'Hi all.'),
      ('B', 'B', 4500, 8000, 'Morning.'),
      ('B', 'B', 8500, 12000, 'May 12 works for QA.'),
    ];

    test('Rename: every Speaker B line reads Sarah; the toast says both; Undo takes back only the rename and the mark',
        () async {
      // B carries a voice-profile mark (a match to Mike) that the rename drops.
      await seed(twoSpeakers, matches: const VoiceMatches(matched: {'B': VoiceMatch(profileId: 'p-mike', name: 'Mike')}));
      await run(saved('Sarah'), rename: true);

      expect(asked, ['Rename Speaker B to Sarah?']);
      expect(await rows(), [('A', 'Emily'), ('B', 'Sarah'), ('B', 'Sarah')]);
      expect(toasts, [('Speaker B is now Sarah', 'Clip saved to Sarah')]);
      expect(VoiceMatches.decode((await db.getTranscriptForRecording(_rid))!.voiceMatches).isMatched('B'), isFalse);

      await undos.single!();
      expect(await rows(), [('A', 'Emily'), ('B', 'B'), ('B', 'B')]);
      expect(VoiceMatches.decode((await db.getTranscriptForRecording(_rid))!.voiceMatches).matched['B']?.name, 'Mike');
      expect(clipUndos, isEmpty, reason: 'the clip stays');
    });

    test('Rename for a new person: the second line is “Sarah saved”', () async {
      await seed(twoSpeakers);
      await run(saved('Sarah', newPerson: true), rename: true);
      expect(toasts, [('Speaker B is now Sarah', 'Sarah saved')]);
    });

    test('Keep Speaker B (or the dialog closed): nothing renamed, “Clip saved to Sarah”, Undo removes the clip', () async {
      await seed(twoSpeakers);
      await run(saved('Sarah'), rename: false);

      expect(asked, ['Rename Speaker B to Sarah?']);
      expect(await rows(), [('A', 'Emily'), ('B', 'B'), ('B', 'B')]);
      expect(toasts, [('Clip saved to Sarah', null)]);
      await undos.single!();
      expect(clipUndos, ['Sarah']);
    });

    test('Keep: the saved toast carries the flow’s usage line', () async {
      await seed(twoSpeakers);
      final withUse = AddClipResult(
        profileId: 'p-Sarah',
        profileName: 'Sarah',
        clipId: 'c1',
        newPerson: false,
        undo: () async {},
        sub: '3 clips · 22 s of 30 s',
      );
      await run(withUse);
      expect(toasts, [('Clip saved to Sarah', '3 clips · 22 s of 30 s')]);
    });

    test('Keep for a new person: “Sarah saved”, Undo takes the person back out', () async {
      await seed(twoSpeakers);
      await run(saved('Sarah', newPerson: true), rename: false);
      expect(toasts, [('Sarah saved', null)]);
      await undos.single!();
      expect(clipUndos, ['Sarah']);
    });

    test('already called that (any case): no question, just the saved toast', () async {
      await seed(const [('A', 'Emily', 0, 4000, 'Hi all.'), ('B', 'sarah', 4500, 8000, 'Morning.')]);
      await run(saved(' Sarah '), rename: true);

      expect(asked, isEmpty);
      expect(await rows(), [('A', 'Emily'), ('B', 'sarah')]);
      expect(toasts, [('Clip saved to Sarah', null)]);
      await undos.single!();
      expect(clipUndos, [' Sarah ']);
    });

    const withSarah = <SeedLine>[
      ('A', 'Sarah', 0, 4000, 'Hi all.'),
      ('B', 'B', 4500, 8000, 'Morning.'),
      ('A', 'Sarah', 8500, 12000, 'So about the launch.'),
    ];

    test('another speaker is already Sarah → Same person? › Merge: one Sarah, “Clip saved to Sarah”; Undo: the merge only',
        () async {
      await seed(withSarah);
      await run(saved('Sarah'), rename: true, samePerson: SamePersonAnswer.merge);

      expect(asked, ['Rename Speaker B to Sarah?', 'Same person? Speaker B → Sarah']);
      expect((await rows()).map((r) => r.$1).toSet(), {'A'});
      expect(toasts, [('Speaker B merged into Sarah', 'Clip saved to Sarah')]);

      await undos.single!();
      expect(await rows(), [('A', 'Sarah'), ('B', 'B'), ('A', 'Sarah')]);
      expect(clipUndos, isEmpty, reason: 'the clip stays');
    });

    test('Same person? › Keep separate: renamed as above', () async {
      await seed(withSarah);
      await run(saved('Sarah'), rename: true, samePerson: SamePersonAnswer.keepSeparate);

      expect(await rows(), [('A', 'Sarah'), ('B', 'Sarah'), ('A', 'Sarah')]);
      expect(toasts, [('Speaker B is now Sarah', 'Clip saved to Sarah')]);
      await undos.single!();
      expect(await rows(), [('A', 'Sarah'), ('B', 'B'), ('A', 'Sarah')]);
      expect(clipUndos, isEmpty);
    });

    test('Same person? closed without an answer: nothing renamed, just the saved toast', () async {
      await seed(withSarah);
      await run(saved('Sarah'), rename: true);

      expect(await rows(), [('A', 'Sarah'), ('B', 'B'), ('A', 'Sarah')]);
      expect(toasts, [('Clip saved to Sarah', null)]);
      await undos.single!();
      expect(clipUndos, ['Sarah']);
    });

    test('the page closed while the question was up: nothing renamed, no toast', () async {
      await seed(twoSpeakers);
      var open = true;
      await AfterVoiceSave(
        actions: RecordingActions(db, _rid, invalidate: (_) {}),
        transcript: (await db.getTranscriptForRecording(_rid))!,
        askRename: (_) async {
          open = false;
          return true;
        },
        askSamePerson: ({required was, required into}) async => null,
        toast: (message, {sub, undo}) => toasts.add((message, sub)),
        stillOpen: () => open,
      ).run('B', saved('Sarah'));
      expect(await rows(), [('A', 'Emily'), ('B', 'B'), ('B', 'B')]);
      expect(toasts, isEmpty);
    });
  });

  group('the dialogs', () {
    late BuildContext ctx;

    Future<void> pumpPage(WidgetTester tester) => tester.pumpWidget(MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Builder(builder: (c) {
            ctx = c;
            return const Scaffold(body: SizedBox.expand());
          }),
        ));

    const offer = SpeakerRenameOffer(speakerId: 'B', fromLabel: 'B', shownAs: 'Speaker B', to: 'Sarah');

    Future<bool?> askRename(WidgetTester tester, Future<void> Function() answer) async {
      await pumpPage(tester);
      bool? r;
      askRenameAfterVoiceSave(ctx, offer).then((v) => r = v);
      await tester.pumpAndSettle();
      await answer();
      await tester.pumpAndSettle();
      return r;
    }

    testWidgets('“Rename Speaker B to Sarah?”: its wording, pencil, Keep Speaker B and Rename', (tester) async {
      await pumpPage(tester);
      askRenameAfterVoiceSave(ctx, offer);
      await tester.pumpAndSettle();
      expect(find.text('Rename Speaker B to Sarah?'), findsOneWidget);
      expect(find.text('Every Speaker B line in this transcript will show as Sarah.'), findsOneWidget);
      expect(find.text('Keep Speaker B'), findsOneWidget);
      expect(find.text('Rename'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is HoloIcon && w.icon == HoloIcons.edit), findsOneWidget);
    });

    testWidgets('fits at 320 dp, text scale 2.0 and right-to-left; buttons at least 48 dp tall', (tester) async {
      phoneWidth(tester, 320);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        // Above the Navigator, so the dialog's route gets them too.
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(2)),
          child: Directionality(textDirection: TextDirection.rtl, child: child!),
        ),
        home: Builder(builder: (c) {
          ctx = c;
          return const Scaffold(body: SizedBox.expand());
        }),
      ));
      askRenameAfterVoiceSave(ctx, offer);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final label in ['Keep Speaker B', 'Rename']) {
        expect(tester.getSize(find.ancestor(of: find.text(label), matching: find.byType(HoloPressable)).first).height,
            greaterThanOrEqualTo(48));
      }
    });

    testWidgets('Rename → true', (tester) async {
      expect(await askRename(tester, () => tester.tap(find.text('Rename'))), isTrue);
    });

    testWidgets('Keep Speaker B → false', (tester) async {
      expect(await askRename(tester, () => tester.tap(find.text('Keep Speaker B'))), isFalse);
    });

    testWidgets('closed without answering (scrim, Back) → false, as Keep', (tester) async {
      expect(await askRename(tester, () => tester.tapAt(const Offset(5, 5))), isFalse);
      expect(await askRename(tester, () async => tester.binding.handlePopRoute()), isFalse);
    });

    Future<SamePersonAnswer?> askSame(WidgetTester tester, Future<void> Function() answer) async {
      await pumpPage(tester);
      SamePersonAnswer? r;
      var done = false;
      askSamePerson(ctx, was: 'Speaker B', into: 'Sarah').then((v) {
        r = v;
        done = true;
      });
      await tester.pumpAndSettle();
      expect(find.text('Same person?'), findsOneWidget);
      expect(find.text('“Sarah” is already a speaker here. Merge Speaker B into Sarah so the transcript shows one person?'),
          findsOneWidget);
      await answer();
      await tester.pumpAndSettle();
      expect(done, isTrue);
      return r;
    }

    testWidgets('Same person?: Merge, Keep separate, and closed without an answer (null)', (tester) async {
      expect(await askSame(tester, () => tester.tap(find.text('Merge'))), SamePersonAnswer.merge);
      expect(await askSame(tester, () => tester.tap(find.text('Keep separate'))), SamePersonAnswer.keepSeparate);
      expect(await askSame(tester, () => tester.tapAt(const Offset(5, 5))), isNull);
      expect(await askSame(tester, () async => tester.binding.handlePopRoute()), isNull);
    });
  });
}
