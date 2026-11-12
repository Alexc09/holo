import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart';

/// The one recording this page shows, kept live from the recordings stream
/// (rename, move, job status). `null` once it has been deleted.
final recordingProvider = Provider.family<AsyncValue<Recording?>, String>((ref, recordingId) {
  final all = ref.watch(recordingsProvider);
  return all.whenData((list) {
    for (final r in list) {
      if (r.id == recordingId) return r;
    }
    return null;
  });
});

/// Live transcript row: summary text/json, summary status and error (D1 v5).
/// Segments still come from [transcriptProvider] (one query per edit).
final liveTranscriptProvider = StreamProvider.family<Transcript?, String>((ref, recordingId) {
  final db = ref.watch(databaseProvider);
  return db.watchTranscriptForRecording(recordingId);
});

/// "$0.39 spent" chip and the Details & cost sheet: cost by operation for
/// this recording. Invalidate after a summary, chat answer or tagging run.
/// Dropped when the page closes, so a transcription that finished while the
/// page was closed shows its cost on reopen (QA: it showed "$0.00 spent").
final recordingCostProvider = FutureProvider.autoDispose.family<Map<String, double>, String>((ref, recordingId) {
  final db = ref.watch(databaseProvider);
  return db.getCostTotalsByOperation(recordingId: recordingId);
});

extension RecordingCostTotals on Map<String, double> {
  double get total => values.fold(0.0, (a, b) => a + b);
}
