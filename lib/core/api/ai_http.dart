import 'dart:async';
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:dio/dio.dart';

import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';

export 'package:dio/dio.dart' show CancelToken;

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

  /// The model declined to answer: the request worked, and sending it again
  /// won't help.
  final bool isRefusal;

  /// Who answered (or failed to).
  final ApiProvider provider;

  AiProviderException(
    this.message, {
    required this.provider,
    this.statusCode,
    this.isRetryable = false,
    this.retryAfter,
    this.isRefusal = false,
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

/// Cancels one request and all its retries, and knows whether the provider
/// had it at that moment.
class RequestCancel extends CancelToken {
  bool _isOut = false;

  /// An attempt is on its way (its prompt is billed), not refused and
  /// waiting for the next try. Keeps its value once cancelled.
  bool get isOut => _isOut;
}

/// Sends [send] until it succeeds, or until a failure that [onError] maps to
/// a non-retryable error, or [policy]'s last attempt; then throws that error.
/// Only Dio failures are retried: anything else [send] throws (a refusal,
/// an empty answer) goes straight out. A [RequestCancel] hears whether an
/// attempt is out or refused. Once [cancel] is cancelled nothing is sent
/// again: a wait for the next try ends at once with the last error.
Future<T> withRetry<T>(
  Future<T> Function() send, {
  required FutureOr<AiProviderException> Function(DioException e) onError,
  RetryPolicy policy = RetryPolicy.chat,
  CancelToken? cancel,
}) async {
  var attempt = 0;
  while (true) {
    attempt++;
    if (cancel is RequestCancel) cancel._isOut = true;
    try {
      return await send();
    } on DioException catch (e) {
      if (cancel is RequestCancel && !cancel.isCancelled) cancel._isOut = false;
      final error = await onError(e);
      if (!error.isRetryable || attempt >= policy.maxAttempts) throw error;
      await _waitUnlessCancelled(policy.delay(attempt), cancel);
      if (cancel?.isCancelled ?? false) throw error;
    }
  }
}

/// Ends after [wait], or as soon as [cancel] is cancelled.
Future<void> _waitUnlessCancelled(Duration wait, CancelToken? cancel) async {
  final done = Completer<void>();
  final timer = Timer(wait, done.complete);
  unawaited(cancel?.whenCancel.then((_) {
    timer.cancel();
    if (!done.isCompleted) done.complete();
  }));
  await done.future;
}

/// The stream [open] makes, whose requests carry the token it is given
/// ([token], else a new one): cancelling the subscription aborts them at
/// once. An `async*` alone runs on to its next event first, minutes away
/// (and billed) while a model thinks in silence. A [RequestCancel] is out
/// from the moment the stream is listened to.
Stream<T> abortOnCancel<T>(Stream<T> Function(CancelToken cancel) open, {CancelToken? token}) {
  final cancel = token ?? CancelToken();
  final source = open(cancel);
  StreamSubscription<T>? events;
  var isDone = false;
  late final StreamController<T> out;
  out = StreamController<T>(
    onListen: () {
      if (cancel is RequestCancel) cancel._isOut = true;
      events = source.listen(out.add, onError: out.addError, onDone: () {
        isDone = true;
        unawaited(out.close());
      });
    },
    onPause: () => events?.pause(),
    onResume: () => events?.resume(),
    onCancel: () {
      // Runs after a normal end too.
      if (isDone) return;
      cancel.cancel();
      // The abort ends the source with an error, which is not a failure:
      // nobody listens any more.
      events?.cancel().ignore();
    },
  );
  return out.stream;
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
