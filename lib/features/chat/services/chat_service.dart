import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/core/utils/script_hint.dart';

/// One non-streamed answer. [billedModel] is the model to price and log it
/// under: the requested one, or (Anthropic) the fallback model that answered.
typedef ChatReply = TextReply;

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
  }) =>
      systemPromptParts(transcriptContext, summary: summary, citations: citations, question: question).text;

  /// [systemPrompt] and its [stable] start: the characters up to the end of
  /// the transcript, the same for every question on the recording (only the
  /// answer-language line after it changes), so follow-up questions can
  /// read them from a prompt cache. 0 for the neutral prompt.
  static ({String text, int stable}) systemPromptParts(
    String transcriptContext, {
    String? summary,
    bool citations = false,
    String question = '',
  }) {
    if (transcriptContext.isEmpty) {
      return (text: 'You are a helpful assistant. Follow the user\'s instructions exactly.', stable: 0);
    }
    final b = StringBuffer(_chatInstructions);
    if (citations) b.write('\n$_citationInstructions');
    if (summary != null && summary.trim().isNotEmpty) {
      b.write('\n\nSummary:\n${summary.trim()}');
    }
    b.write('\n\nTranscript:\n$transcriptContext');
    final stable = b.length;
    b.write('\n\n${answerLanguageRule(question)}');
    return (text: b.toString(), stable: stable);
  }

  /// The provider a model id routes to; null for an id holo doesn't know
  /// (it is never sent). See [ProviderRegistry.providerOf].
  static ApiProvider? providerOf(String model) => ProviderRegistry.providerOf(model);

  /// Whether [keys] hold the key a request to [model] needs (its provider's,
  /// or an OpenAI-compatible model's own). False for an unknown model.
  static bool hasKeyFor(String model, ProviderKeys keys) => ProviderRegistry.hasKeyFor(model, keys);

  /// "Test connection" in the custom-model tray: one tiny request to [model]
  /// at [baseUrl] with [apiKey] (the model isn't saved yet). Throws the
  /// client's exception; `OpenAICompatibleClient.describeTestFailure` words
  /// it. Not logged in usage.
  Future<void> testCompatible(String baseUrl, String apiKey, String model) =>
      OpenAICompatibleClient(baseUrl: baseUrl, apiKey: apiKey).testConnection(model);

  /// One answer. Pass [keys] (`settings.providerKeys` / `loadProviderKeys()`).
  /// Throws [MissingKeyException] when the model's key isn't saved and
  /// [ModelNotAvailableException] when holo doesn't know the model (see
  /// [ProviderRegistry.text]).
  Future<ChatReply> sendMessage(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? summary,
    bool citations = false,
  }) async {
    final prompt = systemPrompt(transcriptContext, summary: summary, citations: citations, question: message);

    final messages = [
      ...history,
      {'role': 'user', 'content': message},
    ];

    return ProviderRegistry.text(model, keys).complete(TextRequest(model: model, system: prompt, messages: messages));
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
    final client = ProviderRegistry.textOn(provider, keys);
    await client.complete(TextRequest(
      model: model,
      system: systemPrompt(''),
      messages: const [
        {'role': 'user', 'content': 'Reply with OK'},
      ],
      maxTokens: checkMaxTokens,
    ));
  }

  /// Streams one answer. [onUsage] gets the token counts (each time the
  /// provider reports them; the last call holds the totals);
  /// [onBilledModel] the model to price them under, from a provider whose
  /// server may answer with another model (Anthropic, after a server-side
  /// fallback). [system] replaces the whole system prompt (Ask across
  /// recordings builds its own); [transcriptContext], [summary] and
  /// [citations] are then unused. A missing key or unknown model throws
  /// from this call itself, before any stream exists.
  ///
  /// [cache] ("Save on follow-up questions") caches the prompt's stable
  /// start on a model [ApiPricing.supportsPromptCache] lists (Claude); for
  /// any other model it does nothing. With [system], [systemStable] says
  /// how many of its characters are stable. [onCacheUsage] gets the
  /// answer's cache tokens (written, read), reported just before
  /// [onUsage].
  Stream<String> sendMessageStream(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? summary,
    bool citations = false,
    String? system,
    void Function(int inputTokens, int outputTokens)? onUsage,
    void Function(String model)? onBilledModel,
    bool cache = false,
    int systemStable = 0,
    void Function(int written, int read)? onCacheUsage,
  }) {
    final parts = system != null
        ? (text: system, stable: systemStable)
        : systemPromptParts(transcriptContext, summary: summary, citations: citations, question: message);
    final prompt = parts.text;
    final caching = cache && parts.stable > 0 && ApiPricing.supportsPromptCache(model);

    final messages = [
      ...history,
      {'role': 'user', 'content': message},
    ];

    final client = ProviderRegistry.text(model, keys);
    final reportsServedModel = client.capabilities.servedModelFallback;
    return client.stream(
      TextRequest(
        model: model,
        system: prompt,
        messages: messages,
        cache: caching ? PromptCache(prefixLength: parts.stable, onTokens: onCacheUsage) : null,
      ),
      onUsage: onUsage == null && onBilledModel == null
          ? null
          : (usage) {
              if (reportsServedModel) onBilledModel?.call(usage.billedModel);
              onUsage?.call(usage.inputTokens, usage.outputTokens);
            },
    );
  }
}
