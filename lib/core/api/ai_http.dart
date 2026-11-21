import 'dart:async';
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:dio/dio.dart';

import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';

/// What every AI client throws for a failed request. The provider classes
/// (`OpenAIException`, `AnthropicException`, `BedrockException`,
/// `GeminiException`) extend it, so `describeAiError` and retries need one
/// case, not one per provider.
abstract class AiProviderException implements Exception {
  final String message;
  final int? statusCode;

  /// True for transient failures worth retrying (see [isRetryableStatus]).
  final bool isRetryable;

  /// The server's `Retry-After`, when a client reads it.
  final Duration? retryAfter;

  /// Who answered (or failed to).
  final ApiProvider provider;

  AiProviderException(
    this.message, {
    required this.provider,
    this.statusCode,
    this.isRetryable = false,
    this.retryAfter,
  });
}

/// How often, and how far apart, a request is sent again.
class RetryPolicy {
  /// [maxAttempts] null: `ApiConfig.chatMaxAttempts` (providers.json).
  const RetryPolicy({this._maxAttempts, this.delay = ApiConfig.chatRetryDelay});

  final int? _maxAttempts;

  /// Requests in total, the first one included.
  int get maxAttempts => _maxAttempts ?? ApiConfig.chatMaxAttempts;

  /// The wait after failed attempt `n` (1-based).
  final Duration Function(int attempt) delay;

  /// Text requests: `chatRetry` in providers.json (4 tries, 3/6/12 s apart).
  static const chat = RetryPolicy();
}

/// The Dio for one API, shared by every client built with the same address,
/// key, headers and timeouts, so repeated calls reuse keep-alive connections
/// instead of paying a TLS handshake each time (call sites build a fresh
/// client per request). [adapter] replaces its HTTP adapter (tests).
class AiHttp {
  AiHttp._();

  static final _cache = <String, Dio>{};

  static Dio dio({
    String baseUrl = '',
    String apiKey = '',
    Map<String, String> headers = const {},
    required Duration connectTimeout,
    required Duration receiveTimeout,
    HttpClientAdapter? adapter,
  }) {
    final key = [baseUrl, apiKey, connectTimeout, receiveTimeout, for (final h in headers.entries) '${h.key}=${h.value}']
        .join('\n');
    final dio = _cache.putIfAbsent(
      key,
      () => Dio(BaseOptions(
        baseUrl: baseUrl,
        headers: headers,
        connectTimeout: connectTimeout,
        receiveTimeout: receiveTimeout,
      )),
    );
    if (adapter != null) dio.httpClientAdapter = adapter;
    return dio;
  }
}

/// Sends [send] until it succeeds, or until a failure that [onError] maps to
/// a non-retryable error, or [policy]'s last attempt; then throws that error.
/// Only Dio failures are retried: anything else [send] throws (a refusal,
/// an empty answer) goes straight out.
Future<T> withRetry<T>(
  Future<T> Function() send, {
  required FutureOr<AiProviderException> Function(DioException e) onError,
  RetryPolicy policy = RetryPolicy.chat,
}) async {
  var attempt = 0;
  while (true) {
    attempt++;
    try {
      return await send();
    } on DioException catch (e) {
      final error = await onError(e);
      if (!error.isRetryable || attempt >= policy.maxAttempts) throw error;
      await Future.delayed(policy.delay(attempt));
    }
  }
}

/// Whether a failure with [statusCode] (null: no answer at all) is worth
/// sending again: 408, 429 and 5xx, plus [alsoRetry] (Anthropic's 409,
/// Bedrock's 424), and network failures other than a cancelled request.
bool isRetryableStatus(int? statusCode, [DioExceptionType? type, Set<int> alsoRetry = const {}]) => statusCode == null
    ? type != DioExceptionType.cancel
    : statusCode == 408 || statusCode == 429 || statusCode >= 500 || alsoRetry.contains(statusCode);

/// The `Retry-After` header in whole seconds, or null when there is none
/// (or it's a date).
Duration? retryAfterOf(Response? response) {
  final header = response?.headers.value('retry-after');
  final seconds = header == null ? null : int.tryParse(header.trim());
  return seconds == null ? null : Duration(seconds: seconds);
}

/// An unread streaming error body as text (malformed UTF-8 allowed). Never
/// throws and never blocks long: an already-read or stalled stream gives
/// null after [timeout].
Future<String?> readErrorBody(ResponseBody body, {Duration timeout = const Duration(seconds: 3)}) async {
  try {
    final bytes = await body.stream
        .fold<BytesBuilder>(BytesBuilder(copy: false), (b, chunk) => b..add(chunk))
        .timeout(timeout);
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  } catch (_) {
    return null;
  }
}
