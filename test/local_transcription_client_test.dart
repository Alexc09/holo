// The phone's speech client (from holo v2) with a fake engine and fake
// FFmpeg (AudioTools): no model is loaded, no audio is decoded.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/local_pipeline.dart';
import 'package:holo/core/local_ai/local_speech_engine.dart';
import 'package:holo/core/local_ai/local_transcription_client.dart';
import 'package:holo/features/transcription/services/transcript_turns.dart';

import 'support/audio_tools_fakes.dart';

class FakeEngine implements LocalSpeechEngine {
  FakeEngine(this.output, {this.error, this.waitForStop = false});
  final LocalSpeechOutput output;
  final Object? error;
  final bool waitForStop;
  LocalSpeechJob? job;

  @override
  Future<LocalSpeechOutput> run(LocalSpeechJob job, void Function(LocalStage, double) onProgress) async {
    this.job = job;
    expect(File(job.pcmPath).existsSync(), isTrue);
    for (final s in LocalStage.values.skip(1)) {
      onProgress(s, 1);
    }
    if (error != null) throw error!;
    if (waitForStop) {
      while (!File(job.stopFlagPath).existsSync()) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      return const LocalSpeechOutput(asr: [], stopped: true);
    }
    return output;
  }
}

const _asr = [
  AsrSeg(start: 0, end: 2, text: '我们开会。', tokens: [], timestamps: []),
  AsrSeg(start: 2.5, end: 4, text: 'OK.', tokens: [], timestamps: []),
];

final packVad = phonePack(vadPackId);
final packXasr = phonePack('xasr');
final packSenseVoice = phonePack('sensevoice_2024');
final packSegmentation = phonePack(segmentationPackId);
final packCampplus = phonePack(speakerEmbeddingPackId);

