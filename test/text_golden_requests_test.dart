// R3 pin: the exact request every text provider gets through ChatService
// (send, stream, checkModel, testCompatible), and what comes back: the text
// or streamed pieces, every token-count callback, the billed model, or the
// error. Recorded on the code before ChatService forwarded to
// ProviderRegistry; the golden file must not change. The one intended change:
// Meta / Deepgram (speech only) used to be sent to OpenAI with their own key
// and are now a "Model not found" error. 2026-11-21: send/openai (a one-off
// request to gpt-6-luna) gains `prompt_cache_options: {"mode": "explicit"}`,
// so it pays no cache write (one_off_no_cache_test); nothing else changed.
// 2026-11-21: Meta Muse Ember goes straight to Meta (send/meta, stream/meta
// added); in routing/table its id is muse-ember-1.0 (Meta) instead of
// meta/muse-ember (OpenRouter). Muse Voice Transcribe stays a "Model not
// found" error as text, though Meta now offers text.
// 2026-11-22 (1.1.8): the phone's text model added (send/phone: no HTTP,
// the phone engine's prompt pinned; stream/phone: chat refused).
// Key values are masked (`<key:…>`),
// so the file says which header carries which key, never a key.
//
// Regenerate (only for an intended change): UPDATE_GOLDENS=1 flutter test
// --no-pub test/text_golden_requests_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:path/path.dart' as p;
import 'package:holo/features/chat/services/chat_service.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';

const _goldenPath = 'test/text_golden_requests.golden.json';

const _keys = ProviderKeys(
  openai: 'sk-golden-openai-0000',
  anthropic: 'sk-ant-golden-0000',
  gemini: 'AIzaGoldenGemini0000',
  openrouter: 'sk-or-v1-golden-0000',
  bedrock: 'ABSKgoldenbedrock0000',
  meta: 'meta-golden-0000',
  deepgram: 'dg-golden-0000',
  bedrockRegion: 'us-west-2',
);

const _groq = 'https://api.groq.com/openai/v1';
const _groqKey = 'gsk-golden-compat-0000';

const _llama = CustomModel(
  id: 'llama-3.3-70b-versatile',
  displayName: 'Llama on Groq',
  inputPricePerMillion: 0.59,
  outputPricePerMillion: 0.79,
  provider: CustomModel.providerOpenAiCompatible,
  baseUrl: _groq,
);

/// Saved, but its address has no key.
const _keyless = CustomModel(
  id: 'my-local-model',
  displayName: 'My server',
  inputPricePerMillion: 0,
  outputPricePerMillion: 0,
  provider: CustomModel.providerOpenAiCompatible,
  baseUrl: 'https://llm.example.com/v1',
  priced: false,
);

const _nova = CustomModel(
  id: 'global.amazon.nova-2-lite-v1:0',
  displayName: 'Nova 2 Lite',
  inputPricePerMillion: 0.3,
  outputPricePerMillion: 2.5,
  provider: 'bedrock',
);

const _question = 'What was decided?';
const _context = '[#1 0:00] Ann: We need a budget.\n[#2 0:04] Ben: Approved.';
const _summary = 'Budget talk.';
const _history = [
  {'role': 'user', 'content': 'Who spoke?'},
  {'role': 'assistant', 'content': 'Ann and Ben.'},
];

// ---------------------------------------------------------------------------
// Canned answers

FakeReply _openAiAnswer() => FakeReply.json(200, {
      'choices': [
        {
          'message': {'role': 'assistant', 'content': 'The budget was approved [#2].'},
        }
      ],
      'usage': {'prompt_tokens': 120, 'completion_tokens': 9},
    });

FakeReply _openAiStream() => FakeReply.sse(['The budget', ' was approved', ' [#2].'], promptTokens: 120, completionTokens: 9);

/// [served] is the model that answered (a fallback when it differs).
FakeReply _anthropicAnswer(String served) => FakeReply.json(200, {
      'id': 'msg_1',
      'type': 'message',
      'role': 'assistant',
      'model': served,
      'content': [
        {'type': 'text', 'text': 'The budget was approved [#2].'}
      ],
      'stop_reason': 'end_turn',
      'usage': {'input_tokens': 130, 'output_tokens': 11},
    });

