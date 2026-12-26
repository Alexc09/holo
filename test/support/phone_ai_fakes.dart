// Test kit (not a test file): phone AI on the host. An arm64 Android 14
// phone (PhoneAiSupport), the app's model folder in a temp directory with
// chosen packs marked downloaded, and phone transcriptions that run a fake
// speech engine (phoneSpeechSetupProvider), so job routing can be tested
// without models.
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/local_pipeline.dart';
import 'package:holo/core/local_ai/local_speech_engine.dart';
import 'package:holo/core/local_ai/local_transcription_client.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/local_ai/phone_speech_runs.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/features/local_ai/services/local_ai_lane.dart';
import 'package:holo/features/transcription/services/phone_transcription_queue.dart';

import 'audio_tools_fakes.dart';

/// An arm64 phone on Android 14: phone AI can run.
final supportedPhone = PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34);

/// X-ASR's real output for a 22 s French text-to-speech clip (made-up
/// English: a language the phone doesn't know).
const frenchAsWords = 'Bonjourse, enjour duis nouse lens parle du proge de lauvell bibliote, du boujail du '
    'queland driller de travell La premier fas que monsau prainton, no de von joisiere lantre price a vent '
    'lens du moi e pres leument pour le Merci de monvoyevou question parcorielle von von rodu je vous souret '
    'tune trebo';

/// The packs phone transcription needs (voice detection, X-ASR and both
/// speaker packs; 2026-11-22), tags (both local text models: Qwen3.5 0.8B
/// fine-tuned and LFM2.5 1.2B, so a test's pick of either is ready).
const speechPackIds = [vadPackId, 'xasr', segmentationPackId, speakerEmbeddingPackId];
List<String> get tagsPackIds => [for (final m in phoneModelFacts.textModels) m.packId];

/// A speech engine that returns [asr] (one speaker) and counts its runs;
/// [gate], when set, holds each run until it completes.
class FakeSpeechEngine implements LocalSpeechEngine {
  FakeSpeechEngine(this.asr);
  final List<AsrSeg> asr;
  int runs = 0;
  Future<void>? gate;

  @override
  Future<LocalSpeechOutput> run(LocalSpeechJob job, void Function(LocalStage, double) onProgress) async {
    runs++;
    await gate;
    return LocalSpeechOutput(asr: asr);
  }
}

/// A language model on the phone that answers [reply] and counts its calls.
class FakeLlmEngine implements LocalLlmEngine {
  FakeLlmEngine(this.reply);
  final String reply;
  final prompts = <String>[];

  @override
  Future<Map<String, Object?>> generate(Map<String, Object?> args) async {
    prompts.add(args['prompt'] as String);
    return {'text': reply};
  }

  @override
  Future<GpuInfo> gpuStatus() async => GpuInfo.none;

  @override
  Future<void> cancel(int callId) async {}

  @override
  Future<void> clearCrash() async {}
}

/// The phone AI world for one test file: call once at the top of `main`.
/// Each test gets a fresh app support folder (`support`), a fresh phone
/// lane, the supported phone and FakeAudioTools; [PhoneAi.ready] marks packs
/// downloaded and [PhoneAi.overrides] runs phone transcriptions on [engine].
class PhoneAi {
  PhoneAi._();

  late Directory support;
  late Directory work;
  late FakeServiceBackend service;
  FakeSpeechEngine engine = FakeSpeechEngine(const []);

  static PhoneAi use() {
    final ai = PhoneAi._();
    late void Function() restoreTools;
    setUp(() {
      ai.support = Directory.systemTemp.createTempSync('phone_ai');
      ai.work = Directory('${ai.support.path}/cache/local_asr');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => switch (call.method) {
          'getTemporaryDirectory' => '${ai.support.path}/cache',
          _ => ai.support.path,
        },
      );
      PhoneAiSupport.instance = supportedPhone;
      LocalAiLane.instance = LocalAiLane();
      PhoneSpeechRuns.instance = PhoneSpeechRuns();
      restoreTools = useAudioTools(FakeAudioTools());
      BackgroundWorkKeeper.backend = ai.service = FakeServiceBackend();
      BackgroundWorkKeeper.minUpdateInterval = Duration.zero;
      BackgroundWorkKeeper.stopGrace = Duration.zero;
    });
    tearDown(() async {
      await BackgroundWorkKeeper.resetForTest();
      BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
      restoreTools();
      PhoneAiSupport.instance = const PhoneAiSupport();
      LocalLlm.instance = LocalLlm();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), null);
      ai.support.deleteSync(recursive: true);
    });
    return ai;
  }

  LocalModelStore get store => LocalModelStore(Directory('${support.path}/${LocalModelStore.folderName}'));

  /// Marks [packIds] downloaded in the app's model folder.
  void ready(List<String> packIds) {
    for (final id in packIds) {
      File('${store.dirOf(phonePack(id)).path}/.ok').createSync(recursive: true);
    }
  }

  /// The phone's language model answers [reply] (in the phone lane).
  FakeLlmEngine llmAnswers(String reply) {
    final llm = FakeLlmEngine(reply);
    LocalLlm.instance = LocalLlm(engine: llm, lane: LocalAiLane.instance.run);
    return llm;
  }

  /// Phone transcriptions run [engine] without speaker detection.
  List<Override> get overrides => [
        phoneSpeechSetupProvider.overrideWithValue(() async => PhoneSpeechSetup(
              store: store,
              settings: const LocalAiSettings(speakersOn: false),
              workDir: work,
              threads: 1,
              turnLimits: phoneTurnLimits,
              engine: engine,
            )),
      ];
}

/// The foreground service without Android; [texts] are what it showed.
class FakeServiceBackend implements ForegroundServiceBackend {
  bool running = false;
  final texts = <String>[];

  @override
  Future<bool> get isRunning async => running;

  @override
  Future<bool> start({required String title, required String text, required String route}) async {
    texts.add(text);
    return running = true;
  }

  @override
  Future<void> update({required String title, required String text, required String route}) async => texts.add(text);

  @override
  Future<void> stop() async => running = false;
}
