// One-off requests never pay for a prompt cache:
// a summary and its language repair, tags, a gist, the pick step of Ask
// across recordings, the speaker linker and the custom-model check reuse
// nothing, so a cache write would be a pure 25% extra on input. Only chat
// caches.
//  - OpenAI GPT-5.6 and later cache by themselves and bill the write, so a
//    one-off request sends `prompt_cache_options: {"mode": "explicit"}` with
//    no breakpoints (providers.json `noCacheFields`): "When no explicit
//    breakpoints are placed, the request does not use prompt caching or
//    create cache writes" (developers.openai.com prompt-caching guide).
//    Older OpenAI models refuse the field (400, checked live), so only the
//    models.json `"automatic": true` ones get it.
//  - OpenRouter documents the same field for its OpenAI models
//    (`openai/…`); other OpenRouter models and OpenAI-compatible servers get
//    nothing.
//  - Claude (Anthropic, Bedrock) caches only where holo marks it, and holo
//    marks only chat with "Save on follow-up questions" on.
//  - Gemini 4 models cache by themselves, and Google bills the write from
//    2027-01-12, so a one-off request to one sends
//    `cacheControl: {"mode": "OFF"}` ("Disables all cache writes for this
//    request while still allowing cached-read lookups",
//    aistudio.google.com/api-reference/generate-content/generate-content).
//    Gemini Helium gets the same field.
//    Older Gemini models keep their free implicit cache and get nothing.
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/api/providers/gemini_text.dart';
import 'package:holo/core/api/providers/openai_text.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/services/tag_service.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';

const _keys = ProviderKeys(
  openai: 'sk-oneoff-openai-0000',
  anthropic: 'sk-ant-oneoff-0000',
  gemini: 'AIzaOneOffGemini0000',
  openrouter: 'sk-or-v1-oneoff-0000',
  bedrock: 'ABSKoneoffbedrock0000',
  bedrockRegion: 'us-west-2',
);

const _noCache = {
  'prompt_cache_options': {'mode': 'explicit'},
};

const _openRouterLuna = CustomModel(
  id: 'openai/gpt-6-luna',
  displayName: 'Luna on OpenRouter',
  inputPricePerMillion: 0.1,
  outputPricePerMillion: 0.5,
  provider: CustomModel.providerOpenRouter,
);

/// An OpenAI-compatible server whose model happens to share an OpenAI id.
const _compatAddress = 'https://llm.example.com/v1';
const _compatLuna = CustomModel(
  id: 'gpt-6-luna-local',
  displayName: 'Local Luna',
  inputPricePerMillion: 0,
  outputPricePerMillion: 0,
  provider: CustomModel.providerOpenAiCompatible,
  baseUrl: _compatAddress,
  priced: false,
);

FakeReply _openAiAnswer() => FakeReply.json(200, {
      'choices': [
        {
          'message': {'role': 'assistant', 'content': 'Overview: Budget approved.'}
        }
      ],
      'usage': {'prompt_tokens': 1500, 'completion_tokens': 9},
    });

/// A refusal nobody retries: only the request body matters here.
FakeReply _refused() => FakeReply.json(401, {
      'error': {'message': 'Bad key', 'type': 'authentication_error'},
      'message': 'Bad key',
    });

