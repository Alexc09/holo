// A streamed chat answer can tell the model's thinking (`onThinking`). Per
// provider: what is asked for, and a stream with thinking before, between
// and after the answer text gives exactly the answer, the thinking and the
// counts, however the network cuts it. The event shapes are those recorded
// from the real services on 2026-12-25 with made-up text, except
// Anthropic's and OpenRouter's, which follow their docs.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/ai_errors.dart';
import 'package:holo/core/api/ai_http.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/api/providers/openai_compatible_text.dart';
import 'package:holo/core/api/providers/openai_text.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/api/thinking_relay.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/features/chat/services/answer_streamer.dart';
import 'package:holo/features/chat/services/chat_service.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';

const _keys = ProviderKeys(
  openai: 'sk-think-openai-000000000',
  anthropic: 'sk-ant-think-0000000000',
  gemini: 'AIza-think-00000000000000000000000000',
  openrouter: 'sk-or-v1-think-000000000',
  bedrock: 'think-bedrock-000000',
  meta: 'think-meta-00000000',
);

/// What every full recording below must come to.
const _answer = 'Émilie said yes: 42 € [#2].';
const _thinking = 'Reading the café notes…\n\nChecking the total.\n\nLooking twice.\n\nDone.';

/// [bytes] in network chunks of [size], so characters and events are cut.
FakeReply _cut(List<int> bytes, {int size = 7, String type = 'text/event-stream'}) => FakeReply(200,
    contentType: type,
    stream: Stream.fromIterable([
      for (var i = 0; i < bytes.length; i += size) bytes.sublist(i, i + size > bytes.length ? bytes.length : i + size),
    ]));

FakeReply _sse(List<Object> events, {int size = 7, bool done = false}) => _cut(
    utf8.encode([for (final e in events) 'data: ${jsonEncode(e)}\n\n', if (done) 'data: [DONE]\n\n'].join()),
    size: size);

typedef _Heard = ({String answer, List<String> thinking, List<(int, int)> usage, List<(int, int)> cache, Object? error});

Future<_Heard> _ask(String model, {bool think = true, bool cache = false, List<Map<String, String>> history = const []}) async {
  final answer = StringBuffer();
  final thinking = <String>[];
  final usage = <(int, int)>[];
  final cached = <(int, int)>[];
  Object? error;
  try {
    await for (final t in ChatService().sendMessageStream(
      'Who said yes?',
      '[#1] Jake: Who is in?\n[#2] Emily: Yes, 42.',
      history,
      model: model,
      keys: _keys,
      cache: cache,
      onUsage: (i, o) => usage.add((i, o)),
      onCacheUsage: (w, r) => cached.add((w, r)),
      onThinking: think ? thinking.add : null,
    )) {
      answer.write(t);
    }
  } catch (e) {
    error = e;
  }
  return (answer: answer.toString(), thinking: thinking, usage: usage, cache: cached, error: error);
}

void _expectAll(_Heard h) {
  expect(h.error, isNull);
  expect(h.answer, _answer);
  expect(h.thinking.join(), _thinking);
}

Map<String, Object?> _summary(int item, int part, String text) =>
    {'type': 'response.reasoning_summary_text.delta', 'output_index': item, 'summary_index': part, 'delta': text};
Map<String, Object?> _output(int item, String text) =>
    {'type': 'response.output_text.delta', 'output_index': item, 'content_index': 0, 'delta': text};

List<Object> _responses(Map<String, Object?> usage) => [
      {'type': 'response.created', 'response': {'status': 'in_progress', 'usage': null}},
      {'type': 'keepalive', 'sequence_number': 1},
      {'type': 'response.reasoning_summary_part.added', 'output_index': 0, 'summary_index': 0, 'part': {'type': 'summary_text', 'text': ''}},
      _summary(0, 0, 'Reading the '),
      _summary(0, 0, 'café notes…'),
      {'type': 'response.reasoning_summary_text.done', 'output_index': 0, 'summary_index': 0, 'text': 'Reading the café notes…'},
      _summary(0, 1, 'Checking the total.'),
      _output(1, 'Émilie said '),
      _summary(2, 0, 'Looking twice.'),
      _output(3, 'yes: 42 € [#2].'),
      {'type': 'response.output_text.done', 'output_index': 3, 'text': _answer},
      _summary(4, 0, 'Done.'),
      {'type': 'response.completed', 'response': {'status': 'completed', 'usage': usage}},
    ];

