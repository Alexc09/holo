import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'package:holo/core/api/ai_http.dart';
import 'package:holo/core/api/thinking_relay.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/services/key_health.dart';

class BedrockException extends AiProviderException {
  /// What to check after a 401/403. Kept out of [message] so
  /// `describeAiError` classifies on the service's own text only (the hint
  /// says "API key", "Settings" and "region").
  final String? hint;

  /// [isRetryable]: timeouts, dropped connections, throttling (429),
  /// ModelNotReady (424) and server errors (5xx).
  BedrockException(super.message, {super.statusCode, super.isRetryable, super.isRefusal, this.hint})
      : super(provider: ApiProvider.bedrock);

  @override
  String toString() => 'BedrockException($statusCode): $message${hint == null ? '' : ' $hint'}';
}

/// One decoded message from an AWS binary event stream.
typedef AwsEventStreamMessage = ({Map<String, String> headers, Uint8List payload});

/// Incremental decoder for the AWS event stream framing used by
/// `converse-stream` (application/vnd.amazon.eventstream).
///
/// Message layout: prelude [total_length u32][headers_length u32][prelude_crc
/// u32], then headers, then payload of (total_length - headers_length - 16)
/// bytes, then [message_crc u32]. All integers big-endian. CRCs are not
/// verified. Messages may be split across or coalesced within TCP chunks, so
/// bytes are buffered and only complete messages are consumed.
class AwsEventStreamDecoder {
  static const _preludeLength = 12;
  static const _crcLength = 4;

  Uint8List _pending = Uint8List(0);

  /// Appends [bytes] to the buffer and returns every complete message.
  /// Only string-typed headers (type 7) are kept; other types are skipped.
  List<AwsEventStreamMessage> feed(List<int> bytes) {
    _pending = _pending.isEmpty
        ? Uint8List.fromList(bytes)
        : (BytesBuilder(copy: false)
              ..add(_pending)
              ..add(bytes))
            .takeBytes();

    final messages = <AwsEventStreamMessage>[];
    var offset = 0;
    while (_pending.length - offset >= _preludeLength + _crcLength) {
      final prelude = ByteData.sublistView(_pending, offset, offset + _preludeLength);
      final totalLength = prelude.getUint32(0);
      final headersLength = prelude.getUint32(4);
      if (totalLength < _preludeLength + headersLength + _crcLength) {
        throw const FormatException('Invalid event stream message length');
      }
      if (_pending.length - offset < totalLength) break;

      final headersStart = offset + _preludeLength;
      final payloadStart = headersStart + headersLength;
      final payloadEnd = offset + totalLength - _crcLength;
      messages.add((
        headers: _parseHeaders(Uint8List.sublistView(_pending, headersStart, payloadStart)),
        payload: Uint8List.fromList(Uint8List.sublistView(_pending, payloadStart, payloadEnd)),
      ));
      offset += totalLength;
    }
    if (offset > 0) _pending = _pending.sublist(offset);
    return messages;
  }

  static Map<String, String> _parseHeaders(Uint8List bytes) {
    final headers = <String, String>{};
    final data = ByteData.sublistView(bytes);
    var i = 0;
    while (i < bytes.length) {
      final nameLength = bytes[i++];
      final name = utf8.decode(Uint8List.sublistView(bytes, i, i + nameLength));
      i += nameLength;
      final type = bytes[i++];
      switch (type) {
        case 0: // true
        case 1: // false
          break;
        case 2: // byte
          i += 1;
        case 3: // short
          i += 2;
        case 4: // int
          i += 4;
        case 5: // long
        case 8: // timestamp
          i += 8;
        case 6: // byte array
          i += 2 + data.getUint16(i);
        case 7: // string
          final length = data.getUint16(i);
          i += 2;
          headers[name] = utf8.decode(Uint8List.sublistView(bytes, i, i + length));
          i += length;
        case 9: // uuid
          i += 16;
        default:
          throw FormatException('Unknown event stream header type $type');
      }
    }
    return headers;
  }
}

