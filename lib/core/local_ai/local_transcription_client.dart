// Speech to text on the phone (1.1.8, from holo v2): the "This phone"
// provider's TranscriptionClient. Decodes the recording to 16 kHz mono PCM
// through AudioTools (holo's FFmpeg), runs the speech engine on a background
// isolate (voice detection → speech to text → speakers) and turns its output
// into transcript turns with speaker letters. Nothing leaves the phone.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../api/transcription_client.dart';
import '../audio/audio_tools.dart';
import '../config/api_provider.dart';
import '../config/app_text.dart';
import '../config/app_tuning.dart';
import '../config/phone_ai_tuning.dart';
import '../config/phone_model_facts.dart';
import '../config/provider_facts.dart';
import 'local_ai_settings.dart';
import 'local_model_store.dart';
import 'local_pipeline.dart';
import 'local_speech_engine.dart';
import 'phone_speech_runs.dart';
import 'voice_match.dart';

/// A phone transcription failed, worded for the recording page ([message]);
/// [detail] is for logs.
class LocalTranscriptionException implements Exception {
  const LocalTranscriptionException(this.message, {this.detail});
  final String message;
  final String? detail;

  @override
  String toString() => 'LocalTranscriptionException: $message${detail == null ? '' : ' ($detail)'}';
}

/// What a phone transcription job runs with, prepared by the caller before
/// `ProviderRegistry.speech` (which is synchronous): `SpeechOptions.phone`.
@immutable
class PhoneSpeechSetup {
  const PhoneSpeechSetup({
    required this.store,
    required this.settings,
    required this.workDir,
    required this.threads,
    required this.turnLimits,
    this.engine = const SherpaSpeechEngine(),
    this.audioLength,
    this.onWaitForStopped,
  });

  final LocalModelStore store;
  final LocalAiSettings settings;

  /// Where the decoded audio and the stop flag live during a run
  /// ([localWorkDir]).
  final Directory workDir;

  /// Resolved thread count ([LocalAiSettings.resolveThreads]).
  final int threads;

  /// TranscriptTurns' limits (features), so phone turns join like the
  /// cloud's.
  final TurnLimits turnLimits;
  final LocalSpeechEngine engine;

  /// The recording's length; null when not known.
  final Duration? audioLength;

  /// True when the job starts waiting for a stopped one ([PhoneSpeechRuns]),
  /// false when its turn has come.
  final void Function(bool isWaiting)? onWaitForStopped;

  /// This setup for one recording's job.
  PhoneSpeechSetup forRecording(Duration? audioLength, {void Function(bool isWaiting)? onWaitForStopped}) =>
      PhoneSpeechSetup(
        store: store,
        settings: settings,
        workDir: workDir,
        threads: threads,
        turnLimits: turnLimits,
        engine: engine,
        audioLength: audioLength,
        onWaitForStopped: onWaitForStopped,
      );
}

/// The people picked in "Any known speakers?" for one phone job, matched by
/// voice on the phone ([matchVoices]): no upload, no cost.
@immutable
class PhoneVoiceRequest {
  const PhoneVoiceRequest({required this.people, required this.labelFor});

  /// Each person's voice clips (audio files, any format FFmpeg reads).
  final List<({String profileId, List<String> clipPaths})> people;

  /// A speaker's label for its verdict: the pipeline's `vp:` / `vpx:` labels
  /// (features' `phoneVoiceLabel`; core can't import VoiceLabels), null to
  /// keep the speaker's letter.
  final String? Function(PhoneVoiceVerdict verdict) labelFor;
}

/// `<temp>/local_asr`: where a phone job keeps its decoded audio while it
/// runs (holo v2's folder).
Future<Directory> localWorkDir() async => Directory('${(await getTemporaryDirectory()).path}/local_asr');

class LocalTranscriptionClient implements TranscriptionClient {
  LocalTranscriptionClient({
    required this.store,
    required this.settings,
    required this.workDir,
    required this.threads,
    required this.turnLimits,
    this.engine = const SherpaSpeechEngine(),
    this.stop,
    this.stopPoll = const Duration(seconds: 1),
    this.voices,
    this.audioLength,
    this.onWaitForStopped,
  });

  /// The client [setup] describes, stopped by [stop].
  factory LocalTranscriptionClient.fromSetup(PhoneSpeechSetup setup, {TranscriptionStop? stop}) =>
      LocalTranscriptionClient(
        store: setup.store,
        settings: setup.settings,
        workDir: setup.workDir,
        threads: setup.threads,
        turnLimits: setup.turnLimits,
        engine: setup.engine,
        stop: stop,
        audioLength: setup.audioLength,
        onWaitForStopped: setup.onWaitForStopped,
      );

  final LocalModelStore store;
  final LocalAiSettings settings;

