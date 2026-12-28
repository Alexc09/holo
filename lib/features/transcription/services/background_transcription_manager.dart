import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/api/gemini_client.dart';
import '../../../core/api/provider_registry.dart';
import '../../../core/api/speech_traits.dart' show SpeechOptions;
import '../../../core/api/transcription_client.dart';
import '../../../core/config/app_text.dart';
import '../../../core/config/provider_keys.dart' show ModelNotAvailableException;
import '../../../core/database/app_database.dart';
import '../../../core/router/app_router.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/job_notifications.dart';
import '../../../core/services/network_status.dart';
import '../../../core/services/notification_hint.dart';
import '../../../core/services/unfinished_audio.dart';
import '../../../core/utils/model_end.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/services/recording_rename.dart';
import '../../chat/services/chat_service.dart';
import '../../local_ai/providers/ai_place.dart' show cloudAiOff;
import '../../local_ai/services/local_ai.dart' show isLocalTagModel, phoneSpeechMissing, transcribesOnPhone;
import '../../settings/providers/settings_provider.dart';
import '../../settings/services/model_pick.dart' show phoneSpeechMenuId;
import '../../settings/widgets/data_use_disclosure.dart' show hasDataUseConsent;
import '../../voices/providers/voice_providers.dart';
import '../providers/transcription_provider.dart';
import 'phone_transcription_queue.dart';
import 'progress_ease.dart';
import 'speech_pipeline.dart';
import 'transcription_service.dart';
import 'transcription_failures.dart';
import 'transcription_follow_ups.dart';
import 'transcription_job_steps.dart';
import 'transcription_status_providers.dart' show hasNoSpeech;
import 'transcription_task.dart';
import 'voice_lead_in_client.dart' show tooManyVoicesMessage;

export 'progress_ease.dart' show ProgressEase, transcriptionNotificationText;
export 'transcription_failures.dart';
export 'transcription_follow_ups.dart' show SkippedAutoJobs;
export 'transcription_status_providers.dart';
export 'transcription_task.dart';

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

  /// Frees the cloud job's slot in the line ([BackgroundTranscriptionManager._pump]);
  /// a Stop does it at once, before the request on its way has answered.
  VoidCallback? releaseSlot;

  /// Its parts answered so far: kept while it waits offline, so starting
  /// again sends only the rest. A new start (Retry, Transcribe again) is a
  /// new job with none.
  final kept = KeptChunkAnswers();

  _QueuedJob(this.task, this.recording, {this.onDevice = false, this.model});
}

/// A running job's stop. A job [ended] by a Stop tap is over for the user at
/// once (QA 1.1.8 N3: "Stopping…" waited ~2 min for a part already sent). A
/// cloud run carries on in the background only until that part answers, to
/// log what was paid for; a phone run ends too, leaving its engine to wind
/// down (PhoneSpeechRuns). Either touches nothing else: not the recording's
/// row, its notification or a new job for it.
class _Run {
  _Run(this.job, this.stop, {required this.onDevice});

  final _QueuedJob job;
  final TranscriptionStop stop;
  final bool onDevice;
  bool ended = false;

  /// The run's service once it sends ([TranscriptionService.partsInFlight])
  /// and its provider's name, for the Stop's toast.
  TranscriptionService? service;
  String? provider;

  /// Parts inside a request that are waiting out Gemini's rate limit: not
  /// on their way, so not charged.
  int rateLimitedParts = 0;

  /// The Stop toast's sentence on what [provider] still bills ([stopChargeNote]).
  String? stillCharged(String provider) => stopChargeNote(provider,
      inFlight: service?.partsInFlight ?? 0,
      rateLimited: rateLimitedParts,
      total: service?.partsTotal ?? 0,
      answered: service?.partsAnswered ?? 0);
}

