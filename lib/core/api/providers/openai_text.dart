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

  @override
  Future<TextReply> complete(TextRequest r) async {
    final reply = await client.chatCompletion(r.messages, model: r.model, systemPrompt: r.system, maxTokens: r.maxTokens);
    return (text: reply.text, inputTokens: reply.inputTokens, outputTokens: reply.outputTokens, billedModel: r.model);
  }

  @override
  Stream<String> stream(TextRequest r, {void Function(TextReply usage)? onUsage}) => client.chatCompletionStream(
        r.messages,
        model: r.model,
        systemPrompt: r.system,
        onUsage: onUsage == null
            ? null
            : (input, output) => onUsage((text: '', inputTokens: input, outputTokens: output, billedModel: r.model)),
      );
}
