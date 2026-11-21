import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/gemini_client.dart';
import '../../../core/api/provider_registry.dart';
import '../../../core/api/speech_traits.dart' show SpeechOptions;
import '../../../core/api/transcription_client.dart';
import '../../../core/config/api_provider.dart';
import '../../../core/config/provider_keys.dart' show ModelNotAvailableException;
import '../../../core/local_ai/local_transcription_client.dart' show LocalTranscriptionException;
import '../../../core/services/local_llm_channel.dart' show LocalLlm;
import '../../../core/database/app_database.dart';
import '../../../core/router/app_router.dart' show appRouter;
import '../../../core/router/holo_routes.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/job_notifications.dart';
import '../../../core/services/network_status.dart';
import '../../../core/services/notification_hint.dart';
import '../../../core/services/unfinished_audio.dart';
import '../../../core/services/usage_logger.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/services/recording_rename.dart';
import '../../chat/services/chat_service.dart';
import '../../local_ai/providers/ai_place.dart' show cloudAiOff, cloudTranscriptionModel, resolveTagModel;
import '../../local_ai/providers/local_notes.dart' show LocalNote, localNotesProvider;
import '../../local_ai/services/local_ai.dart' show isLocalTagModel, isLocalTranscriptionModel, transcribesOnPhone;
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/data_use_disclosure.dart' show hasDataUseConsent;
import '../../voices/models/voice_models.dart';
import '../../voices/providers/voice_providers.dart';
import '../providers/transcription_provider.dart';
import 'background_summary_manager.dart';
import 'tag_service.dart';
import 'tagging_action.dart';
import 'phone_transcription_queue.dart';
import 'progress_ease.dart';
import 'speech_pipeline.dart';
import 'transcription_service.dart';
import 'transcription_status_providers.dart' show hasNoSpeech;
import 'voice_lead_in_client.dart' show tooManyVoicesMessage, voicesOnFor;

export 'progress_ease.dart' show ProgressEase, transcriptionNotificationText;
export 'transcription_status_providers.dart';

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

/// Recording rows left as importing/transcribing by a process that died
/// (swipe-away, crash) are turned into "failed" rows with Retry, once per app
/// start. Both background managers await this before marking a job running,
/// so it can never clobber a job started in this session.
final interruptedJobsRecoveryProvider = FutureProvider<int>((ref) async {
  // A phone job the app was killed in left its decoded audio behind. Jobs
  // wait for this provider, so none is running yet.
  await sweepInterruptedPhoneRuns();
  try {
    return await ref.read(databaseProvider).markInterruptedJobs(
          error: 'Stopped when the app closed. Tap Retry to start again.',
        );
  } catch (e) {
    if (kDebugMode) debugPrint('[Transcription] interrupted-job recovery failed: $e');
    return 0;
  }
});

/// A transcription stopped on purpose ([TranscriptionStop]), not a failure.
bool isStoppedFailure(Object error) =>
    error is TranscriptionStoppedException ||
    (error is ChunkedTranscriptionException && error.cause is TranscriptionStoppedException);

/// Turns a transcription failure into one or two short sentences for the
/// row ("Couldn’t transcribe · first sentence") and the recording page.
/// A failure that only means "no network": a dropped connection or timeout
/// after the service's own retries (no HTTP status, retryable).
bool isNetworkFailure(Object error) {
  final e = error is ChunkedTranscriptionException ? error.cause : error;
  return e is TranscriptionException && e.statusCode == null && e.isRetryable;
}

