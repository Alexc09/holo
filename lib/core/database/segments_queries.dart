import 'package:drift/drift.dart';

import 'app_database.dart';

/// Transcript lines: search, speakers (merge, swap, undo), editing.
extension SegmentQueries on AppDatabase {
  /// transcriptId → its speaker ids in order of first appearance (the
  /// speaker colour order), for [transcriptIds], in one grouped query.
  Future<Map<String, List<String>>> getSpeakerOrderForTranscripts(Set<String> transcriptIds) async {
    if (transcriptIds.isEmpty) return {};
    final first = transcriptSegments.orderIndex.min();
    final firstId = transcriptSegments.id.min();
    final query = selectOnly(transcriptSegments)
      ..addColumns([transcriptSegments.transcriptId, transcriptSegments.speakerId, first, firstId])
      ..where(transcriptSegments.transcriptId.isIn(transcriptIds))
      ..groupBy([transcriptSegments.transcriptId, transcriptSegments.speakerId])
      ..orderBy([OrderingTerm.asc(first), OrderingTerm.asc(firstId)]);
    final out = <String, List<String>>{};
    for (final r in await query.get()) {
      out.putIfAbsent(r.read(transcriptSegments.transcriptId)!, () => []).add(r.read(transcriptSegments.speakerId)!);
    }
    return out;
  }

  /// Segments whose text contains [query]; with [speakerLabel] only lines said
  /// by that speaker ("Said by" filter). An empty [query] with a speaker
  /// returns every line of that speaker.
  Future<List<TranscriptSegment>> searchSegments(String query, {String? speakerLabel}) {
    return (select(transcriptSegments)
          ..where((t) {
            Expression<bool> e = const Constant(true);
            if (query.isNotEmpty) e = e & t.segmentText.like('%$query%');
            if (speakerLabel != null) e = e & t.speakerLabel.equals(speakerLabel);
            return e;
          }))
        .get();
  }

  Future<List<String>> getDistinctSpeakerLabels() async {
    final query = selectOnly(transcriptSegments, distinct: true)
      ..addColumns([transcriptSegments.speakerLabel])
      ..orderBy([OrderingTerm.asc(transcriptSegments.speakerLabel)]);
    final rows = await query.get();
    return rows.map((r) => r.read(transcriptSegments.speakerLabel)!).toList();
  }

  Future<List<String>> getSpeakerLabelsForRecording(String recordingId) async {
    final transcript = await getTranscriptForRecording(recordingId);
    if (transcript == null) return const [];
    final query = selectOnly(transcriptSegments, distinct: true)
      ..addColumns([transcriptSegments.speakerLabel])
      ..where(transcriptSegments.transcriptId.equals(transcript.id))
      ..orderBy([OrderingTerm.asc(transcriptSegments.orderIndex)]);
    final rows = await query.get();
    return rows.map((r) => r.read(transcriptSegments.speakerLabel)!).toSet().toList();
  }

  // Ask across recordings (index building)

  /// transcriptId → how many of its lines contain at least one of [words]
  /// (LIKE, case-insensitive for ASCII). Empty for no words.
  Future<Map<String, int>> countLinesMatchingAny(List<String> words) async {
    if (words.isEmpty) return const {};
    final count = transcriptSegments.id.count();
    Expression<bool> any = const Constant(false);
    for (final w in words) {
      any = any | transcriptSegments.segmentText.like('%$w%');
    }
    final query = selectOnly(transcriptSegments)
      ..addColumns([transcriptSegments.transcriptId, count])
      ..where(any)
      ..groupBy([transcriptSegments.transcriptId]);
    final rows = await query.get();
    return {for (final r in rows) r.read(transcriptSegments.transcriptId)!: r.read(count) ?? 0};
  }

  /// transcriptId → its lines' (speakerId, speakerLabel) pairs, in order of
  /// first appearance, in one query.
  Future<Map<String, List<(String, String)>>> getSpeakersByTranscript() async {
    final rows = await (select(transcriptSegments)
          ..orderBy([(t) => OrderingTerm.asc(t.transcriptId), (t) => OrderingTerm.asc(t.orderIndex)]))
        .map((s) => (s.transcriptId, s.speakerId, s.speakerLabel))
        .get();
    final out = <String, List<(String, String)>>{};
    final seen = <String, Set<String>>{};
    for (final (tid, id, label) in rows) {
      if (seen.putIfAbsent(tid, () => {}).add('$id\u0000$label')) out.putIfAbsent(tid, () => []).add((id, label));
    }
    return out;
  }

