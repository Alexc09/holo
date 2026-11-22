import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'support/app_harness.dart';

/// The v4 schema exactly as drift created it for shipped installs (tables,
/// defaults, indexes), plus a realistic data set. The database is opened at
/// `user_version = 4`, so `AppDatabase` runs its v4 → v5 migration on it.
void seedV4(dynamic raw) {
  raw.execute('''
    CREATE TABLE recordings (
      id TEXT NOT NULL,
      title TEXT NOT NULL,
      folder TEXT NOT NULL DEFAULT 'Default',
      audio_file_path TEXT NOT NULL,
      duration_ms INTEGER NOT NULL DEFAULT 0,
      file_size INTEGER NOT NULL DEFAULT 0,
      is_transcribed INTEGER NOT NULL DEFAULT 0 CHECK (is_transcribed IN (0, 1)),
      created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
      PRIMARY KEY (id)
    )''');
  raw.execute('''
    CREATE TABLE transcripts (
      id TEXT NOT NULL,
      recording_id TEXT NOT NULL,
      full_text TEXT NOT NULL,
      summary TEXT NULL,
      summary_model TEXT NULL,
      created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
      PRIMARY KEY (id)
    )''');
  raw.execute('''
    CREATE TABLE transcript_segments (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      transcript_id TEXT NOT NULL,
      speaker_id TEXT NOT NULL,
      speaker_label TEXT NOT NULL,
      start_ms INTEGER NOT NULL,
      end_ms INTEGER NOT NULL,
      segment_text TEXT NOT NULL,
      order_index INTEGER NOT NULL
    )''');
  raw.execute('''
    CREATE TABLE chat_messages (
      id TEXT NOT NULL,
      recording_id TEXT NOT NULL,
      role TEXT NOT NULL,
      content TEXT NOT NULL,
      model TEXT NOT NULL,
      created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
      PRIMARY KEY (id)
    )''');
  raw.execute('''
    CREATE TABLE usage_logs (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      operation_type TEXT NOT NULL,
      model TEXT NOT NULL,
      provider TEXT NOT NULL,
      input_tokens INTEGER NOT NULL DEFAULT 0,
      output_tokens INTEGER NOT NULL DEFAULT 0,
      audio_duration_seconds INTEGER NOT NULL DEFAULT 0,
      cost_usd REAL NOT NULL,
      recording_id TEXT NULL,
      created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER))
    )''');
  raw.execute('''
    CREATE TABLE recording_tags (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      recording_id TEXT NOT NULL,
      tag TEXT NOT NULL,
      is_auto_generated INTEGER NOT NULL DEFAULT 1 CHECK (is_auto_generated IN (0, 1)),
      created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER))
    )''');
  raw.execute('CREATE INDEX idx_transcripts_recording_id ON transcripts (recording_id)');
  raw.execute('CREATE INDEX idx_segments_transcript_id ON transcript_segments (transcript_id)');
  raw.execute('CREATE INDEX idx_chat_messages_recording_id ON chat_messages (recording_id)');
  raw.execute('CREATE INDEX idx_usage_logs_recording_id ON usage_logs (recording_id)');
  raw.execute('CREATE INDEX idx_recording_tags_recording_id ON recording_tags (recording_id)');

  // Data: one transcribed + summarized recording with a chat, one plain one.
  raw.execute('''
    INSERT INTO recordings (id, title, folder, audio_file_path, duration_ms, file_size, is_transcribed, created_at)
    VALUES ('rec-1', 'Team sync', 'Work', '/data/holo/Team sync.m4a', 1835000, 2900000, 1, 1762400000),
           ('rec-2', 'Voice memo', 'Default', '/data/holo/Voice memo.m4a', 65000, 110000, 0, 1762300000)''');
  raw.execute('''
    INSERT INTO transcripts (id, recording_id, full_text, summary, summary_model, created_at)
    VALUES ('tr-1', 'rec-1', 'Okay let us start. The budget is fine.', 'The team agreed the budget is fine.', 'gpt-6-luna', 1762400100)''');
  raw.execute('''
    INSERT INTO transcript_segments (transcript_id, speaker_id, speaker_label, start_ms, end_ms, segment_text, order_index)
    VALUES ('tr-1', 'speaker_0', 'Emma', 0, 2500, 'Okay let us start.', 0),
           ('tr-1', 'speaker_1', 'Ben', 2500, 6000, 'The budget is fine.', 1)''');
  raw.execute('''
    INSERT INTO chat_messages (id, recording_id, role, content, model, created_at)
    VALUES ('msg-1', 'rec-1', 'user', 'What did Ben say?', 'gpt-6-luna', 1762400200),
           ('msg-2', 'rec-1', 'assistant', 'Ben said the budget is fine.', 'gpt-6-luna', 1762400205)''');
  raw.execute('''
    INSERT INTO usage_logs (operation_type, model, provider, input_tokens, output_tokens, audio_duration_seconds, cost_usd, recording_id, created_at)
    VALUES ('transcription', 'gpt-4o-transcribe-diarize', 'openai', 0, 0, 1835, 0.18, 'rec-1', 1762400050),
           ('summary', 'gpt-6-luna', 'openai', 900, 120, 0, 0.004, 'rec-1', 1762400100),
           ('chat', 'gpt-6-luna', 'openai', 1200, 40, 0, 0.003, 'rec-1', 1762400205),
           ('tagging', 'global.anthropic.claude-haiku-5-5', 'bedrock', 800, 10, 0, 0.001, 'rec-1', 1762400060)''');
  raw.execute('''
    INSERT INTO recording_tags (recording_id, tag, is_auto_generated, created_at)
    VALUES ('rec-1', 'meeting', 1, 1762400060), ('rec-1', 'important', 0, 1762400070)''');
  raw.execute('PRAGMA user_version = 4');
}