Map<String, Object?> _claude(int block, String type, String text) => {
      'type': 'content_block_delta',
      'index': block,
      'delta': {'type': '${type}_delta', type: text},
    };

Uint8List _awsFrame(String event, Object payload, {String type = 'event'}) {
  Uint8List u32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v);
  final headers = BytesBuilder();
  for (final (name, value) in [(':message-type', type), (type == 'event' ? ':event-type' : ':exception-type', event)]) {
    headers
      ..addByte(name.length)
      ..add(utf8.encode(name))
      ..addByte(7)
      ..add([0, value.length])
      ..add(utf8.encode(value));
  }
  final h = headers.takeBytes();
  final p = utf8.encode(jsonEncode(payload));
  return (BytesBuilder()
        ..add(u32(16 + h.length + p.length))
        ..add(u32(h.length))
        ..add(u32(0))
        ..add(h)
        ..add(p)
        ..add(u32(0)))
      .takeBytes();
}

Uint8List _awsDelta(int block, Map<String, Object?> delta) =>
    _awsFrame('contentBlockDelta', {'contentBlockIndex': block, 'delta': delta});

FakeReply _aws(List<Uint8List> frames) => _cut(Uint8List.fromList([for (final f in frames) ...f]), type: 'application/vnd.amazon.eventstream');

Map<String, Object?> _gemini(List<(String, bool)> parts, {int thoughts = 0, int output = 0, String? finish}) => {
      'candidates': [
        {
          'content': {
            'parts': [
              for (final (text, thought) in parts) {'text': text, if (thought) 'thought': true},
            ],
          },
          'finishReason': ?finish,
        }
      ],
      'usageMetadata': {'promptTokenCount': 187, 'thoughtsTokenCount': thoughts, 'candidatesTokenCount': output},
    };

