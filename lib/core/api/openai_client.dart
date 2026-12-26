import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show protected, visibleForTesting;

import 'package:holo/core/api/ai_http.dart';
import 'package:holo/core/api/openai_responses.dart';
import 'package:holo/core/api/speech_traits.dart';
import 'package:holo/core/api/thinking_relay.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/provider_facts.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';

class OpenAIException extends AiProviderException {
  /// The address answered, but not in the chat-completions JSON shape (an
  /// HTML page, a different API): see [notCompatibleMessage].
  final bool notCompatible;

  /// The TLS handshake failed (an invalid or self-signed certificate):
  /// nothing, the key included, was sent.
  final bool tlsFailure;

  /// The error body's own code words, if any (`status`, `code` and `type`
  /// joined: "INVALID_ARGUMENT", "invalid_api_key").
  final String? errorCode;

  /// [isRetryable]: timeouts, dropped connections, rate limits (429) and
  /// server errors (5xx). [provider]: OpenAI, OpenRouter or an
  /// OpenAI-compatible address (the client that threw it).
  OpenAIException(
    super.message, {
    super.statusCode,
    super.isRetryable,
    super.isRefusal,
    this.notCompatible = false,
    this.tlsFailure = false,
    this.errorCode,
    super.provider = ApiProvider.openai,
  });

  static const notCompatibleMessage = 'That address didn’t answer like an OpenAI-compatible API.';

  static final _keyWords = RegExp(
    r'api[ _-]?key|authenticat|unauthori[sz]ed|permission_denied',
    caseSensitive: false,
  );

  /// The service refused the key: a 401, or a 400/403 (or a stream error
  /// without a status) whose message or code is about the key. Gemini's
  /// OpenAI-compatible endpoint answers a bad key with 400 "API key not
  /// valid" (status INVALID_ARGUMENT).
  bool get keyRefused {
    final s = statusCode;
    if (s == 401) return true;
    if (s != null && s != 400 && s != 403) return false;
    return _keyWords.hasMatch(message) || (errorCode != null && _keyWords.hasMatch(errorCode!));
  }

  @override
  String toString() => 'OpenAIException($statusCode): $message';
}

/// OpenAI, and any OpenAI-compatible chat endpoint (OpenRouter, see
/// `OpenRouterClient`; Meta, see `MetaText`): [baseUrl], [chatPath], the
/// extra [headers], the timeouts and the [provider] reported to `KeyHealth`
/// are the only differences.
class OpenAIClient implements SpeakerReferenceTranscriptionClient {
  final Dio _dio;
  final String _apiKey;

  /// The key it signs with.
  String get apiKey => _apiKey;

  /// Who a 401/403 is reported against in `KeyHealth`.
  final ApiProvider provider;

  /// Path of the chat-completions endpoint under the base URL.
  final String chatPath;

  /// Call sites construct a fresh client per request, so the Dio (and its
  /// HttpClient with keep-alive connections) is shared per base URL + API key
  /// ([AiHttp]) rather than paying a new TLS handshake every call.
  OpenAIClient({
    required String apiKey,
    String? baseUrl,
    this.provider = ApiProvider.openai,
    Map<String, String> headers = const {},
    String? chatPath,
    Duration? connectTimeout,
    Duration? receiveTimeout,
  })  : chatPath = chatPath ?? ApiConfig.openAiChatPath,
        _dio = AiHttp.dio(
          baseUrl: baseUrl ?? ApiConfig.openAiBaseUrl,
          apiKey: apiKey,
          headers: {
            // No key = a public endpoint only (OpenRouter's model list).
            if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
            ...headers,
          },
          connectTimeout: connectTimeout ?? ApiConfig.openAiConnectTimeout,
          receiveTimeout: receiveTimeout ?? ApiConfig.openAiReceiveTimeout,
        ),
        _apiKey = apiKey;

  /// The Dio this client sends with (subclasses add endpoints; tests swap
  /// its adapter).
  @protected
  @visibleForTesting
  Dio get dio => _dio;

