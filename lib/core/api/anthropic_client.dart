import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:holo/core/api/ai_http.dart';
import 'package:holo/core/api/ai_http.dart' as ai_http show isRetryableStatus;
import 'package:holo/core/api/thinking_relay.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/pricing.dart';

class AnthropicException extends AiProviderException {
  /// The API's `error.type` (`rate_limit_error`, `overloaded_error`, …), or
  /// `refusal` for a declined request.
  final String? type;

  /// [isRetryable]: timeouts, dropped connections, 408/409, rate limits
  /// (429), server errors and 529 "overloaded".
  AnthropicException(super.message, {super.statusCode, this.type, super.isRetryable, super.isRefusal})
      : super(provider: ApiProvider.anthropic);

  @override
  String toString() => 'AnthropicException($statusCode): $message';
}

/// Claude through Anthropic's own API (`POST /v1/messages`, `x-api-key`).
/// Text only: summaries, chat and tags. Raw HTTP, because there is no
/// official Anthropic SDK for Dart.
///
/// No `thinking` field is sent by default: every built-in Claude model then
/// runs adaptive thinking (always on for Opus 5.5 and Fable 5.2, which
/// reject a disabled setting), and thinking blocks come back with empty
/// text. A streamed chat answer asks for their summary (`extraFields` of
/// [createMessageStream]), which changes neither the thinking nor its
/// price. No `temperature`: API version 2026-10-21 rejects
/// sampling parameters.
///
/// Refusals arrive as HTTP 200 with `stop_reason: "refusal"`; they surface
/// as [AnthropicException] with [refusalMessage], never as an empty answer.
class AnthropicClient {
  final Dio _dio;
  final String _apiKey;

  static const refusalMessage = 'Claude declined this request';

  /// Models that take server-side refusal fallbacks (`fallbacks: "default"`,
  /// which re-runs a declined request on Anthropic's recommended model for
  /// that refusal category). Claude Haiku 5.5 has no fallback and must not
  /// be sent the field. Retired models (Fable 5.1, Opus 5.5, Sonnet 5.5)
  /// stay for a request still on them.
  static const fallbackModels = {
    'claude-fable-5-2',
    'claude-fable-5-1',
    'claude-opus-5-6',
    'claude-opus-5-5',
    'claude-sonnet-5-6',
    'claude-sonnet-5-5',
  };
  static String get fallbackBeta => ApiConfig.anthropicFallbackBeta;

  /// Output cap per request (assets/config/app.json). Thinking counts toward
  /// it, so it is generous; only the tokens actually produced are billed.
  static int get maxTokens => appTuning.anthropicMaxTokens;
  static int get streamMaxTokens => appTuning.anthropicStreamMaxTokens;

  /// Shared per API key ([AiHttp]) so repeated calls reuse keep-alive
  /// connections.
  AnthropicClient({required String apiKey})
      : _dio = AiHttp.dio(
          baseUrl: ApiConfig.anthropicBaseUrl,
          apiKey: apiKey,
          headers: {
            'x-api-key': apiKey,
            'anthropic-version': ApiConfig.anthropicVersion,
            'Content-Type': 'application/json',
          },
          connectTimeout: ApiConfig.anthropicConnectTimeout,
          receiveTimeout: ApiConfig.anthropicReceiveTimeout,
        ),
        _apiKey = apiKey;

  @visibleForTesting
  Dio get dio => _dio;

  // ---------------------------------------------------------------------------
  // Request building

  /// Messages API body for OpenAI-style [messages]. Empty turns are dropped
  /// (an empty text block is a 400). [cachePrefix] > 0 sends `system` as
  /// text blocks: its first [cachePrefix] characters with
  /// `cache_control: ephemeral` (the 5-minute cache), then the rest; the
  /// blocks join back into [systemPrompt] exactly. [extraFields] go in as
  /// they are.
  static Map<String, dynamic> buildBody(
    List<Map<String, String>> messages, {
    required String model,
    String? systemPrompt,
    int? maxTokens,
    bool stream = false,
    int cachePrefix = 0,
    Map<String, Object?> extraFields = const {},
  }) =>
      {
        'model': model,
        'max_tokens': maxTokens ?? AnthropicClient.maxTokens,
        if (systemPrompt != null && systemPrompt.isNotEmpty)
          'system': cachePrefix > 0 ? systemBlocks(systemPrompt, cachePrefix) : systemPrompt,
        'messages': [
          for (final m in messages)
            if ((m['content'] ?? '').isNotEmpty)
              {
                'role': m['role'] == 'assistant' ? 'assistant' : 'user',
                'content': m['content'],
              },
        ],
        if (fallbackModels.contains(model)) 'fallbacks': 'default',
        if (stream) 'stream': true,
        ...extraFields,
      };