String describeTranscriptionError(Object error, {required String providerLabel}) {
  var e = error;
  if (e is ChunkedTranscriptionException) e = e.cause;
  // A phone job words its own failures.
  if (e is LocalTranscriptionException) return e.message;

  if (e is TranscriptionException) {
    final code = e.statusCode;
    final msg = e.message.toLowerCase();
    if (code == null) {
      // Network failures are retryable; a non-retryable failure without a
      // status is local (Meta's WAV conversion) or a cancel.
      return e.isRetryable
          ? 'Upload interrupted. Check your connection and try again.'
          : 'Couldn’t prepare the audio for upload. The file may be damaged.';
    }
    if (code == 401 || code == 403) {
      return '$providerLabel rejected your key. Update it in Settings › API keys.';
    }
    if (code == 429) {
      // Gemini words its rate limits "quota … billing" too, so its 429s say
      // what they are ([TranscriptionFailure]) instead of "out of credit".
      switch (e.failure) {
        case TranscriptionFailure.dailyQuota:
          return 'Your $providerLabel key has used today’s quota. '
              'Try again tomorrow or add billing in Google AI Studio.';
        case TranscriptionFailure.rateLimitPersisted:
          return '$providerLabel’s rate limit didn’t clear. Try again later.';
        case TranscriptionFailure.modelGone:
        case null:
          break;
      }
      if (msg.contains('quota') || msg.contains('billing') || msg.contains('credit')) {
        return 'Your $providerLabel account is out of credit. Add credit, then retry.';
      }
      return '$providerLabel is busy right now. Try again in a minute.';
    }
    if (code == 413) return 'This recording is too large to upload.';
    // Deepgram: "Project does not have enough credits".
    if (code == 402) return 'Your $providerLabel account is out of credit. Add credit, then retry.';
    // A retired or unknown model: a 404 from the transcription request
    // itself (Gemini's interactions), or an error that names the model
    // (OpenAI's model_not_found, "The model `x` does not exist").
    if (e.failure == TranscriptionFailure.modelGone ||
        (msg.contains('model') &&
            (msg.contains('model_not_found') ||
                msg.contains('does not exist') ||
                msg.contains('invalid model') ||
                msg.contains('not found')))) {
      return '$providerLabel doesn’t offer this transcription model any more. '
          'Pick another one in Settings › Models & defaults, then retry.';
    }
    // Any other 404: the uploaded audio expired or is gone (Gemini's
    // files.get while it waits for the upload).
    if (code == 404) return 'The upload expired on $providerLabel’s side. Try again.';
    if (code == 400 || code == 415 || code == 422) {
      return '$providerLabel couldn’t read this audio. The file may be damaged or in an unsupported format.';
    }
    if (code >= 500) return '$providerLabel had a problem on its side. Try again in a few minutes.';
    return '$providerLabel returned an error ($code). Try again.';
  }
  if (e is AudioPreparationException) {
    return 'Couldn’t prepare the audio for upload. The file may be damaged.';
  }
  if (e is FileSystemException) return 'The audio file is missing from this phone.';
  return 'Something went wrong. Try again.';
}

/// Auto-summary / auto-tag that are on but were skipped because their
/// model's provider has no key (QA A3). Said on the "Transcript ready"
/// notification ([line]) or, with holo on screen, a toast ([headline] /
/// [detail] + Add key).
@immutable
class SkippedAutoJobs {
  const SkippedAutoJobs._(this.summary, this.tags, this.summaryModel, this.tagsModel);

  /// Null when neither was skipped. [summaryModel] / [tagsModel] name an
  /// OpenAI-compatible custom model, whose key is its own.
  static SkippedAutoJobs? of({ApiProvider? summary, ApiProvider? tags, String? summaryModel, String? tagsModel}) =>
      summary == null && tags == null ? null : SkippedAutoJobs._(summary, tags, summaryModel, tagsModel);

  /// The OpenAI-compatible models' names, when their keys are missing.
  final String? summaryModel;
  final String? tagsModel;

  /// Where the missing key is added: Settings › Custom models when only an
  /// OpenAI-compatible model's key is missing, else Settings › API keys.
  bool get onlyCustomKeys =>
      (summary == null || summaryModel != null) && (tags == null || tagsModel != null);

  /// The provider whose key the summary model needs, when the summary was skipped.
  final ApiProvider? summary;

  /// The provider whose key the tagging model needs, when tagging was skipped.
  final ApiProvider? tags;

  /// "Summary skipped" / "Tags skipped" / "Summary and tags skipped".
  String get headline => summary != null && tags != null
      ? 'Summary and tags skipped'
      : summary != null
          ? 'Summary skipped'
          : 'Tags skipped';

  /// "No Anthropic key yet" / "No Anthropic or OpenAI key yet" / "No key
  /// for Groq Llama yet".
  String get detail {
    final providerKeys = {if (summaryModel == null) ?summary, if (tagsModel == null) ?tags}.map((p) => p.longLabel);
    final modelKeys = {?summaryModel, ?tagsModel};
    final parts = [
      if (providerKeys.isNotEmpty) 'No ${providerKeys.join(' or ')} key',
      if (modelKeys.isNotEmpty) '${providerKeys.isEmpty ? 'No key' : 'no key'} for ${modelKeys.join(' or ')}',
    ];
    return '${parts.join(' and ')} yet';
  }

  /// "Summary skipped: no Anthropic key yet".
  String get line => '$headline: n${detail.substring(1)}';

  @override
  bool operator ==(Object other) =>
      other is SkippedAutoJobs &&
      other.summary == summary &&
      other.tags == tags &&
      other.summaryModel == summaryModel &&
      other.tagsModel == tagsModel;

  @override
  int get hashCode => Object.hash(summary, tags, summaryModel, tagsModel);
}

class _QueuedJob {
  final TranscriptionTask task;
  final Recording recording;

  /// Runs on this phone ([PhoneTranscriptionQueue]): offline, one at a time.
  final bool onDevice;

  /// A cloud transcription model for this job only ("Re-transcribe in the
  /// cloud"); null = the default.
  final String? model;

  /// A phone job's cloud follow-ups (cloud tags, the auto-summary), run once
  /// it has left the phone's job lane; they end the job's background work.
  Future<void> Function()? afterLane;

  _QueuedJob(this.task, this.recording, {this.onDevice = false, this.model});
}

