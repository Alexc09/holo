// Gemini's implicit cache hits: `usageMetadata.cachedContentTokenCount` is
// part of `promptTokenCount` (ai.google.dev UsageMetadata reference), so holo
// takes it out of the input and bills it at the model's cache-read rate
// ("Context caching" on the Gemini pricing page). Before this, every cached
// token was billed at the full input rate, so API usage showed more than the
// user paid.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/providers/bedrock_text.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/chat/services/chat_service.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';

const _keys = ProviderKeys(gemini: 'AIzaCACHE0000000000000000000000000000000');

/// A recorded `generateContent` answer, with [cached] prompt tokens served
/// from the implicit cache (no `cachedContentTokenCount` when 0, as Gemini
/// sends it).
Map<String, dynamic> _reply({int cached = 0, String text = 'The budget was approved.'}) => {
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': text}
            ],
            'role': 'model'
          },
          'finishReason': 'STOP',
          'index': 0
        }
      ],
      'usageMetadata': {
        'promptTokenCount': 12000,
        'candidatesTokenCount': 400,
        'totalTokenCount': 12900,
        'thoughtsTokenCount': 500,
        'promptTokensDetails': [
          {'modality': 'TEXT', 'tokenCount': 12000}
        ],
        if (cached > 0) 'cachedContentTokenCount': cached,
        if (cached > 0)
          'cacheTokensDetails': [
            {'modality': 'TEXT', 'tokenCount': cached}
          ],
      },
      'modelVersion': 'gemini-3.8-flash',
      'responseId': 'r1',
    };

