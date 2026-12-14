// Pins the whole model catalog and every price: each model list with every
// field, the named ids and defaults, every replacement holo makes for a
// stale id, the creature rules, every price table and dated price change,
// and the cost of sample requests through ApiPricing's public functions.
// Written on the old Dart lists before the catalog moved to
// assets/config/models.json, so the file must give exactly the same answers.
// Price maps are pinned sorted by id: code only looks them up.
//
// Regenerate (only for an intended model or price change):
// UPDATE_GOLDENS=1 flutter test test/model_catalog_golden_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/model_catalog.dart' show modelCatalog;
import 'package:holo/core/utils/pricing.dart';

const _golden = 'test/fixtures/model_catalog_golden.json';

Map<String, Object?> _model(AIModel m) => {
      'id': m.id,
      'displayName': m.displayName,
      'provider': m.provider,
      'strength': m.strength,
      'creature': m.creature?.name,
      'notice': m.notice,
      'tier': m.tier,
      'strengthLabel': m.strengthLabel,
      'providerLabel': m.providerLabel,
      'apiProvider': m.apiProvider.id,
      'forModel': ModelCreature.forModel(m).name,
    };

Map<String, Object?> _sorted<V>(Map<String, V> map, Object? Function(V) value) =>
    {for (final k in map.keys.toList()..sort()) k: value(map[k] as V)};

List<double> _pair((double, double) p) => [p.$1, p.$2];

// Every id holo names anywhere, plus ids the remaps and lookups treat specially.
List<String> _ids() => {
      for (final m in AppConstants.availableModels) m.id,
      for (final m in AppConstants.transcriptionModels) m.id,
      for (final m in AppConstants.anthropicFallbackModels) m.id,
      for (final m in AppConstants.retiredModels) m.id,
      ...ApiPricing.transcriptionPricing.keys,
      ...ApiPricing.geminiPricing.keys,
      ...ApiPricing.openrouterPricing.keys,
      ...ApiPricing.openaiPricing.keys,
      ...ApiPricing.anthropicPricing.keys,
      ...ApiPricing.bedrockPricing.keys,
      ...ApiPricing.promptCachePricing.keys,
      AppConstants.transcriptionModel,
      'gpt-5.6-terra',
      'gpt-5.6-luna',
      'gpt-5-nano',
      'gpt-4o',
      'gpt-4o-mini-transcribe',
      'gpt-transcribe',
      'whisper-1',
      'global.anthropic.claude-fable-5-0',
      'global.anthropic.claude-fable-9',
      'global.anthropic.claude-opus-4-6-v1',
      'global.anthropic.claude-opus-5',
      'global.anthropic.claude-sonnet-4-6',
      'global.anthropic.claude-sonnet-5',
      'global.anthropic.claude-haiku-4-5',
      'us.anthropic.claude-sonnet-5-5-v1:0',
      'claude-opus-4-6',
      'claude-haiku-4-5',
      'gemini-2.5-pro',
      'gemini-unknown',
      'nova-3',
      'mistralai/unknown',
      'something-else',
      '',
      for (final m in AppConstants.phoneModels) m.id,
      'this-phone#senseVoice',
    }.toList();

final _dates = [
  DateTime.utc(2026, 11, 13),
  DateTime.utc(2026, 11, 30, 23, 59, 59),
  DateTime.utc(2026, 12, 1),
  DateTime.utc(2026, 12, 31, 23, 59, 59),
  DateTime.utc(2027, 1, 1),
  DateTime.utc(2027, 6, 1),
];

