import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' show Value;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/deepgram_client.dart';
import '../../../core/api/meta_client.dart';
import '../../../core/api/gemini_client.dart';
import '../../../core/api/openai_client.dart';
import '../../../core/api/transcription_client.dart';
import '../../../core/config/api_provider.dart';
import '../../../core/database/app_database.dart';
import '../../../core/router/app_router.dart' show appRouter;
import '../../../core/router/holo_routes.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/job_notifications.dart';
import '../../../core/services/network_status.dart';
import '../../../core/services/notification_hint.dart';
import '../../../core/services/unfinished_audio.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/summary_language.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/services/recording_rename.dart';
import '../../chat/services/chat_service.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/data_use_disclosure.dart' show hasDataUseConsent;
import '../../voices/models/voice_models.dart';
import '../../voices/providers/voice_providers.dart';
import '../../voices/services/voice_lead_in.dart';
import '../../voices/voice_limits.dart';
import '../providers/transcription_provider.dart';
import 'background_summary_manager.dart';
import 'gemini_voice_names_client.dart';
import 'speaker_linker.dart';
import 'tag_service.dart';
import 'transcription_service.dart';
import 'voice_lead_in_client.dart';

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
  _QueuedJob(this.task, this.recording);
}

class BackgroundTranscriptionManager extends StateNotifier<Map<String, TranscriptionTask>> {
  final Ref _ref;

  /// Recordings transcribed at the same time; the rest wait in FIFO order
  /// ("Next in line"). Two keeps v1's "concurrent" behaviour while stopping
  /// a batch of imports from opening 15 uploads each.
  static const maxConcurrentJobs = 2;

  final _queue = <_QueuedJob>[];
  int _running = 0;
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