class BackgroundTranscriptionManager extends StateNotifier<Map<String, TranscriptionTask>> {
  final Ref _ref;

  /// Recordings transcribed at the same time; the rest wait in FIFO order
  /// ("Next in line"). Two (app.json `jobsAtOnce`) keeps v1's "concurrent"
  /// behaviour while stopping a batch of imports from opening 15 uploads each.
  static int get maxConcurrentJobs => appTuning.transcriptionJobsAtOnce;

  final _queue = <_QueuedJob>[];
  int _running = 0;

  /// Phone jobs: their own line, beside the cloud one, online or not.
  late final _phoneQueue = PhoneTranscriptionQueue<_QueuedJob>(
    run: _runTranscription,
    onStart: (job) => job.task
      ..phase = TranscriptionJobPhase.running
      ..queuePosition = null,
    onWaiting: (job, position) {
      job.task
        ..phase = TranscriptionJobPhase.queued
        ..queuePosition = position;
      BackgroundWorkKeeper.update(
        'transcribe:${job.recording.id}',
        'Waiting to transcribe ${JobNotifications.quote(job.recording.title)} on this phone',
        queued: true,
      );
    },
    onFinished: (job) {
      if (mounted) unawaited(syncAudioFileName(_ref.read(databaseProvider), job.recording.id));
      _notify();
      final after = job.afterLane;
      job.afterLane = null;
      if (after != null) unawaited(after());
    },
  );
  bool _online = true;
  late final ConnectivitySource _connectivity;
  StreamSubscription<bool>? _connectivitySub;

  BackgroundTranscriptionManager(this._ref) : super({}) {
    // Fix rows a previous process left "transcribing" as soon as anything
    // (Home) first reads this manager.
    unawaited(_ref.read(interruptedJobsRecoveryProvider.future));

    _connectivity = _ref.read(connectivitySourceProvider);
    unawaited(_connectivity.isOnline().then(_setOnline));
    _connectivitySub = _connectivity.onlineChanges.listen(_setOnline);

    // A deleted recording leaves the line: no upload, and the offline banner
    // and "Waiting for a connection…" notification drop it.
    _deletedSub = _ref.read(databaseProvider).deletedRecordings.listen((id) {
      if (mounted) unawaited(cancelQueued(id));
      if (mounted) unawaited(forgetPhoneNotes(_ref, id));
    });
  }

  StreamSubscription<String>? _deletedSub;

  @override
  void dispose() {
    _connectivitySub?.cancel();
    _deletedSub?.cancel();
    super.dispose();
  }

  bool get isOnline => _online;

  /// Publishes in-place task changes. A no-op after dispose (app exit), where
  /// a still-running job would otherwise throw from its catch block.
  void _notify() {
    if (mounted) state = {...state};
  }

  void _setOnline(bool online) {
    if (!mounted || online == _online) return;
    _online = online;
    _pump();
  }

  /// Starts what fits in the free slots (online only) and refreshes every
  /// waiting job's phase and place in line.
  void _pump() {
    if (!mounted) return;
    while (_online && _running < maxConcurrentJobs && _queue.isNotEmpty) {
      final job = _queue.removeAt(0);
      _running++;
      job.task
        ..phase = TranscriptionJobPhase.running
        ..queuePosition = null;
      unawaited(_runTranscription(job).whenComplete(() {
        _running--;
        // Renamed while the job held the file? It catches up now (silent;
        // skipped if the job went back in the queue).
        if (mounted) unawaited(syncAudioFileName(_ref.read(databaseProvider), job.recording.id));
        _pump();
      }));
    }
    for (var i = 0; i < _queue.length; i++) {
      _queue[i].task
        ..phase = _online ? TranscriptionJobPhase.queued : TranscriptionJobPhase.waitingForNetwork
        ..queuePosition = i + 1;
      final q = JobNotifications.quote(_queue[i].recording.title);
      BackgroundWorkKeeper.update(
        'transcribe:${_queue[i].recording.id}',
        _online ? 'Waiting to transcribe $q' : 'Waiting for a connection to transcribe $q',
        queued: true,
      );
    }
    _phoneQueue.pump();
    _notify();
  }

  /// Jobs held until the phone is back online (Home "Offline · N recordings
  /// waiting to upload").
  int get waitingForConnectionCount =>
      state.values.where((t) => t.isWaitingForNetwork).length;

  bool isTranscribing(String recordingId) =>
      state.containsKey(recordingId) && !state[recordingId]!.isComplete;

  TranscriptionTask? getTask(String recordingId) => state[recordingId];

  bool get hasActiveTranscriptions =>
      state.values.any((t) => !t.isComplete);