FakeReply _anthropicStream(String served) {
  String event(Map<String, dynamic> json) => 'event: ${json['type']}\ndata: ${jsonEncode(json)}\n\n';
  final body = StringBuffer()
    ..write(event({
      'type': 'message_start',
      'message': {
        'model': served,
        'usage': {'input_tokens': 130, 'output_tokens': 1},
      },
    }))
    ..write(event({
      'type': 'content_block_start',
      'index': 0,
      'content_block': {'type': 'text', 'text': ''},
    }))
    ..write(event({'type': 'ping'}))
    ..write(event({
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': 'The budget'},
    }))
    ..write(event({
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': ' was approved [#2].'},
    }))
    ..write(event({'type': 'content_block_stop', 'index': 0}))
    ..write(event({
      'type': 'message_delta',
      'delta': {'stop_reason': 'end_turn'},
      'usage': {'output_tokens': 11},
    }))
    ..write(event({'type': 'message_stop'}));
  return FakeReply(200, body: body.toString(), contentType: 'text/event-stream');
}

FakeReply _geminiAnswer() => FakeReply.json(200, {
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': 'The budget was approved [#2].'}
            ],
            'role': 'model',
          },
          'finishReason': 'STOP',
        }
      ],
      'usageMetadata': {'promptTokenCount': 140, 'candidatesTokenCount': 8, 'thoughtsTokenCount': 20},
    });

/// Every event carries usage, so the client reports it more than once.
FakeReply _geminiStream() {
  String event(String text, int out) => 'data: ${jsonEncode({
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': text}
              ],
              'role': 'model',
            },
          }
        ],
        'usageMetadata': {'promptTokenCount': 140, 'candidatesTokenCount': out},
      })}\n\n';
  return FakeReply(200,
      body: event('The budget', 2) + event(' was approved [#2].', 8), contentType: 'text/event-stream');
}

FakeReply _bedrockAnswer([String text = 'The budget was approved by Ann and Ben today [#2].']) =>
    FakeReply.json(200, {
      'output': {
        'message': {
          'role': 'assistant',
          'content': [
            {'text': text}
          ],
        },
      },
      'stopReason': 'end_turn',
      'usage': {'inputTokens': 150, 'outputTokens': 12},
    });

Uint8List _u32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v);
Uint8List _u16(int v) => Uint8List(2)..buffer.asByteData().setUint16(0, v);

/// One AWS event-stream frame with string headers (CRCs zeroed: not checked).
Uint8List _frame(Map<String, String> headers, Map<String, dynamic> payload) {
  final h = BytesBuilder();
  headers.forEach((name, value) {
    final v = utf8.encode(value);
    h
      ..addByte(name.length)
      ..add(utf8.encode(name))
      ..addByte(7)
      ..add(_u16(v.length))
      ..add(v);
  });
  final headerBytes = h.toBytes();
  final payloadBytes = utf8.encode(jsonEncode(payload));
  return (BytesBuilder()
        ..add(_u32(12 + headerBytes.length + payloadBytes.length + 4))
        ..add(_u32(headerBytes.length))
        ..add(_u32(0))
        ..add(headerBytes)
        ..add(payloadBytes)
        ..add(_u32(0)))
      .toBytes();
}

Uint8List _bedrockEvent(String type, Map<String, dynamic> payload) =>
    _frame({':event-type': type, ':content-type': 'application/json', ':message-type': 'event'}, payload);

FakeReply _bedrockStream({bool failAfterFirst = false}) {
  final frames = [
    _bedrockEvent('messageStart', {'role': 'assistant'}),
    _bedrockEvent('contentBlockDelta', {
      'delta': {'text': 'The budget'},
      'contentBlockIndex': 0,
    }),
    if (failAfterFirst)
      _frame({':exception-type': 'internalServerException', ':message-type': 'exception'}, {'message': 'Boom'})
    else ...[
      _bedrockEvent('contentBlockDelta', {
        'delta': {'text': ' was approved [#2].'},
        'contentBlockIndex': 0,
      }),
      _bedrockEvent('messageStop', {'stopReason': 'end_turn'}),
      _bedrockEvent('metadata', {
        'usage': {'inputTokens': 150, 'outputTokens': 12},
      }),
    ],
  ];
  return FakeReply(200,
      stream: Stream<List<int>>.fromIterable(frames), contentType: 'application/vnd.amazon.eventstream');
}

