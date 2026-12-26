// A custom model at an OpenAI-compatible address saved under a plain id that
// holo has built in since: it moves to its own id with every pick on it, so
// the built-in runs at its own provider and nothing changes address. And a
// deleted custom model is never replaced by a built-in with a similar name.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/backup/services/settings_transfer.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/platform_mocks.dart';

const _url = 'https://api.groq.com/openai/v1';
const _taken = AppConstants.anthropicOpus;
const _mine = CustomModel(
  id: _taken,
  displayName: 'Mine',
  inputPricePerMillion: 1,
  outputPricePerMillion: 2,
  provider: 'openai_compatible',
  baseUrl: _url,
);
final _moved = CustomModel.namespacedId(_url, _taken);
final _saved = [jsonEncode(_mine.toJson())];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => CustomModelStore.setForTest(const []));

  Future<SettingsState> settings() {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    return c.read(settingsProvider.future);
  }

  void expectMoved() {
    final m = CustomModelStore.byId(_moved)!;
    expect((m.modelId, m.baseUrl), (_taken, _url), reason: 'the same model name at the same address');
    expect(CustomModelStore.byId(_taken), isNull);
    expect(ApiPricing.knownProvider(_taken), ApiProvider.anthropic.name);
  }

  test('the model and every pick on it move; a second load changes nothing', () async {
    mockStorage(prefs: {
      PrefKeys.customModels: _saved,
      for (final key in PrefKeys.textModelPicks) key: _taken,
    });
    final prefs = await SharedPreferences.getInstance();
    for (var i = 0; i < 2; i++) {
      await CustomModelStore.load();
      expectMoved();
      for (final key in PrefKeys.textModelPicks) {
        expect(prefs.getString(key), _moved, reason: key);
      }
    }
    expect((await settings()).defaultChatModel, _moved);
  });

  test('a default on the older built-in becomes the new built-in, not the custom model', () async {
    mockStorage(prefs: {
      PrefKeys.customModels: _saved,
      PrefKeys.defaultChatModel: 'claude-opus-5-5',
      PrefKeys.defaultSummaryModel: _taken,
    });
    await CustomModelStore.load();
    final s = await settings();
    expect(s.defaultChatModel, _taken);
    expect(s.defaultSummaryModel, _moved);
    expectMoved();
  });

  test('closed half-way (some picks moved, the list not): the next load ends it', () async {
    mockStorage(prefs: {
      PrefKeys.customModels: _saved,
      PrefKeys.defaultChatModel: _moved,
      PrefKeys.defaultSummaryModel: _taken,
    });
    await CustomModelStore.load();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.defaultChatModel), _moved);
    expect(prefs.getString(PrefKeys.defaultSummaryModel), _moved);
    expectMoved();
  });

  test('other custom models keep their ids', () async {
    const other = CustomModel(
        id: 'my-llama', displayName: 'L', inputPricePerMillion: 0, outputPricePerMillion: 0, provider: 'openai_compatible', baseUrl: _url);
    mockStorage(prefs: {
      PrefKeys.customModels: [jsonEncode(other.toJson())],
      PrefKeys.defaultChatModel: 'my-llama',
    });
    await CustomModelStore.load();
    expect(CustomModelStore.byId('my-llama'), isNotNull);
    expect((await settings()).defaultChatModel, 'my-llama');
  });

  test('a settings file: its picks move with its model; this phone’s pick on the built-in stays', () async {
    mockStorage(prefs: {
      PrefKeys.defaultChatModel: _taken,
      PrefKeys.defaultSummaryModel: 'gpt-6-luna',
    });
    await CustomModelStore.load();
    await SettingsTransfer().applySettingsMap({
      'version': 1,
      PrefKeys.customModels: _saved,
      PrefKeys.defaultSummaryModel: _taken,
    });
    await CustomModelStore.load();
    final s = await settings();
    expect(s.defaultChatModel, _taken);
    expect(s.defaultSummaryModel, _moved);
    expectMoved();
  });

  test('a deleted custom model with an OpenAI-like name goes to the fallback, never to OpenAI’s model', () async {
    for (final deleted in ['gpt-oss-120b', 'gpt-4.1-mine']) {
      expect(AppConstants.replacementModelId(deleted, 'fallback'), 'fallback');
      mockStorage(prefs: {PrefKeys.defaultChatModel: deleted});
      expect((await settings()).defaultChatModel, AppConstants.defaultChatModel);

      mockStorage(prefs: {
        PrefKeys.aiPlace: 'cloud',
        PrefKeys.textProvider: 'anthropic',
        PrefKeys.defaultTagModel: AppConstants.tagModelQwen,
        PrefKeys.cloudTagModel: deleted,
      });
      await alignPicksToAiPlace(place: AiPlace.cloud);
      final tags = (await const PrefsAiModelPicks().read()).tags;
      expect(ApiPricing.knownProvider(tags!), ApiProvider.anthropic.name, reason: deleted);
    }
    expect(AppConstants.replacementModelId('gpt-5.6-luna', 'fallback'), 'gpt-6-luna');
  });
}
