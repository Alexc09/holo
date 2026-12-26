// OpenAI-compatible custom models (1.1.5): base URL rules, the key kept per
// address in secure storage and never exported, routing to the address with
// its own Bearer key, the streaming fallback, Test connection's sentences,
// unknown cost for unpriced models, a restore without the key ("Needs a key"),
// and where the model shows up (summary/chat/tag pickers, never speech).
// r1 QA fixes: a bad key answered with 400 (Gemini's array body) reads as
// the key, no request without a key, Base URL normalized on blur, exact
// prices in the list, and "Charged by <host>".
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/model_names.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/widgets/report_ai_tray.dart';
import 'package:holo/features/settings/providers/custom_models_provider.dart';
import 'package:holo/features/settings/screens/custom_models_page.dart';
import 'package:holo/features/settings/screens/usage_stats_screen.dart';
import 'package:holo/features/settings/widgets/custom_model_tray.dart';
import 'package:holo/features/transcription/services/summary_service.dart';

import 'support/app_harness.dart';
import 'support/platform_mocks.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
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

ResponseBody _reply(String text) => _json(200, {
      'choices': [
        {
          'message': {'role': 'assistant', 'content': text},
        },
      ],
      'usage': {'prompt_tokens': 1000, 'completion_tokens': 500},
    });

const _groq = 'https://api.groq.com/openai/v1';
const _key = 'gsk-secret-test-key-1234';

const _llama = CustomModel(
  id: 'llama-3.3-70b-versatile',
  displayName: 'Llama on Groq',
  inputPricePerMillion: 0.59,
  outputPricePerMillion: 0.79,
  provider: CustomModel.providerOpenAiCompatible,
  baseUrl: _groq,
);

const _unpriced = CustomModel(
  id: 'my-local-model',
  displayName: 'My server',
  inputPricePerMillion: 0,
  outputPricePerMillion: 0,
  provider: CustomModel.providerOpenAiCompatible,
  baseUrl: 'https://llm.example.com/v1',
  priced: false,
);

