// Pins every provider fact and limit that moves to
// assets/config/providers.json, as the Dart code gives it today: each
// provider's labels, key help, placeholders, key-page links, key forms and
// rejection message (plus what the key format check says for sample keys);
// every ApiConfig address, path, version, region, timeout, retry and
// rate-limit wait; each speech provider's traits and its client's own
// limits; the key checks (the exact request each provider's check sends and
// its settings); and the voice clip limits. Written on the old Dart values
// before they moved, so the file must give exactly the same answers.
// Requests to the text providers are pinned by text_golden_requests_test and
// FFmpeg arguments by r8_ffmpeg_commands_test; this file doesn't repeat them.
//
// Regenerate (only for an intended change of a provider fact):
// UPDATE_GOLDENS=1 flutter test test/provider_facts_golden_test.dart

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/ai_http.dart';
import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/api/deepgram_client.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/meta_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/features/transcription/services/reference_extractor.dart';
import 'package:holo/features/transcription/services/voice_lead_in_client.dart';
import 'package:holo/features/voices/voice_limits.dart';

import 'support/platform_mocks.dart';

const _golden = 'test/fixtures/provider_facts_golden.json';

// Keys of every shape the format check tells apart, per provider prefix.
const _sampleKeys = [
  '',
  '   ',
  'x',
  'short-key',
  'abcdefghijkl',
  'abcdefghijklmnop',
  'sk-',
  'sk-123456789012345678',
  'sk-1234567890123456789',
  'sk-ant-1234567890123',
  'sk-ant-12345678901234',
  'AIza12345678901234567890123456',
  'AIza1234567890123456789012345',
  'AQ.1234567890123456789012345678901234567',
  'AQ.12345678901234567890123456789012345678',
  'sk-or-v1-12345678901',
  'sk-or-v1-1234567890',
  '  sk-ant-1234567890123456  ',
  'ABSK1234567890123456',
];

Map<String, Object?> _provider(ApiProvider p) => {
      'id': p.id,
      'label': p.label,
      'longLabel': p.longLabel,
      'speech': p.speech,
      'text': p.text,
      'icon': p.icon.name,
      'defaultTextModel': p.defaultTextModel,
      'defaultSpeechModel': p.defaultSpeechModel,
      'keyLabel': p.keyLabel,
      'keyPlaceholder': p.keyPlaceholder,
      'keyHelp': p.keyHelp,
      'keyWhere': p.keyWhere,
      'keyUrl': p.keyUrl,
      'keyNoneHint': p.keyNoneHint,
      'keyRejectedMessage': p.keyRejectedMessage,
      'keyForms': [
        for (final f in p.keyForms) {'prefix': f.$1, 'minLength': f.$2}
      ],
      'keyFormatStrict': p.keyFormatStrict,
      'perModelKey': p.perModelKey,
      if (!p.needsKey) 'needsKey': false,
      'secureStorageKey': p.secureStorageKey,
      // The phone has no key, so no key shape to check.
      if (p.needsKey) 'formatCheck': {
        for (final k in _sampleKeys)
          k: {
            'looksLikeKey': p.looksLikeKey(k),
            'hasWrongPrefix': p.hasWrongPrefix(k),
            'keyFormatError': p.keyFormatError(k),
          },
      },
    };

String _ms(Duration d) => '${d.inMilliseconds} ms';

