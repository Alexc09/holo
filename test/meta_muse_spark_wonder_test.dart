// Meta Muse Spark 1.3 and Muse Wonder 1.0 (preview), added 2026-11-22 next to
// Muse Ember on Meta's own API, never OpenRouter. Prices from
// dev.meta.ai/docs/pricing-rate-limits (Standard mode, no long-context
// premium), window from dev.meta.ai/docs/models. They take the same request
// as Muse Ember (dev.meta.ai/docs/choose-a-model, "Switch between models"),
// so holo sends them the same body; Meta's reasoning defaults (Wonder max,
// Spark high) apply because holo sends no reasoning_effort or temperature.
//
// An old worry, "chat_service.dart would send a Meta key to OpenAI if
// a chat model were filed under ApiProvider.meta": chat goes through
// ProviderRegistry.text, which gives every Meta model MetaText (Meta's
// address, the Meta key). These tests pin that for both new ids, with an
// OpenAI and an OpenRouter key saved too.
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/api/providers/meta_text.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/settings/widgets/model_select.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';

const _keys = ProviderKeys(openai: 'sk-spark-openai-0000', openrouter: 'sk-or-v1-spark-0000', meta: 'meta-spark-0000');
const _spark = 'muse-spark-1.3';
const _wonder = 'muse-wonder-1.0';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  setUp(mockStorage);

  test('the Meta group lists Wonder, Spark, Ember 1.1; Ember 1.1 is Meta’s default', () {
    expect([for (final m in AppConstants.availableModels.where((m) => m.provider == 'meta')) (m.id, m.displayName)], [
      (_wonder, 'Meta Muse Wonder'),
      (_spark, 'Meta Muse Spark 1.3'),
      (AppConstants.metaMuseEmber, 'Meta Muse Ember 1.1'),
    ]);
    expect(AppConstants.defaultTextModelFor(ApiProvider.meta), AppConstants.metaMuseEmber);
  });

  test('menu lines: Wonder is marked Preview', () {
    final byId = {for (final m in AppConstants.availableModels) m.id: m};
    expect(modelSubLine(byId[_wonder]!), 'Preview · Most capable Muse · deepest reasoning');
    expect(modelSubLine(byId[_spark]!), 'Strong reasoning · long meetings');
    expect(modelSubLine(byId[_wonder]!, needsKey: true), 'Needs a key · Preview · Most capable Muse · deepest reasoning');
  });

  test('prices: Spark \$1.25 / \$4.25, cached \$0.15; Wonder \$4.00 / \$20.00, cached \$0.20; Meta caches by itself', () {
    expect(ApiPricing.chatRates(_spark), (1.25, 4.25));
    expect(ApiPricing.chatRates(_wonder), (4.00, 20.00));
    expect(ApiPricing.calculateCacheCost(_spark, 0, 1000000), closeTo(0.15, 1e-12));
    expect(ApiPricing.calculateCacheCost(_wonder, 0, 1000000), closeTo(0.20, 1e-12));
    for (final id in [_spark, _wonder]) {
      expect(ApiPricing.automaticCacheModels, contains(id));
      expect(ApiPricing.supportsPromptCache(id), isFalse, reason: 'no "Save on follow-up questions"');
      expect(ApiPricing.knownProvider(id), 'meta');
    }
  });

  for (final id in [_spark, _wonder]) {
    group(id, () {
      test('routes to MetaText with the Meta key; an OpenAI or OpenRouter key alone doesn’t cover it', () {
        expect(ProviderRegistry.providerOf(id), ApiProvider.meta);
        final c = ProviderRegistry.text(id, _keys);
        expect(c, isA<MetaText>());
        expect(ChatService.hasKeyFor(id, const ProviderKeys(openai: 'sk-x', openrouter: 'sk-or-v1-x')), isFalse);
      });

      test('streamed chat: POST api.meta.ai with the Meta key, never OpenAI', () async {
        http.reset((_) => FakeReply.sse(['Budget', ' approved.'], promptTokens: 1200, completionTokens: 30));
        final text = await ChatService()
            .sendMessageStream('What was decided?', 'Emma: approved.', const [], model: id, keys: _keys)
            .join();
        final req = http.requests.single;
        expect(req.uri.toString(), 'https://api.meta.ai/v1/chat/completions');
        expect(req.headers['authorization'], 'Bearer meta-spark-0000');
        expect(req.json['model'], id);
        expect(req.json['stream'], isTrue);
        // Meta's defaults: no reasoning_effort or temperature from holo.
        expect(req.json.containsKey('reasoning_effort'), isFalse);
        expect(req.json.containsKey('temperature'), isFalse);
        expect(text, 'Budget approved.');
      });

      test('one-off request (summary, tags): the same host and key, no cache field', () async {
        http.reset((_) => FakeReply.json(200, {
              'choices': [
                {
                  'message': {'role': 'assistant', 'content': 'OK'}
                }
              ],
              'usage': {'prompt_tokens': 30, 'completion_tokens': 5},
            }));
        await ChatService().sendMessage('Summarize.', '', const [], model: id, keys: _keys);
        final req = http.requests.single;
        expect(req.uri.host, 'api.meta.ai');
        expect(req.headers['authorization'], 'Bearer meta-spark-0000');
        expect(req.json.keys.toSet(), {'model', 'messages'});
      });
    });
  }
}
