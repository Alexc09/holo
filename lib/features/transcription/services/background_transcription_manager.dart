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
import '../../../core/config/provider_keys.dart' show ModelNotAvailableException;
import '../../../core/database/app_database.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/job_notifications.dart';
import '../../../core/services/network_status.dart';
import '../../../core/services/notification_hint.dart';
import '../../../core/services/unfinished_audio.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/services/recording_rename.dart';
import '../../chat/services/chat_service.dart';
import '../../local_ai/providers/ai_place.dart' show cloudAiOff;
import '../../local_ai/services/local_ai.dart' show isLocalTagModel, transcribesOnPhone;
import '../../settings/providers/settings_provider.dart';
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

  _QueuedJob(this.task, this.recording, {this.onDevice = false, this.model});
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
    if (audioNeverFinished(recording.audioFilePath)) {
      state = Map.of(state)..remove(recordingId);
      try {
        if (await keepOldTranscript(_ref, recordingId, reason: unfinishedAudioMessage)) return;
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
      // Transcribe again: the old transcript comes back with a toast, so
      // there is no failure row or notification.
      if (await keepOldTranscript(_ref, recording.id, reason: message)) {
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
        await keepOldTranscript(_ref, recording.id);
        return;
      }

      // Await the provider so we always get the user's saved value rather than
      // silently falling back to the default if settings haven't loaded yet.
      final settings = await _ref.read(settingsProvider.future);
      final maxConcurrent = settings.maxConcurrentChunks;

      final model = await jobSpeechModel(settings, onDevice: onDevice, model: job.model);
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
      final people = await pickedPeople(_ref, recording.id, apiProvider);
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

      // Transcribe again's summary choice, read before the save drops it.
      final summaryPlan = await db.heldSummaryPlan(recording.id);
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
      await logTranscriptionUsage(db, model: model, recording: recording, speech: speech, result: result, linkModel: linkModel);
      await db.markJobDone(recording.id);
      await setRetryModel(recording.id, null);

      _ref.invalidate(transcriptProvider(recording.id));
      task.noSpeech = hasNoSpeech(result.segments);
      final missed = await notePhoneTranscript(_ref,
          recordingId: recording.id, result: result, client: speech.inner, durationMs: recording.durationMs);
      final skipped = task.noSpeech ? null : await _followUps.skippedForMissingKey(summaryPlan: summaryPlan);
      task.complete();
      _notify();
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
      if (!task.isComplete && (stop.isStopped || isStoppedFailure(e))) {
        // Stopped on purpose: back to "Not transcribed" quietly (no failure
        // row, toast or notification; the recording may be gone).
        progress?.stop();
        task.complete(error: 'Cancelled');
        state = Map.of(state)..remove(recording.id);
        try {
          await db.markJobIdle(recording.id);
          await keepOldTranscript(_ref, recording.id);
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

  @visibleForTesting
  Future<void> autoTagForTest(String recordingId, ChatService chat) => _followUps.maybeAutoTag(recordingId, chat: chat);

  /// Puts a job that is still waiting (queued or offline) back to "Not
  /// transcribed". Running jobs can't be stopped. True when a job was taken
  /// out (swipe-delete's Undo puts it back). A Transcribe again's old
  /// transcript stays held: the Undo's new run replaces it, the delete takes
  /// it, or the next start brings it back.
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