/// A v5 database as the first Holo redesign build shipped it: the v4 shape
/// plus the v5 columns, at `user_version = 5`.
void seedV5(dynamic raw) {
  seedV4(raw);
  for (final sql in [
    "ALTER TABLE recordings ADD COLUMN job_status TEXT NOT NULL DEFAULT 'idle'",
    'ALTER TABLE recordings ADD COLUMN job_progress REAL NULL',
    'ALTER TABLE recordings ADD COLUMN job_error TEXT NULL',
    'ALTER TABLE recordings ADD COLUMN job_error_at INTEGER NULL',
    'ALTER TABLE transcripts ADD COLUMN summary_json TEXT NULL',
    'ALTER TABLE transcripts ADD COLUMN summary_at INTEGER NULL',
    'ALTER TABLE transcripts ADD COLUMN summary_preset TEXT NULL',
    'ALTER TABLE transcripts ADD COLUMN summary_prompt TEXT NULL',
    "ALTER TABLE transcripts ADD COLUMN summary_status TEXT NOT NULL DEFAULT 'idle'",
    'ALTER TABLE transcripts ADD COLUMN summary_error TEXT NULL',
    'ALTER TABLE transcripts ADD COLUMN summary_error_at INTEGER NULL',
    'ALTER TABLE transcripts ADD COLUMN summary_error_model TEXT NULL',
    'ALTER TABLE chat_messages ADD COLUMN cost_usd REAL NULL',
    'ALTER TABLE chat_messages ADD COLUMN sources TEXT NULL',
    'ALTER TABLE chat_messages ADD COLUMN stopped INTEGER NOT NULL DEFAULT 0 CHECK (stopped IN (0, 1))',
    'CREATE INDEX idx_usage_logs_created_at ON usage_logs (created_at)',
  ]) {
    raw.execute(sql);
  }
  raw.execute("UPDATE recordings SET job_status = 'failed', job_error = 'Key rejected' WHERE id = 'rec-2'");
  raw.execute("UPDATE transcripts SET summary_json = '{\"overview\":\"o\"}', summary_preset = 'brief' WHERE id = 'tr-1'");
  raw.execute('PRAGMA user_version = 5');
}

/// A v6 database as holo 1.1.2 shipped it: v5 plus `speaker_links`, at
/// `user_version = 6`.
void seedV6(dynamic raw) {
  seedV5(raw);
  raw.execute('ALTER TABLE transcripts ADD COLUMN speaker_links TEXT NULL');
  raw.execute('PRAGMA user_version = 6');
}

