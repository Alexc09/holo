// "On this phone" speech to text through the app's one routing point
// (ProviderRegistry.speech), from holo v2's local_transcription_v2_test: the
// phone's model needs no key, runs with a fake engine, sends nothing over
// HTTP, returns turns with speaker letters and is free. The job half (the
// queue, no consent, one at a time, usage rows) is tested with job routing.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/api/speech_traits.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/local_pipeline.dart';
import 'package:holo/core/local_ai/local_speech_engine.dart';
import 'package:holo/core/local_ai/local_transcription_client.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/transcription/services/transcript_turns.dart';

import 'support/audio_tools_fakes.dart';
import 'support/fake_http.dart';

const _local = AppConstants.transcriptionModelLocal;

class _TwoVoices implements LocalSpeechEngine {
  LocalSpeechJob? job;

  @override
  Future<LocalSpeechOutput> run(LocalSpeechJob job, void Function(LocalStage, double) onProgress) async {
    this.job = job;
    return const LocalSpeechOutput(
      asr: [
        AsrSeg(start: 0, end: 5, text: 'We move the launch to March.'),
        AsrSeg(start: 5.5, end: 10, text: '好的，我们下周再 review 一下。'),
        AsrSeg(start: 10.5, end: 14, text: 'Then the budget.'),
      ],
      diar: [DiarSeg(0, 5, 0), DiarSeg(5.5, 10, 1), DiarSeg(10.5, 14, 0)],
      centroids: {
        0: [1.0, 0.0],
        1: [0.0, 1.0],
      },
    );
  }
}

void main() {
  final http = FakeHttp();
  late Directory root;
  late Directory work;
  late LocalModelStore store;
  late void Function() restoreTools;

  setUpAll(() => HttpOverrides.global = http);
  tearDownAll(() => HttpOverrides.global = null);

  setUp(() {
    http.reset();
    root = Directory.systemTemp.createTempSync('phone_models');
    work = Directory.systemTemp.createTempSync('phone_work');
    store = LocalModelStore(root);
    for (final id in [vadPackId, 'xasr', segmentationPackId, speakerEmbeddingPackId]) {
      File('${store.dirOf(phonePack(id)).path}/.ok').createSync(recursive: true);
    }
    restoreTools = useAudioTools(FakeAudioTools());
  });
  tearDown(() {
    restoreTools();
    root.deleteSync(recursive: true);
    if (work.existsSync()) work.deleteSync(recursive: true);
  });

  PhoneSpeechSetup setup(LocalSpeechEngine engine) => PhoneSpeechSetup(
        store: store,
        settings: const LocalAiSettings(),
        workDir: work,
        threads: 2,
        turnLimits: (
          maxGapSeconds: TranscriptTurns.maxGapSeconds,
          maxTurnSeconds: TranscriptTurns.maxTurnSeconds,
          maxTurnChars: TranscriptTurns.maxTurnChars,
        ),
        engine: engine,
      );

  test('the phone\'s model is a speech model of the phone, and free', () {
    expect(ProviderRegistry.speechProviderOf(_local), ApiProvider.local);
    expect(ApiProvider.local.needsKey, isFalse);
    expect(ApiPricing.isFree(_local), isTrue);
    expect(ProviderRegistry.speechTraits(ApiProvider.local).voiceStrategy, VoiceStrategy.onPhone);
    expect(AppConstants.transcriptionModels.any((m) => m.id == _local), isFalse,
        reason: 'not in the cloud menus: P7 adds the phone group where the phone can run it');
  });

  test('a fake-engine job through ProviderRegistry.speech: no key, turns with letters, nothing sent', () async {
    final engine = _TwoVoices();
    final client = ProviderRegistry.speech(_local, ProviderKeys.none, SpeechOptions(phone: setup(engine)));
    expect(client, isA<LocalTranscriptionClient>());
    final progress = <double>[];
    final r = await client.transcribe('/recordings/launch.m4a', onUploadProgress: progress.add);
    expect(r.segments.map((s) => s.speaker), ['A', 'B', 'A']);
    expect(r.segments[1].text, '好的，我们下周再 review 一下。');
    expect(r.fullText, startsWith('We move the launch to March.'));
    expect(engine.job!.threads, 2);
    expect(progress.last, 1);
    expect(http.requests, isEmpty);
    expect(work.listSync(), isEmpty, reason: 'the decoded audio is gone');
  });

  test('the job\'s stop reaches the phone client', () async {
    final stop = TranscriptionStop()..stop();
    final client = ProviderRegistry.speech(_local, ProviderKeys.none, SpeechOptions(phone: setup(_TwoVoices()), stop: stop));
    await expectLater(client.transcribe('/recordings/launch.m4a'), throwsA(isA<TranscriptionStoppedException>()));
  });

  test('without SpeechOptions.phone it is a clear mistake, never a cloud call', () {
    expect(() => ProviderRegistry.speech(_local, ProviderKeys.none), throwsArgumentError);
    expect(http.requests, isEmpty);
  });
}
