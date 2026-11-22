// Guards assets/config/models.json: every key, provider and creature must be
// known, every id unique and priced, every replacement must lead to a model
// that is offered, and every id the code names must still be in the file.
// At runtime a bad entry only falls back (model_catalog.dart), so this test
// is where a typo shows up.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/model_catalog.dart';
import 'package:holo/core/utils/pricing.dart';

List<String> _problems(String json) {
  final problems = <String>[];
  parseModelCatalog(json, problem: problems.add);
  return problems;
}

/// The real file with [from] replaced by [to] (which must occur in it).
String _edit(String json, String from, String to) {
  expect(json, contains(from), reason: 'the test edit no longer applies');
  return json.replaceFirst(from, to);
}

void main() {
  final json = File(modelsAsset).readAsStringSync();

  test('the models file has no problems', () {
    expect(_problems(json), isEmpty);
    final c = parseModelCatalog(json);
    expect(c.textModels, isNotEmpty);
    expect(c.speechModels, isNotEmpty);
  });

  test('every id the code names is in the file, and the defaults are offered', () {
    final c = modelCatalog;
    final text = {for (final m in c.textModels) m.id};
    final speech = {for (final m in c.speechModels) m.id};
    final all = {
      ...text,
      ...speech,
      for (final m in [...c.fallbackModels, ...c.retiredModels]) m.id,
      ...c.transcriptionPricing.keys,
    };
    for (final id in [
      AppConstants.geminiCarbon,
      AppConstants.geminiPro,
      AppConstants.geminiHydrogen,
      AppConstants.geminiFlash,
      AppConstants.geminiFlashLite,
      AppConstants.geminiFlashLite31,
      AppConstants.openRouterMistralLarge,
      AppConstants.openRouterDeepSeek,
      AppConstants.metaMuseEmber,
      AppConstants.anthropicFable,
      AppConstants.anthropicOpus,
      AppConstants.anthropicSonnet,
      AppConstants.anthropicHaiku,
      AppConstants.bedrockFable,
      AppConstants.openAiTextModel,
      AppConstants.transcriptionModel,
    ]) {
      expect(all, contains(id), reason: '$id is named in constants.dart but not in $modelsAsset');
    }
    for (final id in [
      AppConstants.defaultChatModel,
      AppConstants.defaultSummaryModel,
      AppConstants.defaultTagModel,
      AppConstants.openAiTextModel,
      for (final p in ApiProvider.values)
        if (p.defaultTextModel != null) p.defaultTextModel!,
    ]) {
      expect(text, contains(id), reason: 'default text model $id is not in textModels');
    }
    for (final id in [
      AppConstants.defaultTranscriptionModel,
      AppConstants.transcriptionModelDiarize,
      AppConstants.transcriptionModelGemini,
      AppConstants.transcriptionModelMuse,
      AppConstants.transcriptionModelDeepgram,
      for (final p in ApiProvider.values)
        if (p.defaultSpeechModel != null) p.defaultSpeechModel!,
    ]) {
      expect(speech, contains(id), reason: 'default speech model $id is not in speechModels');
    }
  });

  test('every offered model has a price the app can find', () {
    for (final m in AppConstants.availableModels) {
      expect(ApiPricing.chatRates(m.id), isNotNull, reason: m.id);
      expect(ApiPricing.knownProvider(m.id), m.provider, reason: m.id);
    }
    for (final m in AppConstants.transcriptionModels) {
      expect(ApiPricing.transcriptionPricing[m.id], isNotNull, reason: m.id);
    }
  });

  test('the how-to lists every provider, creature, list and key', () {
    final readme = File('assets/config/README.md').readAsStringSync();
    final words = RegExp(r'[\w-]+').allMatches(readme).map((m) => m[0]).toSet();
    for (final name in [
      ...catalogProviders,
      ...catalogCreatures.keys,
      ...costEstimateKeys,
      'textModels',
      'speechModels',
      'fallbackModels',
      'retiredModels',
      'unlistedModels',
      'unknownSpeechModelPerMinute',
      'replacements',
      'replacementPrefixes',
      'creatureRules',
      'priceChanges',
      'perMinute',
      'notice',
      'maxInputTokens',
      'note',
      'cache',
      'automatic',
      ...cachePricedProviders,
    ]) {
      expect(words, contains(name), reason: 'assets/config/README.md does not mention "$name"');
    }
  });

  group('a bad entry is named', () {
    final cases = {
      'an unknown top-level key': ('"costEstimates"', '"extra": 1, "costEstimates"'),
      'an unknown model key': ('"name": "GPT-6 Astra",', '"name": "GPT-6 Astra", "label": "x",'),
      'an input limit that is not a whole number above 0': ('"maxInputTokens": 922000,', '"maxInputTokens": 0,'),
      'an unknown provider': ('"provider": "openai",\n      "description": "Deepest', '"provider": "open-ai",\n      "description": "Deepest'),
      'an unknown creature': ('"creature": "dragon"', '"creature": "dragn"'),
      'a duplicate id': ('"id": "gpt-6.1-sol"', '"id": "gpt-6-astra"'),
      'a listed model with no price': ('      "price": {"input": 1.50, "output": 7.50},\n', ''),
      'a speech model with no perMinute': ('"perMinute": 0.0052,', ''),
      'a negative price': ('{"input": 0.30, "output": 2.50}', '{"input": -0.30, "output": 2.50}'),
      'a price given as text': ('{"input": 0.30, "output": 2.50}', '{"input": "0.30", "output": 2.50}'),
      'a token price on a speech-only provider': ('"perMinute": 0.003,', '"price": {"input": 1, "output": 1},'),
      'a missing description': ('"description": "Fast and low cost",', ''),
      'a bad price-change date': ('"from": "2027-01-01"', '"from": "2027-13-01"'),
      'price changes out of order': (
        '[{"from": "2027-01-01", "input": 1.50, "output": 7.50}]',
        '[{"from": "2027-01-01", "input": 1.50, "output": 7.50}, {"from": "2026-12-01", "input": 1, "output": 1}]'
      ),
      'a replacement to an unknown id': ('"claude-fable-5-1": "claude-fable-5-2"', '"claude-fable-5-1": "claude-fable-9"'),
      'a replacement to a retired id': ('"gpt-5.6-terra": "gpt-6.1-terra"', '"gpt-5.6-terra": "claude-fable-5-1"'),
      'a replacement of an offered id': ('"gpt-5.6-terra": "gpt-6.1-terra"', '"gpt-6-astra": "gpt-6.1-terra"'),
      'a prefix replacement to an unknown id': ('"to": "gpt-6-luna"', '"to": "gpt-9"'),
      'a bad creature pattern': ('"pattern": "deepseek|', '"pattern": "(deepseek|'),
      'a creature rule with an unknown creature': ('"creature": "owl"}', '"creature": "eagle"}'),
      'a missing cost estimate': ('"tagOutputTokens": 25,', ''),
      'a cache "automatic" that is not true or false': ('"read": 0.40, "automatic": true}', '"read": 0.40, "automatic": "yes"}'),
      'an unknown cache key': ('"read": 0.40, "automatic": true}', '"read": 0.40, "ttl": "30m"}'),
      'cache rates on a provider holo reads no cache tokens from': (
        '"price": {"input": 3.00, "output": 15.00},\n',
        '"price": {"input": 3.00, "output": 15.00},\n      "cache": {"write": 3.00, "read": 0.15},\n'
      ),
      'a cost estimate that is not a whole number': ('"tagOutputTokens": 25', '"tagOutputTokens": 25.5'),
    };
    cases.forEach((name, edit) {
      test(name, () => expect(_problems(_edit(json, edit.$1, edit.$2)), isNotEmpty));
    });
  });

  test('a bad entry falls back instead of crashing', () {
    const bad = '{"textModels": ['
        '{"id": "a", "name": "A", "provider": "nope", "description": "d", "creature": "fox", "price": {"input": 1, "output": 1}},'
        '{"id": "b", "name": "B", "provider": "openai", "description": "d", "creature": "nope", "price": {"input": "x", "output": 1}},'
        '{"id": "b", "name": "B2", "provider": "openai"},'
        '7],'
        '"replacements": {"old": "missing"}, "replacementPrefixes": [{"prefix": "o", "to": "b"}],'
        '"creatureRules": [{"pattern": "(", "creature": "fox"}, {"pattern": "b", "creature": "owl"}]}';
    final problems = <String>[];
    final c = parseModelCatalog(bad, problem: problems.add);
    expect([for (final m in c.textModels) m.id], ['b'], reason: 'an unknown provider or a duplicate id is left out');
    final b = c.textModels.single;
    expect(b.creature, isNull, reason: 'an unknown creature falls back to the name rules');
    expect(c.tokenPricingFor('openai'), isEmpty, reason: 'a bad price is no price');
    expect(c.replacements, isEmpty, reason: 'a replacement to an unknown id is dropped');
    expect(c.replacementPrefixes, [('o', 'b')]);
    expect(c.creatureRules.single.$2, ModelCreature.owl, reason: 'a bad pattern is skipped');
    expect(c.costEstimates.values.toSet(), {0}, reason: 'missing estimates are 0');
    expect(problems, isNotEmpty);
  });

  test('a broken file keeps the catalog as it was', () {
    final before = modelCatalog;
    readModelCatalog('{ not json');
    expect(modelCatalog, same(before));
    readModelCatalog('[]');
    expect(modelCatalog, same(before));
  });
}
