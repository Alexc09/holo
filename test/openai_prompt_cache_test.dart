// OpenAI's automatic prompt cache (GPT-5.6 and later, on Chat Completions):
// a prompt of 1,024 tokens or more is cached without holo asking. A cache
// write bills 1.25x input and a cache hit the "Cached input" rate, both
// reported in `usage.prompt_tokens_details` (`cache_write_tokens`,
// `cached_tokens`) and counted inside `prompt_tokens`. holo now reads both,
// takes them out of the input tokens and prices them at the model's
// models.json `cache` rates (`"automatic": true`), as it does Claude's
// (E10). Chat sends nothing new; one-off requests (summaries, tags) opt out
// of the cache (one_off_no_cache_test), pinned in text_golden_requests_test.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/api/providers/openai_text.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/chat/services/answer_streamer.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/transcription/services/summary_service.dart';

import 'support/fake_http.dart';
import 'support/app_harness.dart';

const _astra = 'gpt-6.2-astra';
const _luna = AppConstants.openAiTextModel;
const _keys = ProviderKeys(openai: 'sk-cache-test');

/// OpenAI's usage object as the live API sent it on 2026-11-21 (gpt-6-luna,
/// a 2,303-token prompt asked a second time): 3 uncached, 14 written, 2,286
/// read.
Map<String, dynamic> _usage({int prompt = 2303, int written = 14, int read = 2286, int completion = 34}) => {
      'prompt_tokens': prompt,
      'completion_tokens': completion,
      'total_tokens': prompt + completion,
      'prompt_tokens_details': {'cached_tokens': read, 'cache_write_tokens': written, 'audio_tokens': 0},
    };

FakeReply _answer(Map<String, dynamic> usage, {String text = 'OK'}) => FakeReply.json(200, {
      'choices': [
        {
          'message': {'role': 'assistant', 'content': text}
        }
      ],
      'usage': usage,
    });

FakeReply _stream(Map<String, dynamic> usage) => FakeReply(200,
    contentType: 'text/event-stream',
    body: 'data: ${jsonEncode({
          'choices': [
            {'delta': {'content': 'Budget line'}}
          ]
        })}\n\n'
        'data: ${jsonEncode({'choices': [], 'usage': usage})}\n\n'
        'data: [DONE]\n\n');

/// Answers each summary call with the next text and the given counts.
class _CountingChat extends ChatService {
  _CountingChat(this.replies);
  final List<ChatReply Function(String model)> replies;
  var calls = 0;

  @override
  Future<ChatReply> sendMessage(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    String? summary,
    bool citations = false,
  }) async =>
      replies[calls++](model);
}

