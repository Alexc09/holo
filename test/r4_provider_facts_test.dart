// R4 pins: each provider's speech facts (the client the transcription
// manager builds, its chunk limit, how voices are sent, how many people),
// key checks, default models and icons. Written against the app before
// speech went through the ProviderRegistry, so the move can't change them.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/api/deepgram_client.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/meta_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/api/speech_traits.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_facts.dart' show speechChunkSecondsOf;
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/voice_lead_in_client.dart' show tooManyVoicesMessage;
import 'package:holo/features/voices/providers/voice_providers.dart';
import 'package:holo/features/voices/services/voice_clip_store.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'package:holo/features/voices/voice_limits.dart';
import 'package:holo/features/voices/widgets/who_is_in.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);
  final ResponseBody Function(RequestOptions o) reply;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    requests.add(o);
    return reply(o);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('speech traits per provider', () {
    // provider: (the client's own maxChunkSeconds, strategy, max people)
    final today = <ApiProvider, (int, VoiceStrategy, int?)>{
      ApiProvider.openai: (300, VoiceStrategy.nativeReferences, 4),
      ApiProvider.gemini: (1200, VoiceStrategy.namesFromGeneralModel, null),
      ApiProvider.meta: (300, VoiceStrategy.leadIn, null),
      ApiProvider.deepgram: (1800, VoiceStrategy.leadIn, null),
    };

    test('the speech providers are exactly OpenAI, Gemini, Meta and Deepgram', () {
      expect(ApiProvider.speechProviders.toSet(), today.keys.toSet());
    });

    test('chunk seconds, voice strategy and max people match the clients', () {
      final clientChunk = {
        ApiProvider.openai: OpenAIClient(apiKey: '').maxChunkSeconds,
        ApiProvider.gemini: GeminiClient(apiKey: '').maxChunkSeconds,
        ApiProvider.meta: MetaClient(apiKey: '').maxChunkSeconds,
        ApiProvider.deepgram: DeepgramClient(apiKey: '').maxChunkSeconds,
      };
      for (final MapEntry(key: provider, value: (chunk, strategy, people)) in today.entries) {
        expect(clientChunk[provider], chunk, reason: provider.id);
        expect(speechChunkSecondsFor(provider), chunk, reason: provider.id);
        expect(voiceStrategyFor(provider), strategy, reason: provider.id);
        expect(maxVoicePeopleFor(provider), people, reason: provider.id);
      }
      expect(kOpenAiMaxVoicePeople, 4);
    });

    test('ProviderRegistry.speechTraits holds the same numbers; providers without speech are an error', () {
      for (final MapEntry(key: provider, value: (chunk, strategy, people)) in today.entries) {
        final t = ProviderRegistry.speechTraits(provider);
        expect((t.maxChunkSeconds, t.voiceStrategy, t.maxVoicePeople), (chunk, strategy, people), reason: provider.id);
      }
      for (final p in ApiProvider.values.where((p) => !p.speech)) {
        expect(() => ProviderRegistry.speechTraits(p), throwsArgumentError, reason: p.id);
      }
    });

    test('ProviderRegistry.speech: the client class and options per speech model', () {
      const keys = ProviderKeys(openai: 'sk-o', gemini: 'AIza-g', meta: 'm-k', deepgram: 'd-k');
      expect(ProviderRegistry.speech(AppConstants.transcriptionModelDiarize, keys), isA<OpenAIClient>());
      expect(ProviderRegistry.speech(AppConstants.transcriptionModelMuse, keys), isA<MetaClient>());
      expect(ProviderRegistry.speech(AppConstants.transcriptionModelDeepgram, keys), isA<DeepgramClient>());
      final stop = TranscriptionStop(check: () async => false);
      void onWait(bool _) {}
      final g = ProviderRegistry.speech(
        AppConstants.transcriptionModelGemini,
        keys,
        SpeechOptions(parts: 3, stop: stop, onRateLimitWait: onWait, turnBreaks: const [4.5, 8.5]),
      ) as GeminiClient;
      expect((g.transcriptionModel, g.parts, g.stop, g.onRateLimitWait, g.turnBreaks),
          (AppConstants.transcriptionModelGemini, 3, stop, onWait, const [4.5, 8.5]));
      final plain = ProviderRegistry.speech(AppConstants.transcriptionModelGemini, keys) as GeminiClient;
      expect((plain.parts, plain.stop, plain.onRateLimitWait), (1, null, null));
      expect(plain.turnBreaks, isEmpty);
      expect(g.dio.options.headers['x-goog-api-key'], 'AIza-g');
      for (final m in AppConstants.transcriptionModels) {
        // A model's own part length (models.json maxChunkSeconds) wins over its provider's.
        expect(ProviderRegistry.speech(m.id, keys).maxChunkSeconds,
            speechChunkSecondsOf(ProviderRegistry.speechProviderOf(m.id)!, m.id), reason: m.id);
      }
    });

    test('ProviderRegistry.speech: an unknown or text-only model is an error, never OpenAI', () {
      const keys = ProviderKeys(openai: 'sk-o', anthropic: 'sk-ant-a', gemini: 'AIza-g');
      for (final id in ['not-a-model', AppConstants.transcriptionModel, AppConstants.openAiTextModel, AppConstants.anthropicHaiku, AppConstants.geminiFlashLite]) {
        expect(ProviderRegistry.speechProviderOf(id), isNull, reason: id);
        expect(() => ProviderRegistry.speech(id, keys), throwsA(isA<ModelNotAvailableException>()), reason: id);
      }
      expect(() => ProviderRegistry.speech(AppConstants.transcriptionModelMuse, keys),
          throwsA(isA<MissingKeyException>().having((e) => e.provider, 'provider', ApiProvider.meta)));
    });

    test('every speech model belongs to a speech provider (no unknown company reaches the manager)', () {
      for (final m in AppConstants.transcriptionModels) {
        final provider = ApiProvider.fromId(ApiPricing.getProvider(m.id));
        expect(provider, isNotNull, reason: m.id);
        expect(provider!.speech, isTrue, reason: m.id);
        expect(m.apiProvider, provider, reason: m.id);
        expect(ApiPricing.knownProvider(m.id), provider.id, reason: m.id);
      }
      expect(ApiProvider.fromId(ApiPricing.getProvider(AppConstants.defaultTranscriptionModel)), ApiProvider.gemini);
    });
  });

  group('default models per provider', () {
    test('text and speech defaults', () {
      expect({for (final p in ApiProvider.values) p: AppConstants.defaultTextModelFor(p)}, {
        ApiProvider.openai: 'gpt-6-luna',
        ApiProvider.anthropic: 'claude-haiku-5-5',
        ApiProvider.gemini: 'gemini-3.5-flash-lite',
        ApiProvider.openrouter: 'deepseek/deepseek-v4.1-flash-1214',
        ApiProvider.bedrock: 'global.anthropic.claude-haiku-5-5',
        ApiProvider.meta: 'muse-ember-1.1',
        ApiProvider.deepgram: 'gemini-3.5-flash-lite',
        ApiProvider.openaiCompatible: 'gemini-3.5-flash-lite',
        // The phone has no default of its own: cloud stays the default.
        ApiProvider.local: 'gemini-3.5-flash-lite',
      });
      for (final p in ApiProvider.values) {
        expect(AppConstants.defaultTagModelFor(p), AppConstants.defaultTextModelFor(p));
      }
      expect({for (final p in ApiProvider.values) p: AppConstants.defaultTranscriptionModelFor(p)}, {
        ApiProvider.openai: 'gpt-4o-transcribe-diarize',
        ApiProvider.anthropic: 'gemini-transcribe-1',
        ApiProvider.gemini: 'gemini-transcribe-1',
        ApiProvider.openrouter: 'gemini-transcribe-1',
        ApiProvider.bedrock: 'gemini-transcribe-1',
        ApiProvider.meta: 'muse-voice-transcribe-1.0',
        ApiProvider.deepgram: 'deepgram-nova-3-multi',
        ApiProvider.openaiCompatible: 'gemini-transcribe-1',
        ApiProvider.local: 'gemini-transcribe-1',
      });
    });
  });

  test('provider icons (Settings › API keys and onboarding): generic, one per provider', () {
    expect({for (final p in ApiProvider.values) p: p.icon}, {
      ApiProvider.openai: HoloIcons.globe,
      ApiProvider.anthropic: HoloIcons.prompt,
      ApiProvider.gemini: HoloIcons.sun,
      ApiProvider.openrouter: HoloIcons.share,
      ApiProvider.bedrock: HoloIcons.cpu,
      ApiProvider.meta: HoloIcons.captions,
      ApiProvider.deepgram: HoloIcons.waveform,
      ApiProvider.openaiCompatible: HoloIcons.sliders,
      // Never on those pages (no key); only for a phone row in Usage.
      ApiProvider.local: HoloIcons.cpu,
    });
  });

  group('key checks', () {
    setUp(() => mockStorage(prefs: {'data_use_consent': true}));

    // provider: (method, url with query, headers that must be sent, ok sentence)
    final checks = <ApiProvider, (String, String, Map<String, String>, String)>{
      ApiProvider.openai: (
        'GET',
        'https://api.openai.com/v1/models',
        {'Authorization': 'Bearer sk-check-0123456789abcdef'},
        'Key works. Connected to OpenAI.',
      ),
      ApiProvider.anthropic: (
        'GET',
        'https://api.anthropic.com/v1/models?limit=1',
        {'x-api-key': 'sk-ant-check-0123456789abcdef', 'anthropic-version': '2026-10-21'},
        'Key works. Connected to Anthropic.',
      ),
      ApiProvider.gemini: (
        'GET',
        'https://generativelanguage.googleapis.com/v1beta/models?pageSize=1',
        {'x-goog-api-key': 'AIzacheck0123456789abcdef0123456789abc'},
        'Key works. Connected to Gemini.',
      ),
      ApiProvider.openrouter: (
        'GET',
        'https://openrouter.ai/api/v1/key',
        {'Authorization': 'Bearer sk-or-v1-check0123456789abcdef'},
        'Key works. Connected to OpenRouter.',
      ),
      ApiProvider.bedrock: (
        'POST',
        'https://bedrock-runtime.us-east-1.amazonaws.com/model/global.anthropic.claude-haiku-5-5/converse',
        {'Authorization': 'Bearer bedrock-check-0123456789', 'Content-Type': 'application/json'},
        'Key works. Bedrock is reachable in us-east-1.',
      ),
      ApiProvider.meta: (
        'POST',
        'https://api.meta.ai/v1/asr/transcribe',
        {'Authorization': 'Bearer meta-check-0123456789'},
        'Key works. Connected to Meta.',
      ),
      ApiProvider.deepgram: (
        'GET',
        'https://api.deepgram.com/v1/projects',
        {'Authorization': 'Token deepgram-check-0123456789'},
        'Key works. Connected to Deepgram.',
      ),
    };
    String keyOf(Map<String, String> headers) {
      final v = headers['Authorization'] ?? headers['x-api-key'] ?? headers['x-goog-api-key']!;
      return v.replaceFirst(RegExp(r'^(Bearer|Token) '), '');
    }

    test('each provider: one request, its address, sign-in and "Key works" sentence', () async {
      expect(checks.keys.toSet(), ApiProvider.keyed.toSet());
      for (final MapEntry(key: provider, value: (method, url, headers, ok)) in checks.entries) {
        final adapter = _Adapter((_) => _json(200, {}));
        final r = await KeyVerifier(dio: Dio()..httpClientAdapter = adapter)
            .verify(provider, keyOf(headers), region: 'us-east-1');
        expect((r.status, r.message), (KeyCheckStatus.ok, ok), reason: provider.id);
        final o = adapter.requests.single;
        expect((o.method, o.uri.toString()), (method, url), reason: provider.id);
        for (final h in headers.entries) {
          final sent = o.headers.entries.firstWhere((e) => e.key.toLowerCase() == h.key.toLowerCase()).value;
          expect(sent.toString(), startsWith(h.value), reason: '${provider.id} ${h.key}');
        }
        if (provider == ApiProvider.bedrock) {
          expect(o.data, {
            'messages': [
              {
                'role': 'user',
                'content': [
                  {'text': 'Hi'}
                ],
              }
            ],
            'inferenceConfig': {'maxTokens': 8},
          });
        }
        if (provider == ApiProvider.meta) {
          final form = o.data as FormData;
          expect([for (final f in form.files) (f.key, f.value.filename)], [('request', null), ('audio', 'check.wav')]);
          expect(o.contentType, startsWith('multipart/form-data'));
        }
      }
    });

    test('a 401 is the provider\'s own "didn\'t accept this key" sentence', () async {
      for (final MapEntry(key: provider, value: (_, _, headers, _)) in checks.entries) {
        final adapter = _Adapter((_) => _json(401, {'error': {'message': 'Invalid API key'}}));
        final r = await KeyVerifier(dio: Dio()..httpClientAdapter = adapter)
            .verify(provider, keyOf(headers), region: 'us-east-1');
        expect((r.status, r.message), (KeyCheckStatus.invalid, provider.keyRejectedMessage), reason: provider.id);
      }
    });

    test('special answers: Meta 400/422 = works; Gemini 400 "API key not valid" = rejected', () async {
      for (final code in [400, 422]) {
        final r = await KeyVerifier(dio: Dio()..httpClientAdapter = _Adapter((_) => _json(code, {'message': 'no speech'})))
            .verify(ApiProvider.meta, 'meta-check-0123456789');
        expect(r.status, KeyCheckStatus.ok, reason: '$code');
      }
      final g = await KeyVerifier(
        dio: Dio()..httpClientAdapter = _Adapter((_) => _json(400, {'error': {'message': 'API key not valid. Please pass a valid API key.'}})),
      ).verify(ApiProvider.gemini, 'AIzacheck0123456789abcdef0123456789abc');
      expect((g.status, g.message), (KeyCheckStatus.invalid, ApiProvider.gemini.keyRejectedMessage));
      final other = await KeyVerifier(
        dio: Dio()..httpClientAdapter = _Adapter((_) => _json(400, {'error': {'message': 'bad request'}})),
      ).verify(ApiProvider.openai, 'sk-check-0123456789abcdef');
      expect(other.status, KeyCheckStatus.unavailable);
    });

    test('Bedrock without a region uses the default one; OpenAI-compatible sends nothing', () async {
      final adapter = _Adapter((_) => _json(200, {}));
      final v = KeyVerifier(dio: Dio()..httpClientAdapter = adapter);
      final b = await v.verify(ApiProvider.bedrock, 'bedrock-check-0123456789');
      expect(adapter.requests.single.uri.host, 'bedrock-runtime.ap-southeast-1.amazonaws.com');
      expect(b.message, 'Key works. Bedrock is reachable in ap-southeast-1.');
      final c = await v.verify(ApiProvider.openaiCompatible, 'whatever');
      expect((c.status, c.message), (KeyCheckStatus.unavailable, 'Use Test connection in Settings › Custom models.'));
      expect(adapter.requests, hasLength(1));
    });
  });

  test('Bedrock: a region holo doesn\'t offer gives no address, so the key is never sent', () async {
    for (final region in ['evil.example/x', 'evil.example#', 'us-east-1.evil.example', '']) {
      expect(() => ApiConfig.bedrockConverseUrl(region, 'm'), throwsArgumentError, reason: region);
      expect(() => ApiConfig.bedrockConverseStreamUrl(region, 'm'), throwsArgumentError, reason: region);
    }
    for (final region in ApiConfig.bedrockRegions) {
      expect(Uri.parse(ApiConfig.bedrockConverseUrl(region, 'm')).host, 'bedrock-runtime.$region.amazonaws.com');
    }
  });

  group('the manager sends each speech model to its own company', () {
    final http = useFakeHttp();
    late Directory tmp;
    late AppDatabase db;
    late ProviderContainer container;
    late VoiceProfileRepository repo;

    final deepgramReply = jsonDecode(File('test/fixtures/deepgram/c3_baseline.json').readAsStringSync());
    final openAiReply = {
      'text': 'Hello there.',
      'segments': [
        {'speaker': 'A', 'start': 0.0, 'end': 1.0, 'text': 'Hello there.'},
      ],
    };
    FakeReply gemini(FakeRequestLog r) {
      final path = r.uri.path;
      if (path == '/upload/v1beta/files' && !r.uri.hasQuery) {
        return FakeReply.json(200, {},
            headers: {'x-goog-upload-url': 'https://generativelanguage.googleapis.com/upload/v1beta/files?upload_id=u1'});
      }
      if (r.uri.hasQuery) {
        return FakeReply.json(200, {
          'file': {'name': 'files/abc', 'uri': 'https://generativelanguage.googleapis.com/v1beta/files/abc', 'state': 'ACTIVE'},
        });
      }
      if (path == '/v1beta/interactions') {
        return FakeReply.json(200, {
          'status': 'completed',
          'steps': [
            {
              'type': 'model_output',
              'content': [
                {
                  'type': 'text',
                  'text': 'Hello there.',
                  'annotations': [
                    {'type': 'word_info', 'text': 'Hello', 'speaker': 'spk:0', 'start_offset': '0.1s', 'end_offset': '0.5s'},
                    {'type': 'word_info', 'text': 'there.', 'speaker': 'spk:0', 'start_offset': '0.6s', 'end_offset': '0.9s'},
                  ],
                },
              ],
            },
          ],
        });
      }
      if (r.method == 'DELETE') return FakeReply.json(200, {});
      return FakeReply.json(404, {'error': 'unexpected ${r.method} ${r.uri}'});
    }

    Future<void> start(String model, Map<String, String> keys) async {
      mockStorage(
        prefs: {'data_use_consent': true, 'auto_tag': false, 'default_transcription_model': model},
        keys: keys,
      );
      http.reset((r) => switch (r.uri.host) {
            'api.openai.com' => FakeReply.json(200, openAiReply),
            'api.deepgram.com' => FakeReply.json(200, deepgramReply),
            'generativelanguage.googleapis.com' => gemini(r),
            _ => FakeReply.json(404, {'error': 'unexpected ${r.uri}'}),
          });
      tmp = await Directory.systemTemp.createTemp('r4_speech_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tmp.path,
      );
      final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(512, 7));
      db = memoryDb();
      repo = VoiceProfileRepository(db, store: VoiceClipStore(root: () async => Directory(p.join(tmp.path, 'voices'))));
      container = dbContainer(db, [voiceRepositoryProvider.overrideWithValue(repo)]);
      await seedRecording(db, 'r1', title: 'Hi', audioPath: audio.path, durationMs: 2000, fileSize: 512);
    }

    tearDown(() async {
      container.dispose();
      await db.close();
      await tmp.delete(recursive: true);
    });

    Future<String?> run({List<String>? people}) async {
      final m = container.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('r1', voiceProfileIds: people);
      await m.getTask('r1')!.future;
      return container.read(backgroundTranscriptionProvider)['r1']?.error;
    }

    Future<String> person(String name) async {
      final v = await repo.createPerson(name);
      final clip = File(p.join(tmp.path, '$name.m4a'))..writeAsBytesSync(List.filled(64, 3));
      await repo.addClip(v.id, audioPath: clip.path, durationMs: 5000, source: VoiceClipSource.recording);
      return v.id;
    }

    test('OpenAI: one diarize request to api.openai.com, signed with the OpenAI key', () async {
      await start(AppConstants.transcriptionModelDiarize, {'openai_api_key': 'sk-r4-openai', 'gemini_api_key': 'AIza${'g' * 35}'});
      expect(await run(), isNull);
      final r = http.requests.single;
      expect((r.method, r.uri.host, r.uri.path), ('POST', 'api.openai.com', '/v1/audio/transcriptions'));
      expect(r.headers['authorization'], 'Bearer sk-r4-openai');
      expect(r.body, allOf(contains(AppConstants.transcriptionModelDiarize), contains('diarized_json')));
      expect(r.body, isNot(contains('known_speaker')));
    });

    test('OpenAI with two people picked: their clips go as known_speaker_references vp1, vp2', () async {
      await start(AppConstants.transcriptionModelDiarize, {'openai_api_key': 'sk-r4-openai'});
      final ids = [await person('Sarah'), await person('Mike')];
      expect(await run(people: ids), isNull);
      final r = http.requests.single;
      expect(r.uri.path, '/v1/audio/transcriptions');
      expect(r.body, allOf(contains('known_speaker_names[]'), contains('known_speaker_references[]'), contains('vp1'), contains('vp2')));
      expect(r.body, isNot(contains('Sarah')), reason: 'names stay on the phone');
    });

    test('OpenAI with five people picked: refused before anything is sent', () async {
      await start(AppConstants.transcriptionModelDiarize, {'openai_api_key': 'sk-r4-openai'});
      final ids = [for (final n in ['Ann', 'Ben', 'Cal', 'Dee', 'Eve']) await person(n)];
      expect(await run(people: ids), tooManyVoicesMessage('OpenAI'));
      expect(http.requests, isEmpty);
    });

    test('Deepgram: one /v1/listen request to api.deepgram.com, signed "Token <key>", nothing to OpenAI', () async {
      await start(AppConstants.transcriptionModelDeepgram, {'deepgram_api_key': 'dg-r4-key-0123', 'openai_api_key': 'sk-r4-openai'});
      expect(await run(), isNull);
      final r = http.requests.single;
      expect((r.method, r.uri.host, r.uri.path), ('POST', 'api.deepgram.com', '/v1/listen'));
      expect(r.uri.queryParameters, DeepgramClient.queryParameters);
      expect(r.headers['authorization'], 'Token dg-r4-key-0123');
      final log = (await db.getAllUsageLogs()).single;
      expect((log.provider, log.model), ('deepgram', AppConstants.transcriptionModelDeepgram));
    });

    test('Gemini: upload, Transcribe with the chosen model and the Gemini key, then the file is deleted', () async {
      await start(AppConstants.transcriptionModelGemini, {'gemini_api_key': 'AIza${'g' * 35}', 'openai_api_key': 'sk-r4-openai'});
      expect(await run(), isNull);
      expect(http.requests.every((r) => r.uri.host == 'generativelanguage.googleapis.com'), isTrue);
      expect(http.requests.every((r) => r.headers['x-goog-api-key'] == 'AIza${'g' * 35}'), isTrue);
      final interaction = http.requests.singleWhere((r) => r.uri.path == '/v1beta/interactions');
      expect(jsonDecode(interaction.body)['model'], AppConstants.transcriptionModelGemini);
      expect(jsonDecode(interaction.body)['input'], hasLength(1));
      expect(http.requests.where((r) => r.method == 'DELETE'), hasLength(1));
      expect(http.requests.where((r) => r.uri.path.endsWith(':generateContent')), isEmpty, reason: 'no voices, no Flash');
    });

    test('Meta: never sent to another company (the WAV step has no plugin in tests, so it fails first)', () async {
      await start(AppConstants.transcriptionModelMuse, {'meta_api_key': 'meta-r4-key-0123', 'openai_api_key': 'sk-r4-openai'});
      expect(await run(), isNotNull);
      expect(container.read(backgroundTranscriptionProvider)['r1']!.rawError, contains('ffmpeg_kit'),
          reason: 'MetaClient.prepareUpload converts to WAV first');
      expect(http.requests, isEmpty);
    });

    test('a speech model whose key is missing: the provider\'s own "No key" sentence, nothing sent', () async {
      await start(AppConstants.transcriptionModelDeepgram, {'openai_api_key': 'sk-r4-openai'});
      expect(await run(), 'No Deepgram key yet. Add one in Settings › API keys.');
      expect(http.requests, isEmpty);
    });
  });
}
