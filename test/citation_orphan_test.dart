// Chat citations are stored as segment database ids (`chat_messages.sources`).
// When a line is absorbed by a merge, its citations move to the surviving line.
// These tests pin down what each transcript edit does to an answer's citations,
// and what the chat then shows. They run the real merge, edit and swap code on
// an in-memory database; the answers are stored the way
// `ChatViewModel._send` stores them (`CitationParser` + `citable.segmentIdFor`).
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/transcript_context.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/backup/services/transcript_json.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/widgets/chat_bubbles.dart' show TranscribedAgainLine;
import 'package:holo/features/transcription/providers/transcription_provider.dart';
import 'package:holo/features/transcription/services/speaker_linker.dart';
import 'package:holo/features/transcription/services/speaker_match_service.dart';
import 'package:holo/features/transcription/services/transcript_edit_service.dart';

import 'screens/harness.dart';
import 'support/app_harness.dart';
import 'support/seed.dart';

const _rid = 'r-cite';
const _tid = 't-cite';

/// Ann, Ben, "B" (really Ben), Ben, Ann. Merging B into Ben joins handles
/// #2, #3 and #4 into one line that keeps #2's id; #3's and #4's ids go.
const _rows = <(String, String, int, int, String)>[
  ('A', 'Ann', 0, 4000, 'Hi all.'),
  ('C', 'Ben', 4000, 8000, 'Morning.'),
  ('B', 'B', 8500, 12000, 'So about the launch,'),
  ('C', 'Ben', 12500, 16000, 'the launch date is March 14.'),
  ('A', 'Ann', 16000, 20000, 'Great.'),
];

Future<void> _seed(AppDatabase db) async {
  await seedRecording(db, _rid,
      title: 'Launch chat', audioPath: '/nowhere/r-cite.m4a', durationMs: 20000, transcribed: true);
  await db.insertTranscript(TranscriptsCompanion.insert(
    id: _tid,
    recordingId: _rid,
    fullText: _rows.map((r) => r.$5).join(' '),
  ));
  await db.insertSegments([
    for (final (i, (id, label, start, end, text)) in _rows.indexed)
      TranscriptSegmentsCompanion.insert(
        transcriptId: _tid,
        speakerId: id,
        speakerLabel: label,
        startMs: start,
        endMs: end,
        segmentText: text,
        orderIndex: i,
      ),
  ]);
}

/// Stores a question and the model's raw answer, as `ChatViewModel._send` does.
Future<void> _answer(AppDatabase db, String raw, {String id = 'a1'}) async {
  final citable = TranscriptContext.citable(await db.getSegments(_tid));
  final parsed = CitationParser.parse(raw);
  final sourceIds = <int>[];
  for (final handle in parsed.handles) {
    final segmentId = citable.segmentIdFor(handle);
    if (segmentId != null && !sourceIds.contains(segmentId)) sourceIds.add(segmentId);
  }
  await db.insertChatMessage(ChatMessagesCompanion(
    id: Value('$id-q'),
    recordingId: const Value(_rid),
    role: const Value('user'),
    content: const Value('What is the launch date?'),
    model: const Value('gpt-4o-mini'),
    createdAt: Value(DateTime(2026, 11, 8, 10)),
  ));
  await db.insertChatMessage(ChatMessagesCompanion(
    id: Value(id),
    recordingId: const Value(_rid),
    role: const Value('assistant'),
    content: Value(parsed.text),
    model: const Value('gpt-4o-mini'),
    sources: Value(sourceIds.isEmpty ? null : jsonEncode(sourceIds)),
    createdAt: Value(DateTime(2026, 11, 8, 10, 1)),
  ));
}

Future<ChatMessage> _stored(AppDatabase db, {String id = 'a1'}) async =>
    (await db.getChatMessages(_rid)).firstWhere((m) => m.id == id);

/// The cited ids the chat can still show: `_ChatTabState._sourcesFor`'s check.
Future<List<int>> _visible(AppDatabase db, {String id = 'a1'}) async {
  final existing = {for (final s in await db.getSegments(_tid)) s.id};
  return ChatViewModel.sourcesOf(await _stored(db, id: id)).where(existing.contains).toList();
}

Future<void> _openChat(WidgetTester tester, Future<void> Function(AppDatabase db) seed) async {
  await loadAppFonts();
  await ScreenHarness.pump(
    tester,
    theme: HoloThemeId.light,
    route: HoloRoutes.transcript(_rid, tab: RecordingTab.chat),
    seedExtra: seed,
  );
}

