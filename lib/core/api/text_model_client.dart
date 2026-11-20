import 'package:holo/core/config/api_provider.dart';

/// One text request: [messages] are OpenAI-style `{'role', 'content'}` turns
/// (`user` / `assistant`), [system] the system prompt.
class TextRequest {
  const TextRequest({required this.model, required this.messages, this.system, this.maxTokens});

  final String model;
  final String? system;
  final List<Map<String, String>> messages;

  /// Output cap; null = the client's own default. Anthropic and Gemini have
  /// no cap parameter and always use theirs.
  final int? maxTokens;
}

/// One answer, or (as `usage` in [TextModelClient.stream]) the token counts
/// so far with an empty [text]. [billedModel] is the model to price and log
/// it under: the requested one, or (Anthropic) the fallback that answered.
typedef TextReply = ({String text, int inputTokens, int outputTokens, String billedModel});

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