  /// [voiceProfileIds]: the people picked for it ("Any known speakers?"); non-null is
  /// saved as the recording's pick first, null keeps the stored pick.
  /// [model]: a cloud transcription model for this recording only instead
  /// of the default ("Re-transcribe in the cloud"), remembered for Retry.
  /// A job that runs on this phone ([transcribesOnPhone]) asks for no
  /// consent and no key: nothing is sent.
  Future<void> startTranscription(String recordingId, {List<String>? voiceProfileIds, String? model}) async {
    if (isTranscribing(recordingId)) return;

    // In state before the first await, so a double tap can't start two jobs.
    final task = TranscriptionTask(recordingId: recordingId);
    state = {...state, recordingId: task};

    // Remembered so Retry uses the same model; a plain start forgets it.
    await setRetryModel(recordingId, model);
    final onDevice = model == null && await transcribesOnPhone();

    // No data-use consent, no upload: tapped actions ask first
    // (ensureDataUseConsent); auto-transcribe and the widget hand-over just
    // don't start, so the row stays "Not transcribed".
    if (!onDevice && !await hasDataUseConsent()) {
      state = Map.of(state)..remove(recordingId);
      return;
    }

    final db = _ref.read(databaseProvider);
    final recording = await db.getRecording(recordingId);
    if (recording == null) {
      state = Map.of(state)..remove(recordingId);
      return;
    }

    // "Any known speakers?": the people picked now become the recording's pick (read
    // again when the job runs); null keeps the last pick.
    if (voiceProfileIds != null) {
      try {
        await db.setVoicePick(recordingId, voiceProfileIds);
      } catch (e) {
        if (kDebugMode) debugPrint('[Transcription] could not save the voice pick: $e');
      }
    }

    // Audio cut off when Android closed holo mid-recording: nothing can
    // decode it, so it fails with the reason and nothing is uploaded.
    if (audioNeverFinished(recording.audioFilePath)) {
      state = Map.of(state)..remove(recordingId);
      try {
        await db.markJobFailed(recordingId, unfinishedAudioMessage);
      } catch (e) {
        // The job is already off the line; only the saved status lags.
        if (kDebugMode) debugPrint('[Transcription] could not mark the job failed: $e');
      }
      return;
    }

    // Held from the moment it is queued (not only while running), so callers
    // that await startTranscription() — the widget hand-over in app.dart —
    // can rely on the foreground service staying up.
    BackgroundWorkKeeper.begin(
      'transcribe:$recordingId',
      'Waiting to transcribe ${JobNotifications.quote(recording.title)}',
      recordingId: recordingId,
      queued: true,
      onDevice: onDevice,
    );
    try {
      await _ref.read(interruptedJobsRecoveryProvider.future);
      // Queued jobs count as in progress on the row (Library "Transcribing").
      await db.markJobRunning(recordingId, JobStatus.transcribing);
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] could not persist queued job: $e');
    }