Map<String, Object?> _apiConfig() => {
      'openAiBaseUrl': ApiConfig.openAiBaseUrl,
      'openAiConnectTimeout': _ms(ApiConfig.openAiConnectTimeout),
      'openAiReceiveTimeout': _ms(ApiConfig.openAiReceiveTimeout),
      'openAiTranscribeReceiveTimeout': _ms(ApiConfig.openAiTranscribeReceiveTimeout),
      'metaBaseUrl': ApiConfig.metaBaseUrl,
      'metaChatPath': ApiConfig.metaChatPath,
      'metaConnectTimeout': _ms(ApiConfig.metaConnectTimeout),
      'metaReceiveTimeout': _ms(ApiConfig.metaReceiveTimeout),
      'metaTranscribeReceiveTimeout': _ms(ApiConfig.metaTranscribeReceiveTimeout),
      'deepgramBaseUrl': ApiConfig.deepgramBaseUrl,
      'deepgramConnectTimeout': _ms(ApiConfig.deepgramConnectTimeout),
      'deepgramTranscribeReceiveTimeout': _ms(ApiConfig.deepgramTranscribeReceiveTimeout),
      'geminiBaseUrl': ApiConfig.geminiBaseUrl,
      'geminiConnectTimeout': _ms(ApiConfig.geminiConnectTimeout),
      'geminiReceiveTimeout': _ms(ApiConfig.geminiReceiveTimeout),
      'geminiTranscribeReceiveTimeout': _ms(ApiConfig.geminiTranscribeReceiveTimeout),
      'geminiGenerateUrl': ApiConfig.geminiGenerateUrl('gemini-x'),
      'geminiStreamUrl': ApiConfig.geminiStreamUrl('gemini-x'),
      'geminiModelsPath': ApiConfig.geminiModelsPath,
      'geminiInteractionsPath': ApiConfig.geminiInteractionsPath,
      'geminiApiRevision': ApiConfig.geminiApiRevision,
      'geminiUploadPath': ApiConfig.geminiUploadPath,
      'geminiFilesPath': ApiConfig.geminiFilesPath,
      'geminiFilePollInterval': _ms(ApiConfig.geminiFilePollInterval),
      'geminiFileMaxWait': _ms(ApiConfig.geminiFileMaxWait),
      'geminiRateLimitWait': _ms(ApiConfig.geminiRateLimitWait),
      'geminiRateLimitWaitPerPart': _ms(ApiConfig.geminiRateLimitWaitPerPart),
      'geminiRateLimitDelay': _ms(ApiConfig.geminiRateLimitDelay),
      'openRouterBaseUrl': ApiConfig.openRouterBaseUrl,
      'openRouterHeaders': ApiConfig.openRouterHeaders,
      'openRouterKeyPath': ApiConfig.openRouterKeyPath,
      'openRouterModelsPath': ApiConfig.openRouterModelsPath,
      'anthropicBaseUrl': ApiConfig.anthropicBaseUrl,
      'anthropicMessagesPath': ApiConfig.anthropicMessagesPath,
      'anthropicModelsPath': ApiConfig.anthropicModelsPath,
      'anthropicVersion': ApiConfig.anthropicVersion,
      'anthropicConnectTimeout': _ms(ApiConfig.anthropicConnectTimeout),
      'anthropicReceiveTimeout': _ms(ApiConfig.anthropicReceiveTimeout),
      'defaultBedrockRegion': ApiConfig.defaultBedrockRegion,
      'bedrockConnectTimeout': _ms(ApiConfig.bedrockConnectTimeout),
      'bedrockReceiveTimeout': _ms(ApiConfig.bedrockReceiveTimeout),
      'bedrockRegions': ApiConfig.bedrockRegions,
      'bedrockAwsReviewErrors': ApiConfig.bedrockAwsReviewErrors,
      'bedrockConverseUrl': ApiConfig.bedrockConverseUrl('eu-west-1', 'model.x:0'),
      'bedrockConverseStreamUrl': ApiConfig.bedrockConverseStreamUrl('eu-west-1', 'model.x:0'),
      'chatMaxAttempts': ApiConfig.chatMaxAttempts,
      'chatRetryBaseDelay': _ms(ApiConfig.chatRetryBaseDelay),
      'chatRetryDelay': [for (var a = 1; a <= 5; a++) _ms(ApiConfig.chatRetryDelay(a))],
      'retryPolicyChat': {
        'maxAttempts': RetryPolicy.chat.maxAttempts,
        'delay': [for (var a = 1; a <= 5; a++) _ms(RetryPolicy.chat.delay(a))],
      },
    };

