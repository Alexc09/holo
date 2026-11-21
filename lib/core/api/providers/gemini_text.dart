import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';

/// Gemini text models (`generateContent`). Speech and voice names keep
/// their own paths in [GeminiClient].
class GeminiText implements TextModelClient {
  GeminiText(String apiKey) : client = GeminiClient(apiKey: apiKey);

  final GeminiClient client;

  @override
  ApiProvider get provider => ApiProvider.gemini;

  @override
  TextCapabilities get capabilities => const TextCapabilities();

  @override
  Future<TextReply> complete(TextRequest r) async {
    assert(r.maxTokens == null, 'GeminiClient has no output cap parameter');
    final reply = await client.generateContent(r.messages, model: r.model, systemPrompt: r.system);
    return (text: reply.text, inputTokens: reply.inputTokens, outputTokens: reply.outputTokens, billedModel: r.model, cacheWriteTokens: 0, cacheReadTokens: 0);
  }

  /// Usage arrives on every event; the last call holds the totals.
  @override
  Stream<String> stream(TextRequest r, {void Function(TextReply usage)? onUsage}) {
    assert(r.maxTokens == null, 'GeminiClient has no output cap parameter');
    return client.generateContentStream(
      r.messages,
      model: r.model,
      systemPrompt: r.system,
      onUsage: onUsage == null
          ? null
          : (input, output) => onUsage((text: '', inputTokens: input, outputTokens: output, billedModel: r.model, cacheWriteTokens: 0, cacheReadTokens: 0)),
    );
  }
}