const _transcript = '[#1 0:00] Emma: We need a budget.\n[#2 0:04] Jacob: Approved.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();

  setUp(() {
    mockStorage();
    OpenAICompatibleClient.resetForTest();
    CustomModelStore.setForTest(const [_openRouterLuna, _compatLuna]);
    CustomModelKeys.setForTest(const {_compatAddress: 'compat-key-0000'});
  });

  tearDown(() {
    CustomModelStore.setForTest(const []);
    CustomModelKeys.setForTest(const {});
  });

  /// The request bodies [body] sent, each answered by [reply]; a failed
  /// request is fine, as only what was sent is checked.
  Future<List<Map<String, dynamic>>> bodiesOf(Future<Object?> Function() body, {FakeReply Function()? reply}) async {
    http.reset((_) => (reply ?? _openAiAnswer)());
    try {
      await body();
    } on Object catch (_) {
      // A refused request still shows what was sent.
    }
    return [for (final r in http.requests) r.json];
  }

  Future<String> chat(String model, {bool cache = false}) =>
      ChatService().sendMessageStream('What was decided?', _transcript, const [], model: model, keys: _keys, cache: cache).join();

  Future<ChatReply> oneOff(String model) => ChatService().sendMessage('Summarize.', '', const [], model: model, keys: _keys);

  group('OpenAI: one-off requests opt out of its automatic cache', () {
    test('every listed OpenAI text model caches by itself, so each gets the opt-out', () {
      expect(ApiPricing.automaticCacheModels, containsAll(['gpt-6-luna', 'gpt-6.2-sol', 'gpt-6.2-astra']));
    });

    test('a summary (and any language repair) sends prompt_cache_options explicit', () async {
      final bodies = await bodiesOf(() => SummaryService().summarize(_transcript,
          model: AppConstants.openAiTextModel, template: 'Summarize {{transcript}}', keys: _keys));
      expect(bodies, isNotEmpty);
      for (final b in bodies) {
        expect(b['prompt_cache_options'], _noCache['prompt_cache_options']);
      }
    });

    test('tags send it too', () async {
      final bodies = await bodiesOf(() => TagService().generateTags(_transcript, model: 'gpt-6.2-sol', keys: _keys));
      expect(bodies.single['prompt_cache_options'], {'mode': 'explicit'});
    });

    test('chat keeps caching: a streamed answer sends no cache field', () async {
      final bodies = await bodiesOf(() => chat(AppConstants.openAiTextModel), reply: () => FakeReply.sse(['OK']));
      expect(bodies.single.keys.toSet(), {'model', 'stream', 'stream_options', 'messages'});
    });

    test('an OpenAI model that does not cache by itself never gets it (older models refuse it with a 400)', () async {
      final bodies = await bodiesOf(() => OpenAiText(_keys.openai!).complete(const TextRequest(
            model: 'gpt-5-mini',
            messages: [
              {'role': 'user', 'content': 'q'}
            ],
            oneOff: true,
          )));
      expect(bodies.single.containsKey('prompt_cache_options'), isFalse);
    });
  });

  group('OpenRouter: only its OpenAI models get the opt-out', () {
    test('a one-off request to a built-in (non-OpenAI) model sends none', () async {
      final bodies = await bodiesOf(() => oneOff(AppConstants.openRouterDeepSeek));
      expect(bodies.single.containsKey('prompt_cache_options'), isFalse);
    });

    test('a one-off request to a custom openai/… model sends it', () async {
      final bodies = await bodiesOf(() => oneOff(_openRouterLuna.id));
      expect(bodies.single['prompt_cache_options'], {'mode': 'explicit'});
    });

    test('the custom-model check sends it for an openai/… model', () async {
      final bodies = await bodiesOf(() => ChatService().checkModel('openai/gpt-6.2-sol', ApiProvider.openrouter, _keys));
      expect(bodies.single['prompt_cache_options'], {'mode': 'explicit'});
    });

    test('chat on an openai/… model keeps caching', () async {
      final bodies = await bodiesOf(() => chat(_openRouterLuna.id), reply: () => FakeReply.sse(['OK']));
      expect(bodies.single.containsKey('prompt_cache_options'), isFalse);
    });
  });

  group('OpenAI-compatible servers never get a field they may not know', () {
    test('a one-off request sends none', () async {
      final bodies = await bodiesOf(() => oneOff(_compatLuna.id));
      expect(bodies.single.containsKey('prompt_cache_options'), isFalse);
    });

    test('Test connection sends none', () async {
      final bodies = await bodiesOf(() => ChatService().testCompatible(_compatAddress, 'compat-key-0000', 'gpt-6-luna'));
      expect(bodies.single.containsKey('prompt_cache_options'), isFalse);
    });
  });

  group('Claude and Gemini cache only what chat asks for', () {
    for (final (name, model, marker) in [
      ('Anthropic', AppConstants.anthropicHaiku, 'cache_control'),
      ('Bedrock', AppConstants.bedrockFable, 'cachePoint'),
    ]) {
      test('$name: a one-off request carries no $marker', () async {
        http.reset((_) => _refused());
        try {
          await oneOff(model);
        } on Object catch (_) {
          // Refused on purpose: only the body matters.
        }
        expect(http.requests, isNotEmpty);
        for (final r in http.requests) {
          expect(r.body, isNot(contains(marker)));
        }
      });

      test('$name: chat with "Save on follow-up questions" on still marks the cache', () async {
        http.reset((_) => _refused());
        try {
          await chat(model, cache: true);
        } on Object catch (_) {
          // Refused on purpose: only the body matters.
        }
        expect(http.requests.first.body, contains(marker));
      });
    }

    test('Gemini 3: a one-off request sends no cache field', () async {
      http.reset((_) => _refused());
      try {
        await oneOff(AppConstants.geminiFlashLite);
      } on Object catch (_) {
        // Refused on purpose: only the body matters.
      }
      expect(http.requests, isNotEmpty);
      for (final r in http.requests) {
        expect(r.body.toLowerCase(), isNot(contains('cache')));
      }
    });
  });

  group('Gemini 4: one-off requests opt out of cache writes', () {
    const off = {'mode': 'OFF'};
    const gemini4 = AppConstants.geminiCarbon;

    test('a summary (and any language repair) sends cacheControl OFF', () async {
      final bodies = await bodiesOf(
          () => SummaryService().summarize(_transcript, model: gemini4, template: 'Summarize {{transcript}}', keys: _keys),
          reply: _refused);
      expect(bodies, isNotEmpty);
      for (final b in bodies) {
        expect(b['cacheControl'], off);
      }
    });

    test('tags send it too', () async {
      final bodies = await bodiesOf(() => TagService().generateTags(_transcript, model: gemini4, keys: _keys), reply: _refused);
      expect(bodies, isNotEmpty);
      for (final b in bodies) {
        expect(b['cacheControl'], off);
      }
    });

    test('a one-off request to gemini-helium sends cacheControl OFF', () async {
      final bodies = await bodiesOf(() => oneOff(AppConstants.geminiHelium), reply: _refused);
      expect(bodies, isNotEmpty);
      for (final b in bodies) {
        expect(b['cacheControl'], off);
      }
    });

    test('every listed Gemini 4 text model gets it on a one-off request', () {
      final gemini4s = [
        for (final m in AppConstants.availableModels)
          if (m.provider == 'gemini' && (m.id.startsWith('gemini-4-') || m.id == AppConstants.geminiHelium)) m.id
      ];
      expect(gemini4s, isNotEmpty);
      for (final id in gemini4s) {
        expect(GeminiText.noCacheFieldsFor(id, oneOff: true), {'cacheControl': off}, reason: id);
      }
    });

    test('chat keeps caching: a streamed answer sends no cacheControl', () async {
      final bodies = await bodiesOf(() => chat(gemini4), reply: _refused);
      expect(bodies, isNotEmpty);
      for (final b in bodies) {
        expect(b.containsKey('cacheControl'), isFalse);
      }
    });

    test('older Gemini models never get it: their implicit cache stays free', () {
      for (final id in [AppConstants.geminiFlash, AppConstants.geminiFlashLite, AppConstants.geminiFlashLite31]) {
        expect(GeminiText.noCacheFieldsFor(id, oneOff: true), isEmpty, reason: id);
      }
    });
  });

  test('a one-off request with a prompt cache is a mistake in holo’s own code', () {
    expect(
        () => TextRequest(
              model: AppConstants.anthropicHaiku,
              messages: const [],
              cache: const PromptCache(prefixLength: 10),
              oneOff: true,
            ),
        throwsA(isA<AssertionError>()));
  });
}