void main() {
  final http = useFakeHttp();

  group('the client reads the cache tokens', () {
    test('promptUsage splits prompt_tokens; a server without details gives it all as input', () {
      expect(OpenAIClient.promptUsage(_usage()), (input: 3, written: 14, read: 2286));
      expect(OpenAIClient.promptUsage({'prompt_tokens': 50, 'completion_tokens': 2}), (input: 50, written: 0, read: 0));
      expect(OpenAIClient.promptUsage(null), (input: 0, written: 0, read: 0));
      // Never negative, whatever a server sends.
      expect(OpenAIClient.promptUsage(_usage(prompt: 10, written: 8, read: 8)).input, 0);
    });

    test('a whole answer through ChatService carries them apart from the input', () async {
      http.reset((_) => _answer(_usage()));
      final reply = await ChatService().sendMessage('q', '', const [], model: _luna, keys: _keys);
      expect((reply.inputTokens, reply.cacheWriteTokens, reply.cacheReadTokens, reply.outputTokens), (3, 14, 2286, 34));
      expect(reply.promptTokens, 2303);
    });

    test('a stream reports them just before the counts, with "Save on follow-up questions" off', () async {
      http.reset((_) => _stream(_usage(completion: 29)));
      final events = <String>[];
      final text = await ChatService()
          .sendMessageStream('q', 'Transcript', const [],
              model: _luna,
              keys: _keys,
              onCacheUsage: (w, r) => events.add('cache $w/$r'),
              onUsage: (i, o) => events.add('usage $i/$o'))
          .join();
      expect(text, 'Budget line');
      expect(events, ['cache 14/2286', 'usage 3/29']);
      // Nothing new is sent: no cache field in the request.
      expect(http.requests.single.json.keys.toSet(), {'model', 'stream', 'stream_options', 'messages'});
    });

    test('the adapter puts them on the usage reply', () async {
      http.reset((_) => _stream(_usage()));
      final got = <TextReply>[];
      await OpenAiText('sk-cache-test')
          .stream(const TextRequest(model: _luna, messages: [
            {'role': 'user', 'content': 'q'}
          ]), onUsage: got.add)
          .drain<void>();
      expect((got.single.inputTokens, got.single.cacheWriteTokens, got.single.cacheReadTokens), (3, 14, 2286));
    });

    test('an OpenAI-compatible server that falls back to one request still reports them', () async {
      OpenAICompatibleClient.resetForTest();
      http.reset((r) => r.json['stream'] == true
          ? FakeReply.json(400, {
              'error': {'message': 'stream not supported'}
            })
          : _answer(_usage(prompt: 1500, written: 1400, read: 0)));
      final events = <String>[];
      await OpenAICompatibleClient(baseUrl: 'https://llm.example.com/v1', apiKey: 'k')
          .chatCompletionStream(const [
            {'role': 'user', 'content': 'q'}
          ], model: 'm', onCacheTokens: (w, r) => events.add('cache $w/$r'), onUsage: (i, o) => events.add('usage $i/$o'))
          .drain<void>();
      expect(events, ['cache 1400/0', 'usage 100/34']);
      OpenAICompatibleClient.resetForTest();
    });
  });

  group('pricing', () {
    test('every OpenAI text model caches automatically; none turns on "Save on follow-up questions"', () {
      for (final m in AppConstants.availableModels.where((m) => m.provider == 'openai')) {
        expect(ApiPricing.automaticCacheModels, contains(m.id), reason: m.id);
        expect(ApiPricing.supportsPromptCache(m.id), isFalse, reason: m.id);
      }
      // Meta and Gemini cache by themselves too (meta_muse_ember_test,
      // gemini_cache_hits_test).
      expect(ApiPricing.automaticCacheModels.every((id) => {'openai', 'meta', 'gemini'}.contains(ApiPricing.knownProvider(id))),
          isTrue);
    });

    test('cache hits bill 5% of input on Astra 6.2, Sol 6.2, Sol 6.1 and Terra 6.1, 10% on Astra 6 and Luna', () {
      double share(String id) => ApiPricing.promptCachePricing[id]!.$2 / ApiPricing.chatRates(id)!.$1;
      for (final id in ['gpt-6.2-astra', 'gpt-6.2-sol', 'gpt-6.1-sol', 'gpt-6.1-terra']) {
        expect(share(id), closeTo(0.05, 1e-9), reason: id);
      }
      for (final id in ['gpt-6-astra', 'gpt-6-luna']) {
        expect(share(id), closeTo(0.1, 1e-9), reason: id);
      }
    });

    test('worked example: GPT-6.2 Astra, first and second question on a 20,000-token transcript', () {
      // First: 20,000 written ($10.00/1M), 50 uncached ($8.00/1M), 300 out ($40.00/1M).
      expect(UsageLogger.textCost(_astra, 50, 300, cacheWriteTokens: 20000),
          closeTo((50 * 8 + 300 * 40 + 20000 * 10) / 1e6, 1e-12)); // $0.2124
      // Second, within 30 minutes: 20,000 read ($0.40/1M), 60 written for the new turn.
      expect(UsageLogger.textCost(_astra, 40, 300, cacheWriteTokens: 60, cacheReadTokens: 20000),
          closeTo((40 * 8 + 300 * 40 + 60 * 10 + 20000 * 0.40) / 1e6, 1e-12)); // $0.02092
      // Before: every prompt token at $8.00, so $0.2124 was $0.1724 and $0.02092 was $0.17280.
      expect(ApiPricing.calculateChatCost(_astra, 20050, 300), closeTo(0.1724, 1e-9));
    });
  });

  group('usage rows', () {
    test('a streamed answer: all prompt tokens on the row, the cache-priced cost', () async {
      http.reset((_) => _stream(_usage(completion: 29)));
      final streamer = AnswerStreamer(onText: (_) {})..begin(_luna);
      final answer = await streamer.collect(
          () => streamer.open(ChatService(), 'q', 'Transcript', const [], model: _luna, keys: _keys),
          estimateInputTokens: () => 999);
      expect((answer.inputTokens, answer.cacheWriteTokens, answer.cacheReadTokens, answer.inputReported), (3, 14, 2286, true));
      final db = memoryDb();
      final cost = await answer.logUsage(db, recordingId: null);
      final row = (await db.select(db.usageLogs).get()).single;
      expect((row.inputTokens, row.outputTokens, row.costUsd), (2303, 29, cost));
      // Luna: $0.10 in, $0.50 out, $0.125 write, $0.01 read per 1M.
      expect(cost, closeTo((3 * 0.10 + 29 * 0.50 + 14 * 0.125 + 2286 * 0.01) / 1e6, 1e-15));
      await db.close();
    });

    test('a prompt read wholly from the cache is still reported, not estimated', () async {
      http.reset((_) => _stream(_usage(prompt: 2286, written: 0, read: 2286)));
      final streamer = AnswerStreamer(onText: (_) {})..begin(_luna);
      final answer = await streamer.collect(
          () => streamer.open(ChatService(), 'q', 'Transcript', const [], model: _luna, keys: _keys),
          estimateInputTokens: () => 999);
      expect((answer.inputTokens, answer.cacheReadTokens, answer.inputReported), (0, 2286, true));
    });

    test('a summary adds its language repair’s cache tokens', () async {
      final mixed = jsonEncode({
        'overview': 'The team planned the trade show and the travel for next week.',
        'points': ['The booth design is final.'],
        'decisions': ['Sarah will handle the printing.'],
        'actions': [
          {'owner': 'Sarah', 'text': '下週一之前印好宣傳冊'},
        ],
        'gist': 'Sarah plans the trade show',
      });
      final repair = jsonEncode({'actions': ['Print the brochures before next Monday']});
      final chat = _CountingChat([
        (m) => (text: mixed, inputTokens: 30, outputTokens: 200, billedModel: m, cacheWriteTokens: 4000, cacheReadTokens: 0),
        (m) => (text: repair, inputTokens: 20, outputTokens: 30, billedModel: m, cacheWriteTokens: 0, cacheReadTokens: 1500),
      ]);
      final r = await SummaryService(chatService: chat).summarize('words', model: _luna, template: 'Summarize.');
      expect(chat.calls, 2, reason: 'the repair ran');
      expect((r.inputTokens, r.outputTokens, r.cacheWriteTokens, r.cacheReadTokens), (50, 230, 4000, 1500));
    });
  });
}
