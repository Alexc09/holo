import 'package:drift/drift.dart';

import 'app_database.dart';

/// The schema migrations ([AppDatabase.migration] returns this).
extension AppDatabaseMigrations on AppDatabase {
  MigrationStrategy get migrationStrategy => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
    },
    onUpgrade: (Migrator m, int from, int to) async {
      if (from < 2) {
        await m.createTable(usageLogs);
      }
      if (from < 3) {
        await m.createTable(recordingTags);
      }
      if (from < 4) {
        await customStatement('CREATE INDEX IF NOT EXISTS idx_transcripts_recording_id ON transcripts (recording_id)');
        await customStatement('CREATE INDEX IF NOT EXISTS idx_segments_transcript_id ON transcript_segments (transcript_id)');
        await customStatement('CREATE INDEX IF NOT EXISTS idx_chat_messages_recording_id ON chat_messages (recording_id)');
        await customStatement('CREATE INDEX IF NOT EXISTS idx_usage_logs_recording_id ON usage_logs (recording_id)');
        await customStatement('CREATE INDEX IF NOT EXISTS idx_recording_tags_recording_id ON recording_tags (recording_id)');
      }
      if (from < 5) {
        // Persisted job state (N7 / D-H5 B)
        await m.addColumn(recordings, recordings.jobStatus);
        await m.addColumn(recordings, recordings.jobProgress);
        await m.addColumn(recordings, recordings.jobError);
        await m.addColumn(recordings, recordings.jobErrorAt);
        // Structured summary + metadata + failure state (N14, N15, D-R1)
        await m.addColumn(transcripts, transcripts.summaryJson);
        await m.addColumn(transcripts, transcripts.summaryAt);
        await m.addColumn(transcripts, transcripts.summaryPreset);
        await m.addColumn(transcripts, transcripts.summaryPrompt);
        await m.addColumn(transcripts, transcripts.summaryStatus);
        await m.addColumn(transcripts, transcripts.summaryError);
        await m.addColumn(transcripts, transcripts.summaryErrorAt);
        await m.addColumn(transcripts, transcripts.summaryErrorModel);
        // Chat per-answer cost, citations, stop (N20, N21, N22)
        await m.addColumn(chatMessages, chatMessages.costUsd);
        await m.addColumn(chatMessages, chatMessages.sources);
        await m.addColumn(chatMessages, chatMessages.stopped);
        // Date-range usage queries (N29)
        await customStatement('CREATE INDEX IF NOT EXISTS idx_usage_logs_created_at ON usage_logs (created_at)');
      }
      if (from < 6) {
        // Cross-chunk speaker links (D3 speaker fix)
        await m.addColumn(transcripts, transcripts.speakerLinks);
      }
      if (from < 7) {
        // Ask across recordings: a one-line gist, and the library chat
        await m.addColumn(transcripts, transcripts.gist);
        await m.createTable(libraryThreads);
        await m.createTable(libraryMessages);
        await customStatement('CREATE INDEX IF NOT EXISTS idx_library_messages_thread_id ON library_messages (thread_id)');
      }
      // v7 test builds only: from < 7 creates library_messages with it.
      if (from >= 7 && from < 8) {
        await m.addColumn(libraryMessages, libraryMessages.lookedIn);
      }
      if (from < 9) {
        // Voice profiles
        await m.createTable(voiceProfiles);
        await m.createTable(voiceProfileClips);
        await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_voice_profile_clips_profile_id ON voice_profile_clips (profile_id)');
        await m.addColumn(recordings, recordings.voicePick);
        await m.addColumn(transcripts, transcripts.voiceMatches);
      }
      if (from < 10) {
        // Transcribe again keeps the chat: each row names its transcript.
        // Until now Transcribe again deleted the chat, so every row is the
        // current transcript's.
        await m.addColumn(chatMessages, chatMessages.transcriptId);
        await customStatement('UPDATE chat_messages SET transcript_id = '
            '(SELECT t.id FROM transcripts t WHERE t.recording_id = chat_messages.recording_id LIMIT 1)');
      }
    },
    beforeOpen: (_) => _addAskFitColumns(),
  );

  /// 1.1.7.1: Ask reads only the picks that fit the model, and each thread
  /// keeps how many were left out. The schema stays at 10, because 1.1.8
  /// owns v11 to v13 (its v13 adds these same columns, each only when
  /// missing), so a phone going 1.1.7 → 1.1.7.1 → 1.1.8 never clashes. A
  /// fresh install gets them from createAll; a 1.1.7 database gets them
  /// here, on every open, only when missing. Every earlier question read
  /// all its picks: 0 and null.
  Future<void> _addAskFitColumns() async {
    final rows = await customSelect('PRAGMA table_info(library_threads)').get();
    final present = {for (final r in rows) r.read<String>('name')};
    final m = Migrator(this);
    for (final column in [libraryThreads.droppedPicks, libraryThreads.droppedForModel, libraryThreads.droppedForCapTokens]) {
      if (!present.contains(column.name)) await m.addColumn(libraryThreads, column);
    }
  }
}