  /// Where the decoded audio and the stop flag live during a run.
  final Directory workDir;
  final int threads;
  final TurnLimits turnLimits;
  final LocalSpeechEngine engine;

  /// The job's stop for [transcribe]; [transcribeOnDevice] takes its own.
  final TranscriptionStop? stop;

  /// How often a running job asks [TranscriptionStop.shouldStop] (the
  /// recording deleted); a [TranscriptionStop.stop] needs no poll.
  final Duration stopPoll;

  /// The people to name by voice; null (or nobody) = no clips decoded or
  /// embedded and nothing matched.
  final PhoneVoiceRequest? voices;

  /// [PhoneSpeechSetup.audioLength] and [PhoneSpeechSetup.onWaitForStopped].
  final Duration? audioLength;
  final void Function(bool isWaiting)? onWaitForStopped;

  /// This client, naming [request]'s people (`buildSpeechPipeline`).
  LocalTranscriptionClient withVoices(PhoneVoiceRequest request) => LocalTranscriptionClient(
        store: store,
        settings: settings,
        workDir: workDir,
        threads: threads,
        turnLimits: turnLimits,
        engine: engine,
        stop: stop,
        stopPoll: stopPoll,
        voices: request,
        audioLength: audioLength,
        onWaitForStopped: onWaitForStopped,
      );

  static const failedMessage =
      'Transcribing on this phone failed. Try again, or pick a cloud model in Settings › Models & defaults.';
  static const unreadableMessage = 'Couldn’t read this audio file.';

  /// The speech-to-text pack [settings] picks.
  PhoneModelPack get asrPack => phoneAsrPack(settings.asrModel);

  /// The packs this job needs that aren't on the phone ([phoneSpeechPackIds]:
  /// voice detection, the picked speech model and both speaker packs).
  List<PhoneModelPack> get missingPacks => [
        for (final id in phoneSpeechPackIds(settings.asrModel) ?? [vadPackId, asrPack.id])
          if (!store.isReady(phonePack(id))) phonePack(id),
      ];

  /// Ready to run: every pack of [phoneSpeechPackIds] downloaded (user,
  /// 2026-11-22: never a silent one-speaker transcript for want of the
  /// speaker packs).
  bool get isReady => missingPacks.isEmpty;

  /// Speaker detection runs: on in [settings] (Detect speakers) and both its
  /// models downloaded. Off, the job finds no speakers (one speaker), as the
  /// switch says; the packs are still needed ([isReady]).
  bool get speakersReady =>
      settings.speakersOn &&
      store.isReady(phonePack(segmentationPackId)) &&
      store.isReady(phonePack(speakerEmbeddingPackId));

  /// Share of the bar per stage (`phoneAi.progressStages`, from the S23
  /// Ultra bench).
  static Map<LocalStage, double> stageWeights({required bool speakers}) {
    final PhoneProgressStages s =
        speakers ? appTuning.phoneAi.progressWithSpeakers : appTuning.phoneAi.progressWithoutSpeakers;
    return {
      LocalStage.decode: s.decode,
      LocalStage.vad: s.voiceDetection,
      LocalStage.asr: s.speech,
      LocalStage.speakers: s.speakers,
    };
  }

  /// The whole recording in one go. [onProgress] gets 0..1 over the job.
  /// Throws [LocalTranscriptionException] or
  /// [TranscriptionStoppedException]: at once when [stop] says so, whatever
  /// step the job is in. The run left behind ([PhoneSpeechRuns]) ends at the
  /// engine's next check, or once its speaker detection returns; nothing it
  /// still reports gets through.
  Future<TranscriptionResult> transcribeOnDevice(
    String audioPath, {
    void Function(double fraction)? onProgress,
    TranscriptionStop? stop,
  }) async {
    final missing = missingPacks;
    if (missing.isNotEmpty) {
      throw LocalTranscriptionException(AppText.phoneModelsMissing(missing.map((p) => p.name).toList()),
          detail: 'not downloaded: ${missing.map((p) => p.id).join(', ')}');
    }
    await stop?.throwIfStopped();
    final runs = PhoneSpeechRuns.instance;
    final prefix = 'local_${DateTime.now().microsecondsSinceEpoch}';
    final stopFlag = File('${workDir.path}/$prefix.stop');
    Future<TranscriptionResult>? run;
    var over = false;
    final poll = stop == null ? null : Timer.periodic(stopPoll, (_) => unawaited(stop.shouldStop()));
    try {
      if (runs.mustWait(audioLength)) {
        onWaitForStopped?.call(true);
        final room = runs.waitForRoom(audioLength);
        await (stop == null ? room : stop.race(room));
        onWaitForStopped?.call(false);
      }
      await workDir.create(recursive: true);
      // A run the app was killed in never reached its clean-up: its decoded
      // audio (32 KB per second of recording) is still here.
      await sweepStaleFiles(workDir);
      runs.holdFiles(prefix);
      run = _run(audioPath, prefix, stopFlag, stop: stop, onProgress: (fraction) {
        if (!over) onProgress?.call(fraction);
      });
      return await (stop == null ? run : stop.race(run));
    } on TranscriptionStoppedException {
      // Still running: it has no more to do than notice the flag.
      if (run != null && runs.holdsFile(prefix)) {
        _raiseStopFlag(stopFlag, whileHeld: prefix);
        runs.windDown(run, length: audioLength);
      }
      rethrow;
    } finally {
      over = true;
      poll?.cancel();
    }
  }

