import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_facts.dart';

/// Gemini text models (`generateContent`). Speech and voice names keep
/// their own paths in [GeminiClient].
class GeminiText implements TextModelClient {
  GeminiText(String apiKey) : client = GeminiClient(apiKey: apiKey);

  final GeminiClient client;

  @override
  ApiProvider get provider => ApiProvider.gemini;

  @override
  TextCapabilities get capabilities => const TextCapabilities();

  /// The fields that keep a one-off request (a summary, tags, a gist,
  /// speaker names: nothing reuses its prompt) from writing Gemini's
  /// implicit cache, which Google bills on Gemini 4 models from 2027-01-12.
  /// Cached reads still work. Only models named with providers.json
  /// `noCacheModelPrefix` ("gemini-4-") get them; chat never does.
  static Map<String, Object?> noCacheFieldsFor(String model, {required bool oneOff}) {
    if (!oneOff) return const {};
    final api = providerFacts.of(ApiProvider.gemini).api;
    if (api.noCacheFields.isEmpty || api.noCacheModelPrefix.isEmpty) return const {};
    return model.startsWith(api.noCacheModelPrefix) ? api.noCacheFields : const {};
  }

  @override
  Future<TextReply> complete(TextRequest r) async {
    assert(r.maxTokens == null, 'GeminiClient has no output cap parameter');
    final reply = await client.generateContent(r.messages,
        model: r.model, systemPrompt: r.system, extraFields: noCacheFieldsFor(r.model, oneOff: r.oneOff));
    return (
      text: reply.text,
      inputTokens: reply.inputTokens,
      outputTokens: reply.outputTokens,
      billedModel: r.model,
      cacheWriteTokens: 0,
      cacheReadTokens: reply.cacheReadTokens,
    );
  }

  /// Usage arrives on every event; the last call holds the totals. Gemini
  /// caches long prompts by itself (implicit caching): the hit comes back in
  /// the reply and bills no cache write.
  @override
  Stream<String> stream(TextRequest r, {void Function(TextReply usage)? onUsage}) {
    assert(r.maxTokens == null, 'GeminiClient has no output cap parameter');
    var read = 0;
    return client.generateContentStream(
      r.messages,
      model: r.model,
      systemPrompt: r.system,
      extraFields: noCacheFieldsFor(r.model, oneOff: r.oneOff),
      onCacheRead: (cached) => read = cached,
      onUsage: onUsage == null
          ? null
          : (input, output) => onUsage((
                text: '',
                inputTokens: input,
                outputTokens: output,
                billedModel: r.model,
                cacheWriteTokens: 0,
                cacheReadTokens: read,
              )),
    );
  }
}
