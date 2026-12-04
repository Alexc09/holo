import 'package:drift/drift.dart';

import 'app_database.dart';

/// Transcripts: lookup, search, summary state, gist.
extension TranscriptQueries on AppDatabase {
  // Transcript queries
  Future<Transcript?> getTranscriptForRecording(String recordingId) =>
      (select(transcripts)..where((t) => t.recordingId.equals(recordingId))).getSingleOrNull();

  Stream<Transcript?> watchTranscriptForRecording(String recordingId) =>
      (select(transcripts)..where((t) => t.recordingId.equals(recordingId))).watchSingleOrNull();

  /// Maps each transcript id to its owning recording's id, in a single
  /// joined query. Only includes transcripts whose recording still exists
  /// (inner join filters orphans).
  Future<Map<String, String>> getRecordingIdsForTranscripts(Set<String> transcriptIds) async {
    if (transcriptIds.isEmpty) return {};
    final query = selectOnly(transcripts).join([
      innerJoin(recordings, recordings.id.equalsExp(transcripts.recordingId)),
    ])
      ..addColumns([transcripts.id, recordings.id])
      ..where(transcripts.id.isIn(transcriptIds));
    final rows = await query.get();
    return {for (final row in rows) row.read(transcripts.id)!: row.read(recordings.id)!};
  }

  Future<Set<String>> searchTranscripts(String query) async {
    final results = await (select(transcripts)
          ..where((t) => t.fullText.like('%$query%')))
        .get();
    return results.map((t) => t.recordingId).toSet();
  }

  /// recordingId → stored summary (`summaryJson`, `summary`) of each
  /// recording whose summary (plain text or structured JSON) contains
  /// [query], in one query that reads only those columns. Case-insensitive
  /// for ASCII, like SQLite's LIKE.
  Future<Map<String, ({String? summaryJson, String? summary})>> searchSummaryTexts(String query) async {
    final pattern = '%$query%';
    final q = selectOnly(transcripts)
      ..addColumns([transcripts.recordingId, transcripts.summaryJson, transcripts.summary])
      ..where(transcripts.summary.like(pattern) | transcripts.summaryJson.like(pattern));
    return {
      for (final r in await q.get())
        r.read(transcripts.recordingId)!: (summaryJson: r.read(transcripts.summaryJson), summary: r.read(transcripts.summary)),
    };
  }

  Future<int> insertTranscript(TranscriptsCompanion entry) =>
      into(transcripts).insert(entry);

  /// Updates the row whose `id` is in [entry], present columns only (see
  /// [updateRecording] for why this is not `replace`).
  Future<bool> updateTranscript(TranscriptsCompanion entry) async {
    final n = await (update(transcripts)..where((t) => t.id.equals(entry.id.value))).write(entry);
    return n > 0;
  }

  // Summary state (D3 writes, screens read)
  Future<void> markSummaryRunning(String transcriptId) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId))).write(const TranscriptsCompanion(
        summaryStatus: Value(SummaryStatus.running),
        summaryError: Value(null),
        summaryErrorAt: Value(null),
        summaryErrorModel: Value(null),
      ));

  Future<void> saveSummary(
    String transcriptId, {
    required String summary,
    String? summaryJson,
    required String model,
    String? preset,
    String? prompt,
  }) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId))).write(TranscriptsCompanion(
        summary: Value(summary),
        summaryJson: Value(summaryJson),
        summaryModel: Value(model),
        summaryAt: Value(DateTime.now()),
        summaryPreset: Value(preset),
        summaryPrompt: Value(prompt),
        // Made from this transcript, so no longer "from the earlier one".
        summaryTranscriptId: const Value(null),
        summaryStatus: const Value(SummaryStatus.idle),
        summaryError: const Value(null),
        summaryErrorAt: const Value(null),
        summaryErrorModel: const Value(null),
      ));

  Future<void> markSummaryFailed(String transcriptId, {required String error, String? model}) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId))).write(TranscriptsCompanion(
        summaryStatus: const Value(SummaryStatus.failed),
        summaryError: Value(error),
        summaryErrorAt: Value(DateTime.now()),
        summaryErrorModel: Value(model),
      ));

  Future<void> clearSummary(String transcriptId) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId))).write(const TranscriptsCompanion(
        summary: Value(null),
        summaryJson: Value(null),
        summaryModel: Value(null),
        summaryAt: Value(null),
        summaryPreset: Value(null),
        summaryPrompt: Value(null),
        summaryTranscriptId: Value(null),
        summaryStatus: Value(SummaryStatus.idle),
        summaryError: Value(null),
        summaryErrorAt: Value(null),
        summaryErrorModel: Value(null),
      ));

  /// Saves the one-line gist (auto-tag, "Prepare older recordings"). This
  /// column only, so a job finishing late never undoes another edit.
  Future<void> saveGist(String transcriptId, String? gist) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId))).write(TranscriptsCompanion(gist: Value(gist)));

  /// Saves [gist] only when the transcript has none yet (summaries, cloud
  /// or phone): the gist belongs to Settings' "Tags and gists" model (user,
  /// 2026-11-25), so a summary only fills an empty one. One statement, so a
  /// tag run finishing at the same moment is never overwritten.
  Future<void> saveGistIfEmpty(String transcriptId, String gist) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId) & (t.gist.isNull() | t.gist.trim().equals(''))))
          .write(TranscriptsCompanion(gist: Value(gist)));
}

/// What the Summary tab, chat and tagging ask about a transcript's summary.
extension TranscriptSummary on Transcript {
  /// There is a summary (rough notes count): plain text or structured JSON.
  bool get hasSummary => (summary?.trim().isNotEmpty ?? false) || (summaryJson?.trim().isNotEmpty ?? false);

  /// The summary was made from an earlier transcript (Transcribe again ›
  /// Transcribe only kept it), so it may not match this one.
  bool get isSummaryFromEarlier => hasSummary && summaryTranscriptId != null && summaryTranscriptId != id;
}
