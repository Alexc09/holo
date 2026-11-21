// Meta Muse Ember goes straight to Meta (user decision, 2026-11-21), not
// through OpenRouter. Meta's Chat Completions endpoint is OpenAI-compatible
// (dev.meta.ai/docs/protocols/chat-completions: POST
// https://api.meta.ai/v1/chat/completions, Bearer key, SSE streaming,
// `stream_options.include_usage`), so holo reuses its OpenAI client with
// Meta's address and key. Meta caches prompt prefixes by itself with no
// write fee and no opt-out (dev.meta.ai/docs/prompt-caching), reporting
// reads in `prompt_tokens_details.cached_tokens`, billed at $0.004 per 1M
// (dev.meta.ai/docs/pricing-rate-limits).
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/api/providers/meta_text.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/settings/widgets/model_select.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';

const _keys = ProviderKeys(openai: 'sk-ember-openai-0000', openrouter: 'sk-or-v1-ember-0000', meta: 'meta-ember-0000');

FakeReply _answer({int cached = 0}) => FakeReply.json(200, {
      'choices': [
        {
          'message': {'role': 'assistant', 'content': 'Budget approved.'}
        }
      ],
      'usage': {
        'prompt_tokens': 1500,
        'completion_tokens': 40,
        'prompt_tokens_details': {'cached_tokens': cached},
      },
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();

  setUp(mockStorage);

  group('routing', () {
    test('Muse Ember is a Meta model with Meta’s own id', () {
      expect(AppConstants.metaMuseEmber, 'muse-ember-1.0');
      expect(ApiPricing.knownProvider(AppConstants.metaMuseEmber), 'meta');
      expect(ProviderRegistry.providerOf(AppConstants.metaMuseEmber), ApiProvider.meta);
      final m = AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.metaMuseEmber);
      expect((m.displayName, m.provider), ('Meta Muse Ember', 'meta'));
    });

    test('Meta now offers text, with Muse Ember as its default text model', () {
      expect(ApiProvider.meta.text, isTrue);
      expect(ApiProvider.meta.speech, isTrue, reason: 'Muse Voice Transcribe stays');
      expect(AppConstants.defaultTextModelFor(ApiProvider.meta), AppConstants.metaMuseEmber);
      expect(ApiProvider.deepgram.text, isFalse);
    });

    test('ProviderRegistry.text gives the Meta adapter, signed with the Meta key', () {
      final c = ProviderRegistry.text(AppConstants.metaMuseEmber, _keys);
      expect(c, isA<MetaText>());
      expect(c.provider, ApiProvider.meta);
      expect(c.capabilities.usageInStream, isTrue);
      expect(() => ProviderRegistry.text(AppConstants.metaMuseEmber, const ProviderKeys(openrouter: 'sk-or-v1-x')),
          throwsA(isA<MissingKeyException>().having((e) => e.provider, 'provider', ApiProvider.meta)));
    });

    test('keyless: greyed with Add key, like other providers', () {
      final m = AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.metaMuseEmber);
      expect(modelNeedsKey(m, {ApiProvider.meta}), isTrue);
      expect(modelNeedsKey(m, {ApiProvider.openrouter}), isFalse, reason: 'an OpenRouter key no longer covers it');
      expect(addKeySemanticLabel(m), 'Add a Meta key for Meta Muse Ember');
      expect(ChatService.hasKeyFor(AppConstants.metaMuseEmber, const ProviderKeys(openrouter: 'sk-or-v1-x')), isFalse);
      expect(ChatService.hasKeyFor(AppConstants.metaMuseEmber, const ProviderKeys(meta: 'meta-x')), isTrue);
    });
  });

  group('requests', () {
    test('one-off sendMessage: POST api.meta.ai/v1/chat/completions, Bearer Meta key, no cache field', () async {
      http.reset((_) => _answer());
      final r = await ChatService().sendMessage('Summarize.', '', const [], model: AppConstants.metaMuseEmber, keys: _keys);
      expect(http.requests, hasLength(1));
      final req = http.requests.single;
      expect(req.uri.toString(), 'https://api.meta.ai/v1/chat/completions');
      expect(req.headers['authorization'], 'Bearer meta-ember-0000');
      final body = req.json;
      expect(body['model'], 'muse-ember-1.0');
      expect(body.containsKey('prompt_cache_options'), isFalse, reason: 'Meta documents no cache opt-out');
      expect(body.containsKey('stream'), isFalse);
      expect((r.text, r.inputTokens, r.outputTokens, r.billedModel), ('Budget approved.', 1500, 40, 'muse-ember-1.0'));
    });

    test('streamed chat: stream with usage, pieces and token counts come back', () async {
      http.reset((_) => FakeReply.sse(['Budget', ' approved.'], promptTokens: 1200, completionTokens: 30));
      final usage = <List<int>>[];
      final text = await ChatService()
          .sendMessageStream('What was decided?', 'Emma: approved.', const [],
              model: AppConstants.metaMuseEmber, keys: _keys, onUsage: (a, b) => usage.add([a, b]))
          .join();
      final req = http.requests.single;
      expect(req.uri.toString(), 'https://api.meta.ai/v1/chat/completions');
      expect(req.json['stream'], isTrue);
      expect(req.json['stream_options'], {'include_usage': true});
      expect(req.json['model'], 'muse-ember-1.0');
      expect(text, 'Budget approved.');
      expect(usage, [
        [1200, 30]
      ]);
    });
  });

  group('pricing (Meta’s page, up to 200K input tokens)', () {
    test('input \$0.10, output \$0.50 per 1M', () {
      expect(ApiPricing.chatRates(AppConstants.metaMuseEmber), (0.10, 0.50));
      expect(ApiPricing.calculateChatCost(AppConstants.metaMuseEmber, 1000000, 1000000), closeTo(0.60, 1e-9));
    });

    test('cache reads bill \$0.004 per 1M; no "Save on follow-up questions" (Meta caches by itself)', () {
      expect(ApiPricing.automaticCacheModels, contains(AppConstants.metaMuseEmber));
      expect(ApiPricing.supportsPromptCache(AppConstants.metaMuseEmber), isFalse);
      expect(ApiPricing.calculateCacheCost(AppConstants.metaMuseEmber, 0, 1000000), closeTo(0.004, 1e-12));
      // 1,000 cached of 1,500 prompt tokens: 500 at input, 1,000 at the read rate.
      expect(UsageLogger.textCost(AppConstants.metaMuseEmber, 500, 40, cacheReadTokens: 1000),
          closeTo((500 * 0.10 + 40 * 0.50 + 1000 * 0.004) / 1e6, 1e-15));
    });

    test('a reply’s cached tokens come apart from the input', () async {
      http.reset((_) => _answer(cached: 1000));
      final r = await ChatService().sendMessage('Summarize.', '', const [], model: AppConstants.metaMuseEmber, keys: _keys);
      expect((r.inputTokens, r.cacheReadTokens, r.cacheWriteTokens), (500, 1000, 0));
    });
  });

  group('the OpenRouter id is retired', () {
    test('meta/muse-ember moves to muse-ember-1.0, and so does Llama 4 Maverick', () {
      expect(AppConstants.availableModels.map((m) => m.id), isNot(contains('meta/muse-ember')));
      expect(AppConstants.replacementModelId('meta/muse-ember', 'fallback'), 'muse-ember-1.0');
      expect(AppConstants.replacementModelId('meta-llama/llama-4-maverick', 'fallback'), 'muse-ember-1.0');
    });

    test('old chats and usage rows still name and price it', () {
      final old = AppConstants.retiredModels.firstWhere((m) => m.id == 'meta/muse-ember');
      expect((old.displayName, old.provider), ('Meta Muse Ember', 'openrouter'));
      expect(ApiPricing.chatRates('meta/muse-ember'), (0.10, 0.50));
      expect(ApiPricing.knownProvider('meta/muse-ember'), 'openrouter');
    });
  });
}