  /// transcriptId → number of lines, in one query.
  Future<Map<String, int>> countSegmentsByTranscript() async {
    final count = transcriptSegments.id.count();
    final query = selectOnly(transcriptSegments)
      ..addColumns([transcriptSegments.transcriptId, count])
      ..groupBy([transcriptSegments.transcriptId]);
    final rows = await query.get();
    return {for (final r in rows) r.read(transcriptSegments.transcriptId)!: r.read(count) ?? 0};
  }

  /// Recording ids whose transcript has a line said by [speakerLabel].
  Future<Set<String>> getRecordingIdsWithSpeaker(String speakerLabel) async {
    final query = selectOnly(transcriptSegments, distinct: true).join([
      innerJoin(transcripts, transcripts.id.equalsExp(transcriptSegments.transcriptId)),
    ])
      ..addColumns([transcripts.recordingId])
      ..where(transcriptSegments.speakerLabel.equals(speakerLabel));
    final rows = await query.get();
    return {for (final r in rows) r.read(transcripts.recordingId)!};
  }

  /// Segments by database id (library source cards).
  Future<List<TranscriptSegment>> getSegmentsByIds(Iterable<int> ids) {
    final list = ids.toSet().toList();
    if (list.isEmpty) return Future.value(const []);
    return (select(transcriptSegments)..where((t) => t.id.isIn(list))).get();
  }

  // Speakers (cross-chunk speaker fix; S3 "Match speakers" tray)
  Future<void> saveSpeakerLinks(String transcriptId, String? json) =>
      (update(transcripts)..where((t) => t.id.equals(transcriptId)))
          .write(TranscriptsCompanion(speakerLinks: Value(json)));

  /// The label the transcript currently shows for [speakerId] (from its first
  /// segment), or [speakerId] itself when no segment uses it.
  Future<String> _labelOf(String transcriptId, String speakerId) async {
    final seg = await (select(transcriptSegments)
          ..where((t) => t.transcriptId.equals(transcriptId) & t.speakerId.equals(speakerId))
          ..orderBy([(t) => OrderingTerm.asc(t.orderIndex)])
          ..limit(1))
        .getSingleOrNull();
    return seg?.speakerLabel ?? speakerId;
  }

  /// Folds speaker [from] into [to]: every segment of [from] takes [to]'s id
  /// and the label [to] currently uses. Returns the before-state of the
  /// changed rows for Undo ([restoreSpeakerSnapshot]).
  Future<List<SegmentSpeakerSnapshot>> mergeSpeakers(String transcriptId, {required String from, required String to}) async {
    if (from == to) return const [];
    return transaction(() async {
      final toLabel = await _labelOf(transcriptId, to);
      final rows = await (select(transcriptSegments)
            ..where((t) => t.transcriptId.equals(transcriptId) & t.speakerId.equals(from)))
          .get();
      if (rows.isEmpty) return const <SegmentSpeakerSnapshot>[];
      await (update(transcriptSegments)
            ..where((t) => t.transcriptId.equals(transcriptId) & t.speakerId.equals(from)))
          .write(TranscriptSegmentsCompanion(speakerId: Value(to), speakerLabel: Value(toLabel)));
      return rows.map(SegmentSpeakerSnapshot.of).toList();
    });
  }