FakeReply _error(int status, String message) => FakeReply.json(status, {
      'error': {'message': message, 'type': 'invalid_request_error'},
      'message': message,
    });

// ---------------------------------------------------------------------------
// Recording

final _keyValues = [
  _keys.openai!,
  _keys.anthropic!,
  _keys.gemini!,
  _keys.openrouter!,
  _keys.bedrock!,
  _keys.meta!,
  _keys.deepgram!,
  _groqKey,
];

String _mask(String s) {
  var out = s;
  for (final k in _keyValues) {
    out = out.replaceAll(k, '<key:${_keyName(k)}>');
  }
  return out;
}

String _keyName(String k) => switch (k) {
      _ when k == _keys.openai => 'openai',
      _ when k == _keys.anthropic => 'anthropic',
      _ when k == _keys.gemini => 'gemini',
      _ when k == _keys.openrouter => 'openrouter',
      _ when k == _keys.bedrock => 'bedrock',
      _ when k == _keys.meta => 'meta',
      _ when k == _keys.deepgram => 'deepgram',
      _ => 'compatible',
    };

Map<String, dynamic> _request(FakeRequestLog r) {
  // Content-length follows the body; user-agent is Dio's; neither is ours.
  final headers = Map.fromEntries(
    (r.headers.entries.where((e) => e.key != 'content-length' && e.key != 'user-agent').toList()
          ..sort((a, b) => a.key.compareTo(b.key)))
        .map((e) => MapEntry(e.key, _mask(e.value))),
  );
  Object? body;
  try {
    body = r.body.isEmpty ? null : jsonDecode(r.body);
  } catch (_) {
    body = r.body;
  }
  return {'method': r.method, 'url': _mask(r.uri.toString()), 'headers': headers, 'body': body, 'raw': r.body};
}

String _errorOf(Object e) => switch (e) {
      MissingKeyException m => 'MissingKeyException(${m.provider.id}, ${m.modelName}): ${m.message}',
      ModelNotAvailableException m => 'ModelNotAvailableException(${m.model})',
      ArgumentError a => 'ArgumentError: ${a.message}',
      _ => '${e.runtimeType}: $e',
    };

final _results = <String, Object?>{};

/// The phone's engine: records each prompt, answers with tags.
class _PhoneEngine implements LocalLlmEngine {
  final calls = <Map<String, Object?>>[];

  @override
  Future<Map<String, Object?>> generate(Map<String, Object?> args) async {
    calls.add(args);
    return {'text': 'Budget approved.', 'backend': 'cpu', 'fellBackToCpu': false};
  }

  @override
  Future<GpuInfo> gpuStatus() async => GpuInfo.none;

  @override
  Future<void> cancel(int callId) async {}

  @override
  Future<void> clearCrash() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final update = Platform.environment['UPDATE_GOLDENS'] == '1';
  final golden = update || !File(_goldenPath).existsSync()
      ? <String, dynamic>{}
      : jsonDecode(File(_goldenPath).readAsStringSync()) as Map<String, dynamic>;

  setUp(() {
    mockStorage();
    OpenAICompatibleClient.resetForTest();
    CustomModelStore.setForTest(const [_llama, _keyless, _nova]);
    CustomModelKeys.setForTest(const {_groq: _groqKey});
  });

  tearDown(() {
    CustomModelStore.setForTest(const []);
    CustomModelKeys.setForTest(const {});
  });