/// A v7 database as the 1.1.3 QA builds made it: v6 plus the gist and the
/// library chat (no `looked_in` yet), at `user_version = 7`.
void seedV7(dynamic raw) {
  seedV6(raw);
  for (final sql in [
    'ALTER TABLE transcripts ADD COLUMN gist TEXT NULL',
    'CREATE TABLE library_threads (id TEXT NOT NULL, scope TEXT NOT NULL, recording_ids TEXT NULL, '
        'scope_count INTEGER NOT NULL DEFAULT 0, picked INTEGER NOT NULL DEFAULT 0 CHECK (picked IN (0, 1)), '
        "created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)), PRIMARY KEY (id))",
    'CREATE TABLE library_messages (id TEXT NOT NULL, thread_id TEXT NOT NULL, role TEXT NOT NULL, '
        "content TEXT NOT NULL, model TEXT NOT NULL, created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)), "
        'cost_usd REAL NULL, sources TEXT NULL, stopped INTEGER NOT NULL DEFAULT 0 CHECK (stopped IN (0, 1)), PRIMARY KEY (id))',
    'CREATE INDEX idx_library_messages_thread_id ON library_messages (thread_id)',
    "INSERT INTO library_threads (id, scope, recording_ids, scope_count, picked) VALUES ('th-1', '{\"kind\":\"all\"}', '[\"rec-1\"]', 4, 1)",
    "INSERT INTO library_messages (id, thread_id, role, content, model) VALUES "
        "('lm-1', 'th-1', 'user', 'Budget?', 'gpt-6-luna'), ('lm-2', 'th-1', 'assistant', 'It is fine.', 'gpt-6-luna')",
  ]) {
    raw.execute(sql);
  }
  raw.execute('PRAGMA user_version = 7');
}

/// A v8 database as holo 1.1.3–1.1.6 shipped it: v7 plus `looked_in`, at
/// `user_version = 8`.
void seedV8(dynamic raw) {
  seedV7(raw);
  raw.execute('ALTER TABLE library_messages ADD COLUMN looked_in INTEGER NULL');
  raw.execute('PRAGMA user_version = 8');
}

/// [seedV8] plus the v9 voice profiles exactly as drift creates them, at
/// `user_version = 9`.
void seedV9(dynamic raw) {
  seedV8(raw);
  raw.execute('CREATE TABLE "voice_profiles" ("id" TEXT NOT NULL, "name" TEXT NOT NULL, '
      '"color_index" INTEGER NOT NULL DEFAULT 0, "sort_order" INTEGER NOT NULL DEFAULT 0, '
      '"created_at" INTEGER NOT NULL DEFAULT (CAST(strftime(\'%s\', CURRENT_TIMESTAMP) AS INTEGER)), PRIMARY KEY ("id"))');
  raw.execute('CREATE TABLE "voice_profile_clips" ("id" TEXT NOT NULL, "profile_id" TEXT NOT NULL, '
      '"file_name" TEXT NOT NULL, "duration_ms" INTEGER NOT NULL, "source" TEXT NOT NULL, "recording_id" TEXT NULL, '
      '"source_title" TEXT NULL, "source_start_ms" INTEGER NULL, "order_index" INTEGER NOT NULL DEFAULT 0, '
      '"created_at" INTEGER NOT NULL DEFAULT (CAST(strftime(\'%s\', CURRENT_TIMESTAMP) AS INTEGER)), PRIMARY KEY ("id"))');
  raw.execute('CREATE INDEX idx_voice_profile_clips_profile_id ON voice_profile_clips (profile_id)');
  raw.execute('ALTER TABLE recordings ADD COLUMN voice_pick TEXT NULL');
  raw.execute('ALTER TABLE transcripts ADD COLUMN voice_matches TEXT NULL');
  // A chat on a recording that has no transcript any more (not possible in
  // the app; the backfill must leave it null).
  raw.execute('''
    INSERT INTO chat_messages (id, recording_id, role, content, model, created_at)
    VALUES ('msg-x', 'rec-2', 'user', 'Anything?', 'gpt-6-luna', 1762400300)''');
  raw.execute('PRAGMA user_version = 9');
}

/// [seedV9] plus v10's chat `transcript_id`, at `user_version = 10`.
void seedV10(dynamic raw) {
  seedV9(raw);
  raw.execute('ALTER TABLE chat_messages ADD COLUMN transcript_id TEXT NULL');
  raw.execute('PRAGMA user_version = 10');
}

/// [seedV10] plus v11's held_transcripts, with a summary on rec-1's
/// transcript, at `user_version = 11`.
void seedV11(dynamic raw) {
  seedV10(raw);
  raw.execute('CREATE TABLE "held_transcripts" ("recording_id" TEXT NOT NULL, "held" TEXT NOT NULL, '
      '"created_at" INTEGER NOT NULL DEFAULT (CAST(strftime(\'%s\', CURRENT_TIMESTAMP) AS INTEGER)), '
      'PRIMARY KEY ("recording_id"))');
  raw.execute("UPDATE transcripts SET summary = 'Budget due Monday.' WHERE id = 'tr-1'");
  raw.execute('PRAGMA user_version = 11');
}

