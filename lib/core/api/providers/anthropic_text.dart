import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';

/// Anthropic's Messages API. A server-side fallback can answer for the
/// requested model, so replies are billed at the model that answered.
class AnthropicText implements TextModelClient {
  AnthropicText(String apiKey) : client = AnthropicClient(apiKey: apiKey);

  final AnthropicClient client;

  @override
  ApiProvider get provider => ApiProvider.anthropic;

  @override
  TextCapabilities get capabilities => const TextCapabilities(servedModelFallback: true);

  @override
  Future<TextReply> complete(TextRequest r) {
    assert(r.maxTokens == null, 'AnthropicClient always uses its own output cap');
    return client.createMessage(r.messages,
        model: r.model,
        systemPrompt: r.system,
        cachePrefix: r.cache?.prefixLength ?? 0,
        onCacheTokens: r.cache?.onTokens);
  }

  @override
  Stream<String> stream(TextRequest r, {void Function(TextReply usage)? onUsage}) {
    assert(r.maxTokens == null, 'AnthropicClient always uses its own output cap');
    // The client names the billed model just before the counts.
    var billed = r.model;
    return client.createMessageStream(
      r.messages,
      model: r.model,
      systemPrompt: r.system,
      onBilledModel: (m) => billed = m,
      cachePrefix: r.cache?.prefixLength ?? 0,
      onCacheTokens: r.cache?.onTokens,
      onUsage: onUsage == null
          ? null
          : (input, output) => onUsage((text: '', inputTokens: input, outputTokens: output, billedModel: billed)),
    );
  }
}
