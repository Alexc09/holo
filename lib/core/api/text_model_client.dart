import 'package:holo/core/config/api_provider.dart';

/// One text request: [messages] are OpenAI-style `{'role', 'content'}` turns
/// (`user` / `assistant`), [system] the system prompt.
class TextRequest {
  const TextRequest({
    required this.model,
    required this.messages,
    this.system,
    this.maxTokens,
    this.cache,
    this.oneOff = false,
  }) : assert(!oneOff || cache == null, 'a one-off request is never cached');

  final String model;
  final String? system;
  final List<Map<String, String>> messages;

  /// Output cap; null = the client's own default. Anthropic and Gemini have
  /// no cap parameter and always use theirs.
  final int? maxTokens;

  /// Prompt caching (Claude on Anthropic and Bedrock); null = none. Only
  /// set for a model `ApiPricing.supportsPromptCache` lists.
  final PromptCache? cache;

  /// Nothing will reuse this prompt (a summary and its language repair,
  /// tags, a gist, the pick step of Ask across recordings, a model check),
  /// so it must not pay for a cache write. Only chat caches (user decision,
  /// 2026-11-21). A provider that caches long prompts by itself and bills
  /// the write (OpenAI GPT-5.6 and later, also through OpenRouter) is told
  /// not to: providers.json `noCacheFields`. The others cache only what
  /// [cache] asks for, so they need nothing.
  final bool oneOff;
}

/// Caches the start of [TextRequest.system] (the instructions and the
/// transcript, which stay the same across follow-up questions), so a
/// question within 5 minutes of the last reads it from the cache.
class PromptCache {
  const PromptCache({required this.prefixLength, this.onTokens});

  /// How many characters of the system prompt to cache.
  final int prefixLength;

  /// The answer's cache tokens, each time its usage is reported: [written]
  /// to the cache (billed at the cache-write rate) and [read] from it
  /// (cache-read rate). Neither is in the reply's input tokens.
  final void Function(int written, int read)? onTokens;
}

/// One answer, or (as `usage` in [TextModelClient.stream]) the token counts
/// so far with an empty [text]. [billedModel] is the model to price and log
/// it under: the requested one, or (Anthropic) the fallback that answered.
///
/// `cacheWriteTokens` and `cacheReadTokens` are the prompt-cache tokens the
/// reply itself reports (OpenAI caches long prompts on its own) and are not
/// in `inputTokens`, as with Claude's. Claude's arrive through
/// [PromptCache.onTokens] instead, so its replies carry 0 here.
typedef TextReply = ({
  String text,
  int inputTokens,
  int outputTokens,
  String billedModel,
  int cacheWriteTokens,
  int cacheReadTokens,
});

/// Every prompt token a [TextReply] counts: input plus cache writes and reads.
extension TextReplyTokens on TextReply {
  int get promptTokens => inputTokens + cacheWriteTokens + cacheReadTokens;
}

/// What a provider's text client does beyond the basics.
class TextCapabilities {
  const TextCapabilities({this.servedModelFallback = false, this.usageInStream = true});

  /// The server may answer with another model than the one asked for, so
  /// [TextReply.billedModel] can differ from [TextRequest.model] (Anthropic).
  final bool servedModelFallback;

  /// A stream reports real token counts. False where a server may refuse
  /// to (OpenAI-compatible addresses); callers then estimate.
  final bool usageInStream;
}

/// A company's text models behind one shape. Adapters live in
/// `core/api/providers/<name>_text.dart` and wrap that company's client;
/// `ProviderRegistry.text` picks one for a model id.
abstract interface class TextModelClient {
  ApiProvider get provider;
  TextCapabilities get capabilities;

  /// One whole answer (retried on transient failures by the client).
  Future<TextReply> complete(TextRequest r);

  /// The answer in pieces. [onUsage] gets the token counts each time the
  /// provider reports them (Gemini on every event, others once at the end;
  /// the last call holds the totals) and is not called for a stream that
  /// fails or is cancelled before the provider reports any. Never retried
  /// once text has been yielded.
  Stream<String> stream(TextRequest r, {void Function(TextReply usage)? onUsage});
}
