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

  /// How often a running job asks [TranscriptionStop.shouldStop].
  final Duration stopPoll;

  /// The people to name by voice; null (or nobody) = no clips decoded or
  /// embedded and nothing matched.
  final PhoneVoiceRequest? voices;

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
  /// [TranscriptionStoppedException] (when [stop] says so).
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

    await workDir.create(recursive: true);
    // A run the app was killed in never reached its finally block: its
    // decoded audio (32 KB per second of recording) is still here. One phone
    // job runs at a time, so anything left is stale.
    await sweepStaleFiles(workDir);
    final tag = DateTime.now().microsecondsSinceEpoch;
    final pcm = File('${workDir.path}/local_$tag.pcm');
    final stopFlag = File('${workDir.path}/local_$tag.stop');
    // The picked people's clips, decoded like the recording; only when the
    // speakers are found (nobody to name otherwise).
    final clipFiles = <File>[];
    Timer? poll;
    try {
      onProgress?.call(0);
      if (!await AudioTools.instance.decodePcmFile(audioPath, pcm.path, sampleRate: localSampleRate)) {
        throw const LocalTranscriptionException(unreadableMessage, detail: 'FFmpeg could not decode it');
      }
      final voiceClips = speakers ? await _decodeVoiceClips(tag, clipFiles) : const <String, List<String>>{};
      onProgress?.call(report(LocalStage.decode, 1));
      await stop?.throwIfStopped();

      // The engine checks the flag between pieces; a stop lands within a
      // second or so (longer only inside one speaker-detection pass).
      if (stop != null) {
        poll = Timer.periodic(stopPoll, (_) async {
          if (await stop.shouldStop() && !stopFlag.existsSync()) _raiseStopFlag(stopFlag);
        });
      }
      final LocalSpeechOutput out;
      try {
        out = await engine.run(
            _job(pcm, stopFlag, speakers: speakers, voiceClips: voiceClips), (s, f) => onProgress?.call(report(s, f)));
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
      onProgress?.call(1);
      // Speaker detection was expected but failed: the transcript says so
      // instead of passing as a one-speaker recording (keep the promise).
      if (speakers && out.speakerError != null) {
        return TranscriptionResult(fullText: result.fullText, segments: result.segments, speakersMissed: true);
      }
      return result;
    } finally {
      poll?.cancel();
      for (final f in [pcm, stopFlag, ...clipFiles]) {
        _deleteQuietly(f);
      }
    }
  }

  /// Decodes [voices]' clips to PCM next to the recording's
  /// (`local_<tag>_voice_<n>.pcm`, so [sweepStaleFiles] finds them after a kill), listing
  /// each file in [files] for clean-up. A clip FFmpeg can't read is left out.
  Future<Map<String, List<String>>> _decodeVoiceClips(int tag, List<File> files) async {
    final out = <String, List<String>>{};
    for (final person in voices?.people ?? const <({String profileId, List<String> clipPaths})>[]) {
      for (final clip in person.clipPaths) {
        final file = File('${workDir.path}/local_${tag}_voice_${files.length}.pcm');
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

  static void _raiseStopFlag(File flag) {
    try {
      flag.createSync(recursive: true);
    } on FileSystemException catch (e) {
      // The next poll tries again; the job's own stop check ends it after the engine.
      debugPrint('[LocalTranscription] stop flag not written: $e');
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
  /// runs left in [dir]; other files stay. Call only while no phone job
  /// runs: at the start of a run, and once at app start.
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
