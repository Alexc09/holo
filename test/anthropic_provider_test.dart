// Anthropic (Claude API direct) as a text provider: request building,
// streaming parse, refusals, error mapping, key check, routing and pricing.
// Network faked at the Dio adapter; response shapes from Anthropic's
// Messages API reference (API version 2026-10-21).
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/settings/widgets/model_select.dart';
import 'package:holo/features/transcription/services/summary_service.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

/// An SSE body delivered in [chunkSize]-byte pieces (to cross line and
/// multi-byte boundaries).
ResponseBody _sse(String body, {int chunkSize = 1 << 20}) {
  final bytes = utf8.encode(body);
  return ResponseBody(
    Stream.fromIterable([
      for (var i = 0; i < bytes.length; i += chunkSize)
        Uint8List.fromList(bytes.sublist(i, i + chunkSize > bytes.length ? bytes.length : i + chunkSize)),
    ]),
    200,
    headers: {
      Headers.contentTypeHeader: ['text/event-stream'],
    },
  );
}

String _event(String type, Map<String, dynamic> data) => 'event: $type\ndata: ${jsonEncode({'type': type, ...data})}\n\n';

Map<String, dynamic> _message({
  List<Map<String, dynamic>> content = const [
    {'type': 'thinking', 'thinking': '', 'signature': 'sig'},
    {'type': 'text', 'text': 'Three things '},
    {'type': 'text', 'text': 'were decided.'},
  ],
  String stopReason = 'end_turn',
  Object? stopDetails,
}) =>
    {
      'id': 'msg_1',
      'type': 'message',
      'role': 'assistant',
      'model': 'claude-haiku-5-5',
      'content': content,
      'stop_reason': stopReason,
      'stop_details': stopDetails,
      'usage': {'input_tokens': 1200, 'output_tokens': 85},
    };

/// A full stream: thinking deltas (skipped), "Hello wörld" in two text
/// deltas, a ping, and usage in message_start + message_delta.
String _stream({String stopReason = 'end_turn', Object? stopDetails}) =>
    _event('message_start', {
      'message': {
        'id': 'msg_2',
        'type': 'message',
        'role': 'assistant',
        'model': 'claude-sonnet-5-6',
        'content': [],
        'usage': {'input_tokens': 25, 'output_tokens': 1},
      },
    }) +
    _event('content_block_start', {
      'index': 0,
      'content_block': {'type': 'thinking', 'thinking': ''},
    }) +
    _event('content_block_delta', {
      'index': 0,
      'delta': {'type': 'thinking_delta', 'thinking': 'hidden'},
    }) +
    _event('content_block_stop', {'index': 0}) +
    _event('ping', {}) +
    _event('content_block_start', {
      'index': 1,
      'content_block': {'type': 'text', 'text': ''},
    }) +
    _event('content_block_delta', {
      'index': 1,
      'delta': {'type': 'text_delta', 'text': 'Hello'},
    }) +
    _event('content_block_delta', {
      'index': 1,
      'delta': {'type': 'text_delta', 'text': ' wörld'},
    }) +
    _event('content_block_stop', {'index': 1}) +
    _event('message_delta', {
      'delta': {'stop_reason': stopReason, 'stop_details': stopDetails},
      'usage': {'output_tokens': 42},
    }) +
    _event('message_stop', {});