Map<String, Object?> _delta(Map<String, Object?> delta) => {
      'choices': [
        {'delta': delta}
      ]
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp()..hasResponsesApi = true;
  setUp(() {
    mockStorage();
    OpenAiText.resetForTest();
    OpenAICompatibleClient.resetForTest();
    KeyHealth.issues.value = const {};
  });

  group('ThinkingRelay', () {
    String relay(void Function(ThinkingRelay r) feed) {
      final heard = <String>[];
      feed(ThinkingRelay(heard.add));
      return heard.join();
    }

    test('pieces of one part join up; a new part is a new paragraph', () {
      expect(relay((r) => r..add('A', part: 0)..add('b', part: 0)..add('C', part: 1)), 'Ab\n\nC');
    });
    test('line breaks the provider sent are not doubled', () {
      expect(relay((r) => r..add('A\n', part: 0)..add('B\n\n', part: 1)..add('C', part: 2)), 'A\n\nB\n\nC');
    });
    test('thinking after answer text is a new paragraph; nothing at the start', () {
      expect(relay((r) => r..answered()..add('A')..add(null)..add('')..answered()..add('B')), 'A\n\nB');
    });
  });

  for (final (model, host, usage, input, cache) in [
    (
      'gpt-6.2-sol',
      'api.openai.com',
      {'input_tokens': 5325, 'input_tokens_details': {'cached_tokens': 5299, 'cache_write_tokens': 23}, 'output_tokens': 230, 'output_tokens_details': {'reasoning_tokens': 53}},
      3,
      (23, 5299),
    ),
    (
      'muse-spark-1.3',
      'api.meta.ai',
      {'input_tokens': 5329, 'input_tokens_details': {'cached_tokens': 5236}, 'output_tokens': 230, 'output_tokens_details': {'reasoning_tokens': 200}},
      93,
      (0, 5236),
    ),
  ]) {
    group(model, () {
      test('asks the Responses API for a summary, keeps nothing there, sets no effort', () async {
        http.reset((_) => _sse(_responses(usage)));
        await _ask(model, history: const [
          {'role': 'user', 'content': 'Hi'},
          {'role': 'assistant', 'content': 'Hello.'},
        ]);
        final sent = http.requests.single;
        expect(sent.uri.toString(), 'https://$host/v1/responses');
        final body = sent.json;
        expect(body.keys.toSet(), {'model', 'stream', 'store', 'input', 'reasoning'});
        expect(body['model'], model);
        expect(body['stream'], isTrue);
        expect(body['store'], isFalse);
        expect(body['reasoning'], {'summary': 'auto'});
        final input = body['input'] as List;
        // The prompt is a message, never `instructions`, which OpenAI
        // leaves out of its cache.
        expect([for (final m in input) (m as Map)['role']], ['developer', 'user', 'assistant', 'user']);
        expect((input.first as Map)['content'], contains('Emily: Yes, 42.'));
      });

      for (final size in [1, 7, 100000]) {
        test('answer, thinking and counts are exact in chunks of $size bytes', () async {
          http.reset((_) => _sse(_responses(usage), size: size));
          final h = await _ask(model);
          _expectAll(h);
          expect(h.usage, [(input, 230)]);
          expect(h.cache, [cache]);
        });
      }

      test('an answer cut at the output limit stands, with its counts', () async {
        http.reset((_) => _sse([
              _output(1, 'Half an'),
              {'type': 'response.incomplete', 'response': {'incomplete_details': {'reason': 'max_output_tokens'}, 'usage': usage}},
            ]));
        final h = await _ask(model);
        expect([h.answer, h.error, h.usage], ['Half an', null, [(input, 230)]]);
      });

      test('failures mid-stream read like the chat ones, and are not asked again', () async {
        const error = {'code': 'server_error', 'message': 'The model had a problem.'};
        for (final event in [
          {'type': 'response.failed', 'response': {'status': 'failed', 'error': error}},
          {'type': 'response.failed', 'response': {'status': 'failed', 'error': error, 'usage': null}},
          {'type': 'error', ...error},
          {'type': 'error', 'error': error},
        ]) {
          http.reset((_) => _sse([_summary(0, 0, 'Hm.'), _output(1, 'Part'), event]));
          final h = await _ask(model);
          expect(http.requests, hasLength(1));
          expect([h.answer, h.thinking], ['Part', ['Hm.']]);
          final e = h.error as OpenAIException;

          http.reset((_) => _sse([_delta({'content': 'Part'}), {'error': error}]));
          final chat = (await _ask(model, think: false)).error as OpenAIException;
          expect((e.message, e.errorCode, e.statusCode, e.provider), (chat.message, chat.errorCode, chat.statusCode, chat.provider));
        }
      });

      test('a failed response tells the counts it was billed for', () async {
        http.reset((_) => _sse([
              _output(1, 'Part'),
              {
                'type': 'response.failed',
                'response': {
                  'status': 'failed',
                  'error': {'code': 'server_error', 'message': 'Broken'},
                  'usage': {'input_tokens': 90, 'output_tokens': 12},
                },
              },
            ]));
        final h = await _ask(model);
        expect(h.error, isA<OpenAIException>());
        expect([h.answer, h.usage], ['Part', [(90, 12)]]);
      });

      test('a stream that ends without its final event is a dropped connection, not an answer', () async {
        for (final events in [
          [_output(1, 'Half an')],
          [_summary(0, 0, 'Hm.')],
        ]) {
          http.reset((_) => _sse(events));
          final h = await _ask(model);
          expect(describeAiError(h.error!), 'No connection');
          expect(http.requests, hasLength(1));
        }
      });

      test('without onThinking: chat completions, the body as before', () async {
        http.reset((_) => FakeReply.sse(['Yes.'], promptTokens: 9, completionTokens: 2));
        final h = await _ask(model, think: false);
        expect(h.answer, 'Yes.');
        expect(http.requests.single.uri.path, '/v1/chat/completions');
        expect(http.requests.single.json.keys.toSet(), {'model', 'stream', 'stream_options', 'messages'});
      });
    });
  }

  group('a key that is refused thinking', () {
    const chatPath = '/v1/chat/completions';
    const unverified = {
      'error': {
        'message': 'Your organization must be verified to generate reasoning summaries.',
        'type': 'invalid_request_error',
        'param': 'reasoning.summary',
        'code': 'unsupported_value',
      }
    };

    for (final status in [400, 401, 403, 404]) {
      test('$status: chat completions answers, and the next question goes there directly', () async {
        http.reset((r) => r.uri.path == chatPath
            ? FakeReply.sse(['Yes.'], promptTokens: 9, completionTokens: 2)
            : FakeReply.json(status, unverified));
        final h = await _ask('gpt-6.2-sol');
        expect([h.answer, h.error, h.usage], ['Yes.', null, [(9, 2)]]);
        expect(h.thinking, isEmpty);
        expect([for (final r in http.requests) r.uri.path], ['/v1/responses', chatPath]);
        expect(http.requests.last.json.containsKey('reasoning'), isFalse);
        expect(KeyHealth.issues.value, isEmpty, reason: 'the key itself works');

        await _ask('gpt-6.2-sol');
        expect([for (final r in http.requests) r.uri.path], ['/v1/responses', chatPath, chatPath]);
      });
    }

    test('a request that is itself at fault fails with the chat error and is not remembered', () async {
      http.reset((r) => FakeReply.json(400, {
            'error': {'message': r.uri.path == chatPath ? 'Too long for chat.' : 'Too long.', 'type': 'invalid_request_error'}
          }));
      expect(((await _ask('gpt-6.2-sol')).error as OpenAIException).message, 'Too long for chat.');
      http.reset((_) => _sse(_responses({'input_tokens': 5, 'output_tokens': 2})));
      _expectAll(await _ask('gpt-6.2-sol'));
    });

    test('a busy or broken server is not asked twice', () async {
      for (final status in [429, 500, 503]) {
        http.reset((_) => FakeReply.json(status, {'error': {'message': 'Busy.'}}));
        final e = (await _ask('gpt-6.2-sol')).error as OpenAIException;
        expect((e.statusCode, e.message), (status, 'Busy.'));
        expect(http.requests, hasLength(1));
      }
    });
  });

  group('Anthropic', () {
    const model = 'claude-opus-5-6';
    List<Object> events({String stop = 'end_turn'}) => [
          {'type': 'message_start', 'message': {'model': model, 'usage': {'input_tokens': 20, 'cache_creation_input_tokens': 0, 'cache_read_input_tokens': 900, 'output_tokens': 1}}},
          {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'thinking', 'thinking': '', 'signature': ''}},
          _claude(0, 'thinking', ''),
          _claude(0, 'thinking', 'Reading the '),
          _claude(0, 'thinking', 'café notes…'),
          _claude(0, 'signature', 'EqQBCg'),
          _claude(1, 'thinking', 'Checking the total.\n\n'),
          _claude(2, 'text', 'Émilie said '),
          _claude(3, 'thinking', 'Looking twice.'),
          {'type': 'content_block_start', 'index': 4, 'content_block': {'type': 'redacted_thinking', 'data': 'EmwKAhgB'}},
          _claude(5, 'text', 'yes: 42 € [#2].'),
          _claude(6, 'thinking', 'Done.'),
          {'type': 'message_delta', 'delta': {'stop_reason': stop}, 'usage': {'output_tokens': 88}},
          {'type': 'message_stop'},
        ];

    test('asks for the summary only when wanted; caching and fallback stay', () async {
      http.reset((_) => _sse(events()));
      await _ask(model, think: false, cache: true);
      await _ask(model, cache: true);
      final [plain, thinking] = [for (final r in http.requests) r.json];
      expect(plain.containsKey('thinking'), isFalse);
      expect(thinking.remove('thinking'), {'type': 'adaptive', 'display': 'summarized'});
      expect(thinking, plain);
      expect(plain['fallbacks'], 'default');
      expect(((plain['system'] as List).first as Map)['cache_control'], {'type': 'ephemeral'});
    });

    test('never for a model that would not think by itself', () async {
      http.reset((_) => _sse(events()));
      await _ask('claude-opus-4-8');
      expect(http.requests.single.json.containsKey('thinking'), isFalse);
    });

    for (final size in [1, 7, 100000]) {
      test('answer, thinking and counts are exact in chunks of $size bytes', () async {
        http.reset((_) => _sse(events(), size: size));
        final h = await _ask(model, cache: true);
        _expectAll(h);
        expect([h.usage, h.cache], [[(20, 88)], [(0, 900)]]);
      });
    }

    test('a refusal and an error still surface', () async {
      http.reset((_) => _sse(events(stop: 'refusal')));
      expect('${(await _ask(model)).error}', contains('Claude declined this request'));
      http.reset((_) => _sse([
            _claude(0, 'thinking', 'Hm.'),
            {'type': 'error', 'error': {'type': 'overloaded_error', 'message': 'Overloaded'}},
          ]));
      final h = await _ask(model);
      expect((h.error as AiProviderException).statusCode, 529);
      expect([h.answer, h.thinking], ['', ['Hm.']]);
    });
  });

  group('Bedrock', () {
    const model = 'global.anthropic.claude-haiku-5-5';
    Map<String, Object?> think(String text) => {'reasoningContent': {'text': text}};
    final usage = _awsFrame('metadata', {
      'usage': {'inputTokens': 17, 'outputTokens': 111, 'cacheReadInputTokens': 9715, 'cacheWriteInputTokens': 0},
    });

    test('asks through additionalModelRequestFields, only when wanted', () async {
      http.reset((_) => _aws([_awsDelta(0, {'text': 'Yes.'}), usage]));
      await _ask(model, think: false, cache: true);
      await _ask(model, cache: true);
      final [plain, thinking] = [for (final r in http.requests) r.json];
      expect(plain.keys.toSet(), {'messages', 'system', 'inferenceConfig'});
      expect(thinking.remove('additionalModelRequestFields'), {
        'thinking': {'type': 'adaptive', 'display': 'summarized'},
      });
      expect(thinking, plain);
    });

    test('answer, thinking and counts are exact', () async {
      http.reset((_) => _aws([
            _awsFrame('messageStart', {'role': 'assistant'}),
            _awsDelta(0, think('')),
            _awsDelta(0, think('Reading the ')),
            _awsDelta(0, think('café notes…')),
            _awsDelta(0, {'reasoningContent': {'signature': 'CAQS'}}),
            _awsDelta(1, think('Checking the total.')),
            _awsDelta(2, {'text': 'Émilie said '}),
            _awsDelta(3, think('Looking twice.')),
            _awsDelta(4, {'text': 'yes: 42 € [#2].'}),
            _awsDelta(5, think('Done.')),
            _awsFrame('messageStop', {'stopReason': 'end_turn'}),
            usage,
          ]));
      final h = await _ask(model, cache: true);
      _expectAll(h);
      expect([h.usage, h.cache], [[(17, 111)], [(0, 9715)]]);
    });

    test('once it thought, a refusal or an error is not answered by a second run', () async {
      for (final (end, message) in [
        (_awsFrame('messageStop', {'stopReason': 'refusal'}), BedrockClient.refusalMessage),
        (_awsFrame('modelStreamErrorException', {'message': 'Broken'}, type: 'exception'), 'modelStreamErrorException: Broken'),
      ]) {
        http.reset((_) => _aws([_awsDelta(0, think('Hm.')), end, usage]));
        final h = await _ask(model);
        expect((h.error as BedrockException).message, message);
        expect(http.requests, hasLength(1), reason: message);
      }
    });

    test('once AWS accepted the question, a dropped connection never sends it again', () async {
      for (final frames in [
        <Uint8List>[],
        [_awsFrame('messageStart', {'role': 'assistant'})],
      ]) {
        http.reset((_) => FakeReply(200,
            contentType: 'application/vnd.amazon.eventstream',
            stream: () async* {
              yield* Stream.fromIterable(frames);
              throw const SocketException('Software caused connection abort');
            }()));
        final h = await _ask(model);
        expect(http.requests, hasLength(1));
        expect(describeAiError(h.error!), 'No connection');
      }
    });

    test('an AWS exception is asked again without streaming only before the model started', () async {
      final busy = _awsFrame('throttlingException', {'message': 'Too many requests'}, type: 'exception');
      FakeReply reply(FakeRequestLog r, List<Uint8List> frames) => r.uri.path.endsWith('converse-stream')
          ? _aws(frames)
          : FakeReply.json(200, {
              'output': {
                'message': {
                  'content': [
                    {'text': 'Yes.'}
                  ]
                }
              },
              'usage': {'inputTokens': 5, 'outputTokens': 1},
            });
      http.reset((r) => reply(r, [busy]));
      final before = await _ask(model);
      expect((before.answer, before.error, http.requests.length), ('Yes.', null, 2));

      http.reset((r) => reply(r, [_awsFrame('messageStart', {'role': 'assistant'}), busy]));
      final after = await _ask(model);
      expect(after.error, isA<BedrockException>());
      expect((after.answer, http.requests.length), ('', 1));
    });

    test('a refusal alone is not asked again either, and its counts arrive', () async {
      http.reset((_) => _aws([_awsFrame('messageStop', {'stopReason': 'refusal'}), usage]));
      final h = await _ask(model, think: false);
      expect((h.error as BedrockException).message, BedrockClient.refusalMessage);
      expect(http.requests, hasLength(1));
      expect(h.usage, [(17, 111)]);
    });

    test('a refusal and an error after some answer still surface', () async {
      http.reset((_) => _aws([
            _awsDelta(0, think('Hm.')),
            _awsDelta(1, {'text': 'Part'}),
            _awsFrame('messageStop', {'stopReason': 'refusal'}),
          ]));
      expect((await _ask(model)).error, isA<BedrockException>().having((e) => e.message, 'message', BedrockClient.refusalMessage));
      http.reset((_) => _aws([
            _awsDelta(1, {'text': 'Part'}),
            _awsFrame('throttlingException', {'message': 'Too many requests'}, type: 'exception'),
          ]));
      final h = await _ask(model);
      expect((h.answer, (h.error as BedrockException).message), ('Part', 'throttlingException: Too many requests'));
    });
  });

  group('Gemini', () {
    const model = 'gemini-helium';

    test('a declined answer tells the counts that came with it', () async {
      http.reset((_) => _sse([_gemini([], output: 3, finish: 'SAFETY')]));
      final h = await _ask(model);
      expect(describeAiError(h.error!), 'Model declined to answer');
      expect(h.usage, [(187, 3)]);
    });

    test('asks with includeThoughts, only when wanted', () async {
      http.reset((_) => _sse([_gemini([('Yes.', false)], output: 1)]));
      await _ask(model, think: false);
      await _ask(model);
      final [plain, thinking] = [for (final r in http.requests) r.json];
      expect(plain.keys.toSet(), {'systemInstruction', 'contents'});
      expect(thinking.remove('generationConfig'), {
        'thinkingConfig': {'includeThoughts': true},
      });
      expect(thinking, plain);
    });

    for (final size in [1, 7, 100000]) {
      test('answer, thinking and counts are exact in chunks of $size bytes', () async {
        http.reset((_) => _sse([
              _gemini([('Reading the ', true)], thoughts: 100),
              _gemini([('café notes…\n\n', true)], thoughts: 313),
              _gemini([('Checking the total.\n\n', true)], thoughts: 805),
              _gemini([('Émilie said ', false)], thoughts: 1200, output: 10),
              _gemini([('Looking twice.\n\n', true), ('yes: 42 € [#2].', false)], thoughts: 1200, output: 20),
              _gemini([('Done.', true)], thoughts: 1210, output: 20, finish: 'STOP'),
            ], size: size));
        final h = await _ask(model);
        _expectAll(h);
        expect(h.usage.last, (187, 1230));
      });
    }

    test('an answer blocked after some thinking still says so', () async {
      http.reset((_) => _sse([
            _gemini([('Hm.', true)], thoughts: 5),
            _gemini([], thoughts: 5, finish: 'SAFETY'),
          ]));
      final h = await _ask(model);
      expect((h.error as AiProviderException).message, 'Gemini declined to answer (SAFETY)');
    });
  });

  group('chat completions that send thinking by themselves', () {
    /// The recording with thinking under [wrap]'s name.
    List<Object> events(Map<String, Object?> Function(String text) wrap) => [
          _delta({'role': 'assistant', 'content': '', ...wrap('Reading the ')}),
          _delta({'content': '', ...wrap('café notes…\n\nChecking the total.')}),
          _delta({'content': 'Émilie said '}),
          _delta({'content': '', ...wrap('Looking twice.')}),
          _delta({'content': 'yes: 42 € [#2].'}),
          _delta(wrap('Done.')),
          {'choices': <Object>[], 'usage': {'prompt_tokens': 50, 'completion_tokens': 40}},
        ];
    final names = <String, Map<String, Object?> Function(String)>{
      'reasoning': (t) => {'reasoning': t},
      'reasoning_content': (t) => {'reasoning_content': t},
      'both names for the same text': (t) => {'reasoning': t, 'reasoning_content': t},
      'reasoning_details text': (t) => {
            'reasoning': null,
            'reasoning_details': [
              {'type': 'reasoning.text', 'text': t, 'index': 0},
              {'type': 'reasoning.encrypted', 'data': 'eyJl', 'index': 1},
            ]
          },
      'reasoning_details summary, next to the plain text': (t) => {
            'reasoning': t,
            'reasoning_details': [
              {'type': 'reasoning.summary', 'summary': t, 'index': 0}
            ]
          },
    };
    for (final MapEntry(key: name, value: wrap) in names.entries) {
      test('OpenRouter: $name; nothing extra is asked for', () async {
        http.reset((_) => _sse(events(wrap), done: true));
        final h = await _ask('deepseek/deepseek-v4.1-flash-1017');
        _expectAll(h);
        expect(h.usage, [(50, 40)]);
        expect(http.requests.single.json.keys.toSet(), {'model', 'stream', 'stream_options', 'messages'});
      });
    }

    test('an OpenAI-compatible server: passed on, nothing extra asked for', () async {
      http.reset((_) => _sse(events((t) => {'reasoning_content': t}), done: true));
      final thinking = <String>[];
      final answer = await OpenAiCompatibleText(baseUrl: 'https://models.example.com/v1', apiKey: 'k')
          .stream(const TextRequest(model: 'm', messages: [{'role': 'user', 'content': 'Hi'}]), onThinking: thinking.add)
          .join();
      expect((answer, thinking.join()), (_answer, _thinking));
      expect(http.requests.single.json.keys.toSet(), {'model', 'stream', 'stream_options', 'messages'});
    });
  });

  group('AnswerStreamer', () {
    Future<StreamedAnswer> collect(AnswerStreamer s, void Function(String) onThinking) => s.collect(
        () => s.open(ChatService(), 'Who?', '[#2] Emily: Yes.', const [], model: 'muse-spark-1.3', keys: _keys, onThinking: onThinking),
        estimateInputTokens: () => 1);

    test('thinking is heard but is in neither the shown nor the saved answer', () async {
      http.reset((_) => _sse(_responses({'input_tokens': 5, 'output_tokens': 230})));
      final shown = <String>[];
      final thinking = <String>[];
      final a = await collect(AnswerStreamer(onText: shown.add)..begin('muse-spark-1.3'), thinking.add);
      expect(thinking.join(), _thinking);
      expect([a.raw, a.text, a.handles], [_answer, 'Émilie said yes: 42 €.', [2]]);
      expect(shown.last, a.text);
      expect((a.inputTokens, a.outputTokens), (5, 230));
    });

    test('nothing more is heard after Stop, nor during the next answer', () async {
      final wire = StreamController<List<int>>();
      List<int> event(Object e) => utf8.encode('data: ${jsonEncode(e)}\n\n');
      http.reset((_) => FakeReply(200, stream: wire.stream, contentType: 'text/event-stream'));
      final thinking = <String>[];
      final first = Completer<void>();
      final s = AnswerStreamer(onText: (_) {})..begin('muse-spark-1.3');
      final done = collect(s, (t) {
        thinking.add(t);
        if (!first.isCompleted) first.complete();
      });
      wire.add(event(_summary(0, 0, 'Early.')));
      await first.future;
      s.stop();
      expect((await done).stopped, isTrue);
      wire.add(event(_summary(0, 1, 'Late.')));
      await pumpEventQueue();
      s.begin('muse-spark-1.3');
      wire.add(event(_summary(0, 2, 'Later.')));
      await pumpEventQueue();
      expect(thinking, ['Early.']);
      unawaited(wire.close());
    });
  });
}
