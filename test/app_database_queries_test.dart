import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'support/app_harness.dart';

RecordingsCompanion rec(String id, {String folder = 'Default', bool transcribed = false, DateTime? at, int durationMs = 60000, int fileSize = 1000}) =>
    RecordingsCompanion.insert(
      id: id,
      title: 'Recording $id',
      folder: Value(folder),
      audioFilePath: '/audio/$id.m4a',
      durationMs: Value(durationMs),
      fileSize: Value(fileSize),
      isTranscribed: Value(transcribed),
      createdAt: Value(at ?? DateTime.now()),
    );

UsageLogsCompanion log(String op, String provider, double cost, {String? recordingId, DateTime? at}) =>
    UsageLogsCompanion.insert(
      operationType: op,
      model: 'm',
      provider: provider,
      costUsd: cost,
      recordingId: Value(recordingId),
      createdAt: Value(at ?? DateTime.now()),
    );

void main() {
  late AppDatabase db;


  setUp(() => db = memoryDb());
  tearDown(() => db.close());

  group('updateRecording', () {
    test('writes only the present columns, so a rename keeps a failure state', () async {
      await db.insertRecording(rec('a'));
      await db.markJobFailed('a', 'Network error');
      await db.updateRecording(const RecordingsCompanion(id: Value('a'), title: Value('Renamed')));
      final a = (await db.getRecording('a'))!;
      expect(a.title, 'Renamed');
      expect(a.jobStatus, JobStatus.failed);
      expect(a.jobError, 'Network error');
    });

    test('a full companion (old call sites) still updates every field', () async {
      await db.insertRecording(rec('a'));
      final before = (await db.getRecording('a'))!;
      await db.updateRecording(RecordingsCompanion(
        id: const Value('a'),
        title: const Value('T'),
        folder: const Value('F'),
        audioFilePath: const Value('/x.m4a'),
        durationMs: const Value(5),
        fileSize: const Value(6),
        isTranscribed: const Value(true),
        createdAt: Value(before.createdAt),
      ));
      final a = (await db.getRecording('a'))!;
      expect([a.title, a.folder, a.audioFilePath, a.durationMs, a.fileSize, a.isTranscribed], ['T', 'F', '/x.m4a', 5, 6, true]);
    });
  });

  test('deleteRecording cascades but keeps usage logs (D-S6)', () async {
    await db.insertRecording(rec('a', transcribed: true));
    await db.insertTranscript(const TranscriptsCompanion(id: Value('t'), recordingId: Value('a'), fullText: Value('hi')));
    await db.insertSegments([
      TranscriptSegmentsCompanion.insert(transcriptId: 't', speakerId: 's0', speakerLabel: 'Emma', startMs: 0, endMs: 1, segmentText: 'hi', orderIndex: 0),
    ]);
    await db.insertChatMessage(const ChatMessagesCompanion(id: Value('m'), recordingId: Value('a'), role: Value('user'), content: Value('q'), model: Value('x')));
    await db.insertTagsForRecording('a', ['meeting']);
    await db.insertUsageLog(log('transcription', 'openai', 0.5, recordingId: 'a'));

    await db.deleteRecording('a');

    expect(await db.getRecording('a'), isNull);
    expect(await db.getTranscriptForRecording('a'), isNull);
    expect(await db.getSegments('t'), isEmpty);
    expect(await db.getChatMessages('a'), isEmpty);
    expect(await db.getTagsForRecording('a'), isEmpty);
    expect((await db.getAllUsageLogs()).length, 1);
    final activity = await db.getRecentActivity();
    expect(activity.single.recordingTitle, isNull);
    expect(activity.single.recordingDeleted, isTrue);
  });

  test('deleteRecording that fails part-way leaves every row in place and announces nothing', () async {
    await db.insertRecording(rec('a', transcribed: true));
    await db.insertTranscript(const TranscriptsCompanion(id: Value('t'), recordingId: Value('a'), fullText: Value('hi')));
    await db.insertSegments([
      TranscriptSegmentsCompanion.insert(transcriptId: 't', speakerId: 's0', speakerLabel: 'Emma', startMs: 0, endMs: 1, segmentText: 'hi', orderIndex: 0),
    ]);
    await db.insertChatMessage(const ChatMessagesCompanion(id: Value('m'), recordingId: Value('a'), role: Value('user'), content: Value('q'), model: Value('x')));
    await db.insertTagsForRecording('a', ['meeting']);
    // The last delete (the recording row) fails, after the others ran.
    await db.customStatement(
        "CREATE TRIGGER no_delete BEFORE DELETE ON recordings BEGIN SELECT RAISE(ABORT, 'forced'); END");
    final announced = <String>[];
    final sub = db.deletedRecordings.listen(announced.add);

    await expectLater(db.deleteRecording('a'), throwsA(anything));

    expect(await db.getRecording('a'), isNotNull);
    expect(await db.getTranscriptForRecording('a'), isNotNull);
    expect(await db.getSegments('t'), hasLength(1));
    expect(await db.getChatMessages('a'), hasLength(1));
    expect(await db.getTagsForRecording('a'), hasLength(1));
    expect(announced, isEmpty);
    await sub.cancel();
  });

  test('resetTranscription drops transcript and auto tags; keeps the chat (pinned to the old transcript) and manual tags', () async {
    await db.insertRecording(rec('a', transcribed: true));
    await db.markJobFailed('a', 'x');
    await db.insertTranscript(const TranscriptsCompanion(id: Value('t'), recordingId: Value('a'), fullText: Value('hi'), summary: Value('s')));
    await db.insertSegments([
      TranscriptSegmentsCompanion.insert(transcriptId: 't', speakerId: 's0', speakerLabel: 'Emma', startMs: 0, endMs: 1, segmentText: 'hi', orderIndex: 0),
    ]);
    await db.insertChatMessage(const ChatMessagesCompanion(id: Value('m'), recordingId: Value('a'), role: Value('user'), content: Value('q'), model: Value('x')));
    await db.insertTagsForRecording('a', ['auto'], isAutoGenerated: true);
    await db.insertTagsForRecording('a', ['mine'], isAutoGenerated: false);
    await db.insertUsageLog(log('transcription', 'openai', 0.5, recordingId: 'a'));

    await db.resetTranscription('a');

    final a = (await db.getRecording('a'))!;
    expect(a.isTranscribed, isFalse);
    expect(a.jobStatus, JobStatus.idle);
    expect(a.jobError, isNull);
    expect(await db.getTranscriptForRecording('a'), isNull);
    expect(await db.getSegments('t'), isEmpty);
    expect([for (final m in await db.getChatMessages('a')) (m.id, m.transcriptId)], [('m', 't')]);
    expect((await db.getTagsForRecording('a')).map((t) => t.tag), ['mine']);
    expect((await db.getAllUsageLogs()).length, 1);
  });

  group('job + summary state', () {
    test('running → done clears error; interrupted jobs become failed at start-up', () async {
      await db.insertRecording(rec('a'));
      await db.insertRecording(rec('b'));
      await db.insertRecording(rec('c', transcribed: true));
      await db.insertTranscript(const TranscriptsCompanion(id: Value('t'), recordingId: Value('c'), fullText: Value('hi')));

      await db.markJobRunning('a', JobStatus.transcribing);
      await db.updateJobProgress('a', 0.4);
      expect((await db.getRecording('a'))!.jobProgress, 0.4);
      await db.markJobDone('a');
      final a = (await db.getRecording('a'))!;
      expect(a.isTranscribed, isTrue);
      expect(a.jobStatus, JobStatus.idle);
      expect(a.jobProgress, isNull);

      await db.markJobRunning('b', JobStatus.importing);
      await db.markSummaryRunning('t');
      expect(await db.markInterruptedJobs(error: 'Interrupted'), 2);
      final b = (await db.getRecording('b'))!;
      expect(b.jobStatus, JobStatus.failed);
      expect(b.jobError, 'Interrupted');
      expect(b.jobErrorAt, isNotNull);
      final t = (await db.getTranscriptForRecording('c'))!;
      expect(t.summaryStatus, SummaryStatus.failed);
      expect(t.summaryError, 'Interrupted');
      // Nothing left to interrupt.
      expect(await db.markInterruptedJobs(), 0);
    });

    test('summary save / fail / clear', () async {
      await db.insertRecording(rec('a', transcribed: true));
      await db.insertTranscript(const TranscriptsCompanion(id: Value('t'), recordingId: Value('a'), fullText: Value('hi')));
      await db.markSummaryFailed('t', error: 'Model timed out', model: 'm1');
      var t = (await db.getTranscriptForRecording('a'))!;
      expect(t.summaryStatus, SummaryStatus.failed);
      expect(t.summaryErrorModel, 'm1');
      expect(t.summaryErrorAt, isNotNull);

      await db.saveSummary('t', summary: 'Overview', summaryJson: '{}', model: 'm2', preset: 'standard', prompt: 'P {{transcript}}');
      t = (await db.getTranscriptForRecording('a'))!;
      expect(t.summaryStatus, SummaryStatus.idle);
      expect(t.summaryError, isNull);
      expect(t.summaryModel, 'm2');
      expect(t.summaryPrompt, 'P {{transcript}}');
      expect(t.summaryAt, isNotNull);

      await db.clearSummary('t');
      t = (await db.getTranscriptForRecording('a'))!;
      expect([t.summary, t.summaryJson, t.summaryModel, t.summaryAt, t.summaryPreset, t.summaryPrompt], everyElement(isNull));
    });
  });

  test('library counts and smart lists', () async {
    final now = DateTime.now();
    await db.insertRecording(rec('needs', transcribed: true, at: now)); // transcribed, no summary
    await db.insertTranscript(const TranscriptsCompanion(id: Value('t1'), recordingId: Value('needs'), fullText: Value('x')));
    await db.insertRecording(rec('done', transcribed: true, at: now.subtract(const Duration(days: 10))));
    await db.insertTranscript(const TranscriptsCompanion(id: Value('t2'), recordingId: Value('done'), fullText: Value('x'), summaryJson: Value('{"overview":"o"}')));
    await db.insertRecording(rec('running', at: now));
    await db.markJobRunning('running', JobStatus.transcribing);
    await db.insertRecording(rec('summarizing', transcribed: true, at: now));
    await db.insertTranscript(const TranscriptsCompanion(id: Value('t3'), recordingId: Value('summarizing'), fullText: Value('x')));
    await db.markSummaryRunning('t3');
    await db.insertRecording(rec('failed', at: now));
    await db.markJobFailed('failed', 'boom');
    await db.insertRecording(rec('raw', at: now.subtract(const Duration(days: 8))));

    final rows = await db.watchRecordingRows().first;
    final counts = LibraryCounts.from(rows);
    expect(counts.needsSummary, 1);
    expect(counts.inProgress, 2);
    expect(counts.failed, 1);
    expect(counts.notTranscribed, 1);
    expect(counts.thisWeek, 4);

    final weekStart = now.subtract(const Duration(days: 7));
    List<String> list(SmartList l) => [for (final r in rows) if (r.matches(l, weekStart: weekStart)) r.recording.id];
    expect(list(SmartList.needsSummary), ['needs']);
    expect(list(SmartList.inProgress).toSet(), {'running', 'summarizing'});
    expect(list(SmartList.failed), ['failed']);
    expect(list(SmartList.notTranscribed), ['raw']);
    for (final l in SmartList.values) {
      expect(counts.countOf(l), list(l).length, reason: '$l: the count matches the list');
    }

    expect(rows.length, 6);
    expect(rows.firstWhere((r) => r.recording.id == 'done').hasSummary, isTrue);
    expect(rows.firstWhere((r) => r.recording.id == 'raw').transcript, isNull);
  });

  test('getRecentRecordings: the newest few, as getAllRecordings orders them', () async {
    final now = DateTime.now();
    for (var i = 0; i < 7; i++) {
      await db.insertRecording(rec('r$i', at: now.subtract(Duration(hours: (i * 5) % 7))));
    }
    final all = (await db.getAllRecordings()).map((r) => r.id).toList();
    expect((await db.getRecentRecordings(5)).map((r) => r.id), all.take(5));
    expect(await db.getRecentRecordings(20), hasLength(7));
  });

  test('folder and tag counts', () async {
    await db.insertRecording(rec('a', folder: 'Work'));
    await db.insertRecording(rec('b', folder: 'Work'));
    await db.insertRecording(rec('c'));
    await db.insertTagsForRecording('a', ['meeting', 'budget']);
    await db.insertTagsForRecording('b', ['meeting']);
    await db.insertTagsForRecording('c', ['personal'], isAutoGenerated: false);

    expect(await db.watchFolderCounts().first, {'Work': 2, 'Default': 1});
    expect(await db.watchTagCounts().first, {'meeting': 2, 'budget': 1, 'personal': 1});
    expect(await db.getTagCountsForRecordings({'a', 'b'}), {'meeting': 2, 'budget': 1});
    expect(await db.getTagCountsForRecordings({}), isEmpty);
  });

  test('watchTagsByRecording: every recording\'s tags in one live query, same order as per recording', () async {
    await db.insertRecording(rec('a'));
    await db.insertRecording(rec('b'));
    await db.insertRecording(rec('c'));
    await db.insertTagsForRecording('b', ['zeta']);
    await db.insertTagsForRecording('a', ['meeting', 'budget']);
    await db.insertTagsForRecording('b', ['alpha']);

    final stream = db.watchTagsByRecording();
    final all = await stream.first;
    expect(all, {'a': ['meeting', 'budget'], 'b': ['zeta', 'alpha']}, reason: 'c has no tags: missing');
    for (final id in ['a', 'b', 'c']) {
      final one = (await db.watchTagsForRecording(id).first).map((t) => t.tag).toList();
      expect(all[id] ?? const <String>[], one, reason: 'the map gives what the per-recording query gave');
    }

    final next = stream.skip(1).first;
    await db.insertTagsForRecording('c', ['new']);
    expect((await next)['c'], ['new'], reason: 'a new tag reaches the map');
  });

  test('cost totals by operation / provider / range and recent activity', () async {
    final now = DateTime.now();
    await db.insertRecording(rec('a'));
    await db.insertUsageLog(log('transcription', 'openai', 1.0, recordingId: 'a', at: now.subtract(const Duration(days: 1))));
    await db.insertUsageLog(log('transcription', 'meta', 0.5, recordingId: 'a', at: now.subtract(const Duration(days: 20))));
    await db.insertUsageLog(log('summary', 'bedrock', 0.25, recordingId: 'a', at: now));
    await db.insertUsageLog(log('tagging', 'bedrock', 0.05, recordingId: 'gone', at: now));

    expect(await db.getTotalCost(), closeTo(1.8, 1e-9));
    final weekAgo = now.subtract(const Duration(days: 7));
    expect(await db.getTotalCost(from: weekAgo), closeTo(1.3, 1e-9));
    expect(await db.getCostTotalsByProvider(), {'openai': 1.0, 'meta': 0.5, 'bedrock': closeTo(0.3, 1e-9)});
    expect(await db.getCostTotalsByProvider(from: weekAgo), {'openai': 1.0, 'bedrock': closeTo(0.3, 1e-9)});
    expect(await db.getCostTotalsByOperation(), {'transcription': 1.5, 'summary': 0.25, 'tagging': 0.05});
    expect(await db.getCostTotalsByOperation(recordingId: 'a'), {'transcription': 1.5, 'summary': 0.25});
    expect((await db.getUsageLogsBetween(weekAgo, null)).length, 3);
    expect((await db.getUsageLogsBetween(null, weekAgo)).length, 1);

    final activity = await db.getRecentActivity(limit: 10);
    expect(activity.length, 4);
    expect(activity.first.log.operationType, anyOf('summary', 'tagging'));
    expect(activity.where((a) => a.recordingDeleted).single.log.operationType, 'tagging');
    expect(activity.where((a) => a.recordingTitle == 'Recording a').length, 3);
  });

  test('search: summaries, speaker filter, speaker labels', () async {
    await db.insertRecording(rec('a', transcribed: true));
    await db.insertRecording(rec('b', transcribed: true));
    await db.insertTranscript(const TranscriptsCompanion(id: Value('ta'), recordingId: Value('a'), fullText: Value('x'), summary: Value('Budget approved')));
    await db.insertTranscript(const TranscriptsCompanion(id: Value('tb'), recordingId: Value('b'), fullText: Value('x'), summaryJson: Value('{"overview":"Hiring plan"}')));
    await db.insertSegments([
      TranscriptSegmentsCompanion.insert(transcriptId: 'ta', speakerId: 's0', speakerLabel: 'Emma', startMs: 0, endMs: 1, segmentText: 'the budget is fine', orderIndex: 0),
      TranscriptSegmentsCompanion.insert(transcriptId: 'ta', speakerId: 's1', speakerLabel: 'Ben', startMs: 1, endMs: 2, segmentText: 'budget looks tight', orderIndex: 1),
      TranscriptSegmentsCompanion.insert(transcriptId: 'tb', speakerId: 's0', speakerLabel: 'Grace', startMs: 0, endMs: 1, segmentText: 'hire two people', orderIndex: 0),
    ]);

    expect((await db.searchSummaryTexts('budget')).keys.toSet(), {'a'});
    expect((await db.searchSummaryTexts('hiring'))['b'], (summaryJson: '{"overview":"Hiring plan"}', summary: null));
    expect(await db.searchSummaryTexts('zzz'), isEmpty);
    expect((await db.searchSegments('budget')).length, 2);
    expect((await db.searchSegments('budget', speakerLabel: 'Ben')).single.speakerLabel, 'Ben');
    expect((await db.searchSegments('', speakerLabel: 'Grace')).single.segmentText, 'hire two people');
    expect(await db.getDistinctSpeakerLabels(), ['Ben', 'Emma', 'Grace']);
    expect(await db.getSpeakerLabelsForRecording('a'), ['Emma', 'Ben']);
    expect(await db.getSpeakerLabelsForRecording('nope'), isEmpty);
  });

  test('search helpers: recording per transcript (orphans dropped) and speaker order by first line', () async {
    await db.insertRecording(rec('a', transcribed: true));
    await db.insertRecording(rec('b', transcribed: true));
    await db.insertTranscript(const TranscriptsCompanion(id: Value('ta'), recordingId: Value('a'), fullText: Value('x')));
    await db.insertTranscript(const TranscriptsCompanion(id: Value('tb'), recordingId: Value('b'), fullText: Value('x')));
    await db.insertTranscript(const TranscriptsCompanion(id: Value('tz'), recordingId: Value('gone'), fullText: Value('x')));
    TranscriptSegmentsCompanion seg(String tid, String speaker, int order) => TranscriptSegmentsCompanion.insert(
        transcriptId: tid, speakerId: speaker, speakerLabel: speaker, startMs: 0, endMs: 1, segmentText: 'x', orderIndex: order);
    // Written out of order: first appearance follows orderIndex, not rowid.
    await db.insertSegments([seg('ta', 's1', 3), seg('ta', 's2', 1), seg('ta', 's1', 2), seg('ta', 's3', 5), seg('tb', 's9', 0), seg('tz', 's1', 0)]);

    expect(await db.getRecordingIdsForTranscripts({'ta', 'tb', 'tz'}), {'ta': 'a', 'tb': 'b'});
    expect(await db.getRecordingIdsForTranscripts({}), isEmpty);
    final order = await db.getSpeakerOrderForTranscripts({'ta', 'tb'});
    expect(order, {'ta': ['s2', 's1', 's3'], 'tb': ['s9']});
    for (final tid in ['ta', 'tb']) {
      expect(order[tid], (await db.getSegments(tid)).map((s) => s.speakerId).toSet().toList(),
          reason: 'same order as walking every line');
    }
    expect(await db.getSpeakerOrderForTranscripts({}), isEmpty);
  });

  test('chat stats and updateChatMessage', () async {
    await db.insertRecording(rec('a'));
    await db.insertChatMessage(const ChatMessagesCompanion(id: Value('q1'), recordingId: Value('a'), role: Value('user'), content: Value('?'), model: Value('m')));
    await db.insertChatMessage(const ChatMessagesCompanion(id: Value('a1'), recordingId: Value('a'), role: Value('assistant'), content: Value('legacy'), model: Value('m')));
    await db.insertChatMessage(const ChatMessagesCompanion(id: Value('q2'), recordingId: Value('a'), role: Value('user'), content: Value('?'), model: Value('m')));
    await db.insertChatMessage(const ChatMessagesCompanion(id: Value('a2'), recordingId: Value('a'), role: Value('assistant'), content: Value('…'), model: Value('m'), costUsd: Value(0.01)));

    var stats = await db.getChatStats('a');
    expect(stats.questions, 2);
    expect(stats.costUsd, closeTo(0.01, 1e-9));

    await db.updateChatMessage(const ChatMessagesCompanion(id: Value('a2'), content: Value('partial'), stopped: Value(true), costUsd: Value(0.004)));
    final a2 = (await db.getChatMessages('a')).last;
    expect(a2.content, 'partial');
    expect(a2.stopped, isTrue);
    expect(a2.model, 'm');
    stats = await db.watchChatStats('a').first;
    expect(stats.costUsd, closeTo(0.004, 1e-9));

    await db.deleteChatMessages('a');
    expect((await db.getChatStats('a')).questions, 0);
  });

  test('storage totals and recordings between', () async {
    final now = DateTime.now();
    await db.insertRecording(rec('a', fileSize: 1000, at: now));
    await db.insertRecording(rec('b', fileSize: 2500, at: now.subtract(const Duration(days: 3))));
    await db.insertRecording(rec('c', fileSize: 10, at: now.subtract(const Duration(days: 30))));
    final totals = await db.getAudioStorageTotals();
    expect(totals.recordingCount, 3);
    expect(totals.audioBytes, 3510);
    final week = await db.getRecordingsBetween(now.subtract(const Duration(days: 7)), now.add(const Duration(seconds: 1)));
    expect(week.map((r) => r.id), ['a', 'b']);
  });

  group('speakers (merge / swap / restore / links)', () {
    Future<void> seed() async {
      await db.insertRecording(rec('a', transcribed: true));
      await db.insertTranscript(const TranscriptsCompanion(id: Value('t'), recordingId: Value('a'), fullText: Value('x')));
      await db.insertTranscript(const TranscriptsCompanion(id: Value('other'), recordingId: Value('zzz'), fullText: Value('x')));
      // Chunk 1: s0=Emma, s1=Ben. Chunk 2 (from 300000): s2 is really Emma, s3 Ben, and in
      // chunk 3 (from 600000) s0/s1 come back flipped.
      await db.insertSegments([
        TranscriptSegmentsCompanion.insert(transcriptId: 't', speakerId: 's0', speakerLabel: 'Emma', startMs: 0, endMs: 1000, segmentText: 'a', orderIndex: 0),
        TranscriptSegmentsCompanion.insert(transcriptId: 't', speakerId: 's1', speakerLabel: 'Ben', startMs: 1000, endMs: 2000, segmentText: 'b', orderIndex: 1),
        TranscriptSegmentsCompanion.insert(transcriptId: 't', speakerId: 's2', speakerLabel: 'Speaker 3', startMs: 300000, endMs: 301000, segmentText: 'c', orderIndex: 2),
        TranscriptSegmentsCompanion.insert(transcriptId: 't', speakerId: 's3', speakerLabel: 'Speaker 4', startMs: 301000, endMs: 302000, segmentText: 'd', orderIndex: 3),
        TranscriptSegmentsCompanion.insert(transcriptId: 't', speakerId: 's0', speakerLabel: 'Emma', startMs: 600000, endMs: 601000, segmentText: 'e', orderIndex: 4),
        TranscriptSegmentsCompanion.insert(transcriptId: 't', speakerId: 's1', speakerLabel: 'Ben', startMs: 601000, endMs: 602000, segmentText: 'f', orderIndex: 5),
        // Another transcript must never be touched.
        TranscriptSegmentsCompanion.insert(transcriptId: 'other', speakerId: 's2', speakerLabel: 'Other', startMs: 0, endMs: 1, segmentText: 'o', orderIndex: 0),
      ]);
    }

    Future<List<(String, String)>> speakers() async =>
        [for (final s in await db.getSegments('t')) (s.speakerId, s.speakerLabel)];

    test('mergeSpeakers folds one id into another with the target label, and restore undoes it', () async {
      await seed();
      final snap = await db.mergeSpeakers('t', from: 's2', to: 's0');
      expect(snap.map((s) => (s.speakerId, s.speakerLabel)), [('s2', 'Speaker 3')]);
      expect((await speakers())[2], ('s0', 'Emma'));
      expect((await db.getSegments('other')).single.speakerId, 's2', reason: 'other transcript untouched');

      await db.restoreSpeakerSnapshot(snap);
      expect((await speakers())[2], ('s2', 'Speaker 3'));
    });

    test('merge into a speaker with no segments keeps the id as label; same-id merge is a no-op', () async {
      await seed();
      final snap = await db.mergeSpeakers('t', from: 's3', to: 's9');
      expect(snap.length, 1);
      expect((await speakers())[3], ('s9', 's9'));
      expect(await db.mergeSpeakers('t', from: 's0', to: 's0'), isEmpty);
      expect(await db.mergeSpeakers('t', from: 'nobody', to: 's0'), isEmpty);
    });

    test('swapSpeakersFrom trades ids and labels from a point on, and restore undoes it', () async {
      await seed();
      final snap = await db.swapSpeakersFrom('t', fromMs: 600000, a: 's0', b: 's1');
      expect(snap.map((s) => s.segmentId).length, 2);
      final after = await speakers();
      expect(after.sublist(0, 2), [('s0', 'Emma'), ('s1', 'Ben')], reason: 'before fromMs unchanged');
      expect(after.sublist(4), [('s1', 'Ben'), ('s0', 'Emma')]);

      await db.restoreSpeakerSnapshot(snap);
      expect((await speakers()).sublist(4), [('s0', 'Emma'), ('s1', 'Ben')]);
      expect(await db.swapSpeakersFrom('t', fromMs: 0, a: 's0', b: 's0'), isEmpty);
      await db.restoreSpeakerSnapshot(const []); // no-op, must not throw
    });

    test('saveSpeakerLinks stores and clears the opaque string', () async {
      await seed();
      await db.saveSpeakerLinks('t', '{"links":[["s0","s2"]]}');
      expect((await db.getTranscriptForRecording('a'))!.speakerLinks, '{"links":[["s0","s2"]]}');
      await db.saveSpeakerLinks('t', null);
      expect((await db.getTranscriptForRecording('a'))!.speakerLinks, isNull);
    });
  });

  test('empty database gives zero totals', () async {
    expect(await db.getTotalCost(), 0);
    expect(await db.getCostTotalsByProvider(), isEmpty);
    expect((await db.getAudioStorageTotals()).audioBytes, 0);
    expect(await db.watchFolderCounts().first, isEmpty);
    final counts = LibraryCounts.from(await db.watchRecordingRows().first);
    expect(counts.needsSummary + counts.inProgress + counts.failed + counts.notTranscribed + counts.thisWeek, 0);
  });
}