  /// [voiceProfileIds]: the people picked for it ("Who's in"); non-null is
  /// saved as the recording's pick first, null keeps the stored pick.
  Future<void> startTranscription(String recordingId, {List<String>? voiceProfileIds}) async {
    if (isTranscribing(recordingId)) return;

    // In state before the first await, so a double tap can't start two jobs.
    final task = TranscriptionTask(recordingId: recordingId);
    state = {...state, recordingId: task};

    // No data-use consent, no upload: tapped actions ask first
    // (ensureDataUseConsent); auto-transcribe and the widget hand-over just
    // don't start, so the row stays "Not transcribed".
    if (!await hasDataUseConsent()) {
      state = Map.of(state)..remove(recordingId);
      return;
    }

    final db = _ref.read(databaseProvider);
    final recording = await db.getRecording(recordingId);
    if (recording == null) {
      state = Map.of(state)..remove(recordingId);
      return;
    }

    // "Who's in": the people picked now become the recording's pick (read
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
      } catch (_) {}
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
    );
    try {
      await _ref.read(interruptedJobsRecoveryProvider.future);
      // Queued jobs count as in progress on the row (Library "Transcribing").
      await db.markJobRunning(recordingId, JobStatus.transcribing);
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] could not persist queued job: $e');
    }

    _queue.add(_QueuedJob(task, recording));
    _pump();
    // Notifications off: the first start says how to hear when it's done.
    unawaited(NotificationHint.maybeShow(_ref.read(glassToastsProvider)));
  }

  /// The Retry pill / button on a failed row. Clears the failure and starts
  /// over.
  Future<void> retryTranscription(String recordingId, {List<String>? voiceProfileIds}) async {
    dismissTask(recordingId);
    await startTranscription(recordingId, voiceProfileIds: voiceProfileIds);
  }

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
    Timer? easeTimer;
    // Voice profiles: the lead-in / reference clips live here for the run.
    Directory? voiceDir;
    VoiceLeadIn? leadIn;

    Future<void> fail(String message, {String? raw}) async {
      task.complete(error: message, rawError: raw ?? message);
      _notify();
      unawaited(JobNotifications.transcriptFailed(recording.id, recording.title));
      try {
        await db.markJobFailed(recording.id, message);
      } catch (_) {}
    }

    void setFraction(double value) {
      if (value <= task.fraction) return;
      task.fraction = math.min(value, 0.99);
      // Not persisted: the in-memory task is the live source, and a job from
      // a dead process is failed by the start-up recovery.
    }

    // Stops this job between requests: data use withdrawn
    // ([cancelAllQueued] wakes it at once; any other path is noticed within
    // seconds) or the recording deleted. A Gemini part can wait out a rate
    // limit for up to 24 min; it must never send the audio after either.
    final stop = TranscriptionStop(
      check: () async => !await hasDataUseConsent() || await db.getRecording(recording.id) == null,
    );
    _stops[recording.id] = stop;

    try {
      // Consent withdrawn while it waited (onboarding replay › Decline):
      // back to "Not transcribed", nothing sent.
      if (!await hasDataUseConsent()) {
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
      // default (Gemini since 1.1.2).
      final model = AppConstants.transcriptionModels
              .any((m) => m.id == settings.defaultTranscriptionModel)
          ? settings.defaultTranscriptionModel
          : AppConstants.defaultTranscriptionModel;
      final provider = ApiPricing.getProvider(model);
      final keys = await loadProviderKeys();
      final apiProvider = ApiProvider.fromId(provider) ?? ApiProvider.openai;
      providerLabel = apiProvider.label;
      final key = keys[apiProvider];
      if (key == null) {
        await fail('No $providerLabel key yet. Add one in Settings › API keys.');
        return;
      }
      // While the server works there are no progress events (one file after
      // its upload, or a part that takes minutes), so the percentage eases
      // toward the next milestone instead of freezing.
      final audioSec = math.max(1, recording.durationMs ~/ 1000);
      final ease = ProgressEase(audioSeconds: audioSec);
      TranscriptionProgress? lastProgress;
      void showProgress() {
        final p = lastProgress;
        if (p == null) return;
        // Throttled to once a second by the keeper.
        BackgroundWorkKeeper.update(
            jobId, transcriptionNotificationText(recording.title, p, percent: task.percent));
      }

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

      // The people picked for this recording ("Who's in"), with clips.
      // Nobody → today's path, unchanged.
      final people = await _pickedPeople(recording.id, apiProvider);
      final strategy = people.isEmpty ? null : voiceStrategyFor(apiProvider);
      final maxPeople = maxVoicePeopleFor(apiProvider);
      if (maxPeople != null && people.length > maxPeople) {
        await fail(tooManyVoicesMessage(providerLabel));
        return;
      }
      List<VoiceReference>? references;
      List<VoiceNamesPerson>? namesPeople;
      if (strategy != null) {
        voiceDir = Directory(p.join((await getTemporaryDirectory()).path, 'voice_run_${recording.id}'));
        try {
          final repo = _ref.read(voiceRepositoryProvider);
          switch (strategy) {
            case VoiceStrategy.leadIn:
              leadIn = await VoiceLeadIn.build([
                for (final person in people)
                  LeadInPersonInput(
                    profileId: person.id,
                    name: person.name,
                    clipPaths: [for (final c in person.clips) await repo.clipPath(c)],
                  ),
              ], workDir: voiceDir.path);
            case VoiceStrategy.nativeReferences:
              references = await VoiceReferencesClient.prepare(people, workDir: voiceDir.path, clipPath: repo.clipPath);
            case VoiceStrategy.namesFromGeneralModel:
              namesPeople = [
                for (final person in people)
                  (
                    profileId: person.id,
                    name: person.name,
                    clipPaths: [for (final c in person.clips) await repo.clipPath(c)],
                  ),
              ];
          }
        } catch (e) {
          // A clip that can't be read: transcribed without voices rather
          // than not at all.
          if (kDebugMode) debugPrint('[Transcription] voices not used: $e');
          leadIn = null;
          references = null;
          namesPeople = null;
        }
      }
      final voiceLeadIn = leadIn;

      final TranscriptionClient inner = switch (apiProvider) {
        ApiProvider.meta => MetaClient(apiKey: key),
        ApiProvider.deepgram => DeepgramClient(apiKey: key),
        ApiProvider.gemini => GeminiClient(
            apiKey: key,
            transcriptionModel: model,
            parts: GeminiClient.partsFor(audioSec),
            onRateLimitWait: onRateLimitWait,
            stop: stop,
            turnBreaks: voiceLeadIn == null ? const [] : VoiceLeadInClient.turnBreaks(voiceLeadIn.plan),
          ),
        _ => OpenAIClient(apiKey: key),
      };
      VoiceLeadInClient? leadInClient;
      if (voiceLeadIn != null) {
        leadInClient = VoiceLeadInClient.wrap(inner, voiceLeadIn,
            workDir: voiceDir!.path,
            // Meta converts every piece to WAV anyway: no AAC step between.
            extension: apiProvider == ApiProvider.meta ? '.wav' : '.m4a');
        if (leadInClient == null) {
          await fail(tooManyVoicesMessage(providerLabel));
          return;
        }
      }
      final names = namesPeople != null && namesPeople.isNotEmpty && inner is GeminiClient
          ? GeminiVoiceNamesClient.flash(inner, namesPeople)
          : null;
      final TranscriptionClient client = leadInClient ??
          names ??
          (references != null && references.isNotEmpty && inner is SpeakerReferenceTranscriptionClient
              ? VoiceReferencesClient(inner, references)
              : inner);
      // Names for the people actually sent (profile id → name).
      final voiceNames = leadInClient != null || names != null || client is VoiceReferencesClient
          ? {for (final person in people) person.id: person.name}
          : null;

      // Joins speakers across chunks (long recordings) with the user's tag
      // model; null when that model's key is missing. Known voices keep
      // their labels and are shown to it by name.
      final linkModel = settings.defaultTagModel;
      final linkProvider = ChatService.providerOf(linkModel);
      final linker = linkProvider != null && keys.hasForModel(linkModel, linkProvider)
          ? SpeakerLinker(
              model: linkModel,
              voiceNames: voiceNames ?? const {},
              send: (prompt) async {
                await stop.throwIfStopped();
                final r = await ChatService().sendMessage(prompt, '', [], model: linkModel, keys: keys);
                return (text: r.text, inputTokens: r.inputTokens, outputTokens: r.outputTokens);
              },
            )
          : null;

      final service = TranscriptionService();
      final result = await service.transcribe(
        // Fresh from the row: the file may have been renamed since it was queued.
        (await db.getRecording(recording.id))?.audioFilePath ?? recording.audioFilePath,
        client,
        database: db,
        recordingId: recording.id,
        durationMs: recording.durationMs,
        maxConcurrent: maxConcurrent,
        onProgress: (update) {
          final progress = update.withRateLimited(rateLimitedParts > 0);
          task.progress = progress;
          lastProgress = progress;
          setFraction(progress.overallFraction);
          ease.onProgress(progress, task.fraction, DateTime.now());
          if (ease.isActive && easeTimer == null) {
            easeTimer = Timer.periodic(const Duration(seconds: 1), (_) {
              if (task.isComplete) return;
              final v = ease.valueAt(DateTime.now());
              if (v == null) return;
              final before = task.percent;
              setFraction(v);
              if (task.percent != before) {
                _notify();
                showProgress();
              }
            });
          } else if (!ease.isActive) {
            easeTimer?.cancel();
            easeTimer = null;
          }
          _notify();
          showProgress();
        },
        onPartialSegments: (segments, chunksInOrder, totalChunks, provisional) {
          task.addPartial(segments, chunksInOrder, totalChunks, provisionalSpeakers: provisional);
          _notify();
        },
        speakerLinker: linker,
        stop: stop,
        voiceNames: voiceNames,
      );
      easeTimer?.cancel();

      // The transcript is saved at this point; a failed cost log must not
      // turn the row into "Couldn't transcribe".
      try {
        // The lead-in is billed as audio too: count what was sent.
        final durationSec = recording.durationMs ~/ 1000 + (leadInClient?.sentSeconds ?? 0).round();
        final cost = ApiPricing.calculateTranscriptionCost(durationSec, model: model);
        await db.insertUsageLog(UsageLogsCompanion(
          operationType: const Value('transcription'),
          model: Value(model),
          provider: Value(provider),
          audioDurationSeconds: Value(durationSec),
          costUsd: Value(cost),
          recordingId: Value(recording.id),
        ));
      } catch (e) {
        if (kDebugMode) debugPrint('[Transcription] usage log failed: $e');
      }
      // Gemini voice names: the general-model requests (audio of every
      // piece + the clips), logged under speaker matching.
      if (names != null && (names.namesInputTokens > 0 || names.namesOutputTokens > 0)) {
        try {
          await db.insertUsageLog(UsageLogsCompanion(
            operationType: const Value('speaker_link'),
            model: Value(names.namesModel),
            provider: Value(ApiPricing.getProvider(names.namesModel)),
            inputTokens: Value(names.namesInputTokens),
            outputTokens: Value(names.namesOutputTokens),
            costUsd: Value(names.namesCostUsd),
            recordingId: Value(recording.id),
          ));
        } catch (e) {
          if (kDebugMode) debugPrint('[Transcription] voice names usage log failed: $e');
        }
      }
      // One log for the speaker matching, only when the linker really ran.
      if (result.linkInputTokens > 0 || result.linkOutputTokens > 0) {
        try {
          await db.insertUsageLog(UsageLogsCompanion(
            operationType: const Value('speaker_link'),
            model: Value(linkModel),
            provider: Value(ApiPricing.getProvider(linkModel)),
            inputTokens: Value(result.linkInputTokens),
            outputTokens: Value(result.linkOutputTokens),
            costUsd: Value(ApiPricing.calculateChatCost(
                linkModel, result.linkInputTokens, result.linkOutputTokens)),
            recordingId: Value(recording.id),
          ));
        } catch (e) {
          if (kDebugMode) debugPrint('[Transcription] speaker_link usage log failed: $e');
        }
      }
      await db.markJobDone(recording.id);

      _ref.invalidate(transcriptProvider(recording.id));
      task.noSpeech = hasNoSpeech(result.segments);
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

        BackgroundWorkKeeper.update(jobId, 'Tagging ${JobNotifications.quote(recording.title)}…');
        await _maybeAutoTag(recording.id);
        await autoSummary;
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] ${recording.id} failed: $e');
      if (!task.isComplete && (stop.isStopped || isStoppedFailure(e))) {
        // Stopped on purpose: back to "Not transcribed" quietly (no failure
        // row, toast or notification; the recording may be gone).
        easeTimer?.cancel();
        task.complete(error: 'Cancelled');
        state = Map.of(state)..remove(recording.id);
        try {
          await db.markJobIdle(recording.id);
        } catch (_) {}
      } else if (!task.isComplete) {
        easeTimer?.cancel();
        if (isNetworkFailure(e) && !await _checkOnline()) {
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
          } catch (_) {}
        } else {
          await fail(describeTranscriptionError(e, providerLabel: providerLabel), raw: e.toString());
        }
      }
    } finally {
      easeTimer?.cancel();
      await _cleanUpVoices(leadIn, voiceDir);
      if (identical(_stops[recording.id], stop)) _stops.remove(recording.id);
      if (!requeued) BackgroundWorkKeeper.end(jobId);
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

  /// Deletes a run's lead-in and reference clips. Never throws.
  static Future<void> _cleanUpVoices(VoiceLeadIn? leadIn, Directory? dir) async {
    try {
      await leadIn?.dispose();
      if (dir != null && await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] voice clean-up: $e');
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

      final summaryOn = prefs.getBool(PrefKeys.autoSummary) ?? false;
      final tagsOn = settings.autoTag && (settings.configuredTags.isNotEmpty || settings.allowAiSuggestedTags);
      final summary = summaryOn ? keyless(settings.defaultSummaryModel) : null;
      final tags = tagsOn ? keyless(settings.defaultTagModel) : null;
      String? nameOf(ApiProvider? p, String model) =>
          p != null && p.perModelKey ? (CustomModelStore.byId(model)?.displayName ?? model) : null;
      return SkippedAutoJobs.of(
        summary: summary,
        tags: tags,
        summaryModel: nameOf(summary, settings.defaultSummaryModel),
        tagsModel: nameOf(tags, settings.defaultTagModel),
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
      if (!await hasDataUseConsent()) return;
      final settings = _ref.read(settingsProvider).valueOrNull;
      if (settings == null || !settings.autoTag) return;

      final configuredTags = settings.configuredTags;
      final allowAiSuggested = settings.allowAiSuggestedTags;

      // If no configured tags and AI suggestions disabled, skip tagging
      if (configuredTags.isEmpty && !allowAiSuggested) return;

      final db = _ref.read(databaseProvider);
      final transcript = await db.getTranscriptForRecording(recordingId);
      if (transcript == null || transcript.fullText.isEmpty) return;

      final keys = await loadProviderKeys();
      final model = settings.defaultTagModel;
      if (!ChatService.hasKeyFor(model, keys)) return;

      final tagService = TagService(chatService: chat);
      final result = await tagService.generateTags(
        transcript.fullText,
        model: model,
        keys: keys,
        allowedTags: configuredTags.isNotEmpty ? configuredTags : null,
        customPrompt: settings.effectiveTagPrompt,
        allowAiSuggestedTags: allowAiSuggested,
        summary: transcript.summary,
        withGist: true,
        gistLanguage: summaryLanguageForPrompt(settings.summaryLanguage),
      );

      // Replaces the AI tags of an earlier transcript (even with none: they
      // came from the old text); manual tags stay.
      await TagService.applyAutoTags(db, recordingId, result.tags, clearWhenNone: true);
      // The one-line gist "Ask across recordings" indexes; same call, so no
      // extra cost. A reply without one clears the old text's gist too.
      await db.saveGist(transcript.id, result.gist);

      final cost = ApiPricing.calculateChatCost(result.billedModel, result.inputTokens, result.outputTokens);
      await db.insertUsageLog(UsageLogsCompanion(
        operationType: const Value('tagging'),
        model: Value(result.billedModel),
        provider: Value(ApiPricing.getProvider(result.billedModel)),
        inputTokens: Value(result.inputTokens),
        outputTokens: Value(result.outputTokens),
        costUsd: Value(cost),
        recordingId: Value(recordingId),
      ));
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
    if (index < 0) return false;
    final job = _queue.removeAt(index);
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
  /// answer isn't saved and nothing after it (tags, summary) is sent.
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

/// Foreground-notification text for a transcription in progress:
/// "Uploading “Weekly sync” · 31%", "Transcribing “Weekly sync” · 42% · 2/8
/// parts". [percent] is the job's overall (eased) percentage, as in the app.
String transcriptionNotificationText(String title, TranscriptionProgress p, {int? percent}) {
  final q = JobNotifications.quote(title);
  final pct = (p.progress.clamp(0.0, 1.0) * 100).round();
  final overall = percent == null ? '' : ' · $percent%';
  final chunked = p.totalChunks > 1;
  if (p.rateLimited) {
    return chunked
        ? '${TranscriptionProgress.rateLimitLabel} $q$overall · ${p.completedChunks}/${p.totalChunks} parts'
        : '${TranscriptionProgress.rateLimitLabel} $q';
  }
  return switch (p.phase) {
    TranscriptionPhase.splitting => 'Preparing $q…',
    TranscriptionPhase.uploading when chunked =>
      'Transcribing $q$overall · ${p.completedChunks}/${p.totalChunks} parts',
    TranscriptionPhase.uploading => 'Uploading $q · $pct%',
    TranscriptionPhase.processing when chunked =>
      'Transcribing $q$overall · ${p.completedChunks}/${p.totalChunks} parts',
    TranscriptionPhase.processing => percent == null ? 'Transcribing $q…' : 'Transcribing $q$overall',
    TranscriptionPhase.merging => 'Finishing $q…',
  };
}

/// Moves a job's fraction by time alone while the server works: from where
/// it stands when the pending work changes, exponentially toward
/// [TranscriptionProgress.easeCeiling]. The time constant is 60 % of one
/// part's audio length (a whole file counts as one part), at least 20 s.
class ProgressEase {
  ProgressEase({required this.audioSeconds});

  final int audioSeconds;
  double tauSeconds = 20;
  double? _ceiling;
  double _base = 0;
  DateTime _since = DateTime.fromMillisecondsSinceEpoch(0);

  bool get isActive => _ceiling != null;

  /// Call on every progress event with the job's fraction after the event.
  /// Restarts the ease when the pending work changes or a real event got
  /// ahead of the eased value.
  void onProgress(TranscriptionProgress p, double current, DateTime now) {
    final c = p.easeCeiling;
    final eased = valueAt(now);
    if (c == _ceiling && (eased == null || current <= eased)) return;
    _ceiling = c;
    _base = current;
    _since = now;
    tauSeconds = math.max(20.0, audioSeconds / math.max(1, p.totalChunks) * 0.6);
  }

  /// The eased fraction at [now]; null when nothing is pending.
  double? valueAt(DateTime now) {
    final c = _ceiling;
    if (c == null || c <= _base) return null;
    final t = now.difference(_since).inMilliseconds / 1000;
    return _base + (c - _base) * (1 - math.exp(-t / tauSeconds));
  }
}
