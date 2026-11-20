import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/api/openrouter_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/core/utils/script_hint.dart';

/// One non-streamed answer. [billedModel] is the model to price and log it
/// under: the requested one, or (Anthropic) the fallback model that answered.
typedef ChatReply = ({String text, int inputTokens, int outputTokens, String billedModel});

/// Pulls `[#12]`-style citations out of a chat answer. The transcript the
/// model sees carries one handle per line (`[#12 3:59] Ben: …`, see
/// `TranscriptContext.citable`), and the system prompt asks it to cite the
/// lines it used. Handles are resolved to segment database ids by the caller.
class CitationParser {
  CitationParser._();

  /// `[#12]`, `[#12, #13]`, `[#12][#13]`, `[#12, 13]`, `(#12)`, `[12]`,
  /// `[#12 3:59]` (a model echoing the full handle). Inside parentheses the
  /// `#` is required so ordinary "(2024)" or "(3)" text is left alone.
  static final _citation = RegExp(
    r'\[\s*#?\d+(?:\s+\d+:\d{2}(?::\d{2})?)?(?:\s*,\s*#?\d+(?:\s+\d+:\d{2}(?::\d{2})?)?)*\s*\]'
    r'|\(\s*#\d+(?:\s+\d+:\d{2}(?::\d{2})?)?(?:\s*,\s*#?\d+(?:\s+\d+:\d{2}(?::\d{2})?)?)*\s*\)',
  );
  static final _number = RegExp(r'#?(\d+)');
  /// A space (or ideographic space) left before punctuation once a marker is
  /// gone: "3万美元 [#4]。" → "3万美元。", "tight [#1]." → "tight.".
  static final _spaceBeforePunct = RegExp(r'[ \u3000]+([.,;:!?。，、！？；：）」』])');
  static final _doubleSpace = RegExp(r' {2,}');

  /// Handles in order of first mention, de-duplicated, capped at [max].
  static List<int> handles(String text, {int max = 3}) {
    final seen = <int>{};
    final result = <int>[];
    for (final m in _citation.allMatches(text)) {
      final inner = m.group(0)!;
      // Skip timestamps inside a handle: "[#12 3:59]" → only 12.
      final body = inner.replaceAll(RegExp(r'\d+:\d{2}(?::\d{2})?'), '');
      for (final n in _number.allMatches(body)) {
        final value = int.tryParse(n.group(1)!);
        if (value == null || value <= 0) continue;
        if (seen.add(value)) result.add(value);
      }
    }
    return result.length > max ? result.sublist(0, max) : result;
  }

  /// The answer with every citation marker removed and spacing tidied.
  static String strip(String text) {
    var out = text.replaceAll(_citation, '');
    out = out.replaceAllMapped(_spaceBeforePunct, (m) => m.group(1)!);
    out = out.replaceAll(_doubleSpace, ' ');
    // Collapse a line that was only citations.
    out = out.replaceAll(RegExp(r'\n[ \t]*\n[ \t]*\n+'), '\n\n');
    return out.trim();
  }

  /// Both at once, for the finished answer.
  static ({String text, List<int> handles}) parse(String text, {int max = 3}) =>
      (text: strip(text), handles: handles(text, max: max));
}

class ChatService {
  /// Base instructions for a question about one recording.
  static const _chatInstructions =
      'You are a helpful assistant answering questions about one recorded conversation. '
      'Answer only from the transcript (and summary, when given) below; if the answer is not there, say so. '
      'Refer to speakers by the names used in the transcript. '
      'A speaker written as "Speaker B" or "Unknown speaker" has not been named: write them exactly that way, '
      'never as a bare letter, and do not give them a name, even one mentioned in the conversation.';

  /// Asks the model to cite the lines it used, in the form the parser reads.
  static const _citationInstructions =
      'Each transcript line starts with a handle like [#12 3:59]. After a sentence that relies on a line, '
      'cite that line as [#12] (the number only, in square brackets). Cite at most three lines per answer, '
      'and only lines that exist. Do not cite the summary.';

  /// Builds the system prompt. [transcriptContext] is the transcript text
  /// (plain or with handles); [summary] is the recording's summary, if any;
  /// [citations] adds the citing instructions (only when the context carries
  /// handles). An empty context yields a neutral prompt, which is what the
  /// summary and tag services want: they put everything in the message.
  /// The answer-language rule ([answerLanguageRule] for [question]) is the
  /// LAST line, after the summary and transcript, so a summary in another
  /// language (Settings › Summary language) can't pull the answer into it.
  static String systemPrompt(
    String transcriptContext, {
    String? summary,
    bool citations = false,
    String question = '',
  }) {
    if (transcriptContext.isEmpty) {
      return 'You are a helpful assistant. Follow the user\'s instructions exactly.';
    }
    final b = StringBuffer(_chatInstructions);
    if (citations) b.write('\n$_citationInstructions');
    if (summary != null && summary.trim().isNotEmpty) {
      b.write('\n\nSummary:\n${summary.trim()}');
    }
    b.write('\n\nTranscript:\n$transcriptContext');
    b.write('\n\n${answerLanguageRule(question)}');
    return b.toString();
  }

