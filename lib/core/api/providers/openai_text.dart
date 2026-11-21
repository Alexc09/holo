import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';

/// OpenAI's chat completions, and the base of every server that speaks the
/// same API ([OpenRouterText], [OpenAiCompatibleText]): only the client
/// (address, headers, key) and [capabilities] differ.
class OpenAiText implements TextModelClient {
  OpenAiText(String apiKey) : this.wrapping(OpenAIClient(apiKey: apiKey));

  OpenAiText.wrapping(this.client, {this.capabilities = const TextCapabilities()});

  final OpenAIClient client;

  @override
  final TextCapabilities capabilities;

  @override
  ApiProvider get provider => client.provider;

  /// OpenAI caches long prompts by itself (GPT-5.6 and later), so the
  /// reply's cache tokens come back in it; [TextRequest.cache] is not used.
  @override
  Future<TextReply> complete(TextRequest r) async {
    final reply = await client.chatCompletion(r.messages, model: r.model, systemPrompt: r.system, maxTokens: r.maxTokens);
    return (
      text: reply.text,
      inputTokens: reply.inputTokens,
      outputTokens: reply.outputTokens,
      billedModel: r.model,
      cacheWriteTokens: reply.cacheWriteTokens,
      cacheReadTokens: reply.cacheReadTokens,
    );
  }

  @override
  Stream<String> stream(TextRequest r, {void Function(TextReply usage)? onUsage}) {
    // The client reports the cache tokens just before the counts.
    var written = 0;
    var read = 0;
    return client.chatCompletionStream(
      r.messages,
      model: r.model,
      systemPrompt: r.system,
      onCacheTokens: (w, rd) {
        written = w;
        read = rd;
      },
      onUsage: onUsage == null
          ? null
          : (input, output) => onUsage((
                text: '',
                inputTokens: input,
                outputTokens: output,
                billedModel: r.model,
                cacheWriteTokens: written,
                cacheReadTokens: read,
              )),
    );
  }
}
