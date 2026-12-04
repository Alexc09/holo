import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_facts.dart';
import 'package:holo/core/utils/pricing.dart';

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

  /// The model name sent for [r]: its id, except where the server knows the
  /// model by another name ([OpenAiCompatibleText]). Costs and usage rows
  /// stay under [TextRequest.model].
  String sentModel(TextRequest r) => r.model;

  /// The fields that keep [r] out of the prompt cache: only for a one-off
  /// request to a model that caches by itself and bills the write
  /// (models.json `"automatic": true`, named with the provider's
  /// `noCacheModelPrefix`). Older OpenAI models refuse the field (400), and
  /// an OpenAI-compatible server has none, so they get nothing.
  Map<String, Object?> noCacheFieldsFor(TextRequest r) {
    if (!r.oneOff) return const {};
    final api = providerFacts.of(provider).api;
    final prefix = api.noCacheModelPrefix;
    if (api.noCacheFields.isEmpty || !r.model.startsWith(prefix)) return const {};
    final cachesByItself = ApiPricing.automaticCacheModels.contains(r.model.substring(prefix.length));
    return cachesByItself ? api.noCacheFields : const {};
  }

  /// OpenAI caches long prompts by itself (GPT-5.6 and later), so the
  /// reply's cache tokens come back in it; [TextRequest.cache] is not used.
  /// A one-off request opts out ([noCacheFieldsFor]).
  @override
  Future<TextReply> complete(TextRequest r) async {
    final reply = await client.chatCompletion(r.messages,
        model: sentModel(r), systemPrompt: r.system, maxTokens: r.maxTokens, extraFields: noCacheFieldsFor(r));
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
      model: sentModel(r),
      systemPrompt: r.system,
      extraFields: noCacheFieldsFor(r),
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
