// 1.1.2: OpenAI's transcription models (whisper-1, gpt-4o-transcribe,
// gpt-4o-mini-transcribe, gpt-4o-transcribe-diarize) shut down on 2027-02-26.
// Gemini becomes the default for everything (one key) and the first-listed
// speech-to-text provider; OpenAI stays selectable, its transcription marked
// "Ends Feb 2027". Existing users on the old OpenAI defaults with only an
// OpenAI key are not switched.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/widgets/model_select.dart';

Future<SettingsState> _load({Map<String, Object> prefs = const {}, Map<String, String> keys = const {}}) async {
  SharedPreferences.setMockInitialValues(prefs);
  FlutterSecureStorage.setMockInitialValues(keys);
  final c = ProviderContainer();
  addTearDown(c.dispose);
  return c.read(settingsProvider.future);
}

Future<String?> _savedModel() async =>
    (await SharedPreferences.getInstance()).getString(PrefKeys.defaultTranscriptionModel);

void main() {
  group('defaults', () {
    test('Gemini is the default and listed first; OpenAI is marked "Ends Feb 2027"', () {
      expect(AppConstants.defaultTranscriptionModel, AppConstants.transcriptionModelGeminiTranscribe1);
      expect(AppConstants.transcriptionModels.map((m) => m.provider).toList(), ['gemini', 'gemini', 'openai', 'meta', 'deepgram']);
      final openai = AppConstants.transcriptionModels.firstWhere((m) => m.provider == 'openai');
      expect(openai.notice, 'Ends Feb 2027');
      expect(AppConstants.transcriptionModels.where((m) => m.notice != null), [openai]);
      // Picking a provider still gives that provider's model.
      expect(AppConstants.defaultTranscriptionModelFor(ApiProvider.openai), AppConstants.transcriptionModelDiarize);
      expect(AppConstants.defaultTranscriptionModelFor(ApiProvider.gemini), AppConstants.transcriptionModelGeminiTranscribe1);
      expect(AppConstants.defaultTranscriptionModelFor(ApiProvider.meta), AppConstants.transcriptionModelMuse);
      expect(AppConstants.defaultTranscriptionModelFor(ApiProvider.deepgram), AppConstants.transcriptionModelDeepgram);
      expect(AppConstants.defaultTranscriptionModelFor(ApiProvider.anthropic), AppConstants.transcriptionModelGeminiTranscribe1);
      // The phone has no default of its own: cloud stays the default (1.1.8).
      expect(AppConstants.defaultTranscriptionModelFor(ApiProvider.local), AppConstants.transcriptionModelGeminiTranscribe1);
      // Text: Gemini 3.5 Flash-Lite for new installs; OpenAI's pick is still Luna.
      for (final id in [AppConstants.defaultChatModel, AppConstants.defaultSummaryModel, AppConstants.defaultTagModel]) {
        expect(id, AppConstants.geminiFlashLite);
      }
      expect(AppConstants.defaultTextModelFor(ApiProvider.openai), 'gpt-6-luna');
      expect(AppConstants.defaultTextModelFor(ApiProvider.gemini), AppConstants.geminiFlashLite);
    });

    test('the speech menu lists Gemini · OpenAI · Meta · Deepgram; text menus keep their order', () {
      final speech = modelSelectItems(AppConstants.transcriptionModels, groups: kSpeechModelGroups);
      expect(speech.map((i) => i.group).toList(), ['Gemini', 'Gemini', 'OpenAI', 'Meta', 'Deepgram']);
      final text = modelSelectItems(AppConstants.availableModels);
      expect(text.first.group, 'OpenAI');
    });

    test('OpenAI\'s line leads with the notice, after "Needs a key" (same pattern)', () {
      final openai = AppConstants.transcriptionModels.firstWhere((m) => m.provider == 'openai');
      final gemini = AppConstants.transcriptionModels.firstWhere((m) => m.provider == 'gemini');
      expect(modelSubLine(openai), 'Ends Feb 2027 · ${openai.strengthLabel}');
      expect(modelSubLine(openai, needsKey: true), 'Needs a key · Ends Feb 2027 · ${openai.strengthLabel}');
      expect(modelSubLine(gemini), gemini.strengthLabel);
      final items = modelSelectItems(AppConstants.transcriptionModels,
          groups: kSpeechModelGroups, needsKey: (m) => m.apiProvider != ApiProvider.gemini && m.apiProvider.needsKey);
      expect({for (final i in items) i.value.id: i.sub}, {
        AppConstants.transcriptionModelGemini: gemini.strengthLabel,
        'gemini-transcribe-1': 'Newest · low cost',
        AppConstants.transcriptionModelDiarize: 'Needs a key · Ends Feb 2027 · ${openai.strengthLabel}',
        AppConstants.transcriptionModelMuse: 'Needs a key · Cheapest · quick drafts',
        AppConstants.transcriptionModelDeepgram: 'Needs a key · Handles mixed languages',
      });
      // The phone's model never needs a key (it is in no menu yet).
      final phone = AppConstants.phoneModels.firstWhere((m) => m.id == AppConstants.transcriptionModelLocal);
      expect(
        modelSelectItems([phone], needsKey: (m) => m.apiProvider != ApiProvider.gemini && m.apiProvider.needsKey).single.sub,
        'Free · offline · Mandarin and English',
      );
    });
  });

  group('existing installs are not switched', () {
    test('never picked + only an OpenAI key: stays on GPT-4o Transcribe, saved', () async {
      final s = await _load(keys: {'openai_api_key': 'sk-test-0000000000000000'});
      expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelDiarize);
      expect(s.voiceProvider, ApiProvider.openai);
      expect(await _savedModel(), AppConstants.transcriptionModelDiarize);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.voiceProvider), 'openai');
      // Summaries, chat and tags stay on GPT-6 Luna too.
      expect((s.defaultChatModel, s.defaultSummaryModel, s.defaultTagModel), ('gpt-6-luna', 'gpt-6-luna', 'gpt-6-luna'));
      expect(s.textProvider, ApiProvider.openai);
      expect(prefs.getString(PrefKeys.defaultChatModel), 'gpt-6-luna');
      expect(prefs.getString(PrefKeys.textProvider), 'openai');
    });

    test('once kept on OpenAI, adding a Gemini key later does not switch them', () async {
      await _load(keys: {'openai_api_key': 'sk-test-0000000000000000'});
      final prefs = await SharedPreferences.getInstance();
      final saved = {for (final k in prefs.getKeys()) k: prefs.get(k)!};
      final s = await _load(prefs: saved, keys: {
        'openai_api_key': 'sk-test-0000000000000000',
        'gemini_api_key': 'AIzaTEST000000000000000000000000000000',
      });
      expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelDiarize);
      expect(s.defaultChatModel, 'gpt-6-luna');
    });

    test('a text model they picked is kept (OpenAI-only key, Claude picked)', () async {
      final s = await _load(
        prefs: {PrefKeys.defaultChatModel: AppConstants.anthropicHaiku},
        keys: {'openai_api_key': 'sk-test-0000000000000000'},
      );
      expect(s.defaultChatModel, AppConstants.anthropicHaiku);
      expect(s.textProvider, ApiProvider.anthropic);
      expect(s.defaultSummaryModel, 'gpt-6-luna');
    });

    // Q1 (lead, 2026-11-12): anyone already using holo keeps what they used,
    // even with a Gemini key as well. "Already using" = onboarding was done
    // before the first 1.1.2 launch (PrefKeys.installedBefore112).
    test('in use before 1.1.2, never picked, OpenAI AND Gemini keys: stays on OpenAI, saved', () async {
      const both = {
        'openai_api_key': 'sk-test-0000000000000000',
        'gemini_api_key': 'AIzaTEST000000000000000000000000000000',
      };
      final s = await _load(prefs: {PrefKeys.installedBefore112: true, PrefKeys.onboardingComplete: true}, keys: both);
      expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelDiarize);
      expect((s.defaultChatModel, s.defaultSummaryModel, s.defaultTagModel), ('gpt-6-luna', 'gpt-6-luna', 'gpt-6-luna'));
      expect((s.voiceProvider, s.textProvider), (ApiProvider.openai, ApiProvider.openai));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.defaultTranscriptionModel), AppConstants.transcriptionModelDiarize);
      expect(prefs.getString(PrefKeys.defaultTagModel), 'gpt-6-luna');
    });

    test('in use before 1.1.2 with no OpenAI key: nothing is pinned (Gemini defaults)', () async {
      final s = await _load(
        prefs: {PrefKeys.installedBefore112: true, PrefKeys.onboardingComplete: true},
        keys: {'gemini_api_key': 'AIzaTEST000000000000000000000000000000'},
      );
      expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelGeminiTranscribe1);
      expect(s.defaultChatModel, AppConstants.geminiFlashLite);
      expect(await _savedModel(), isNull);
    });

    test('the "in use before 1.1.2" mark is written once, at the first launch, and never changed', () async {
      SharedPreferences.setMockInitialValues({PrefKeys.onboardingComplete: true});
      var prefs = await SharedPreferences.getInstance();
      await recordInstalledBefore112(prefs);
      expect(prefs.getBool(PrefKeys.installedBefore112), isTrue, reason: 'an upgrade from 1.1.1');

      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      await recordInstalledBefore112(prefs);
      expect(prefs.getBool(PrefKeys.installedBefore112), isFalse, reason: 'a fresh install');
      await prefs.setBool(PrefKeys.onboardingComplete, true); // finishes onboarding later
      await recordInstalledBefore112(prefs);
      expect(prefs.getBool(PrefKeys.installedBefore112), isFalse, reason: 'still a fresh install');
    });

    test('a model they picked is kept, whatever their keys', () async {
      for (final id in [AppConstants.transcriptionModelDiarize, AppConstants.transcriptionModelMuse]) {
        final s = await _load(
          prefs: {PrefKeys.defaultTranscriptionModel: id},
          keys: {'gemini_api_key': 'AIzaTEST000000000000000000000000000000'},
        );
        expect(s.defaultTranscriptionModel, id);
      }
    });
  });

  group('new installs get Gemini', () {
    test('no keys yet: Gemini, nothing saved', () async {
      final s = await _load();
      expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelGeminiTranscribe1);
      expect(s.voiceProvider, ApiProvider.gemini);
      expect(s.defaultChatModel, AppConstants.geminiFlashLite);
      expect(s.defaultTagModel, AppConstants.geminiFlashLite);
      expect(s.textProvider, ApiProvider.gemini);
      expect(await _savedModel(), isNull);
    });

    test('a Gemini key (with or without OpenAI): Gemini', () async {
      for (final keys in [
        {'gemini_api_key': 'AIzaTEST000000000000000000000000000000'},
        {'gemini_api_key': 'AIzaTEST000000000000000000000000000000', 'openai_api_key': 'sk-test-0000000000000000'},
      ]) {
        // A fresh 1.1.2 install, before and after onboarding.
        for (final prefs in [
          const <String, Object>{},
          {PrefKeys.installedBefore112: false, PrefKeys.onboardingComplete: true},
        ]) {
          final s = await _load(prefs: prefs, keys: keys);
          expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelGeminiTranscribe1, reason: '$keys $prefs');
          expect(s.defaultChatModel, AppConstants.geminiFlashLite, reason: '$keys $prefs');
        }
      }
    });
  });
}