  /// The `messages` array for a chat request: the system prompt first, then
  /// [messages] (`{'role', 'content'}`).
  static List<Map<String, String>> buildMessages(
    List<Map<String, String>> messages, {
    String? systemPrompt,
  }) =>
      [
        if (systemPrompt != null) {'role': 'system', 'content': systemPrompt},
        ...messages,
      ];

  @override
  Future<TranscriptionResult> transcribe(
    String filePath, {
    bool withDiarization = true,
    void Function(double progress)? onUploadProgress,
    List<SpeakerReference>? knownSpeakers,
  }) async {
    try {
      final formData = FormData.fromMap({
        'file': await MultipartFile.fromFile(filePath),
        'model': withDiarization ? AppConstants.transcriptionModelDiarize : AppConstants.transcriptionModel,
        'response_format': withDiarization ? 'diarized_json' : 'verbose_json',
        if (withDiarization) 'chunking_strategy': 'auto',
      });
      // Known speakers come back labelled with their names. Each reference
      // is a full data URL in a plain form field (repeated `[]` keys).
      if (withDiarization && knownSpeakers != null && knownSpeakers.isNotEmpty) {
        for (final ref in knownSpeakers.take(maxSpeakerReferences)) {
          formData.fields
            ..add(MapEntry('known_speaker_names[]', ref.name))
            ..add(MapEntry('known_speaker_references[]', await speakerReferenceDataUrl(ref.filePath)));
        }
      }

      // onSendProgress fires on every network write and each call rebuilds UI
      // through Riverpod, so only report whole-percent changes (100 lands on
      // the final write, so 1.0 always gets through).
      var lastPercent = -1;
      final response = await _dio.post(
        ApiConfig.openAiTranscribePath,
        data: formData,
        options: Options(
          contentType: 'multipart/form-data',
          receiveTimeout: ApiConfig.openAiTranscribeReceiveTimeout,
        ),
        onSendProgress: onUploadProgress != null
            ? (sent, total) {
                if (total <= 0) return;
                final percent = (sent * 100) ~/ total;
                if (percent == lastPercent) return;
                lastPercent = percent;
                onUploadProgress(sent / total);
              }
            : null,
      );

      final data = response.data as Map<String, dynamic>;
      final fullText = data['text'] as String? ?? '';
      final segments = <TranscriptionSegment>[];

      if (data['segments'] != null) {
        for (final seg in data['segments'] as List) {
          segments.add(TranscriptionSegment(
            speaker: seg['speaker'] as String? ?? 'Unknown',
            start: (seg['start'] as num).toDouble(),
            end: (seg['end'] as num).toDouble(),
            text: seg['text'] as String? ?? '',
          ));
        }
      }

      unawaited(KeyHealth.reportSuccess(provider));
      return TranscriptionResult(fullText: fullText, segments: segments);
    } on DioException catch (e) {
      final error = _handleDioError(e);
      throw TranscriptionException(
        error.message,
        statusCode: error.statusCode,
        isRetryable: error.isRetryable,
      );
    }
  }

  /// OpenAI accepts the recorded m4a chunks directly, so nothing to convert.
  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async =>
      PreparedAudio(sourcePath);

  /// The same limit as the people a transcription can be told about.
  @override
  int get maxSpeakerReferences => kOpenAiMaxVoicePeople;

  /// `data:audio/mp4;base64,…` (or wav / mpeg) for a reference clip.
  static Future<String> speakerReferenceDataUrl(String path) async {
    final lower = path.toLowerCase();
    final mime = lower.endsWith('.wav')
        ? 'audio/wav'
        : lower.endsWith('.mp3')
            ? 'audio/mpeg'
            : 'audio/mp4';
    final bytes = await File(path).readAsBytes();
    return 'data:$mime;base64,${base64Encode(bytes)}';
  }

  @override
  int get maxChunkSeconds => _speech.maxChunkSeconds;

