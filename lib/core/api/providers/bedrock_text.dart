import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';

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
  Future<TextReply> complete(TextRequest r) async {
    var written = 0, read = 0;
    final reply = await client.invokeModel(r.model, r.messages,
        systemPrompt: r.system,
        maxTokens: r.maxTokens,
        cachePrefix: r.cache?.prefixLength ?? 0,
        onCacheTokens: r.cache?.onTokens ?? (w, rd) => (written, read) = (w, rd));
    return (
      text: reply.text,
      inputTokens: reply.inputTokens,
      outputTokens: reply.outputTokens,
      billedModel: r.model,
      cacheWriteTokens: written,
      cacheReadTokens: read,
    );
  }

  /// `converse-stream`; if it fails before the first piece, the
  /// non-streaming Converse (which retries) answers instead, yielded word by
  /// word. After the first piece a failure is rethrown: restarting would
  /// repeat text already shown.
  @override
  Stream<String> stream(TextRequest r, {void Function(TextReply usage)? onUsage}) async* {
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

    var yieldedText = false;
    try {
      await for (final text in client.invokeModelStream(
        r.model,
        r.messages,
        systemPrompt: r.system,
        maxTokens: r.maxTokens,
        onUsage: onUsage == null ? null : report,
        cachePrefix: r.cache?.prefixLength ?? 0,
        onCacheTokens: r.cache?.onTokens ?? (w, rd) => (written, read) = (w, rd),
      )) {
        yieldedText = true;
        yield text;
      }
      return;
    } catch (_) {
      if (yieldedText) rethrow;
    }

    final result = await complete(r);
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
