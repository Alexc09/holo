import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/prompt_texts.dart';

/// A custom model at an OpenAI-compatible address the user entered (Groq,
/// Together, Mistral, DeepSeek, a self-hosted server…): OpenAI's
/// chat-completions shape at `<baseUrl>/chat/completions` with
/// `Authorization: Bearer <key>`.
///
/// What it sends is the widely supported core: `model`, `messages`,
/// `stream`, and `max_tokens` only for the connection test. No temperature,
/// `reasoning_effort` or `max_completion_tokens`. Streaming first asks for
/// usage (`stream_options.include_usage`); a server that refuses the request
/// (400/415/422 before any text) gets it once more without that field, then
/// once without streaming. What worked is remembered per address for this
/// run, so later requests go straight to it.
///
/// The key is sent only to [baseUrl]: https only, and redirects are never
/// followed (a redirect would carry the Authorization header elsewhere).
class OpenAICompatibleClient extends OpenAIClient {
  OpenAICompatibleClient({required this.baseUrl, required super.apiKey})
      : super(
          baseUrl: baseUrl,
          provider: ApiProvider.openaiCompatible,
          chatPath: '/chat/completions',
        ) {
    if (!baseUrl.startsWith('https://')) {
      throw ArgumentError.value(baseUrl, 'baseUrl', 'OpenAI-compatible models need an https:// address');
    }
    dio.options
      ..followRedirects = false
      ..maxRedirects = 0;
  }

  final String baseUrl;

  /// Output cap of [testConnection]: a reply of a word or two is enough
  /// (app.json `outputTokenCaps.openaiCompatibleTest`).
  static int get testMaxTokens => appTuning.openAiCompatibleTestMaxTokens;

  /// Addresses that refused `stream_options` / streaming this run.
  static final _noStreamUsage = <String>{};
  static final _noStreaming = <String>{};

  /// Forgets what [chatCompletionStream] learned about each address.
  static void resetForTest() {
    _noStreamUsage.clear();
    _noStreaming.clear();
  }

  /// A refusal that may be about the request's shape rather than its content
  /// (a 400 about the key isn't: retrying without streaming can't fix it).
  static bool _shapeRefused(OpenAIException e) =>
      e.notCompatible || (!e.keyRefused && (e.statusCode == 400 || e.statusCode == 415 || e.statusCode == 422));

  @override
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
    if (!_noStreaming.contains(baseUrl)) {
      for (final withUsage in [if (streamUsage && !_noStreamUsage.contains(baseUrl)) true, false]) {
        var yielded = false;
        try {
          await for (final text in super.chatCompletionStream(
            messages,
            model: model,
            systemPrompt: systemPrompt,
            onUsage: onUsage,
            onCacheTokens: onCacheTokens,
            streamUsage: withUsage,
            extraFields: extraFields,
            onThinking: onThinking,
            cancel: cancel,
          )) {
            yielded = true;
            yield text;
          }
          return;
        } on OpenAIException catch (e) {
          // Once text reached the UI, a retry would repeat it.
          if (yielded || !_shapeRefused(e)) rethrow;
          (withUsage ? _noStreamUsage : _noStreaming).add(baseUrl);
        }
      }
    }
    final reply = await chatCompletion(messages, model: model, systemPrompt: systemPrompt, extraFields: extraFields, cancel: cancel);
    final cached = reply.cacheWriteTokens + reply.cacheReadTokens;
    if (reply.inputTokens > 0 || reply.outputTokens > 0 || cached > 0) {
      onCacheTokens?.call(reply.cacheWriteTokens, reply.cacheReadTokens);
      onUsage?.call(reply.inputTokens, reply.outputTokens);
    }
    if (reply.text.isNotEmpty) yield reply.text;
  }

  /// "Test connection": one tiny chat request. Completes when the address
  /// answered in the OpenAI shape (any text, even none: a thinking model can
  /// spend the cap before writing); throws the client's exception otherwise.
  Future<void> testConnection(String model) => chatCompletion(
        [
          {'role': 'user', 'content': Prompts.checkModel.text},
        ],
        model: model,
        maxTokens: testMaxTokens,
        // One try: the user is waiting on the button.
        maxAttempts: 1,
      );

  /// The tray's plain-English sentence for a failed [testConnection] (or a
  /// failed save check) against an OpenAI-compatible address.
  static String describeTestFailure(Object error, {Duration? timeout}) {
    if (error is TimeoutException) {
      return timeout == null ? 'No reply in time.' : 'No reply within ${timeout.inSeconds} seconds.';
    }
    if (error is HandshakeException || error is TlsException) return _tls;
    if (error is SocketException) return _unreachable;
    if (error is DioException) {
      if (error.type == DioExceptionType.badCertificate || error.error is HandshakeException) return _tls;
      return _unreachable;
    }
    if (error is! OpenAIException) return 'Something went wrong. Check the base URL, key and model ID.';
    if (error.notCompatible) return OpenAIException.notCompatibleMessage;
    if (error.tlsFailure) return _tls;
    final status = error.statusCode;
    if (error.keyRefused) return keyRefusedMessage;
    if (status == null) return _unreachable;
    if (status == 403) return keyRefusedMessage;
    if (status == 404) return 'No model or endpoint at that address: check the base URL and model ID.';
    if (status == 429) return 'Too many requests, or your account is out of credit. Try again in a minute.';
    if (status >= 300 && status < 400) {
      return 'That address redirects somewhere else. Enter the final address, starting with https://.';
    }
    if (status >= 500) return 'The service had a problem on its side (error $status). Try again later.';
    final detail = error.message.trim();
    return detail.isEmpty || detail.length > 160
        ? 'The service refused the request (error $status). Check the model ID.'
        : 'The service refused the request (error $status): $detail';
  }

  /// What the tray says when the service refused the key (401/403, or a
  /// 400 about the key: [OpenAIException.keyRefused]).
  static const keyRefusedMessage = 'The key was refused. Check that you copied all of it.';

  static const _unreachable = 'Couldn’t reach that address. Check the base URL and your connection.';
  static const _tls = 'That address’s security certificate isn’t valid, so holo didn’t send anything.';
}