  @override
  int get maxConcurrentRequests => _speech.maxConcurrentRequests;

  // OpenAI rejects uploads over 25 MB with a non-retryable 413.
  @override
  int get maxUploadBytes => _speech.maxUploadBytes;

  static SpeechTraits get _speech => speechFactsOf(ApiProvider.openai);

  /// One whole answer. Its `inputTokens` leave out the prompt-cache tokens,
  /// which come apart as `cacheWriteTokens` and `cacheReadTokens`
  /// ([promptUsage]). [extraFields] go into the body as they are (a one-off
  /// request's cache opt-out, `OpenAiText`). [cancel] aborts the request, here
  /// and in the streams below.
  Future<({String text, int inputTokens, int outputTokens, int cacheWriteTokens, int cacheReadTokens})> chatCompletion(
    List<Map<String, String>> messages, {
    required String model,
    String? systemPrompt,
    int? maxTokens,
    int? maxAttempts,
    Map<String, Object?> extraFields = const {},
    CancelToken? cancel,
  }) async {
    final body = <String, dynamic>{
      'model': model,
      'messages': buildMessages(messages, systemPrompt: systemPrompt),
      'max_tokens': ?maxTokens,
      ...extraFields,
    };

    // Retries transient failures (timeouts, dropped connections, 408/429/5xx)
    // with exponential backoff. Anything else rethrows immediately.
    return withRetry(() async {
      final response = await _dio.post(
        chatPath,
        data: body,
        cancelToken: cancel,
        options: Options(headers: {'Content-Type': 'application/json'}),
      );

      final data = _jsonObject(response.data);
      if (data == null) throw _notCompatible();
      // OpenRouter can answer 200 with an error object instead of choices.
      final bodyError = _errorIn(data);
      if (bodyError != null) throw bodyError;
      final choices = data['choices'];
      if (choices is! List || choices.isEmpty) {
        // A user-entered address with no choices at all isn't the
        // OpenAI shape.
        if (choices is! List && (choices != null || provider == ApiProvider.openaiCompatible)) {
          throw _notCompatible();
        }
        throw OpenAIException('No choices returned in response', provider: provider);
      }
      final first = choices[0];
      final message = first is Map ? first['message'] : null;
      if (message is! Map) throw _notCompatible();
      if (_isRefusal(message)) throw _refused();
      final usage = data['usage'];
      unawaited(KeyHealth.reportSuccess(provider));
      final prompt = promptUsage(usage);
      return (
        text: message['content'] is String ? message['content'] as String : '',
        inputTokens: prompt.input,
        outputTokens: usage is Map ? (usage['completion_tokens'] as num?)?.toInt() ?? 0 : 0,
        cacheWriteTokens: prompt.written,
        cacheReadTokens: prompt.read,
      );
    }, onError: _handleDioError, policy: RetryPolicy(maxAttempts: maxAttempts), cancel: cancel);
  }

  /// A `usage` object's prompt tokens, split by how they bill: [input] at
  /// the input rate, [written] to the prompt cache and [read] from it.
  /// OpenAI caches prompts of 1,024 tokens or more on its own (GPT-5.6 and
  /// later) and reports both in `prompt_tokens_details` (`cache_write_tokens`,
  /// `cached_tokens`), counted inside `prompt_tokens`. A server that sends
  /// neither (most OpenAI-compatible ones) gives all of them as [input].
  /// The Responses API names the same counts `input_tokens` and
  /// `input_tokens_details`.
  static ({int input, int written, int read}) promptUsage(Object? usage) {
    if (usage is! Map) return (input: 0, written: 0, read: 0);
    final prompt = ((usage['prompt_tokens'] ?? usage['input_tokens']) as num?)?.toInt() ?? 0;
    final details = usage['prompt_tokens_details'] ?? usage['input_tokens_details'];
    final written = details is Map ? (details['cache_write_tokens'] as num?)?.toInt() ?? 0 : 0;
    final read = details is Map ? (details['cached_tokens'] as num?)?.toInt() ?? 0 : 0;
    final uncached = prompt - written - read;
    return (input: uncached < 0 ? 0 : uncached, written: written, read: read);
  }