  /// [system] as text blocks, a cache breakpoint after its first [prefix]
  /// characters.
  static List<Map<String, dynamic>> systemBlocks(String system, int prefix) {
    final cut = prefix.clamp(0, system.length);
    return [
      {'type': 'text', 'text': system.substring(0, cut), 'cache_control': const {'type': 'ephemeral'}},
      if (cut < system.length) {'type': 'text', 'text': system.substring(cut)},
    ];
  }

  /// Per-request headers for [model] (the fallback beta where it applies).
  static Map<String, String> headersFor(String model) =>
      fallbackModels.contains(model) ? {'anthropic-beta': fallbackBeta} : const {};

  // ---------------------------------------------------------------------------
  // Response parsing

  /// Concatenated `text` blocks; thinking and fallback marker blocks skipped.
  static String textOf(Map<String, dynamic> json) {
    final content = json['content'];
    if (content is! List) return '';
    return [
      for (final block in content)
        if (block is Map && block['type'] == 'text' && block['text'] is String) block['text'] as String,
    ].join();
  }

  /// (input tokens, output tokens incl. thinking) from `usage`.
  static (int, int) usageOf(Map<String, dynamic>? usage) => (
        (usage?['input_tokens'] as num?)?.toInt() ?? 0,
        (usage?['output_tokens'] as num?)?.toInt() ?? 0,
      );

  /// (tokens written to the cache, tokens read from it) from `usage`. The
  /// API's `input_tokens` counts neither.
  static (int, int) cacheOf(Map<String, dynamic>? usage) => (
        (usage?['cache_creation_input_tokens'] as num?)?.toInt() ?? 0,
        (usage?['cache_read_input_tokens'] as num?)?.toInt() ?? 0,
      );

  /// The error for a declined request, or null. Branches on `stop_reason`
  /// only; `stop_details` is informational and may be null.
  static AnthropicException? refusalOf(String? stopReason, [Object? stopDetails]) {
    if (stopReason != 'refusal') return null;
    final category = stopDetails is Map ? stopDetails['category'] as String? : null;
    return AnthropicException(
      category == null ? refusalMessage : '$refusalMessage ($category)',
      type: 'refusal',
      isRefusal: true,
    );
  }

  // ---------------------------------------------------------------------------
  // Text

  /// One answer. `billedModel` is the model that answered (`response.model`,
  /// a fallback's id when one rescued the request) when it is priced,
  /// otherwise [model]. [cachePrefix]: see [buildBody]; [onCacheTokens]
  /// gets the answer's cache tokens (written, read); [cancel] aborts the
  /// request.
  Future<({String text, int inputTokens, int outputTokens, String billedModel})> createMessage(
    List<Map<String, String>> messages, {
    required String model,
    String? systemPrompt,
    int cachePrefix = 0,
    void Function(int written, int read)? onCacheTokens,
    CancelToken? cancel,
  }) async {
    final body = buildBody(messages, model: model, systemPrompt: systemPrompt, cachePrefix: cachePrefix);
    return withRetry(() async {
      final response = await _dio.post<Map<String, dynamic>>(
        ApiConfig.anthropicMessagesPath,
        data: body,
        cancelToken: cancel,
        options: Options(headers: headersFor(model)),
      );
      unawaited(KeyHealth.reportSuccess(ApiProvider.anthropic));
      final json = response.data ?? const <String, dynamic>{};
      final refusal = refusalOf(json['stop_reason'] as String?, json['stop_details']);
      if (refusal != null) throw refusal;
      final text = textOf(json);
      if (text.trim().isEmpty) throw AnthropicException('Claude returned no answer');
      final usage = json['usage'] as Map<String, dynamic>?;
      final (input, output) = usageOf(usage);
      if (onCacheTokens != null) {
        final (written, read) = cacheOf(usage);
        onCacheTokens(written, read);
      }
      return (
        text: text,
        inputTokens: input,
        outputTokens: output,
        billedModel: ApiPricing.billingModel(model, json['model'] as String?),
      );
    }, onError: _handleDioError, cancel: cancel);
  }

