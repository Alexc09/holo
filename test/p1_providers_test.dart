import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesper/core/api/gemini_client.dart';
import 'package:vesper/core/api/openai_client.dart';
import 'package:vesper/core/api/openrouter_client.dart';
import 'package:vesper/core/api/transcription_client.dart';
import 'package:vesper/core/config/api_config.dart';
import 'package:vesper/core/config/custom_models.dart';
import 'package:vesper/core/config/provider_keys.dart';
import 'package:vesper/core/services/key_health.dart';
import 'package:vesper/core/services/key_verifier.dart';
import 'package:vesper/core/utils/constants.dart';
import 'package:vesper/core/utils/pricing.dart';
import 'package:vesper/core/widgets/rich_select.dart';
import 'package:vesper/features/chat/services/chat_service.dart';
import 'package:vesper/features/transcription/services/summary_service.dart';

// ---------------------------------------------------------------------------
// Fake HTTP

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

/// An SSE body; [chunkSize] splits it into byte pieces (1 = one byte at a
/// time, crossing every multi-byte character).
ResponseBody _sse(String body, {int? chunkSize}) {
  final bytes = utf8.encode(body);
  final size = chunkSize ?? bytes.length;
  return ResponseBody(
    Stream.fromIterable([
      for (var i = 0; i < bytes.length; i += size)
        Uint8List.sublistView(bytes, i, i + size > bytes.length ? bytes.length : i + size),
    ]),
    200,
    headers: {
      Headers.contentTypeHeader: ['text/event-stream'],
    },
  );
}

Map<String, dynamic> _body(RequestOptions o) => o.data as Map<String, dynamic>;

// Recorded sample responses (shapes from the providers' docs).

const _geminiTextResponse = {
  'candidates': [
    {
      'content': {
        'parts': [
          {'text': 'Three things were decided.'}
        ],
        'role': 'model',
      },
      'finishReason': 'STOP',
      'index': 0,
    }
  ],
  'usageMetadata': {
    'promptTokenCount': 1200,
    'candidatesTokenCount': 40,
    'thoughtsTokenCount': 60,
    'totalTokenCount': 1300,
  },
  'modelVersion': 'gemini-x',
};

const _geminiSse = 'data: {"candidates":[{"content":{"parts":[{"text":"Hello"}],"role":"model"},"index":0}],'
    '"usageMetadata":{"promptTokenCount":10,"totalTokenCount":10}}\n'
    '\n'
    'data: {"candidates":[{"content":{"parts":[{"text":" there"}],"role":"model"},"finishReason":"STOP","index":0}],'
    '"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":3,"totalTokenCount":13}}\n'
    '\n';

Map<String, dynamic> _word(String text, String start, String end, String speaker) =>
    {'type': 'word_info', 'text': text, 'start_offset': start, 'end_offset': end, 'speaker': speaker};

/// An Interaction from gemini-3.5-transcribe with diarization + word times.
final _geminiTranscription = {
  'id': 'v1_abc',
  'object': 'interaction',
  'status': 'completed',
  'model': 'gemini-3.5-transcribe',
  'steps': [
    {
      'type': 'model_output',
      'content': [
        {
          'type': 'text',
          'text': 'Morning everyone. Hi Ben. Yes.',
          'annotations': [
            _word('Morning', '0s', '0.8s', 'spk_1'),
            _word('everyone.', '0.9s', '4s', 'spk_1'),
            _word('Hi', '4.2s', '4.5s', 'spk_2'),
            _word('Ben.', '4.6s', '3727.0s', 'spk_2'),
            _word('Yes.', '3730.5s', '3731s', 'spk_1'),
          ],
        }
      ],
    }
  ],
  'usage': {'total_input_tokens': 2000, 'total_output_tokens': 80, 'total_tokens': 2080},
};

const _openRouterResponse = {
  'id': 'gen-1',
  'object': 'chat.completion',
  'model': 'meta-llama/llama-4-maverick',
  'choices': [
    {
      'index': 0,
      'message': {'role': 'assistant', 'content': 'Sure.'},
      'finish_reason': 'stop',
    }
  ],
  'usage': {'prompt_tokens': 50, 'completion_tokens': 2, 'total_tokens': 52},
};

const _openRouterSse = ': OPENROUTER PROCESSING\n'
    '\n'
    'data: {"id":"gen-1","choices":[{"index":0,"delta":{"role":"assistant","content":"Hel"}}]}\n'
    '\n'
    ': OPENROUTER PROCESSING\n'
    'data: {"id":"gen-1","choices":[{"index":0,"delta":{"content":"lo"}}]}\n'
    '\n'
    'data: {"id":"gen-1","choices":[{"index":0,"delta":{},"finish_reason":"stop"}],'
    '"usage":{"prompt_tokens":20,"completion_tokens":2}}\n'
    '\n'
    'data: [DONE]\n';