class BedrockClient {
  final String apiKey;
  final String region;
  final Dio _dio;

  /// Call sites construct a fresh client per request. Nothing in the base
  /// options depends on the key or region (auth is a per-request header and
  /// URLs are absolute), so one Dio and its keep-alive HttpClient serve all
  /// (no base URL or key in its [AiHttp] entry).
  static final _sharedDio = AiHttp.dio(
    connectTimeout: ApiConfig.bedrockConnectTimeout,
    receiveTimeout: ApiConfig.bedrockReceiveTimeout,
  );

  /// Converse `stopReason` for a Claude refusal (HTTP 200).
  static const _refusal = 'refusal';

  static const refusalMessage = 'The model declined this request';

  BedrockClient({
    required this.apiKey,
    this.region = ApiConfig.defaultBedrockRegion,
  }) : _dio = _sharedDio;

  /// One Converse answer. [cachePrefix] > 0 puts a `cachePoint` after the
  /// system prompt's first [cachePrefix] characters ([buildRequestBody]);
  /// [onCacheTokens] gets the answer's cache tokens (written, read);
  /// [cancel] aborts the request, here and in [invokeModelStream].
  Future<({String text, int inputTokens, int outputTokens})> invokeModel(
    String modelId,
    List<Map<String, String>> messages, {
    String? systemPrompt,
    int? maxTokens,
    int cachePrefix = 0,
    void Function(int written, int read)? onCacheTokens,
    CancelToken? cancel,
  }) async {
    final url = ApiConfig.bedrockConverseUrl(region, modelId);
    final body = buildRequestBody(messages, systemPrompt, maxTokens ?? appTuning.bedrockMaxTokens, cachePrefix: cachePrefix);

    // Retries transient failures (timeouts, dropped connections,
    // 408/424/429/5xx) with exponential backoff. Anything else rethrows.
    return withRetry(() async {
      final response = await _dio.post(
        url,
        data: body,
        cancelToken: cancel,
        options: Options(headers: _headers()),
      );

      final data = response.data as Map<String, dynamic>;
      // Claude refusals arrive as HTTP 200; without this the refusal text
      // would be saved as a summary / tags.
      if (data['stopReason'] == _refusal) throw BedrockException(refusalMessage, isRefusal: true);
      final output = data['output'] as Map<String, dynamic>;
      final message = output['message'] as Map<String, dynamic>;
      final content = message['content'] as List;
      if (content.isEmpty) {
        throw BedrockException('No content in response');
      }
      // Adaptive thinking can put a `reasoningContent` block first, and a
      // response may carry more than one text block; keep the text ones.
      final texts = content
          .map((block) => block is Map ? block['text'] : null)
          .whereType<String>()
          .toList();
      if (texts.isEmpty) {
        throw BedrockException('No text content in response');
      }
      final usage = data['usage'] as Map<String, dynamic>?;
      if (onCacheTokens != null) {
        final (written, read) = cacheOf(usage);
        onCacheTokens(written, read);
      }
      unawaited(KeyHealth.reportSuccess(ApiProvider.bedrock));
      return (
        text: texts.join(),
        inputTokens: (usage?['inputTokens'] as num?)?.toInt() ?? 0,
        outputTokens: (usage?['outputTokens'] as num?)?.toInt() ?? 0,
      );
    }, onError: _handleDioError, cancel: cancel);
  }