  /// One run, from decoding to turns. Its files (`<prefix>…`) are its own,
  /// and go when it really ends, also long after a Stop.
  Future<TranscriptionResult> _run(
    String audioPath,
    String prefix,
    File stopFlag, {
    required void Function(double fraction) onProgress,
    TranscriptionStop? stop,
  }) async {
    final speakers = speakersReady;
    final weights = stageWeights(speakers: speakers);
    double report(LocalStage s, double f) {
      var base = 0.0;
      for (final st in LocalStage.values) {
        if (st == s) break;
        base += weights[st]!;
      }
      return base + weights[s]! * f.clamp(0.0, 1.0);
    }

    final pcm = File('${workDir.path}/$prefix.pcm');
    // The picked people's clips, decoded like the recording; only when the
    // speakers are found (nobody to name otherwise).
    final clipFiles = <File>[];
    try {
      onProgress(0);
      if (!await AudioTools.instance.decodePcmFile(audioPath, pcm.path, sampleRate: localSampleRate)) {
        throw const LocalTranscriptionException(unreadableMessage, detail: 'FFmpeg could not decode it');
      }
      await stop?.throwIfStopped();
      final voiceClips =
          speakers ? await _decodeVoiceClips(prefix, clipFiles, stop) : const <String, List<String>>{};
      onProgress(report(LocalStage.decode, 1));
      await stop?.throwIfStopped();

      final LocalSpeechOutput out;
      try {
        out = await engine.run(
            _job(pcm, stopFlag, speakers: speakers, voiceClips: voiceClips), (s, f) => onProgress(report(s, f)));
      } catch (e) {
        throw LocalTranscriptionException(failedMessage, detail: '$e');
      }
      if (out.stopped || (stop?.isStopped ?? false)) throw const TranscriptionStoppedException();
      if (out.speakerError != null) {
        debugPrint('[LocalTranscription] speaker detection failed, one speaker: ${out.speakerError}');
      }
      if (out.clipError != null) debugPrint('[LocalTranscription] voice clips not embedded: ${out.clipError}');
      final found = mergedSpeakers(out.diar ?? const [], centroids: out.centroids);
      final result = transcriptOf(out.asr, found.turns, limits: turnLimits, labels: _voiceLabels(found, out));
      onProgress(1);
      // Speaker detection was expected but failed: the transcript says so
      // instead of passing as a one-speaker recording (keep the promise).
      if (speakers && out.speakerError != null) {
        return TranscriptionResult(fullText: result.fullText, segments: result.segments, speakersMissed: true);
      }
      return result;
    } finally {
      for (final f in [pcm, stopFlag, ...clipFiles]) {
        _deleteQuietly(f);
      }
      PhoneSpeechRuns.instance.releaseFiles(prefix);
    }
  }

  /// Decodes [voices]' clips to PCM next to the recording's
  /// (`<prefix>_voice_<n>.pcm`, so [sweepStaleFiles] finds them after a kill), listing
  /// each file in [files] for clean-up. A clip FFmpeg can't read is left out.
  Future<Map<String, List<String>>> _decodeVoiceClips(
      String prefix, List<File> files, TranscriptionStop? stop) async {
    final out = <String, List<String>>{};
    for (final person in voices?.people ?? const <({String profileId, List<String> clipPaths})>[]) {
      for (final clip in person.clipPaths) {
        if (stop?.isStopped ?? false) throw const TranscriptionStoppedException();
        final file = File('${workDir.path}/${prefix}_voice_${files.length}.pcm');
        files.add(file);
        if (await AudioTools.instance.decodePcmFile(clip, file.path, sampleRate: localSampleRate)) {
          (out[person.profileId] ??= []).add(file.path);
        } else {
          debugPrint('[LocalTranscription] a voice clip could not be decoded; matching goes on without it');
        }
      }
    }
    return out;
  }