const _msgs = [
  {'role': 'user', 'content': 'What was decided?'},
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    KeyHealth.resetForTest();
  });

  group('request building', () {
    test('body: model, max_tokens, system, roles; no sampling or thinking fields', () {
      final body = AnthropicClient.buildBody(
        [
          {'role': 'user', 'content': 'q1'},
          {'role': 'assistant', 'content': 'a1'},
          {'role': 'assistant', 'content': ''}, // dropped: empty text is a 400
          {'role': 'user', 'content': 'q2'},
        ],
        model: AppConstants.anthropicHaiku,
        systemPrompt: 'Be brief.',
      );
      expect(body['model'], 'claude-haiku-5-5');
      expect(body['max_tokens'], AnthropicClient.maxTokens);
      expect(body['system'], 'Be brief.');
      expect(body['messages'], [
        {'role': 'user', 'content': 'q1'},
        {'role': 'assistant', 'content': 'a1'},
        {'role': 'user', 'content': 'q2'},
      ]);
      for (final k in ['temperature', 'top_p', 'top_k', 'thinking', 'stream']) {
        expect(body.containsKey(k), isFalse, reason: k);
      }
    });

    test('refusal fallbacks: on Fable 5.2 (and the retired 5.1) / Opus 5.6 / Sonnet 5.6, never on Haiku 5.5', () {
      for (final m in [AppConstants.anthropicFable, 'claude-fable-5-1', AppConstants.anthropicOpus, AppConstants.anthropicSonnet]) {
        expect(AnthropicClient.buildBody(_msgs, model: m)['fallbacks'], 'default', reason: m);
        expect(AnthropicClient.headersFor(m), {'anthropic-beta': 'server-side-fallback-2026-07-01'});
      }
      expect(AnthropicClient.buildBody(_msgs, model: AppConstants.anthropicHaiku).containsKey('fallbacks'), isFalse);
      expect(AnthropicClient.headersFor(AppConstants.anthropicHaiku), isEmpty);
    });

    test('POST https://api.anthropic.com/v1/messages with x-api-key and anthropic-version', () async {
      final adapter = _FakeAdapter((o) => _json(200, _message()));
      final client = AnthropicClient(apiKey: 'sk-ant-req00000000000000000000');
      client.dio.httpClientAdapter = adapter;
      final r = await client.createMessage(_msgs, model: AppConstants.anthropicSonnet, systemPrompt: 'sys');
      final req = adapter.requests.single;
      expect(req.method, 'POST');
      expect(req.uri.toString(), 'https://api.anthropic.com/v1/messages');
      expect(req.headers['x-api-key'], 'sk-ant-req00000000000000000000');
      expect(req.headers['anthropic-version'], '2026-10-21');
      expect(req.headers['anthropic-beta'], 'server-side-fallback-2026-07-01');
      expect(req.headers.containsKey('Authorization'), isFalse);
      expect((req.data as Map)['system'], 'sys');
      // Thinking block skipped, text blocks joined.
      expect(r.text, 'Three things were decided.');
      expect((r.inputTokens, r.outputTokens), (1200, 85));
    });
  });

  group('streaming', () {
    test('yields text deltas only; usage from message_start + message_delta', () async {
      final adapter = _FakeAdapter((o) => _sse(_stream()));
      final client = AnthropicClient(apiKey: 'sk-ant-stream000000000000000000');
      client.dio.httpClientAdapter = adapter;
      (int, int)? usage;
      final chunks = await client
          .createMessageStream(_msgs, model: AppConstants.anthropicSonnet, onUsage: (i, o) => usage = (i, o))
          .toList();
      expect(chunks, ['Hello', ' wörld']);
      expect(usage, (25, 42));
      final body = adapter.requests.single.data as Map;
      expect(body['stream'], isTrue);
      expect(body['max_tokens'], AnthropicClient.streamMaxTokens);
    });

    test('same result when the body arrives one byte at a time', () async {
      final adapter = _FakeAdapter((o) => _sse(_stream(), chunkSize: 1));
      final client = AnthropicClient(apiKey: 'sk-ant-bytes0000000000000000000');
      client.dio.httpClientAdapter = adapter;
      (int, int)? usage;
      final text = await client
          .createMessageStream(_msgs, model: AppConstants.anthropicHaiku, onUsage: (i, o) => usage = (i, o))
          .join();
      expect(text, 'Hello wörld');
      expect(usage, (25, 42));
    });

    test('parser: ping and unknown events ignored; a malformed line is skipped', () {
      final p = AnthropicSseParser();
      expect(p.feed('event: ping\ndata: {"type":"ping"}\n\ndata: {not json\n\n'), isEmpty);
      expect(p.feed('data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"ok"}}\n'), ['ok']);
      p.finish();
    });

    test('a mid-stream refusal throws after the partial text (never a quiet success)', () async {
      final adapter = _FakeAdapter((o) => _sse(_stream(stopReason: 'refusal', stopDetails: {'category': 'cyber'})));
      final client = AnthropicClient(apiKey: 'sk-ant-refuse00000000000000000');
      client.dio.httpClientAdapter = adapter;
      final seen = <String>[];
      Object? error;
      try {
        await for (final t in client.createMessageStream(_msgs, model: AppConstants.anthropicHaiku)) {
          seen.add(t);
        }
      } catch (e) {
        error = e;
      }
      expect(seen, ['Hello', ' wörld']);
      expect(error, isA<AnthropicException>().having((e) => e.type, 'type', 'refusal'));
      expect((error as AnthropicException).message, 'Claude declined this request (cyber)');
      expect(describeAiError(error), 'Model declined to answer');
    });

    test('a failed answer reports the counts so far; a refusal before any text reports none', () async {
      final start = _event('message_start', {
        'message': {'usage': {'input_tokens': 25, 'output_tokens': 1}},
      });
      final text = _event('content_block_delta', {'delta': {'type': 'text_delta', 'text': 'Part'}});
      final refused = _event('message_delta', {'delta': {'stop_reason': 'refusal'}, 'usage': {'output_tokens': 7}});
      final broken = _event('error', {'error': {'type': 'overloaded_error', 'message': 'Overloaded'}});
      for (final (name, body, counts) in [
        // The final output count never came: 0, not message_start's 1.
        ('cut off', start + text + broken, [(25, 0)]),
        ('refused midway', start + text + refused, [(25, 7)]),
        ('refused at once', start + refused, <(int, int)>[]),
      ]) {
        final client = AnthropicClient(apiKey: 'sk-ant-failed0000000000000000');
        client.dio.httpClientAdapter = _FakeAdapter((o) => _sse(body));
        final usage = <(int, int)>[];
        await expectLater(
          client.createMessageStream(_msgs, model: AppConstants.anthropicHaiku, onUsage: (i, o) => usage.add((i, o))).toList(),
          throwsA(isA<AnthropicException>()),
          reason: name,
        );
        expect(usage, counts, reason: name);
      }
    });

    test('an error event mid-stream throws a retryable overloaded error', () async {
      final body = _event('message_start', {
            'message': {'usage': {'input_tokens': 5, 'output_tokens': 0}},
          }) +
          _event('error', {
            'error': {'type': 'overloaded_error', 'message': 'Overloaded'},
          });
      final adapter = _FakeAdapter((o) => _sse(body));
      final client = AnthropicClient(apiKey: 'sk-ant-overload000000000000000');
      client.dio.httpClientAdapter = adapter;
      await expectLater(
        client.createMessageStream(_msgs, model: AppConstants.anthropicHaiku).toList(),
        throwsA(isA<AnthropicException>()
            .having((e) => e.isRetryable, 'retryable', isTrue)
            .having((e) => e.statusCode, 'status', 529)),
      );
    });
  });

  group('refusals and empty answers (non-streaming)', () {
    test('HTTP 200 stop_reason refusal with empty content → AnthropicException', () async {
      final adapter = _FakeAdapter((o) => _json(200, _message(content: const [], stopReason: 'refusal')));
      final client = AnthropicClient(apiKey: 'sk-ant-refuse20000000000000000');
      client.dio.httpClientAdapter = adapter;
      Object? error;
      try {
        await client.createMessage(_msgs, model: AppConstants.anthropicHaiku);
      } catch (e) {
        error = e;
      }
      expect(error, isA<AnthropicException>());
      expect((error as AnthropicException).message, AnthropicClient.refusalMessage);
      expect(error.isRetryable, isFalse);
      expect(describeAiError(error), 'Model declined to answer');
      expect(adapter.requests, hasLength(1), reason: 'a refusal is not retried');
    });

    test('a 200 with only a thinking block is an error, not an empty summary', () async {
      final adapter = _FakeAdapter((o) => _json(200, _message(content: const [
            {'type': 'thinking', 'thinking': '', 'signature': 's'}
          ], stopReason: 'max_tokens')));
      final client = AnthropicClient(apiKey: 'sk-ant-empty000000000000000000');
      client.dio.httpClientAdapter = adapter;
      await expectLater(
        client.createMessage(_msgs, model: AppConstants.anthropicHaiku),
        throwsA(isA<AnthropicException>().having((e) => e.message, 'message', 'Claude returned no answer')),
      );
    });
  });

  group('error mapping', () {
    test('401 → Key rejected, marks the Anthropic key in KeyHealth, not retried', () async {
      final adapter = _FakeAdapter((o) => _json(401, {
            'type': 'error',
            'error': {'type': 'authentication_error', 'message': 'invalid x-api-key'},
            'request_id': 'req_1',
          }));
      final client = AnthropicClient(apiKey: 'sk-ant-bad0000000000000000000');
      client.dio.httpClientAdapter = adapter;
      Object? error;
      try {
        await client.createMessage(_msgs, model: AppConstants.anthropicHaiku);
      } catch (e) {
        error = e;
      }
      expect(error, isA<AnthropicException>()
          .having((e) => e.statusCode, 'status', 401)
          .having((e) => e.type, 'type', 'authentication_error')
          .having((e) => e.isRetryable, 'retryable', isFalse));
      expect(describeAiError(error!), 'Key rejected');
      expect(adapter.requests, hasLength(1));
      await Future<void>.delayed(Duration.zero);
      expect(KeyHealth.issues.value.keys, [ApiProvider.anthropic]);
    });

    test('400 and 404 are not retried; 404 reads as Model not found', () async {
      final adapter = _FakeAdapter((o) => _json(404, {
            'type': 'error',
            'error': {'type': 'not_found_error', 'message': 'model: claude-nope'},
          }));
      final client = AnthropicClient(apiKey: 'sk-ant-404000000000000000000');
      client.dio.httpClientAdapter = adapter;
      Object? error;
      try {
        await client.createMessage(_msgs, model: 'claude-nope');
      } catch (e) {
        error = e;
      }
      expect(describeAiError(error!), 'Model not found');
      expect(adapter.requests, hasLength(1));
      expect(KeyHealth.issues.value, isEmpty);
    });

    test('streaming: a 429 before any output is a retryable Rate limited error', () async {
      final adapter = _FakeAdapter((o) => ResponseBody(
            Stream.value(Uint8List.fromList(utf8.encode(jsonEncode({
              'type': 'error',
              'error': {'type': 'rate_limit_error', 'message': 'Number of request tokens has exceeded your rate limit'},
            })))),
            429,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          ));
      final client = AnthropicClient(apiKey: 'sk-ant-429000000000000000000');
      client.dio.httpClientAdapter = adapter;
      Object? error;
      try {
        await client.createMessageStream(_msgs, model: AppConstants.anthropicHaiku).toList();
      } catch (e) {
        error = e;
      }
      expect(error, isA<AnthropicException>().having((e) => e.isRetryable, 'retryable', isTrue));
      expect((error as AnthropicException).type, 'rate_limit_error');
      expect(describeAiError(error), 'Rate limited');
    });

    test('retryable statuses: 408 / 409 / 429 / 5xx / 529 and network errors', () {
      for (final s in [408, 409, 429, 500, 503, 529]) {
        expect(AnthropicClient.isRetryableStatus(s), isTrue, reason: '$s');
      }
      for (final s in [400, 401, 402, 403, 404, 413]) {
        expect(AnthropicClient.isRetryableStatus(s), isFalse, reason: '$s');
      }
      expect(AnthropicClient.isRetryableStatus(null, DioExceptionType.connectionError), isTrue);
      expect(AnthropicClient.isRetryableStatus(null, DioExceptionType.cancel), isFalse);
    });
  });

  group('key check', () {
    test('KeyVerifier: GET /v1/models with x-api-key; 401 → invalid', () async {
      const good = 'sk-ant-good00000000000000000000';
      final adapter = _FakeAdapter((o) => o.headers['x-api-key'] == good
          ? _json(200, {
              'data': [
                {'type': 'model', 'id': 'claude-haiku-5-5'}
              ],
              'has_more': true,
            })
          : _json(401, {
              'type': 'error',
              'error': {'type': 'authentication_error', 'message': 'invalid x-api-key'},
            }));
      final v = KeyVerifier(dio: Dio()..httpClientAdapter = adapter);
      final ok = await v.verify(ApiProvider.anthropic, good);
      expect(ok.isOk, isTrue);
      expect(ok.message, 'Key works. Connected to Anthropic.');
      final req = adapter.requests.single;
      expect(req.method, 'GET');
      expect(req.uri.toString(), 'https://api.anthropic.com/v1/models?limit=1');
      expect(req.headers['anthropic-version'], '2026-10-21');

      final bad = await v.verify(ApiProvider.anthropic, 'sk-ant-bad00000000000000000000');
      expect(bad.status, KeyCheckStatus.invalid);
      expect(bad.message, ApiProvider.anthropic.keyRejectedMessage);
    });

    test('key shape is a hint only: an odd-looking key is still checked', () async {
      final adapter = _FakeAdapter((o) => _json(200, {'data': []}));
      final v = KeyVerifier(dio: Dio()..httpClientAdapter = adapter);
      final r = await v.verify(ApiProvider.anthropic, 'ant-${'x' * 40}');
      expect(r.isOk, isTrue);
      expect(adapter.requests, hasLength(1));
      expect(ApiProvider.anthropic.keyFormatError('ant-${'x' * 40}'), contains('sk-ant-'));
      expect(ApiProvider.anthropic.looksLikeKey('sk-ant-${'x' * 30}'), isTrue);
    });
  });

  group('provider wiring', () {
    test('enum, storage key, jobs, menu group', () {
      expect(ApiProvider.fromId('anthropic'), ApiProvider.anthropic);
      expect(ApiProvider.anthropic.secureStorageKey, 'anthropic_api_key');
      expect(ApiProvider.anthropic.label, 'Anthropic');
      expect(ApiProvider.anthropic.speech, isFalse);
      expect(ApiProvider.speechProviders, isNot(contains(ApiProvider.anthropic)));
      expect(ApiProvider.textProviders, contains(ApiProvider.anthropic));
      expect(kModelGroups.indexOf('Anthropic'), 1);
    });

    test('four built-in Claude models; names carry no provider suffix', () {
      final claude = AppConstants.availableModels.where((m) => m.provider == 'anthropic').toList();
      expect(claude.map((m) => m.id), ['claude-fable-5-2', 'claude-opus-5-6', 'claude-sonnet-5-6', 'claude-haiku-5-5']);
      expect(claude.map((m) => m.displayName),
          ['Claude Fable 5.2', 'Claude Opus 5.6', 'Claude Sonnet 5.6', 'Claude Haiku 5.5']);
      final groups = modelSelectItems(claude).map((i) => i.group).toSet();
      expect(groups, {'Anthropic'});
    });

    test('defaults: Gemini globally (1.1.2); Haiku 5.5 when Anthropic is the text provider', () {
      expect(AppConstants.defaultChatModel, 'gemini-3.5-flash-lite');
      expect(AppConstants.defaultTextModelFor(ApiProvider.bedrock), 'global.anthropic.claude-haiku-5-5');
      expect(AppConstants.defaultTextModelFor(ApiProvider.anthropic), 'claude-haiku-5-5');
      expect(AppConstants.defaultTagModelFor(ApiProvider.anthropic), 'claude-haiku-5-5');
      expect(AppConstants.defaultTranscriptionModelFor(ApiProvider.anthropic), AppConstants.defaultTranscriptionModel);
    });

    test('routing: Claude ids go to Anthropic, global.anthropic.* stays on Bedrock', () {
      expect(ChatService.providerOf('claude-haiku-5-5'), ApiProvider.anthropic);
      expect(ApiPricing.getProvider('claude-opus-5-6'), 'anthropic');
      expect(ChatService.providerOf('global.anthropic.claude-haiku-5-5'), ApiProvider.bedrock);
    });

    test('ChatService sends to api.anthropic.com with the Anthropic key; missing key → No API key', () async {
      const keys = ProviderKeys(anthropic: 'sk-ant-route0000000000000000000', openai: 'sk-openai-0000000000');
      final adapter = _FakeAdapter((o) => _json(200, _message()));
      AnthropicClient(apiKey: keys.anthropic!).dio.httpClientAdapter = adapter;
      final r = await ChatService().sendMessage('q', 'ctx', const [], model: AppConstants.anthropicHaiku, keys: keys);
      expect(r.text, 'Three things were decided.');
      expect(adapter.requests.single.uri.host, 'api.anthropic.com');
      expect(adapter.requests.single.headers['x-api-key'], keys.anthropic);

      Object? error;
      try {
        await ChatService().sendMessage('q', 'ctx', const [],
            model: AppConstants.anthropicHaiku, keys: const ProviderKeys(openai: 'sk-x'));
      } catch (e) {
        error = e;
      }
      expect(error, isA<MissingKeyException>());
      expect((error as MissingKeyException).provider, ApiProvider.anthropic);
      expect(describeAiError(error), 'No API key');
    });
  });

  group('pricing', () {
    test('per-1M rates for the four Claude models (and the retired Fable 5.1)', () {
      expect(ApiPricing.chatRates('claude-fable-5-2'), (8.00, 40.00));
      expect(ApiPricing.chatRates('claude-fable-5-1'), (10.00, 50.00));
      expect(ApiPricing.chatRates('claude-opus-5-6'), (4.00, 20.00));
      expect(ApiPricing.chatRates('claude-sonnet-5-6'), (2.00, 10.00));
      expect(ApiPricing.chatRates('claude-haiku-5-5'), (0.10, 0.50));
    });

    test('cost from usage', () {
      expect(ApiPricing.calculateChatCost('claude-haiku-5-5', 1000000, 1000000), closeTo(0.60, 1e-9));
      expect(ApiPricing.calculateChatCost('claude-opus-5-6', 1200, 85), closeTo(1200 * 4 / 1e6 + 85 * 20 / 1e6, 1e-12));
    });

    test('a fallback that rescued a request is billed at the answering model\'s rate', () async {
      // Fable 5.2 declined; the server re-ran it on Opus 4.8 ($5/$25).
      final rescued = _message(content: [
        {'type': 'fallback', 'from': {'model': 'claude-fable-5-2'}, 'to': {'model': 'claude-opus-4-8'}},
        {'type': 'text', 'text': 'Three things were decided.'},
      ])
        ..['model'] = 'claude-opus-4-8';
      const keys = ProviderKeys(anthropic: 'sk-ant-fallbk0000000000000000000');
      AnthropicClient(apiKey: keys.anthropic!).dio.httpClientAdapter = _FakeAdapter((o) => _json(200, rescued));
      final r = await SummaryService(chatService: ChatService()).summarize('Ben: we ship Friday.',
          model: AppConstants.anthropicFable, template: '{{transcript}}', keys: keys);
      expect(r.billedModel, 'claude-opus-4-8');
      expect(ApiPricing.getProvider(r.billedModel), 'anthropic');
      expect(ApiPricing.calculateChatCost(r.billedModel, r.inputTokens, r.outputTokens),
          closeTo(1200 * 5 / 1e6 + 85 * 25 / 1e6, 1e-12));
    });

    test('streaming: billed at the model message_start names, or a mid-stream fallback\'s target', () async {
      Future<String?> billed(String body) async {
        final client = AnthropicClient(apiKey: 'sk-ant-fbstrm${body.length}'.padRight(30, '0'));
        client.dio.httpClientAdapter = _FakeAdapter((o) => _sse(body, chunkSize: 7));
        String? id;
        await client.createMessageStream(_msgs, model: AppConstants.anthropicOpus, onBilledModel: (m) => id = m).drain<void>();
        return id;
      }

      // Pre-output fallback: message_start already names Opus 5.
      expect(await billed(_stream().replaceFirst('"claude-sonnet-5-6"', '"claude-opus-5"')), 'claude-opus-5');
      // Mid-stream fallback: a fallback block switches to Opus 4.8.
      final fallbackBlock = _event('content_block_start', {
        'index': 0,
        'content_block': {'type': 'fallback', 'from': {'model': 'claude-opus-5-6'}, 'to': {'model': 'claude-opus-4-8'}},
      });
      final midStream = _stream()
          .replaceFirst('"claude-sonnet-5-6"', '"claude-opus-5-6"')
          .replaceFirst('event: content_block_start', '${fallbackBlock}event: content_block_start');
      expect(await billed(midStream), 'claude-opus-4-8');
    });

    test('fallback-only models: display names and prices, never in a picker', () {
      final names = {for (final m in AppConstants.anthropicFallbackModels) m.id: m.displayName};
      expect(names, {
        'claude-opus-5': 'Claude Opus 5',
        'claude-opus-4-8': 'Claude Opus 4.8',
        'claude-sonnet-5': 'Claude Sonnet 5',
      });
      final pickable = AppConstants.availableModels.map((m) => m.id).toSet();
      for (final id in names.keys) {
        expect(pickable, isNot(contains(id)), reason: id);
        expect(ApiPricing.chatRates(id), isNotNull, reason: id);
        expect(ApiPricing.getProvider(id), 'anthropic', reason: id);
      }
    });

    test('the requested model\'s rate when the response names no model, or one with no known price', () async {
      expect(ApiPricing.billingModel(AppConstants.anthropicOpus, null), AppConstants.anthropicOpus);
      expect(ApiPricing.billingModel(AppConstants.anthropicOpus, ''), AppConstants.anthropicOpus);
      expect(ApiPricing.billingModel(AppConstants.anthropicOpus, 'claude-unknown-9'), AppConstants.anthropicOpus);

      final noModel = _message()..remove('model');
      final client = AnthropicClient(apiKey: 'sk-ant-nomodel000000000000000000');
      client.dio.httpClientAdapter = _FakeAdapter((o) => _json(200, noModel));
      final r = await client.createMessage(_msgs, model: AppConstants.anthropicSonnet);
      expect(r.billedModel, AppConstants.anthropicSonnet);
    });
  });
}
