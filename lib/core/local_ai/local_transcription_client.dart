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
import '../config/app_tuning.dart';
import '../config/phone_ai_tuning.dart';
import '../config/phone_model_facts.dart';
import '../config/provider_facts.dart';
import 'local_ai_settings.dart';
import 'local_model_store.dart';
import 'local_pipeline.dart';
import 'local_speech_engine.dart';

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

  static const notDownloadedMessage = 'Download the speech models first, in Settings › Local inference.';
  static const failedMessage =
      'Transcribing on this phone failed. Try again, or pick a cloud model in Settings › Models & defaults.';
  static const unreadableMessage = 'Couldn’t read this audio file.';

  /// The speech-to-text pack [settings] picks.
  PhoneModelPack get asrPack => phoneAsrPack(settings.asrModel);

  /// Ready to run: voice detection and the picked speech model downloaded.
  bool get isReady => store.isReady(phonePack(vadPackId)) && store.isReady(asrPack);

  /// Speaker detection runs: on in [settings] and both its models
  /// downloaded.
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
    if (!isReady) throw const LocalTranscriptionException(notDownloadedMessage);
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
    Timer? poll;
    try {
      onProgress?.call(0);
      if (!await AudioTools.instance.decodePcmFile(audioPath, pcm.path, sampleRate: localSampleRate)) {
        throw const LocalTranscriptionException(unreadableMessage, detail: 'FFmpeg could not decode it');
      }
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
        out = await engine.run(_job(pcm, stopFlag, speakers: speakers), (s, f) => onProgress?.call(report(s, f)));
      } catch (e) {
        throw LocalTranscriptionException(failedMessage, detail: '$e');
      }
      if (out.stopped || (stop?.isStopped ?? false)) throw const TranscriptionStoppedException();
      if (out.speakerError != null) {
        debugPrint('[LocalTranscription] speaker detection failed, one speaker: ${out.speakerError}');
      }
      final result = localTranscript(out.asr, limits: turnLimits, diar: out.diar, centroids: out.centroids);
      onProgress?.call(1);
      return result;
    } finally {
      poll?.cancel();
      for (final f in [pcm, stopFlag]) {
        _deleteQuietly(f);
      }
    }
  }

  LocalSpeechJob _job(File pcm, File stopFlag, {required bool speakers}) {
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
