import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/features/transcription/services/speaker_linker.dart';
import 'package:holo/features/transcription/services/speaker_match_service.dart';
import 'package:holo/features/transcription/widgets/match_speakers_tray.dart';
import 'package:holo/features/transcription/widgets/recording_trays.dart';

const tid = 't1';

/// Two parts. Part 0 (0–20 s): A, B. Part 1 (from 30 s): A, B and a new C.
/// The join at 30 s was uncertain; C could be someone already heard.
SpeakerLinks links0() => const SpeakerLinks(
      source: 'llm',
      boundaries: [
        BoundaryLink(
          chunkIndex: 1,
          startSec: 30,
          mapping: {'A': 'A', 'B': 'B'},
          newSpeakers: ['C'],
          confidence: 0.5,
          uncertain: true,
          evidence: 'Both parts mention the budget.',
          source: 'llm',
        ),
      ],
      speakers: ['A', 'B', 'C'],
      unlinked: ['C'],
    );

Future<AppDatabase> makeDb() async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  await db.insertRecording(RecordingsCompanion.insert(id: 'r1', title: 'R', audioFilePath: '/a.m4a'));
  await db.insertTranscript(
    TranscriptsCompanion.insert(id: tid, recordingId: 'r1', fullText: 'x', speakerLinks: Value(links0().encode())),
  );
  final rows = <(String, String, int)>[('A', 'Ann', 0), ('B', 'Ben', 10), ('A', 'Ann', 30), ('B', 'Ben', 40), ('C', 'C', 50)];
  await db.insertSegments([
    for (final (i, (id, label, start)) in rows.indexed)
      TranscriptSegmentsCompanion.insert(
        transcriptId: tid,
        speakerId: id,
        speakerLabel: label,
        startMs: start * 1000,
        endMs: (start + 10) * 1000,
        segmentText: 'line $i',
        orderIndex: i,
      ),
  ]);
  return db;
}

