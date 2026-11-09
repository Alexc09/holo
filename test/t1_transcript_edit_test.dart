// T1: TranscriptEditService — edit, rename, split, merge and the Undo round
// trips the Recording page builds on them (split ↔ merge).
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/features/transcription/services/transcript_edit_service.dart';

void main() {
  late AppDatabase db;
  late TranscriptEditService service;
  const tid = 't1';

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = TranscriptEditService(db);
    await db.insertRecording(RecordingsCompanion.insert(id: 'r1', title: 'R', audioFilePath: '/a.m4a'));
    await db.insertTranscript(TranscriptsCompanion.insert(id: tid, recordingId: 'r1', fullText: 'x'));
    // Three lines: A (0–10 s), B (10–20 s), C (20–30 s).
    await db.insertSegments([
      for (final (i, (spk, text)) in [('S0', 'alpha one two'), ('S1', 'bravo three'), ('S0', 'charlie four')].indexed)
        TranscriptSegmentsCompanion.insert(
          transcriptId: tid,
          speakerId: spk,
          speakerLabel: 'Speaker $spk',
          startMs: i * 10000,
          endMs: (i + 1) * 10000,
          segmentText: text,
          orderIndex: i,
        ),
    ]);
  });

  tearDown(() => db.close());

  Future<List<TranscriptSegment>> segs() => db.getSegments(tid);
  Future<String> fullText() async => (await db.getTranscriptForRecording('r1'))!.fullText;

  test('editing a line rewrites the transcript full text', () async {
    final a = (await segs()).first;
    await service.editSegmentText(a.id, 'alpha edited', tid);
    expect((await segs()).first.segmentText, 'alpha edited');
    expect(await fullText(), 'alpha edited bravo three charlie four');
  });

  test('renaming a speaker relabels only that speaker in this transcript', () async {
    await service.renameSpeaker(tid, 'S0', 'Ben');
    expect((await segs()).map((s) => s.speakerLabel), ['Ben', 'Speaker S1', 'Ben']);
  });

  test('merge joins the next line onto the first, keeps the first id and spans both times', () async {
    final [a, b, _] = await segs();
    await service.mergeSegments(a, b, tid);
    final after = await segs();
    expect(after.length, 2);
    expect(after.first.id, a.id, reason: 'chat citations point at the first id');
    expect(after.first.segmentText, 'alpha one two bravo three');
    expect((after.first.startMs, after.first.endMs), (0, 20000));
    expect(after.map((s) => s.orderIndex), [0, 1]);
    expect(await fullText(), 'alpha one two bravo three charlie four');
  });

  test('splitting the LAST line puts the second half at the end', () async {
    final c = (await segs()).last;
    await service.splitSegment(c, 'charlie'.length, tid);
    final after = await segs();
    expect(after.map((s) => s.segmentText), ['alpha one two', 'bravo three', 'charlie', 'four']);
  });

  test('splitting a line in the MIDDLE keeps the second half right after it', () async {
    final a = (await segs()).first;
    await service.splitSegment(a, 'alpha'.length, tid);
    final after = await segs();
    expect(after.map((s) => s.segmentText), ['alpha', 'one two', 'bravo three', 'charlie four'],
        reason: 'the new half must sit between "alpha" and "bravo", not after "bravo"');
    expect(after.map((s) => s.orderIndex), [0, 1, 2, 3]);
    expect(await fullText(), 'alpha one two bravo three charlie four');
  });

  test('split time is proportional to the text, and keeps speaker and order', () async {
    final a = (await segs()).first; // 'alpha one two' = 13 chars over 0–10 s
    await service.splitSegment(a, 5, tid);
    final after = await segs();
    final first = after.firstWhere((s) => s.id == a.id);
    final second = after.firstWhere((s) => s.segmentText == 'one two');
    expect(first.endMs, (10000 * 5 / 13).round());
    expect(second.startMs, first.endMs);
    expect(second.endMs, 10000);
    expect(second.speakerId, 'S0');
    expect(second.speakerLabel, 'Speaker S0');
  });

  test('splitting at either edge (an empty half) does nothing', () async {
    final a = (await segs()).first;
    await service.splitSegment(a, 0, tid);
    await service.splitSegment(a, a.segmentText.length, tid);
    expect((await segs()).length, 3);
  });

  test('Undo of a merge restores both lines exactly', () async {
    final [a, b, c] = await segs();
    // What the Recording page's Undo does.
    final sources = await service.mergeSegments(a, b, tid);
    await service.undoMerge(a, b, sources);

    final after = await segs();
    expect(after.map((s) => s.segmentText), [a.segmentText, b.segmentText, c.segmentText]);
    expect(after.map((s) => (s.startMs, s.endMs)), [(0, 10000), (10000, 20000), (20000, 30000)]);
    expect(after.first.id, a.id);
    expect(await fullText(), 'alpha one two bravo three charlie four');
  });

  test('Undo of a split (merge the line with the one after it) restores the line', () async {
    final a = (await segs()).first;
    await service.splitSegment(a, 5, tid);
    final first = (await service.segmentById(tid, a.id))!;
    final second = (await service.segmentAfter(tid, a.id))!;
    expect(second.segmentText, 'one two', reason: 'segmentAfter must find the split-off half');
    await service.mergeSegments(first, second, tid);

    final after = await segs();
    expect(after.map((s) => s.segmentText), ['alpha one two', 'bravo three', 'charlie four']);
    expect((after.first.startMs, after.first.endMs), (0, 10000));
  });

  test('segmentById / segmentAfter return null for a missing id or the last line', () async {
    final c = (await segs()).last;
    expect(await service.segmentById(tid, 999999), isNull);
    expect(await service.segmentAfter(tid, c.id), isNull);
  });
}