  /// From [fromMs] onwards, speakers [a] and [b] trade places (id and label),
  /// e.g. when a chunk boundary flipped them. Returns the before-state of the
  /// changed rows for Undo.
  Future<List<SegmentSpeakerSnapshot>> swapSpeakersFrom(String transcriptId,
      {required int fromMs, required String a, required String b}) async {
    if (a == b) return const [];
    return transaction(() async {
      final aLabel = await _labelOf(transcriptId, a);
      final bLabel = await _labelOf(transcriptId, b);
      final rows = await (select(transcriptSegments)
            ..where((t) =>
                t.transcriptId.equals(transcriptId) &
                t.startMs.isBiggerOrEqualValue(fromMs) &
                t.speakerId.isIn([a, b])))
          .get();
      if (rows.isEmpty) return const <SegmentSpeakerSnapshot>[];
      await batch((bt) {
        for (final r in rows) {
          final toA = r.speakerId == b;
          bt.update(
            transcriptSegments,
            TranscriptSegmentsCompanion(
              speakerId: Value(toA ? a : b),
              speakerLabel: Value(toA ? aLabel : bLabel),
            ),
            where: ($TranscriptSegmentsTable t) => t.id.equals(r.id),
          );
        }
      });
      return rows.map(SegmentSpeakerSnapshot.of).toList();
    });
  }

  /// Undo for [mergeSpeakers] / [swapSpeakersFrom]: writes each snapshot's
  /// speaker id + label back by segment id, in one batch.
  Future<void> restoreSpeakerSnapshot(List<SegmentSpeakerSnapshot> snapshot) async {
    if (snapshot.isEmpty) return;
    await batch((bt) {
      for (final s in snapshot) {
        bt.update(
          transcriptSegments,
          TranscriptSegmentsCompanion(speakerId: Value(s.speakerId), speakerLabel: Value(s.speakerLabel)),
          where: ($TranscriptSegmentsTable t) => t.id.equals(s.segmentId),
        );
      }
    });
  }

  /// Undo for an edit that also joined or deleted lines (a speaker merge
  /// from a duplicate name, D23): writes [rows] back exactly as they were,
  /// by id, re-inserting deleted ones; then drops any other row of
  /// [transcriptId] so the line count matches again.
  Future<void> restoreSegments(String transcriptId, List<TranscriptSegment> rows) async {
    await transaction(() async {
      await (delete(transcriptSegments)
            ..where((t) => t.transcriptId.equals(transcriptId) & t.id.isNotIn([for (final r in rows) r.id])))
          .go();
      await batch((bt) => bt.insertAllOnConflictUpdate(transcriptSegments, rows));
    });
  }

  // Segment queries
  Future<List<TranscriptSegment>> getSegments(String transcriptId) =>
      (select(transcriptSegments)
            ..where((t) => t.transcriptId.equals(transcriptId))
            ..orderBy([(t) => OrderingTerm.asc(t.orderIndex)]))
          .get();

  Future<void> insertSegments(List<TranscriptSegmentsCompanion> entries) async {
    await batch((batch) {
      batch.insertAll(transcriptSegments, entries);
    });
  }

  // Segment editing queries
  Future<int> updateSegment(int id, {String? segmentText, String? speakerLabel}) {
    return (update(transcriptSegments)..where((t) => t.id.equals(id)))
        .write(TranscriptSegmentsCompanion(
          segmentText: segmentText != null ? Value(segmentText) : const Value.absent(),
          speakerLabel: speakerLabel != null ? Value(speakerLabel) : const Value.absent(),
        ));
  }

  Future<int> updateSegmentTiming(int id, {required int startMs, required int endMs, required String segmentText}) {
    return (update(transcriptSegments)..where((t) => t.id.equals(id)))
        .write(TranscriptSegmentsCompanion(
          startMs: Value(startMs),
          endMs: Value(endMs),
          segmentText: Value(segmentText),
        ));
  }

  Future<int> deleteSegment(int id) =>
      (delete(transcriptSegments)..where((t) => t.id.equals(id))).go();

  Future<int> renameSpeaker(String transcriptId, String speakerId, String newLabel) {
    return (update(transcriptSegments)
          ..where((t) => t.transcriptId.equals(transcriptId) & t.speakerId.equals(speakerId)))
        .write(TranscriptSegmentsCompanion(speakerLabel: Value(newLabel)));
  }

  Future<void> reorderSegments(List<TranscriptSegment> segments) async {
    await batch((b) {
      for (int i = 0; i < segments.length; i++) {
        b.update(
          transcriptSegments,
          TranscriptSegmentsCompanion(orderIndex: Value(i)),
          where: ($TranscriptSegmentsTable t) => t.id.equals(segments[i].id),
        );
      }
    });
  }

  Future<int> insertSegment(TranscriptSegmentsCompanion entry) =>
      into(transcriptSegments).insert(entry);
}