String _capture() {
  final ids = _ids();
  final now = DateTime.utc(2026, 11, 21, 12);
  ApiPricing.now = () => now;
  final data = <String, Object?>{
    'availableModels': [for (final m in AppConstants.availableModels) _model(m)],
    'anthropicFallbackModels': [for (final m in AppConstants.anthropicFallbackModels) _model(m)],
    'retiredModels': [for (final m in AppConstants.retiredModels) _model(m)],
    'transcriptionModels': [for (final m in AppConstants.transcriptionModels) _model(m)],
    'phoneModels': [for (final m in AppConstants.phoneModels) _model(m)],
    'named': {
      'geminiCarbon': AppConstants.geminiCarbon,
      'geminiPro': AppConstants.geminiPro,
      'geminiHydrogen': AppConstants.geminiHydrogen,
      'geminiFlash': AppConstants.geminiFlash,
      'geminiFlashLite': AppConstants.geminiFlashLite,
      'geminiFlashLite31': AppConstants.geminiFlashLite31,
      'geminiFlashLite31Notice': AppConstants.geminiFlashLite31Notice,
      'openRouterMistralLarge': AppConstants.openRouterMistralLarge,
      'openRouterDeepSeek': AppConstants.openRouterDeepSeek,
      'metaMuseEmber': AppConstants.metaMuseEmber,
      'anthropicFable': AppConstants.anthropicFable,
      'anthropicOpus': AppConstants.anthropicOpus,
      'anthropicSonnet': AppConstants.anthropicSonnet,
      'anthropicHaiku': AppConstants.anthropicHaiku,
      'bedrockFable': AppConstants.bedrockFable,
      'openAiTextModel': AppConstants.openAiTextModel,
      'defaultChatModel': AppConstants.defaultChatModel,
      'defaultSummaryModel': AppConstants.defaultSummaryModel,
      'defaultTagModel': AppConstants.defaultTagModel,
      'transcriptionModel': AppConstants.transcriptionModel,
      'transcriptionModelDiarize': AppConstants.transcriptionModelDiarize,
      'transcriptionModelMuse': AppConstants.transcriptionModelMuse,
      'transcriptionModelDeepgram': AppConstants.transcriptionModelDeepgram,
      'transcriptionModelGemini': AppConstants.transcriptionModelGemini,
      'openAiTranscriptionNotice': AppConstants.openAiTranscriptionNotice,
      'defaultTranscriptionModel': AppConstants.defaultTranscriptionModel,
      'transcriptionModelLocal': AppConstants.transcriptionModelLocal,
      'tagModelLocal': AppConstants.tagModelLocal,
      'roughNotesModelLocal': AppConstants.roughNotesModelLocal,
    },
    'defaultsFor': {
      for (final p in ApiProvider.values)
        p.id: {
          'text': AppConstants.defaultTextModelFor(p),
          'tag': AppConstants.defaultTagModelFor(p),
          'transcription': AppConstants.defaultTranscriptionModelFor(p),
        },
    },
    'replacementModelId': {for (final id in ids) id: AppConstants.replacementModelId(id, 'FALLBACK')},
    'creatureForName': {
      for (final name in [
        ...ids,
        'my whisper model',
        'Audio Large',
        'deepseek r1 distill',
        'Some Carbon thing',
        'x flash lite',
        'astra',
        'mistral large',
        'my pro model',
        'sol',
        'terra',
        'llama maverick',
        'hydrogen',
        'ember',
        'haiku',
        'luna',
        'qwen mini',
        'phi small',
        'nano',
        'lite',
        'flash',
        'nothing matches',
        'ASR thing',
        'Speech pro',
      ])
        name: ModelCreature.forName(name).name,
    },
    'transcriptionPerMinute': ApiPricing.transcriptionPerMinute,
    'transcriptionPricing': _sorted(ApiPricing.transcriptionPricing, (v) => v),
    'speechChunkSeconds': _sorted(modelCatalog.speechChunkSeconds, (v) => v),
    'geminiPricing': _sorted(ApiPricing.geminiPricing, _pair),
    'openrouterPricing': _sorted(ApiPricing.openrouterPricing, _pair),
    'openaiPricing': _sorted(ApiPricing.openaiPricing, _pair),
    'anthropicPricing': _sorted(ApiPricing.anthropicPricing, _pair),
    'bedrockPricing': _sorted(ApiPricing.bedrockPricing, _pair),
    'phonePricing': _sorted(ApiPricing.phonePricing, _pair),
    'promptCachePricing': _sorted(ApiPricing.promptCachePricing, _pair),
    'priceChanges': [
      for (final c in ApiPricing.priceChanges)
        {
          'id': c.id,
          'from': c.from.toIso8601String(),
          'isUtc': c.from.isUtc,
          'input': c.input,
          'output': c.output,
          if (c.cache != null) 'cache': _pair(c.cache!),
        },
    ],
    'estimates': {
      'summaryPromptOverheadTokens': ApiPricing.summaryPromptOverheadTokens,
      'summaryBaseOutputTokens': ApiPricing.summaryBaseOutputTokens,
      'tagInputTokens': ApiPricing.tagInputTokens,
      'tagOutputTokens': ApiPricing.tagOutputTokens,
      'estimateTokens': [for (final n in [0, 1, 2, 3, 5, 6, 4001, 12345]) ApiPricing.estimateTokens('x' * n)],
    },
    'perId': {
      for (final id in ids)
        id: {
          'knownProvider': ApiPricing.knownProvider(id),
          'getProvider': ApiPricing.getProvider(id),
          'supportsPromptCache': ApiPricing.supportsPromptCache(id),
          'cacheReadShare': ApiPricing.cacheReadShare(id),
          'cacheCost': ApiPricing.calculateCacheCost(id, 12000, 54321),
          'cacheCostWriteOnly': ApiPricing.calculateCacheCost(id, 3000, 0),
          'transcriptionCostHour': ApiPricing.calculateTranscriptionCost(3600, model: id),
          'transcriptionCost37s': ApiPricing.calculateTranscriptionCost(37, model: id),
          'costPerHour': ApiPricing.costPerHour(id),
          'formatCostPerHour': ApiPricing.formatCostPerHour(id),
          'costUnknown': ApiPricing.costUnknown(id),
          'isFree': ApiPricing.isFree(id),
          'menuBaseId': AppConstants.menuBaseId(id),
          'billingModelServed': ApiPricing.billingModel('requested-x', id),
          'billingModelRequested': ApiPricing.billingModel(id, null),
          'chatRatesNow': ApiPricing.chatRates(id) == null ? null : _pair(ApiPricing.chatRates(id)!),
          'chatRatesAt': {
            for (final d in _dates)
              d.toIso8601String(): ApiPricing.chatRates(id, at: d) == null ? null : _pair(ApiPricing.chatRates(id, at: d)!),
          },
          'chatCostAt': {
            for (final d in _dates) d.toIso8601String(): ApiPricing.calculateChatCost(id, 123456, 7890, at: d),
          },
          'chatCostNow': ApiPricing.calculateChatCost(id, 2500, 400),
          'summary': _estimate(ApiPricing.estimateSummaryCost(modelId: id, transcriptChars: 48000)),
          'summaryDetailedPrompt': _estimate(
              ApiPricing.estimateSummaryCost(modelId: id, transcriptChars: 9001, outputFactor: 1.5, promptChars: 333)),
          'summaryBrief': _estimate(ApiPricing.estimateSummaryCost(modelId: id, transcriptChars: 1, outputFactor: 0.7)),
          'tag': _estimate(ApiPricing.estimateTagCost(id)),
          'retag': _estimate(ApiPricing.estimateRetagCost(modelId: id, recordingCount: 17)),
          'retagPast': _estimate(ApiPricing.estimateRetagCost(modelId: id, recordingCount: 3, averagePastCostUsd: 0.0042)),
        },
    },
    'transcriptionCostNoModel': ApiPricing.calculateTranscriptionCost(3600),
  };
  ApiPricing.now = DateTime.now;
  return const JsonEncoder.withIndent('  ').convert(data);
}

Map<String, Object?> _estimate(CostEstimate e) =>
    {'in': e.inputTokens, 'out': e.outputTokens, 'usd': e.costUsd, 'unknown': e.unknown, 'label': e.label};

void main() {
  test('the model catalog and every price match the golden', () {
    final now = _capture();
    final file = File(_golden);
    if (Platform.environment['UPDATE_GOLDENS'] == '1') file.writeAsStringSync('$now\n');
    expect(now, file.readAsStringSync().trimRight());
  });
}
