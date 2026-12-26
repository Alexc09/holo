// R2 pin: every AI client's retry and error behaviour, as a table. For each
// client and each failure (400/401/408/409/424/429 with and without
// Retry-After/500, a receive timeout, a dropped connection) it records how
// many requests were sent, the delays waited between them, and what came out:
// the exception's type, status, retryable flag, message (and Retry-After for
// speech), plus what describeAiError says. Written against the clients before
// the shared HTTP helper (lib/core/api/ai_http.dart) replaced their copied
// loops; the table must not change.
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/io.dart';
import 'package:holo/core/api/ai_errors.dart';
import 'package:holo/core/api/ai_http.dart';
import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/deepgram_client.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/meta_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/api/openrouter_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';

const _msgs = [
  {'role': 'user', 'content': 'hi'}
];

/// One failure the server (or the network) produces.
class _Case {
  const _Case(this.name, this.reply);
  final String name;
  final FutureOr<FakeReply> Function() reply;
  bool get timesOut => name == 'timeout';
}

/// An error body every client can read its message from: OpenAI, Anthropic,
/// Gemini and Meta read `error.message`, Bedrock `message`, Deepgram `err_msg`.
FakeReply _error(int status, {bool retryAfter = false}) => FakeReply.json(
      status,
      {
        'error': {'message': 'E$status', 'type': 'T', 'status': 'S'},
        'message': 'M$status',
        'err_msg': 'D$status',
      },
      headers: retryAfter ? const {'retry-after': '7'} : const {},
    );

final _cases = [
  for (final s in [400, 401, 408, 409, 424, 500]) _Case('$s', () => _error(s)),
  _Case('429+RA', () => _error(429, retryAfter: true)),
  _Case('429', () => _error(429)),
  _Case('timeout', () => Completer<FakeReply>().future),
  _Case('conn', () => throw const SocketException('Connection refused')),
];

/// The Dio timeouts the clients arm as timers; anything else is a wait the
/// client itself chose.
final _timeouts = {
  Duration(seconds: 30),
  Duration(minutes: 5),
  Duration(minutes: 10),
  Duration(minutes: 12),
  Duration(minutes: 20),
};

Duration _noDelay(int _) => Duration.zero;

String _fmt(Duration d) => '${d.inMilliseconds / 1000}s';

/// Run-length list of delays: `3.0s,6.0s,12.0s` or `7.0s×128`.
String _delays(List<Duration> all) {
  final out = <String>[];
  var i = 0;
  while (i < all.length) {
    var j = i;
    while (j < all.length && all[j] == all[i]) {
      j++;
    }
    out.add(j - i == 1 ? _fmt(all[i]) : '${_fmt(all[i])}×${j - i}');
    i = j;
  }
  return out.join(',');
}

