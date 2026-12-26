import 'package:intl/intl.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/model_catalog.dart';

/// A cost estimate shown before an AI job runs. Always presented with "≈";
/// the exact amount is logged from the API's usage fields when the job ends.
class CostEstimate {
  final int inputTokens;
  final int outputTokens;
  final double costUsd;

  /// The model has no price (an OpenAI-compatible model saved without
  /// one): [costUsd] is 0 but means nothing, and [label] says so.
  final bool unknown;

  const CostEstimate({
    required this.inputTokens,
    required this.outputTokens,
    required this.costUsd,
    this.unknown = false,
  });

  /// "≈ $0.02"; "<$0.01" already says it's an estimate, so no "≈" there
  /// ("≈ <$0.01" read badly and wrapped the Summarize button). "Cost
  /// unknown" for a model without a price, never "$0.00".
  String get label {
    if (unknown) return ApiPricing.costUnknownLabel;
    final cost = ApiPricing.formatCost(costUsd);
    return cost.startsWith('<') ? cost : '≈ $cost';
  }
}

class ApiPricing {
  ApiPricing._();

  // Every price lives in assets/config/models.json (how to edit:
  // assets/config/README.md), read at startup into [modelCatalog].

  /// Rate per minute for a transcription model id not in
  /// [transcriptionPricing] (models.json `unknownSpeechModelPerMinute`).
  static double get transcriptionPerMinute => modelCatalog.unknownSpeechModelPerMinute;

  /// Transcription pricing (per minute of audio), by model id: models.json
  /// `perMinute`.
  static Map<String, double> get transcriptionPricing => modelCatalog.transcriptionPricing;

  /// Text model prices (per 1M tokens, input / output incl. thinking), by
  /// provider: models.json `price`.
  static Map<String, (double input, double output)> get geminiPricing => modelCatalog.tokenPricingFor('gemini');

  /// Announced price changes (models.json `priceChanges`): from the start of
  /// [from] (UTC) on, a request to [id] bills these rates instead of its
  /// table rate. Usage rows keep the cost worked out when they were logged,
  /// so past rows keep the old price. Each model's changes are oldest first;
  /// the latest one that has started applies.
  static List<PriceChange> get priceChanges => modelCatalog.priceChanges;

  /// The clock prices and model end dates are read against (tests set a
  /// date).
  static DateTime Function() now = DateTime.now;

  // OpenRouter sets its prices and they move. Custom OpenRouter models get
  // theirs filled in the custom-model tray from GET /api/v1/models
  // (OpenRouterClient.fetchModelPricing).
  static Map<String, (double input, double output)> get openrouterPricing => modelCatalog.tokenPricingFor('openrouter');
  static Map<String, (double input, double output)> get openaiPricing => modelCatalog.tokenPricingFor('openai');

  /// Claude API direct, including the retired and server-side fallback
  /// models, priced so a rescued request bills at the rate of the model that
  /// answered (see [billingModel]).
  static Map<String, (double input, double output)> get anthropicPricing => modelCatalog.tokenPricingFor('anthropic');

  /// Bedrock global inference endpoints (regional ones cost about 10% more).
  static Map<String, (double input, double output)> get bedrockPricing => modelCatalog.tokenPricingFor('bedrock');

  /// Meta Model API, Standard mode (Muse Ember).
  static Map<String, (double input, double output)> get metaPricing => modelCatalog.tokenPricingFor('meta');

  /// The phone's text models: always 0 (models.json `phoneModels`).
  static Map<String, (double input, double output)> get phonePricing => modelCatalog.tokenPricingFor('local');

  /// True for a model that runs on the phone: nothing is billed, so a cost
  /// line says [freeLabel], never "$0.00" or [costUnknownLabel].
  static bool isFree(String modelId) =>
      AppConstants.phoneModels.any((m) => m.id == AppConstants.menuBaseId(modelId));

  /// What a cost line says for an [isFree] model.
  static const freeLabel = 'Free';

  /// Prompt-cache rates (per 1M tokens): (cache write, cache read), from
  /// models.json `cache`: Claude's 5-minute cache, which holo turns on
  /// ("Save on follow-up questions", [supportsPromptCache]), and the ones
  /// OpenAI (GPT-5.6 and later) and Meta turn on by themselves
  /// (`"automatic": true`, [automaticCacheModels]).
  static Map<String, (double write, double read)> get promptCachePricing => modelCatalog.promptCachePricing;