  /// The provider a model id routes to (built-ins and custom models by
  /// `ApiPricing.knownProvider`; a known `anthropic.` id is Bedrock). Null
  /// for an id holo doesn't know (a deleted custom model): it is never sent,
  /// least of all to a provider the user didn't choose.
  static ApiProvider? providerOf(String model) {
    final known = ApiProvider.fromId(ApiPricing.knownProvider(model));
    if (known == null) return null;
    // An OpenAI-compatible model goes to its own address, whatever its id.
    if (known == ApiProvider.openaiCompatible) return known;
    return model.contains('anthropic.') ? ApiProvider.bedrock : known;
  }

  /// Whether [keys] hold the key a request to [model] needs (its provider's,
  /// or an OpenAI-compatible model's own). False for an unknown model.
  static bool hasKeyFor(String model, ProviderKeys keys) {
    final p = providerOf(model);
    return p != null && keys.hasForModel(model, p);
  }

  /// The client for the OpenAI-compatible custom model [model], at the base
  /// URL it was saved with.
  static OpenAICompatibleClient _compatible(String model, String key) {
    final baseUrl = CustomModelStore.byId(model)?.baseUrl;
    if (baseUrl == null) throw ModelNotAvailableException(model);
    return OpenAICompatibleClient(baseUrl: baseUrl, apiKey: key);
  }

  /// "Test connection" in the custom-model tray: one tiny request to [model]
  /// at [baseUrl] with [apiKey] (the model isn't saved yet). Throws the
  /// client's exception; `OpenAICompatibleClient.describeTestFailure` words
  /// it. Not logged in usage.
  Future<void> testCompatible(String baseUrl, String apiKey, String model) =>
      OpenAICompatibleClient(baseUrl: baseUrl, apiKey: apiKey).testConnection(model);

  /// [keys] with the legacy per-key parameters folded in, and the key the
  /// model needs — or [MissingKeyException] when it isn't saved, or
  /// [ModelNotAvailableException] when holo doesn't know the model.
  static (ApiProvider, String, ProviderKeys) _route(
    String model,
    ProviderKeys? keys, {
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
  }) {
    final merged = (keys ?? ProviderKeys.none)
        .merge(openai: openaiKey, bedrock: bedrockApiKey, bedrockRegion: bedrockRegion);
    final provider = providerOf(model);
    if (provider == null) throw ModelNotAvailableException(model);
    final key = merged.forModel(model, provider);
    if (key == null) throw MissingKeyException.forModel(model, provider);
    return (provider, key, merged);
  }