Finder _source(int n, [String at = '']) => find.bySemanticsLabel(RegExp('^Source $n: $at'));

/// An answer whose `sources` column holds exactly [raw].
Future<void> _rawAnswer(AppDatabase db, String id, String? raw, {String recordingId = _rid}) =>
    db.insertChatMessage(ChatMessagesCompanion(
      id: Value(id),
      recordingId: Value(recordingId),
      role: const Value('assistant'),
      content: Value('Answer $id [#1].'),
      model: const Value('gpt-4o-mini'),
      sources: Value(raw),
      createdAt: Value(DateTime(2026, 11, 8, 10, 1)),
    ));

void main() {
  group('what the chat shows', () {
    Future<void> check(
      WidgetTester tester,
      Future<void> Function(AppDatabase db) seed,
      void Function() expectations,
    ) async {
      await _openChat(tester, seed);
      try {
        expect(find.textContaining('The launch date is March 14.'), findsOneWidget);
        expectations();
      } finally {
        await ScreenHarness.finish(tester);
      }
    }

    testWidgets('control, no merge: an answer citing the 4th line has its marker and Sources', (tester) async {
      await check(tester, (db) async {
        await _seed(db);
        await _answer(db, 'The launch date is March 14 [#4].');
      }, () {
        expect(_source(1), findsWidgets);
        expect(find.text('SOURCES'), findsOneWidget);
      });
    });

    testWidgets('after Transcribe again the old answer shows no sources, even an id the new lines reuse, under its line',
        (tester) async {
      late Transcript fresh;
      await check(tester, (db) async {
        await _seed(db);
        await _answer(db, 'The launch date is March 14 [#4].');
        await db.resetTranscription(_rid);
        await seedTranscript(db, _rid, id: 't-new', lines: _rows);
        await db.updateRecording(const RecordingsCompanion(id: Value(_rid), isTranscribed: Value(true)));
        fresh = (await db.getTranscriptForRecording(_rid))!;
        // As after a backup restore renumbers the lines: the old id now names a new line.
        final reused = (await db.getSegments('t-new'))[3].id;
        await db.updateChatMessage(ChatMessagesCompanion(id: const Value('a1'), sources: Value(jsonEncode([reused]))));
      }, () {
        expect(_source(1), findsNothing);
        expect(find.text('SOURCES'), findsNothing);
        expect(find.text(TranscribedAgainLine.label(fresh.createdAt)), findsOneWidget);
        expect(find.text(TranscribedAgainLine.note), findsOneWidget);
        final line = find.bySemanticsLabel(
            '${TranscribedAgainLine.label(fresh.createdAt).replaceFirst(' · ', ', ')}. ${TranscribedAgainLine.note}');
        expect(line, findsOneWidget);
        expect(tester.getSemantics(line).getSemanticsData().flagsCollection.isHeader, isTrue);
      });
    });

    testWidgets('after a speaker merge the answer shows marker 1 and Sources at the joined line', (tester) async {
      await check(tester, (db) async {
        await _seed(db);
        await _answer(db, 'The launch date is March 14 [#4].');
        await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      }, () {
        expect(_source(1, '0:04'), findsWidgets);
        expect(find.text('SOURCES'), findsOneWidget);
      });
    });

    testWidgets('after a speaker merge an answer citing the first line of the join keeps them', (tester) async {
      await check(tester, (db) async {
        await _seed(db);
        await _answer(db, 'The launch date is March 14 [#2].');
        await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      }, () {
        expect(_source(1, '0:04'), findsWidgets);
        expect(find.text('SOURCES'), findsOneWidget);
      });
    });

    testWidgets('two sources in one joined line collapse to a single 1, no lone "2"', (tester) async {
      await check(tester, (db) async {
        await _seed(db);
        await _answer(db, 'The launch date is March 14 [#4][#2].');
        await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      }, () {
        expect(_source(1, '0:04'), findsWidgets);
        expect(_source(2), findsNothing);
        expect(find.text('SOURCES'), findsOneWidget);
      });
    });

    testWidgets('sources that stay distinct stay numbered 1, 2', (tester) async {
      await check(tester, (db) async {
        await _seed(db);
        await _answer(db, 'The launch date is March 14 [#4][#5].');
        await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      }, () {
        expect(_source(1, '0:04'), findsWidgets);
        expect(_source(2, '0:16'), findsWidgets);
        expect(_source(3), findsNothing);
      });
    });

    testWidgets('an answer already missing a source numbers what is left from 1', (tester) async {
      await check(tester, (db) async {
        await _seed(db);
        final ann = (await db.getSegments(_tid))[4].id;
        await db.insertChatMessage(ChatMessagesCompanion(
          id: const Value('old'),
          recordingId: const Value(_rid),
          role: const Value('assistant'),
          content: const Value('The launch date is March 14.'),
          model: const Value('gpt-4o-mini'),
          sources: Value(jsonEncode([999999, ann])),
          createdAt: Value(DateTime(2026, 11, 8, 10, 1)),
        ));
      }, () {
        expect(_source(1, '0:16'), findsWidgets);
        expect(_source(2), findsNothing);
      });
    });

    testWidgets('with the chat already open, the merge and its Undo show without leaving the page', (tester) async {
      await loadAppFonts();
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript(_rid, tab: RecordingTab.chat),
        seedExtra: (db) async {
          await _seed(db);
          await _answer(db, 'The launch date is March 14 [#4].');
        },
      );
      try {
        expect(_source(1, '0:12'), findsWidgets);
        late Future<void> Function() undo;
        await tester.runAsync(() async {
          undo = await SpeakerMatchService(h.db, _tid).mergeInto(null, from: 'B', to: 'C');
        });
        h.container.invalidate(transcriptProvider(_rid));
        await h.settle(600);
        expect(_source(1, '0:04'), findsWidgets);
        expect(find.text('SOURCES'), findsOneWidget);

        await tester.runAsync(undo);
        h.container.invalidate(transcriptProvider(_rid));
        await h.settle(600);
        expect(_source(1, '0:12'), findsWidgets);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('an answer that never had a citation still shows neither', (tester) async {
      await check(tester, (db) async {
        await _seed(db);
        await _answer(db, 'The launch date is March 14.');
      }, () {
        expect(_source(1), findsNothing);
        expect(find.text('SOURCES'), findsNothing);
      });
    });
  });

  group('each path that changes lines', () {
    late AppDatabase db;
    late List<TranscriptSegment> before;

    setUp(() async {
      db = memoryDb();
      await _seed(db);
      before = await db.getSegments(_tid);
    });
    tearDown(() => db.close());

    test('speaker merge: the citation moves to the joined line, the text stays; Undo restores it', () async {
      await _answer(db, 'The launch date is March 14 [#4].');
      final original = await _stored(db);
      expect(original.sources, jsonEncode([before[3].id]));

      final undo = await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      final merged = await _stored(db);
      expect(merged.sources, jsonEncode([before[1].id]));
      expect(merged.content, original.content);
      expect(await _visible(db), [before[1].id]);
      final joined = (await db.getSegments(_tid)).firstWhere((s) => s.id == before[1].id);
      expect(joined.segmentText, contains('March 14'));

      await undo();
      expect((await _stored(db)).toJson(), original.toJson());
      expect(await _visible(db), [before[3].id]);
    });

    test('Match speakers "Same person as": same path, same repointing', () async {
      await _answer(db, 'The launch date is March 14 [#4].');
      const links = SpeakerLinks(source: 'llm', boundaries: [], speakers: ['A', 'B', 'C']);
      final result = await SpeakerMatchService(db, _tid).merge(links, from: 'B', to: 'C');
      expect(await _visible(db), [before[1].id]);
      await result.undo!();
      expect(await _visible(db), [before[3].id]);
    });

    test('duplicates collapse, keeping first-seen order', () async {
      final ids = before.map((s) => s.id).toList();
      await _rawAnswer(db, 'join-only', jsonEncode([ids[3], ids[1], ids[2]]));
      await _rawAnswer(db, 'mixed', jsonEncode([ids[4], ids[3], ids[0], ids[1]]));
      await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      expect((await _stored(db, id: 'join-only')).sources, jsonEncode([ids[1]]));
      expect((await _stored(db, id: 'mixed')).sources, jsonEncode([ids[4], ids[1], ids[0]]));
    });

    test('Undo restores the exact original text of sources', () async {
      final ids = before.map((s) => s.id).toList();
      final raw = '[ ${ids[3]},  ${ids[1]} ]';
      await _rawAnswer(db, 'spaced', raw);
      final undo = await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      expect((await _stored(db, id: 'spaced')).sources, jsonEncode([ids[1]]));
      await undo();
      expect((await _stored(db, id: 'spaced')).sources, raw);
    });

    test('another recording\'s messages are untouched, even with the same ids', () async {
      await seedRecording(db, 'other', title: 'Other', audioPath: '/o.m4a');
      final raw = jsonEncode([before[3].id]);
      await _rawAnswer(db, 'elsewhere', raw, recordingId: 'other');
      await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      expect((await db.getChatMessages('other')).single.sources, raw);
    });

    test('messages with no absorbed id are left byte for byte, and odd data survives', () async {
      final ids = before.map((s) => s.id).toList();
      final untouched = <String, String?>{
        'null': null,
        'empty': '',
        'blank-list': '[]',
        'not-json': 'not json',
        'object': '{"a":${ids[3]}}',
        'unrelated': '[ ${ids[0]}, ${ids[0]} ]',
      };
      for (final e in untouched.entries) {
        await _rawAnswer(db, e.key, e.value);
      }
      await _rawAnswer(db, 'mixed-types', '[${ids[3]},"note"]');
      await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      for (final e in untouched.entries) {
        expect((await _stored(db, id: e.key)).sources, e.value, reason: e.key);
      }
      expect((await _stored(db, id: 'mixed-types')).sources, jsonEncode([ids[1], 'note']));
    });

    test('a speaker merge that joins nothing changes no citation', () async {
      await db.deleteSegment(before[1].id);
      await db.deleteSegment(before[3].id);
      final raw = jsonEncode([before[2].id]);
      await _rawAnswer(db, 'alone', raw);
      await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'A');
      expect((await _stored(db, id: 'alone')).sources, raw);
    });

    test('a later merge moves an already moved citation again', () async {
      await _answer(db, 'The launch date is March 14 [#4].');
      await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      final segs = await db.getSegments(_tid);
      await TranscriptEditService(db).mergeSegments(segs[0], segs[1], _tid);
      expect((await _stored(db)).sources, jsonEncode([before[0].id]));
    });

    test('a failed speaker merge changes nothing: lines and citations roll back together', () async {
      await _answer(db, 'The launch date is March 14 [#4].');
      const links = SpeakerLinks(source: 'llm', boundaries: [], speakers: ['A', 'B', 'C']);
      // Saving the links is the transaction's last step, after the repointing.
      await db.customStatement(
        "CREATE TRIGGER boom BEFORE UPDATE ON transcripts BEGIN SELECT RAISE(ABORT, 'boom'); END",
      );
      await expectLater(SpeakerMatchService(db, _tid).mergeInto(links, from: 'B', to: 'C'), throwsA(anything));
      expect((await db.getSegments(_tid)).map((s) => s.toJson()), before.map((s) => s.toJson()));
      expect((await _stored(db)).sources, jsonEncode([before[3].id]));
    });

    test('a failed merge with next changes nothing', () async {
      await _answer(db, 'Ann said great [#5].');
      await db.customStatement(
        "CREATE TRIGGER boom BEFORE UPDATE ON chat_messages BEGIN SELECT RAISE(ABORT, 'boom'); END",
      );
      await expectLater(TranscriptEditService(db).mergeSegments(before[3], before[4], _tid), throwsA(anything));
      expect((await db.getSegments(_tid)).map((s) => s.toJson()), before.map((s) => s.toJson()));
      expect((await _stored(db)).sources, jsonEncode([before[4].id]));
    });

    test('a question asked after a speaker merge cites the joined line', () async {
      await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      // Handles are positions, rebuilt per question: the joined line is now #2.
      await _answer(db, 'The launch date is March 14 [#2].');
      expect(await _visible(db), [before[1].id]);
    });

    test('edit mode, merge with next: the citation moves to the first line; Undo puts line and citation back', () async {
      await _answer(db, 'The launch date is March 14 [#4].', id: 'first-of-pair');
      await _answer(db, 'Ann said great [#5].', id: 'second-of-pair');
      final service = TranscriptEditService(db);
      final sources = await service.mergeSegments(before[3], before[4], _tid);
      expect(await _visible(db, id: 'first-of-pair'), [before[3].id]);
      expect((await _stored(db, id: 'second-of-pair')).sources, jsonEncode([before[3].id]));

      await service.undoMerge(before[3], before[4], sources);
      // Every row back as it was: same ids, and the second line's own speaker.
      expect((await db.getSegments(_tid)).map((s) => s.toJson()), before.map((s) => s.toJson()));
      expect((await _stored(db, id: 'second-of-pair')).sources, jsonEncode([before[4].id]));
      expect(await _visible(db, id: 'second-of-pair'), [before[4].id]);
    });

    // Replay of a recording called "meeting": 7 lines, sources [2,4],
    // [5,7,2], [2] before the merge; 1 line and [1] after.
    test('replaying "meeting": merging B into Samantha gives the row on the device, and its three answers would keep a citation', () async {
      const lines = <(String, String, int, int, String)>[
        ('A', 'Samantha', 60, 4380, "Hi, Daniel. Let's go over the product launch for the the Aurora Smart Speaker."),
        ('B', 'B', 4620, 11260, 'Sure. Samantha, the launch date is still March 14th and marketing has the press kit ready.'),
        ('A', 'Samantha', 11500, 15980, 'Great. What about pricing? Are we still at \$149?'),
        ('B', 'B', 16060, 23180, "Yes, we agreed on 149. I'll send the final pricing sheet to the retail partners by Friday."),
        ('A', 'Samantha', 23420, 27900, 'Perfect. I will book the launch event venue in in Seattle and confirm the guest list.'),
        ('B', 'B', 27980, 31740, 'One risk is the battery supply. Shipments might slip by a week.'),
        ('A', 'Samantha', 32060, 37500, "Okay, then let's decide to keep a backup supplier on standby. Thanks. Daniel."),
      ];
      const tid = 't-meeting';
      await seedRecording(db, 'r-meeting', title: 'meeting', audioPath: '/m.wav');
      await db.insertTranscript(TranscriptsCompanion.insert(id: tid, recordingId: 'r-meeting', fullText: 'x'));
      await db.insertSegments([
        for (final (i, (id, label, start, end, text)) in lines.indexed)
          TranscriptSegmentsCompanion.insert(
            transcriptId: tid,
            speakerId: id,
            speakerLabel: label,
            startMs: start,
            endMs: end,
            segmentText: text,
            orderIndex: i,
          ),
      ]);
      final original = await db.getSegments(tid);
      const cited = [[2, 4], [5, 7, 2], [2]];
      for (final (i, c) in cited.indexed) {
        await db.insertChatMessage(ChatMessagesCompanion(
          id: Value('m$i'),
          recordingId: const Value('r-meeting'),
          role: const Value('assistant'),
          content: const Value('Answer'),
          model: const Value('gpt-6-luna'),
          sources: Value(jsonEncode([for (final n in c) original[n - 1].id])),
          createdAt: Value(DateTime(2026, 11, 7, 23, i)),
        ));
      }

      final undo = await SpeakerMatchService(db, tid).mergeInto(null, from: 'B', to: 'A');

      final after = await db.getSegments(tid);
      expect(after, hasLength(1));
      expect(after.single.id, original.first.id);
      expect(after.single.speakerLabel, 'Samantha');
      expect(after.single.startMs, 60);
      expect(after.single.endMs, 37500);
      expect(after.single.segmentText, lines.map((l) => l.$5).join(' '));

      // The three answers, had they been there at the merge, all land on line 1.
      for (final m in await db.getChatMessages('r-meeting')) {
        expect(m.sources, jsonEncode([original.first.id]));
      }
      await undo();
      final restored = await db.getChatMessages('r-meeting');
      expect(restored.map((m) => m.sources), cited.map((c) => jsonEncode([for (final n in c) original[n - 1].id])));
    });

    test('edit mode, split: the id stays with the first half, even when the cited words are in the second', () async {
      await _answer(db, 'The launch date is March 14 [#4].');
      final service = TranscriptEditService(db);
      await service.splitSegment(before[3], 'the launch date'.length, _tid);
      expect(await _visible(db), [before[3].id]);
      final segs = await db.getSegments(_tid);
      final cited = segs.firstWhere((s) => s.id == before[3].id);
      expect(cited.segmentText, 'the launch date');
      expect(segs[cited.orderIndex + 1].segmentText, 'is March 14.');

      // Undo of the split joins them back into the same id.
      final second = (await service.segmentAfter(_tid, cited.id))!;
      await service.mergeSegments(cited, second, _tid);
      expect(await _visible(db), [before[3].id]);
    });

    test('an answer citing a split\'s second half moves to the surviving line when the split is undone', () async {
      final service = TranscriptEditService(db);
      await service.splitSegment(before[3], 'the launch date'.length, _tid);
      final cited = (await service.segmentById(_tid, before[3].id))!;
      final second = (await service.segmentAfter(_tid, cited.id))!;
      await _rawAnswer(db, 'second-half', jsonEncode([second.id]));
      expect(await _visible(db, id: 'second-half'), [second.id]);

      await service.mergeSegments(cited, second, _tid);
      expect((await _stored(db, id: 'second-half')).sources, jsonEncode([before[3].id]));
      expect(await _visible(db, id: 'second-half'), [before[3].id]);
    });

    test('Swap speakers and its Undo: no row is added or removed, the citation stays', () async {
      await _answer(db, 'The launch date is March 14 [#4].');
      final snapshot = await db.swapSpeakersFrom(_tid, fromMs: 8000, a: 'B', b: 'C');
      expect(await _visible(db), [before[3].id]);
      expect((await db.getSegments(_tid))[3].speakerLabel, 'B', reason: 'Sources show the new speaker');
      await db.restoreSpeakerSnapshot(snapshot);
      expect(await _visible(db), [before[3].id]);
      expect((await db.getSegments(_tid))[3].speakerLabel, 'Ben');
    });

    test('rename and text edit: ids stay', () async {
      await _answer(db, 'The launch date is March 14 [#4].');
      final service = TranscriptEditService(db);
      await service.renameSpeaker(_tid, 'C', 'Benjamin');
      await service.editSegmentText(before[3].id, 'the launch date is March 15.', _tid);
      expect(await _visible(db), [before[3].id]);
    });

    test('Transcribe again: the chat stays, pinned to the old transcript, so the chat marks it old', () async {
      await _answer(db, 'The launch date is March 14 [#4].');
      await db.resetTranscription(_rid);
      final chat = await db.getChatMessages(_rid);
      expect([for (final m in chat) (m.id, m.transcriptId, m.sources)], [
        ('a1-q', _tid, null),
        ('a1', _tid, jsonEncode([before[3].id])),
      ]);
      // The new transcript: every old row is old (no sources shown, not sent to the model).
      await seedTranscript(db, _rid, id: 't-new', lines: _rows);
      final state = ChatState(messages: chat, selectedModel: AppConstants.availableModels.first, transcriptId: 't-new');
      expect(chat.every(state.isOld), isTrue);
    });

    test('restore from transcript JSON: segments get new ids, the chat keeps the old ones', () async {
      // The other recording's rows push this one's ids up, as on a real phone.
      final source = memoryDb();
      addTearDown(source.close);
      await seedRecording(source, 'other', title: 'Other', audioPath: '/o.m4a');
      await source.insertTranscript(TranscriptsCompanion.insert(id: 't-other', recordingId: 'other', fullText: 'x'));
      await source.insertSegments([
        for (var i = 0; i < 3; i++)
          TranscriptSegmentsCompanion.insert(
            transcriptId: 't-other',
            speakerId: 'A',
            speakerLabel: 'A',
            startMs: i,
            endMs: i + 1,
            segmentText: 'x',
            orderIndex: i,
          ),
      ]);
      await _seed(source);
      await _answer(source, 'Ann opened it [#1].', id: 'a-first');
      await _answer(source, 'The launch date is March 14 [#4].', id: 'a-fourth');
      final oldSegs = await source.getSegments(_tid);
      final json = TranscriptJson.build(
        recording: (await source.getRecording(_rid))!,
        transcript: (await source.getTranscriptForRecording(_rid))!,
        segmentList: oldSegs,
        tagList: const [],
        chatList: await source.getChatMessages(_rid),
      );

      final fresh = memoryDb();
      addTearDown(fresh.close);
      await seedRecording(fresh, _rid, title: 'Launch chat', audioPath: '/n.m4a');
      expect(await BackupService().restoreTranscriptJson(fresh, (await fresh.getRecording(_rid))!, json), isTrue);

      final newSegs = await fresh.getSegments((await fresh.getTranscriptForRecording(_rid))!.id);
      final byId = {for (final s in newSegs) s.id: s};
      final chat = await fresh.getChatMessages(_rid);
      List<int> ids(String content) => ChatViewModel.sourcesOf(chat.firstWhere((m) => m.content == content));

      // Old id 7 is past the 5 new rows: hidden.
      expect(ids('The launch date is March 14.'), [oldSegs[3].id]);
      expect(byId[oldSegs[3].id], isNull);
      // Old id 4 was Ann's "Hi all."; new id 4 is Ben's line: the WRONG line shows.
      expect(ids('Ann opened it.'), [oldSegs[0].id]);
      expect(byId[oldSegs[0].id]!.segmentText, 'the launch date is March 14.');
    });
  });
}