Map<String, Object?> _dio(Dio dio) => {
      'baseUrl': dio.options.baseUrl,
      'connectTimeout': dio.options.connectTimeout == null ? null : _ms(dio.options.connectTimeout!),
      'receiveTimeout': dio.options.receiveTimeout == null ? null : _ms(dio.options.receiveTimeout!),
      'sendTimeout': dio.options.sendTimeout == null ? null : _ms(dio.options.sendTimeout!),
      'headers': {
        for (final h in dio.options.headers.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
          h.key: '${h.value}',
      },
    };

Map<String, Object?> _client(TranscriptionClient c) => {
      'maxChunkSeconds': c.maxChunkSeconds,
      'maxConcurrentRequests': c.maxConcurrentRequests,
      'maxUploadBytes': c.maxUploadBytes,
      if (c is SpeakerReferenceTranscriptionClient) 'maxSpeakerReferences': c.maxSpeakerReferences,
    };

Map<String, Object?> _speech() => {
      // Every provider with speech models, the phone (not a cloud choice,
      // so not in speechProviders) included.
      'traits': {
        for (final p in ApiProvider.values.where((p) => p.speech))
          p.id: () {
            final t = ProviderRegistry.speechTraits(p);
            return {
              'maxChunkSeconds': t.maxChunkSeconds,
              'voiceStrategy': t.voiceStrategy.name,
              'maxVoicePeople': t.maxVoicePeople,
              'easeSecondsPerAudioSecond': t.easeSecondsPerAudioSecond,
              'minEaseSeconds': t.minEaseSeconds,
              'voiceStrategyFor': voiceStrategyFor(p).name,
              'maxVoicePeopleFor': maxVoicePeopleFor(p),
            };
          }(),
      },
      'traitsRefused': {
        for (final p in ApiProvider.values.where((p) => !p.speech))
          p.id: () {
            try {
              ProviderRegistry.speechTraits(p);
              return 'no error';
            } on ArgumentError catch (e) {
              return '${e.message}';
            }
          }(),
      },
      'clients': {
        'openai': _client(OpenAIClient(apiKey: 'k-golden')),
        'gemini': _client(GeminiClient(apiKey: 'k-golden')),
        'meta': _client(MetaClient(apiKey: 'k-golden')),
        'deepgram': _client(DeepgramClient(apiKey: 'k-golden')),
      },
      'dio': {
        'gemini': _dio(GeminiClient(apiKey: 'k-golden').dio),
        'anthropic': _dio(AnthropicClient(apiKey: 'k-golden').dio),
      },
      'geminiPartsFor': {
        for (final s in [0, 60, 1200, 1229, 1230, 1231, 2400, 2401, 3600, 7200, 7201]) '$s': GeminiClient.partsFor(s),
      },
      'geminiTranscribe1PartsFor': {
        for (final s in [0, 60, 840, 890, 891, 960, 1720, 1721, 3600, 7200]) '$s': GeminiClient.partsFor(s, model: 'gemini-transcribe-1'),
      },
      'geminiRateLimitWait': {
        for (final parts in [1, 2, 3, 4, 5, 6, 10]) '$parts': _ms(GeminiClient(apiKey: 'k-golden', parts: parts).rateLimitWait),
      },
      'geminiRetryDelayOf': {
        'no response': GeminiClient.retryDelayOf(null)?.inMilliseconds,
        '429 without hints': GeminiClient.retryDelayOf(
                Response(requestOptions: RequestOptions(), statusCode: 429, data: const {'error': {}}))
            ?.inMilliseconds,
      },
      'anthropic': {
        'fallbackModels': (AnthropicClient.fallbackModels.toList()..sort()),
        'fallbackBeta': AnthropicClient.fallbackBeta,
      },
      'deepgramQueryParameters': DeepgramClient.queryParameters,
    };

/// The request a key check sent: method, address, headers (the key shown as
/// `<key>`) and body (a multipart boundary as `BOUNDARY`, audio as its size).
class _Recorder implements HttpClientAdapter {
  final requests = <Map<String, Object?>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final bytes = <int>[];
    if (body != null) {
      await for (final b in body) {
        bytes.addAll(b);
      }
    }
    final boundary = _boundaryOf(o);
    requests.add({
      'method': o.method,
      'uri': o.uri.toString(),
      'headers': {
        for (final h in o.headers.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
          if (h.key.toLowerCase() != 'content-length')
            h.key: '${h.value}'.replaceAll(_key, '<key>').replaceAll(boundary ?? _key, 'BOUNDARY'),
      },
      'body': _body(bytes, boundary),
    });
    return ResponseBody.fromString('{}', 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  static String? _boundaryOf(RequestOptions o) {
    final type = '${o.headers[Headers.contentTypeHeader] ?? o.contentType ?? ''}';
    return RegExp('boundary=([^;]+)').firstMatch(type)?.group(1);
  }

  static Object? _body(List<int> bytes, String? boundary) {
    if (bytes.isEmpty) return null;
    if (boundary == null) return jsonDecode(utf8.decode(bytes));
    final text = latin1.decode(bytes);
    return [
      for (final part in text.split('--$boundary'))
        if (part.trim().isNotEmpty && part.trim() != '--')
          () {
            final split = part.indexOf('\r\n\r\n');
            final head = part.substring(0, split).trim();
            final content = part.substring(split + 4, part.length - 2);
            return {
              'headers': head.split('\r\n'),
              'content': head.toLowerCase().contains('audio/') ? '<${content.length} bytes>' : content,
            };
          }(),
    ];
  }

  @override
  void close({bool force = false}) {}
}

const _key = 'k-golden-check-123456789012345678901234567890';

Future<Map<String, Object?>> _keyChecks() async {
  final out = <String, Object?>{
    'timeout': _ms(KeyVerifier.timeout),
    'bedrockCheckModel': KeyVerifier.bedrockCheckModel,
  };
  for (final p in ApiProvider.values) {
    // Each provider gets a key of its own shape, so the format check passes
    // (the phone has no key and no shape).
    final prefix = p.keyForms.firstOrNull?.$1 ?? '';
    final recorder = _Recorder();
    final verifier = KeyVerifier(dio: Dio()..httpClientAdapter = recorder);
    final result = await verifier.verify(p, '$prefix$_key', region: p == ApiProvider.bedrock ? 'eu-west-1' : null);
    out[p.id] = {
      'status': result.status.name,
      'message': result.message.replaceAll(_key, '<key>'),
      'requests': [
        for (final r in recorder.requests) jsonDecode(jsonEncode(r).replaceAll('$prefix<key>', '<key>')),
      ],
    };
  }
  final recorder = _Recorder();
  await KeyVerifier(dio: Dio()..httpClientAdapter = recorder).verify(ApiProvider.bedrock, _key);
  out['bedrockDefaultRegionUri'] = recorder.requests.single['uri'];
  out['silentWav'] = {
    'length': KeyVerifier.silentWav().length,
    'header': KeyVerifier.silentWav().sublist(0, 44),
  };
  return out;
}

Map<String, Object?> _voices() => {
      'kVoiceMaxMs': kVoiceMaxMs,
      'kVoiceMinClipMs': kVoiceMinClipMs,
      'kVoiceGapSameMs': kVoiceGapSameMs,
      'kVoiceGapPeopleMs': kVoiceGapPeopleMs,
      'kVoiceGapRecordingMs': kVoiceGapRecordingMs,
      'kVoiceRefMinMs': kVoiceRefMinMs,
      'kOpenAiMaxVoicePeople': kOpenAiMaxVoicePeople,
      'chunkingSlackSeconds': VoiceChunking.slackSeconds,
      'chunkingMinChunkSeconds': VoiceChunking.minChunkSeconds,
      'maxReferenceMs': VoiceReferencesClient.maxReferenceMs,
      'referenceExtractorMinSeconds': ReferenceExtractor.minSeconds,
      'referenceExtractorMaxSeconds': ReferenceExtractor.maxSeconds,
      'leadInSeconds': {
        for (final (name, clips) in [
          ('nobody', <List<int>>[]),
          ('one clip', [
            [5000]
          ]),
          ('two clips one person', [
            [5000, 4000]
          ]),
          ('two people', [
            [5000],
            [3000, 2000]
          ]),
          ('empty person skipped', <List<int>>[
            [],
            [0],
            [7000]
          ]),
        ])
          name: VoiceChunking.leadInSecondsFor(clips),
      },
      'effectiveMaxChunkSeconds': {
        for (final p in ApiProvider.speechProviders)
          p.id: {
            for (final lead in [0.0, 12.5, 40.0, 200.0, 500.0, 1800.0])
              '$lead': VoiceChunking.effectiveMaxChunkSeconds(ProviderRegistry.speechTraits(p).maxChunkSeconds, lead),
          },
      },
    };

Future<String> _capture() async => const JsonEncoder.withIndent('  ').convert({
      'providers': [for (final p in ApiProvider.values) _provider(p)],
      'lists': {
        'keyed': [for (final p in ApiProvider.keyed) p.id],
        'speechProviders': [for (final p in ApiProvider.speechProviders) p.id],
        'textProviders': [for (final p in ApiProvider.textProviders) p.id],
      },
      'apiConfig': _apiConfig(),
      'speech': _speech(),
      'keyChecks': await _keyChecks(),
      'voices': _voices(),
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => mockStorage());

  test('provider facts and limits match the golden', () async {
    final now = await _capture();
    final file = File(_golden);
    if (Platform.environment['UPDATE_GOLDENS'] == '1') file.writeAsStringSync('$now\n');
    expect(now, file.readAsStringSync().trimRight());
  });
}