/// [seedV11] plus v12's summary_transcript_id, at `user_version = 12`. Its
/// library thread th-1 (from [seedV6]) read all its picks.
void seedV12(dynamic raw) {
  seedV11(raw);
  raw.execute('ALTER TABLE transcripts ADD COLUMN summary_transcript_id TEXT NULL');
  raw.execute('PRAGMA user_version = 12');
}

/// holo 1.1.7.1: [seedV10] plus the three Ask columns of v13, still at
/// `user_version = 10` (1.1.7.1 adds them without a new version). Its
/// thread th-1 left 2 picks out over Ask's limit.
void seedV10With1171(dynamic raw) {
  seedV10(raw);
  raw.execute('ALTER TABLE library_threads ADD COLUMN dropped_picks INTEGER NOT NULL DEFAULT 0');
  raw.execute('ALTER TABLE library_threads ADD COLUMN dropped_for_model TEXT NULL');
  raw.execute('ALTER TABLE library_threads ADD COLUMN dropped_for_cap_tokens INTEGER NULL');
  raw.execute("UPDATE library_threads SET dropped_picks = 2, dropped_for_cap_tokens = 200000 WHERE id = 'th-1'");
}

const _tables = [
  'recordings',
  'transcripts',
  'transcript_segments',
  'chat_messages',
  'usage_logs',
  'recording_tags',
  'library_threads',
  'library_messages',
  'voice_profiles',
  'voice_profile_clips',
  'held_transcripts',
];

Future<List<String>> columnsOf(AppDatabase db, String table) async {
  final rows = await db.customSelect('PRAGMA table_info($table)').get();
  return rows.map((r) => r.read<String>('name')).toList()..sort();
}

Future<List<String>> indexesOf(AppDatabase db, String table) async {
  final rows = await db.customSelect('PRAGMA index_list($table)').get();
  return rows.map((r) => r.read<String>('name')).where((n) => !n.startsWith('sqlite_')).toList()..sort();
}