  /// Models whose provider caches on its own: their replies report cache
  /// tokens without holo asking.
  static Set<String> get automaticCacheModels => modelCatalog.automaticCacheModels;

  /// Claude on Anthropic or Bedrock, where holo can cache the transcript
  /// for follow-up questions. Not a model that caches automatically: there
  /// is nothing for holo to turn on.
  static bool supportsPromptCache(String modelId) =>
      promptCachePricing.containsKey(modelId) && !automaticCacheModels.contains(modelId);

  /// What [written] cache-write and [read] cache-read tokens cost on
  /// [modelId], in USD; 0 when there are none. A model without cache rates
  /// (an OpenRouter model whose reply still reports cached tokens) bills
  /// them at its input rate, as before caching was priced, so a cost is
  /// never under-reported.
  static double calculateCacheCost(String modelId, int written, int read) {
    if (written == 0 && read == 0) return 0;
    final rates = cacheRates(modelId);
    if (rates == null) return calculateChatCost(modelId, written + read, 0);
    return (written * rates.$1 + read * rates.$2) / 1000000;
  }

  /// A cache read's price as a share of [modelId]'s input price (0.05 for
  /// Opus 5.5), or null for a model without cache rates.
  static double? cacheReadShare(String modelId) {
    final cache = cacheRates(modelId);
    final rates = chatRates(modelId);
    if (cache == null || rates == null || rates.$1 <= 0) return null;
    return cache.$2 / rates.$1;
  }

  /// (cache write, cache read) rate per 1M tokens for [modelId] on [at]
  /// (default now): the latest started [priceChanges] entry's, else
  /// [promptCachePricing]'s; null for a model without cache rates.
  static (double write, double read)? cacheRates(String modelId, {DateTime? at}) {
    final base = promptCachePricing[modelId];
    if (base == null) return null;
    final when = at ?? now();
    for (final c in priceChanges.reversed) {
      if (c.id == modelId && !when.isBefore(c.from)) return c.cache ?? base;
    }
    return base;
  }

  static double calculateTranscriptionCost(int audioDurationSeconds, {String? model}) {
    final minutes = audioDurationSeconds / 60.0;
    return minutes * (transcriptionPricing[model == null ? null : AppConstants.menuBaseId(model)] ?? transcriptionPerMinute);
  }

  /// User-added models (Bedrock or OpenRouter), keyed by model id. Sourced
  /// from [CustomModelStore] so background managers resolve their rates too.
  static Map<String, (double input, double output)> get customPricing =>
      CustomModelStore.pricing;

  /// (input, output) rate per 1M tokens for a text model on [at] (default
  /// now, see [priceChanges]), or null when the id is unknown (cost then
  /// reports as 0).
  static (double input, double output)? chatRates(String modelId, {DateTime? at}) {
    // An OpenAI-compatible model's own prices (or none) win over any table:
    // it is billed by the address the user entered.
    if (CustomModelStore.providerOf(modelId) == CustomModel.providerOpenAiCompatible) return customPricing[modelId];
    final when = at ?? now();
    for (final c in priceChanges.reversed) {
      if (c.id == modelId && !when.isBefore(c.from)) return (c.input, c.output);
    }
    return openaiPricing[modelId] ??
        anthropicPricing[modelId] ??
        geminiPricing[modelId] ??
        openrouterPricing[modelId] ??
        bedrockPricing[modelId] ??
        metaPricing[modelId] ??
        phonePricing[modelId] ??
        customPricing[modelId];
  }

  /// The model to price and log an answer under: [served] (the model the
  /// response says answered, e.g. after a server-side fallback) when it is
  /// known and priced, otherwise [requested].
  static String billingModel(String requested, String? served) =>
      served != null && served.isNotEmpty && chatRates(served) != null ? served : requested;

  /// "Cost unknown": what every cost line says for [costUnknown] models
  /// (and their usage rows) instead of "$0.00".
  static const costUnknownLabel = 'Cost unknown';

  /// True for an OpenAI-compatible custom model saved without prices: holo
  /// can't price its requests, so costs show as unknown, never $0.
  static bool costUnknown(String modelId) {
    final m = CustomModelStore.byId(modelId);
    return m != null && m.isOpenAiCompatible && !m.priced;
  }