String _outcome(Object e) {
  final p = <String>[e.runtimeType.toString()];
  switch (e) {
    case OpenAIException e:
      p.addAll(['status=${e.statusCode}', 'retry=${e.isRetryable}', 'code=${e.errorCode}', 'keyRefused=${e.keyRefused}']);
      p.add('msg=${e.message}');
    case AnthropicException e:
      p.addAll(['status=${e.statusCode}', 'retry=${e.isRetryable}', 'type=${e.type}', 'msg=${e.message}']);
    case BedrockException e:
      p.addAll(['status=${e.statusCode}', 'retry=${e.isRetryable}', 'hint=${e.hint != null}', 'msg=${e.message}']);
    case GeminiException e:
      p.addAll(['status=${e.statusCode}', 'retry=${e.isRetryable}', 'msg=${e.message}']);
    case TranscriptionException e:
      p.addAll([
        'status=${e.statusCode}',
        'retry=${e.isRetryable}',
        'after=${e.retryAfter == null ? null : _fmt(e.retryAfter!)}',
        'failure=${e.failure?.name}',
        'msg=${e.message}',
      ]);
    case DioException e:
      p.add('type=${e.type.name}');
    default:
      p.add('$e');
  }
  // One line per row: Dio's own messages can run over several.
  return '${p.join(' ')} | ai=${describeAiError(e)}'.replaceAll('\n', ' / ');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  late Directory dir;
  late String audio;

  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('ai_http_behaviour');
    audio = '${dir.path}/chunk_0.m4a';
    File(audio).writeAsBytesSync(List.filled(64, 1));
  });
  tearDownAll(() => dir.deleteSync(recursive: true));
  setUp(() {
    mockStorage();
    OpenAICompatibleClient.resetForTest();
  });

  // Each call gets its own key so no client shares a cached Dio with
  // another row (Bedrock has one Dio for every key, as in the app).
  var n = 0;
  String key(String prefix) => '$prefix-${n++}';

  /// Gemini speech: the upload succeeds, the interactions request fails.
  bool geminiSpeechSetup(FakeRequestLog r) => !r.uri.path.endsWith('/interactions');
  FakeReply geminiSpeechOk(FakeRequestLog r) {
    if (r.uri.path == ApiConfig.geminiUploadPath) {
      return FakeReply.json(200, {}, headers: {'x-goog-upload-url': 'https://upload.example/u1'});
    }
    if (r.uri.host == 'upload.example') {
      return FakeReply.json(200, {
        'file': {'name': 'files/abc', 'uri': 'https://g.example/files/abc', 'state': 'ACTIVE'}
      });
    }
    return FakeReply.json(200, {}); // files.delete
  }

  Future<void> drain(Stream<String> s) async {
    await for (final _ in s) {}
  }

  final calls = <String, Future<void> Function()>{
    'openai.chat': () => OpenAIClient(apiKey: key('sk')).chatCompletion(_msgs, model: 'gpt-6-luna'),
    'openrouter.chat': () => OpenRouterClient(apiKey: key('sk-or')).chatCompletion(_msgs, model: 'a/b'),
    'compatible.chat': () => OpenAICompatibleClient(baseUrl: 'https://compat.example/v1', apiKey: key('ck'))
        .chatCompletion(_msgs, model: 'm'),
    'compatible.test': () =>
        OpenAICompatibleClient(baseUrl: 'https://compat.example/v1', apiKey: key('ck')).testConnection('m'),
    'anthropic.chat': () => AnthropicClient(apiKey: key('sk-ant')).createMessage(_msgs, model: 'claude-haiku-5-5'),
    'bedrock.chat': () =>
        BedrockClient(apiKey: key('ABSK'), region: 'ap-southeast-1').invokeModel('global.anthropic.claude-haiku-5-5', _msgs),
    'gemini.chat': () => GeminiClient(apiKey: key('AIza')).generateContent(_msgs, model: 'gemini-3.5-flash'),
    'openai.stream': () => drain(OpenAIClient(apiKey: key('sk')).chatCompletionStream(_msgs, model: 'gpt-6-luna')),
    'compatible.stream': () => drain(OpenAICompatibleClient(baseUrl: 'https://compat.example/v1', apiKey: key('ck'))
        .chatCompletionStream(_msgs, model: 'm')),
    'anthropic.stream': () =>
        drain(AnthropicClient(apiKey: key('sk-ant')).createMessageStream(_msgs, model: 'claude-haiku-5-5')),
    'bedrock.stream': () => drain(BedrockClient(apiKey: key('ABSK'), region: 'ap-southeast-1')
        .invokeModelStream('global.anthropic.claude-haiku-5-5', _msgs)),
    'gemini.stream': () =>
        drain(GeminiClient(apiKey: key('AIza')).generateContentStream(_msgs, model: 'gemini-3.5-flash')),
    'openai.speech': () => OpenAIClient(apiKey: key('sk')).transcribe(audio),
    'meta.speech': () => MetaClient(apiKey: key('meta')).transcribe(audio),
    'deepgram.speech': () => DeepgramClient(apiKey: key('dg')).transcribe(audio),
    'gemini.speech': () => GeminiClient(apiKey: key('AIza')).transcribe(audio),
  };

  /// One row: `attempts=… delays=… <outcome>`.
  Future<String> row(String client, _Case c) async {
    http.reset((r) {
      if (client == 'gemini.speech' && geminiSpeechSetup(r)) return geminiSpeechOk(r);
      return c.reply();
    });
    final delays = <Duration>[];
    Object? error;
    await runZoned(
      () async {
        try {
          await calls[client]!();
        } catch (e) {
          error = e;
        }
      },
      zoneSpecification: ZoneSpecification(createTimer: (self, parent, zone, duration, f) {
        if (!_timeouts.contains(duration) && duration > Duration.zero) delays.add(duration);
        // Waits run at once. Dio's long timeouts stay real (the reply
        // cancels them), except in the timeout case, where they fire now.
        final keep = !c.timesOut && duration >= const Duration(minutes: 5);
        return parent.createTimer(zone, keep ? duration : Duration.zero, f);
      }),
    );
    final attempts =
        client == 'gemini.speech' ? http.requests.where((r) => !geminiSpeechSetup(r)).length : http.requests.length;
    return 'attempts=$attempts delays=[${_delays(delays)}] ${error == null ? 'no error' : _outcome(error!)}';
  }

  group('shared helper', () {
    test('one Dio per address, key, headers and timeouts; an adapter can be given', () {
      Dio make(String key, {HttpClientAdapter? adapter}) => AiHttp.dio(
            baseUrl: 'https://a.example',
            apiKey: key,
            headers: {'Authorization': 'Bearer $key'},
            connectTimeout: const Duration(seconds: 30),
            receiveTimeout: const Duration(minutes: 5),
            adapter: adapter,
          );
      final adapter = IOHttpClientAdapter();
      expect(identical(make('k1'), make('k1')), isTrue);
      expect(identical(make('k1'), make('k2')), isFalse);
      expect(make('k1', adapter: adapter).httpClientAdapter, same(adapter));
      expect(make('k1').options.headers['Authorization'], 'Bearer k1');
    });

    test('every provider exception is an AiProviderException naming its provider', () {
      expect(AnthropicException('x').provider, ApiProvider.anthropic);
      expect(BedrockException('x').provider, ApiProvider.bedrock);
      expect(GeminiException('x').provider, ApiProvider.gemini);
      expect(OpenAIException('x').provider, ApiProvider.openai);
      expect(OpenAIException('x', provider: ApiProvider.openrouter).provider, ApiProvider.openrouter);
    });

    test('an OpenRouter error says it came from OpenRouter', () async {
      http.reset((_) => _error(400));
      Object? error;
      try {
        await OpenRouterClient(apiKey: key('sk-or')).chatCompletion(_msgs, model: 'a/b');
      } catch (e) {
        error = e;
      }
      expect((error as AiProviderException).provider, ApiProvider.openrouter);
    });

    test('withRetry: only Dio failures that map to a retryable error are sent again', () async {
      var sends = 0;
      final dioError = DioException(requestOptions: RequestOptions(), type: DioExceptionType.connectionError);
      const fast = RetryPolicy(maxAttempts: 3, delay: _noDelay);
      await expectLater(
        withRetry<void>(() async {
          sends++;
          throw dioError;
        }, onError: (_) => GeminiException('busy', isRetryable: true), policy: fast),
        throwsA(isA<GeminiException>()),
      );
      expect(sends, 3);
      sends = 0;
      await expectLater(
        withRetry<void>(() async {
          sends++;
          throw StateError('not Dio');
        }, onError: (_) => GeminiException('busy', isRetryable: true), policy: fast),
        throwsStateError,
      );
      expect(sends, 1);
    });
  });

  test('withRetry: a cancel during the wait ends it at once, sends nothing more and leaves no loose error', () async {
    final cancel = RequestCancel();
    var sent = 0;
    final watch = Stopwatch()..start();
    final run = withRetry<void>(
      () async {
        sent++;
        throw DioException(requestOptions: RequestOptions());
      },
      onError: (_) => OpenAIException('busy', statusCode: 503, isRetryable: true),
      policy: RetryPolicy(maxAttempts: 4, delay: (_) => const Duration(seconds: 5)),
      cancel: cancel,
    );
    final failed = expectLater(run, throwsA(isA<OpenAIException>()));
    await pumpEventQueue();
    cancel.cancel();
    await failed;
    await pumpEventQueue();
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    expect((sent, cancel.isOut), (1, false));
  });

  test('each client\'s retries and errors are unchanged', () async {
    final got = <String, String>{};
    for (final client in calls.keys) {
      for (final c in _cases) {
        got['$client ${c.name}'] = await row(client, c);
      }
    }
    if (_expected.isEmpty) {
      // Regenerate the table: empty [_expected], run, paste the output.
      for (final e in got.entries) {
        final v = e.value.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll(r'$', r'\$');
        // ignore: avoid_print
        print("  '${e.key}': '$v',");
      }
    }
    for (final e in got.entries) {
      expect(e.value, _expected[e.key], reason: e.key);
    }
    expect(got.keys.toSet(), _expected.keys.toSet());
  });
}