  /// One answer. Pass [keys] (`settings.providerKeys` / `loadProviderKeys()`);
  /// the `openaiKey` / `bedrockApiKey` / `bedrockRegion` parameters are the
  /// pre-Gemini form and still work for those two providers.
  Future<ChatReply> sendMessage(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    String? summary,
    bool citations = false,
  }) async {
    final prompt = systemPrompt(transcriptContext, summary: summary, citations: citations, question: message);

    final messages = [
      ...history,
      {'role': 'user', 'content': message},
    ];

    final (provider, key, merged) = _route(model, keys,
        openaiKey: openaiKey, bedrockApiKey: bedrockApiKey, bedrockRegion: bedrockRegion);
    switch (provider) {
      case ApiProvider.bedrock:
        final client = BedrockClient(apiKey: key, region: merged.bedrockRegion ?? ApiConfig.defaultBedrockRegion);
        return _billedAs(model, client.invokeModel(model, messages, systemPrompt: prompt));
      case ApiProvider.anthropic:
        return AnthropicClient(apiKey: key).createMessage(messages, model: model, systemPrompt: prompt);
      case ApiProvider.gemini:
        return _billedAs(model, GeminiClient(apiKey: key).generateContent(messages, model: model, systemPrompt: prompt));
      case ApiProvider.openrouter:
        return _billedAs(model, OpenRouterClient(apiKey: key).chatCompletion(messages, model: model, systemPrompt: prompt));
      case ApiProvider.openaiCompatible:
        return _billedAs(model, _compatible(model, key).chatCompletion(messages, model: model, systemPrompt: prompt));
      case ApiProvider.openai:
      case ApiProvider.meta:
      case ApiProvider.deepgram:
        return _billedAs(model, OpenAIClient(apiKey: key).chatCompletion(messages, model: model, systemPrompt: prompt));
    }
  }

  /// Output cap for [checkModel]. Not tiny: an always-thinking model (Opus
  /// 5.5) spends tokens on reasoning first, and a reply cut off before any
  /// text is a "No text content" error. The answer itself is "OK", so the
  /// real cost stays a fraction of a cent.
  static const checkMaxTokens = 512;

  /// One tiny request ("Reply with OK", neutral system prompt) to [model] on
  /// [provider] — the custom-model tray's test on save. The provider is
  /// explicit because the model isn't in the custom registry yet, so
  /// [providerOf] can't route it. Throws [MissingKeyException] when that
  /// provider's key isn't saved, else whatever the client throws. Not logged
  /// in usage.
  Future<void> checkModel(String model, ApiProvider provider, ProviderKeys keys) async {
    final key = keys[provider];
    if (key == null) throw MissingKeyException(provider);
    final prompt = systemPrompt('');
    const messages = [
      {'role': 'user', 'content': 'Reply with OK'},
    ];
    switch (provider) {
      case ApiProvider.bedrock:
        await BedrockClient(apiKey: key, region: keys.bedrockRegion ?? ApiConfig.defaultBedrockRegion)
            .invokeModel(model, messages, systemPrompt: prompt, maxTokens: checkMaxTokens);
      case ApiProvider.openrouter:
        await OpenRouterClient(apiKey: key)
            .chatCompletion(messages, model: model, systemPrompt: prompt, maxTokens: checkMaxTokens);
      case ApiProvider.openaiCompatible:
        throw ArgumentError('OpenAI-compatible models are checked with testCompatible');
      case ApiProvider.openai:
      case ApiProvider.anthropic:
      case ApiProvider.gemini:
      case ApiProvider.meta:
      case ApiProvider.deepgram:
        throw ArgumentError('Custom models are Bedrock, OpenRouter or OpenAI-compatible, not ${provider.id}');
    }
  }

  static Future<ChatReply> _billedAs(
    String model,
    Future<({String text, int inputTokens, int outputTokens})> reply,
  ) async {
    final r = await reply;
    return (text: r.text, inputTokens: r.inputTokens, outputTokens: r.outputTokens, billedModel: model);
  }

  /// Streams one answer. [onUsage] gets the token counts once at the end;
  /// [onBilledModel] the model to price them under, when it differs from
  /// [model] (Anthropic, after a server-side fallback answered). [system]
  /// replaces the whole system prompt (Ask across recordings builds its own);
  /// [transcriptContext], [summary] and [citations] are then unused.
  Stream<String> sendMessageStream(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    String? summary,
    bool citations = false,
    String? system,
    void Function(int inputTokens, int outputTokens)? onUsage,
    void Function(String model)? onBilledModel,
  }) {
    final prompt = system ?? systemPrompt(transcriptContext, summary: summary, citations: citations, question: message);

    final messages = [
      ...history,
      {'role': 'user', 'content': message},
    ];

    final (provider, key, merged) = _route(model, keys,
        openaiKey: openaiKey, bedrockApiKey: bedrockApiKey, bedrockRegion: bedrockRegion);
    switch (provider) {
      case ApiProvider.bedrock:
        return _streamBedrock(
          messages,
          model: model,
          systemPrompt: prompt,
          apiKey: key,
          region: merged.bedrockRegion ?? ApiConfig.defaultBedrockRegion,
          onUsage: onUsage,
        );
      case ApiProvider.anthropic:
        return AnthropicClient(apiKey: key).createMessageStream(
          messages,
          model: model,
          systemPrompt: prompt,
          onUsage: onUsage,
          onBilledModel: onBilledModel,
        );
      case ApiProvider.gemini:
        return GeminiClient(apiKey: key).generateContentStream(
          messages,
          model: model,
          systemPrompt: prompt,
          onUsage: onUsage,
        );
      case ApiProvider.openrouter:
        return OpenRouterClient(apiKey: key).chatCompletionStream(
          messages,
          model: model,
          systemPrompt: prompt,
          onUsage: onUsage,
        );
      case ApiProvider.openaiCompatible:
        return _compatible(model, key).chatCompletionStream(
          messages,
          model: model,
          systemPrompt: prompt,
          onUsage: onUsage,
        );
      case ApiProvider.openai:
      case ApiProvider.meta:
      case ApiProvider.deepgram:
        return OpenAIClient(apiKey: key).chatCompletionStream(
          messages,
          model: model,
          systemPrompt: prompt,
          onUsage: onUsage,
        );
    }
  }

  Stream<String> _streamBedrock(
    List<Map<String, String>> messages, {
    required String model,
    required String systemPrompt,
    required String apiKey,
    required String region,
    void Function(int inputTokens, int outputTokens)? onUsage,
  }) async* {
    final client = BedrockClient(apiKey: apiKey, region: region);

    var yieldedText = false;
    try {
      await for (final text in client.invokeModelStream(
        model,
        messages,
        systemPrompt: systemPrompt,
        onUsage: onUsage,
      )) {
        yieldedText = true;
        yield text;
      }
      return;
    } catch (_) {
      // Once text has reached the UI, restarting would duplicate output.
      // Before that, the non-streaming endpoint (which retries) is a safe
      // fallback.
      if (yieldedText) rethrow;
    }

    // Fallback: non-streaming Converse, then simulate streaming by yielding
    // words incrementally for smooth UX.
    final result = await client.invokeModel(
      model,
      messages,
      systemPrompt: systemPrompt,
    );
    onUsage?.call(result.inputTokens, result.outputTokens);

    // Yield in word-sized chunks for visual streaming effect
    final words = result.text.split(' ');
    for (int i = 0; i < words.length; i++) {
      yield i == 0 ? words[i] : ' ${words[i]}';
      if (i % 5 == 4) {
        await Future.delayed(const Duration(milliseconds: 10));
      }
    }
  }
}