  /// True for a usage row whose cost holo couldn't work out: logged at $0
  /// for an OpenAI-compatible model (one saved without prices, even if it
  /// has since been deleted or priced).
  static bool rowCostUnknown(String provider, double costUsd) =>
      provider == CustomModel.providerOpenAiCompatible && costUsd <= 0;

  /// True for a saved answer (chat, Ask) or job whose cost is unknown: like
  /// [rowCostUnknown], it was logged at $0 for an OpenAI-compatible model.
  /// Decided from what was saved, not the model's prices now: a reply made
  /// before prices were added keeps "cost unknown", a priced one its cost.
  static bool answerCostUnknown(String? modelId, double? costUsd) =>
      modelId != null &&
      (costUsd ?? 0) <= 0 &&
      (CustomModelStore.byId(modelId)?.isOpenAiCompatible ?? false);

  /// The chat header's cost part: " · $0.03 so far", " · $0.03 + unknown so
  /// far" or " · cost unknown" when some answers couldn't be priced
  /// ([unknown]); '' when nothing was spent.
  static String costSoFarSuffix(double total, {bool unknown = false}) {
    if (unknown) return total > 0 ? ' · ${formatCost(total)} + unknown so far' : ' · cost unknown';
    return total > 0 ? ' · ${formatCost(total)} so far' : '';
  }

  static double calculateChatCost(String modelId, int inputTokens, int outputTokens, {DateTime? at}) {
    final pricing = chatRates(modelId, at: at);
    if (pricing == null) return 0;
    final (inputRate, outputRate) = pricing;
    return (inputTokens * inputRate / 1000000) + (outputTokens * outputRate / 1000000);
  }

  /// Provider id ('openai' / 'anthropic' / 'gemini' / 'openrouter' / 'bedrock' / 'meta' / 'deepgram' /
  /// 'openai_compatible' / 'local')
  /// of a model holo knows: built-ins by their price table or model list,
  /// custom models by the provider they were saved with. Null for anything
  /// else (a deleted custom model, an id from an older build): such an id is
  /// never routed anywhere (ChatService.providerOf).
  static String? knownProvider(String modelId) {
    // First: an OpenAI-compatible model always goes to the address the user
    // entered, whatever its id (one a later model list also uses gets its
    // own id at the next load: CustomModelStore.moveTakenIds).
    final compatible = CustomModelStore.providerOf(modelId);
    if (compatible == CustomModel.providerOpenAiCompatible) return compatible;
    if (openaiPricing.containsKey(modelId)) return 'openai';
    if (anthropicPricing.containsKey(modelId)) return 'anthropic';
    if (geminiPricing.containsKey(modelId)) return 'gemini';
    if (openrouterPricing.containsKey(modelId)) return 'openrouter';
    if (bedrockPricing.containsKey(modelId)) return 'bedrock';
    if (metaPricing.containsKey(modelId)) return 'meta';
    if (phonePricing.containsKey(modelId)) return 'local';
    final custom = CustomModelStore.providerOf(modelId);
    if (custom != null) return custom;
    if (modelId == AppConstants.transcriptionModelMuse) return 'meta';
    if (modelId == AppConstants.transcriptionModelDeepgram) return 'deepgram';
    for (final m in [...AppConstants.availableModels, ...AppConstants.transcriptionModels, ...AppConstants.phoneModels]) {
      if (m.id == AppConstants.menuBaseId(modelId)) return m.provider;
    }
    return null;
  }

  /// [knownProvider], else a best guess for labels and usage logs only
  /// ('gemini-…' → 'gemini', else 'openai'). Never use it to route a
  /// request: an unknown id must not be sent (ChatService.providerOf).
  static String getProvider(String modelId) =>
      knownProvider(modelId) ?? (modelId.startsWith('gemini-') ? 'gemini' : 'openai');

  /// Money: "$0.00" for nothing, "<$0.01" under a cent,
  /// else two decimals with en-US grouping ("$0.39", "$86,398.95"). Callers
  /// add their own words ("$0.39 spent", "≈ $0.02" for estimates).
  static String formatCost(double usd) {
    if (usd <= 0) return '\$0.00';
    if (usd < 0.01) return '<\$0.01';
    return '\$${_money.format(usd)}';
  }

  static final _money = NumberFormat('#,##0.00', 'en_US');

  /// A price per 1M tokens: [formatCost]'s money style, with a third
  /// decimal only when the price has one ("\$5.40", "\$0.075"; never
  /// "\$0.08" for 0.075). Under a tenth of a cent: "<\$0.001", not "\$0.00".
  static String formatRate(double usd) => usd > 0 && usd < 0.0005 ? '<\$0.001' : '\$${_rate.format(usd)}';