  tearDownAll(() {
    if (!update) return;
    File(_goldenPath).writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(_results)}\n');
  });

  void check(String name, Map<String, Object?> record) {
    final canonical = jsonDecode(jsonEncode(record));
    _results[name] = canonical;
    if (update) return;
    expect(golden.containsKey(name), isTrue, reason: 'no golden for "$name" (run with UPDATE_GOLDENS=1)');
    expect(canonical, golden[name], reason: name);
  }

  /// The n-th request gets the n-th reply (the last one from then on).
  void answerWith(List<FakeReply> replies) {
    var i = 0;
    http.reset((_) => replies[i < replies.length ? i++ : replies.length - 1]);
  }

  /// sendMessage for [model]; [replies] answer the requests in turn.
  Future<void> send(String name, String model, List<FakeReply> replies, {ProviderKeys? keys = _keys}) async {
    answerWith(replies);
    Object? result;
    try {
      final r = await ChatService().sendMessage(_question, _context, _history,
          model: model, keys: keys, summary: _summary, citations: true);
      result = {'text': r.text, 'inputTokens': r.inputTokens, 'outputTokens': r.outputTokens, 'billedModel': r.billedModel};
    } catch (e) {
      result = {'error': _errorOf(e)};
    }
    check(name, {'requests': http.requests.map(_request).toList(), 'result': result});
  }

  /// sendMessageStream for [model]: pieces, callbacks, and where an error
  /// surfaced (thrown by the call itself, or through the stream).
  Future<void> stream(String name, String model, List<FakeReply> replies,
      {ProviderKeys? keys = _keys, String? system}) async {
    answerWith(replies);
    final pieces = <String>[];
    final usage = <List<int>>[];
    final billed = <String>[];
    Object? error;
    var thrownByCall = false;
    Stream<String> s;
    try {
      s = ChatService().sendMessageStream(_question, _context, _history,
          model: model,
          keys: keys,
          summary: _summary,
          citations: true,
          system: system,
          onUsage: (a, b) => usage.add([a, b]),
          onBilledModel: billed.add);
    } catch (e) {
      thrownByCall = true;
      error = e;
      s = const Stream.empty();
    }
    try {
      await for (final p in s) {
        pieces.add(p);
      }
    } catch (e) {
      error = e;
    }
    check(name, {
      'requests': http.requests.map(_request).toList(),
      'result': {
        'pieces': pieces,
        'usage': usage,
        'billedModel': billed,
        if (error != null) 'error': _errorOf(error),
        if (error != null) 'thrownByCall': thrownByCall,
      },
    });
  }

  Future<void> checkModel(String name, String model, ApiProvider provider, List<FakeReply> replies,
      {ProviderKeys keys = _keys}) async {
    answerWith(replies);
    Object? result;
    try {
      await ChatService().checkModel(model, provider, keys);
      result = 'ok';
    } catch (e) {
      result = {'error': _errorOf(e)};
    }
    check(name, {'requests': http.requests.map(_request).toList(), 'result': result});
  }

  group('send', () {
    test('OpenAI', () => send('send/openai', 'gpt-6-luna', [_openAiAnswer()]));
    test('OpenRouter', () => send('send/openrouter', AppConstants.openRouterDeepSeek, [_openAiAnswer()]));
    test('OpenAI-compatible custom model (own key, own address)',
        () => send('send/compatible', _llama.id, [_openAiAnswer()]));
    test('Anthropic with a fallback model: billed at the model that answered',
        () => send('send/anthropic-opus-fallback', AppConstants.anthropicOpus, [_anthropicAnswer(AppConstants.anthropicSonnet)]));
    test('Anthropic without fallbacks',
        () => send('send/anthropic-haiku', AppConstants.anthropicHaiku, [_anthropicAnswer(AppConstants.anthropicHaiku)]));
    test('Bedrock (region from keys)', () => send('send/bedrock', AppConstants.bedrockFable, [_bedrockAnswer()]));
    test('Bedrock default region', () => send('send/bedrock-default-region', 'global.anthropic.claude-haiku-5-5',
        [_bedrockAnswer()], keys: const ProviderKeys(bedrock: 'ABSKgoldenbedrock0000')));
    test('Bedrock custom model', () => send('send/bedrock-custom', _nova.id, [_bedrockAnswer()]));
    test('Gemini', () => send('send/gemini', AppConstants.geminiFlashLite, [_geminiAnswer()]));
    test('Meta Muse Ember (no cache opt-out: Meta has none)',
        () => send('send/meta', AppConstants.metaMuseEmber, [_openAiAnswer()]));
  });

  group('stream', () {
    test('OpenAI', () => stream('stream/openai', 'gpt-6-luna', [_openAiStream()]));
    test('OpenAI with a whole system prompt (Ask across recordings)',
        () => stream('stream/openai-system', 'gpt-6-luna', [_openAiStream()], system: 'Answer from these notes.'));
    test('OpenRouter', () => stream('stream/openrouter', AppConstants.openRouterDeepSeek, [_openAiStream()]));
    test('OpenAI-compatible custom model', () => stream('stream/compatible', _llama.id, [_openAiStream()]));
    test('OpenAI-compatible: refuses stream_options, then streaming, then answers whole',
        () => stream('stream/compatible-fallbacks', _llama.id,
            [_error(400, 'stream_options not supported'), _error(400, 'stream not supported'), _openAiAnswer()]));
    test('Anthropic with a fallback model',
        () => stream('stream/anthropic-opus-fallback', AppConstants.anthropicOpus, [_anthropicStream(AppConstants.anthropicSonnet)]));
    test('Anthropic without fallbacks',
        () => stream('stream/anthropic-haiku', AppConstants.anthropicHaiku, [_anthropicStream(AppConstants.anthropicHaiku)]));
    test('Bedrock', () => stream('stream/bedrock', AppConstants.bedrockFable, [_bedrockStream()]));
    test('Bedrock: stream refused before the first token → non-streaming answer in word pieces',
        () => stream('stream/bedrock-fallback', AppConstants.bedrockFable,
            [_error(400, 'converse-stream refused'), _bedrockAnswer()]));
    test('Bedrock: a failure after the first token is not retried',
        () => stream('stream/bedrock-fail-after-first', AppConstants.bedrockFable, [_bedrockStream(failAfterFirst: true)]));
    test('Gemini (usage on every event)', () => stream('stream/gemini', AppConstants.geminiFlashLite, [_geminiStream()]));
    test('Meta Muse Ember', () => stream('stream/meta', AppConstants.metaMuseEmber, [_openAiStream()]));
  });

  group('checkModel', () {
    test('Bedrock custom model', () => checkModel('check/bedrock', _nova.id, ApiProvider.bedrock, [_bedrockAnswer('OK')]));
    test('Bedrock default region', () => checkModel('check/bedrock-default-region', _nova.id, ApiProvider.bedrock,
        [_bedrockAnswer('OK')], keys: const ProviderKeys(bedrock: 'ABSKgoldenbedrock0000')));
    test('OpenRouter custom model',
        () => checkModel('check/openrouter', 'qwen/qwen-3-max', ApiProvider.openrouter, [_openAiAnswer()]));
    test('no key', () => checkModel('check/bedrock-no-key', _nova.id, ApiProvider.bedrock, [_bedrockAnswer('OK')],
        keys: const ProviderKeys(openai: 'sk-golden-openai-0000')));
    for (final p in ApiProvider.values) {
      if (p == ApiProvider.bedrock || p == ApiProvider.openrouter) continue;
      test('not a custom-model provider: ${p.id}',
          () => checkModel('check/${p.id}', 'some-model', p, [_openAiAnswer()]));
    }
    test('testCompatible (Test connection)', () async {
      http.reset((_) => _openAiAnswer());
      await ChatService().testCompatible(_groq, _groqKey, _llama.id);
      check('check/testCompatible', {'requests': http.requests.map(_request).toList()});
    });
  });

  group('routing errors', () {
    test('unknown model: send', () => send('error/unknown-send', 'gpt-0-gone', [_openAiAnswer()]));
    test('unknown model: stream', () => stream('error/unknown-stream', 'gpt-0-gone', [_openAiStream()]));
    test('no keys at all: send', () => send('error/no-keys-send', 'gpt-6-luna', [_openAiAnswer()], keys: null));
    test('missing provider key: send',
        () => send('error/missing-key-send', AppConstants.anthropicHaiku, [_openAiAnswer()],
            keys: const ProviderKeys(openai: 'sk-golden-openai-0000')));
    test('missing provider key: stream',
        () => stream('error/missing-key-stream', AppConstants.geminiFlashLite, [_openAiStream()],
            keys: const ProviderKeys(openai: 'sk-golden-openai-0000')));
    test('OpenAI-compatible model without its key: send',
        () => send('error/compatible-no-key-send', _keyless.id, [_openAiAnswer()]));
    test('OpenAI-compatible model without its key: stream',
        () => stream('error/compatible-no-key-stream', _keyless.id, [_openAiStream()]));
    // Speech models are no text models: R3 made these an error instead of
    // a request to OpenAI signed with the Meta / Deepgram key. Meta offers
    // text too (Muse Ember), but its speech model still isn't one.
    test('Meta (speech only): send', () => send('error/meta-send', AppConstants.transcriptionModelMuse, [_openAiAnswer()]));
    test('Meta (speech only): stream',
        () => stream('error/meta-stream', AppConstants.transcriptionModelMuse, [_openAiStream()]));
    test('Deepgram (speech only): send',
        () => send('error/deepgram-send', AppConstants.transcriptionModelDeepgram, [_openAiAnswer()]));
    test('Deepgram (speech only): stream',
        () => stream('error/deepgram-stream', AppConstants.transcriptionModelDeepgram, [_openAiStream()]));
  });

  group('providerOf / hasKeyFor', () {
    test('routing table', () {
      final ids = [
        'gpt-6-luna',
        AppConstants.anthropicOpus,
        AppConstants.bedrockFable,
        AppConstants.geminiFlashLite,
        AppConstants.openRouterDeepSeek,
        AppConstants.metaMuseEmber,
        _llama.id,
        _keyless.id,
        _nova.id,
        AppConstants.transcriptionModelMuse,
        AppConstants.transcriptionModelDeepgram,
        'gpt-0-gone',
      ];
      check('routing/table', {
        for (final id in ids)
          id: {
            'provider': ChatService.providerOf(id)?.id,
            'hasKey': ChatService.hasKeyFor(id, _keys),
            'hasKeyOpenAiOnly': ChatService.hasKeyFor(id, const ProviderKeys(openai: 'sk-golden-openai-0000')),
          },
      });
    });
  });

  test('ProviderRegistry: one adapter per company, capabilities', () {
    final cases = {
      'gpt-6-luna': (ApiProvider.openai, false, true),
      AppConstants.anthropicOpus: (ApiProvider.anthropic, true, true),
      AppConstants.bedrockFable: (ApiProvider.bedrock, false, true),
      AppConstants.geminiFlashLite: (ApiProvider.gemini, false, true),
      AppConstants.openRouterDeepSeek: (ApiProvider.openrouter, false, true),
      AppConstants.metaMuseEmber: (ApiProvider.meta, false, true),
      _llama.id: (ApiProvider.openaiCompatible, false, false),
    };
    cases.forEach((id, want) {
      final c = ProviderRegistry.text(id, _keys);
      expect((c.provider, c.capabilities.servedModelFallback, c.capabilities.usageInStream), want, reason: id);
    });
    expect(ProviderRegistry.textOn(ApiProvider.bedrock, _keys).provider, ApiProvider.bedrock);
    expect(ProviderRegistry.textOn(ApiProvider.openrouter, _keys).provider, ApiProvider.openrouter);
  });

  // 1.1.8: the phone's text models (PhoneText over LocalLlm). Nothing goes
  // over HTTP; the pinned request is what the phone's engine gets.
  group('phone', () {
    late _PhoneEngine engine;
    late Directory models;
    late LocalLlm before;

    setUp(() {
      engine = _PhoneEngine();
      models = Directory.systemTemp.createTempSync('golden_phone');
      final store = LocalModelStore(models);
      File('${store.dirOf(phoneModelFacts.textPackForPick(AppConstants.tagModelLocal)!).path}/.ok').createSync(recursive: true);
      before = LocalLlm.instance;
      LocalLlm.instance =
          LocalLlm(engine: engine, store: () async => store, settings: () async => const LocalAiSettings(threads: 4));
    });
    tearDown(() {
      LocalLlm.instance = before;
      models.deleteSync(recursive: true);
    });

    Map<String, Object?> phoneCall(Map<String, Object?> args) => {
          for (final e in args.entries)
            if (e.key != 'callId') e.key: e.key == 'modelPath' ? p.basename(e.value as String) : e.value,
        };

    test('tags model: one prompt to the phone, no key, nothing over HTTP', () async {
      answerWith([_openAiAnswer()]);
      final r = await ChatService()
          .sendMessage(_question, _context, const [], model: AppConstants.tagModelLocal, keys: ProviderKeys.none);
      check('send/phone', {
        'requests': http.requests.map(_request).toList(),
        'phone': engine.calls.map(phoneCall).toList(),
        'result': {'text': r.text, 'inputTokens': r.inputTokens, 'outputTokens': r.outputTokens, 'billedModel': r.billedModel},
      });
    });

    test('no chat on the phone: a chat stream is refused, nothing runs',
        () => stream('stream/phone', AppConstants.tagModelLocal, [_openAiStream()], keys: ProviderKeys.none)
            .then((_) => expect(engine.calls, isEmpty)));
  });

  test('golden file has no stale entries', () {
    if (update) return;
    expect(golden.keys.toSet().difference(_results.keys.toSet()), isEmpty);
  });
}
