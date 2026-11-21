import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart';

class TranscriptData {
  final Transcript transcript;
  final List<TranscriptSegment> segments;

  const TranscriptData({required this.transcript, required this.segments});
}

/// One recording's transcript and lines. Freed once nothing watches it (its
/// page closed, its chat done): jobs only invalidate it, never read it.
final transcriptProvider =
    FutureProvider.autoDispose.family<TranscriptData?, String>((ref, recordingId) async {
  final db = ref.watch(databaseProvider);
  final transcript = await db.getTranscriptForRecording(recordingId);
  if (transcript == null) return null;
  final segments = await db.getSegments(transcript.id);
  return TranscriptData(transcript: transcript, segments: segments);
});