  /// Speaker → `vp:` / `vpx:` label for the speakers [voices]' people were
  /// matched to ([matchVoices], app.json `phoneAi.voiceMatch`); empty when
  /// nobody was picked.
  Map<int, String> _voiceLabels(MergedSpeakers found, LocalSpeechOutput out) {
    final request = voices;
    if (request == null || request.people.isEmpty) return const {};
    final verdicts = matchVoices(
      speakers: found.voices,
      people: [
        for (final p in request.people)
          PhonePersonVoice(profileId: p.profileId, clipVectors: out.clipVectors[p.profileId] ?? const []),
      ],
      options: PhoneVoiceMatchOptions.fromTuning(appTuning.phoneAi.voiceMatch),
    );
    if (kDebugMode) {
      for (final MapEntry(key: speaker, value: v) in verdicts.entries) {
        debugPrint('[LocalTranscription] speaker ${speakerLetter(speaker)}: ${v.runtimeType} '
            '${{for (final s in v.scores.entries) s.key: s.value.mean.toStringAsFixed(3)}}');
      }
    }
    return {
      for (final MapEntry(key: speaker, value: verdict) in verdicts.entries)
        speaker: ?request.labelFor(verdict),
    };
  }

  LocalSpeechJob _job(File pcm, File stopFlag,
      {required bool speakers, required Map<String, List<String>> voiceClips}) {
    final tuning = appTuning.phoneAi;
    return LocalSpeechJob(
      pcmPath: pcm.path,
      vadModel: store.onlyFileOf(phonePack(vadPackId)),
      asrKind: switch (settings.asrModel) {
        LocalAsrModel.xasr => LocalAsrKind.zipformerTransducer,
        LocalAsrModel.senseVoice => LocalAsrKind.senseVoice,
      },
      asrDir: store.dirOf(asrPack).path,
      threads: threads,
      stopFlagPath: stopFlag.path,
      segmentationModel: speakers ? store.onlyFileOf(phonePack(segmentationPackId)) : null,
      embeddingModel: speakers ? store.onlyFileOf(phonePack(speakerEmbeddingPackId)) : null,
      vadThreshold: settings.vadThreshold,
      minSilence: settings.minSilence,
      minSpeech: settings.minSpeech,
      maxSpeech: tuning.voiceDetection.maxSpeechSeconds,
      numSpeakers: LocalAiSettings.autoSpeakers,
      clusterThreshold: settings.clusterThreshold,
      speakerShift: settings.speakerShift,
      minDurationOn: tuning.speakers.minDurationOnSeconds,
      minDurationOff: tuning.speakers.minDurationOffSeconds,
      embeddingWindows: tuning.embeddingWindows,
      voiceClips: voiceClips,
    );
  }

  /// Tells the engine's isolate to stop. Not written (no space left): tried
  /// again every [stopPoll] while the run ([whileHeld], its files' prefix)
  /// lasts.
  void _raiseStopFlag(File flag, {required String whileHeld}) {
    if (!PhoneSpeechRuns.instance.holdsFile(whileHeld)) return;
    try {
      flag.createSync(recursive: true);
    } on FileSystemException catch (e) {
      debugPrint('[LocalTranscription] stop flag not written: $e');
      Timer(stopPoll, () => _raiseStopFlag(flag, whileHeld: whileHeld));
    }
  }

  static void _deleteQuietly(File f) {
    try {
      if (f.existsSync()) f.deleteSync();
    } on FileSystemException catch (e) {
      // Best-effort clean-up: the next run's sweepStaleFiles removes it.
      debugPrint('[LocalTranscription] could not delete ${f.path}: $e');
    }
  }

  /// Deletes the decoded audio and stop flags (`local_*.pcm`, `local_*.stop`)
  /// that runs of a killed app left in [dir]; other files stay, and so do
  /// those of this process's runs ([PhoneSpeechRuns.holdsFile]), also a
  /// stopped one still winding down.
  static Future<void> sweepStaleFiles(Directory dir) async {
    if (!dir.existsSync()) return;
    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync();
    } on FileSystemException catch (e) {
      debugPrint('[LocalTranscription] work folder unreadable, nothing swept: $e');
      return;
    }
    for (final f in entries.whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (PhoneSpeechRuns.instance.holdsFile(name)) continue;
      if (name.startsWith('local_') && (name.endsWith('.pcm') || name.endsWith('.stop'))) _deleteQuietly(f);
    }
  }

  /// The whole job; [onUploadProgress] gets the job's progress (0..1), since
  /// nothing is uploaded.
  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) =>
      transcribeOnDevice(filePath, onProgress: onUploadProgress, stop: stop);

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  /// The whole recording is one job (providers.json `local.speech`).
  @override
  int get maxChunkSeconds => speechFactsOf(ApiProvider.local).maxChunkSeconds;

  @override
  int get maxConcurrentRequests => speechFactsOf(ApiProvider.local).maxConcurrentRequests;

  @override
  int get maxUploadBytes => speechFactsOf(ApiProvider.local).maxUploadBytes;
}
