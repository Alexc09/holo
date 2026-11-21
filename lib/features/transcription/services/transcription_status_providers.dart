import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/transcription_client.dart' show TranscriptionSegment;
import '../../../core/database/app_database.dart';
import '../../../core/services/network_status.dart';
import '../../home/providers/recordings_provider.dart';
import 'background_transcription_manager.dart' show TranscriptionJobPhase, backgroundTranscriptionProvider;

enum TranscriptionState { notTranscribed, importing, transcribing, failed, transcribed }

/// Why a job counted as [TranscriptionState.transcribing] hasn't started
/// yet. Kept out of [TranscriptionState] so existing "busy" checks and
/// exhaustive switches keep treating a waiting job as in progress.
enum TranscriptionWait {
  /// Behind other jobs ("Next in line"); see [TranscriptionStatus.queuePosition].
  inLine,

  /// Offline; starts by itself when a network comes back ("Waiting for a
  /// connection").
  noConnection,
}

/// What a row / the recording page should show for one recording's
/// transcription, merged from the live job (this session) and the persisted
/// row (`recordings.job_*`, survives restarts).
@immutable
class TranscriptionStatus {
  final TranscriptionState state;

  /// 0..1 while importing/transcribing, when known.
  final double? progress;

  /// Plain-English reason when [state] is failed.
  final String? error;
  final DateTime? errorAt;

  /// Live phase text ("Transcribing (3/11 done)..."), this session only.
  final String? phaseLabel;

  /// Set while the job waits instead of running (state stays transcribing).
  final TranscriptionWait? wait;

  /// 1-based place in line while [wait] is [TranscriptionWait.inLine].
  final int? queuePosition;

  /// Time spent on the running job (this session only).
  final Duration? elapsed;