const _expected = <String, String>{
  'openai.chat 400': 'attempts=1 delays=[] OpenAIException status=400 retry=false code=S T keyRefused=false msg=E400 | ai=E400',
  'openai.chat 401': 'attempts=1 delays=[] OpenAIException status=401 retry=false code=S T keyRefused=true msg=E401 | ai=Key rejected',
  'openai.chat 408': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=408 retry=true code=S T keyRefused=false msg=E408 | ai=Provider error',
  'openai.chat 409': 'attempts=1 delays=[] OpenAIException status=409 retry=false code=S T keyRefused=false msg=E409 | ai=E409',
  'openai.chat 424': 'attempts=1 delays=[] OpenAIException status=424 retry=false code=S T keyRefused=false msg=E424 | ai=E424',
  'openai.chat 500': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=500 retry=true code=S T keyRefused=false msg=E500 | ai=Provider error',
  'openai.chat 429+RA': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=429 retry=true code=S T keyRefused=false msg=E429 | ai=Rate limited',
  'openai.chat 429': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=429 retry=true code=S T keyRefused=false msg=E429 | ai=Rate limited',
  'openai.chat timeout': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=null retry=true code=null keyRefused=false msg=The request took longer than 0:05:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:05:00.000000 or improve the response time of the server. | ai=Model timed out',
  'openai.chat conn': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=null retry=true code=null keyRefused=false msg=Network error | ai=No connection',
  'openrouter.chat 400': 'attempts=1 delays=[] OpenAIException status=400 retry=false code=S T keyRefused=false msg=E400 | ai=E400',
  'openrouter.chat 401': 'attempts=1 delays=[] OpenAIException status=401 retry=false code=S T keyRefused=true msg=E401 | ai=Key rejected',
  'openrouter.chat 408': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=408 retry=true code=S T keyRefused=false msg=E408 | ai=Provider error',
  'openrouter.chat 409': 'attempts=1 delays=[] OpenAIException status=409 retry=false code=S T keyRefused=false msg=E409 | ai=E409',
  'openrouter.chat 424': 'attempts=1 delays=[] OpenAIException status=424 retry=false code=S T keyRefused=false msg=E424 | ai=E424',
  'openrouter.chat 500': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=500 retry=true code=S T keyRefused=false msg=E500 | ai=Provider error',
  'openrouter.chat 429+RA': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=429 retry=true code=S T keyRefused=false msg=E429 | ai=Rate limited',
  'openrouter.chat 429': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=429 retry=true code=S T keyRefused=false msg=E429 | ai=Rate limited',
  'openrouter.chat timeout': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=null retry=true code=null keyRefused=false msg=The request took longer than 0:05:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:05:00.000000 or improve the response time of the server. | ai=Model timed out',
  'openrouter.chat conn': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=null retry=true code=null keyRefused=false msg=Network error | ai=No connection',
  'compatible.chat 400': 'attempts=1 delays=[] OpenAIException status=400 retry=false code=S T keyRefused=false msg=E400 | ai=E400',
  'compatible.chat 401': 'attempts=1 delays=[] OpenAIException status=401 retry=false code=S T keyRefused=true msg=E401 | ai=Key rejected',
  'compatible.chat 408': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=408 retry=true code=S T keyRefused=false msg=E408 | ai=Provider error',
  'compatible.chat 409': 'attempts=1 delays=[] OpenAIException status=409 retry=false code=S T keyRefused=false msg=E409 | ai=E409',
  'compatible.chat 424': 'attempts=1 delays=[] OpenAIException status=424 retry=false code=S T keyRefused=false msg=E424 | ai=E424',
  'compatible.chat 500': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=500 retry=true code=S T keyRefused=false msg=E500 | ai=Provider error',
  'compatible.chat 429+RA': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=429 retry=true code=S T keyRefused=false msg=E429 | ai=Rate limited',
  'compatible.chat 429': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=429 retry=true code=S T keyRefused=false msg=E429 | ai=Rate limited',
  'compatible.chat timeout': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=null retry=true code=null keyRefused=false msg=The request took longer than 0:05:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:05:00.000000 or improve the response time of the server. | ai=Model timed out',
  'compatible.chat conn': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=null retry=true code=null keyRefused=false msg=Network error | ai=No connection',
  'compatible.test 400': 'attempts=1 delays=[] OpenAIException status=400 retry=false code=S T keyRefused=false msg=E400 | ai=E400',
  'compatible.test 401': 'attempts=1 delays=[] OpenAIException status=401 retry=false code=S T keyRefused=true msg=E401 | ai=Key rejected',
  'compatible.test 408': 'attempts=1 delays=[] OpenAIException status=408 retry=true code=S T keyRefused=false msg=E408 | ai=Provider error',
  'compatible.test 409': 'attempts=1 delays=[] OpenAIException status=409 retry=false code=S T keyRefused=false msg=E409 | ai=E409',
  'compatible.test 424': 'attempts=1 delays=[] OpenAIException status=424 retry=false code=S T keyRefused=false msg=E424 | ai=E424',
  'compatible.test 500': 'attempts=1 delays=[] OpenAIException status=500 retry=true code=S T keyRefused=false msg=E500 | ai=Provider error',
  'compatible.test 429+RA': 'attempts=1 delays=[] OpenAIException status=429 retry=true code=S T keyRefused=false msg=E429 | ai=Rate limited',
  'compatible.test 429': 'attempts=1 delays=[] OpenAIException status=429 retry=true code=S T keyRefused=false msg=E429 | ai=Rate limited',
  'compatible.test timeout': 'attempts=1 delays=[] OpenAIException status=null retry=true code=null keyRefused=false msg=The request took longer than 0:05:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:05:00.000000 or improve the response time of the server. | ai=Model timed out',
  'compatible.test conn': 'attempts=1 delays=[] OpenAIException status=null retry=true code=null keyRefused=false msg=Network error | ai=No connection',
  'anthropic.chat 400': 'attempts=1 delays=[] AnthropicException status=400 retry=false type=T msg=E400 | ai=E400',
  'anthropic.chat 401': 'attempts=1 delays=[] AnthropicException status=401 retry=false type=T msg=E401 | ai=Key rejected',
  'anthropic.chat 408': 'attempts=4 delays=[3.0s,6.0s,12.0s] AnthropicException status=408 retry=true type=T msg=E408 | ai=Provider error',
  'anthropic.chat 409': 'attempts=4 delays=[3.0s,6.0s,12.0s] AnthropicException status=409 retry=true type=T msg=E409 | ai=Provider error',
  'anthropic.chat 424': 'attempts=1 delays=[] AnthropicException status=424 retry=false type=T msg=E424 | ai=E424',
  'anthropic.chat 500': 'attempts=4 delays=[3.0s,6.0s,12.0s] AnthropicException status=500 retry=true type=T msg=E500 | ai=Provider error',
  'anthropic.chat 429+RA': 'attempts=4 delays=[3.0s,6.0s,12.0s] AnthropicException status=429 retry=true type=T msg=E429 | ai=Rate limited',
  'anthropic.chat 429': 'attempts=4 delays=[3.0s,6.0s,12.0s] AnthropicException status=429 retry=true type=T msg=E429 | ai=Rate limited',
  'anthropic.chat timeout': 'attempts=4 delays=[3.0s,6.0s,12.0s] AnthropicException status=null retry=true type=null msg=The request took longer than 0:10:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:10:00.000000 or improve the response time of the server. | ai=Model timed out',
  'anthropic.chat conn': 'attempts=4 delays=[3.0s,6.0s,12.0s] AnthropicException status=null retry=true type=null msg=Network error | ai=No connection',
  'bedrock.chat 400': 'attempts=1 delays=[] BedrockException status=400 retry=false hint=false msg=M400 | ai=M400',
  'bedrock.chat 401': 'attempts=1 delays=[] BedrockException status=401 retry=false hint=true msg=M401 | ai=Key rejected',
  'bedrock.chat 408': 'attempts=4 delays=[3.0s,6.0s,12.0s] BedrockException status=408 retry=true hint=false msg=M408 | ai=Provider error',
  'bedrock.chat 409': 'attempts=1 delays=[] BedrockException status=409 retry=false hint=false msg=M409 | ai=M409',
  'bedrock.chat 424': 'attempts=4 delays=[3.0s,6.0s,12.0s] BedrockException status=424 retry=true hint=false msg=M424 | ai=Provider error',
  'bedrock.chat 500': 'attempts=4 delays=[3.0s,6.0s,12.0s] BedrockException status=500 retry=true hint=false msg=M500 | ai=Provider error',
  'bedrock.chat 429+RA': 'attempts=4 delays=[3.0s,6.0s,12.0s] BedrockException status=429 retry=true hint=false msg=M429 | ai=Rate limited',
  'bedrock.chat 429': 'attempts=4 delays=[3.0s,6.0s,12.0s] BedrockException status=429 retry=true hint=false msg=M429 | ai=Rate limited',
  'bedrock.chat timeout': 'attempts=4 delays=[3.0s,6.0s,12.0s] BedrockException status=null retry=true hint=false msg=The request took longer than 0:05:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:05:00.000000 or improve the response time of the server. | ai=Model timed out',
  'bedrock.chat conn': 'attempts=4 delays=[3.0s,6.0s,12.0s] BedrockException status=null retry=true hint=false msg=Network error | ai=No connection',
  'gemini.chat 400': 'attempts=1 delays=[] GeminiException status=400 retry=false msg=E400 | ai=E400',
  'gemini.chat 401': 'attempts=1 delays=[] GeminiException status=401 retry=false msg=E401 | ai=Key rejected',
  'gemini.chat 408': 'attempts=4 delays=[3.0s,6.0s,12.0s] GeminiException status=408 retry=true msg=E408 | ai=Provider error',
  'gemini.chat 409': 'attempts=1 delays=[] GeminiException status=409 retry=false msg=E409 | ai=E409',
  'gemini.chat 424': 'attempts=1 delays=[] GeminiException status=424 retry=false msg=E424 | ai=E424',
  'gemini.chat 500': 'attempts=4 delays=[3.0s,6.0s,12.0s] GeminiException status=500 retry=true msg=E500 | ai=Provider error',
  'gemini.chat 429+RA': 'attempts=4 delays=[3.0s,6.0s,12.0s] GeminiException status=429 retry=true msg=E429 | ai=Rate limited',
  'gemini.chat 429': 'attempts=4 delays=[3.0s,6.0s,12.0s] GeminiException status=429 retry=true msg=E429 | ai=Rate limited',
  'gemini.chat timeout': 'attempts=4 delays=[3.0s,6.0s,12.0s] GeminiException status=null retry=true msg=The request took longer than 0:05:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:05:00.000000 or improve the response time of the server. | ai=Model timed out',
  'gemini.chat conn': 'attempts=4 delays=[3.0s,6.0s,12.0s] GeminiException status=null retry=true msg=Network error | ai=No connection',
  'openai.stream 400': 'attempts=1 delays=[3.0s] OpenAIException status=400 retry=false code=S T keyRefused=false msg=E400 | ai=E400',
  'openai.stream 401': 'attempts=1 delays=[3.0s] OpenAIException status=401 retry=false code=S T keyRefused=true msg=E401 | ai=Key rejected',
  'openai.stream 408': 'attempts=1 delays=[3.0s] OpenAIException status=408 retry=true code=S T keyRefused=false msg=E408 | ai=Provider error',
  'openai.stream 409': 'attempts=1 delays=[3.0s] OpenAIException status=409 retry=false code=S T keyRefused=false msg=E409 | ai=E409',
  'openai.stream 424': 'attempts=1 delays=[3.0s] OpenAIException status=424 retry=false code=S T keyRefused=false msg=E424 | ai=E424',
  'openai.stream 500': 'attempts=1 delays=[3.0s] OpenAIException status=500 retry=true code=S T keyRefused=false msg=E500 | ai=Provider error',
  'openai.stream 429+RA': 'attempts=1 delays=[3.0s] OpenAIException status=429 retry=true code=S T keyRefused=false msg=E429 | ai=Rate limited',
  'openai.stream 429': 'attempts=1 delays=[3.0s] OpenAIException status=429 retry=true code=S T keyRefused=false msg=E429 | ai=Rate limited',
  'openai.stream timeout': 'attempts=1 delays=[] OpenAIException status=null retry=true code=null keyRefused=false msg=The request took longer than 0:05:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:05:00.000000 or improve the response time of the server. | ai=Model timed out',
  'openai.stream conn': 'attempts=1 delays=[] OpenAIException status=null retry=true code=null keyRefused=false msg=Network error | ai=No connection',
  'compatible.stream 400': 'attempts=3 delays=[3.0s×2] OpenAIException status=400 retry=false code=S T keyRefused=false msg=E400 | ai=E400',
  'compatible.stream 401': 'attempts=1 delays=[] OpenAIException status=401 retry=false code=S T keyRefused=true msg=E401 | ai=Key rejected',
  'compatible.stream 408': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=408 retry=true code=S T keyRefused=false msg=E408 | ai=Provider error',
  'compatible.stream 409': 'attempts=1 delays=[] OpenAIException status=409 retry=false code=S T keyRefused=false msg=E409 | ai=E409',
  'compatible.stream 424': 'attempts=1 delays=[] OpenAIException status=424 retry=false code=S T keyRefused=false msg=E424 | ai=E424',
  'compatible.stream 500': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=500 retry=true code=S T keyRefused=false msg=E500 | ai=Provider error',
  'compatible.stream 429+RA': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=429 retry=true code=S T keyRefused=false msg=E429 | ai=Rate limited',
  'compatible.stream 429': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=429 retry=true code=S T keyRefused=false msg=E429 | ai=Rate limited',
  'compatible.stream timeout': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=null retry=true code=null keyRefused=false msg=The request took longer than 0:05:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:05:00.000000 or improve the response time of the server. | ai=Model timed out',
  'compatible.stream conn': 'attempts=4 delays=[3.0s,6.0s,12.0s] OpenAIException status=null retry=true code=null keyRefused=false msg=Network error | ai=No connection',
  'anthropic.stream 400': 'attempts=1 delays=[3.0s] AnthropicException status=400 retry=false type=T msg=E400 | ai=E400',
  'anthropic.stream 401': 'attempts=1 delays=[3.0s] AnthropicException status=401 retry=false type=T msg=E401 | ai=Key rejected',
  'anthropic.stream 408': 'attempts=1 delays=[3.0s] AnthropicException status=408 retry=true type=T msg=E408 | ai=Provider error',
  'anthropic.stream 409': 'attempts=1 delays=[3.0s] AnthropicException status=409 retry=true type=T msg=E409 | ai=Provider error',
  'anthropic.stream 424': 'attempts=1 delays=[3.0s] AnthropicException status=424 retry=false type=T msg=E424 | ai=E424',
  'anthropic.stream 500': 'attempts=1 delays=[3.0s] AnthropicException status=500 retry=true type=T msg=E500 | ai=Provider error',
  'anthropic.stream 429+RA': 'attempts=1 delays=[3.0s] AnthropicException status=429 retry=true type=T msg=E429 | ai=Rate limited',
  'anthropic.stream 429': 'attempts=1 delays=[3.0s] AnthropicException status=429 retry=true type=T msg=E429 | ai=Rate limited',
  'anthropic.stream timeout': 'attempts=1 delays=[] AnthropicException status=null retry=true type=null msg=The request took longer than 0:10:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:10:00.000000 or improve the response time of the server. | ai=Model timed out',
  'anthropic.stream conn': 'attempts=1 delays=[] AnthropicException status=null retry=true type=null msg=Network error | ai=No connection',
  'bedrock.stream 400': 'attempts=1 delays=[3.0s] BedrockException status=400 retry=false hint=false msg=M400 | ai=M400',
  'bedrock.stream 401': 'attempts=1 delays=[3.0s] BedrockException status=401 retry=false hint=true msg=M401 | ai=Key rejected',
  'bedrock.stream 408': 'attempts=1 delays=[3.0s] BedrockException status=408 retry=true hint=false msg=M408 | ai=Provider error',
  'bedrock.stream 409': 'attempts=1 delays=[3.0s] BedrockException status=409 retry=false hint=false msg=M409 | ai=M409',
  'bedrock.stream 424': 'attempts=1 delays=[3.0s] BedrockException status=424 retry=true hint=false msg=M424 | ai=Provider error',
  'bedrock.stream 500': 'attempts=1 delays=[3.0s] BedrockException status=500 retry=true hint=false msg=M500 | ai=Provider error',
  'bedrock.stream 429+RA': 'attempts=1 delays=[3.0s] BedrockException status=429 retry=true hint=false msg=M429 | ai=Rate limited',
  'bedrock.stream 429': 'attempts=1 delays=[3.0s] BedrockException status=429 retry=true hint=false msg=M429 | ai=Rate limited',
  'bedrock.stream timeout': 'attempts=1 delays=[] BedrockException status=null retry=true hint=false msg=The request took longer than 0:05:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:05:00.000000 or improve the response time of the server. | ai=Model timed out',
  'bedrock.stream conn': 'attempts=1 delays=[] BedrockException status=null retry=true hint=false msg=Network error | ai=No connection',
  'gemini.stream 400': 'attempts=1 delays=[] GeminiException status=400 retry=false msg=This exception was thrown because the response has a status code of 400 and RequestOptions.validateStatus was configured to throw for this status code. / The status code of 400 has the following meaning: "Client error - the request contains bad syntax or cannot be fulfilled" / Read more about status codes at https://developer.mozilla.org/en-US/docs/Web/HTTP/Status / In order to resolve this exception you typically have either to verify and fix your request code or you have to fix the server code. /  | ai=Something went wrong',
  'gemini.stream 401': 'attempts=1 delays=[] GeminiException status=401 retry=false msg=This exception was thrown because the response has a status code of 401 and RequestOptions.validateStatus was configured to throw for this status code. / The status code of 401 has the following meaning: "Client error - the request contains bad syntax or cannot be fulfilled" / Read more about status codes at https://developer.mozilla.org/en-US/docs/Web/HTTP/Status / In order to resolve this exception you typically have either to verify and fix your request code or you have to fix the server code. /  | ai=Key rejected',
  'gemini.stream 408': 'attempts=1 delays=[] GeminiException status=408 retry=true msg=This exception was thrown because the response has a status code of 408 and RequestOptions.validateStatus was configured to throw for this status code. / The status code of 408 has the following meaning: "Client error - the request contains bad syntax or cannot be fulfilled" / Read more about status codes at https://developer.mozilla.org/en-US/docs/Web/HTTP/Status / In order to resolve this exception you typically have either to verify and fix your request code or you have to fix the server code. /  | ai=Provider error',
  'gemini.stream 409': 'attempts=1 delays=[] GeminiException status=409 retry=false msg=This exception was thrown because the response has a status code of 409 and RequestOptions.validateStatus was configured to throw for this status code. / The status code of 409 has the following meaning: "Client error - the request contains bad syntax or cannot be fulfilled" / Read more about status codes at https://developer.mozilla.org/en-US/docs/Web/HTTP/Status / In order to resolve this exception you typically have either to verify and fix your request code or you have to fix the server code. /  | ai=Something went wrong',
  'gemini.stream 424': 'attempts=1 delays=[] GeminiException status=424 retry=false msg=This exception was thrown because the response has a status code of 424 and RequestOptions.validateStatus was configured to throw for this status code. / The status code of 424 has the following meaning: "Client error - the request contains bad syntax or cannot be fulfilled" / Read more about status codes at https://developer.mozilla.org/en-US/docs/Web/HTTP/Status / In order to resolve this exception you typically have either to verify and fix your request code or you have to fix the server code. /  | ai=Something went wrong',
  'gemini.stream 500': 'attempts=1 delays=[] GeminiException status=500 retry=true msg=This exception was thrown because the response has a status code of 500 and RequestOptions.validateStatus was configured to throw for this status code. / The status code of 500 has the following meaning: "Server error - the server failed to fulfil an apparently valid request" / Read more about status codes at https://developer.mozilla.org/en-US/docs/Web/HTTP/Status / In order to resolve this exception you typically have either to verify and fix your request code or you have to fix the server code. /  | ai=Provider error',
  'gemini.stream 429+RA': 'attempts=1 delays=[] GeminiException status=429 retry=true msg=This exception was thrown because the response has a status code of 429 and RequestOptions.validateStatus was configured to throw for this status code. / The status code of 429 has the following meaning: "Client error - the request contains bad syntax or cannot be fulfilled" / Read more about status codes at https://developer.mozilla.org/en-US/docs/Web/HTTP/Status / In order to resolve this exception you typically have either to verify and fix your request code or you have to fix the server code. /  | ai=Rate limited',
  'gemini.stream 429': 'attempts=1 delays=[] GeminiException status=429 retry=true msg=This exception was thrown because the response has a status code of 429 and RequestOptions.validateStatus was configured to throw for this status code. / The status code of 429 has the following meaning: "Client error - the request contains bad syntax or cannot be fulfilled" / Read more about status codes at https://developer.mozilla.org/en-US/docs/Web/HTTP/Status / In order to resolve this exception you typically have either to verify and fix your request code or you have to fix the server code. /  | ai=Rate limited',
  'gemini.stream timeout': 'attempts=1 delays=[] GeminiException status=null retry=true msg=The request took longer than 0:05:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:05:00.000000 or improve the response time of the server. | ai=Model timed out',
  'gemini.stream conn': 'attempts=1 delays=[] GeminiException status=null retry=true msg=Network error | ai=No connection',
  'openai.speech 400': 'attempts=1 delays=[] TranscriptionException status=400 retry=false after=null failure=null msg=E400 | ai=E400',
  'openai.speech 401': 'attempts=1 delays=[] TranscriptionException status=401 retry=false after=null failure=null msg=E401 | ai=E401',
  'openai.speech 408': 'attempts=1 delays=[] TranscriptionException status=408 retry=true after=null failure=null msg=E408 | ai=E408',
  'openai.speech 409': 'attempts=1 delays=[] TranscriptionException status=409 retry=false after=null failure=null msg=E409 | ai=E409',
  'openai.speech 424': 'attempts=1 delays=[] TranscriptionException status=424 retry=false after=null failure=null msg=E424 | ai=E424',
  'openai.speech 500': 'attempts=1 delays=[] TranscriptionException status=500 retry=true after=null failure=null msg=E500 | ai=E500',
  'openai.speech 429+RA': 'attempts=1 delays=[] TranscriptionException status=429 retry=true after=null failure=null msg=E429 | ai=E429',
  'openai.speech 429': 'attempts=1 delays=[] TranscriptionException status=429 retry=true after=null failure=null msg=E429 | ai=E429',
  'openai.speech timeout': 'attempts=1 delays=[] TranscriptionException status=null retry=true after=null failure=null msg=The request took longer than 0:20:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:20:00.000000 or improve the response time of the server. | ai=Model timed out',
  'openai.speech conn': 'attempts=1 delays=[] TranscriptionException status=null retry=true after=null failure=null msg=Network error | ai=No connection',
  'meta.speech 400': 'attempts=1 delays=[] TranscriptionException status=400 retry=false after=null failure=null msg=E400 | ai=E400',
  'meta.speech 401': 'attempts=1 delays=[] TranscriptionException status=401 retry=false after=null failure=null msg=E401 | ai=E401',
  'meta.speech 408': 'attempts=1 delays=[] TranscriptionException status=408 retry=true after=null failure=null msg=E408 | ai=E408',
  'meta.speech 409': 'attempts=1 delays=[] TranscriptionException status=409 retry=false after=null failure=null msg=E409 | ai=E409',
  'meta.speech 424': 'attempts=1 delays=[] TranscriptionException status=424 retry=false after=null failure=null msg=E424 | ai=E424',
  'meta.speech 500': 'attempts=1 delays=[] TranscriptionException status=500 retry=true after=null failure=null msg=E500 | ai=E500',
  'meta.speech 429+RA': 'attempts=1 delays=[] TranscriptionException status=429 retry=true after=7.0s failure=null msg=E429 | ai=E429',
  'meta.speech 429': 'attempts=1 delays=[] TranscriptionException status=429 retry=true after=null failure=null msg=E429 | ai=E429',
  'meta.speech timeout': 'attempts=1 delays=[] TranscriptionException status=null retry=true after=null failure=null msg=The request took longer than 0:20:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:20:00.000000 or improve the response time of the server. | ai=Model timed out',
  'meta.speech conn': 'attempts=1 delays=[] TranscriptionException status=null retry=true after=null failure=null msg=Network error | ai=No connection',
  'deepgram.speech 400': 'attempts=1 delays=[] TranscriptionException status=400 retry=false after=null failure=null msg=D400 | ai=D400',
  'deepgram.speech 401': 'attempts=1 delays=[] TranscriptionException status=401 retry=false after=null failure=null msg=D401 | ai=D401',
  'deepgram.speech 408': 'attempts=1 delays=[] TranscriptionException status=408 retry=true after=null failure=null msg=D408 | ai=D408',
  'deepgram.speech 409': 'attempts=1 delays=[] TranscriptionException status=409 retry=false after=null failure=null msg=D409 | ai=D409',
  'deepgram.speech 424': 'attempts=1 delays=[] TranscriptionException status=424 retry=false after=null failure=null msg=D424 | ai=D424',
  'deepgram.speech 500': 'attempts=1 delays=[] TranscriptionException status=500 retry=true after=null failure=null msg=D500 | ai=D500',
  'deepgram.speech 429+RA': 'attempts=1 delays=[] TranscriptionException status=429 retry=true after=7.0s failure=null msg=D429 | ai=D429',
  'deepgram.speech 429': 'attempts=1 delays=[] TranscriptionException status=429 retry=true after=null failure=null msg=D429 | ai=D429',
  'deepgram.speech timeout': 'attempts=1 delays=[] TranscriptionException status=null retry=true after=null failure=null msg=The request took longer than 0:12:00.000000 to receive data. It was aborted. To get rid of this exception, try raising the RequestOptions.receiveTimeout above the duration of 0:12:00.000000 or improve the response time of the server. | ai=Model timed out',
  'deepgram.speech conn': 'attempts=1 delays=[] TranscriptionException status=null retry=true after=null failure=null msg=Network error | ai=No connection',
  'gemini.speech 400': 'attempts=1 delays=[] TranscriptionException status=400 retry=false after=null failure=null msg=E400 | ai=E400',
  'gemini.speech 401': 'attempts=1 delays=[] TranscriptionException status=401 retry=false after=null failure=null msg=E401 | ai=E401',
  'gemini.speech 408': 'attempts=1 delays=[] TranscriptionException status=408 retry=true after=null failure=null msg=E408 | ai=E408',
  'gemini.speech 409': 'attempts=1 delays=[] TranscriptionException status=409 retry=false after=null failure=null msg=E409 | ai=E409',
  'gemini.speech 424': 'attempts=1 delays=[] TranscriptionException status=424 retry=false after=null failure=null msg=E424 | ai=E424',
  'gemini.speech 500': 'attempts=1 delays=[] TranscriptionException status=500 retry=true after=null failure=null msg=E500 | ai=E500',
  'gemini.speech 429+RA': 'attempts=129 delays=[7.0s×128] TranscriptionException status=429 retry=false after=null failure=rateLimitPersisted msg=E429 | ai=E429',
  'gemini.speech 429': 'attempts=31 delays=[] TranscriptionException status=429 retry=false after=null failure=rateLimitPersisted msg=E429 | ai=E429',
  'gemini.speech timeout': 'attempts=0 delays=[] TranscriptionException status=null retry=true after=null failure=null msg=The request took longer than 0:20:00.000000 to send data. It was aborted. To get rid of this exception, try raising the RequestOptions.sendTimeout above the duration of 0:20:00.000000 or improve the response time of the server. | ai=Model timed out',
  'gemini.speech conn': 'attempts=1 delays=[] TranscriptionException status=null retry=true after=null failure=null msg=Network error | ai=No connection',
};