/// The adapter that answers every request the compat client for
/// ([baseUrl], [key]) sends. OpenAIClient shares one Dio per (base URL,
/// key), so a client made here is the one ChatService uses.
_FakeAdapter _prime(String baseUrl, String key, ResponseBody Function(RequestOptions o) handler) {
  final adapter = _FakeAdapter(handler);
  OpenAICompatibleClient(baseUrl: baseUrl, apiKey: key).dio.httpClientAdapter = adapter;
  return adapter;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    mockStorage();
    OpenAICompatibleClient.resetForTest();
    CustomModelStore.setForTest(const [_llama, _unpriced]);
    CustomModelKeys.setForTest(const {_groq: _key});
  });

  tearDown(() {
    CustomModelStore.setForTest(const []);
    CustomModelKeys.setForTest(const {});
  });

  group('base URL', () {
    test('a valid https address is kept, trailing slash and /chat/completions removed', () {
      expect(CustomModel.parseBaseUrl('https://api.groq.com/openai/v1').url, _groq);
      expect(CustomModel.parseBaseUrl(' https://api.groq.com/openai/v1/ ').url, _groq);
      expect(CustomModel.parseBaseUrl('https://api.groq.com/openai/v1/chat/completions').url, _groq);
      expect(CustomModel.parseBaseUrl('https://API.Groq.com/openai/v1/Chat/Completions/').url, _groq);
      expect(CustomModel.parseBaseUrl('https://my.server:8443/v1').url, 'https://my.server:8443/v1');
    });

    test('http is refused with the encrypted-connections sentence', () {
      final r = CustomModel.parseBaseUrl('http://api.groq.com/openai/v1');
      expect(r.url, isNull);
      expect(r.error, 'Use an https:// address. holo only sends your data over encrypted connections.');
    });

    test('spaces, a missing host, credentials, no scheme and a query are refused', () {
      for (final bad in [
        'https://api.groq.com/open ai/v1',
        'https://',
        'https://user:pass@api.groq.com/openai/v1',
        'api.groq.com/openai/v1',
        'https://api.groq.com/openai/v1?key=1',
        '',
      ]) {
        final r = CustomModel.parseBaseUrl(bad);
        expect(r.url, isNull, reason: bad);
        expect(r.error, isNotNull, reason: bad);
      }
      expect(CustomModel.parseBaseUrl('https://user:pass@api.groq.com/v1').error, contains('user name or password'));
      expect(CustomModel.parseBaseUrl('https://api.groq.com/open ai').error, contains('spaces'));
    });

    test('the client itself refuses a non-https address', () {
      expect(() => OpenAICompatibleClient(baseUrl: 'http://api.groq.com/openai/v1', apiKey: _key), throwsArgumentError);
    });

    test('a stored entry without a valid https base URL is dropped, not routed', () {
      final json = _llama.toJson()..['base_url'] = 'http://api.groq.com/openai/v1';
      expect(CustomModel.fromJson(json), isNull);
      expect(CustomModel.fromJson(_llama.toJson())?.baseUrl, _groq);
    });
  });

  group('key never leaves the phone in a backup', () {
    test('the settings export carries base URL, id, name, prices and provider, never the key', () async {
      SharedPreferences.setMockInitialValues({
        PrefKeys.customModels: [jsonEncode(_llama.toJson()), jsonEncode(_unpriced.toJson())],
      });
      FlutterSecureStorage.setMockInitialValues({CustomModelKeys.storageKey: jsonEncode({_groq: _key})});
      await CustomModelStore.load();
      await CustomModelKeys.load();
      expect(CustomModelKeys.keyForModel(_llama.id), _key, reason: 'the key is in secure storage');

      final exported = jsonEncode(await BackupService().buildSettingsMap());
      expect(exported, isNot(contains(_key)));
      expect(exported, isNot(contains(CustomModelKeys.storageKey)));
      expect(exported, contains(_groq));
      expect(exported, contains(_llama.id));
      expect(exported, contains(_llama.displayName));
      expect(exported, contains(CustomModel.providerOpenAiCompatible));
      expect(exported, contains('0.59'));
      final entry = jsonEncode(_llama.toJson());
      expect(entry, isNot(contains(_key)));
    });

    test('restoring without the key: no key, "No key for …" on use, stale keys pruned, no crash', () async {
      // Another address's key is on the phone; the backup has only Groq.
      CustomModelKeys.setForTest(const {'https://old.example.com/v1': 'old-key'});
      await BackupService().applySettingsMap({
        'version': 1,
        'custom_models': [jsonEncode(_llama.toJson())],
      });
      expect(CustomModelStore.byId(_llama.id)?.baseUrl, _groq);
      expect(CustomModelKeys.keyForModel(_llama.id), isNull);
      expect(CustomModelKeys.all, isEmpty, reason: 'no model uses the old address any more');
      expect(ChatService.hasKeyFor(_llama.id, ProviderKeys.none), isFalse);

      await expectLater(
        ChatService().sendMessage('Hi', 'transcript', const [], model: _llama.id, keys: ProviderKeys.none),
        throwsA(isA<MissingKeyException>().having((e) => e.message, 'message', contains('No key for Llama on Groq'))),
      );
    });
  });

  group('routing', () {
    test('a chat goes to <base URL>/chat/completions with that address’s Bearer key and core params only', () async {
      final adapter = _prime(_groq, _key, (o) => _reply('Hello from Groq'));
      final reply = await ChatService().sendMessage(
        'What was decided?',
        'transcript text',
        const [],
        model: _llama.id,
        // The built-in keys must not be used for it.
        keys: const ProviderKeys(openai: 'sk-openai', openrouter: 'sk-or'),
      );
      expect(reply.text, 'Hello from Groq');
      expect(adapter.requests, hasLength(1));
      final r = adapter.requests.single;
      expect(r.uri.toString(), '$_groq/chat/completions');
      expect(r.headers['Authorization'], 'Bearer $_key');
      final body = r.data as Map<String, dynamic>;
      expect(body['model'], _llama.id);
      expect(body.keys.toSet().difference({'model', 'messages', 'stream', 'max_tokens'}), isEmpty,
          reason: 'no temperature, reasoning_effort or max_completion_tokens');
      expect(r.followRedirects, isFalse);
    });

    test('ChatService.providerOf sends it to OpenAI-compatible, not a built-in provider', () {
      expect(ChatService.providerOf(_llama.id), ApiProvider.openaiCompatible);
      expect(ApiPricing.knownProvider(_llama.id), CustomModel.providerOpenAiCompatible);
    });

    test('streaming: refused stream_options, then refused streaming, falls back to one plain request and remembers it',
        () async {
      final adapter = _prime(_groq, _key, (o) {
        final body = o.data as Map<String, dynamic>;
        if (body['stream'] == true) return _json(400, {'error': {'message': 'stream not supported'}});
        return _reply('Plain answer');
      });
      final usage = <(int, int)>[];
      final chunks = await ChatService()
          .sendMessageStream('Hi', 'transcript', const [],
              model: _llama.id, keys: ProviderKeys.none, onUsage: (i, o) => usage.add((i, o)))
          .toList();
      expect(chunks.join(), 'Plain answer');
      expect(adapter.requests, hasLength(3));
      final bodies = [for (final r in adapter.requests) r.data as Map<String, dynamic>];
      expect(bodies[0]['stream_options'], isNotNull);
      expect(bodies[1].containsKey('stream_options'), isFalse);
      expect(bodies[1]['stream'], isTrue);
      expect(bodies[2]['stream'], isNot(true));
      expect(usage, [(1000, 500)]);

      adapter.requests.clear();
      final again = await ChatService()
          .sendMessageStream('Again', 'transcript', const [], model: _llama.id, keys: ProviderKeys.none)
          .toList();
      expect(again.join(), 'Plain answer');
      expect(adapter.requests, hasLength(1), reason: 'straight to the plain request this time');
    });

    test('streaming works as usual when the address supports it', () async {
      final adapter = _prime(_groq, _key, (o) => ResponseBody.fromString(
            'data: {"choices":[{"delta":{"content":"Hel"}}]}\n\n'
            'data: {"choices":[{"delta":{"content":"lo"}}]}\n\n'
            'data: {"choices":[],"usage":{"prompt_tokens":10,"completion_tokens":2}}\n\n'
            'data: [DONE]\n\n',
            200,
            headers: {
              Headers.contentTypeHeader: ['text/event-stream'],
            },
          ));
      final chunks = await ChatService()
          .sendMessageStream('Hi', 'transcript', const [], model: _llama.id, keys: ProviderKeys.none)
          .toList();
      expect(chunks.join(), 'Hello');
      expect(adapter.requests, hasLength(1));
    });
  });

  group('Test connection', () {
    const base = 'https://test.example.com/v1';

    test('a reply passes, with a 16-token cap and one try', () async {
      final adapter = _prime(base, 'k1', (o) => _reply('OK'));
      await ChatService().testCompatible(base, 'k1', 'some-model');
      final r = adapter.requests.single;
      expect(r.uri.toString(), '$base/chat/completions');
      expect(r.headers['Authorization'], 'Bearer k1');
      expect((r.data as Map)['max_tokens'], OpenAICompatibleClient.testMaxTokens);
    });

    Future<String> failure(ResponseBody Function(RequestOptions o) handler, {String key = 'k2'}) async {
      final adapter = _prime(base, key, handler);
      try {
        await ChatService().testCompatible(base, key, 'some-model');
      } catch (e) {
        expect(adapter.requests, hasLength(1), reason: 'never retried');
        return OpenAICompatibleClient.describeTestFailure(e);
      }
      fail('expected the test to fail');
    }

    test('401 and 403: the key was refused', () async {
      expect(await failure((o) => _json(401, {'error': {'message': 'Invalid API Key'}})),
          'The key was refused. Check that you copied all of it.');
      expect(await failure((o) => _json(403, {'error': {'message': 'Forbidden'}}), key: 'k3'),
          'The key was refused. Check that you copied all of it.');
    });

    test('404: no model or endpoint at that address', () async {
      expect(await failure((o) => _json(404, {'error': {'message': 'model not found'}})),
          'No model or endpoint at that address: check the base URL and model ID.');
    });

    test('429: too many requests or out of credit', () async {
      expect(await failure((o) => _json(429, {'error': {'message': 'Rate limit'}})),
          'Too many requests, or your account is out of credit. Try again in a minute.');
    });

    test('a web page instead of JSON: not OpenAI-compatible', () async {
      final msg = await failure((o) => ResponseBody.fromString(
            '<html><body>Welcome</body></html>',
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html'],
            },
          ));
      expect(msg, 'That address didn’t answer like an OpenAI-compatible API.');
    });

    test('JSON of the wrong shape: not OpenAI-compatible', () async {
      expect(await failure((o) => _json(200, {'hello': 'world'})),
          'That address didn’t answer like an OpenAI-compatible API.');
    });

    test('a redirect is not followed', () async {
      expect(await failure((o) => ResponseBody.fromString('', 301, headers: {
                'location': ['https://elsewhere.example.com/v1/chat/completions'],
              })),
          'That address redirects somewhere else. Enter the final address, starting with https://.');
    });

    // Gemini's OpenAI-compatible endpoint, verbatim shape (r1 QA showed
    // "The service refused the request (error 400). Check the model ID.").
    const geminiBadKey = [
      {
        'error': {
          'code': 400,
          'message': 'API key not valid. Please pass a valid API key.',
          'status': 'INVALID_ARGUMENT',
          'details': [
            {'@type': 'type.googleapis.com/google.rpc.ErrorInfo', 'reason': 'API_KEY_INVALID'},
          ],
        },
      },
    ];

    test('400 with an error ARRAY about the key (Gemini): the key was refused', () async {
      expect(await failure((o) => _json(400, geminiBadKey), key: 'k4'), OpenAICompatibleClient.keyRefusedMessage);
      expect(OpenAICompatibleClient.keyRefusedMessage, 'The key was refused. Check that you copied all of it.');
    });

    test('400 with an error OBJECT about the key: the key was refused, by message or by code', () async {
      expect(await failure((o) => _json(400, {'error': {'message': 'Missing or invalid Authorization header'}}), key: 'k5'),
          isNot(OpenAICompatibleClient.keyRefusedMessage),
          reason: 'nothing about a key, an auth or a permission: stays the generic 400');
      expect(
          await failure((o) => _json(400, {'error': {'message': 'Invalid API Key', 'type': 'invalid_request_error'}}),
              key: 'k6'),
          OpenAICompatibleClient.keyRefusedMessage);
      expect(
          await failure((o) => _json(400, {'error': {'message': 'Request rejected', 'code': 'invalid_api_key'}}),
              key: 'k7'),
          OpenAICompatibleClient.keyRefusedMessage);
      expect(
          await failure((o) => _json(400, {'error': {'message': 'Denied', 'status': 'UNAUTHENTICATED'}}), key: 'k8'),
          OpenAICompatibleClient.keyRefusedMessage);
      // A 400 about something else still says what the service said.
      expect(await failure((o) => _json(400, [{'error': {'message': 'model is required'}}]), key: 'k9'),
          'The service refused the request (error 400): model is required');
      // An "API key" quota message on a 429 is not a refused key.
      expect(await failure((o) => _json(429, {'error': {'message': 'API key quota exceeded'}}), key: 'k10'),
          'Too many requests, or your account is out of credit. Try again in a minute.');
    });

    test('at run time a 400 about the key reads "Key rejected" (chat toast names the host), sent once', () async {
      final adapter = _prime(_groq, _key, (o) => _json(400, geminiBadKey));
      Object? error;
      try {
        await ChatService().sendMessageStream('Hi', 'transcript', const [], model: _llama.id, keys: ProviderKeys.none).toList();
      } catch (e) {
        error = e;
      }
      expect(error, isA<OpenAIException>());
      expect(adapter.requests, hasLength(1), reason: 'a refused key is not a stream-shape refusal: no fallback retries');
      expect(describeAiError(error!), 'Key rejected');
      final f = ChatViewModel.describeFailure(error, ApiProvider.openaiCompatible, modelId: _llama.id);
      expect(f.title, 'api.groq.com refused the key');
      expect(f.fix, ChatErrorFix.customModels);

      // The summary's non-streaming request too.
      adapter.requests.clear();
      try {
        await OpenAICompatibleClient(baseUrl: _groq, apiKey: _key).chatCompletion(const [
          {'role': 'user', 'content': 'Hi'},
        ], model: _llama.id, maxAttempts: 1);
        fail('expected a refusal');
      } on OpenAIException catch (e) {
        expect(e.keyRefused, isTrue);
        expect(e.message, 'API key not valid. Please pass a valid API key.');
        expect(describeAiError(e), 'Key rejected');
      }
    });

    test('network and certificate failures read plainly', () {
      expect(OpenAICompatibleClient.describeTestFailure(const SocketException('Failed host lookup')),
          'Couldn’t reach that address. Check the base URL and your connection.');
      expect(OpenAICompatibleClient.describeTestFailure(const HandshakeException('CERTIFICATE_VERIFY_FAILED')),
          'That address’s security certificate isn’t valid, so holo didn’t send anything.');
      expect(
          OpenAICompatibleClient.describeTestFailure(
              DioException(requestOptions: RequestOptions(), type: DioExceptionType.badCertificate)),
          'That address’s security certificate isn’t valid, so holo didn’t send anything.');
      expect(OpenAICompatibleClient.describeTestFailure(OpenAIException('boom', statusCode: 503)),
          'The service had a problem on its side (error 503). Try again later.');
    });
  });

  group('cost', () {
    test('a priced model is tracked from its usage at the prices entered', () {
      expect(ApiPricing.costUnknown(_llama.id), isFalse);
      expect(ApiPricing.calculateChatCost(_llama.id, 1000000, 1000000), closeTo(0.59 + 0.79, 1e-9));
      final est = ApiPricing.estimateTagCost(_llama.id);
      expect(est.unknown, isFalse);
      expect(est.label, isNot(ApiPricing.costUnknownLabel));
    });

    test('an unpriced model says Cost unknown, never \$0', () {
      expect(ApiPricing.costUnknown(_unpriced.id), isTrue);
      expect(ApiPricing.chatRates(_unpriced.id), isNull);
      final est = ApiPricing.estimateSummaryCost(modelId: _unpriced.id, transcriptChars: 4000);
      expect(est.unknown, isTrue);
      expect(est.label, 'Cost unknown');
      expect(ApiPricing.rowCostUnknown(CustomModel.providerOpenAiCompatible, 0), isTrue);
      expect(ApiPricing.rowCostUnknown(CustomModel.providerOpenAiCompatible, 0.02), isFalse);
      expect(ApiPricing.rowCostUnknown('openai', 0), isFalse);
      expect(ApiPricing.answerCostUnknown(_unpriced.id, 0), isTrue);
      expect(ApiPricing.answerCostUnknown(_llama.id, 0.002), isFalse);
      expect(ApiPricing.costSoFarSuffix(0, unknown: true), ' · cost unknown');
      expect(ApiPricing.costSoFarSuffix(0.03, unknown: true), ' · \$0.03 + unknown so far');
      expect(ApiPricing.costSoFarSuffix(0.03), ' · \$0.03 so far');
    });

    test('list prices keep a third decimal when they have one, money style otherwise', () {
      expect(ApiPricing.formatRate(0.075), '\$0.075');
      expect(ApiPricing.formatRate(0.3), '\$0.30');
      expect(ApiPricing.formatRate(5.4), '\$5.40');
      expect(ApiPricing.formatRate(15), '\$15.00');
      expect(ApiPricing.formatRate(0.15), '\$0.15');
      expect(ApiPricing.formatRate(1250.5), '\$1,250.50');
      expect(ApiPricing.formatRate(0), '\$0.00');
      expect(ApiPricing.formatRate(0.0001), '<\$0.001');
      // Costs themselves keep two decimals.
      expect(ApiPricing.formatCost(0.075), '\$0.08');
    });

    test('"Charged by" names the address’s host for an OpenAI-compatible model, the provider otherwise', () {
      expect(CustomModelStore.serviceLabel(_llama.toAIModel()), 'api.groq.com');
      expect(CustomModelStore.serviceLabel(_unpriced.toAIModel()), 'llm.example.com');
      final gemini = AppConstants.availableModels.firstWhere((m) => m.provider == 'gemini');
      expect(CustomModelStore.serviceLabel(gemini), 'Google Gemini');
      // The AI report keeps the kind and adds the host.
      expect(reportProviderLabel(_llama.id), 'OpenAI-compatible (api.groq.com)');
      expect(reportProviderLabel(gemini.id), 'Google Gemini');
    });

    test('an unpriced model is saved without prices and keeps that through a round trip', () {
      final json = _unpriced.toJson();
      expect(json['priced'], isFalse);
      final back = CustomModel.fromJson(json)!;
      expect(back.priced, isFalse);
      expect(CustomModelStore.pricing.containsKey(_unpriced.id), isFalse);
      expect(CustomModelStore.pricing.containsKey(_llama.id), isTrue);
    });
  });

  group('a built-in model ID at your own address', () {
    final builtIn = AppConstants.availableModels.firstWhere((m) => m.provider == 'openai').id;
    final mine = CustomModel(
      id: CustomModel.compatibleId(_groq, builtIn, {builtIn}),
      modelId: builtIn,
      displayName: 'Mine on Groq',
      inputPricePerMillion: 1,
      outputPricePerMillion: 2,
      provider: CustomModel.providerOpenAiCompatible,
      baseUrl: _groq,
    );

    test('the tray accepts it; only the same ID at the same address is refused', () {
      String? v(String id, String url) => validateModelId(id,
          provider: CustomModel.providerOpenAiCompatible,
          customIds: {_llama.id},
          builtInIds: {builtIn},
          baseUrl: url,
          customModels: const [_llama]);
      expect(v(builtIn, _groq), isNull);
      expect(v(_llama.id, 'https://api.together.xyz/v1'), isNull);
      expect(v(_llama.id, _groq), contains('already added'));
      // Bedrock still refuses a built-in id.
      expect(validateModelId(builtIn, customIds: const {}, builtInIds: {builtIn}), contains('holo already has'));
    });

    test('it is saved under its own id, sends the typed ID, and keeps it through a round trip', () async {
      expect(mine.id, isNot(builtIn));
      expect(CustomModel.compatibleId(_groq, 'free-id', {builtIn}), 'free-id', reason: 'a free ID stays plain');
      final back = CustomModel.fromJson(mine.toJson())!;
      expect((back.id, back.modelId, back.displayName), (mine.id, builtIn, 'Mine on Groq'));

      CustomModelStore.setForTest([_llama, mine]);
      final adapter = _prime(_groq, _key, (o) => _reply('Hello from Groq'));
      const keys = ProviderKeys(openai: 'sk-openai');
      await ChatService().sendMessage('Hi?', 'transcript text', const [], model: mine.id, keys: keys);
      final r = adapter.requests.single;
      expect(r.uri.toString(), '$_groq/chat/completions');
      expect(r.headers['Authorization'], 'Bearer $_key');
      expect((r.data as Map)['model'], builtIn);
      expect(ApiPricing.chatRates(mine.id), (1.0, 2.0));
    });

    test('the built-in keeps its provider and key', () {
      CustomModelStore.setForTest([_llama, mine]);
      expect(ChatService.providerOf(builtIn), ApiProvider.openai);
      expect(ApiPricing.knownProvider(builtIn), 'openai');
      expect(const ProviderKeys(openai: 'sk-openai').forModel(builtIn, ApiProvider.openai), 'sk-openai');
      expect(ChatService.providerOf(mine.id), ApiProvider.openaiCompatible);
      expect(CustomModelKeys.keyForModel(builtIn), isNull);
    });
  });

  group('a "<base URL>#<ID>" id on screen', () {
    final builtIn = AppConstants.availableModels.firstWhere((m) => m.provider == 'openai').id;
    final stored = CustomModel.namespacedId(_groq, builtIn);
    final mine = CustomModel(
      id: stored,
      modelId: builtIn,
      displayName: 'Mine on Groq',
      inputPricePerMillion: 1,
      outputPricePerMillion: 2,
      provider: CustomModel.providerOpenAiCompatible,
      baseUrl: _groq,
    );

    test('shownModelId keeps only the ID; other ids stay as they are', () {
      expect(CustomModel.shownModelId(stored), builtIn);
      expect(CustomModel.shownModelId('meta-llama/llama-4#x'), 'meta-llama/llama-4#x', reason: 'no address, not ours');
      expect(CustomModel.shownModelId(builtIn), builtIn);
    });

    test('the AI report names the ID sent to the server, never the stored id', () {
      CustomModelStore.setForTest([mine]);
      expect(reportModelLabel(stored, 'Mine on Groq'), 'Mine on Groq ($builtIn)');
      expect(reportModelLabel(stored, builtIn), builtIn);
      expect(reportProviderLabel(stored), 'OpenAI-compatible (api.groq.com)');
      // Deleted: the stored id is all holo has; it still shows only the ID.
      CustomModelStore.setForTest(const []);
      expect(reportModelLabel(stored, stored), builtIn);
      expect(reportModelLabel(stored, ''), builtIn);
    });

    test('a deleted model\'s chat, summary and usage rows show only the ID', () {
      CustomModelStore.setForTest(const []);
      expect(modelDisplayName(const [], stored), builtIn);
    });

    testWidgets('Usage › Recent activity falls back to the ID for a deleted model', (tester) async {
      final row = UsageActivity(
        UsageLog(
          id: 1,
          operationType: 'chat',
          model: stored,
          provider: 'openai_compatible',
          inputTokens: 10,
          outputTokens: 5,
          audioDurationSeconds: 0,
          costUsd: 0.001,
          createdAt: DateTime(2026, 11, 20, 9),
        ),
        null,
      );
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(body: ActivityRow(activity: row, models: const [])),
      ));
      expect(find.textContaining(builtIn), findsWidgets);
      expect(find.textContaining('#'), findsNothing);
    });
  });

  group('where it shows up', () {
    test('in the summary, chat and tag model list; never in the speech list', () async {
      SharedPreferences.setMockInitialValues({
        PrefKeys.customModels: [jsonEncode(_llama.toJson())],
      });
      await CustomModelStore.load();
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final all = c.read(allModelsProvider);
      final m = all.firstWhere((m) => m.id == _llama.id);
      expect(m.provider, CustomModel.providerOpenAiCompatible);
      expect(m.strength, 'Your model at api.groq.com');
      expect(AppConstants.transcriptionModels.any((t) => t.id == _llama.id), isFalse);
      expect(ApiProvider.openaiCompatible.speech, isFalse);
      expect(ApiProvider.speechProviders, isNot(contains(ApiProvider.openaiCompatible)));
      expect(ApiProvider.keyed, isNot(contains(ApiProvider.openaiCompatible)),
          reason: 'its key lives with the model, not in Settings › API keys');
    });
  });

  testWidgets('a model restored without its key shows "Needs a key" in Custom models, no crash', (tester) async {
    await loadAppFonts();
    late AppDatabase db;
    late ProviderContainer container;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({
        PrefKeys.dataUseConsent: true,
        PrefKeys.customModels: [jsonEncode(_llama.toJson())],
      });
      FlutterSecureStorage.setMockInitialValues({});
      installChannelMocks();
      await CustomModelStore.load();
      await CustomModelKeys.load();
      CustomModelKeys.setForTest(const {});
      db = memoryDb();
      container = dbContainer(db);
    });
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: AppTheme.fromMode(HoloThemeId.light), home: const CustomModelsPage()),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
    expect(find.text('Llama on Groq'), findsOneWidget);
    expect(find.textContaining('OpenAI-compatible · api.groq.com'), findsOneWidget);
    expect(find.text('Needs a key · tap Edit to add it'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    container.dispose();
    await tester.runAsync(db.close);
  });

  testWidgets('the list shows a priced model’s exact prices: \$0.075 in, not \$0.08', (tester) async {
    await loadAppFonts();
    const groqOss = CustomModel(
      id: 'openai/gpt-oss-20b',
      displayName: 'gpt-oss on Groq',
      inputPricePerMillion: 0.075,
      outputPricePerMillion: 0.3,
      provider: CustomModel.providerOpenAiCompatible,
      baseUrl: _groq,
    );
    late AppDatabase db;
    late ProviderContainer container;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({
        PrefKeys.dataUseConsent: true,
        PrefKeys.customModels: [jsonEncode(groqOss.toJson())],
      });
      installChannelMocks();
      await CustomModelStore.load();
      CustomModelKeys.setForTest(const {_groq: _key});
      db = memoryDb();
      container = dbContainer(db);
    });
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: AppTheme.fromMode(HoloThemeId.light), home: const CustomModelsPage()),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
    expect(find.text('OpenAI-compatible · api.groq.com · \$0.075 in · \$0.30 out per 1M tokens'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    container.dispose();
    await tester.runAsync(db.close);
  });

  group('tray', () {
    const urlHint = 'e.g. https://api.groq.com/openai/v1';

    Future<void> frames(WidgetTester tester, [int n = 20]) async {
      for (var i = 0; i < n; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    /// Opens Add custom model with OpenAI-compatible picked. [tests] counts
    /// Test connection / save-check requests; no key is saved anywhere.
    Future<void> openCompatible(WidgetTester tester, List<(String, String, String)> tests) async {
      // Tall enough that the whole first step fits without scrolling.
      tester.view.physicalSize = const Size(1080, 4200);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => openCustomModelTray(
                  context,
                  customIds: const {},
                  builtInIds: const {},
                  testConnection: (url, key, id) async => tests.add((url, key, id)),
                  savedKey: (_) => null,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await frames(tester);
      await tester.tap(find.text('OpenAI-compatible'));
      await frames(tester);
    }

    testWidgets('a retired, speech or phone model ID is saved under its own "<base URL>#<ID>" id', (tester) async {
      tester.view.physicalSize = const Size(1080, 4200);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final taken = [
        AppConstants.retiredModels.first.id,
        AppConstants.transcriptionModels.first.id,
        AppConstants.phoneModels.first.id,
      ];
      for (final modelId in taken) {
        CustomModel? saved;
        await tester.pumpWidget(ProviderScope(
          key: ValueKey(modelId),
          child: MaterialApp(
            theme: AppTheme.fromMode(HoloThemeId.light),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async => saved = await openCustomModelTray(
                    context,
                    customIds: const {},
                    // What Custom models passes: the picker models only.
                    builtInIds: {for (final m in AppConstants.availableModels) m.id},
                    testConnection: (url, key, id) async {},
                    savedKey: (_) => null,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ));
        await tester.tap(find.text('open'));
        await frames(tester);
        await tester.tap(find.text('OpenAI-compatible'));
        await frames(tester);
        await tester.enterText(find.widgetWithText(TextField, urlHint), _groq);
        await tester.enterText(find.widgetWithText(TextField, 'Paste key'), 'gsk-typed');
        await tester.enterText(find.widgetWithText(TextField, 'e.g. llama-3.3-70b-versatile'), modelId);
        await tester.tap(find.text('Next'));
        await frames(tester);
        await tester.tap(find.text('Save model'));
        await frames(tester);
        expect(saved?.id, CustomModel.namespacedId(_groq, modelId), reason: modelId);
        expect(saved?.modelId, modelId);
      }
    });

    testWidgets('placeholders: e.g. base URL, Fireworks in the sub line, e.g. 0.05 prices', (tester) async {
      final tests = <(String, String, String)>[];
      await openCompatible(tester, tests);
      expect(find.text(urlHint), findsOneWidget);
      expect(
          find.text('Any service with an OpenAI-style chat API, like Groq, Together, Fireworks, Mistral, DeepSeek or '
              'your own server. Copy the model ID exactly from its model list.'),
          findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, urlHint), _groq);
      await tester.enterText(find.widgetWithText(TextField, 'Paste key'), 'gsk-typed');
      await tester.enterText(find.widgetWithText(TextField, 'e.g. llama-3.3-70b-versatile'), 'llama-3.3-70b-versatile');
      await tester.tap(find.text('Next'));
      await frames(tester);
      expect(find.widgetWithText(TextField, 'e.g. 0.05'), findsNWidgets(2), reason: 'blank = Cost unknown, so not "0"');
      expect(find.widgetWithText(TextField, '0'), findsNothing);
    });

    testWidgets('one price without the other is asked for, never saved as \$0', (tester) async {
      final tests = <(String, String, String)>[];
      await openCompatible(tester, tests);
      await tester.enterText(find.widgetWithText(TextField, urlHint), _groq);
      await tester.enterText(find.widgetWithText(TextField, 'Paste key'), 'gsk-typed');
      await tester.enterText(find.widgetWithText(TextField, 'e.g. llama-3.3-70b-versatile'), 'llama-3.3-70b-versatile');
      await tester.tap(find.text('Next'));
      await frames(tester);
      await tester.enterText(find.widgetWithText(TextField, 'e.g. 0.05').first, '0.59');
      await tester.tap(find.text('Save model'));
      await frames(tester);
      expect(find.text(AppText.enterBothPrices), findsOneWidget);
      expect(tests, isEmpty, reason: 'nothing checked or saved');
    });

    testWidgets('no key typed and none saved: Test connection and Next send nothing and ask for the key',
        (tester) async {
      final tests = <(String, String, String)>[];
      await openCompatible(tester, tests);
      await tester.enterText(find.widgetWithText(TextField, urlHint), _groq);
      await tester.enterText(find.widgetWithText(TextField, 'e.g. llama-3.3-70b-versatile'), 'llama-3.3-70b-versatile');
      await tester.tap(find.text('Test connection'));
      await frames(tester);
      expect(tests, isEmpty, reason: 'no request without a key');
      expect(find.text('Paste the API key for this address.'), findsOneWidget);
      expect(find.text(OpenAICompatibleClient.keyRefusedMessage), findsNothing);

      // Only spaces in the key field count as none too.
      await tester.enterText(find.widgetWithText(TextField, 'Paste key'), '   ');
      await tester.tap(find.text('Next'));
      await frames(tester);
      expect(tests, isEmpty);
      expect(find.text('Paste the API key for this address.'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'e.g. 0.05'), findsNothing, reason: 'still on step 1, nothing saved');
    });

    testWidgets('leaving the Base URL field shows the address that will be saved', (tester) async {
      final tests = <(String, String, String)>[];
      await openCompatible(tester, tests);
      final url = find.widgetWithText(TextField, urlHint);
      await tester.enterText(url, '  https://API.Groq.com/openai/v1/chat/completions/ ');
      // Tap into the Model ID field: the Base URL field loses focus.
      await tester.tap(find.widgetWithText(TextField, 'e.g. llama-3.3-70b-versatile'));
      await frames(tester, 4);
      expect(tester.widget<TextField>(url).controller!.text, _groq);

      // A bad address is left as typed.
      await tester.enterText(url, 'http://api.groq.com/openai/v1');
      await tester.tap(find.widgetWithText(TextField, 'e.g. llama-3.3-70b-versatile'));
      await frames(tester, 4);
      expect(tester.widget<TextField>(url).controller!.text, 'http://api.groq.com/openai/v1');
    });
  });
}