void main() {
  late Directory root;
  late Directory work;
  late LocalModelStore store;
  late FakeAudioTools ffmpeg;
  late void Function() restoreTools;

  setUp(() {
    root = Directory.systemTemp.createTempSync('models');
    work = Directory.systemTemp.createTempSync('work');
    store = LocalModelStore(root);
    ffmpeg = FakeAudioTools();
    restoreTools = useAudioTools(ffmpeg);
  });
  tearDown(() {
    restoreTools();
    root.deleteSync(recursive: true);
    if (work.existsSync()) work.deleteSync(recursive: true);
  });

  void ready(PhoneModelPack p) => File('${store.dirOf(p).path}/.ok').createSync(recursive: true);

  LocalTranscriptionClient client(FakeEngine engine, {LocalAiSettings settings = const LocalAiSettings()}) =>
      LocalTranscriptionClient(
        store: store,
        settings: settings,
        workDir: work,
        engine: engine,
        threads: 2,
        turnLimits: (
          maxGapSeconds: TranscriptTurns.maxGapSeconds,
          maxTurnSeconds: TranscriptTurns.maxTurnSeconds,
          maxTurnChars: TranscriptTurns.maxTurnChars,
        ),
        stopPoll: const Duration(milliseconds: 10),
      );

  test('models not downloaded: says where to get them', () async {
    final c = client(FakeEngine(const LocalSpeechOutput(asr: _asr)));
    expect(c.isReady, isFalse);
    await expectLater(
      c.transcribeOnDevice('/rec.m4a'),
      throwsA(isA<LocalTranscriptionException>()
          .having((e) => e.message, 'message',
              'Download Silero VAD, X-ASR, pyannote segmentation 3.0 and 3D-Speaker CAM++ first, in Settings › Local inference.')),
    );
  });

  test('speakers on: turns per speaker, progress to 1, temp audio removed', () async {
    ready(packVad);
    ready(packXasr);
    ready(packSegmentation);
    ready(packCampplus);
    // Two voices long enough and with clearly different voiceprints: Auto
    // keeps them apart.
    final engine = FakeEngine(const LocalSpeechOutput(
      asr: [
        AsrSeg(start: 0, end: 5, text: '我们开会。', tokens: [], timestamps: []),
        AsrSeg(start: 5.5, end: 10, text: 'OK.', tokens: [], timestamps: []),
      ],
      diar: [DiarSeg(0, 5, 0), DiarSeg(5.5, 10, 1)],
      centroids: {
        0: [1.0, 0.0],
        1: [0.0, 1.0],
      },
    ));
    final progress = <double>[];
    final r = await client(engine, settings: const LocalAiSettings(threads: 2))
        .transcribeOnDevice('/rec.m4a', onProgress: progress.add);
    // Decoded through AudioTools to 16 kHz mono PCM in the work folder.
    final decode = ffmpeg.argRuns.single;
    expect(decode.sublist(0, decode.length - 1),
        ['-y', '-i', '/rec.m4a', '-vn', '-ac', '1', '-ar', '16000', '-f', 's16le', '-c:a', 'pcm_s16le']);
    expect(engine.job!.pcmPath, decode.last);
    expect(File(decode.last).parent.path, work.path);
    // The job carries the tuning the isolate can't read.
    expect(engine.job!.minDurationOn, appTuning.phoneAi.speakers.minDurationOnSeconds);
    expect(engine.job!.embeddingWindows, appTuning.phoneAi.embeddingWindows);
    expect(engine.job!.maxSpeech, appTuning.phoneAi.voiceDetection.maxSpeechSeconds);
    expect(engine.job!.vadModel, '${store.dirOf(packVad).path}/silero_vad.onnx');
    expect(engine.job!.embeddingModel, '${store.dirOf(packCampplus).path}/campplus_zh_en_advanced.onnx');
    expect(r.segments.map((s) => s.speaker), ['A', 'B']);
    expect(r.segments.first.text, '我们开会。');
    expect(engine.job!.segmentationModel, isNotNull);
    expect(engine.job!.threads, 2);
    expect(engine.job!.asrKind, LocalAsrKind.zipformerTransducer);
    expect(progress.last, 1);
    expect(progress, orderedEquals([...progress]..sort()));
    expect(work.listSync(), isEmpty);
  });

  test('speakers off: no speaker models given to the engine, one speaker', () async {
    ready(packVad);
    ready(packXasr);
    ready(packSegmentation);
    ready(packCampplus);
    final engine = FakeEngine(const LocalSpeechOutput(asr: _asr));
    final r = await client(engine, settings: const LocalAiSettings(speakersOn: false)).transcribeOnDevice('/rec.m4a');
    expect(engine.job!.segmentationModel, isNull);
    expect(engine.job!.embeddingModel, isNull);
    expect(r.segments.map((s) => s.speaker).toSet(), {'A'});
    expect(r.speakersMissed, isFalse, reason: 'Detect speakers off: one speaker is what the switch says');
  });

  test('a speaker model missing: not ready, and a job fails naming it, before the engine runs (2026-11-22)', () async {
    ready(packVad);
    ready(packXasr);
    ready(packSegmentation);
    final engine = FakeEngine(const LocalSpeechOutput(asr: _asr));
    final c = client(engine);
    expect(c.isReady, isFalse);
    expect(c.missingPacks, [packCampplus]);
    await expectLater(
      c.transcribeOnDevice('/rec.m4a'),
      throwsA(isA<LocalTranscriptionException>().having(
          (e) => e.message, 'message', 'Download 3D-Speaker CAM++ first, in Settings › Local inference.')),
    );
    expect(engine.job, isNull, reason: 'never a one-speaker transcript for want of the speaker models');
    expect(ffmpeg.argRuns, isEmpty);
    // Detect speakers off doesn't lift the rule: the packs are still needed.
    expect(client(engine, settings: const LocalAiSettings(speakersOn: false)).isReady, isFalse);
  });

  test('only the speech pack (a 1.1.8 tester): both speaker models named', () async {
    ready(packVad);
    ready(packXasr);
    await expectLater(
      client(FakeEngine(const LocalSpeechOutput(asr: _asr))).transcribeOnDevice('/rec.m4a'),
      throwsA(isA<LocalTranscriptionException>().having((e) => e.message, 'message',
          'Download pyannote segmentation 3.0 and 3D-Speaker CAM++ first, in Settings › Local inference.')),
    );
  });

  test('speaker detection fails: the transcript is kept', () async {
    ready(packVad);
    ready(packXasr);
    ready(packSegmentation);
    ready(packCampplus);
    final engine = FakeEngine(const LocalSpeechOutput(asr: _asr, speakerError: 'boom'));
    final r = await client(engine).transcribeOnDevice('/rec.m4a');
    expect(r.segments.map((s) => s.speaker).toSet(), {'A'});
    expect(r.fullText, contains('我们开会。'));
    // Keep the promise: the transcript says its one speaker is a failure.
    expect(r.speakersMissed, isTrue);
  });

  test('engine failure: plain message pointing to a cloud model', () async {
    ready(packVad);
    ready(packXasr);
    ready(packSegmentation);
    ready(packCampplus);
    final engine = FakeEngine(const LocalSpeechOutput(asr: []), error: StateError('native'));
    await expectLater(
      client(engine).transcribeOnDevice('/rec.m4a'),
      throwsA(isA<LocalTranscriptionException>()
          .having((e) => e.message, 'message', startsWith('Transcribing on this phone failed.'))),
    );
    expect(work.listSync(), isEmpty);
  });

  test('stopped (recording deleted): the engine sees the stop flag and nothing is returned', () async {
    ready(packVad);
    ready(packXasr);
    ready(packSegmentation);
    ready(packCampplus);
    final stop = TranscriptionStop();
    final engine = FakeEngine(const LocalSpeechOutput(asr: []), waitForStop: true);
    final job = client(engine).transcribeOnDevice('/rec.m4a', stop: stop);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    stop.stop();
    await expectLater(job, throwsA(isA<TranscriptionStoppedException>()));
    // The job is over at once; its files go when the engine has seen the flag.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(work.listSync(), isEmpty);
  });

  test('audio FFmpeg can\'t read: a plain message, nothing left behind', () async {
    ready(packVad);
    ready(packXasr);
    ready(packSegmentation);
    ready(packCampplus);
    ffmpeg.fails = (_) => true;
    final engine = FakeEngine(const LocalSpeechOutput(asr: _asr));
    await expectLater(
      client(engine).transcribeOnDevice('/rec.m4a'),
      throwsA(isA<LocalTranscriptionException>()
          .having((e) => e.message, 'message', LocalTranscriptionClient.unreadableMessage)),
    );
    expect(engine.job, isNull);
    expect(work.listSync(), isEmpty);
  });

  test('a run killed mid-way left its decoded audio: the next run sweeps it, other files stay', () async {
    ready(packVad);
    ready(packXasr);
    ready(packSegmentation);
    ready(packCampplus);
    File('${work.path}/local_1.pcm').writeAsBytesSync([1, 2]);
    File('${work.path}/local_1.stop').createSync();
    File('${work.path}/keep.txt').createSync();
    await client(FakeEngine(const LocalSpeechOutput(asr: _asr))).transcribeOnDevice('/rec.m4a');
    expect(work.listSync().map((f) => f.uri.pathSegments.last), ['keep.txt']);
  });

  test('the client reports the phone\'s speech facts: one job, the whole recording', () {
    final c = client(FakeEngine(const LocalSpeechOutput(asr: _asr)));
    expect(c.maxConcurrentRequests, 1);
    expect(c.maxChunkSeconds, greaterThanOrEqualTo(24 * 3600));
  });

  test('SenseVoice picked: the engine runs SenseVoice', () async {
    ready(packVad);
    ready(packSenseVoice);
    ready(packSegmentation);
    ready(packCampplus);
    final engine = FakeEngine(const LocalSpeechOutput(asr: _asr));
    await client(engine, settings: const LocalAiSettings(asrModel: LocalAsrModel.senseVoice))
        .transcribeOnDevice('/rec.m4a');
    expect(engine.job!.asrKind, LocalAsrKind.senseVoice);
    expect(engine.job!.asrDir, store.dirOf(packSenseVoice).path);
  });
}
