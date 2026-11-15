import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show protected, visibleForTesting;

import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';

class OpenAIException implements Exception {
  final int? statusCode;
  final String message;

  /// True for transient failures worth retrying: timeouts, dropped
  /// connections, rate limits (429) and server errors (5xx).
  final bool isRetryable;

  /// The address answered, but not in the chat-completions JSON shape (an
  /// HTML page, a different API): see [notCompatibleMessage].
  final bool notCompatible;

  /// The TLS handshake failed (an invalid or self-signed certificate):
  /// nothing, the key included, was sent.
  final bool tlsFailure;

  /// The error body's own code words, if any (`status`, `code` and `type`
  /// joined: "INVALID_ARGUMENT", "invalid_api_key").
  final String? errorCode;

  OpenAIException(
    this.message, {
    this.statusCode,
    this.isRetryable = false,
    this.notCompatible = false,
    this.tlsFailure = false,
    this.errorCode,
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
/// `OpenRouterClient`): [baseUrl], [chatPath], the extra [headers] and the
/// [provider] reported to `KeyHealth` are the only differences.
class OpenAIClient implements SpeakerReferenceTranscriptionClient {
  final Dio _dio;
  final String _apiKey;

  /// Who a 401/403 is reported against in `KeyHealth`.
  final ApiProvider provider;

  /// Path of the chat-completions endpoint under the base URL.
  final String chatPath;

  /// Call sites construct a fresh client per request, so the Dio (and its
  /// HttpClient with keep-alive connections) is shared per base URL + API key
  /// rather than paying a new TLS handshake every call.
  static final _dioByKey = <String, Dio>{};

  OpenAIClient({
    required String apiKey,
    String baseUrl = ApiConfig.openAiBaseUrl,
    this.provider = ApiProvider.openai,
    Map<String, String> headers = const {},
    this.chatPath = '/v1/chat/completions',
  })  : _dio = _dioFor(apiKey, baseUrl, headers),
        _apiKey = apiKey;

  /// The Dio this client sends with (subclasses add endpoints; tests swap
  /// its adapter).
  @protected
  @visibleForTesting
  Dio get dio => _dio;

  static Dio _dioFor(String apiKey, String baseUrl, Map<String, String> headers) =>
      _dioByKey.putIfAbsent(
        '$baseUrl $apiKey',
        () => Dio(BaseOptions(
          baseUrl: baseUrl,
          headers: {
            // No key = a public endpoint only (OpenRouter's model list).
            if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
            ...headers,
          },
          connectTimeout: ApiConfig.openAiConnectTimeout,
          receiveTimeout: ApiConfig.openAiReceiveTimeout,
        )),
      );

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
        '/v1/audio/transcriptions',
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

  @override
  int get maxSpeakerReferences => 4;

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
  int get maxChunkSeconds => 300;

  @override
  int get maxConcurrentRequests => 15;

  // OpenAI rejects uploads over 25 MB with a non-retryable 413.
  @override
  int get maxUploadBytes => 24 * 1024 * 1024;

  Future<({String text, int inputTokens, int outputTokens})> chatCompletion(
    List<Map<String, String>> messages, {
    required String model,
    String? systemPrompt,
    int? maxTokens,
    int maxAttempts = ApiConfig.chatMaxAttempts,
  }) async {
    final body = <String, dynamic>{
      'model': model,
      'messages': buildMessages(messages, systemPrompt: systemPrompt),
      'max_tokens': ?maxTokens,
    };

    // Retries transient failures (timeouts, dropped connections, 408/429/5xx)
    // with exponential backoff. Anything else rethrows immediately.
    var attempt = 0;
    while (true) {
      attempt++;
      try {
        final response = await _dio.post(
          chatPath,
          data: body,
          options: Options(headers: {'Content-Type': 'application/json'}),
        );

        final data = _jsonObject(response.data);
        if (data == null) throw OpenAIException(OpenAIException.notCompatibleMessage, notCompatible: true);
        // OpenRouter can answer 200 with an error object instead of choices.
        final bodyError = _errorIn(data);
        if (bodyError != null) throw bodyError;
        final choices = data['choices'];
        if (choices is! List || choices.isEmpty) {
          // A user-entered address with no choices at all isn't the
          // OpenAI shape.
          if (choices is! List && (choices != null || provider == ApiProvider.openaiCompatible)) {
            throw OpenAIException(OpenAIException.notCompatibleMessage, notCompatible: true);
          }
          throw OpenAIException('No choices returned in response');
        }
        final first = choices[0];
        final message = first is Map ? first['message'] : null;
        if (message is! Map) throw OpenAIException(OpenAIException.notCompatibleMessage, notCompatible: true);
        final usage = data['usage'];
        unawaited(KeyHealth.reportSuccess(provider));
        return (
          text: message['content'] is String ? message['content'] as String : '',
          inputTokens: usage is Map ? (usage['prompt_tokens'] as num?)?.toInt() ?? 0 : 0,
          outputTokens: usage is Map ? (usage['completion_tokens'] as num?)?.toInt() ?? 0 : 0,
        );
      } on DioException catch (e) {
        final error = _handleDioError(e);
        if (!error.isRetryable || attempt >= maxAttempts) throw error;
        await Future.delayed(ApiConfig.chatRetryDelay(attempt));
      }
    }
  }

  /// A JSON object body: Dio's decoded map, or a JSON string a server sent
  /// with another content type. Null for anything else (an HTML page).
  static Map<String, dynamic>? _jsonObject(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is String) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {}
    }
    return null;
  }

  /// [streamUsage] asks for the token counts in the last chunk
  /// (`stream_options.include_usage`); some OpenAI-compatible servers refuse
  /// the field, so `OpenAICompatibleClient` can leave it out.
  Stream<String> chatCompletionStream(
    List<Map<String, String>> messages, {
    required String model,
    String? systemPrompt,
    void Function(int inputTokens, int outputTokens)? onUsage,
    bool streamUsage = true,
  }) async* {
    final body = <String, dynamic>{
      'model': model,
      'stream': true,
      if (streamUsage) 'stream_options': {'include_usage': true},
      'messages': buildMessages(messages, systemPrompt: systemPrompt),
    };

    Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        chatPath,
        data: body,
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

    await for (final chunk in stream) {
      buffer += chunk;
      final lines = buffer.split('\n');
      buffer = lines.removeLast();

      for (final line in lines) {
        final trimmed = line.trim();
        // ": OPENROUTER PROCESSING" keep-alive comments start with a colon.
        if (trimmed.isEmpty || !trimmed.startsWith('data:')) continue;
        final payload = trimmed.substring(5).trim();
        if (payload == '[DONE]') return;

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
        if (usage != null && onUsage != null) {
          onUsage(
            (usage['prompt_tokens'] as num?)?.toInt() ?? 0,
            (usage['completion_tokens'] as num?)?.toInt() ?? 0,
          );
        }

        final choices = json['choices'] as List?;
        if (choices == null || choices.isEmpty) continue;

        final delta = choices[0]['delta'] as Map<String, dynamic>?;
        final content = delta?['content'] as String?;
        if (content != null) yield content;
      }
    }
  }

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
      isRetryable: code == 408 || code == 429 || (code != null && code >= 500),
      errorCode: fields.code,
    );
  }

  /// [_handleDioError] for the streaming path, where the error body arrives
  /// as an unread [ResponseBody]: drained first, so the service's own text
  /// ("x is not a valid model ID") isn't replaced by Dio's generic sentence
  /// (as `BedrockClient` does). Never throws.
  Future<OpenAIException> _handleDioErrorAsync(DioException e) async {
    final response = e.response;
    final data = response?.data;
    if (response != null && data is ResponseBody) {
      Object? decoded;
      try {
        final bytes = await data.stream
            .fold<BytesBuilder>(BytesBuilder(copy: false), (b, chunk) => b..add(chunk))
            .timeout(const Duration(seconds: 3));
        decoded = jsonDecode(utf8.decode(bytes.takeBytes(), allowMalformed: true));
      } catch (_) {}
      response.data = decoded is Map<String, dynamic> || decoded is List ? decoded : null;
    }
    return _handleDioError(e);
  }

  OpenAIException _handleDioError(DioException e) {
    final statusCode = e.response?.statusCode;
    final data = e.response?.data;
    final fields = errorFields(data);
    final message = fields.message ?? e.message ?? (data is Map || data is List ? 'Unknown error' : 'Network error');

    final tls = e.type == DioExceptionType.badCertificate || e.error is TlsException;
    final retryable = statusCode == null
        ? e.type != DioExceptionType.cancel && !tls
        : statusCode == 408 || statusCode == 429 || statusCode >= 500;

    // 401/403 marks the key as rejected (Home banner, Settings "Rejected").
    unawaited(KeyHealth.reportRejected(
      provider,
      statusCode: statusCode,
      serverMessage: message,
      apiKey: _apiKey,
    ));

    return OpenAIException(
      message,
      statusCode: statusCode,
      isRetryable: retryable,
      tlsFailure: tls,
      errorCode: fields.code,
    );
  }
}
