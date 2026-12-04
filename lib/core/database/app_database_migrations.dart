import 'package:drift/drift.dart';

import '../services/app_container.dart';
import 'app_database.dart';

/// The schema migrations ([AppDatabase.migration] returns this).
extension AppDatabaseMigrations on AppDatabase {
  MigrationStrategy get migrationStrategy => MigrationStrategy(
    // iPhone: before anything reads a recording, its audio path follows the
    // app to its new folder after a reinstall or update (app_container.dart).
    beforeOpen: (_) async {
      if (!appContainerMoves()) return;
      try {
        await rebaseMovedAudioPaths(await currentContainerPath());
      } catch (_) {
        // Never stops the database opening: a path left as it was only
        // shows that recording's audio as missing, as before this repair.
      }
    },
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
      if (from < 11) {
        // Transcribe again keeps the old transcript until the new one is saved.
        await m.createTable(heldTranscripts);
      }
      if (from < 12) {
        // Transcribe only keeps the summary, marked as from the earlier
        // transcript. Every summary so far was made from its own: null.
        await m.addColumn(transcripts, transcripts.summaryTranscriptId);
      }
      // from < 7 creates library_threads with these columns already.
      if (from >= 7 && from < 13) {
        // Ask reads only the picks that fit the model. Every earlier
        // question read all its picks: 0 and null. holo 1.1.7.1 adds the
        // same columns to a v10 database (it stays v10), so add only the
        // ones that aren't there yet.
        final have = {
          for (final r in await customSelect('PRAGMA table_info(library_threads)').get()) r.read<String>('name'),
        };
        for (final c in [libraryThreads.droppedPicks, libraryThreads.droppedForModel, libraryThreads.droppedForCapTokens]) {
          if (!have.contains(c.name)) await m.addColumn(libraryThreads, c);
        }
      }
    },
  );
}
