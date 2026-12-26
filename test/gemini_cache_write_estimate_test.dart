// Gemini 4 bills writes to its implicit cache from 2027-01-12 at 1.25x input
// (aistudio.google.com/docs/caching), and no reply says how many tokens were
// written. holo counts a chat request's uncached prompt tokens as written
// once the prompt is long enough to be cached.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/providers/gemini_text.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_facts.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/chat/services/answer_streamer.dart';
import 'package:holo/features/chat/services/chat_service.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';

const _carbon = AppConstants.geminiCarbon;
const _output = 900;

final _dayBefore = DateTime.utc(2027, 1, 11, 23, 59, 59);
final _firstDay = DateTime.utc(2027, 1, 12);

Map<String, dynamic> _reply(int prompt, int cached) => {
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': 'Approved.'}
            ],
            'role': 'model',
          },
          'finishReason': 'STOP',
        }
      ],
      'usageMetadata': {
        'promptTokenCount': prompt,
        'candidatesTokenCount': 400,
        'thoughtsTokenCount': 500,
        if (cached > 0) 'cachedContentTokenCount': cached,
      },
    };

/// The first event has the prompt count only, the last one the cache hit.
FakeReply _sse(int prompt, int cached) {
  final first = {
    'candidates': [
      {
        'content': {
          'parts': [
            {'text': 'All '}
          ],
        },
      }
    ],
    'usageMetadata': {'promptTokenCount': prompt},
  };
  return FakeReply(200,
      body: 'data: ${jsonEncode(first)}\r\n\r\ndata: ${jsonEncode(_reply(prompt, cached))}\r\n\r\n',
      contentType: 'text/event-stream');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final minimum = providerFacts.of(ApiProvider.gemini).api.cacheWriteMinTokens;

  setUp(mockStorage);
  tearDown(() => ApiPricing.now = DateTime.now);

  /// (input, written, read) of one request, streamed or whole.
  Future<(int, int, int)> tokens(int prompt, int cached,
      {String model = _carbon, bool oneOff = false, required bool stream}) async {
    http.reset((_) => stream ? _sse(prompt, cached) : FakeReply.json(200, _reply(prompt, cached)));
    final client = GeminiText('AIzaWRITE0000000000000000000000000000000');
    final request = TextRequest(
        model: model,
        messages: const [
          {'role': 'user', 'content': 'q'}
        ],
        oneOff: oneOff);
    TextReply? r;
    if (stream) {
      await client.stream(request, onUsage: (u) => r = u).drain<void>();
    } else {
      r = await client.complete(request);
    }
    expect(r!.promptTokens, prompt, reason: 'the input tokens shown stay what Google counted');
    expect(r!.outputTokens, _output);
    return (r!.inputTokens, r!.cacheWriteTokens, r!.cacheReadTokens);
  }

  for (final stream in [false, true]) {
    group(stream ? 'streamed' : 'whole reply', () {
      test('a long chat prompt: all its uncached tokens count as written', () async {
        expect(await tokens(20000, 0, stream: stream), (0, 20000, 0));
        expect(await tokens(minimum, 0, stream: stream), (0, minimum, 0));
      });

      test('a cache hit plus new tokens: the hit is read, the rest written', () async {
        expect(await tokens(20000, 16000, stream: stream), (0, 4000, 16000));
      });

      test('under the minimum nothing is written', () async {
        expect(await tokens(minimum - 1, 0, stream: stream), (minimum - 1, 0, 0));
      });

      test('a one-off request opted out: unchanged', () async {
        expect(await tokens(20000, 0, oneOff: true, stream: stream), (20000, 0, 0));
        expect(await tokens(20000, 16000, oneOff: true, stream: stream), (4000, 0, 16000));
      });

      test('older Gemini models: unchanged', () async {
        expect(await tokens(20000, 0, model: AppConstants.geminiFlash, stream: stream), (20000, 0, 0));
      });
    });
  }

  test('the cost: unchanged the day before, writes at 1.25x input from 2027-01-12', () {
    for (final (id, input, output) in [
      ('gemini-4-carbon', 4.00, 20.00),
      ('gemini-4-argon', 4.00, 20.00),
      ('gemini-4-neon', 3.00, 15.00),
      ('gemini-helium', 1.50, 7.50),
    ]) {
      double cost() => UsageLogger.textCost(id, 0, _output, cacheWriteTokens: 4000, cacheReadTokens: 16000);
      ApiPricing.now = () => _dayBefore;
      expect(cost(), closeTo(UsageLogger.textCost(id, 4000, _output, cacheReadTokens: 16000), 1e-15), reason: id);
      expect(cost(), closeTo((4000 * input + 16000 * input * 0.05 + _output * output) / 1e6, 1e-12), reason: id);
      ApiPricing.now = () => _firstDay;
      expect(cost(), closeTo((4000 * input * 1.25 + 16000 * input * 0.05 + _output * output) / 1e6, 1e-12), reason: id);
      // Input the request didn't write, and output, keep their price.
      expect(UsageLogger.textCost(id, 4000, _output), closeTo((4000 * input + _output * output) / 1e6, 1e-12), reason: id);
    }
  });

  test('a streamed chat answer: its cost and usage row, all the input counted once', () async {
    http.reset((_) => _sse(20000, 16000));
    ApiPricing.now = () => _firstDay;
    final streamer = AnswerStreamer(onText: (_) {})..begin(_carbon);
    final answer = await streamer.collect(
        () => streamer.open(ChatService(), 'What was decided?', 'Emma: approved.', const [],
            model: _carbon, keys: const ProviderKeys(gemini: 'AIzaWRITE0000000000000000000000000000000')),
        estimateInputTokens: () => 1);
    expect((answer.inputTokens, answer.cacheWriteTokens, answer.cacheReadTokens, answer.inputReported), (0, 4000, 16000, true));
    final want = (4000 * 5.00 + 16000 * 0.20 + _output * 20.00) / 1e6; // $0.0412
    expect(answer.cost, closeTo(want, 1e-12));

    final db = memoryDb();
    addTearDown(db.close);
    await answer.logUsage(db, recordingId: null);
    final row = (await db.getAllUsageLogs()).single;
    expect((row.inputTokens, row.outputTokens), (20000, _output));
    expect(row.costUsd, closeTo(want, 1e-12));
  });

  test('the client itself still reports what Google counted', () {
    expect(GeminiClient.usageOf(_reply(20000, 16000)), (4000, _output, 16000));
  });
}