void main() {
  late AppDatabase migrated;
  late AppDatabase fresh;

  setUpAll(() {
    // Each test opens two independent in-memory databases on purpose.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() {
    migrated = AppDatabase.forTesting(NativeDatabase.memory(setup: seedV4));
    fresh = memoryDb();
  });

  tearDown(() async {
    await migrated.close();
    await fresh.close();
  });

  test('v4 → v13 bumps user_version and ends with the same schema as a fresh install', () async {
    final version = await migrated.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 13);

    for (final table in _tables) {
      expect(await columnsOf(migrated, table), await columnsOf(fresh, table), reason: 'columns of $table');
      expect(await indexesOf(migrated, table), await indexesOf(fresh, table), reason: 'indexes of $table');
    }
  });

  test('existing rows survive and new columns default sensibly', () async {
    final recs = await migrated.getAllRecordings();
    expect(recs.map((r) => r.id), ['rec-1', 'rec-2']);
    final rec1 = recs.first;
    expect(rec1.title, 'Team sync');
    expect(rec1.folder, 'Work');
    expect(rec1.durationMs, 1835000);
    expect(rec1.fileSize, 2900000);
    expect(rec1.isTranscribed, isTrue);
    expect(rec1.createdAt.millisecondsSinceEpoch ~/ 1000, 1762400000);
    expect(rec1.jobStatus, JobStatus.idle);
    expect(rec1.jobProgress, isNull);
    expect(rec1.jobError, isNull);
    expect(rec1.jobErrorAt, isNull);
    expect(recs[1].isTranscribed, isFalse);
    expect(recs[1].jobStatus, JobStatus.idle);

    final tr = (await migrated.getTranscriptForRecording('rec-1'))!;
    expect(tr.id, 'tr-1');
    expect(tr.fullText, 'Okay let us start. The budget is fine.');
    expect(tr.summary, 'The team agreed the budget is fine.');
    expect(tr.summaryModel, 'gpt-6-luna');
    expect(tr.summaryJson, isNull);
    expect(tr.summaryAt, isNull);
    expect(tr.summaryPreset, isNull);
    expect(tr.summaryPrompt, isNull);
    expect(tr.summaryStatus, SummaryStatus.idle);
    expect(tr.summaryError, isNull);
    expect(tr.summaryErrorAt, isNull);
    expect(tr.summaryErrorModel, isNull);
    expect(tr.speakerLinks, isNull);
    expect(tr.gist, isNull);

    final segs = await migrated.getSegments('tr-1');
    expect(segs.map((s) => s.speakerLabel), ['Emma', 'Ben']);
    expect(segs.map((s) => s.segmentText), ['Okay let us start.', 'The budget is fine.']);

    final msgs = await migrated.getChatMessages('rec-1');
    expect(msgs.map((m) => m.id), ['msg-1', 'msg-2']);
    expect(msgs.map((m) => m.role), ['user', 'assistant']);
    expect(msgs.every((m) => m.costUsd == null), isTrue);
    expect(msgs.every((m) => m.sources == null), isTrue);
    expect(msgs.every((m) => m.stopped == false), isTrue);

    final logs = await migrated.getAllUsageLogs();
    expect(logs.length, 4);
    expect(await migrated.getTotalCost(), closeTo(0.188, 1e-9));

    final tags = await migrated.getTagsForRecording('rec-1');
    expect(tags.map((t) => t.tag).toSet(), {'meeting', 'important'});
    expect(tags.firstWhere((t) => t.tag == 'important').isAutoGenerated, isFalse);
  });

  test('old rows show up correctly in the smart lists', () async {
    final counts = LibraryCounts.from(await migrated.watchRecordingRows().first);
    expect(counts.needsSummary, 0); // rec-1 has a plain-text summary
    expect(counts.inProgress, 0);
    expect(counts.failed, 0);
    expect(counts.notTranscribed, 1); // rec-2
  });

  test('v5 columns are writable after the migration', () async {
    await migrated.markJobFailed('rec-2', 'Key rejected');
    final rec2 = await migrated.getRecording('rec-2');
    expect(rec2!.jobStatus, JobStatus.failed);
    expect(rec2.jobError, 'Key rejected');
    expect(rec2.jobErrorAt, isNotNull);

    await migrated.saveSummary('tr-1',
        summary: 'Overview.', summaryJson: '{"overview":"Overview."}', model: 'm', preset: 'brief', prompt: 'p');
    final tr = (await migrated.getTranscriptForRecording('rec-1'))!;
    expect(tr.summaryJson, '{"overview":"Overview."}');
    expect(tr.summaryPreset, 'brief');
    expect(tr.summaryAt, isNotNull);

    await migrated.insertChatMessage(const ChatMessagesCompanion(
      id: Value('msg-3'),
      recordingId: Value('rec-1'),
      role: Value('assistant'),
      content: Value('Partial…'),
      model: Value('m'),
      costUsd: Value(0.002),
      sources: Value('[1, 2]'),
      stopped: Value(true),
    ));
    final msg3 = (await migrated.getChatMessages('rec-1')).last;
    expect(msg3.costUsd, 0.002);
    expect(msg3.sources, '[1, 2]');
    expect(msg3.stopped, isTrue);
  });

  test('v5 → v13 keeps v5 data, adds speaker_links (null), same schema as fresh', () async {
    final db5 = AppDatabase.forTesting(NativeDatabase.memory(setup: seedV5));
    addTearDown(db5.close);
    final version = await db5.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 13);
    for (final table in _tables) {
      expect(await columnsOf(db5, table), await columnsOf(fresh, table), reason: 'columns of $table');
      expect(await indexesOf(db5, table), await indexesOf(fresh, table), reason: 'indexes of $table');
    }
    final rec2 = (await db5.getRecording('rec-2'))!;
    expect(rec2.jobStatus, JobStatus.failed);
    expect(rec2.jobError, 'Key rejected');
    final tr = (await db5.getTranscriptForRecording('rec-1'))!;
    expect(tr.summaryJson, '{"overview":"o"}');
    expect(tr.summaryPreset, 'brief');
    expect(tr.speakerLinks, isNull);
    await db5.saveSpeakerLinks('tr-1', '{"v":1}');
    expect((await db5.getTranscriptForRecording('rec-1'))!.speakerLinks, '{"v":1}');
  });

  test('v6 → v13 (holo 1.1.2 → 1.1.3) adds the gist and the library chat; old data stays', () async {
    final db6 = AppDatabase.forTesting(NativeDatabase.memory(setup: seedV6));
    addTearDown(db6.close);
    final version = await db6.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 13);
    for (final table in _tables) {
      expect(await columnsOf(db6, table), await columnsOf(fresh, table), reason: 'columns of $table');
      expect(await indexesOf(db6, table), await indexesOf(fresh, table), reason: 'indexes of $table');
    }
    expect(await indexesOf(db6, 'library_messages'), ['idx_library_messages_thread_id']);
    final tr = (await db6.getTranscriptForRecording('rec-1'))!;
    expect(tr.summaryJson, '{"overview":"o"}');
    expect(tr.gist, isNull);
    expect((await db6.getChatMessages('rec-1')).map((m) => m.id), ['msg-1', 'msg-2']);
    expect(await db6.getLibraryThreads(), isEmpty);

    await db6.saveGist('tr-1', 'Team sync about the budget.');
    expect((await db6.getTranscriptForRecording('rec-1'))!.gist, 'Team sync about the budget.');
    await db6.insertLibraryThread(LibraryThreadsCompanion.insert(id: 'th', scope: '{"kind":"all"}'));
    await db6.insertLibraryMessage(LibraryMessagesCompanion.insert(
        id: 'm1', threadId: 'th', role: 'user', content: 'Budget?', model: 'gpt-6-luna'));
    expect((await db6.getLibraryMessages()).single.content, 'Budget?');
    expect((await db6.getLibraryMessages()).single.lookedIn, isNull);
  });

  test('v7 → v13 (1.1.3 QA builds) adds looked_in; library chat stays', () async {
    final db7 = AppDatabase.forTesting(NativeDatabase.memory(setup: seedV7));
    addTearDown(db7.close);
    final version = await db7.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 13);
    for (final table in _tables) {
      expect(await columnsOf(db7, table), await columnsOf(fresh, table), reason: 'columns of $table');
      expect(await indexesOf(db7, table), await indexesOf(fresh, table), reason: 'indexes of $table');
    }
    final msgs = await db7.getLibraryMessages();
    expect(msgs.map((m) => m.content), ['Budget?', 'It is fine.']);
    expect(msgs.every((m) => m.lookedIn == null), isTrue);
    expect((await db7.getLibraryThread('th-1'))!.scopeCount, 4);
    await db7.insertLibraryMessage(LibraryMessagesCompanion.insert(
        id: 'lm-3', threadId: 'th-1', role: 'assistant', content: 'Again.', model: 'gpt-6-luna', lookedIn: const Value(3)));
    expect((await db7.getLibraryMessages()).last.lookedIn, 3);
  });

  test('v8 → v13 (holo 1.1.6 → voice profiles) adds the voice tables and columns; old data stays', () async {
    final db8 = AppDatabase.forTesting(NativeDatabase.memory(setup: seedV8));
    addTearDown(db8.close);
    final version = await db8.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 13);
    for (final table in _tables) {
      expect(await columnsOf(db8, table), await columnsOf(fresh, table), reason: 'columns of $table');
      expect(await indexesOf(db8, table), await indexesOf(fresh, table), reason: 'indexes of $table');
    }
    expect(await indexesOf(db8, 'voice_profile_clips'), ['idx_voice_profile_clips_profile_id']);
    final rec = (await db8.getRecording('rec-1'))!;
    expect(rec.title, 'Team sync');
    expect(rec.voicePick, isNull);
    final tr = (await db8.getTranscriptForRecording('rec-1'))!;
    expect(tr.voiceMatches, isNull);
    expect((await db8.getLibraryMessages()).map((m) => m.content), ['Budget?', 'It is fine.']);

    await db8.setVoicePick('rec-1', ['p1', 'p2']);
    expect((await db8.getRecording('rec-1'))!.voicePick, '["p1","p2"]');
    await db8.saveVoiceMatches('tr-1', '{"v":1}');
    expect((await db8.getTranscriptForRecording('rec-1'))!.voiceMatches, '{"v":1}');
    await db8.into(db8.voiceProfiles).insert(VoiceProfilesCompanion.insert(id: 'p1', name: 'Sarah'));
    await db8.into(db8.voiceProfileClips).insert(VoiceProfileClipsCompanion.insert(
        id: 'c1', profileId: 'p1', fileName: 'p1/c1.m4a', durationMs: 8400, source: VoiceClipSource.recording));
    final clip = await db8.select(db8.voiceProfileClips).getSingle();
    expect(clip.source, VoiceClipSource.recording);
    expect(clip.orderIndex, 0);
  });

  test('v9 → v10 (Transcribe again keeps the chat) pins each message to its recording\'s transcript; same schema as fresh',
      () async {
    final db9 = AppDatabase.forTesting(NativeDatabase.memory(setup: seedV9));
    addTearDown(db9.close);
    final version = await db9.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 13);
    for (final table in _tables) {
      expect(await columnsOf(db9, table), await columnsOf(fresh, table), reason: 'columns of $table');
      expect(await indexesOf(db9, table), await indexesOf(fresh, table), reason: 'indexes of $table');
    }
    expect([for (final m in await db9.getChatMessages('rec-1')) (m.id, m.transcriptId)], [('msg-1', 'tr-1'), ('msg-2', 'tr-1')]);
    expect((await db9.getChatMessages('rec-2')).single.transcriptId, isNull, reason: 'no transcript: counts as current');
  });

  test('v10 → v11 (Transcribe again keeps the old transcript) adds held_transcripts, empty; same schema as fresh', () async {
    final db10 = AppDatabase.forTesting(NativeDatabase.memory(setup: seedV10));
    addTearDown(db10.close);
    final version = await db10.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 13);
    for (final table in _tables) {
      expect(await columnsOf(db10, table), await columnsOf(fresh, table), reason: 'columns of $table');
      expect(await indexesOf(db10, table), await indexesOf(fresh, table), reason: 'indexes of $table');
    }
    expect(await db10.select(db10.heldTranscripts).get(), isEmpty);
    expect(await db10.getTranscriptForRecording('rec-1'), isNotNull, reason: 'old data stays');
  });

  test('v11 → v13 (Transcribe only keeps the summary) adds summary_transcript_id, null; same schema as fresh', () async {
    final db11 = AppDatabase.forTesting(NativeDatabase.memory(setup: seedV11));
    addTearDown(db11.close);
    final version = await db11.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 13);
    for (final table in _tables) {
      expect(await columnsOf(db11, table), await columnsOf(fresh, table), reason: 'columns of $table');
      expect(await indexesOf(db11, table), await indexesOf(fresh, table), reason: 'indexes of $table');
    }
    final t = (await db11.getTranscriptForRecording('rec-1'))!;
    expect((t.summary, t.summaryTranscriptId, t.isSummaryFromEarlier), ('Budget due Monday.', null, false),
        reason: 'every summary so far was made from its own transcript');
  });

  test('v12 → v13 (Ask reads only the picks that fit the model) adds dropped_picks 0, dropped_for_model and dropped_for_cap_tokens null; same schema as fresh',
      () async {
    final db12 = AppDatabase.forTesting(NativeDatabase.memory(setup: seedV12));
    addTearDown(db12.close);
    final version = await db12.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 13);
    for (final table in _tables) {
      expect(await columnsOf(db12, table), await columnsOf(fresh, table), reason: 'columns of $table');
      expect(await indexesOf(db12, table), await indexesOf(fresh, table), reason: 'indexes of $table');
    }
    final thread = (await db12.getLibraryThread('th-1'))!;
    expect((thread.recordingIds, thread.scopeCount, thread.picked, thread.droppedPicks, thread.droppedForModel, thread.droppedForCapTokens),
        ('["rec-1"]', 4, true, 0, null, null),
        reason: 'every earlier question read all its picks');
    await db12.updateLibraryThread(
        const LibraryThreadsCompanion(id: Value('th-1'), droppedPicks: Value(3), droppedForCapTokens: Value(200000)));
    final after = (await db12.getLibraryThread('th-1'))!;
    expect((after.droppedPicks, after.droppedForModel, after.droppedForCapTokens), (3, null, 200000));
  });

  test('1.1.7.1 (v10 with the Ask columns) → v13 keeps them and what they hold; same schema as fresh', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: seedV10With1171));
    addTearDown(db.close);
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 13);
    for (final table in _tables) {
      expect(await columnsOf(db, table), await columnsOf(fresh, table), reason: 'columns of $table');
      expect(await indexesOf(db, table), await indexesOf(fresh, table), reason: 'indexes of $table');
    }
    final thread = (await db.getLibraryThread('th-1'))!;
    expect((thread.droppedPicks, thread.droppedForModel, thread.droppedForCapTokens), (2, null, 200000));
  });
}