  OpenAIException _notCompatible() =>
      OpenAIException(OpenAIException.notCompatibleMessage, notCompatible: true, provider: provider);

  /// A JSON object body: Dio's decoded map, or a JSON string a server sent
  /// with another content type. Null for anything else (an HTML page).
  static Map<String, dynamic>? _jsonObject(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is String) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map<String, dynamic>) return decoded;
      } on FormatException {
        // Not JSON (an HTML page): null, as documented above.
      }
    }
    return null;
  }

  /// [streamUsage] asks for the token counts in the last chunk
  /// (`stream_options.include_usage`); some OpenAI-compatible servers refuse
  /// the field, so `OpenAICompatibleClient` can leave it out. [onUsage]'s
  /// input tokens leave out the prompt-cache ones, which go to
  /// [onCacheTokens] (written, read) just before ([promptUsage]).
  /// [extraFields] as in [chatCompletion]. [onThinking] gets the thinking a
  /// server sends along ([thinkingIn]); nothing extra is asked for.
  Stream<String> chatCompletionStream(
    List<Map<String, String>> messages, {
    required String model,
    String? systemPrompt,
    void Function(int inputTokens, int outputTokens)? onUsage,
    void Function(int written, int read)? onCacheTokens,
    bool streamUsage = true,
    Map<String, Object?> extraFields = const {},
    void Function(String delta)? onThinking,
    CancelToken? cancel,
  }) async* {
    final body = <String, dynamic>{
      'model': model,
      'stream': true,
      if (streamUsage) 'stream_options': {'include_usage': true},
      'messages': buildMessages(messages, systemPrompt: systemPrompt),
      ...extraFields,
    };

    Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        chatPath,
        data: body,
        cancelToken: cancel,
        options: Options(
          headers: {'Content-Type': 'application/json'},
          responseType: ResponseType.stream,
        ),
      );
    } on DioException catch (e) {
      throw await _handleDioErrorAsync(e);
    }
    unawaited(KeyHealth.reportSuccess(provider));

    // A streaming decoder: a multi-byte character can be split across
    // network chunks, which per-chunk decoding would garble.
    final stream = response.data!.stream.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true));
    String buffer = '';
    var refused = false;
    final thinking = ThinkingRelay(onThinking);

    await for (final chunk in stream) {
      buffer += chunk;
      final lines = buffer.split('\n');
      buffer = lines.removeLast();

      for (final line in lines) {
        final trimmed = line.trim();
        // ": OPENROUTER PROCESSING" keep-alive comments start with a colon.
        if (trimmed.isEmpty || !trimmed.startsWith('data:')) continue;
        final payload = trimmed.substring(5).trim();
        if (payload == '[DONE]') {
          // After the last chunk, so the token counts were reported.
          if (refused) throw _refused();
          return;
        }

        final Map<String, dynamic> json;
        try {
          json = jsonDecode(payload) as Map<String, dynamic>;
        } catch (_) {
          continue; // skip malformed SSE chunk rather than aborting the stream
        }

        // OpenRouter reports a mid-stream failure as an error event in the
        // 200 stream.
        final streamError = _errorIn(json);
        if (streamError != null) throw streamError;

        final usage = json['usage'] as Map<String, dynamic>?;
        if (usage != null) {
          final prompt = promptUsage(usage);
          onCacheTokens?.call(prompt.written, prompt.read);
          onUsage?.call(prompt.input, (usage['completion_tokens'] as num?)?.toInt() ?? 0);
        }

        final choices = json['choices'] as List?;
        if (choices == null || choices.isEmpty) continue;

        final delta = choices[0]['delta'] as Map<String, dynamic>?;
        refused = refused || _isRefusal(delta);
        thinking.add(thinkingIn(delta));
        final content = delta?['content'] as String?;
        if (content != null) {
          // Servers send an empty `content` next to their thinking.
          if (content.isNotEmpty) thinking.answered();
          yield content;
        }
      }
    }
    if (refused) throw _refused();
  }

  /// The thinking text in a chat-completions [delta], under whichever name
  /// the server uses: `reasoning_content` (DeepSeek, vLLM), `reasoning`
  /// (OpenRouter, Groq), or OpenRouter's `reasoning_details` (`text` or
  /// `summary`; encrypted ones have neither). Null when there is none.
  static String? thinkingIn(Map<String, dynamic>? delta) {
    if (delta == null) return null;
    for (final plain in [delta['reasoning_content'], delta['reasoning']]) {
      if (plain is String && plain.isNotEmpty) return plain;
    }
    final details = delta['reasoning_details'];
    if (details is! List) return null;
    return [
      for (final d in details)
        if (d is Map && (d['text'] ?? d['summary']) is String) (d['text'] ?? d['summary']) as String,
    ].join();
  }

  /// A streamed answer from the Responses API at [path], with the summary of
  /// its thinking going to [onThinking] ([ThinkingRelay]); [extraFields]
  /// must ask for it. The usage callbacks are [chatCompletionStream]'s.
  ///
  /// The future ends once the server accepted the request. It throws when
  /// the server refused it: nothing was generated or billed then, and a
  /// refused key isn't reported to [KeyHealth], since it may only lack the
  /// right to this endpoint. Never retried.
  Future<Stream<String>> openResponses(
    List<Map<String, String>> messages, {
    required String path,
    required String model,
    String? systemPrompt,
    Map<String, Object?> extraFields = const {},
    required void Function(String delta) onThinking,
    void Function(int inputTokens, int outputTokens)? onUsage,
    void Function(int written, int read)? onCacheTokens,
    CancelToken? cancel,
  }) async {
    final Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        path,
        data: responsesBody(messages, model: model, systemPrompt: systemPrompt, extraFields: extraFields),
        cancelToken: cancel,
        options: Options(
          headers: {'Content-Type': 'application/json'},
          responseType: ResponseType.stream,
        ),
      );
    } on DioException catch (e) {
      throw await _handleDioErrorAsync(e, reportKey: false);
    }
    unawaited(KeyHealth.reportSuccess(provider));
    return _readResponses(response.data!, ThinkingRelay(onThinking),
        onUsage: onUsage, onCacheTokens: onCacheTokens, cancel: cancel);
  }

  Stream<String> _readResponses(
    ResponseBody body,
    ThinkingRelay thinking, {
    void Function(int inputTokens, int outputTokens)? onUsage,
    void Function(int written, int read)? onCacheTokens,
    CancelToken? cancel,
  }) async* {
    final reader = ResponsesEventReader(thinking);
    // Both decoders keep what a network chunk cut in half: a character, a line.
    final lines = body.stream
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    void reportUsage() {
      final usage = reader.usage;
      if (usage == null) return;
      final prompt = promptUsage(usage);
      onCacheTokens?.call(prompt.written, prompt.read);
      onUsage?.call(prompt.input, (usage['output_tokens'] as num?)?.toInt() ?? 0);
    }

    await for (final line in lines) {
      final text = reader.read(line);
      if (text != null) yield text;
      final failed = reader.error;
      if (failed != null) {
        reportUsage();
        throw _errorIn(failed)!;
      }
    }
    // Half an answer must not pass for a whole one. A Stop ends it too.
    if (!reader.isOver && !(cancel?.isCancelled ?? false)) {
      throw OpenAIException('Connection closed before the answer ended', isRetryable: true, provider: provider);
    }
    reportUsage();
    if (reader.isRefused && provider == ApiProvider.openai) throw _refused();
  }

  /// OpenAI's own refusal text instead of an answer (`refusal`, next to
  /// `content`). Other services' docs don't promise the field.
  bool _isRefusal(Object? message) {
    if (provider != ApiProvider.openai || message is! Map) return false;
    final refusal = message['refusal'];
    return refusal is String && refusal.isNotEmpty;
  }

  OpenAIException _refused() => OpenAIException('Model declined to answer', isRefusal: true, provider: provider);

  /// The `error` object of an error body: `{"error": {...}}`, or Gemini's
  /// array of them (`[{"error": {...}}]`), decoded from a string if needed.
  /// Its message and code words ([OpenAIException.errorCode]); nulls when
  /// the body has none.
  static ({String? message, String? code}) errorFields(Object? data) {
    var body = data;
    if (body is String) {
      try {
        body = jsonDecode(body);
      } catch (_) {
        return (message: null, code: null);
      }
    }
    if (body is List && body.isNotEmpty) body = body.first;
    final error = body is Map ? body['error'] : null;
    if (error is! Map) return (message: null, code: null);
    final message = error['message'];
    final words = [error['status'], error['code'], error['type']].whereType<String>().where((w) => w.isNotEmpty);
    return (message: message is String ? message : null, code: words.isEmpty ? null : words.join(' '));
  }

  /// An `error` object in a 200 body (OpenRouter), as an exception.
  OpenAIException? _errorIn(Map<String, dynamic> json) {
    final error = json['error'];
    if (error is! Map) return null;
    final fields = errorFields(json);
    final message = fields.message ?? 'Unknown error';
    final rawCode = error['code'];
    final code = rawCode is num ? rawCode.toInt() : null;
    unawaited(KeyHealth.reportRejected(
      provider,
      statusCode: code,
      serverMessage: message,
      apiKey: _apiKey,
    ));
    return OpenAIException(
      message,
      statusCode: code,
      // A body error without a code is never retried.
      isRetryable: code != null && isRetryableStatus(code),
      errorCode: fields.code,
      provider: provider,
    );
  }

  /// [_handleDioError] for the streaming path, where the error body arrives
  /// as an unread [ResponseBody]: drained first, so the service's own text
  /// ("x is not a valid model ID") isn't replaced by Dio's generic sentence
  /// (as `BedrockClient` does). Never throws. [reportKey] as in
  /// [_handleDioError].
  Future<OpenAIException> _handleDioErrorAsync(DioException e, {bool reportKey = true}) async {
    final response = e.response;
    final data = response?.data;
    if (response != null && data is ResponseBody) {
      final text = await readErrorBody(data);
      Object? decoded;
      try {
        if (text != null) decoded = jsonDecode(text);
      } on FormatException {
        // Not JSON: the body is dropped and Dio's own message is used.
      }
      response.data = decoded is Map<String, dynamic> || decoded is List ? decoded : null;
    }
    return _handleDioError(e, reportKey: reportKey);
  }

  /// [reportKey] false: a 401/403 says nothing about the key itself.
  OpenAIException _handleDioError(DioException e, {bool reportKey = true}) {
    final statusCode = e.response?.statusCode;
    final data = e.response?.data;
    final fields = errorFields(data);
    final message = fields.message ?? e.message ?? (data is Map || data is List ? 'Unknown error' : 'Network error');

    final tls = e.type == DioExceptionType.badCertificate || e.error is TlsException;
    // A failed TLS handshake (no status) won't pass on a second try.
    final retryable = isRetryableStatus(statusCode, e.type) && (statusCode != null || !tls);

    // 401/403 marks the key as rejected (Home banner, Settings "Rejected").
    if (reportKey) {
      unawaited(KeyHealth.reportRejected(
        provider,
        statusCode: statusCode,
        serverMessage: message,
        apiKey: _apiKey,
      ));
    }

    return OpenAIException(
      message,
      statusCode: statusCode,
      isRetryable: retryable,
      tlsFailure: tls,
      errorCode: fields.code,
      provider: provider,
    );
  }
}