    if (onDevice) {
      _phoneQueue.add(_QueuedJob(task, recording, onDevice: true));
      _notify();
    } else {
      _queue.add(_QueuedJob(task, recording, model: model));
      _pump();
    }
    // Notifications off: the first start says how to hear when it's done.
    unawaited(NotificationHint.maybeShow(_ref.read(glassToastsProvider)));
  }

  /// The Retry pill / button on a failed row. Clears the failure and starts
  /// over, with the model the failed job was started with ([retryModelFor]).
  Future<void> retryTranscription(String recordingId, {List<String>? voiceProfileIds}) async {
    final model = await retryModelFor(recordingId);
    dismissTask(recordingId);
    await startTranscription(recordingId, voiceProfileIds: voiceProfileIds, model: model);
  }

  /// The cloud model recording [recordingId]'s last transcription was started
  /// with for that job only, so Retry (also after a restart) uses it again;
  /// null = the default. Forgotten once a job finishes, on a plain start,
  /// when the recording is deleted, and while AI runs on this phone only.
  Future<String?> retryModelFor(String recordingId) => retryModelOf(recordingId);

  Future<void> _runTranscription(_QueuedJob job) async {
    final task = job.task;
    final recording = job.recording;
    final db = _ref.read(databaseProvider);
    // Begun when the job was queued; ended only when it finishes or fails.
    final jobId = 'transcribe:${recording.id}';
    BackgroundWorkKeeper.update(jobId, 'Starting ${JobNotifications.quote(recording.title)}…', queued: false);
    task.stopwatch
      ..reset()
      ..start();
    var requeued = false;
    var providerLabel = 'OpenAI';
    JobProgress? progress;
    // Voice profiles: the lead-in / reference clips live here for the run.
    SpeechPipeline? pipeline;

    Future<void> fail(String message, {String? raw}) async {
      task.complete(error: message, rawError: raw ?? message);
      _notify();
      unawaited(JobNotifications.transcriptFailed(recording.id, recording.title));
      try {
        await db.markJobFailed(recording.id, message);
      } catch (e) {
        // The failure still shows on screen and in a notification; only the saved status lags.
        if (kDebugMode) debugPrint('[Transcription] could not mark the job failed: $e');
      }
    }

    // Stops this job between requests: data use withdrawn
    // ([cancelAllQueued] wakes it at once; any other path is noticed within
    // seconds) or the recording deleted. A Gemini part can wait out a rate
    // limit for up to 24 min; it must never send the audio after either.
    // A phone job sends nothing, so only a delete stops it (withdrawing data
    // use doesn't); a cloud job also stops once AI is moved to On this phone.
    final onDevice = job.onDevice;
    final stop = TranscriptionStop(
      check: onDevice
          ? () async => await db.getRecording(recording.id) == null
          : () async => !await hasDataUseConsent() || await cloudAiOff() || await db.getRecording(recording.id) == null,
    );
    if (!onDevice) _stops[recording.id] = stop;

    try {
      // Consent withdrawn while it waited (onboarding replay › Decline):
      // back to "Not transcribed", nothing sent. So is a cloud job while AI
      // runs on this phone only (a restored backup's picks, a remembered
      // cloud Retry).
      if (!onDevice && (!await hasDataUseConsent() || await cloudAiOff())) {
        task.complete(error: 'Cancelled');
        state = Map.of(state)..remove(recording.id);
        await db.markJobIdle(recording.id);
        return;
      }

      // Await the provider so we always get the user's saved value rather than
      // silently falling back to the default if settings haven't loaded yet.
      final settings = await _ref.read(settingsProvider.future);
      final maxConcurrent = settings.maxConcurrentChunks;

      // A stale id (a model dropped by a later build) falls back to the
      // default (Gemini since 1.1.2). A phone job runs the phone's model; a
      // cloud job with the phone picked (Both, its models not downloaded)
      // runs the cloud model picked last.
      final model = onDevice
          ? AppConstants.transcriptionModelLocal
          : job.model ??
              (isLocalTranscriptionModel(settings.defaultTranscriptionModel)
                  ? await cloudTranscriptionModel()
                  : AppConstants.transcriptionModels.any((m) => m.id == settings.defaultTranscriptionModel)
                      ? settings.defaultTranscriptionModel
                      : AppConstants.defaultTranscriptionModel);
      final keys = await loadProviderKeys();
      // Every listed speech model has a speech provider; anything else is an
      // error, never quietly sent to OpenAI.
      final apiProvider = ProviderRegistry.speechProviderOf(model) ?? (throw ModelNotAvailableException(model));
      providerLabel = apiProvider.label;
      if (apiProvider.needsKey && !keys.has(apiProvider)) {
        await fail('No $providerLabel key yet. Add one in Settings › API keys.');
        return;
      }
      final audioSec = math.max(1, recording.durationMs ~/ 1000);
      TranscriptionProgress? lastProgress;
      void showProgress() {
        final p = lastProgress;
        if (p == null) return;
        // Throttled to once a second by the keeper.
        BackgroundWorkKeeper.update(
            jobId, transcriptionNotificationText(recording.title, p, percent: task.percent));
      }

      final traits = ProviderRegistry.speechTraits(apiProvider);
      final jobProgress = progress = JobProgress(task,
          audioSeconds: audioSec,
          tauPerAudioSecond: traits.easeSecondsPerAudioSecond,
          minTauSeconds: traits.minEaseSeconds, onEased: () {
        _notify();
        showProgress();
      });

      // Parts waiting out Gemini's rate limit: while any does, the progress
      // says "Waiting for Gemini (rate limit)…" instead of looking stuck.
      var rateLimitedParts = 0;
      void onRateLimitWait(bool waiting) {
        rateLimitedParts = math.max(0, rateLimitedParts + (waiting ? 1 : -1));
        final p = lastProgress?.withRateLimited(rateLimitedParts > 0);
        if (p == null || task.isComplete) return;
        task.progress = p;
        lastProgress = p;
        _notify();
        showProgress();
      }

      // The people picked for this recording ("Any known speakers?"), with clips.
      // Nobody → today's path, unchanged.
      final people = await _pickedPeople(recording.id, apiProvider);
      final linkModel = settings.defaultTagModel;
      final phoneSetup = onDevice ? await _ref.read(phoneSpeechSetupProvider)() : null;
      final SpeechPipeline speech;
      try {
        speech = pipeline = await buildSpeechPipeline(
          people: people,
          provider: apiProvider,
          speech: (turnBreaks) => ProviderRegistry.speech(
            model,
            keys,
            SpeechOptions(
              parts: GeminiClient.partsFor(audioSec),
              onRateLimitWait: onRateLimitWait,
              stop: stop,
              turnBreaks: turnBreaks,
              phone: phoneSetup,
            ),
          ),
          workDir: () async => p.join((await getTemporaryDirectory()).path, 'voice_run_${recording.id}'),
          clipPath: (clip) => _ref.read(voiceRepositoryProvider).clipPath(clip),
          // A phone job is one piece (no speakers to join), and the phone's
          // tag model reads too little to join a cloud job's pieces.
          linkModel: onDevice || isLocalTagModel(linkModel) ? null : linkModel,
          keys: keys,
          stop: stop,
        );
      } on TooManyVoicesException {
        await fail(tooManyVoicesMessage(providerLabel));
        return;
      }
      final names = speech.names;

      final service = TranscriptionService();
      final result = await service.transcribe(
        // Fresh from the row: the file may have been renamed since it was queued.
        (await db.getRecording(recording.id))?.audioFilePath ?? recording.audioFilePath,
        speech.client,
        database: db,
        recordingId: recording.id,
        durationMs: recording.durationMs,
        maxConcurrent: maxConcurrent,
        onProgress: (update) {
          final p = update.withRateLimited(rateLimitedParts > 0);
          task.progress = p;
          lastProgress = p;
          jobProgress.onProgress(p);
          _notify();
          showProgress();
        },
        onPartialSegments: (segments, chunksInOrder, totalChunks, provisional) {
          task.addPartial(segments, chunksInOrder, totalChunks, provisionalSpeakers: provisional);
          _notify();
        },
        speakerLinker: speech.linker,
        stop: stop,
        voiceNames: speech.voiceNames,
      );
      jobProgress.stop();

      // The transcript is saved at this point; a failed cost log must not
      // turn the row into "Couldn't transcribe".
      try {
        // The lead-in is billed as audio too: count what was sent.
        final durationSec = recording.durationMs ~/ 1000 + speech.extraSentSeconds.round();
        await UsageLogger.speech(db, model: model, audioSeconds: durationSec, recordingId: recording.id);
      } catch (e) {
        if (kDebugMode) debugPrint('[Transcription] usage log failed: $e');
      }
      // Gemini voice names: the general-model requests (audio of every
      // piece + the clips), logged under speaker matching.
      if (names != null && (names.namesInputTokens > 0 || names.namesOutputTokens > 0)) {
        try {
          await UsageLogger.text(db, UsageOp.speakerLink,
              billedModel: names.namesModel,
              inputTokens: names.namesInputTokens,
              outputTokens: names.namesOutputTokens,
              recordingId: recording.id);
        } catch (e) {
          if (kDebugMode) debugPrint('[Transcription] voice names usage log failed: $e');
        }
      }
      // One log for the speaker matching, only when the linker really ran.
      if (result.linkInputTokens > 0 || result.linkOutputTokens > 0) {
        try {
          await UsageLogger.text(db, UsageOp.speakerLink,
              billedModel: linkModel,
              inputTokens: result.linkInputTokens,
              outputTokens: result.linkOutputTokens,
              recordingId: recording.id);
        } catch (e) {
          if (kDebugMode) debugPrint('[Transcription] speaker_link usage log failed: $e');
        }
      }
      await db.markJobDone(recording.id);
      await setRetryModel(recording.id, null);

      _ref.invalidate(transcriptProvider(recording.id));
      task.noSpeech = hasNoSpeech(result.segments);
      final missed = await notePhoneTranscript(_ref,
          recordingId: recording.id, result: result, client: speech.inner, durationMs: recording.durationMs);
      final skipped = task.noSpeech ? null : await _skippedForMissingKey();
      task.complete();
      _notify();
      unawaited(task.noSpeech
          ? JobNotifications.transcriptNoSpeech(recording.id, recording.title)
          : JobNotifications.transcriptReady(recording.id, recording.title, note: skipped?.line));
      if (skipped != null) _toastSkipped(skipped);

      // A silent recording has nothing to tag or summarize: skip both
      // quietly instead of paying for junk results.
      if (!task.noSpeech) {
        // Started before this job lets go of the foreground service, so the
        // summary can keep using it (Android 14 won't start a new one from the
        // background).
        final autoSummary = _maybeAutoSummarize(recording.id);
        final picked = _ref.read(settingsProvider).valueOrNull?.defaultTagModel;
        // Both falls back to the cloud tag model without the phone's.
        final tagsOnPhone = picked != null && isLocalTagModel(await resolveTagModel(picked));
        Future<void> tag() async {
          // Tags and a gist of a transcript the phone missed would be invented.
          if (missed) return;
          final q = JobNotifications.quote(recording.title);
          BackgroundWorkKeeper.update(jobId, tagsOnPhone ? 'Tagging $q on this phone' : 'Tagging $q…');
          await _maybeAutoTag(recording.id);
        }

        if (onDevice) {
          // Phone tags run here, inside the phone's lane; cloud tags and the
          // summary wait for the network after it is free.
          if (tagsOnPhone) await tag();
          job.afterLane = () async {
            try {
              if (!tagsOnPhone) await tag();
              await autoSummary;
            } catch (e) {
              if (kDebugMode) debugPrint('[Transcription] ${recording.id} follow-up failed: $e');
            } finally {
              BackgroundWorkKeeper.end(jobId);
            }
          };
        } else {
          await tag();
          await autoSummary;
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] ${recording.id} failed: $e');
      if (!task.isComplete && (stop.isStopped || isStoppedFailure(e))) {
        // Stopped on purpose: back to "Not transcribed" quietly (no failure
        // row, toast or notification; the recording may be gone).
        progress?.stop();
        task.complete(error: 'Cancelled');
        state = Map.of(state)..remove(recording.id);
        try {
          await db.markJobIdle(recording.id);
        } catch (e) {
          // Stopped either way (the recording may be gone); only the saved status lags.
          if (kDebugMode) debugPrint('[Transcription] could not mark the job idle: $e');
        }
      } else if (!task.isComplete) {
        progress?.stop();
        if (!onDevice && isNetworkFailure(e) && !await _checkOnline()) {
          // Offline, not broken: wait at the front of the line and start
          // again by itself when a network comes back.
          requeued = true;
          task
            ..progress = null
            ..fraction = 0
            ..phase = TranscriptionJobPhase.waitingForNetwork
            ..clearPartial();
          task.stopwatch
            ..stop()
            ..reset();
          _queue.insert(0, job);
          try {
            await db.markJobRunning(recording.id, JobStatus.transcribing);
          } catch (e) {
            // Queued again either way; only the saved status lags.
            if (kDebugMode) debugPrint('[Transcription] could not mark the job waiting: $e');
          }
        } else {
          await fail(describeTranscriptionError(e, providerLabel: providerLabel), raw: e.toString());
        }
      }
    } finally {
      progress?.stop();
      await pipeline?.dispose();
      if (identical(_stops[recording.id], stop)) _stops.remove(recording.id);
      // A phone job with cloud follow-ups ends its background work after
      // them ([_QueuedJob.afterLane]).
      if (!requeued && job.afterLane == null) BackgroundWorkKeeper.end(jobId);
    }
  }

  /// The people picked for [recordingId] (its stored pick), without deleted
  /// ones or people with no clips; empty when nobody was picked, voices are
  /// off for [provider] ([voicesOnFor]) or the pick can't be read.
  Future<List<VoicePerson>> _pickedPeople(String recordingId, ApiProvider provider) async {
    if (!voicesOnFor(provider)) return const [];
    try {
      final row = await _ref.read(databaseProvider).getRecording(recordingId);
      final ids = VoicePick.decode(row?.voicePick);
      if (ids.isEmpty) return const [];
      final people = await _ref.read(voiceRepositoryProvider).getPeopleByIds(ids);
      return [for (final person in people) if (person.clips.isNotEmpty) person];
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] could not read the voice pick: $e');
      return const [];
    }
  }

  /// The running jobs' stops, by recording id.
  final _stops = <String, TranscriptionStop>{};

  /// Fresh probe, so a stale cached value can't hold a job forever.
  Future<bool> _checkOnline() async {
    try {
      final online = await _connectivity.isOnline();
      _online = online;
      return online;
    } catch (_) {
      return _online;
    }
  }

  /// Auto-summary / auto-tag that are on but whose model has no key, so
  /// [_maybeAutoSummarize] / [_maybeAutoTag] will skip them. Never throws.
  Future<SkippedAutoJobs?> _skippedForMissingKey() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final settings = await _ref.read(settingsProvider.future);
      final keys = await loadProviderKeys();
      // An unknown model (deleted custom model) isn't a missing key: the
      // job is skipped without a key note (nothing is ever sent for it).
      ApiProvider? keyless(String model) {
        final p = ChatService.providerOf(model);
        return p == null || keys.hasForModel(model, p) ? null : p;
      }

      // On this phone only, summaries are off: nothing was skipped.
      final summaryOn = (prefs.getBool(PrefKeys.autoSummary) ?? false) && !await cloudAiOff();
      final tagsOn = settings.autoTag && (settings.configuredTags.isNotEmpty || settings.allowAiSuggestedTags);
      final tagModel = await resolveTagModel(settings.defaultTagModel);
      final summary = summaryOn ? keyless(settings.defaultSummaryModel) : null;
      final tags = tagsOn ? keyless(tagModel) : null;
      String? nameOf(ApiProvider? p, String model) =>
          p != null && p.perModelKey ? (CustomModelStore.byId(model)?.displayName ?? model) : null;
      return SkippedAutoJobs.of(
        summary: summary,
        tags: tags,
        summaryModel: nameOf(summary, settings.defaultSummaryModel),
        tagsModel: nameOf(tags, tagModel),
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] missing-key check failed: $e');
      return null;
    }
  }

  /// Skips already told in a toast this run: one toast per cause, not one
  /// per recording (the notification still says it every time).
  final _toldSkipped = <SkippedAutoJobs>{};

  /// With holo on screen (no notification then): "Summary skipped · No
  /// Anthropic key yet" [Add key], once per cause per run.
  void _toastSkipped(SkippedAutoJobs skipped) {
    try {
      if (!JobNotifications.onScreen || !_toldSkipped.add(skipped)) return;
      _ref.read(glassToastsProvider).show(
            skipped.headline,
            kind: ToastKind.info,
            sub: skipped.detail,
            action: ToastAction(
              'Add key',
              () => appRouter.push(
                HoloRoutes.settingsPage(skipped.onlyCustomKeys ? SettingsPage.custom : SettingsPage.keys),
              ),
            ),
          );
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] skipped toast: $e');
    }
  }

  /// Settings › "Summarize automatically" (pref `auto_summary`, default off):
  /// queue a summary with the default summary model once the transcript is
  /// saved. Skipped when that model's key is missing, so a missing key never
  /// turns into a failed-summary row; [_skippedForMissingKey] says so.
  Future<void> _maybeAutoSummarize(String recordingId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool(PrefKeys.autoSummary) ?? false)) return;
      // On this phone only: summaries are off.
      if (await cloudAiOff()) return;

      final settings = await _ref.read(settingsProvider.future);
      final model = settings.defaultSummaryModel;
      final keys = await loadProviderKeys();
      if (!ChatService.hasKeyFor(model, keys)) return;

      await _ref.read(backgroundSummaryProvider.notifier).startSummary(recordingId, modelId: model);
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] auto-summary not started: $e');
    }
  }

  @visibleForTesting
  Future<void> autoTagForTest(String recordingId, ChatService chat) => _maybeAutoTag(recordingId, chat: chat);

  Future<void> _maybeAutoTag(String recordingId, {ChatService? chat}) async {
    try {
      final settings = _ref.read(settingsProvider).valueOrNull;
      if (settings == null || !settings.autoTag) return;
      // In Both, the cloud tag model while the phone's isn't downloaded.
      final model = await resolveTagModel(settings.defaultTagModel);
      final onPhone = isLocalTagModel(model);
      // On the phone nothing is sent, so no data-use consent is needed.
      if (!onPhone && !await hasDataUseConsent()) return;
      // The tags model isn't on the phone yet: the recording says so, with
      // a Download button.
      if (onPhone && !await LocalLlm.instance.isReady()) {
        await _ref.read(localNotesProvider.notifier).set(recordingId, LocalNote.tagsSkipped, true);
        return;
      }

      final keys = await loadProviderKeys();
      if (!ChatService.hasKeyFor(model, keys)) return;

      // No allowed tags and AI suggestions off: no call. Replaces the AI tags
      // and the gist of an earlier transcript (even with none: they came
      // from the old text); manual tags stay.
      final tagSettings = model == settings.defaultTagModel ? settings : settings.copyWith(defaultTagModel: model);
      await TaggingAction(_ref.read(databaseProvider), TagService(chatService: chat))
          .run(recordingId, settings: tagSettings, keys: keys, withGist: true, cleanup: true);
      unawaited(_ref.read(localNotesProvider.notifier).set(recordingId, LocalNote.tagsSkipped, false));
    } catch (e) {
      // Tagging is best-effort: log it, never fail the transcript.
      if (kDebugMode) debugPrint('[Transcription] auto-tag failed for $recordingId: $e');
    }
  }

  /// Puts a job that is still waiting (queued or offline) back to "Not
  /// transcribed". Running jobs can't be stopped. True when a job was taken
  /// out (swipe-delete's Undo puts it back).
  Future<bool> cancelQueued(String recordingId) async {
    final index = _queue.indexWhere((j) => j.recording.id == recordingId);
    final job = index >= 0 ? _queue.removeAt(index) : _phoneQueue.removeWhere((j) => j.recording.id == recordingId);
    if (job == null) return false;
    job.task.complete(error: 'Cancelled');
    state = Map.of(state)..remove(recordingId);
    BackgroundWorkKeeper.end('transcribe:$recordingId');
    _pump();
    await _ref.read(databaseProvider).markJobIdle(recordingId);
    await syncAudioFileName(_ref.read(databaseProvider), recordingId);
    return true;
  }

  /// Data use withdrawn (Settings › About & privacy): every job still
  /// waiting goes back to "Not transcribed", and every running one stops
  /// before its next request (a part waiting out a rate limit wakes now and
  /// sends nothing more). A request already on the wire finishes; its
  /// answer isn't saved and nothing after it (tags, summary) is sent. Phone
  /// jobs send nothing and carry on.
  Future<void> cancelAllQueued() async {
    for (final s in _stops.values) {
      s.stop();
    }
    for (final id in [for (final j in _queue) j.recording.id]) {
      await cancelQueued(id);
    }
  }

  void dismissTask(String recordingId) {
    final task = state[recordingId];
    if (task != null && task.isComplete) {
      state = Map.from(state)..remove(recordingId);
    }
  }

  /// Clears a failed row back to "Not transcribed" without retrying.
  Future<void> dismissFailure(String recordingId) async {
    if (isTranscribing(recordingId)) return;
    dismissTask(recordingId);
    await _ref.read(databaseProvider).markJobIdle(recordingId);
  }
}

final backgroundTranscriptionProvider =
    StateNotifierProvider<BackgroundTranscriptionManager, Map<String, TranscriptionTask>>(
  (ref) => BackgroundTranscriptionManager(ref),
);