  const TranscriptionStatus({
    required this.state,
    this.progress,
    this.error,
    this.errorAt,
    this.phaseLabel,
    this.wait,
    this.queuePosition,
    this.elapsed,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TranscriptionStatus &&
          other.state == state &&
          other.progress == progress &&
          other.error == error &&
          other.errorAt == errorAt &&
          other.phaseLabel == phaseLabel &&
          other.wait == wait &&
          other.queuePosition == queuePosition &&
          other.elapsed == elapsed;

  @override
  int get hashCode =>
      Object.hash(state, progress, error, errorAt, phaseLabel, wait, queuePosition, elapsed);

  /// Waiting behind other jobs: show a clock + "Next in line", no progress bar.
  bool get isQueued => wait == TranscriptionWait.inLine;

  /// Offline: show "Waiting for a connection", no progress bar.
  bool get isWaitingForNetwork => wait == TranscriptionWait.noConnection;

  /// Really uploading / processing (a progress bar makes sense).
  bool get isRunning => state == TranscriptionState.transcribing && wait == null;

  int? get percent => progress == null ? null : (progress! * 100).floor().clamp(0, 100);

  /// Row line: "Transcribing 42%", "Couldn’t transcribe · Upload interrupted".
  String? get rowLabel => switch (state) {
        TranscriptionState.transcribing => switch (wait) {
            TranscriptionWait.inLine =>
              (queuePosition ?? 1) <= 1 ? 'Next in line' : 'In line · ${queuePosition! - 1} ahead',
            TranscriptionWait.noConnection => 'Waiting for a connection',
            null => percent == null ? 'Transcribing…' : 'Transcribing $percent%',
          },
        TranscriptionState.importing => percent == null ? 'Importing…' : 'Importing $percent%',
        TranscriptionState.failed => 'Couldn’t transcribe · ${_firstSentence(error)}',
        _ => null,
      };

  static String _firstSentence(String? text) {
    if (text == null || text.trim().isEmpty) return 'Something went wrong';
    final first = text.trim().split(RegExp(r'\.\s')).first;
    return first.endsWith('.') ? first.substring(0, first.length - 1) : first;
  }
}

final _recordingsByIdProvider = Provider<Map<String, Recording>>((ref) {
  final list = ref.watch(recordingsProvider).valueOrNull ?? const <Recording>[];
  return {for (final r in list) r.id: r};
});

/// Status for one recording (Home row, Library smart lists, recording page).
final transcriptionStatusProvider =
    Provider.family<TranscriptionStatus, String>((ref, recordingId) {
  final task = ref.watch(backgroundTranscriptionProvider)[recordingId];
  final row = ref.watch(_recordingsByIdProvider)[recordingId];

  if (task != null && !task.isComplete) {
    return switch (task.phase) {
      TranscriptionJobPhase.queued => TranscriptionStatus(
          state: TranscriptionState.transcribing,
          wait: TranscriptionWait.inLine,
          queuePosition: task.queuePosition ?? 1,
        ),
      TranscriptionJobPhase.waitingForNetwork => const TranscriptionStatus(
          state: TranscriptionState.transcribing,
          wait: TranscriptionWait.noConnection,
        ),
      _ => TranscriptionStatus(
          state: TranscriptionState.transcribing,
          progress: task.fraction,
          phaseLabel: task.progress?.label,
          elapsed: task.elapsed,
        ),
    };
  }
  if (row?.jobStatus == JobStatus.failed) {
    return TranscriptionStatus(
      state: TranscriptionState.failed,
      error: row!.jobError ?? task?.error,
      errorAt: row.jobErrorAt,
    );
  }
  if (task != null && task.hasFailed) {
    return TranscriptionStatus(state: TranscriptionState.failed, error: task.error);
  }
  if (row?.jobStatus == JobStatus.importing) {
    return TranscriptionStatus(state: TranscriptionState.importing, progress: row!.jobProgress);
  }
  if (row?.isTranscribed ?? false) {
    return const TranscriptionStatus(state: TranscriptionState.transcribed);
  }
  if (row?.jobStatus == JobStatus.transcribing) {
    // Persisted by a job that isn't in memory: a previous process, until the
    // start-up recovery turns it into a failure.
    return TranscriptionStatus(state: TranscriptionState.transcribing, progress: row!.jobProgress);
  }
  return const TranscriptionStatus(state: TranscriptionState.notTranscribed);
});

/// Home's offline card. Null while online.
@immutable
class OfflineNotice {
  /// Recordings that will upload once a network is back.
  final int waitingCount;

  const OfflineNotice(this.waitingCount);

  /// "Offline · 2 recordings waiting to upload" (or just "Offline").
  String get label => waitingCount == 0
      ? 'Offline'
      : 'Offline · $waitingCount recording${waitingCount == 1 ? '' : 's'} waiting to upload';
}

/// Number of transcriptions held until the phone is back online.
final transcriptionsWaitingForConnectionProvider = Provider<int>((ref) =>
    ref.watch(backgroundTranscriptionProvider).values.where((t) => t.isWaitingForNetwork).length);

/// Non-null while offline. Show the card when [OfflineNotice.waitingCount]
/// > 0 (the design's "Offline · N recordings waiting to upload"); whether to
/// show a bare "Offline" card is a screen decision.
final offlineNoticeProvider = Provider<OfflineNotice?>((ref) {
  final online = ref.watch(isOnlineProvider).valueOrNull ?? true;
  if (online) return null;
  return OfflineNotice(ref.watch(transcriptionsWaitingForConnectionProvider));
});

/// Live partial transcript of a running chunked job ("COMING IN").
@immutable
class PartialTranscript {
  /// In order, times relative to the whole recording. With voice references
  /// the labels are already the recording-wide ones; otherwise they are the
  /// per-chunk labels until the linker runs at the end
  /// ([provisionalSpeakers]). The list is a live read-only view; don't hold
  /// it after the job ends.
  final List<TranscriptionSegment> segments;
  final int chunksDone;
  final int totalChunks;

  /// Labels may still change when every chunk is back (the speaker linker
  /// runs at the end). Caption: "Speaker names may change when all parts are
  /// in." False when voice references kept labels global from the start.
  final bool provisionalSpeakers;

  const PartialTranscript({
    required this.segments,
    required this.chunksDone,
    required this.totalChunks,
    this.provisionalSpeakers = false,
  });

  /// Seconds of audio covered so far (end of the last released segment).
  double get coveredSeconds => segments.isEmpty ? 0 : segments.last.end;

  // Equal while no new chunk arrived, so watchers rebuild once per chunk,
  // not on every upload-progress tick.
  @override
  bool operator ==(Object other) =>
      other is PartialTranscript &&
      other.chunksDone == chunksDone &&
      other.totalChunks == totalChunks &&
      other.segments.length == segments.length &&
      other.provisionalSpeakers == provisionalSpeakers;

  @override
  int get hashCode => Object.hash(chunksDone, totalChunks, segments.length, provisionalSpeakers);
}

/// Null unless the recording is being transcribed in chunks and at least the
/// first chunk is back.
final partialTranscriptProvider = Provider.family<PartialTranscript?, String>((ref, recordingId) {
  final task = ref.watch(backgroundTranscriptionProvider)[recordingId];
  if (task == null || task.isComplete || task.partialChunksInOrder == 0) return null;
  return PartialTranscript(
    segments: task.partialSegments,
    chunksDone: task.partialChunksInOrder,
    totalChunks: task.partialTotalChunks,
    provisionalSpeakers: task.partialSpeakersProvisional,
  );
});

/// True when a finished transcript has no lines, or only blank ones (a
/// silent or too-quiet recording): the page shows "No speech found".
bool hasNoSpeech(List<TranscriptionSegment> segments) => segments.every((s) => s.text.trim().isEmpty);
