import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart';

/// The one recording this page shows, kept live from the recordings stream
/// (rename, move, job status). `null` once it has been deleted. Dropped when
/// the page closes.
final recordingProvider = Provider.autoDispose.family<AsyncValue<Recording?>, String>((ref, recordingId) {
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
/// Dropped when the page closes, with its live query.
final liveTranscriptProvider = StreamProvider.autoDispose.family<Transcript?, String>((ref, recordingId) {
  final db = ref.watch(databaseProvider);
  return db.watchTranscriptForRecording(recordingId);
});

/// "$0.39 spent" chip and the Details & cost sheet: cost by operation for
/// this recording, live from the usage rows, so a job that logs while the
/// page is open (a background auto-tag, a summary, a chat answer) shows at
/// once (QA 1.1.5: "<$0.01 spent" until reopened). Dropped when the page
/// closes.
final recordingCostProvider = StreamProvider.autoDispose.family<Map<String, double>, String>((ref, recordingId) {
  return ref.watch(databaseProvider).watchCostTotalsByOperation(recordingId);
});

/// The tasks of this recording whose cost is unknown (an OpenAI-compatible
/// model saved without prices): the cost link and Details & cost say
/// "Cost unknown" / "+ unknown" for them. Live like [recordingCostProvider].
final recordingUnknownCostProvider = StreamProvider.autoDispose.family<Set<String>, String>((ref, recordingId) {
  return ref.watch(databaseProvider).watchUnknownCostOperations(recordingId);
});

extension RecordingCostTotals on Map<String, double> {
  double get total => values.fold(0.0, (a, b) => a + b);
}
