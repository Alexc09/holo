import '../../../core/database/app_database.dart';

class TranscriptEditService {
  final AppDatabase _db;
  TranscriptEditService(this._db);

  Future<void> editSegmentText(int segmentId, String newText, String transcriptId) async {
    await _db.updateSegment(segmentId, segmentText: newText);
    await _db.rebuildFullText(transcriptId);
  }

  Future<void> renameSpeaker(String transcriptId, String speakerId, String newLabel) async {
    await _db.renameSpeaker(transcriptId, speakerId, newLabel);
  }

  /// Joins [second] onto [first]; [first] keeps its id, [second] is deleted
  /// and chat citations of it move to [first]. Returns what [undoMerge] needs.
  Future<Map<String, String>> mergeSegments(TranscriptSegment first, TranscriptSegment second, String transcriptId) {
    final mergedText = '${first.segmentText} ${second.segmentText}';
    final mergedStart = first.startMs < second.startMs ? first.startMs : second.startMs;
    final mergedEnd = first.endMs > second.endMs ? first.endMs : second.endMs;
    return _db.transaction(() async {
      await _db.updateSegmentTiming(first.id, startMs: mergedStart, endMs: mergedEnd, segmentText: mergedText);
      await _db.deleteSegment(second.id);
      final sources = await _db.repointChatSources(transcriptId, {second.id: first.id});
      final segments = await _db.getSegments(transcriptId);
      await _db.reorderSegments(segments);
      await _db.rebuildFullText(transcriptId);
      return sources;
    });
  }

  /// Undo of [mergeSegments], given the two lines as they were and what it
  /// returned: both lines come back exactly (same ids, so citations still
  /// resolve; [second] keeps its own speaker), and so do the citations.
  Future<void> undoMerge(TranscriptSegment first, TranscriptSegment second, Map<String, String> sources) async {
    final transcriptId = first.transcriptId;
    if (await segmentById(transcriptId, first.id) == null) return;
    await _db.transaction(() async {
      await _db.updateSegmentTiming(first.id, startMs: first.startMs, endMs: first.endMs, segmentText: first.segmentText);
      await _db.insertSegment(second.toCompanion(true));
      final current = await _db.getSegments(transcriptId);
      await _db.reorderSegments([
        for (final s in current)
          if (s.id != second.id) ...[s, if (s.id == first.id) second],
      ]);
      await _db.restoreChatSources(sources);
      await _db.rebuildFullText(transcriptId);
    });
  }

  /// Splits [segment] at [charPosition]. The time of the cut is proportional
  /// to the text.
  Future<void> splitSegment(TranscriptSegment segment, int charPosition, String transcriptId) async {
    final text1 = segment.segmentText.substring(0, charPosition).trim();
    final text2 = segment.segmentText.substring(charPosition).trim();
    if (text1.isEmpty || text2.isEmpty) return;
    final totalDuration = segment.endMs - segment.startMs;
    final ratio = charPosition / segment.segmentText.length;
    final cut = (segment.startMs + (totalDuration * ratio).round()).clamp(segment.startMs, segment.endMs);
    await _db.transaction(() async {
      await _db.updateSegmentTiming(segment.id, startMs: segment.startMs, endMs: cut, segmentText: text1);
      final newId = await _db.insertSegment(TranscriptSegmentsCompanion.insert(
        transcriptId: transcriptId,
        speakerId: segment.speakerId,
        speakerLabel: segment.speakerLabel,
        startMs: cut,
        endMs: segment.endMs,
        segmentText: text2,
        orderIndex: segment.orderIndex + 1,
      ));
      // `orderIndex + 1` collides with the next line, and getSegments orders by
      // orderIndex only, so place the new half explicitly right after
      // [segment] before renumbering. segmentAfter and Undo rely on this.
      final current = await _db.getSegments(transcriptId);
      final newRow = current.firstWhere((s) => s.id == newId);
      final ordered = [
        for (final s in current)
          if (s.id != newId) ...[s, if (s.id == segment.id) newRow],
      ];
      await _db.reorderSegments(ordered);
      await _db.rebuildFullText(transcriptId);
    });
  }

  /// The segment with [id] as it is now, or null if it was deleted.
  Future<TranscriptSegment?> segmentById(String transcriptId, int id) async {
    final segments = await _db.getSegments(transcriptId);
    for (final s in segments) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// The segment right after [id] in order, or null.
  Future<TranscriptSegment?> segmentAfter(String transcriptId, int id) async {
    final segments = await _db.getSegments(transcriptId);
    for (var i = 0; i < segments.length - 1; i++) {
      if (segments[i].id == id) return segments[i + 1];
    }
    return null;
  }
}