  static final _rate = NumberFormat('#,##0.00#', 'en_US');

  // ---------------------------------------------------------------------------
  // Estimates (shown before a job runs)

  /// Rough tokens for a run of text: ~4 characters per token.
  static int estimateTokens(String text) => (text.length / 4).round();

  /// Fixed overhead a summary request carries beyond the transcript: the
  /// instructions, the output contract and the speaker list.
  static int get summaryPromptOverheadTokens => _estimate('summaryPromptOverheadTokens');

  /// Baseline length of a Standard summary; presets scale it.
  static int get summaryBaseOutputTokens => _estimate('summaryBaseOutputTokens');

  /// A models.json `costEstimates` token count.
  static int _estimate(String key) => modelCatalog.costEstimates[key] ?? 0;

  /// Cost of summarizing a transcript of [transcriptChars] characters with
  /// [modelId]. [outputFactor] is the preset's length multiplier (Standard 1,
  /// Brief 0.7, Detailed 1.5, Meeting minutes 1.25); [promptChars] is the
  /// length of the user's instructions, if any.
  static CostEstimate estimateSummaryCost({
    required String modelId,
    required int transcriptChars,
    double outputFactor = 1,
    int promptChars = 0,
  }) {
    final inputTokens =
        (transcriptChars / 4).round() + (promptChars / 4).round() + summaryPromptOverheadTokens;
    final outputTokens = (summaryBaseOutputTokens * outputFactor).round();
    return CostEstimate(
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      costUsd: calculateChatCost(modelId, inputTokens, outputTokens),
      unknown: costUnknown(modelId),
    );
  }

  /// Tagging reads at most the first 2,000 characters of a transcript (see
  /// `TagService`) plus the instructions and tag list; it writes a short JSON
  /// array.
  static int get tagInputTokens => _estimate('tagInputTokens');
  static int get tagOutputTokens => _estimate('tagOutputTokens');

  /// Cost of tagging one recording with [modelId].
  static CostEstimate estimateTagCost(String modelId) => CostEstimate(
        inputTokens: tagInputTokens,
        outputTokens: tagOutputTokens,
        costUsd: calculateChatCost(modelId, tagInputTokens, tagOutputTokens),
        unknown: costUnknown(modelId),
      );

  /// Cost of re-tagging [recordingCount] transcribed recordings. When past
  /// tagging logs exist, [averagePastCostUsd] (mean cost per `tagging` usage
  /// row) is the better predictor and is used instead of the token estimate.
  static CostEstimate estimateRetagCost({
    required String modelId,
    required int recordingCount,
    double? averagePastCostUsd,
  }) {
    final perRecording = estimateTagCost(modelId);
    final unit = (averagePastCostUsd != null && averagePastCostUsd > 0)
        ? averagePastCostUsd
        : perRecording.costUsd;
    return CostEstimate(
      inputTokens: perRecording.inputTokens * recordingCount,
      outputTokens: perRecording.outputTokens * recordingCount,
      costUsd: unit * recordingCount,
      unknown: perRecording.unknown,
    );
  }

  // ---------------------------------------------------------------------------
  // Per-hour figures for model menus

  /// What an hour of audio roughly costs through [modelId]: the per-minute
  /// rate × 60 for transcription models; for text models, one summary of an
  /// hour-long recording (models.json `hourSummaryInputTokens` and
  /// `hourSummaryOutputTokens`). Null when the id has no known rate.
  static double? costPerHour(String modelId) {
    final perMinute = transcriptionPricing[modelId];
    if (perMinute != null) return perMinute * 60;
    final rates = chatRates(modelId);
    if (rates == null) return null;
    final (input, output) = rates;
    return (_estimate('hourSummaryInputTokens') * input + _estimate('hourSummaryOutputTokens') * output) / 1000000;
  }

  /// "$0.36/hr", "<1¢/hr", [freeLabel] on the phone, or "" when the rate
  /// is unknown.
  static String formatCostPerHour(String modelId) {
    if (isFree(modelId)) return freeLabel;
    final perHour = costPerHour(modelId);
    if (perHour == null) return '';
    if (perHour < 0.01) return '<1¢/hr';
    return '\$${perHour.toStringAsFixed(2)}/hr';
  }
}
