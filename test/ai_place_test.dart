// Where AI runs (1.1.8, from holo v2): the one setting moves the speech and
// tag picks (and back), Models & defaults picks move the place, where each
// job runs (a phone pick waits while its models are missing, Both too),
// and when summaries / chat / Ask are locked. Someone upgrading from 1.1.7
// (nothing saved) stays in the cloud with nothing changed, and a phone that
// can't run phone AI is always in the cloud. No model runs.
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/local_ai/services/local_ai.dart';
import 'package:holo/features/settings/providers/ai_place_settings.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';

class _FixedSettings extends SettingsNotifier {
  _FixedSettings(this.value);
  final SettingsState value;

  @override
  Future<SettingsState> build() async => value;
}

class _Wifi implements WifiSource {
  @override
  Future<bool> onWifi() async => true;

  @override
  Stream<bool> get changes => const Stream.empty();
}

/// An arm64 phone on Android 14: phone AI can run.
final _supported = PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34);

/// Android 7 (API 24): holo runs, phone AI doesn't.
final _tooOld = PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 24);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory support;

  setUpAll(() {
    support = Directory.systemTemp.createTempSync('ai_place');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (call) async => support.path);
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), null);
    support.deleteSync(recursive: true);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    PhoneAiSupport.instance = _supported;
    final models = Directory('${support.path}/${LocalModelStore.folderName}');
    if (models.existsSync()) models.deleteSync(recursive: true);
  });

  tearDown(() => PhoneAiSupport.instance = const PhoneAiSupport());

  /// Marks [packs] downloaded in the app's model folder.
  void ready(List<PhoneModelPack> packs) {
    for (final p in packs) {
      File('${support.path}/${LocalModelStore.folderName}/${p.id}/.ok').createSync(recursive: true);
    }
  }

  Future<ProviderContainer> make(SettingsState s) async {
    final c = ProviderContainer(overrides: [
      ...aiPlaceSettingsOverrides,
      settingsProvider.overrideWith(() => _FixedSettings(s)),
      localModelsProvider.overrideWith((ref) => LocalModelsNotifier(
            store: () async => LocalModelStore(Directory('${support.path}/${LocalModelStore.folderName}')),
            wifi: _Wifi(),
          )),
    ]);
    addTearDown(c.dispose);
    await c.read(settingsProvider.future);
    c.read(aiPlaceProvider);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    return c;
  }

  Future<void> modelsLoaded(ProviderContainer c) async {
    for (var i = 0; i < 100 && !c.read(localModelsProvider).loaded; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  const cloudPicks = SettingsState(
    defaultTranscriptionModel: AppConstants.transcriptionModelGemini,
    defaultTagModel: 'gpt-6-luna',
  );

  group('upgrading from 1.1.7 (no place saved)', () {
    // A 1.1.7 user's prefs: cloud picks, a key, onboarding done; no ai_place.
    final v117Prefs = <String, Object>{
      PrefKeys.onboardingComplete: true,
      PrefKeys.voiceProvider: 'gemini',
      PrefKeys.textProvider: 'anthropic',
      PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelGemini,
      PrefKeys.defaultTagModel: 'claude-haiku-5-5',
    };

    Future<Map<String, Object?>> allPrefs() async {
      final prefs = await SharedPreferences.getInstance();
      return {for (final k in prefs.getKeys()) k: prefs.get(k)};
    }

    test('= cloud: the start-up read writes nothing, every job runs in the cloud, nothing is locked', () async {
      SharedPreferences.setMockInitialValues(v117Prefs);
      FlutterSecureStorage.setMockInitialValues({'gemini_api_key': 'g', 'anthropic_api_key': 'a'});
      final before = await allPrefs();

      expect(await loadAiPlace(), AiPlace.cloud);
      expect(await primeAiPlace(), AiPlace.cloud);
      expect(await allPrefs(), before, reason: 'primeAiPlace moves no pick and saves no place');

      final c = ProviderContainer(overrides: [
        primedAiPlaceProvider.overrideWithValue(AiPlace.cloud),
        ...aiPlaceSettingsOverrides,
        settingsProvider.overrideWith(() => _FixedSettings(const SettingsState(
              defaultTranscriptionModel: AppConstants.transcriptionModelGemini,
              defaultTagModel: 'claude-haiku-5-5',
              apiKeys: {ApiProvider.gemini: 'g', ApiProvider.anthropic: 'a'},
            ))),
      ]);
      addTearDown(c.dispose);
      await c.read(settingsProvider.future);
      expect(c.read(aiPlaceProvider), AiPlace.cloud);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(c.read(aiPlaceProvider), AiPlace.cloud, reason: 'the saved-place read agrees');
      expect(c.read(aiRoutingProvider), AiRouting.cloud);
      expect(c.read(cloudAiLockProvider), CloudAiLock.open);
      expect(c.exists(localModelsProvider), isFalse, reason: 'in the cloud the download notifier never starts');

      expect(await transcribesOnPhone(), isFalse);
      expect(await cloudAiOff(), isFalse);
      expect(await resolveTagModel('claude-haiku-5-5'), 'claude-haiku-5-5');
      await alignPicksToAiPlace();
      expect(await allPrefs(), before, reason: 'a backup restore in the cloud moves nothing either');
    });

    test('even a phone model left in the downloads folder doesn\'t move them to the phone', () async {
      SharedPreferences.setMockInitialValues(v117Prefs);
      ready(phoneModelFacts.packs);
      expect(await loadAiPlace(), AiPlace.cloud);
      expect(await transcribesOnPhone(), isFalse);
    });
  });

  test('a phone that can\'t run phone AI is always in the cloud, whatever was saved', () async {
    PhoneAiSupport.instance = _tooOld;
    SharedPreferences.setMockInitialValues({
      PrefKeys.aiPlace: 'phone',
      PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal,
    });
    expect(await loadAiPlace(), AiPlace.cloud);
    expect(await transcribesOnPhone(), isFalse);
    // Its picks go back to the cloud ones.
    await primeAiPlace();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.defaultTranscriptionModel), isNot(AppConstants.transcriptionModelLocal));
    final c = await make(cloudPicks);
    await expectLater(c.read(aiPlaceProvider.notifier).set(AiPlace.both), throwsStateError);
  });

  test('Both writes the phone picks and remembers the cloud ones; In the cloud puts them back', () async {
    final c = await make(cloudPicks);
    await c.read(aiPlaceProvider.notifier).set(AiPlace.both);
    var s = c.read(settingsProvider).value!;
    expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);
    expect(s.defaultTagModel, AppConstants.tagModelQwen);
    expect(s.voiceProvider, ApiProvider.local);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.aiPlace), 'both');
    expect(prefs.getString(PrefKeys.cloudTranscriptionModel), AppConstants.transcriptionModelGemini);
    expect(prefs.getString(PrefKeys.cloudTagModel), 'gpt-6-luna');

    await c.read(aiPlaceProvider.notifier).set(AiPlace.cloud);
    s = c.read(settingsProvider).value!;
    expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelGemini);
    expect(s.defaultTagModel, 'gpt-6-luna');
    expect(s.voiceProvider, ApiProvider.gemini);
    expect(await loadAiPlace(), AiPlace.cloud);
  });

  test('In the cloud never puts back a retired or deleted model; an offered, custom or ended one stays', () async {
    addTearDown(() => CustomModelStore.setForTest(const []));
    CustomModelStore.setForTest(const [
      CustomModel(id: 'qa/mine', displayName: 'Mine', inputPricePerMillion: 1, outputPricePerMillion: 1, provider: 'openrouter'),
    ]);
    const diarize = AppConstants.transcriptionModelDiarize;
    for (final (text, textNow, speech, speechNow) in [
      ('claude-opus-5-5', AppConstants.anthropicOpus, 'gpt-transcribe', diarize),
      ('qa/deleted', AppConstants.openAiTextModel, 'speech-unknown', diarize),
      ('qa/mine', 'qa/mine', diarize, diarize),
      (AppConstants.geminiFlash, AppConstants.geminiFlash, AppConstants.transcriptionModelMuse, AppConstants.transcriptionModelMuse),
    ]) {
      SharedPreferences.setMockInitialValues({
        PrefKeys.aiPlace: 'cloud',
        PrefKeys.textProvider: 'openai',
        PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal,
        PrefKeys.defaultTagModel: AppConstants.tagModelQwen,
        PrefKeys.defaultSummaryModel: AppConstants.localTextPicks.values.first.summary,
        PrefKeys.cloudTranscriptionModel: speech,
        PrefKeys.cloudTagModel: text,
        PrefKeys.cloudSummaryModel: text,
      });
      await alignPicksToAiPlace(place: AiPlace.cloud);
      expect(await const PrefsAiModelPicks().read(), (speech: speechNow, tags: textNow, summary: textNow), reason: text);
    }
  });

  test('Settings entering Both keeps every pick; a start-up in Both moves none (picks are per job)', () async {
    final c = await make(cloudPicks);
    final n = c.read(aiPlaceProvider.notifier);
    await n.set(AiPlace.both, movePicks: false);
    final s = c.read(settingsProvider).value!;
    expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelGemini);
    expect(s.defaultTagModel, 'gpt-6-luna');
    expect(await loadAiPlace(), AiPlace.both);

    // A cloud tags pick next to a phone speech pick stays as it is.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);
    await prefs.setString(PrefKeys.defaultTagModel, 'gpt-6-luna');
    await primeAiPlace();
    expect(prefs.getString(PrefKeys.defaultTranscriptionModel), AppConstants.transcriptionModelLocal);
    expect(prefs.getString(PrefKeys.defaultTagModel), 'gpt-6-luna');

    // In the cloud, the phone summary model gives way to the text provider's.
    await prefs.setString(PrefKeys.defaultSummaryModel, AppConstants.roughNotesModelLocal);
    await alignPicksToAiPlace(place: AiPlace.cloud);
    expect(prefs.getString(PrefKeys.defaultSummaryModel), isNot(AppConstants.roughNotesModelLocal));
  });

  test('where jobs run: the phone when its models are there; a phone pick without them waits, Both too (never the cloud)',
      () async {
    final c = await make(cloudPicks);
    final n = c.read(aiPlaceProvider.notifier);
    await n.set(AiPlace.both);
    await modelsLoaded(c);
    var r = c.read(aiRoutingProvider);
    expect((r.speech, r.tags, r.summaries), (JobPlace.none, JobPlace.none, JobPlace.cloud),
        reason: 'Both without the phone models: they wait, nothing goes to a cloud model instead');
    expect(await transcribesOnPhone(), isTrue);
    expect(await phoneSpeechMissing(), isTrue, reason: 'so a new transcription doesn\'t start');
    expect(await resolveTagModel(AppConstants.tagModelLocal), AppConstants.tagModelLocal,
        reason: 'the tag job says the tags model is missing; never the cloud tag model quietly');

    ready([phonePack(vadPackId), phoneAsrPack(LocalAsrModel.xasr), phoneModelFacts.defaultTextPack!]);
    await c.read(localModelsProvider.notifier).refresh();
    r = c.read(aiRoutingProvider);
    // The speech pack without the speaker packs isn't enough (2026-11-22).
    expect((r.speech, r.tags), (JobPlace.none, JobPlace.phone));
    expect(await phoneSpeechMissing(), isTrue, reason: 'Both without the speaker models: waits');
    ready([phonePack(segmentationPackId), phonePack(speakerEmbeddingPackId)]);
    await c.read(localModelsProvider.notifier).refresh();
    r = c.read(aiRoutingProvider);
    expect((r.speech, r.tags), (JobPlace.phone, JobPlace.phone));
    expect(await transcribesOnPhone(), isTrue);
    expect(await phoneSpeechMissing(), isFalse);
    expect(await resolveTagModel(AppConstants.tagModelLocal), AppConstants.tagModelLocal);

    await n.set(AiPlace.phone);
    expect(c.read(aiRoutingProvider).summaries, JobPlace.phone,
        reason: 'On this phone moves the Summaries pick to the phone summary model too (QA 1.1.8 N1)');
    Directory('${support.path}/${LocalModelStore.folderName}').deleteSync(recursive: true);
    await c.read(localModelsProvider.notifier).refresh();
    r = c.read(aiRoutingProvider);
    expect((r.speech, r.tags), (JobPlace.none, JobPlace.none));
    expect(await transcribesOnPhone(), isTrue);
    expect(await phoneSpeechMissing(), isTrue);
    expect(await resolveTagModel(AppConstants.tagModelLocal), AppConstants.tagModelLocal);

    // Both with a cloud speech pick: the cloud, whatever is on the phone.
    await n.set(AiPlace.both, movePicks: false);
    await c.read(settingsProvider.notifier).setTranscriptionModel(AppConstants.transcriptionModelGemini);
    expect(c.read(aiRoutingProvider).speech, JobPlace.cloud);
    expect(await transcribesOnPhone(), isFalse);
    expect(await phoneSpeechMissing(), isFalse);
  });

  test('summaries, chat and Ask: locked without a key, or on this phone only', () async {
    Future<CloudAiLock> lock(AiPlace place, SettingsState s) async {
      final c = await make(s);
      await c.read(aiPlaceProvider.notifier).set(place);
      ready([
        phonePack(vadPackId),
        phoneAsrPack(LocalAsrModel.xasr),
        phonePack(segmentationPackId),
        phonePack(speakerEmbeddingPackId),
      ]);
      await modelsLoaded(c);
      await c.read(localModelsProvider.notifier).refresh();
      return c.read(cloudAiLockProvider);
    }

    const keyed = SettingsState(apiKeys: {ApiProvider.gemini: 'g'});
    expect(await lock(AiPlace.phone, const SettingsState()), CloudAiLock.phoneOnly, reason: 'the mode, not the key');
    expect(await lock(AiPlace.phone, keyed), CloudAiLock.phoneOnly);
    expect(await lock(AiPlace.both, const SettingsState()), CloudAiLock.needsKey);
    expect(await lock(AiPlace.both, keyed), CloudAiLock.open);
    expect(await lock(AiPlace.cloud, const SettingsState()), CloudAiLock.open);
  });

  test('no place saved yet: worked out from the speech pick (only a phone pick means phone AI)', () async {
    expect(await loadAiPlace(), AiPlace.cloud);
    SharedPreferences.setMockInitialValues({PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal});
    expect(await loadAiPlace(), AiPlace.phone);
    FlutterSecureStorage.setMockInitialValues({'gemini_api_key': 'g'});
    expect(await loadAiPlace(), AiPlace.both);
    SharedPreferences.setMockInitialValues({PrefKeys.aiPlace: 'phone'});
    expect(await loadAiPlace(), AiPlace.phone);
  });

  test('the notifier starts from the place read before the first frame', () async {
    SharedPreferences.setMockInitialValues({PrefKeys.aiPlace: 'both'});
    final c = ProviderContainer(overrides: [primedAiPlaceProvider.overrideWithValue(AiPlace.both)]);
    addTearDown(c.dispose);
    expect(c.read(aiPlaceProvider), AiPlace.both);
  });
}