/// What [provider] still bills after a Stop, from the run's parts: [total]
/// in all, [answered] before the Stop, [inFlight] sent and not answered, of
/// which [rateLimited] wait out Gemini's rate limit (not on their way, so
/// not billed). Every part of a recording sent in parts sent: the whole
/// recording; else the parts on their way, or the one part; null when
/// nothing is on its way.
String? stopChargeNote(String provider,
    {required int inFlight, int rateLimited = 0, required int total, required int answered}) {
  final onTheirWay = math.max(0, inFlight - rateLimited);
  if (onTheirWay == 0) return null;
  if (total >= 2 && answered + onTheirWay >= total) return AppText.allPartsStillCharged(provider);
  if (onTheirWay == 1) return AppText.partStillCharged(provider);
  return AppText.partsStillCharged(onTheirWay, provider);
}

class BackgroundTranscriptionManager extends StateNotifier<Map<String, TranscriptionTask>> {
  final Ref _ref;

  /// Recordings transcribed at the same time; the rest wait in FIFO order
  /// ("Next in line"). Two (app.json `jobsAtOnce`) keeps v1's "concurrent"
  /// behaviour while stopping a batch of imports from opening 15 uploads each.
  static int get maxConcurrentJobs => appTuning.transcriptionJobsAtOnce;

  late final _followUps = AutoFollowUps(_ref);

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
      if (after == null) return;
      unawaited(after().whenComplete(() {
        if (!_hasNewerJob(job.task)) BackgroundWorkKeeper.end('transcribe:${job.recording.id}');
      }));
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
      var held = true;
      void release() {
        if (!held) return;
        held = false;
        _running--;
        // Renamed while the job held the file? It catches up now (silent;
        // skipped if the job went back in the queue).
        if (mounted) unawaited(syncAudioFileName(_ref.read(databaseProvider), job.recording.id));
        _pump();
      }

      job.releaseSlot = release;
      unawaited(_runTranscription(job).whenComplete(release));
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
    // A Stop asked for an earlier job that never got this far.
    _stopsAsked.remove(recordingId);

    // In state before the first await, so a double tap can't start two jobs.
    final task = TranscriptionTask(recordingId: recordingId);
    state = {...state, recordingId: task};
    // An earlier job's Stop no longer counts (a Stop for this one comes after).
    await rememberStopAsked(recordingId, asked: false);

    // Remembered so Retry uses the same model; a plain start forgets it.
    await setRetryModel(recordingId, model);
    // The phone speech pick without all its models on the phone (an
    // auto-transcribe, an import): nothing starts and nothing is sent; the
    // recording shows it waits for them, with Download. Never a quiet run
    // on a cloud model instead.
    if (model == null && await phoneSpeechMissing()) {
      state = Map.of(state)..remove(recordingId);
      await keepOldTranscript(_ref, recordingId);
      return;
    }
    final onDevice = model == null && await transcribesOnPhone();