  /// Streams text deltas from `converse-stream`. Token usage arrives in the
  /// trailing `metadata` event and is reported through [onUsage] (cache
  /// tokens through [onCacheTokens], just before). Thinking text goes to
  /// [onThinking] ([ThinkingRelay]); [extraFields] go into the body as they
  /// are (they ask Claude for it). [onStarted] is called at the model's
  /// first event (it runs, and is billed, from then on). Never retried: a
  /// retry after partial output would duplicate text. After AWS accepted the
  /// request, a [BedrockException] is one the stream reported; a dropped
  /// connection throws its own error.
  Stream<String> invokeModelStream(
    String modelId,
    List<Map<String, String>> messages, {
    String? systemPrompt,
    int? maxTokens,
    void Function(int inputTokens, int outputTokens)? onUsage,
    int cachePrefix = 0,
    void Function(int written, int read)? onCacheTokens,
    Map<String, Object?> extraFields = const {},
    void Function(String delta)? onThinking,
    void Function()? onStarted,
    CancelToken? cancel,
  }) async* {
    final url = ApiConfig.bedrockConverseStreamUrl(region, modelId);
    final body = {
      ...buildRequestBody(messages, systemPrompt, maxTokens ?? appTuning.bedrockMaxTokens, cachePrefix: cachePrefix),
      ...extraFields,
    };

    Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        url,
        data: body,
        cancelToken: cancel,
        options: Options(
          headers: _headers(),
          responseType: ResponseType.stream,
        ),
      );
    } on DioException catch (e) {
      throw await _handleDioErrorAsync(e);
    }
    unawaited(KeyHealth.reportSuccess(ApiProvider.bedrock));

    final decoder = AwsEventStreamDecoder();
    final thinking = ThinkingRelay(onThinking);
    var isRefused = false;
    await for (final chunk in response.data!.stream) {
      for (final message in decoder.feed(chunk)) {
        final messageType = message.headers[':message-type'];
        if (messageType == 'exception' || messageType == 'error') {
          throw _exceptionFromEvent(message);
        }
        if (messageType != 'event') continue;
        onStarted?.call();

        final Map<String, dynamic> payload;
        try {
          payload = jsonDecode(utf8.decode(message.payload)) as Map<String, dynamic>;
        } catch (_) {
          continue; // skip a malformed event rather than aborting the stream
        }

        switch (message.headers[':event-type']) {
          case 'contentBlockDelta':
            final delta = payload['delta'] as Map<String, dynamic>?;
            final reasoning = delta?['reasoningContent'];
            if (reasoning is Map) thinking.add(reasoning['text'] as String?, part: payload['contentBlockIndex']);
            final text = delta?['text'] as String?;
            if (text != null) {
              if (text.isNotEmpty) thinking.answered();
              yield text;
            }
          case 'messageStop':
            // Thrown at the end: the counts to bill come after it.
            isRefused = payload['stopReason'] == _refusal;
          case 'metadata':
            final usage = payload['usage'] as Map<String, dynamic>?;
            if (usage != null && onCacheTokens != null) {
              final (written, read) = cacheOf(usage);
              onCacheTokens(written, read);
            }
            if (usage != null && onUsage != null) {
              onUsage(
                (usage['inputTokens'] as num?)?.toInt() ?? 0,
                (usage['outputTokens'] as num?)?.toInt() ?? 0,
              );
            }
        }
      }
    }
    if (isRefused) throw BedrockException(refusalMessage, isRefusal: true);
  }

  BedrockException _exceptionFromEvent(AwsEventStreamMessage message) {
    final type = message.headers[':exception-type'] ?? message.headers[':error-code'] ?? 'unknown';
    String? detail = message.headers[':error-message'];
    try {
      final payload = jsonDecode(utf8.decode(message.payload));
      if (payload is Map) detail = payload['message'] as String? ?? detail;
    } catch (_) {
      // A payload that isn't the JSON we expect keeps the header's text.
    }
    return BedrockException(
      detail == null ? type : '$type: $detail',
      isRetryable: type.toLowerCase().contains('throttl'),
    );
  }

  Map<String, String> _headers() => {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $apiKey',
      };

  /// (tokens written to the cache, tokens read from it) from Converse
  /// `usage`. Its `inputTokens` counts neither.
  static (int, int) cacheOf(Map<String, dynamic>? usage) => (
        (usage?['cacheWriteInputTokens'] as num?)?.toInt() ?? 0,
        (usage?['cacheReadInputTokens'] as num?)?.toInt() ?? 0,
      );

  /// Converse body. [cachePrefix] > 0 splits the system prompt into two
  /// text blocks with a `cachePoint` (the 5-minute cache) between them; the
  /// texts join back into [systemPrompt] exactly.
  static Map<String, dynamic> buildRequestBody(
    List<Map<String, String>> messages,
    String? systemPrompt,
    int maxTokens, {
    int cachePrefix = 0,
  }) {
    final converseMessages = messages.map((m) => {
          'role': m['role'],
          'content': [
            {'text': m['content']}
          ],
        }).toList();

    return {
      'messages': converseMessages,
      if (systemPrompt != null) 'system': cachePrefix > 0 ? _cachedSystem(systemPrompt, cachePrefix) : [{'text': systemPrompt}],
      'inferenceConfig': {
        'maxTokens': maxTokens,
      },
    };
  }

  static List<Map<String, dynamic>> _cachedSystem(String system, int prefix) {
    final cut = prefix.clamp(0, system.length);
    return [
      {'text': system.substring(0, cut)},
      const {
        'cachePoint': {'type': 'default'},
      },
      if (cut < system.length) {'text': system.substring(cut)},
    ];
  }

  BedrockException _handleDioError(DioException e) =>
      _buildException(e, _messageFromBody(e.response?.data));

  /// Same as [_handleDioError] but also handles the streaming path, where the
  /// error body arrives as an unread [ResponseBody] that has to be drained.
  Future<BedrockException> _handleDioErrorAsync(DioException e) async {
    final data = e.response?.data;
    if (data is ResponseBody) {
      return _buildException(e, _messageFromBody(await readErrorBody(data)));
    }
    return _handleDioError(e);
  }

  /// AWS error bodies are usually JSON, but a 403 from the edge can be HTML or
  /// XML, so an unparseable body is reported verbatim (truncated).
  static String? _messageFromBody(dynamic data) {
    if (data is Map) return _messageFromMap(data);
    if (data is String) {
      final trimmed = data.trim();
      if (trimmed.isEmpty) return null;
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          final fromJson = _messageFromMap(decoded);
          if (fromJson != null) return fromJson;
        }
      } on FormatException {
        // Not JSON (HTML or XML from the edge): reported verbatim below.
      }
      return trimmed.length > 300 ? '${trimmed.substring(0, 300)}...' : trimmed;
    }
    return null;
  }

  /// The key varies by service and edge component, so try each shape.
  static String? _messageFromMap(Map data) {
    for (final candidate in [data['message'], data['Message'], data['errorMessage']]) {
      if (candidate is String && candidate.trim().isNotEmpty) return candidate.trim();
    }
    final error = data['error'];
    if (error is Map) return _messageFromMap(error);
    return null;
  }

  BedrockException _buildException(DioException e, String? bodyMessage) {
    final statusCode = e.response?.statusCode;

    // Bedrock reports the error class here, sometimes suffixed with ':' + a URL.
    final rawType = e.response?.headers.value('x-amzn-errortype')?.split(':').first.trim();
    final errorType = (rawType == null || rawType.isEmpty) ? null : rawType;

    final message = switch ((errorType, bodyMessage)) {
      (final type?, final body?) => '$type: $body',
      (final type?, null) => type,
      (null, final body?) => body,
      _ => e.message ?? (statusCode == null ? 'Network error' : 'Unknown error'),
    };
    String? hint;
    if (statusCode == 401 || statusCode == 403) {
      // Classified on the raw text, not the hint below: a 403
      // "not available for this account" means wrong region, not a bad key.
      unawaited(KeyHealth.reportRejected(
        ApiProvider.bedrock,
        statusCode: statusCode,
        serverMessage: message,
        apiKey: apiKey,
        region: region,
      ));
      hint = '(Check: Bedrock API key valid/not expired, model access granted '
          'for this model ID in this region, and the key’s region matches Settings -> '
          'Bedrock region.)';
    }

    // 424 is Bedrock's ModelNotReadyException, which clears on its own.
    final retryable = isRetryableStatus(statusCode, e.type, const {424});

    return BedrockException(message, statusCode: statusCode, isRetryable: retryable, hint: hint);
  }
}
