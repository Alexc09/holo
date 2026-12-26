// T1: settings export / import (Settings › Export and settings.json inside a
// full backup), stale model-id remapping, and what SettingsNotifier fixes up
// on load.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';

/// Every pref that must stay on this install: consent, device-local search
/// history, key health, the onboarding flag, and v1-era keys in prefs.
const _neverExported = <String, Object>{
  PrefKeys.dataUseConsent: true,
  PrefKeys.dataUseConsentAt: '2026-11-07T10:00:00.000',
  PrefKeys.recentSearches: ['budget'],
  'key_status_openai': '{"kind":"invalid"}',
  'key_status_bedrock': '{"kind":"wrongRegion"}',
  'key_status_meta': '{"kind":"invalid"}',
  'key_status_gemini': '{"kind":"invalid"}',
  'key_status_openrouter': '{"kind":"invalid"}',
  PrefKeys.onboardingComplete: true,
  'openai_api_key': 'sk-legacy-in-prefs',
  'bedrock_api_key': 'ABSK-legacy',
};

String _customModel(String id) => jsonEncode({'id': id, 'name': 'Mine', 'input': 1.0, 'output': 2.0});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = BackupService();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('settings export', () {
    test('never contains API keys, consent, key health, search history or the onboarding flag', () async {
      SharedPreferences.setMockInitialValues({..._neverExported, PrefKeys.autoTranscribe: true});
      FlutterSecureStorage.setMockInitialValues({
        'openai_api_key': 'sk-secret',
        'bedrock_api_key': 'ABSK-secret',
        'meta_api_key': 'meta-secret',
        'gemini_api_key': 'AIza-secret',
        'openrouter_api_key': 'sk-or-secret',
      });

      final map = await service.buildSettingsMap();
      final json = jsonEncode(map);
      for (final key in _neverExported.keys) {
        expect(map.containsKey(key), isFalse, reason: '$key must not be exported');
      }
      for (final secret in ['sk-secret', 'ABSK-secret', 'meta-secret', 'AIza-secret', 'sk-or-secret', 'sk-legacy', 'ABSK-legacy', 'budget']) {
        expect(json.contains(secret), isFalse, reason: '"$secret" leaked into the export');
      }
      expect(json.toLowerCase().contains('api_key'), isFalse);
      expect(map['auto_transcribe'], isTrue);
    });

    test('a fresh install exports every known key with its default and a version', () async {
      final map = await service.buildSettingsMap();
      expect(map['version'], 1);
      expect(DateTime.tryParse(map['exported_at'] as String), isNotNull);
      expect(map, containsPair('bedrock_region', 'ap-southeast-1'));
      expect(map, containsPair('default_chat_model', AppConstants.defaultChatModel));
      expect(map, containsPair('default_transcription_model', AppConstants.defaultTranscriptionModel));
      expect(map, containsPair('auto_tag', true));
      expect(map, containsPair('auto_summary', false));
      expect(map, containsPair('max_concurrent_chunks', 15));
      expect(map, containsPair('sort_order', 'newest'));
      expect(map, containsPair('custom_folders', <String>[]));
      expect(map, containsPair('folder_last_used', '{}'));
      expect(map, containsPair('reduce_transparency', false));
    });

    test('the redesign keys (N32) are carried', () async {
      SharedPreferences.setMockInitialValues({
        PrefKeys.customFolders: ['Study'],
        PrefKeys.folderOrder: ['Study'],
        PrefKeys.sortOrder: 'longest',
        PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelMuse,
        PrefKeys.reduceTransparency: true,
        PrefKeys.autoSummary: true,
        PrefKeys.folderLastUsed: '{"Study":1}',
      });
      final map = await service.buildSettingsMap();
      expect(map['custom_folders'], ['Study']);
      expect(map['folder_order'], ['Study']);
      expect(map['sort_order'], 'longest');
      expect(map['default_transcription_model'], AppConstants.transcriptionModelMuse);
      expect(map['reduce_transparency'], isTrue);
      expect(map['auto_summary'], isTrue);
      expect(map['folder_last_used'], '{"Study":1}');
    });
  });

  group('settings import', () {
    test('round trip: export, wipe, import gives the same settings', () async {
      SharedPreferences.setMockInitialValues({
        PrefKeys.autoTranscribe: true,
        PrefKeys.maxConcurrentChunks: 6,
        PrefKeys.configuredTags: ['work', 'family'],
        PrefKeys.summaryPrompt: 'My prompt {{transcript}}',
        PrefKeys.appThemeMode: 'midnight',
        PrefKeys.customModels: [_customModel('meta.llama-9')],
        PrefKeys.defaultChatModel: 'meta.llama-9',
      });
      final exported = jsonDecode(jsonEncode(await service.buildSettingsMap())) as Map<String, dynamic>;

      SharedPreferences.setMockInitialValues({});
      await service.applySettingsMap(exported);
      final again = await service.buildSettingsMap();
      exported.remove('exported_at');
      again.remove('exported_at');
      expect(again, exported);
    });

    test('ignores consent, keys, key health and unknown fields in the file', () async {
      await service.applySettingsMap({
        'version': 1,
        ..._neverExported,
        'some_future_key': 'x',
        'auto_tag': false,
      });
      final prefs = await SharedPreferences.getInstance();
      for (final key in [..._neverExported.keys, 'some_future_key']) {
        expect(prefs.containsKey(key), isFalse, reason: '$key must not be imported');
      }
      expect(prefs.getBool('auto_tag'), isFalse);
    });

    test('a file from a newer app version is refused and nothing is written', () async {
      await expectLater(
        service.applySettingsMap({'version': 2, 'auto_tag': false}),
        throwsA(predicate((e) => e.toString().contains('newer version'))),
      );
      expect((await SharedPreferences.getInstance()).containsKey('auto_tag'), isFalse);
    });

    test('a file with no version (v1-era) still imports', () async {
      await service.applySettingsMap({'auto_transcribe': true});
      expect((await SharedPreferences.getInstance()).getBool('auto_transcribe'), isTrue);
    });

    test('retired default model ids are remapped; ids of custom models in the same file are kept', () async {
      await service.applySettingsMap({
        'version': 1,
        'default_chat_model': 'gpt-5.6-terra',
        'default_summary_model': 'global.anthropic.claude-opus-4-6',
        'default_tag_model': 'meta.llama-9',
        'custom_models': [_customModel('meta.llama-9')],
      });
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('default_chat_model'), 'gpt-6.1-terra');
      expect(prefs.getString('default_summary_model'), 'global.anthropic.claude-opus-5-5');
      expect(prefs.getString('default_tag_model'), 'meta.llama-9');
    });

    test('an unknown model id falls back to that job\'s default', () async {
      await service.applySettingsMap({
        'default_chat_model': 'gpt-4o-mini',
        'default_tag_model': 'not-a-model',
        'custom_models': ['{bad json'],
      });
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('default_chat_model'), AppConstants.openAiTextModel, reason: 'a retired OpenAI id stays on OpenAI');
      expect(prefs.getString('default_tag_model'), AppConstants.defaultTagModel);
    });

    // A hand-edited file: one non-text list entry must not crash the import
    // half-way (keys before it already written, keys after it lost).
    test('a list with a non-text entry does not abort the import half-way', () async {
      await expectLater(
        service.applySettingsMap({
          'default_chat_model': AppConstants.defaultChatModel,
          'configured_tags': ['work', 42],
          'auto_tag': false,
          'sort_order': 'oldest',
        }),
        completes,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('auto_tag'), isFalse);
      expect(prefs.getString('sort_order'), 'oldest');
    });
  });

  group('a settings file with values holo can\'t use', () {
    test('a Bedrock region holo doesn\'t offer is skipped: this phone keeps its own', () async {
      SharedPreferences.setMockInitialValues({'bedrock_region': 'eu-west-1'});
      final prefs = await SharedPreferences.getInstance();
      for (final bad in ['evil.example/x', 'eu-central-1', '', 7]) {
        await service.applySettingsMap({'bedrock_region': bad, 'sort_order': 'oldest'});
        expect(prefs.get('bedrock_region'), 'eu-west-1', reason: '$bad');
      }
      expect(prefs.getString('sort_order'), 'oldest');
      await service.applySettingsMap({'bedrock_region': 'us-west-2'});
      expect(prefs.getString('bedrock_region'), 'us-west-2');
    });

    test('values of the wrong type are skipped, the good ones around them applied', () async {
      const kept = <String, Object>{
        'default_chat_model': 'gemini-kept',
        'auto_tag': true,
        'custom_models': <String>[],
        'max_concurrent_chunks': 4,
        'summary_prompt': 'Mine',
        'custom_folders': ['Work'],
      };
      SharedPreferences.setMockInitialValues(kept);
      await service.applySettingsMap({
        'default_chat_model': 5,
        'auto_transcribe': true,
        'auto_tag': 'no',
        'custom_models': 'not a list',
        'max_concurrent_chunks': 2.5,
        'summary_prompt': ['x'],
        'custom_folders': {'a': 1},
        'tag_prompt': null,
        'sort_order': 'oldest',
      });
      final prefs = await SharedPreferences.getInstance();
      for (final MapEntry(:key, :value) in kept.entries) {
        expect(prefs.get(key), value, reason: key);
      }
      expect(prefs.containsKey('tag_prompt'), isFalse);
      expect(prefs.getBool('auto_transcribe'), isTrue);
      expect(prefs.getString('sort_order'), 'oldest');
    });
  });

  group('custom models saved in a form holo can\'t read', () {
    test('not a list: none, and the saved value stays', () async {
      CustomModelStore.setForTest([CustomModel.fromJson(jsonDecode(_customModel('old')) as Map<String, dynamic>)!]);
      SharedPreferences.setMockInitialValues({PrefKeys.customModels: 'not a list'});
      await CustomModelStore.loadAtStart();
      expect(CustomModelStore.models, isEmpty);
      expect((await SharedPreferences.getInstance()).get(PrefKeys.customModels), 'not a list');
    });

    test('any other error at the start: none, and the app goes on', () async {
      // A model whose id is built in now moves, with the picks on it: one of
      // those picks is a number.
      final taken = AppConstants.defaultChatModel;
      final entry = jsonEncode({'id': taken, 'provider': 'openai_compatible', 'base_url': 'https://a.example/v1'});
      SharedPreferences.setMockInitialValues({
        PrefKeys.customModels: [entry],
        for (final key in PrefKeys.textModelPicks) key: 5,
      });
      await expectLater(CustomModelStore.load(), throwsA(anything));
      await CustomModelStore.loadAtStart();
      expect(CustomModelStore.models, isEmpty);
      expect((await SharedPreferences.getInstance()).getStringList(PrefKeys.customModels), [entry]);
    });

    test('main() starts, and reloads on iPhone, through it', () {
      final main = File('lib/main.dart').readAsStringSync();
      expect('await CustomModelStore.loadAtStart();'.allMatches(main).length, 2);
      expect(main, isNot(contains('CustomModelStore.load()')));
    });
  });

  group('AppConstants.replacementModelId', () {
    test('maps each retired family to its successor, else the fallback', () {
      expect(AppConstants.replacementModelId('gpt-5.6-terra', 'fb'), 'gpt-6.1-terra');
      expect(AppConstants.replacementModelId('global.anthropic.claude-opus-4-6', 'fb'),
          'global.anthropic.claude-opus-5-5');
      expect(AppConstants.replacementModelId('global.anthropic.claude-sonnet-4-6', 'fb'),
          'global.anthropic.claude-sonnet-5-6');
      // 1.1.2: a retired OpenAI model stays with OpenAI (the user's key), not
      // the Gemini default.
      for (final old in ['gpt-5.6-luna', 'gpt-5-nano', 'gpt-5.4', 'gpt-4o-mini']) {
        expect(AppConstants.replacementModelId(old, 'fb'), AppConstants.openAiTextModel, reason: old);
      }
      expect(AppConstants.replacementModelId('anything', 'fb'), 'fb');
    });

    test('every replacement it can return is a real built-in model', () {
      final ids = AppConstants.availableModels.map((m) => m.id).toSet();
      for (final old in ['gpt-5.6-terra', 'global.anthropic.claude-opus-4-6', 'global.anthropic.claude-sonnet-4-6']) {
        expect(ids, contains(AppConstants.replacementModelId(old, 'fb')));
      }
      for (final d in [AppConstants.defaultChatModel, AppConstants.defaultSummaryModel, AppConstants.defaultTagModel]) {
        expect(ids, contains(d));
      }
    });
  });

  group('SettingsNotifier.loadSettings', () {
    Future<SettingsState> load() async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      return c.read(settingsProvider.future);
    }

    test('a fresh install gets the defaults and persists both prompts (so they export)', () async {
      final s = await load();
      expect(s.defaultChatModel, AppConstants.defaultChatModel);
      expect(s.defaultTranscriptionModel, AppConstants.defaultTranscriptionModel);
      expect(s.bedrockRegion, 'ap-southeast-1');
      expect(s.autoTag, isTrue);
      expect(s.autoSummary, isFalse);
      expect(s.maxConcurrentChunks, 15);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.summaryPrompt), SettingsState.defaultSummaryPrompt);
      expect(prefs.getString(PrefKeys.tagPrompt), SettingsState.defaultTagPrompt);
    });

    test('stale model ids are remapped and saved; custom model ids are kept', () async {
      SharedPreferences.setMockInitialValues({
        PrefKeys.defaultChatModel: 'gpt-5.6-terra',
        PrefKeys.defaultSummaryModel: 'gpt-4o',
        PrefKeys.defaultTagModel: 'meta.llama-9',
        PrefKeys.customModels: [_customModel('meta.llama-9')],
      });
      final s = await load();
      expect(s.defaultChatModel, 'gpt-6.1-terra');
      expect(s.defaultSummaryModel, AppConstants.openAiTextModel, reason: 'a retired OpenAI id stays on OpenAI');
      expect(s.defaultTagModel, 'meta.llama-9');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.defaultChatModel), 'gpt-6.1-terra');
      expect(CustomModelStore.models.map((m) => m.id), ['meta.llama-9']);
    });

    test('an unknown transcription model falls back to the default', () async {
      SharedPreferences.setMockInitialValues({PrefKeys.defaultTranscriptionModel: 'whisper-1'});
      expect((await load()).defaultTranscriptionModel, AppConstants.defaultTranscriptionModel);
      SharedPreferences.setMockInitialValues({PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelMuse});
      expect((await load()).defaultTranscriptionModel, AppConstants.transcriptionModelMuse);
    });

    test('the v1 auto-saved summary prompt is upgraded; a prompt the user wrote is kept', () async {
      SharedPreferences.setMockInitialValues({PrefKeys.summaryPrompt: SettingsState.legacyDefaultSummaryPrompt});
      expect((await load()).summaryPrompt, SettingsState.defaultSummaryPrompt);

      SharedPreferences.setMockInitialValues({PrefKeys.summaryPrompt: 'Mine: {{transcript}}'});
      expect((await load()).summaryPrompt, 'Mine: {{transcript}}');
    });

    test('v1 API keys in plain prefs move to secure storage and leave prefs', () async {
      SharedPreferences.setMockInitialValues({'openai_api_key': 'sk-old', 'bedrock_api_key': 'ABSK-old'});
      final s = await load();
      expect(s.apiKeyFor(ApiProvider.openai), 'sk-old');
      expect(s.apiKeyFor(ApiProvider.bedrock), 'ABSK-old');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('openai_api_key'), isFalse);
      expect(prefs.containsKey('bedrock_api_key'), isFalse);
      expect(await secureStorage.read(key: 'openai_api_key'), 'sk-old');
    });

    test('a key already in secure storage wins over a leftover prefs copy', () async {
      SharedPreferences.setMockInitialValues({'openai_api_key': 'sk-old'});
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-new'});
      expect((await load()).apiKeyFor(ApiProvider.openai), 'sk-new');
    });
  });
}
