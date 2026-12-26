import 'dart:async';
import 'dart:collection';

import '../../../core/api/transcription_client.dart';
import 'transcription_service.dart';

/// Where a not-yet-finished job is.
enum TranscriptionJobPhase {
  /// Waiting behind other jobs ("Next in line").
  queued,

  /// Offline: waits for a network, then starts by itself ("Waiting for a
  /// connection"). Also where a job lands when its upload dies offline.
  waitingForNetwork,

  /// Splitting / uploading / waiting for the server.
  running,

  /// Finished or failed ([TranscriptionTask.isComplete]).
  done,
}

class TranscriptionTask {
  final String recordingId;
  final Stopwatch stopwatch = Stopwatch();
  TranscriptionProgress? progress;
  bool isComplete = false;

  TranscriptionJobPhase phase = TranscriptionJobPhase.queued;

  /// 1-based place among jobs not yet running (1 = "Next in line"); null
  /// once running or done.
  int? queuePosition;

  /// Plain-English reason when the job failed ("Upload interrupted. Check
  /// your connection and try again."). Also persisted on the recording row.
  String? error;

  /// The underlying exception text, for logs / a details view.
  String? rawError;

  /// Finished, but the transcript has no words in it ("No speech found").
  bool noSpeech = false;

  /// Stop transcribing was tapped ("Stopping…"): a running or waiting job is
  /// over at once; one still being set up ends as soon as it is in the line.
  bool stopRequested = false;

  final List<TranscriptionSegment> _partial = [];

  /// Finished chunks' segments, in order, times shifted to the whole
  /// recording ("COMING IN"). Only chunks whose earlier chunks are all done;
  /// empty for single-file jobs (≤ ~5.5 min), which arrive all at once.
  /// Cleared when the job finishes, fails or goes back to waiting.
  late final List<TranscriptionSegment> partialSegments = UnmodifiableListView(_partial);

  /// Chunks released into [partialSegments] / chunks in the job.
  int partialChunksInOrder = 0;
  int partialTotalChunks = 0;

  /// True when some partial segments still carry per-chunk labels that the
  /// speaker linker will rewrite once every chunk is back ("Speaker names
  /// may change when all parts are in"). False with voice references.
  bool partialSpeakersProvisional = false;

  void addPartial(
    List<TranscriptionSegment> segments,
    int chunksInOrder,
    int totalChunks, {
    bool provisionalSpeakers = false,
  }) {
    _partial.addAll(segments);
    partialChunksInOrder = chunksInOrder;
    partialTotalChunks = totalChunks;
    partialSpeakersProvisional = partialSpeakersProvisional || provisionalSpeakers;
  }

  void clearPartial() {
    _partial.clear();
    partialChunksInOrder = 0;
    partialTotalChunks = 0;
    partialSpeakersProvisional = false;
  }

  /// 0..1 over the whole job, never moving backwards (chunk workers report
  /// out of order). Use [percent] for "Transcribing 42%".
  double fraction = 0;

  final Completer<void> _completer = Completer<void>();

  TranscriptionTask({required this.recordingId});

  bool get isRunning => phase == TranscriptionJobPhase.running;
  bool get isQueued => phase == TranscriptionJobPhase.queued;
  bool get isWaitingForNetwork => phase == TranscriptionJobPhase.waitingForNetwork;

  Future<void> get future => _completer.future;

  Duration get elapsed => stopwatch.elapsed;

  int get percent => (fraction * 100).floor().clamp(0, 100);

  bool get hasFailed => isComplete && error != null;

  void complete({String? error, String? rawError}) {
    isComplete = true;
    phase = TranscriptionJobPhase.done;
    queuePosition = null;
    clearPartial();
    this.error = error;
    this.rawError = rawError;
    if (error == null) fraction = 1;
    stopwatch.stop();
    if (!_completer.isCompleted) _completer.complete();
  }
}
