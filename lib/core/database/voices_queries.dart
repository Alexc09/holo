import 'dart:convert';

import 'package:drift/drift.dart';

import 'app_database.dart';

/// Voice profiles: the people picked and the saved matches.
extension VoiceQueries on AppDatabase {
  // Voice profiles (v9)

  /// The people picked for [recordingId]'s transcription (`VoicePick` JSON);
  /// null clears it (never picked).
  Future<void> setVoicePick(String recordingId, List<String>? profileIds) =>
      (update(recordings)..where((t) => t.id.equals(recordingId)))
          .write(RecordingsCompanion(voicePick: Value(profileIds == null ? null : jsonEncode(profileIds))));

  /// Saves the transcript's `VoiceMatches` JSON (null = no matches). This
  /// column only.
  Future<void> saveVoiceMatches(String transcriptId, String? json) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId)))
          .write(TranscriptsCompanion(voiceMatches: Value(json)));
}