const _openRouterModels = {
  'data': [
    {
      'id': 'meta-llama/llama-4-maverick',
      'name': 'Meta: Llama 4 Maverick',
      'pricing': {'prompt': '0.00000015', 'completion': '0.0000006'},
      'context_length': 1048576,
    },
    {
      'id': 'free/model:free',
      'name': 'Free thing',
      'pricing': {'prompt': '0', 'completion': '0'},
    },
    {'name': 'no id'},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    KeyHealth.resetForTest();
    CustomModelStore.setForTest(const []);
  });

  // -------------------------------------------------------------------------
  group('Gemini requests', () {
    test('chat body: system instruction, role mapping', () {
      final body = GeminiClient.buildChatBody(
        [
          {'role': 'user', 'content': 'Q1'},
          {'role': 'assistant', 'content': 'A1'},
          {'role': 'user', 'content': 'Q2'},
        ],
        systemPrompt: 'Be brief',
      );
      expect(body['systemInstruction'], {
        'parts': [
          {'text': 'Be brief'}
        ]
      });
      final contents = body['contents'] as List;
      expect(contents.map((c) => c['role']), ['user', 'model', 'user']);
      expect(contents[1]['parts'], [
        {'text': 'A1'}
      ]);
      expect(GeminiClient.buildChatBody([]).containsKey('systemInstruction'), isFalse);
    });

    test('transcribe body: Interactions request with an uploaded file, diarization, no storage', () {
      final body = GeminiClient.buildTranscribeBody(fileUri: 'https://g/v1beta/files/abc', mimeType: 'audio/m4a');
      expect(body['model'], 'gemini-3.5-transcribe');
      expect(body['store'], isFalse);
      expect(body['input'], [
        {'type': 'audio', 'uri': 'https://g/v1beta/files/abc', 'mime_type': 'audio/m4a'}
      ]);
      final mode = ((body['generation_config'] as Map)['transcription_config'] as Map)['mode'] as Map;
      expect(mode, {'type': 'verbatim', 'diarization_mode': 'speaker', 'timestamp_granularities': ['word']});
      expect(GeminiClient.mimeTypeFor('/x/chunk_1.m4a'), 'audio/m4a');
      expect(GeminiClient.mimeTypeFor('/x/talk.MP3'), 'audio/mp3');
      expect(GeminiClient.mimeTypeFor('/x/talk.wav'), 'audio/wav');
    });

    test('generateContent: URL, key header, parsed text + usage', () async {
      final adapter = _FakeAdapter((o) => _json(200, _geminiTextResponse));
      final client = GeminiClient(apiKey: 'AIzaTESTKEY000000000000000000000000000');
      client.dio.httpClientAdapter = adapter;

      final r = await client.generateContent(
        [
          {'role': 'user', 'content': 'Summarize'}
        ],
        model: AppConstants.geminiFlashLite,
        systemPrompt: 'sys',
      );
      final req = adapter.requests.single;
      expect(req.uri.toString(),
          '${ApiConfig.geminiBaseUrl}/v1beta/models/${AppConstants.geminiFlashLite}:generateContent');
      expect(req.headers['x-goog-api-key'], 'AIzaTESTKEY000000000000000000000000000');
      expect(req.headers.containsKey('Authorization'), isFalse);
      expect(_body(req)['contents'], isNotEmpty);
      expect(r.text, 'Three things were decided.');
      expect(r.inputTokens, 1200);
      expect(r.outputTokens, 100, reason: 'thinking tokens are billed as output');
    });

    test('stream: SSE URL and concatenated deltas with final usage', () async {
      final adapter = _FakeAdapter((o) => _sse(_geminiSse));
      final client = GeminiClient(apiKey: 'AIzaSTREAM00000000000000000000000000000');
      client.dio.httpClientAdapter = adapter;
      int? input, output;
      final text = await client.generateContentStream(
        [
          {'role': 'user', 'content': 'hi'}
        ],
        model: AppConstants.geminiFlash,
        onUsage: (i, o) {
          input = i;
          output = o;
        },
      ).join();
      expect(adapter.requests.single.uri.toString(),
          '${ApiConfig.geminiBaseUrl}/v1beta/models/${AppConstants.geminiFlash}:streamGenerateContent?alt=sse');
      expect(text, 'Hello there');
      expect(input, 10);
      expect(output, 3);
    });

    test('stream: same text when the body arrives one byte at a time (multi-byte characters intact)', () async {
      const sse = 'data: {"candidates":[{"content":{"parts":[{"text":"Grüße, "}],"role":"model"},"index":0}]}\n\n'
          'data: {"candidates":[{"content":{"parts":[{"text":"日本 🎙️"}],"role":"model"},"finishReason":"STOP","index":0}],'
          '"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":3,"totalTokenCount":13}}\n\n';
      final client = GeminiClient(apiKey: 'AIzaBYTES000000000000000000000000000000');
      client.dio.httpClientAdapter = _FakeAdapter((o) => _sse(sse, chunkSize: 1));
      final text = await client.generateContentStream([
        {'role': 'user', 'content': 'hi'}
      ], model: AppConstants.geminiFlash).join();
      expect(text, 'Grüße, 日本 🎙️');
    });

    test('parseSse yields each data payload', () {
      expect(GeminiClient.parseSse(_geminiSse).length, 2);
    });

    test('bad key: 400 "API key not valid" surfaces as a rejected key', () async {
      final adapter = _FakeAdapter((o) => _json(400, {
            'error': {'code': 400, 'message': 'API key not valid. Please pass a valid API key.', 'status': 'INVALID_ARGUMENT'}
          }));
      final client = GeminiClient(apiKey: 'AIzaBAD000000000000000000000000000000000');
      client.dio.httpClientAdapter = adapter;
      Object? error;
      try {
        await client.generateContent([
          {'role': 'user', 'content': 'x'}
        ], model: AppConstants.geminiFlash);
      } catch (e) {
        error = e;
      }
      expect(error, isA<GeminiException>());
      expect((error as GeminiException).isRetryable, isFalse);
      expect(describeAiError(error), 'Key rejected');
      await Future<void>.delayed(Duration.zero);
      expect(KeyHealth.issues.value[ApiProvider.gemini]?.kind, KeyIssueKind.invalid);
    });

    test('503 overloaded is retryable → "Provider error"', () async {
      var calls = 0;
      final adapter = _FakeAdapter((o) {
        calls++;
        return _json(503, {
          'error': {'code': 503, 'message': 'The model is overloaded. Please try again later.', 'status': 'UNAVAILABLE'}
        });
      });
      final client = GeminiClient(apiKey: 'AIza503000000000000000000000000000000000');
      client.dio.httpClientAdapter = adapter;
      // Retries sleep 3/6/12 s; cap the wait by running in fake time.
      Object? error;
      await _withFakeDelays(() async {
        try {
          await client.generateContent([
            {'role': 'user', 'content': 'x'}
          ], model: AppConstants.geminiFlash);
        } catch (e) {
          error = e;
        }
      });
      expect(calls, ApiConfig.chatMaxAttempts);
      expect(describeAiError(error!), 'Provider error');
    });
  });

  group('Gemini transcript parsing', () {
    test('word annotations become speaker turns with A/B labels and seconds', () {
      final r = GeminiClient.parseTranscript(_geminiTranscription);
      expect(r.segments.length, 3);
      expect(r.segments[0].speaker, 'A');
      expect(r.segments[0].text, 'Morning everyone.');
      expect(r.segments[0].start, 0);
      expect(r.segments[0].end, 4);
      expect(r.segments[1].speaker, 'B');
      expect(r.segments[1].start, closeTo(4.2, 1e-9));
      expect(r.segments[1].end, 3727);
      expect(r.segments[2].speaker, 'A');
      expect(r.fullText, 'Morning everyone. Hi Ben. Yes.');
      expect(GeminiClient.interactionUsageOf(_geminiTranscription), (2000, 80));
    });

    test('offset formats, speaker labels, and text without annotations', () {
      expect(GeminiClient.parseOffset('12.345s'), closeTo(12.345, 1e-9));
      expect(GeminiClient.parseOffset('12.5'), 12.5);
      expect(GeminiClient.parseOffset('1:02.5'), 62.5);
      expect(GeminiClient.parseOffset(7), 7);
      expect(GeminiClient.speakerLabel('spk_1'), 'A');
      expect(GeminiClient.speakerLabel('spk_26'), 'Z');
      expect(GeminiClient.speakerLabel('spk_27'), 'spk_27');
      expect(GeminiClient.speakerLabel(''), 'Unknown');
      final plain = GeminiClient.parseTranscript({
        'status': 'completed',
        'steps': [
          {
            'type': 'thought',
            'signature': 'x',
          },
          {
            'type': 'model_output',
            'content': [
              {'type': 'text', 'text': 'Just words.'}
            ]
          }
        ],
      });
      expect(plain.segments.single.speaker, 'Unknown');
      expect(plain.segments.single.text, 'Just words.');
      expect(GeminiClient.parseTranscript({'steps': []}).segments, isEmpty);
    });

    // Files API sequence: start → upload+finalize → files.get (poll) →
    // interactions → files.delete. [uploadState] is what the finalize answer
    // reports; [polls] how many files.get calls say PROCESSING before ACTIVE.
    _FakeAdapter geminiFilesAdapter({
      Object interaction = const {},
      String uploadState = 'PROCESSING',
      int polls = 1,
    }) {
      var seen = 0;
      const uploadUrl = 'https://generativelanguage.googleapis.com/upload/v1beta/files?upload_id=u1';
      const fileJson = {'name': 'files/abc', 'uri': 'https://generativelanguage.googleapis.com/v1beta/files/abc'};
      return _FakeAdapter((o) {
        final path = o.uri.path;
        if (o.uri.toString() == uploadUrl) {
          return _json(200, {
            'file': {...fileJson, 'state': uploadState}
          });
        }
        if (path == '/upload/v1beta/files') {
          return ResponseBody.fromString('{}', 200, headers: {
            Headers.contentTypeHeader: ['application/json'],
            'x-goog-upload-url': [uploadUrl],
          });
        }
        if (path == '/v1beta/files/abc' && o.method == 'GET') {
          seen++;
          return _json(200, {...fileJson, 'state': seen > polls ? 'ACTIVE' : 'PROCESSING'});
        }
        if (path == '/v1beta/files/abc' && o.method == 'DELETE') return _json(200, {});
        if (path == '/v1beta/interactions') return _json(200, interaction);
        return _json(404, {});
      });
    }

    test('transcribe(): Files API upload, ACTIVE poll, interaction by uri, delete', () async {
      final file = File('${Directory.systemTemp.path}/p1_gemini_${DateTime.now().microsecondsSinceEpoch}.m4a');
      await file.writeAsBytes([0, 1, 2, 3]);
      addTearDown(() => file.delete());
      final adapter = geminiFilesAdapter(interaction: _geminiTranscription, polls: 2);
      final client = GeminiClient(apiKey: 'AIzaTRANS0000000000000000000000000000000', filePollInterval: Duration.zero);
      client.dio.httpClientAdapter = adapter;
      final progress = <double>[];
      final r = await client.transcribe(file.path, onUploadProgress: progress.add);

      final calls = adapter.requests.map((o) => '${o.method} ${o.uri.path}').toList();
      expect(calls, [
        'POST /upload/v1beta/files',
        'POST /upload/v1beta/files',
        'GET /v1beta/files/abc',
        'GET /v1beta/files/abc',
        'GET /v1beta/files/abc',
        'POST /v1beta/interactions',
        'DELETE /v1beta/files/abc',
      ]);
      final start = adapter.requests[0];
      expect(start.headers['X-Goog-Upload-Protocol'], 'resumable');
      expect(start.headers['X-Goog-Upload-Command'], 'start');
      expect(start.headers['X-Goog-Upload-Header-Content-Length'], '4');
      expect(start.headers['X-Goog-Upload-Header-Content-Type'], 'audio/m4a');
      expect(start.headers['x-goog-api-key'], 'AIzaTRANS0000000000000000000000000000000');
      expect((_body(start)['file'] as Map)['display_name'], p.basename(file.path));
      final upload = adapter.requests[1];
      expect(upload.uri.queryParameters['upload_id'], 'u1');
      expect(upload.headers['X-Goog-Upload-Command'], 'upload, finalize');
      expect(upload.headers['X-Goog-Upload-Offset'], '0');
      expect(upload.headers[Headers.contentTypeHeader], 'audio/m4a');
      expect(upload.data, isA<Stream<List<int>>>(), reason: 'streamed from disk, not read into memory');
      final req = adapter.requests[5];
      expect(req.headers['Api-Revision'], '2026-05-20');
      final input = (_body(req)['input'] as List).first as Map;
      expect(input['uri'], 'https://generativelanguage.googleapis.com/v1beta/files/abc');
      expect(input['mime_type'], 'audio/m4a');
      expect(input.containsKey('data'), isFalse);
      expect(_body(req)['model'], AppConstants.transcriptionModelGemini);
      expect(_body(req)['store'], isFalse);
      expect(r.segments.length, 3);
      expect(client.maxChunkSeconds, lessThanOrEqualTo(30 * 60), reason: 'diarization caps audio at 30 min');
      expect(client.maxUploadBytes, greaterThan(20 * 1024 * 1024), reason: 'not bound by the inline cap any more');
    });

    test('transcribe(): a FAILED upload is retryable and the file is still deleted', () async {
      final file = File('${Directory.systemTemp.path}/p1_gemini_fail_${DateTime.now().microsecondsSinceEpoch}.m4a');
      await file.writeAsBytes([0]);
      addTearDown(() => file.delete());
      final adapter = geminiFilesAdapter(uploadState: 'FAILED');
      final client = GeminiClient(apiKey: 'AIzaUPFAIL000000000000000000000000000000', filePollInterval: Duration.zero);
      client.dio.httpClientAdapter = adapter;
      await expectLater(
        client.transcribe(file.path),
        throwsA(isA<TranscriptionException>().having((e) => e.isRetryable, 'retryable', isTrue)),
      );
      expect(adapter.requests.map((o) => '${o.method} ${o.uri.path}').toList(), [
        'POST /upload/v1beta/files',
        'POST /upload/v1beta/files',
        'DELETE /v1beta/files/abc',
      ]);
    });

    test('transcribe(): a failed interaction is a retryable TranscriptionException', () async {
      final file = File('${Directory.systemTemp.path}/p1_gemini_bad_${DateTime.now().microsecondsSinceEpoch}.m4a');
      await file.writeAsBytes([0]);
      addTearDown(() => file.delete());
      final adapter = geminiFilesAdapter(interaction: {'status': 'failed', 'steps': []}, uploadState: 'ACTIVE');
      final client = GeminiClient(apiKey: 'AIzaGARBLED00000000000000000000000000000', filePollInterval: Duration.zero);
      client.dio.httpClientAdapter = adapter;
      await expectLater(
        client.transcribe(file.path),
        throwsA(isA<TranscriptionException>().having((e) => e.isRetryable, 'retryable', isTrue)),
      );
      expect(adapter.requests.last.method, 'DELETE');
    });
  });

  // -------------------------------------------------------------------------
  group('OpenRouter requests', () {
    test('chatCompletion: base URL, bearer + X-Title headers, model id', () async {
      final adapter = _FakeAdapter((o) => _json(200, _openRouterResponse));
      final client = OpenRouterClient(apiKey: 'sk-or-v1-test0000000000000000');
      client.dio.httpClientAdapter = adapter;
      final r = await client.chatCompletion(
        [
          {'role': 'user', 'content': 'hi'}
        ],
        model: 'meta-llama/llama-4-maverick',
        systemPrompt: 'sys',
      );
      final req = adapter.requests.single;
      expect(req.uri.toString(), 'https://openrouter.ai/api/v1/chat/completions');
      expect(req.headers['Authorization'], 'Bearer sk-or-v1-test0000000000000000');
      expect(req.headers['X-Title'], 'holo');
      expect(_body(req)['model'], 'meta-llama/llama-4-maverick');
      expect((_body(req)['messages'] as List).first, {'role': 'system', 'content': 'sys'});
      expect(r.text, 'Sure.');
      expect(r.inputTokens, 50);
      expect(r.outputTokens, 2);
    });

    test('OpenAI and OpenRouter streams: same text when the body arrives one byte at a time', () async {
      const sse = 'data: {"choices":[{"index":0,"delta":{"content":"Grüße, "}}]}\n\n'
          'data: {"choices":[{"index":0,"delta":{"content":"日本 🎙️"}}]}\n\n'
          'data: [DONE]\n\n';
      Future<String> streamed(OpenAIClient client, String model) {
        client.dio.httpClientAdapter = _FakeAdapter((o) => _sse(sse, chunkSize: 1));
        return client.chatCompletionStream([
          {'role': 'user', 'content': 'hi'}
        ], model: model).join();
      }

      expect(await streamed(OpenAIClient(apiKey: 'sk-bytes00000000000000000000'), 'gpt-6-luna'), 'Grüße, 日本 🎙️');
      expect(await streamed(OpenRouterClient(apiKey: 'sk-or-v1-bytes0000000000000000'), 'deepseek/deepseek-v3.2'),
          'Grüße, 日本 🎙️');
    });

    test('stream: skips OPENROUTER PROCESSING comments, reads usage, stops at [DONE]', () async {
      final adapter = _FakeAdapter((o) => _sse(_openRouterSse));
      final client = OpenRouterClient(apiKey: 'sk-or-v1-stream000000000000000');
      client.dio.httpClientAdapter = adapter;
      int? input, output;
      final text = await client.chatCompletionStream(
        [
          {'role': 'user', 'content': 'hi'}
        ],
        model: 'deepseek/deepseek-v3.2',
        onUsage: (i, o) {
          input = i;
          output = o;
        },
      ).join();
      expect(text, 'Hello');
      expect(input, 20);
      expect(output, 2);
      expect(_body(adapter.requests.single)['stream'], isTrue);
    });

    test('an error object inside a 200 stream throws', () async {
      final adapter = _FakeAdapter((o) => _sse('data: {"error":{"code":402,"message":"Insufficient credits"}}\n\n'));
      final client = OpenRouterClient(apiKey: 'sk-or-v1-err00000000000000000');
      client.dio.httpClientAdapter = adapter;
      await expectLater(
        client.chatCompletionStream([
          {'role': 'user', 'content': 'hi'}
        ], model: 'x/y').toList(),
        throwsA(isA<OpenAIException>().having((e) => e.statusCode, 'code', 402)),
      );
    });

    test('401 marks the OpenRouter key rejected (not OpenAI)', () async {
      final adapter = _FakeAdapter((o) => _json(401, {
            'error': {'code': 401, 'message': 'No auth credentials found'}
          }));
      final client = OpenRouterClient(apiKey: 'sk-or-v1-bad00000000000000000');
      client.dio.httpClientAdapter = adapter;
      await expectLater(
        client.chatCompletion([
          {'role': 'user', 'content': 'hi'}
        ], model: 'x/y'),
        throwsA(isA<OpenAIException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(KeyHealth.issues.value.keys, [ApiProvider.openrouter]);
    });

    test('model list: prices per token become per 1M', () async {
      final adapter = _FakeAdapter((o) => _json(200, _openRouterModels));
      final client = OpenRouterClient(apiKey: 'sk-or-v1-list0000000000000000');
      client.dio.httpClientAdapter = adapter;
      final models = await client.listModels();
      expect(adapter.requests.single.uri.toString(), 'https://openrouter.ai/api/v1/models');
      expect(models.length, 2);
      expect(models.first.name, 'Meta: Llama 4 Maverick');
      expect(models.first.inputPerMillion, closeTo(0.15, 1e-9));
      expect(models.first.outputPerMillion, closeTo(0.60, 1e-9));
      final p = await client.fetchModelPricing('meta-llama/llama-4-maverick');
      expect(p!.$1, closeTo(0.15, 1e-9));
      expect(await client.fetchModelPricing('nope/none'), isNull);
    });

    test('plain OpenAI client is unchanged: api.openai.com, no X-Title', () async {
      final adapter = _FakeAdapter((o) => _json(200, _openRouterResponse));
      final client = OpenAIClient(apiKey: 'sk-plain00000000000000000');
      client.dio.httpClientAdapter = adapter;
      await client.chatCompletion([
        {'role': 'user', 'content': 'hi'}
      ], model: 'gpt-6-luna');
      final req = adapter.requests.single;
      expect(req.uri.toString(), 'https://api.openai.com/v1/chat/completions');
      expect(req.headers.containsKey('X-Title'), isFalse);
    });
  });

  // -------------------------------------------------------------------------
  group('Key validation', () {
    test('format rules per provider', () {
      expect(ApiProvider.gemini.looksLikeKey('AIza${'x' * 35}'), isTrue);
      expect(ApiProvider.gemini.looksLikeKey('AIza${'x' * 20}'), isFalse);
      expect(ApiProvider.gemini.looksLikeKey('sk-${'x' * 40}'), isFalse);
      expect(ApiProvider.openrouter.looksLikeKey('sk-or-v1-${'x' * 20}'), isTrue);
      expect(ApiProvider.openrouter.looksLikeKey('sk-${'x' * 40}'), isFalse);
      expect(ApiProvider.openai.looksLikeKey('sk-${'x' * 40}'), isTrue);
      expect(ApiProvider.openai.looksLikeKey('sk-or-v1-${'x' * 20}'), isTrue, reason: 'prefix only');
      expect(ApiProvider.bedrock.looksLikeKey('x' * 16), isTrue);
      expect(ApiProvider.bedrock.looksLikeKey('x' * 15), isFalse);
      expect(ApiProvider.meta.looksLikeKey('x' * 12), isTrue);
      expect(ApiProvider.gemini.keyFormatError('sk-abc'), contains('start with “AIza”'));
      expect(ApiProvider.gemini.keyFormatError('AIzaShort'), contains('too short'));
      expect(ApiProvider.gemini.keyFormatError(' AIza${'x' * 35} '), isNull);
      expect(ApiProvider.gemini.keyFormatError(''), contains('Paste your Google Gemini key'));
    });

    test('enum: ids, labels, storage keys, jobs', () {
      expect(ApiProvider.values.map((p) => p.id), ['openai', 'anthropic', 'gemini', 'openrouter', 'bedrock', 'meta']);
      expect(ApiProvider.gemini.secureStorageKey, 'gemini_api_key');
      expect(ApiProvider.openrouter.secureStorageKey, 'openrouter_api_key');
      expect(ApiProvider.openai.secureStorageKey, 'openai_api_key');
      expect(ApiProvider.gemini.label, 'Gemini');
      expect(ApiProvider.gemini.longLabel, 'Google Gemini');
      expect(ApiProvider.speechProviders, [ApiProvider.openai, ApiProvider.gemini, ApiProvider.meta]);
      expect(ApiProvider.textProviders,
          [ApiProvider.openai, ApiProvider.anthropic, ApiProvider.gemini, ApiProvider.openrouter, ApiProvider.bedrock]);
      expect(ApiProvider.fromId('openrouter'), ApiProvider.openrouter);
    });

    test('KeyVerifier: Gemini GET /v1beta/models with the header', () async {
      final adapter = _FakeAdapter((o) => _json(200, {
            'models': [
              {'name': 'models/gemini-x'}
            ]
          }));
      final v = KeyVerifier(dio: Dio()..httpClientAdapter = adapter);
      final r = await v.verify(ApiProvider.gemini, 'AIza${'g' * 35}');
      expect(r.isOk, isTrue);
      expect(r.message, 'Key works. Connected to Gemini.');
      final req = adapter.requests.single;
      expect(req.uri.toString(), startsWith('https://generativelanguage.googleapis.com/v1beta/models'));
      expect(req.headers['x-goog-api-key'], 'AIza${'g' * 35}');
    });

    test('KeyVerifier: Gemini 400 "API key not valid" → invalid with Google copy', () async {
      final adapter = _FakeAdapter((o) => _json(400, {
            'error': {'code': 400, 'message': 'API key not valid. Please pass a valid API key.', 'status': 'INVALID_ARGUMENT'}
          }));
      final v = KeyVerifier(dio: Dio()..httpClientAdapter = adapter);
      final r = await v.verify(ApiProvider.gemini, 'AIza${'g' * 35}');
      expect(r.status, KeyCheckStatus.invalid);
      expect(r.message, ApiProvider.gemini.keyRejectedMessage);
    });

    test('KeyVerifier: OpenRouter GET /key; 401 → invalid', () async {
      final adapter = _FakeAdapter((o) => o.uri.path.endsWith('/key')
          ? (o.headers['Authorization'] == 'Bearer sk-or-v1-${'k' * 20}'
              ? _json(200, {
                  'data': {'label': 'holo', 'usage': 0.1, 'limit': null, 'is_free_tier': false}
                })
              : _json(401, {
                  'error': {'code': 401, 'message': 'User not found.'}
                }))
          : _json(404, {}));
      final v = KeyVerifier(dio: Dio()..httpClientAdapter = adapter);
      final ok = await v.verify(ApiProvider.openrouter, 'sk-or-v1-${'k' * 20}');
      expect(ok.isOk, isTrue);
      expect(ok.message, 'Key works. Connected to OpenRouter.');
      expect(adapter.requests.single.uri.toString(), 'https://openrouter.ai/api/v1/key');
      final bad = await v.verify(ApiProvider.openrouter, 'sk-or-v1-${'z' * 20}');
      expect(bad.status, KeyCheckStatus.invalid);
      expect(bad.message, ApiProvider.openrouter.keyRejectedMessage);
    });

    test('KeyVerifier: a wrong-shaped key is rejected without a request', () async {
      final adapter = _FakeAdapter((o) => _json(200, {}));
      final v = KeyVerifier(dio: Dio()..httpClientAdapter = adapter);
      final r = await v.verify(ApiProvider.gemini, 'sk-${'x' * 40}');
      expect(r.status, KeyCheckStatus.invalid);
      expect(r.message, contains('AIza'));
      expect(adapter.requests, isEmpty);
    });

    test('KeyVerifier: OpenRouter key shape is a hint only — GET /key decides', () async {
      // `sk-or-v1-` + 64 hex is what OpenRouter documents, but a key that
      // looks different must still be checked with the service, not refused.
      final adapter = _FakeAdapter((o) => _json(200, {
            'data': {'label': 'odd', 'usage': 0}
          }));
      final v = KeyVerifier(dio: Dio()..httpClientAdapter = adapter);
      final r = await v.verify(ApiProvider.openrouter, 'or-${'x' * 40}');
      expect(r.isOk, isTrue);
      expect(adapter.requests.single.uri.toString(), 'https://openrouter.ai/api/v1/key');
      expect(ApiProvider.openrouter.keyFormatStrict, isFalse);
      expect(ApiProvider.openrouter.keyFormatError('or-${'x' * 40}'), contains('sk-or-v1-'), reason: 'soft hint copy');
      expect(ApiProvider.gemini.keyFormatStrict, isTrue);
    });
  });

  // -------------------------------------------------------------------------
  group('Routing', () {
    test('providerOf: built-ins, speech entries, custom models, anthropic ids', () {
      CustomModelStore.setForTest(const [
        CustomModel(id: 'amazon.nova-pro-v1:0', displayName: 'Nova', inputPricePerMillion: 1, outputPricePerMillion: 2),
        CustomModel(
            id: 'qwen/qwen3-235b',
            displayName: 'Qwen',
            inputPricePerMillion: 1,
            outputPricePerMillion: 2,
            provider: CustomModel.providerOpenRouter),
      ]);
      expect(ChatService.providerOf('gpt-6-luna'), ApiProvider.openai);
      expect(ChatService.providerOf(AppConstants.geminiPro), ApiProvider.gemini);
      expect(ChatService.providerOf(AppConstants.transcriptionModelGemini), ApiProvider.gemini);
      expect(ChatService.providerOf(AppConstants.openRouterLlama), ApiProvider.openrouter);
      expect(ChatService.providerOf('global.anthropic.claude-haiku-5-5'), ApiProvider.bedrock);
      expect(ChatService.providerOf('anthropic.claude-old'), ApiProvider.bedrock);
      expect(ChatService.providerOf('amazon.nova-pro-v1:0'), ApiProvider.bedrock);
      expect(ChatService.providerOf('qwen/qwen3-235b'), ApiProvider.openrouter);
      expect(ApiPricing.getProvider('qwen/qwen3-235b'), 'openrouter');
      expect(ApiPricing.getProvider(AppConstants.transcriptionModelMuse), 'meta');
    });

    test('a missing key for the model\'s provider is "No API key"', () async {
      Object? error;
      try {
        await ChatService().sendMessage('q', '', [],
            model: AppConstants.geminiFlash, keys: const ProviderKeys(openai: 'sk-x'));
      } catch (e) {
        error = e;
      }
      expect(error, isA<MissingKeyException>());
      expect((error as MissingKeyException).provider, ApiProvider.gemini);
      expect(describeAiError(error), 'No API key');
      // Legacy parameters still reach OpenAI/Bedrock.
      expect(
        () => ChatService().sendMessageStream('q', '', [], model: 'gpt-6-luna', bedrockApiKey: 'b'),
        throwsA(isA<MissingKeyException>()),
      );
    });

    test('each model goes to its own host with its own key', () async {
      final hosts = <String>[];
      final auth = <String?>[];
      ResponseBody handler(RequestOptions o) {
        hosts.add(o.uri.host);
        auth.add(o.headers['Authorization'] as String? ?? o.headers['x-goog-api-key'] as String?);
        return o.uri.host.contains('google') ? _json(200, _geminiTextResponse) : _json(200, _openRouterResponse);
      }

      const keys = ProviderKeys(
        openai: 'sk-openai-key-0000000000',
        gemini: 'AIzaROUTE000000000000000000000000000000',
        openrouter: 'sk-or-v1-route0000000000000000',
      );
      // Clients share one Dio per (base URL, key), so priming each with the
      // fake adapter makes the service's own clients use it.
      OpenAIClient(apiKey: keys.openai!).dio.httpClientAdapter = _FakeAdapter(handler);
      GeminiClient(apiKey: keys.gemini!).dio.httpClientAdapter = _FakeAdapter(handler);
      OpenRouterClient(apiKey: keys.openrouter!).dio.httpClientAdapter = _FakeAdapter(handler);

      final svc = ChatService();
      // Only Anthropic can bill a different (fallback) model.
      expect((await svc.sendMessage('q', 'ctx', [], model: 'gpt-6-luna', keys: keys)).billedModel, 'gpt-6-luna');
      await svc.sendMessage('q', 'ctx', [], model: AppConstants.geminiFlash, keys: keys);
      await svc.sendMessage('q', 'ctx', [], model: AppConstants.openRouterDeepSeek, keys: keys);
      expect(hosts, ['api.openai.com', 'generativelanguage.googleapis.com', 'openrouter.ai']);
      expect(auth, ['Bearer ${keys.openai}', keys.gemini, 'Bearer ${keys.openrouter}']);
    });

    test('ProviderKeys: empty strings count as missing; merge keeps the bundle', () {
      const k = ProviderKeys(openai: '', gemini: 'g');
      expect(k.has(ApiProvider.openai), isFalse);
      expect(k[ApiProvider.gemini], 'g');
      final m = k.merge(openai: 'legacy', bedrock: 'b', bedrockRegion: 'us-east-1');
      expect(m[ApiProvider.openai], 'legacy');
      expect(m[ApiProvider.bedrock], 'b');
      expect(m[ApiProvider.gemini], 'g');
      expect(m.bedrockRegion, 'us-east-1');
    });
  });

  // -------------------------------------------------------------------------
  group('Pricing', () {
    test('rates and provider ids for the new models', () {
      for (final m in AppConstants.availableModels) {
        expect(ApiPricing.chatRates(m.id), isNotNull, reason: m.id);
        expect(ApiPricing.getProvider(m.id), m.provider, reason: m.id);
        expect(ApiProvider.fromId(m.provider), isNotNull, reason: m.id);
      }
      for (final m in AppConstants.transcriptionModels) {
        expect(ApiPricing.transcriptionPricing[m.id], isNotNull, reason: m.id);
        expect(ApiPricing.getProvider(m.id), m.provider, reason: m.id);
      }
      expect(ApiPricing.calculateChatCost(AppConstants.geminiFlashLite, 1000000, 0),
          ApiPricing.geminiPricing[AppConstants.geminiFlashLite]!.$1);
      final hour = ApiPricing.calculateTranscriptionCost(3600, model: AppConstants.transcriptionModelGemini);
      expect(hour, greaterThan(0));
      expect(hour, lessThan(ApiPricing.calculateTranscriptionCost(3600, model: AppConstants.transcriptionModelDiarize)));
      // The text entry and the audio entry of Gemini Flash price differently.
      expect(ApiPricing.costPerHour(AppConstants.geminiFlash), isNot(ApiPricing.costPerHour(AppConstants.transcriptionModelGemini)));
      expect(ApiPricing.chatRates(AppConstants.transcriptionModelGemini), isNull);
      expect(ApiPricing.calculateTranscriptionCost(60, model: AppConstants.transcriptionModelGemini), closeTo(0.0051, 1e-6));
    });

    test('custom OpenRouter model: provider, rates, JSON round trip', () {
      const m = CustomModel(
        id: 'qwen/qwen3-235b',
        displayName: 'Qwen 3',
        inputPricePerMillion: 0.2,
        outputPricePerMillion: 0.8,
        provider: CustomModel.providerOpenRouter,
      );
      CustomModelStore.setForTest(const [m]);
      expect(ApiPricing.chatRates('qwen/qwen3-235b'), (0.2, 0.8));
      expect(ApiPricing.getProvider('qwen/qwen3-235b'), 'openrouter');
      expect(m.toAIModel().provider, 'openrouter');
      expect(m.toAIModel().providerLabel, 'OpenRouter');
      final back = CustomModel.fromJson(m.toJson())!;
      expect(back.provider, 'openrouter');
      // Files saved before OpenRouter existed carry no provider → Bedrock.
      expect(CustomModel.fromJson({'id': 'amazon.nova', 'name': 'Nova', 'input': 1, 'output': 2})!.provider, 'bedrock');
      expect(CustomModel.fromJson({'id': 'x', 'provider': 'mystery'})!.provider, 'bedrock');
    });

    test('custom model id rules', () {
      expect(CustomModel.idError('openrouter', 'meta-llama/llama-4-maverick'), isNull);
      expect(CustomModel.idError('openrouter', 'deepseek/deepseek-v3.2:free'), isNull);
      expect(CustomModel.idError('openrouter', 'llama 4'), contains('spaces'));
      expect(CustomModel.idError('openrouter', 'llama-4-maverick'), contains('maker/model'));
      expect(CustomModel.idError('openrouter', ''), 'Enter the OpenRouter model ID.');
      expect(CustomModel.idError('bedrock', 'amazon.nova-pro-v1:0'), isNull);
      expect(CustomModel.idError('bedrock', ''), 'Enter the Bedrock model ID.');
    });

    test('price bubble: short provider names and the OpenRouter note', () {
      final gemini = AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.geminiFlash);
      final lines = richSelectPriceLines(gemini.displayName, modelPrice(gemini))!;
      expect(lines.head, 'Gemini 3.8 Flash · Gemini');
      expect(lines.note, '');
      final or = AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openRouterLlama);
      final orLines = richSelectPriceLines(or.displayName, modelPrice(or))!;
      expect(orLines.head, endsWith(' · OpenRouter'));
      expect(orLines.note, 'Price set by OpenRouter');
      expect(richSelectPriceText(or.displayName, modelPrice(or)), endsWith('Price set by OpenRouter'));
      final bedrock = AppConstants.availableModels.firstWhere((m) => m.provider == 'bedrock');
      expect(richSelectPriceLines(bedrock.displayName, modelPrice(bedrock))!.head, endsWith(' · Bedrock'));
      final stt = AppConstants.transcriptionModels.firstWhere((m) => m.provider == 'gemini');
      expect(richSelectPriceLines(stt.displayName, modelPrice(stt))!.rate.first, contains('per minute of audio'));
      expect(kModelGroups, ['OpenAI', 'Anthropic', 'Gemini', 'OpenRouter', 'Bedrock', 'Meta', 'Custom models']);
    });
  });

  // -------------------------------------------------------------------------
  group('Model metadata and remapping', () {
    test('creature patterns', () {
      expect(ModelCreature.forName('gemini-3.5-transcribe Gemini 3.5 Transcribe'), ModelCreature.parrot);
      expect(ModelCreature.forName('gemini-3.5-flash-lite Gemini 3.5 Flash-Lite'), ModelCreature.hummingbird);
      expect(ModelCreature.forName('gemini-3.8-flash Gemini 3.8 Flash'), ModelCreature.fox);
      expect(ModelCreature.forName('gemini-4-argon Gemini 4 Argon'), ModelCreature.wolf);
      expect(ModelCreature.forName('gemini-3.1-pro-preview Gemini 3.1 Pro'), ModelCreature.wolf);
      expect(ModelCreature.forName('mistralai/mistral-large-4-0 Mistral Large 4'), ModelCreature.wolf);
      expect(ModelCreature.forName('deepseek/deepseek-v4.1-flash DeepSeek V4.1 Flash'), ModelCreature.owl);
      expect(ModelCreature.forName('meta-llama/llama-4-maverick Llama 4 Maverick'), ModelCreature.fox);
      expect(ModelCreature.forName('qwen/qwen3-235b Qwen'), ModelCreature.blob);
      for (final m in AppConstants.availableModels) {
        expect(ModelCreature.forModel(m), ModelCreature.forName('${m.id} ${m.displayName}'),
            reason: 'explicit creature must agree with the pattern for ${m.id}');
      }
    });

    test('provider labels and defaults per provider', () {
      expect(const AIModel(id: 'x', displayName: 'x', provider: 'gemini').providerLabel, 'Google Gemini');
      expect(const AIModel(id: 'x', displayName: 'x', provider: 'openrouter').providerLabel, 'OpenRouter');
      expect(const AIModel(id: 'x', displayName: 'x', provider: 'bedrock').providerLabel, 'AWS Bedrock');
      expect(const AIModel(id: 'x', displayName: 'x', provider: 'openrouter').apiProvider, ApiProvider.openrouter);

      expect(AppConstants.defaultTextModelFor(ApiProvider.openai), 'gpt-6-luna');
      expect(AppConstants.defaultTextModelFor(ApiProvider.gemini), AppConstants.geminiFlashLite);
      expect(AppConstants.defaultTextModelFor(ApiProvider.openrouter), AppConstants.openRouterDeepSeek);
      expect(AppConstants.defaultTextModelFor(ApiProvider.bedrock), 'global.anthropic.claude-haiku-5-5');
      expect(AppConstants.defaultTranscriptionModelFor(ApiProvider.gemini), AppConstants.transcriptionModelGemini);
      expect(AppConstants.defaultTranscriptionModelFor(ApiProvider.meta), AppConstants.transcriptionModelMuse);
      expect(AppConstants.defaultTranscriptionModelFor(ApiProvider.openrouter), AppConstants.defaultTranscriptionModel);
      final ids = AppConstants.availableModels.map((m) => m.id).toSet();
      final sttIds = AppConstants.transcriptionModels.map((m) => m.id).toSet();
      for (final p in ApiProvider.values) {
        expect(ids, contains(AppConstants.defaultTextModelFor(p)), reason: p.id);
        expect(ids, contains(AppConstants.defaultTagModelFor(p)), reason: p.id);
        expect(sttIds, contains(AppConstants.defaultTranscriptionModelFor(p)), reason: p.id);
      }
      expect(ids.intersection(sttIds), isEmpty, reason: 'text and speech ids never collide');
    });

    test('replacementModelId keeps working', () {
      expect(AppConstants.replacementModelId('gpt-5.6-terra', 'gpt-6-luna'), 'gpt-6.1-terra');
      expect(AppConstants.replacementModelId('global.anthropic.claude-sonnet-4-5', 'gpt-6-luna'),
          'global.anthropic.claude-sonnet-5-5');
      expect(AppConstants.replacementModelId('gemini-2.5-flash', AppConstants.geminiFlashLite),
          AppConstants.geminiFlashLite);
    });
  });
}

/// Runs [body] with `Future.delayed` resolved immediately (fake async).
Future<void> _withFakeDelays(Future<void> Function() body) async {
  // ApiConfig.chatRetryDelay sums to 21 s; the retries use real timers, so
  // give them a fake clock via a zone that resolves delays instantly.
  await runZoned(body, zoneSpecification: ZoneSpecification(
    createTimer: (self, parent, zone, duration, f) => parent.createTimer(zone, Duration.zero, f),
  ));
}
