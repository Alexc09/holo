import 'package:drift/drift.dart';

import 'app_database.dart';

/// Recordings: lists, folders, job state, storage totals.
extension RecordingQueries on AppDatabase {
  // Recording queries
  Future<List<Recording>> getAllRecordings() =>
      (select(recordings)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).get();

  /// The [limit] newest recordings, newest first (the recent-recordings
  /// widget).
  Future<List<Recording>> getRecentRecordings(int limit) =>
      (select(recordings)
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
            ..limit(limit))
          .get();

  Stream<List<Recording>> watchAllRecordings() =>
      (select(recordings)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).watch();

  Future<List<String>> getDistinctFolders() async {
    final query = selectOnly(recordings, distinct: true)..addColumns([recordings.folder]);
    final results = await query.get();
    return results.map((row) => row.read(recordings.folder)!).toList();
  }

  Stream<List<Recording>> watchRecordingsByFolder(String folder) =>
      (select(recordings)
            ..where((t) => t.folder.equals(folder))
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
          .watch();

  Future<Recording?> getRecording(String id) =>
      (select(recordings)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// The recording whose audio is at [path] (first match), if any.
  Future<Recording?> getRecordingByAudioPath(String path) =>
      (select(recordings)
            ..where((t) => t.audioFilePath.equals(path))
            ..limit(1))
          .getSingleOrNull();

  Future<int> insertRecording(RecordingsCompanion entry) =>
      into(recordings).insert(entry);

  /// "Transcribe again" (D-R10): drops the transcript, its segments and the
  /// AI-generated tags; keeps the chat, manual tags and usage logs. The chat's
  /// rows keep the old transcript's id, so they show as from an older
  /// transcript (ChatState.isOld). Leaves the recording not transcribed with
  /// an idle job so the caller can start a fresh transcription.
  Future<void> resetTranscription(String recordingId) async {
    await transaction(() async {
      final transcript = await getTranscriptForRecording(recordingId);
      if (transcript != null) {
        await (delete(transcriptSegments)..where((t) => t.transcriptId.equals(transcript.id))).go();
        await (delete(transcripts)..where((t) => t.id.equals(transcript.id))).go();
        // A row with no transcript id counts as the current one: pin it to this one.
        await (update(chatMessages)..where((t) => t.recordingId.equals(recordingId) & t.transcriptId.isNull()))
            .write(ChatMessagesCompanion(transcriptId: Value(transcript.id)));
      }
      await deleteAutoTagsForRecording(recordingId);
      await (update(recordings)..where((t) => t.id.equals(recordingId))).write(const RecordingsCompanion(
        isTranscribed: Value(false),
        jobStatus: Value(JobStatus.idle),
        jobProgress: Value(null),
        jobError: Value(null),
        jobErrorAt: Value(null),
      ));
    });
  }

  Future<int> renameFolder(String oldName, String newName) =>
      (update(recordings)..where((t) => t.folder.equals(oldName)))
          .write(RecordingsCompanion(folder: Value(newName)));

  Future<List<Recording>> getRecordingsInFolder(String folder) =>
      (select(recordings)..where((t) => t.folder.equals(folder))).get();

  Future<int> moveRecordingsToFolder(String fromFolder, String toFolder) =>
      (update(recordings)..where((t) => t.folder.equals(fromFolder)))
          .write(RecordingsCompanion(folder: Value(toFolder)));

  Future<List<Recording>> getRecordingsBetween(DateTime from, DateTime to) =>
      (select(recordings)
            ..where((t) => t.createdAt.isBiggerOrEqualValue(from) & t.createdAt.isSmallerThanValue(to))
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
          .get();

  // Job status (persisted so Retry survives a restart, N7)
  Future<void> markJobRunning(String recordingId, JobStatus status) =>
      (update(recordings)..where((t) => t.id.equals(recordingId))).write(RecordingsCompanion(
        jobStatus: Value(status),
        jobProgress: const Value(null),
        jobError: const Value(null),
        jobErrorAt: const Value(null),
      ));

  Future<void> updateJobProgress(String recordingId, double progress) =>
      (update(recordings)..where((t) => t.id.equals(recordingId)))
          .write(RecordingsCompanion(jobProgress: Value(progress.clamp(0.0, 1.0))));

  Future<void> markJobFailed(String recordingId, String error) =>
      (update(recordings)..where((t) => t.id.equals(recordingId))).write(RecordingsCompanion(
        jobStatus: const Value(JobStatus.failed),
        jobProgress: const Value(null),
        jobError: Value(error),
        jobErrorAt: Value(DateTime.now()),
      ));

  Future<void> markJobDone(String recordingId) =>
      (update(recordings)..where((t) => t.id.equals(recordingId))).write(const RecordingsCompanion(
        isTranscribed: Value(true),
        jobStatus: Value(JobStatus.idle),
        jobProgress: Value(null),
        jobError: Value(null),
        jobErrorAt: Value(null),
      ));

  Future<void> markJobIdle(String recordingId) =>
      (update(recordings)..where((t) => t.id.equals(recordingId))).write(const RecordingsCompanion(
        jobStatus: Value(JobStatus.idle),
        jobProgress: Value(null),
        jobError: Value(null),
        jobErrorAt: Value(null),
      ));

  /// Call once at app start: jobs that were still "running" when the process
  /// died become failed with [error], so rows never spin forever. Returns the
  /// number of rows changed (recordings + transcripts).
  Future<int> markInterruptedJobs({String error = 'Interrupted — the app was closed while working'}) async {
    final now = DateTime.now();
    final a = await (update(recordings)
          ..where((t) => t.jobStatus.isInValues([JobStatus.importing, JobStatus.transcribing])))
        .write(RecordingsCompanion(
      jobStatus: const Value(JobStatus.failed),
      jobProgress: const Value(null),
      jobError: Value(error),
      jobErrorAt: Value(now),
    ));
    final b = await (update(transcripts)..where((t) => t.summaryStatus.equalsValue(SummaryStatus.running)))
        .write(TranscriptsCompanion(
      summaryStatus: const Value(SummaryStatus.failed),
      summaryError: Value(error),
      summaryErrorAt: Value(now),
    ));
    return a + b;
  }

  /// folder → number of recordings in it. Folders with no recordings are not
  /// listed; merge with the `custom_folders` pref for those.
  Stream<Map<String, int>> watchFolderCounts() {
    final count = recordings.id.count();
    final query = selectOnly(recordings)
      ..addColumns([recordings.folder, count])
      ..groupBy([recordings.folder]);
    return query.watch().map((rows) => {
          for (final r in rows) r.read(recordings.folder)!: r.read(count) ?? 0,
        });
  }

  // Storage
  Future<AudioStorageTotals> getAudioStorageTotals() async {
    final count = recordings.id.count();
    final bytes = recordings.fileSize.sum();
    final row = await (selectOnly(recordings)..addColumns([count, bytes])).getSingle();
    return AudioStorageTotals(recordingCount: row.read(count) ?? 0, audioBytes: row.read(bytes) ?? 0);
  }
}
