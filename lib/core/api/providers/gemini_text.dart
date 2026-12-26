import 'package:holo/core/api/ai_http.dart' show abortOnCancel;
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
  /// `noCacheModelPrefixes` (Gemini 4 and Helium) get them; chat never does.
  static Map<String, Object?> noCacheFieldsFor(String model, {required bool oneOff}) {
    if (!oneOff) return const {};
    final api = providerFacts.of(ApiProvider.gemini).api;
    if (!api.noCacheModelPrefixes.any(model.startsWith)) return const {};
    return api.noCacheFields;
  }

  /// A prompt's [uncached] tokens as (input, cache write). Gemini 4 models
  /// (`noCacheModelPrefixes`) write long prompts to their implicit cache, and
  /// Google bills that write from 2027-01-12, but no reply says how many
  /// tokens were written. So when a request didn't opt out
  /// ([noCacheFieldsFor]) and its whole prompt ([uncached] + [cached]) is
  /// long enough to be cached (`cacheWriteMinTokens`), all its uncached
  /// tokens count as written: an upper estimate, never too low.
  static (int input, int written) splitCacheWrites(String model,
      {required bool oneOff, required int uncached, required int cached}) {
    final api = providerFacts.of(ApiProvider.gemini).api;
    final caches = api.noCacheModelPrefixes.any(model.startsWith);
    final optedOut = noCacheFieldsFor(model, oneOff: oneOff).isNotEmpty;
    if (!caches || optedOut || uncached + cached < api.cacheWriteMinTokens) return (uncached, 0);
    return (0, uncached);
  }

  @override
  Future<TextReply> complete(TextRequest r) async {
    assert(r.maxTokens == null, 'GeminiClient has no output cap parameter');
    final reply = await client.generateContent(r.messages,
        model: r.model, systemPrompt: r.system, extraFields: noCacheFieldsFor(r.model, oneOff: r.oneOff), cancel: r.cancel);
    final (input, written) =
        splitCacheWrites(r.model, oneOff: r.oneOff, uncached: reply.inputTokens, cached: reply.cacheReadTokens);
    return (
      text: reply.text,
      inputTokens: input,
      outputTokens: reply.outputTokens,
      billedModel: r.model,
      cacheWriteTokens: written,
      cacheReadTokens: reply.cacheReadTokens,
    );
  }

  /// Usage arrives on every event; the last call holds the totals. Gemini
  /// caches long prompts by itself (implicit caching): the hit comes back in
  /// the reply, the write is estimated ([splitCacheWrites]).
  @override
  Stream<String> stream(
    TextRequest r, {
    void Function(TextReply usage)? onUsage,
    void Function(String delta)? onThinking,
  }) {
    assert(r.maxTokens == null, 'GeminiClient has no output cap parameter');
    var read = 0;
    return abortOnCancel((cancel) => client.generateContentStream(
      r.messages,
      model: r.model,
      systemPrompt: r.system,
      extraFields: {
        ...noCacheFieldsFor(r.model, oneOff: r.oneOff),
        if (onThinking != null) ...providerFacts.of(provider).api.thinkingFieldsFor(r.model),
      },
      onThinking: onThinking,
      onCacheRead: (cached) => read = cached,
      onUsage: onUsage == null
          ? null
          : (uncached, output) {
              final (input, written) = splitCacheWrites(r.model, oneOff: r.oneOff, uncached: uncached, cached: read);
              onUsage((
                text: '',
                inputTokens: input,
                outputTokens: output,
                billedModel: r.model,
                cacheWriteTokens: written,
                cacheReadTokens: read,
              ));
            },
      cancel: cancel,
    ), token: r.cancel);
  }
}