/// A recorded `streamGenerateContent?alt=sse` answer: early events carry
/// only the prompt count, the last one the totals and the cache hit.
FakeReply _sse({int cached = 0}) {
  final first = {
    'candidates': [
      {
        'content': {
          'parts': [
            {'text': 'The budget '}
          ],
          'role': 'model'
        },
        'index': 0
      }
    ],
    'usageMetadata': {'promptTokenCount': 12000, 'totalTokenCount': 12000},
  };
  final last = _reply(cached: cached, text: 'was approved.');
  return FakeReply(200,
      body: 'data: ${jsonEncode(first)}\r\n\r\ndata: ${jsonEncode(last)}\r\n\r\n', contentType: 'text/event-stream');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  const model = AppConstants.geminiFlash;

  setUp(() {
    mockStorage();
    // Gemini 3.8 Flash before its 2027-01-01 price change.
    ApiPricing.now = () => DateTime.utc(2026, 11, 28);
  });
  tearDown(() => ApiPricing.now = DateTime.now);

  group('usageOf', () {
    test('a cache hit comes out of the input; thinking stays output', () {
      expect(GeminiClient.usageOf(_reply(cached: 8192)), (3808, 900, 8192));
    });

    test('no cachedContentTokenCount: everything is input, as before', () {
      expect(GeminiClient.usageOf(_reply()), (12000, 900, 0));
    });

    test('no usageMetadata at all: zeros', () {
      expect(GeminiClient.usageOf(const {}), (0, 0, 0));
    });
  });

  group('one-off request (summary, tags, gists: ChatService.sendMessage)', () {
    test('the hit is reported as cache-read tokens, not input', () async {
      http.reset((_) => FakeReply.json(200, _reply(cached: 8192)));
      final r = await ChatService().sendMessage('Summarize', 'Emma: approved.', const [], model: model, keys: _keys);
      expect(http.requests.single.uri.path, endsWith('/models/$model:generateContent'));
      expect((r.text, r.inputTokens, r.outputTokens, r.cacheWriteTokens, r.cacheReadTokens),
          ('The budget was approved.', 3808, 900, 0, 8192));
    });

    test('without a hit nothing changes', () async {
      http.reset((_) => FakeReply.json(200, _reply()));
      final r = await ChatService().sendMessage('Summarize', 'Emma: approved.', const [], model: model, keys: _keys);
      expect((r.inputTokens, r.outputTokens, r.cacheReadTokens), (12000, 900, 0));
    });
  });

  group('streamed chat (ChatService.sendMessageStream)', () {
    test('the last event’s hit reaches onCacheUsage; onUsage gets the uncached input', () async {
      http.reset((_) => _sse(cached: 8192));
      final usage = <List<int>>[];
      final cache = <List<int>>[];
      final text = await ChatService()
          .sendMessageStream('What was decided?', 'Emma: approved.', const [],
              model: model,
              keys: _keys,
              onUsage: (i, o) => usage.add([i, o]),
              onCacheUsage: (w, r) => cache.add([w, r]))
          .join();
      expect(text, 'The budget was approved.');
      expect(usage.last, [3808, 900]);
      expect(cache, [
        [0, 8192]
      ]);
    });

    test('without a hit: no cache usage, full input', () async {
      http.reset((_) => _sse());
      final usage = <List<int>>[];
      final cache = <List<int>>[];
      await ChatService()
          .sendMessageStream('What was decided?', 'Emma: approved.', const [],
              model: model,
              keys: _keys,
              onUsage: (i, o) => usage.add([i, o]),
              onCacheUsage: (w, r) => cache.add([w, r]))
          .join();
      expect(usage.last, [12000, 900]);
      expect(cache, isEmpty);
    });
  });

  group('cost', () {
    test('Gemini caches by itself: priced, but no "Save on follow-up questions"', () {
      for (final id in [
        'gemini-4-carbon',
        'gemini-4-argon',
        'gemini-4-neon',
        'gemini-4-hydrogen',
        'gemini-3.8-flash',
        'gemini-3.5-flash-lite',
        'gemini-3.1-flash-lite',
      ]) {
        expect(ApiPricing.automaticCacheModels, contains(id), reason: id);
        expect(ApiPricing.supportsPromptCache(id), isFalse, reason: id);
        // No cache-write fee on Gemini's implicit cache: write = input.
        expect(ApiPricing.cacheRates(id)!.$1, ApiPricing.chatRates(id)!.$1, reason: id);
      }
      // aistudio.google.com/docs/pricing, "Context caching" (text), 2026-11-28.
      expect(ApiPricing.cacheRates('gemini-3.8-flash'), (0.75, 0.075));
      expect(ApiPricing.cacheRates('gemini-4-hydrogen'), (1.50, 0.075));
      expect(ApiPricing.cacheRates('gemini-3.1-flash-lite'), (0.25, 0.025));
    });

    test('12,000 prompt tokens with 8,192 cached on Gemini 3.8 Flash', () {
      final before = UsageLogger.textCost(model, 12000, 900); // every prompt token at input
      final after = UsageLogger.textCost(model, 3808, 900, cacheReadTokens: 8192);
      expect(before, closeTo((12000 * 0.75 + 900 * 3.75) / 1e6, 1e-12)); // $0.012375
      expect(after, closeTo((3808 * 0.75 + 8192 * 0.075 + 900 * 3.75) / 1e6, 1e-12)); // $0.0068454
    });

    test('cache rates follow the dated price changes', () {
      expect(ApiPricing.cacheRates('gemini-4-carbon', at: DateTime.utc(2026, 11, 30, 23)), (2.00, 0.10));
      expect(ApiPricing.cacheRates('gemini-4-carbon', at: DateTime.utc(2026, 12, 1)), (4.00, 0.20));
      expect(ApiPricing.cacheRates('gemini-3.8-flash', at: DateTime.utc(2027, 1, 1)), (1.50, 0.15));
      ApiPricing.now = () => DateTime.utc(2026, 12, 2);
      expect(ApiPricing.calculateCacheCost('gemini-4-carbon', 0, 1000000), closeTo(0.20, 1e-12));
      expect(ApiPricing.cacheReadShare('gemini-4-carbon'), closeTo(0.05, 1e-12));
    });
  });

  // Bedrock: AWS caches OpenAI models' prompts by itself (Bedrock prompt-
  // caching guide), and Converse's inputTokens leaves cache tokens out. A
  // request holo didn't mark for caching used to drop them, billing less.
  group('Bedrock answer holo did not mark for caching', () {
    test('its cache tokens come back in the reply', () async {
      http.reset((_) => FakeReply.json(200, {
            'output': {
              'message': {
                'content': [
                  {'text': 'Approved.'}
                ],
              },
            },
            'stopReason': 'end_turn',
            'usage': {'inputTokens': 300, 'outputTokens': 20, 'cacheWriteInputTokens': 0, 'cacheReadInputTokens': 1536},
          }));
      final r = await BedrockText('ABSKcache').complete(const TextRequest(model: 'openai.gpt-6-luna', messages: [
        {'role': 'user', 'content': 'q'}
      ], oneOff: true));
      expect((r.inputTokens, r.outputTokens, r.cacheWriteTokens, r.cacheReadTokens), (300, 20, 0, 1536));
      expect(r.promptTokens, 1836);
    });
  });
}