  /// Streams text deltas (SSE). Usage is reported once through [onUsage]
  /// when the stream ends, and the model to bill it under through
  /// [onBilledModel] (as in [createMessage]) just before, and the cache
  /// tokens through [onCacheTokens] just before that. A stream that fails
  /// reports what the API had counted by then, except for a refusal before
  /// any answer text (whether that is billed isn't in the reply).
  /// [extraFields] ask for
  /// the thinking's summary, which goes to [onThinking] as it arrives
  /// ([ThinkingRelay]). Never retried: a retry after partial output would
  /// duplicate text. [cancel] aborts the request.
  Stream<String> createMessageStream(
    List<Map<String, String>> messages, {
    required String model,
    String? systemPrompt,
    void Function(int inputTokens, int outputTokens)? onUsage,
    void Function(String model)? onBilledModel,
    int cachePrefix = 0,
    void Function(int written, int read)? onCacheTokens,
    Map<String, Object?> extraFields = const {},
    void Function(String delta)? onThinking,
    CancelToken? cancel,
  }) async* {
    final body = buildBody(
      messages,
      model: model,
      systemPrompt: systemPrompt,
      maxTokens: streamMaxTokens,
      stream: true,
      cachePrefix: cachePrefix,
      extraFields: extraFields,
    );
    Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        ApiConfig.anthropicMessagesPath,
        data: body,
        cancelToken: cancel,
        options: Options(headers: headersFor(model), responseType: ResponseType.stream),
      );
    } on DioException catch (e) {
      throw await _handleDioError(e);
    }
    unawaited(KeyHealth.reportSuccess(ApiProvider.anthropic));

    final parser = AnthropicSseParser(onThinking: onThinking);
    // A streaming decoder: a multi-byte character can be split across
    // network chunks, which per-chunk decoding would garble.
    final decoded = response.data!.stream.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true));
    void reportUsage(int outputTokens) {
      onCacheTokens?.call(parser.cacheWriteTokens, parser.cacheReadTokens);
      onBilledModel?.call(ApiPricing.billingModel(model, parser.servedModel));
      onUsage?.call(parser.inputTokens, outputTokens);
    }

    var hasText = false;
    try {
      await for (final chunk in decoded) {
        for (final text in parser.feed(chunk)) {
          hasText = true;
          yield text;
        }
      }
      parser.finish();
    } catch (e) {
      final isUnbilledRefusal = e is AnthropicException && e.isRefusal && !hasText;
      if (!isUnbilledRefusal && !(cancel?.isCancelled ?? false)) {
        // Cut off before the final count, `message_start`'s output is only
        // its first tokens: 0 leaves it to the caller's estimate.
        reportUsage(parser.stopReason == null ? 0 : parser.outputTokens);
      }
      rethrow;
    }
    reportUsage(parser.outputTokens);
  }

  // ---------------------------------------------------------------------------
  // Errors

  Future<AnthropicException> _handleDioError(DioException e) async {
    final statusCode = e.response?.statusCode;
    var data = e.response?.data;
    if (data is ResponseBody) data = await readErrorBody(data);
    if (data is String) {
      try {
        data = jsonDecode(data);
      } on FormatException {
        // Not JSON: the raw text becomes the message below.
      }
    }

    String message;
    String? type;
    if (data is Map && data['error'] is Map) {
      final error = data['error'] as Map;
      message = error['message'] as String? ?? e.message ?? 'Unknown error';
      type = error['type'] as String?;
    } else if (data is String && data.trim().isNotEmpty) {
      final t = data.trim();
      message = t.length > 200 ? '${t.substring(0, 200)}...' : t;
    } else {
      message = e.message ?? (statusCode == null ? 'Network error' : 'Unknown error');
    }

    if (statusCode == 401) {
      unawaited(KeyHealth.reportRejected(
        ApiProvider.anthropic,
        statusCode: statusCode,
        serverMessage: message,
        apiKey: _apiKey,
      ));
    }

    return AnthropicException(
      message,
      statusCode: statusCode,
      type: type,
      isRetryable: isRetryableStatus(statusCode, e.type),
    );
  }

  /// 408/409/429/5xx (incl. 529 overloaded) and network failures; never a
  /// cancelled request.
  static bool isRetryableStatus(int? statusCode, [DioExceptionType? type]) =>
      ai_http.isRetryableStatus(statusCode, type, const {409});
}

