import 'package:holo/core/api/ai_http.dart' show CancelToken, abortOnCancel;
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_facts.dart';

/// AWS Bedrock Converse in [region] (null: `ApiConfig.defaultBedrockRegion`).
class BedrockText implements TextModelClient {
  BedrockText(String apiKey, {String? region})
      : client = BedrockClient(apiKey: apiKey, region: region ?? ApiConfig.defaultBedrockRegion);

  final BedrockClient client;

  @override
  ApiProvider get provider => ApiProvider.bedrock;

  @override
  TextCapabilities get capabilities => const TextCapabilities();

  /// Cache tokens of a request holo marked ([TextRequest.cache], Claude) go
  /// to its [PromptCache.onTokens]. Any other answer's go in the reply:
  /// AWS caches some models' prompts by itself (OpenAI ones), and Converse's
  /// `inputTokens` leaves cache tokens out, so dropping them would bill less
  /// than was paid.
  @override
  Future<TextReply> complete(TextRequest r) => _complete(r, r.cancel);

  Future<TextReply> _complete(TextRequest r, CancelToken? cancel) async {
    var written = 0, read = 0;
    final reply = await client.invokeModel(r.model, r.messages,
        systemPrompt: r.system,
        maxTokens: r.maxTokens,
        cachePrefix: r.cache?.prefixLength ?? 0,
        onCacheTokens: r.cache?.onTokens ?? (w, rd) => (written, read) = (w, rd),
        cancel: cancel);
    return (
      text: reply.text,
      inputTokens: reply.inputTokens,
      outputTokens: reply.outputTokens,
      billedModel: r.model,
      cacheWriteTokens: written,
      cacheReadTokens: read,
    );
  }

  /// `converse-stream`; if AWS refuses it, or reports an exception before
  /// the model started, the non-streaming Converse (which retries) answers
  /// instead, yielded word by word. Any later failure is rethrown, a
  /// connection that drops after AWS accepted the question included:
  /// restarting would run (and bill) the question twice, and repeat text
  /// already shown. So is a refusal by the model.
  @override
  Stream<String> stream(
    TextRequest r, {
    void Function(TextReply usage)? onUsage,
    void Function(String delta)? onThinking,
  }) =>
      abortOnCancel((cancel) => _stream(r, cancel, onUsage: onUsage, onThinking: onThinking), token: r.cancel);

  Stream<String> _stream(
    TextRequest r,
    CancelToken cancel, {
    void Function(TextReply usage)? onUsage,
    void Function(String delta)? onThinking,
  }) async* {
    // Unmarked answers' cache tokens, reported just before the counts (see
    // [complete]).
    var written = 0, read = 0;
    void report(int input, int output) => onUsage?.call((
          text: '',
          inputTokens: input,
          outputTokens: output,
          billedModel: r.model,
          cacheWriteTokens: written,
          cacheReadTokens: read,
        ));

    var hasStarted = false;
    try {
      await for (final text in client.invokeModelStream(
        r.model,
        r.messages,
        systemPrompt: r.system,
        maxTokens: r.maxTokens,
        onUsage: onUsage == null ? null : report,
        cachePrefix: r.cache?.prefixLength ?? 0,
        onCacheTokens: r.cache?.onTokens ?? (w, rd) => (written, read) = (w, rd),
        extraFields: onThinking == null ? const {} : providerFacts.of(provider).api.thinkingFieldsFor(r.model),
        onThinking: onThinking,
        onStarted: () => hasStarted = true,
        cancel: cancel,
      )) {
        yield text;
      }
      return;
    } on BedrockException catch (e) {
      // Anything else (a dropped connection) can only come once AWS
      // accepted the stream.
      if (hasStarted || e.isRefusal || cancel.isCancelled) rethrow;
    }

    final result = await _complete(r, cancel);
    (written, read) = (result.cacheWriteTokens, result.cacheReadTokens);
    report(result.inputTokens, result.outputTokens);

    // Word-sized pieces, so the answer still appears to stream.
    final words = result.text.split(' ');
    for (int i = 0; i < words.length; i++) {
      yield i == 0 ? words[i] : ' ${words[i]}';
      if (i % 5 == 4) {
        await Future.delayed(const Duration(milliseconds: 10));
      }
    }
  }
}