    // No data-use consent, no upload: tapped actions ask first
    // (ensureDataUseConsent); auto-transcribe and the widget hand-over just
    // don't start, so the row stays "Not transcribed".
    if (!onDevice && !await hasDataUseConsent()) {
      state = Map.of(state)..remove(recordingId);
      await keepOldTranscript(_ref, recordingId);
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
    // The same for an import cut off mid-copy: only its start would be sent.
    final unusable = isAudioCutOff(recording.audioFilePath, expectedBytes: recording.fileSize)
        ? AppText.importCutOff
        : audioNeverFinished(recording.audioFilePath)
            ? unfinishedAudioMessage
            : null;
    if (unusable != null) {
      state = Map.of(state)..remove(recordingId);
      try {
        if (await keepOldTranscript(_ref, recordingId, reason: unusable)) return;
        await db.markJobFailed(recordingId, unusable);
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
      // The notification's Stop transcribing.
      onStop: () => unawaited(stopTranscription(recordingId)),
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
    // Stop tapped while it was being set up: out of the line again.
    if (_stopsAsked.remove(recordingId)) await stopTranscription(recordingId);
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

  /// The user was told [recordingId]'s Retry model has ended: the next Retry
  /// uses their own speech pick.
  Future<void> forgetRetryModel(String recordingId) => setRetryModel(recordingId, null);

  Future<void> _runTranscription(_QueuedJob job) async {
    final task = job.task;
    final recording = job.recording;
    final db = _ref.read(databaseProvider);
    // Begun when the job was queued; ended only when it finishes or fails.
    final jobId = 'transcribe:${recording.id}';
    final runNumber = ++_runCount;
    BackgroundWorkKeeper.update(jobId, 'Starting ${JobNotifications.quote(recording.title)}…', queued: false);
    task.stopwatch
      ..reset()
      ..start();
    var requeued = false;
    var providerLabel = 'OpenAI';
    JobProgress? progress;
    // Voice profiles: the lead-in / reference clips live here for the run.
    SpeechPipeline? pipeline;
    // For a stop's usage log: the speech model and what was answered.
    String? speechModel;
    String? linkModel;
    TranscriptionService? service;

    late final _Run run;

    // Usage logged for this run (the finished transcript's rows), so an
    // end without a transcript logs nothing more.
    var logged = false;

    /// A cloud run that ends without a transcript (stopped, failed, offline):
    /// the requests answered so far were paid for, so they are logged, once.
    /// Nothing when none came back.
    Future<void> logAnswered() async {
      final model = speechModel;
      if (job.onDevice || model == null || logged) return;
      logged = true;
      await logStoppedTranscriptionUsage(db,
          model: model,
          recordingId: recording.id,
          speech: pipeline,
          answeredSeconds: service?.answeredSeconds ?? 0,
          linkModel: linkModel,
          linkTokens: service?.answeredLinkTokens ?? (input: 0, output: 0));
    }

    /// [action]: the kept-transcript toast's button (Change model).
    Future<void> fail(String message, {String? raw, ToastAction? action}) async {
      // Ended by a Stop: the recording may be on a new job already.
      if (run.ended) return;
      // Transcribe again: the old transcript comes back with a toast, so
      // there is no failure row or notification.
      if (await keepOldTranscript(_ref, recording.id, reason: message, action: action)) {
        task.complete(error: 'Cancelled');
        state = Map.of(state)..remove(recording.id);
        return;
      }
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

    /// Stopped on purpose: back to "Not transcribed" (no failure row or
    /// notification; the recording may be gone). A Stop tap says so.
    Future<void> endOnPurpose() async {
      final byUser = _stoppedByUser.remove(recording.id);
      progress?.stop();
      // Parts already answered were paid for: log them (a phone job is free).
      await logAnswered();
      task.complete(error: 'Cancelled');
      state = Map.of(state)..remove(recording.id);
      try {
        await db.markJobIdle(recording.id);
        if (byUser) {
          await _sayStopped(recording.id);
        } else {
          await keepOldTranscript(_ref, recording.id);
        }
      } catch (e) {
        // Stopped either way (the recording may be gone); only the saved status lags.
        if (kDebugMode) debugPrint('[Transcription] could not mark the job idle: $e');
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
    _stops[recording.id] = run = _Run(job, stop, onDevice: onDevice);
    // Stop tapped while a phone job waited for the phone's job lane.
    if (_stopsAsked.remove(recording.id)) {
      _stoppedByUser.add(recording.id);
      stop.stop();
    }

    try {
      // Consent withdrawn while it waited (onboarding replay › Decline):
      // back to "Not transcribed", nothing sent. So is a cloud job while AI
      // runs on this phone only (a restored backup's picks, a remembered
      // cloud Retry).
      if (!onDevice && (!await hasDataUseConsent() || await cloudAiOff())) {
        if (run.ended) return;
        task.complete(error: 'Cancelled');
        state = Map.of(state)..remove(recording.id);
        await db.markJobIdle(recording.id);
        await keepOldTranscript(_ref, recording.id);
        return;
      }

      // Await the provider so we always get the user's saved value rather than
      // silently falling back to the default if settings haven't loaded yet.
      final settings = await _ref.read(settingsProvider.future);
      final maxConcurrent = settings.maxConcurrentChunks;

      final model = speechModel = await jobSpeechModel(settings, onDevice: onDevice, model: job.model);
      final keys = await loadProviderKeys();
      // Every listed speech model has a speech provider; anything else is an
      // error, never quietly sent to OpenAI.
      final apiProvider = ProviderRegistry.speechProviderOf(model) ?? (throw ModelNotAvailableException(model));
      providerLabel = run.provider = apiProvider.label;
      // Switched off by its provider: nothing is sent, and the user picks
      // another model (holo never does).
      if (speechModelEnded(model)) {
        if (!run.ended) await forgetRetryModel(recording.id);
        await fail(speechModelEndedMessage(providerLabel),
            action: ToastAction(
                AppText.changeSpeechModel, () => appRouter.push(HoloRoutes.settingsPage(SettingsPage.models))));
        return;
      }
      if (apiProvider.needsKey && !keys.has(apiProvider)) {
        await fail('No $providerLabel key yet. Add one in Settings › API keys.');
        return;
      }
      final audioSec = math.max(1, recording.durationMs ~/ 1000);
      TranscriptionProgress? lastProgress;
      void showProgress() {
        final p = lastProgress;
        if (p == null || run.ended) return;
        // Throttled to once a second by the keeper.
        BackgroundWorkKeeper.update(
            jobId, transcriptionNotificationText(recording.title, p, percent: task.percent));
      }

      final traits = ProviderRegistry.speechTraits(apiProvider);
      final jobProgress = progress = JobProgress(task,
          audioSeconds: audioSec,
          tauPerAudioSecond: traits.easeSecondsPerAudioSecond,
          minTauSeconds: traits.minEaseSeconds, onEased: () {
        if (run.ended) return;
        _notify();
        showProgress();
      });

      // Parts waiting out Gemini's rate limit: while any does, the progress
      // says "Waiting for Gemini (rate limit)…" instead of looking stuck.
      var rateLimitedParts = 0;
      void onRateLimitWait(bool waiting) {
        rateLimitedParts = run.rateLimitedParts = math.max(0, rateLimitedParts + (waiting ? 1 : -1));
        final p = lastProgress?.withRateLimited(rateLimitedParts > 0);
        if (p == null || task.isComplete || run.ended) return;
        task.progress = p;
        lastProgress = p;
        _notify();
        showProgress();
      }

      // The people picked for this recording ("Any known speakers?"), with clips.
      // Nobody → today's path, unchanged.
      final people = await pickedPeople(_ref, recording.id, apiProvider);
      final tagModel = linkModel = settings.defaultTagModel;
      final phoneSetup = onDevice
          ? (await _ref.read(phoneSpeechSetupProvider)()).forRecording(
              // An import may not know its length yet (0).
              recording.durationMs > 0 ? Duration(milliseconds: recording.durationMs) : null,
              onWaitForStopped: (isWaiting) {
                if (run.ended) return;
                task.progress = lastProgress = TranscriptionProgress(
                    phase: TranscriptionPhase.processing, progress: 0, onDevice: true, isWaitingForStopped: isWaiting);
                _notify();
                showProgress();
              })
          : null;
      final SpeechPipeline speech;
      try {
        speech = pipeline = await buildSpeechPipeline(
          people: people,
          provider: apiProvider,
          speech: (turnBreaks) => ProviderRegistry.speech(
            model,
            keys,
            SpeechOptions(
              parts: GeminiClient.partsFor(audioSec, model: model),
              onRateLimitWait: onRateLimitWait,
              stop: stop,
              turnBreaks: turnBreaks,
              phone: phoneSetup,
            ),
          ),
          // Its own folder per run: a stopped run still waiting for its
          // answer deletes it, never a newer run's clips.
          workDir: () async => p.join((await getTemporaryDirectory()).path, 'voice_run_${recording.id}_$runNumber'),
          clipPath: (clip) => _ref.read(voiceRepositoryProvider).clipPath(clip),
          // A phone job is one piece (no speakers to join), and the phone's
          // tag model reads too little to join a cloud job's pieces.
          linkModel: onDevice || isLocalTagModel(tagModel) ? null : tagModel,
          keys: keys,
          stop: stop,
        );
      } on TooManyVoicesException {
        await fail(tooManyVoicesMessage(providerLabel));
        return;
      }

      // Transcribe again's summary choice, read before the save drops it.
      final summaryPlan = await db.heldSummaryPlan(recording.id);
      // Fresh from the row: the file may have been renamed since it was queued.
      final audioPath = (await db.getRecording(recording.id))?.audioFilePath ?? recording.audioFilePath;
      // Parts answered before it went offline count only for the same model,
      // people and audio.
      if (!onDevice) {
        job.kept.useFor(
            await keptAnswersKey(model: model, people: people, audioPath: audioPath, durationMs: recording.durationMs));
      }
      final result = await (service = run.service = TranscriptionService()).transcribe(
        audioPath,
        speech.client,
        database: db,
        recordingId: recording.id,
        durationMs: recording.durationMs,
        maxConcurrent: maxConcurrent,
        onProgress: (update) {
          if (run.ended) return;
          final p = update.withRateLimited(rateLimitedParts > 0);
          task.progress = p;
          lastProgress = p;
          jobProgress.onProgress(p);
          _notify();
          showProgress();
        },
        onPartialSegments: (segments, chunksInOrder, totalChunks, provisional) {
          if (run.ended) return;
          task.addPartial(segments, chunksInOrder, totalChunks, provisionalSpeakers: provisional);
          _notify();
        },
        speakerLinker: speech.linker,
        stop: stop,
        voiceNames: speech.voiceNames,
        keep: onDevice ? null : job.kept,
      );
      jobProgress.stop();

      // The transcript is saved at this point; a failed cost log must not
      // turn the row into "Couldn't transcribe".
      logged = true;
      await logTranscriptionUsage(db,
          // A phone row names the speech model that ran ("this-phone#xasr").
          model: phoneSetup == null ? model : phoneSpeechMenuId(phoneSetup.settings.asrModel),
          recording: recording,
          speech: speech,
          result: result,
          linkModel: tagModel,
          reusedSeconds: service.reusedSeconds);
      await db.markJobDone(recording.id);
      await setRetryModel(recording.id, null);

      _ref.invalidate(transcriptProvider(recording.id));
      task.noSpeech = hasNoSpeech(result.segments);
      final missed = await notePhoneTranscript(_ref,
          recordingId: recording.id,
          result: result,
          client: speech.inner,
          durationMs: recording.durationMs,
          voicesMissed: (speech.names?.voicesMissed ?? false) || service.reusedVoicesMissed);
      final skipped = task.noSpeech ? null : await _followUps.skippedForMissingKey(summaryPlan: summaryPlan);
      task.complete();
      _notify();
      // Tags and the summary may follow under this job: nothing to stop now.
      BackgroundWorkKeeper.clearStop(jobId);
      unawaited(task.noSpeech
          ? JobNotifications.transcriptNoSpeech(recording.id, recording.title)
          : JobNotifications.transcriptReady(recording.id, recording.title, note: skipped?.line));
      if (skipped != null) _followUps.toastSkipped(skipped);

      // A silent recording has nothing to tag or summarize: skip both
      // quietly instead of paying for junk results.
      if (!task.noSpeech) {
        job.afterLane = await _followUps.afterTranscript(recording,
            jobId: jobId, onDevice: onDevice, missed: missed, summaryPlan: summaryPlan);
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] ${recording.id} failed: $e');
      if (run.ended) {
        // Over for the user since the Stop: only the parts answered meanwhile
        // were paid for, so they are logged. Nothing was saved (beginSave).
        await logAnswered();
      } else if (!task.isComplete && (stop.isStopped || isStoppedFailure(e))) {
        await endOnPurpose();
      } else if (!task.isComplete) {
        progress?.stop();
        // Failed or offline: the parts answered were paid for all the same.
        // Offline, they are kept ([_QueuedJob.kept]) and not sent again.
        await logAnswered();
        final offline = !onDevice && isNetworkFailure(e) && !await _checkOnline();
        // Deleted, or data use withdrawn, during the last try or the check:
        // never back in the line, nor a failure.
        final isStopped = await stop.shouldStop();
        if (run.ended) {
          // Stopped during the checks: the Stop did the end already.
        } else if (isStopped) {
          await endOnPurpose();
        } else if (offline) {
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
          // Waiting again, no longer running: from here a Stop takes it out
          // of the line ([cancelQueued]).
          if (identical(_stops[recording.id], run)) _stops.remove(recording.id);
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
      if (identical(_stops[recording.id], run)) _stops.remove(recording.id);
      // Ended by a Stop: the end was done then, and a new job for the
      // recording may own these now.
      // The same once Transcribe again put a new job in line during this
      // run's tags.
      if (!run.ended && !_hasNewerJob(task)) {
        _stoppedByUser.remove(recording.id);
        if (!requeued) await rememberStopAsked(recording.id, asked: false);
        // A phone job with cloud follow-ups ends its background work after
        // them ([_QueuedJob.afterLane]).
        if (!requeued && job.afterLane == null) BackgroundWorkKeeper.end(jobId);
      }
    }
  }

  /// Whether [task]'s recording is on a newer job (Transcribe again while the
  /// old run still tags): the background work with this recording's id is
  /// that job's now.
  bool _hasNewerJob(TranscriptionTask task) {
    final now = mounted ? state[task.recordingId] : null;
    return now != null && !identical(now, task);
  }

  /// Numbers each run, for its own voice-clip folder.
  int _runCount = 0;

  /// The running jobs' stops, by recording id. [onDevice] ones carry on
  /// when data use is withdrawn ([cancelAllQueued]); a Stop tap stops both.
  final _stops = <String, _Run>{};

  /// Stop taps that came before the job had a place to stop it: still being
  /// set up ([startTranscription]'s awaits), or a phone job waiting for the
  /// phone's job lane. It stops as soon as it gets there.
  final _stopsAsked = <String>{};

  /// Jobs a Stop tap reached before they ran ([_stopsAsked]), for
  /// [_sayStopped].
  final _stoppedByUser = <String>{};

  /// Stop transcribing (the recording page, the background-work
  /// notification). A waiting job leaves the line at once; a running one,
  /// cloud or phone, sends nothing more, and nothing half-made is saved
  /// ([TranscriptionStop]). A running job ends for the user at once
  /// ([_endStopped]): a cloud part already on its way answers in the background,
  /// its answer thrown away and its cost logged ([logStoppedTranscriptionUsage]),
  /// like the parts answered before, and the toast says it is still charged
  /// ([_Run.stillCharged]). Transcribe again's old transcript, summary
  /// and tags come back ([keepOldTranscript]); a first transcription leaves
  /// the recording "Not transcribed". False when nothing was transcribing,
  /// or when its transcript is already being saved (too late to stop).
  Future<bool> stopTranscription(String recordingId) async {
    final task = state[recordingId];
    if (task == null || task.isComplete) return false;
    // The recording's earlier run may still be tagging on the phone, its
    // transcript long saved, while this job (Transcribe again) waits behind it:
    // the Stop is for this job.
    final last = _stops[recordingId];
    final running = last != null && identical(last.job.task, task) ? last : null;
    if (running != null && running.stop.saving) return false;
    task.stopRequested = true;
    _notify();
    if (running != null) {
      running.stop.stop();
      await _endStopped(recordingId, running);
      return true;
    }
    if (await cancelQueued(recordingId)) {
      await _sayStopped(recordingId);
      return true;
    }
    _stopsAsked.add(recordingId);
    await rememberStopAsked(recordingId, asked: true);
    return true;
  }

  /// A job stopped while running: over for the user now (out of the
  /// list, its notification and slot freed, the row "Not transcribed" or
  /// the old transcript back, with the toast). A cloud run only logs what
  /// the provider still answers ([_Run.ended]).
  Future<void> _endStopped(String recordingId, _Run run) async {
    run.ended = true;
    // Parts on their way still answer, and are billed: the toast says so.
    final provider = run.provider;
    final charged = provider == null ? null : run.stillCharged(provider);
    if (identical(_stops[recordingId], run)) _stops.remove(recordingId);
    run.job.task.complete(error: 'Cancelled');
    state = Map.of(state)..remove(recordingId);
    BackgroundWorkKeeper.end('transcribe:$recordingId');
    run.job.releaseSlot?.call();
    try {
      await _ref.read(databaseProvider).markJobIdle(recordingId);
      await _sayStopped(recordingId, charged: charged);
    } catch (e) {
      // Stopped either way (the recording may be gone); only the saved status lags.
      if (kDebugMode) debugPrint('[Transcription] could not mark the stopped job idle: $e');
    }
  }

  /// After a Stop tap: the old transcript back with "Your old transcript is
  /// kept.", or "The recording is kept.", then [charged] when cloud parts
  /// were on their way ([_Run.stillCharged]).
  Future<void> _sayStopped(String recordingId, {String? charged}) async {
    if (await keepOldTranscript(_ref, recordingId, stopped: true, note: charged)) return;
    try {
      _ref.read(glassToastsProvider).show(AppText.transcriptionStopped,
          kind: ToastKind.info, sub: [AppText.recordingKept, ?charged].join(' '));
    } catch (e) {
      // Stopped either way; only the note is missing.
      if (kDebugMode) debugPrint('[Transcription] stopped toast: $e');
    }
  }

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

  @visibleForTesting
  Future<void> autoTagForTest(String recordingId, ChatService chat) => _followUps.maybeAutoTag(recordingId, chat: chat);

  /// Puts a job that is still waiting (queued or offline) back to "Not
  /// transcribed". Running jobs stop with [stopTranscription]. True when a job was taken
  /// out (swipe-delete's Undo puts it back). A Transcribe again's old
  /// transcript stays held: the Undo's new run replaces it, the delete takes
  /// it, or the next start brings it back.
  Future<bool> cancelQueued(String recordingId) async {
    final index = _queue.indexWhere((j) => j.recording.id == recordingId);
    final job = index >= 0 ? _queue.removeAt(index) : _phoneQueue.removeWhere((j) => j.recording.id == recordingId);
    if (job == null) return false;
    job.task.complete(error: 'Cancelled');
    state = Map.of(state)..remove(recordingId);
    final jobId = 'transcribe:$recordingId';
    if (_stops.containsKey(recordingId)) {
      // Its earlier run still tags: the background work goes back to that
      // run, which ends it.
      BackgroundWorkKeeper.clearStop(jobId);
      BackgroundWorkKeeper.update(jobId, 'Tagging ${JobNotifications.quote(job.recording.title)}…', queued: false);
    } else {
      BackgroundWorkKeeper.end(jobId);
    }
    _pump();
    await _ref.read(databaseProvider).markJobIdle(recordingId);
    await rememberStopAsked(recordingId, asked: false);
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
      if (!s.onDevice) s.stop.stop();
    }
    for (final id in [for (final j in _queue) j.recording.id]) {
      await cancelQueued(id);
      await keepOldTranscript(_ref, id);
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