Future<List<String>> ids(AppDatabase db) async => (await db.getSegments(tid)).map((s) => s.speakerId).toList();
Future<List<String>> labels(AppDatabase db) async => (await db.getSegments(tid)).map((s) => s.speakerLabel).toList();
Future<SpeakerLinks?> stored(AppDatabase db) async => SpeakerLinks.decode((await db.getTranscriptForRecording('r1'))!.speakerLinks);

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  group('SpeakerMatchService', () {
    late AppDatabase db;
    late SpeakerMatchService service;
    setUp(() async {
      db = await makeDb();
      service = SpeakerMatchService(db, tid);
    });
    tearDown(() => db.close());

    test('of() reads the stored links', () async {
      final t = (await db.getTranscriptForRecording('r1'))!;
      expect(SpeakerMatchService.of(t)!.hasUncertain, isTrue);
    });

    test('Looks right: the join is confirmed and saved; segments untouched', () async {
      final next = await service.confirm(links0(), 1);
      expect(next.uncertainBoundaries, isEmpty);
      expect(next.unlinked, ['C']); // still a merge candidate
      expect((await stored(db))!.userActions.last, {'type': 'confirm', 'chunk': 1});
      expect(await ids(db), ['A', 'B', 'A', 'B', 'C']);
    });

    test('Swap A ↔ B from the join on, saved, undo puts both back', () async {
      final r = await service.swap(links0(), links0().boundaries.first, a: 'A', b: 'B');
      expect(await ids(db), ['A', 'B', 'B', 'A', 'C']);
      expect(await labels(db), ['Ann', 'Ben', 'Ben', 'Ann', 'C']);
      expect(r.links.uncertainBoundaries, isEmpty);
      expect((await stored(db))!.userActions.last, {'type': 'swap', 'chunk': 1, 'a': 'A', 'b': 'B'});
      await r.undo!();
      expect(await ids(db), ['A', 'B', 'A', 'B', 'C']);
      expect(await labels(db), ['Ann', 'Ben', 'Ann', 'Ben', 'C']);
      expect((await stored(db))!.hasUncertain, isTrue);
    });

    test('Same person as Ann: C folds into A with A’s label; undo restores', () async {
      final r = await service.merge(links0(), from: 'C', to: 'A');
      expect(await ids(db), ['A', 'B', 'A', 'B', 'A']);
      expect(await labels(db), ['Ann', 'Ben', 'Ann', 'Ben', 'Ann']);
      expect(r.links.unlinked, isEmpty);
      expect(r.links.speakers, ['A', 'B']);
      expect((await stored(db))!.speakers, ['A', 'B']);
      await r.undo!();
      expect(await ids(db), ['A', 'B', 'A', 'B', 'C']);
      expect((await stored(db))!.unlinked, ['C']);
    });

    test('Keep separate: C stays, no longer a candidate', () async {
      final next = await service.keep(links0(), 'C');
      expect(next.unlinked, isEmpty);
      expect(next.speakers, ['A', 'B', 'C']);
      expect((await stored(db))!.userActions.last, {'type': 'keep', 'label': 'C'});
    });
  });

  group('Match speakers tray', () {
    late AppDatabase db;
    setUp(() async => db = await makeDb());
    tearDown(() => db.close());

    final changes = <SpeakerLinks>[];
    final toasts = <String>[];
    Future<void> Function()? lastUndo;
    final played = <(int, int)>[];
    var stops = 0;

    Future<void> open(WidgetTester tester) async {
      played.clear();
      stops = 0;
      changes.clear();
      toasts.clear();
      lastUndo = null;
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Builder(
            builder: (c) {
              ctx = c;
              return const Scaffold(body: SizedBox.expand());
            },
          ),
        ),
      );
      // ignore: unawaited_futures
      showMatchSpeakersTray(
        ctx,
        links: links0(),
        names: const {'A': 'Ann', 'B': 'Ben', 'C': 'C'},
        colorFor: (_) => Colors.blue,
        service: SpeakerMatchService(db, tid),
        onChanged: changes.add,
        toast: (m, {sub, undo}) {
          toasts.add(m);
          lastUndo = undo;
        },
        segments: await db.getSegments(tid),
        playSnippet: (start, end) async {
          played.add((start, end));
          return const Duration(seconds: 2);
        },
        stopSnippet: () => stops++,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lists the uncertain join and the unlinked speaker with the design copy', (tester) async {
      await open(tester);
      expect(find.text('Match speakers'), findsOneWidget);
      expect(find.text('After 0:30, is this still Ann?'), findsOneWidget);
      expect(find.text('Both parts mention the budget.'), findsOneWidget);
      expect(find.text('Same person'), findsOneWidget);
      expect(find.text('Swap names'), findsOneWidget);
      // The evidence: Ann's last line before the join and first line after.
      expect(find.text('Before · Ann · 0:00'), findsOneWidget);
      expect(find.text('“line 0”'), findsOneWidget);
      expect(find.text('After · Ann · 0:30'), findsOneWidget);
      expect(find.text('“line 2”'), findsOneWidget);
      expect(find.text('Is Speaker C the same person as …?'), findsOneWidget);
      expect(find.bySemanticsLabel('Same person as Ann'), findsOneWidget);
      expect(find.bySemanticsLabel('Same person as Ben'), findsOneWidget);
      expect(find.text('Keep separate'), findsOneWidget);
    });

    testWidgets('Same person then Keep separate: rows go, "All speakers matched" shows, links saved', (tester) async {
      await open(tester);
      await tester.tap(find.text('Same person'));
      await tester.pumpAndSettle();
      expect(find.text('After 0:30, is this still Ann?'), findsNothing);
      expect(changes.last.uncertainBoundaries, isEmpty);
      await tester.tap(find.text('Keep separate'));
      await tester.pumpAndSettle();
      expect(find.text('All speakers matched'), findsOneWidget);
      expect((await stored(db))!.hasUncertain, isFalse);
      expect(toasts, isEmpty); // nothing to undo
    });

    testWidgets('Same person as Ann merges C, toasts with Undo; Undo puts it back', (tester) async {
      await open(tester);
      await tester.tap(find.bySemanticsLabel('Same person as Ann'));
      await tester.pumpAndSettle();
      expect(await ids(db), ['A', 'B', 'A', 'B', 'A']);
      expect(toasts, ['Speaker C merged into Ann']); // an unnamed speaker reads as in the app (QA core #10)
      expect(find.text('Is Speaker C the same person as …?'), findsNothing);
      await lastUndo!();
      await tester.pumpAndSettle();
      expect(await ids(db), ['A', 'B', 'A', 'B', 'C']);
      expect(changes.last.unlinked, ['C']);
      expect(find.text('Is Speaker C the same person as …?'), findsOneWidget);
    });

    testWidgets('▶ next to a line plays that line (capped), tap again stops; answers are equal buttons', (tester) async {
      await open(tester);
      final plays = find.bySemanticsLabel('Play this line');
      expect(plays, findsNWidgets(2));
      await tester.tap(plays.last); // after the join: line 2, 30–40 s
      await tester.pump();
      expect(played, [(30000, 40000)]);
      expect(find.bySemanticsLabel('Stop'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Stop'));
      await tester.pump();
      expect(stops, 1);
      await tester.tap(find.bySemanticsLabel('Play this line').first);
      await tester.pump(const Duration(seconds: 3)); // ends on its own
      expect(find.bySemanticsLabel('Stop'), findsNothing);
      // Same size, side by side, no check mark pre-selecting either.
      final same = tester.getRect(find.bySemanticsLabel('Same person: keep Ann after 0:30'));
      final swap = tester.getRect(find.bySemanticsLabel('Swap Ann and Ben after 0:30'));
      expect(same.size, swap.size);
      expect(same.top, swap.top);
      expect(find.descendant(of: find.bySemanticsLabel('Same person: keep Ann after 0:30'), matching: find.byType(HoloIcon)),
          findsNothing);
    });

    testWidgets('Swap rewrites from the join on and toasts with Undo', (tester) async {
      await open(tester);
      await tester.tap(find.text('Swap names'));
      await tester.pumpAndSettle();
      expect(await ids(db), ['A', 'B', 'B', 'A', 'C']);
      expect(toasts, ['Ann and Ben swapped']);
      expect(lastUndo, isNotNull);
    });
  });

  group('SpeakerAvatar', () {
    testWidgets('unlinked speakers get the dotted ring', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: const Scaffold(
          body: Row(children: [
            SpeakerAvatar(name: 'C', color: Colors.blue, unlinked: true),
            SpeakerAvatar(name: 'A', color: Colors.red),
          ]),
        ),
      ));
      await tester.pumpAndSettle();
      final paints = tester
          .widgetList<CustomPaint>(find.descendant(of: find.byType(SpeakerAvatar), matching: find.byType(CustomPaint)))
          .where((p) => p.foregroundPainter != null);
      expect(paints.length, 1);
    });
  });
}