/// Incremental parser for the Messages API's server-sent events. Feed it
/// decoded chunks in order; it returns the text deltas and keeps the usage
/// and stop reason. Thinking text goes to `onThinking`, never into the
/// returned deltas. Throws [AnthropicException] on an `error` event, and
/// from [finish] when the model declined.
class AnthropicSseParser {
  AnthropicSseParser({void Function(String delta)? onThinking}) : _thinking = ThinkingRelay(onThinking);

  final ThinkingRelay _thinking;
  String _buffer = '';
  int inputTokens = 0;
  int outputTokens = 0;

  /// Prompt-cache tokens (written, read): `message_start`'s, replaced by a
  /// `message_delta`'s cumulative counts when it carries them.
  int cacheWriteTokens = 0;
  int cacheReadTokens = 0;
  String? stopReason;
  Object? stopDetails;

  /// The model producing the message: `message_start`'s model (already the
  /// fallback after a pre-output fallback), replaced by the target of any
  /// mid-stream `fallback` block. Null when the stream named none.
  String? servedModel;

  List<String> feed(String chunk) {
    _buffer += chunk;
    final lines = _buffer.split('\n');
    _buffer = lines.removeLast();
    final out = <String>[];
    for (final line in lines) {
      final text = _line(line);
      if (text != null && text.isNotEmpty) out.add(text);
    }
    return out;
  }

  /// Call after the last chunk.
  void finish() {
    if (_buffer.isNotEmpty) {
      _line(_buffer);
      _buffer = '';
    }
    final refusal = AnthropicClient.refusalOf(stopReason, stopDetails);
    if (refusal != null) throw refusal;
  }

  String? _line(String line) {
    final trimmed = line.trim();
    // `event:` lines repeat the `type` that every data payload carries.
    if (!trimmed.startsWith('data:')) return null;
    final payload = trimmed.substring(5).trim();
    if (payload.isEmpty) return null;
    final Map<String, dynamic> json;
    try {
      json = jsonDecode(payload) as Map<String, dynamic>;
    } catch (_) {
      return null; // skip a malformed event rather than aborting the stream
    }
    switch (json['type']) {
      case 'message_start':
        final message = json['message'] as Map<String, dynamic>?;
        final usage = message?['usage'] as Map<String, dynamic>?;
        final (input, output) = AnthropicClient.usageOf(usage);
        inputTokens = input;
        outputTokens = output;
        final (written, read) = AnthropicClient.cacheOf(usage);
        cacheWriteTokens = written;
        cacheReadTokens = read;
        servedModel = message?['model'] as String? ?? servedModel;
      case 'content_block_start':
        final block = json['content_block'] as Map<String, dynamic>?;
        if (block?['type'] == 'fallback') {
          final to = block?['to'] as Map<String, dynamic>?;
          servedModel = to?['model'] as String? ?? servedModel;
        }
      case 'content_block_delta':
        final delta = json['delta'] as Map<String, dynamic>?;
        if (delta?['type'] == 'thinking_delta') _thinking.add(delta?['thinking'] as String?, part: json['index']);
        if (delta?['type'] == 'text_delta') {
          _thinking.answered();
          return delta?['text'] as String?;
        }
      case 'message_delta':
        final delta = json['delta'] as Map<String, dynamic>?;
        stopReason = delta?['stop_reason'] as String? ?? stopReason;
        stopDetails = delta?['stop_details'] ?? stopDetails;
        // Cumulative counts; input_tokens is present only on some events.
        final usage = json['usage'] as Map<String, dynamic>?;
        final input = (usage?['input_tokens'] as num?)?.toInt();
        final output = (usage?['output_tokens'] as num?)?.toInt();
        if (input != null && input > 0) inputTokens = input;
        if (output != null) outputTokens = output;
        final written = (usage?['cache_creation_input_tokens'] as num?)?.toInt();
        final read = (usage?['cache_read_input_tokens'] as num?)?.toInt();
        if (written != null && written > 0) cacheWriteTokens = written;
        if (read != null && read > 0) cacheReadTokens = read;
      case 'error':
        final error = json['error'] as Map<String, dynamic>?;
        final type = error?['type'] as String?;
        throw AnthropicException(
          error?['message'] as String? ?? 'Stream error',
          type: type,
          statusCode: switch (type) {
            'overloaded_error' => 529,
            'rate_limit_error' => 429,
            'api_error' => 500,
            _ => null,
          },
          isRetryable: type == 'overloaded_error' || type == 'rate_limit_error' || type == 'api_error',
        );
    }
    return null;
  }
}
