import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:intl/intl.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/utils/constants.dart';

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

  // OpenAI transcription pricing (per minute of audio). Also the fallback rate
  // for any transcription model id not listed in [transcriptionPricing].
  static const double transcriptionPerMinute = 0.006; // gpt-4o-transcribe

  // Transcription pricing (per minute of audio), by model id.
  static const Map<String, double> transcriptionPricing = {
    AppConstants.transcriptionModel: 0.006,
    AppConstants.transcriptionModelDiarize: 0.006,
    // Meta charges $3.00 per 1000 audio-minutes.
    AppConstants.transcriptionModelMuse: 0.003,
    // Deepgram Nova-3 Multilingual, pay as you go; speaker labels included
    // for recorded audio. Verified 2026-11-20 on deepgram.com/pricing.
    AppConstants.transcriptionModelDeepgram: 0.0052,
    // Gemini 3.5 Transcribe bills tokens: 25 audio tokens/s at $2.00 per 1M
    // in, ≈ 175 text tokens/min at $12.00 per 1M out → $0.0051 per minute
    // (Google's own estimate: ~$0.005/min). Verified 2026-11-07 on
    // aistudio.google.com/docs/pricing.
    AppConstants.transcriptionModelGemini: geminiTranscriptionPerMinute,
  };

  static const double geminiTranscriptionPerMinute = (25 * 60 * 2.00 + 175 * 12.00) / 1000000;

  // Google Gemini pricing (per 1M tokens, text in / out incl. thinking, paid
  // tier). Verified 2026-11-07 on aistudio.google.com/docs/pricing; Carbon
  // and Hydrogen 2026-11-13. Announced rises are in [priceChanges].
  static const Map<String, (double input, double output)> geminiPricing = {
    AppConstants.geminiCarbon: (2.00, 10.00),
    AppConstants.geminiPro: (2.00, 10.00),
    AppConstants.geminiHydrogen: (1.50, 7.50),
    AppConstants.geminiFlash: (0.75, 3.75),
    AppConstants.geminiFlashLite: (0.30, 2.50),
    // Text rate; audio input is $0.50 (holo sends it text only). 2026-11-16.
    AppConstants.geminiFlashLite31: (0.25, 1.50),
  };

  /// Announced price changes: from the start of [from] (UTC) on, a request to
  /// [id] bills these rates instead of its table rate. Usage rows keep the
  /// cost worked out when they were logged, so past rows keep the old price.
  /// List a model's changes oldest first; the latest one that has started
  /// applies.
  static final List<({String id, DateTime from, double input, double output})> priceChanges = [
    (id: AppConstants.geminiCarbon, from: DateTime.utc(2026, 12, 1), input: 4.00, output: 20.00),
    (id: AppConstants.geminiPro, from: DateTime.utc(2026, 12, 1), input: 4.00, output: 20.00),
    (id: AppConstants.geminiFlash, from: DateTime.utc(2027, 1, 1), input: 1.50, output: 7.50),
  ];

  /// The clock prices are read against (tests set a date).
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  // OpenRouter built-ins (per 1M tokens). OpenRouter sets these and they
  // move. Custom OpenRouter models get theirs filled in the custom-model
  // tray from GET /api/v1/models (OpenRouterClient.fetchModelPricing).
  // Verified 2026-11-16 against GET openrouter.ai/api/v1/models. The last two are retired built-ins
  // (AppConstants.retiredModels), kept for a request still on them.
  static const Map<String, (double input, double output)> openrouterPricing = {
    AppConstants.openRouterMistralLarge: (0.70, 2.10),
    AppConstants.openRouterDeepSeek: (0.15, 0.60),
    AppConstants.openRouterMuseEmber: (0.10, 0.50),
    'deepseek/deepseek-v4.1-flash': (0.14, 0.42),
    'meta-llama/llama-4-maverick': (0.35, 1.00),
  };

  // OpenAI chat pricing (per 1M tokens)
  static const Map<String, (double input, double output)> openaiPricing = {
    // Verified 2026-11-06 on developers.openai.com.
    // Note: prompts over 272K input tokens bill at 2x input / 1.5x output for
    // the whole request — not modelled here, so very long chats under-report.
    'gpt-6-astra': (10.00, 50.00),
    'gpt-6.1-sol': (2.00, 10.00),
    'gpt-6.1-terra': (1.00, 5.00),
    'gpt-6-luna': (0.10, 0.50),
  };

  // Anthropic (Claude API direct) pricing (per 1M tokens). Verified
  // 2026-11-07 against Anthropic's model list (first-party rates). Not
  // modelled: Haiku 5.5 bills $0.50/$2.50 above 100K
  // prompt tokens. Fable 5.2 verified 2026-11-13. Fable 5.1 is retired
  // (AppConstants.retiredModels), kept for a request still on it. The last
  // three are server-side fallback targets: never
  // offered in a picker, only priced so a rescued request bills at the rate
  // of the model that answered (see [billingModel]).
  static const Map<String, (double input, double output)> anthropicPricing = {
    AppConstants.anthropicFable: (8.00, 40.00),
    'claude-fable-5-1': (10.00, 50.00),
    AppConstants.anthropicOpus: (4.00, 20.00),
    AppConstants.anthropicSonnet: (2.00, 10.00),
    AppConstants.anthropicHaiku: (0.10, 0.50),
    'claude-opus-5': (5.00, 25.00),
    'claude-opus-4-8': (5.00, 25.00),
    'claude-sonnet-5': (2.00, 10.00),
  };

  // Bedrock pricing (per 1M tokens), global inference endpoints.
  // Regional (non-global) endpoints carry a ~10% premium over these.
  // Verified 2026-11-06 against AWS pricing data.
  static const Map<String, (double input, double output)> bedrockPricing = {
    // Fable 5.2 verified 2026-11-16 against the AWS Price List API
    // (ap-southeast-1, global). 5.1 is retired, kept for a request still on it.
    AppConstants.bedrockFable: (8.00, 40.00),
    'global.anthropic.claude-fable-5-1': (10.00, 50.00),
    'global.anthropic.claude-opus-5-5': (4.00, 20.00),
    'global.anthropic.claude-sonnet-5-5': (2.00, 10.00),
    // Bills $0.50/$2.50 above 100K prompt tokens — not modelled here.
    'global.anthropic.claude-haiku-5-5': (0.10, 0.50),
  };

  /// Prompt-cache rates (per 1M tokens): (5-minute cache write, cache read)
  /// for the Claude models holo caches with ("Save on follow-up questions"),
  /// and the server-side fallbacks that can answer for them. A model listed
  /// here is one holo turns caching on for ([supportsPromptCache]). Writes
  /// are 1.25x input on every model; reads are 0.025x (Fable 5.2 / 5.1),
  /// 0.05x (Opus 5.5, Sonnet 5.5) or 0.1x (the rest). Verified 2026-11-21 on
  /// platform.claude.com/docs/en/about-claude/pricing and, for Bedrock's
  /// global endpoints (same rates), the AWS Price List API
  /// (AmazonBedrockFoundationModels, ap-southeast-1). Not modelled: Haiku
  /// 5.5's $0.625 / $0.05 above 100K prompt tokens, as for its base rates.
  static const Map<String, (double write, double read)> promptCachePricing = {
    AppConstants.anthropicFable: (10.00, 0.20),
    'claude-fable-5-1': (12.50, 0.25),
    AppConstants.anthropicOpus: (5.00, 0.20),
    AppConstants.anthropicSonnet: (2.50, 0.10),
    AppConstants.anthropicHaiku: (0.125, 0.01),
    'claude-opus-5': (6.25, 0.50),
    'claude-opus-4-8': (6.25, 0.50),
    'claude-sonnet-5': (2.50, 0.20),
    AppConstants.bedrockFable: (10.00, 0.20),
    'global.anthropic.claude-fable-5-1': (12.50, 0.25),
    'global.anthropic.claude-opus-5-5': (5.00, 0.20),
    'global.anthropic.claude-sonnet-5-5': (2.50, 0.10),
    'global.anthropic.claude-haiku-5-5': (0.125, 0.01),
  };

  /// Claude on Anthropic or Bedrock, where holo can cache the transcript
  /// for follow-up questions.
  static bool supportsPromptCache(String modelId) => promptCachePricing.containsKey(modelId);

  /// What [written] cache-write and [read] cache-read tokens cost on
  /// [modelId], in USD; 0 when there are none or the model has no cache rates.
  static double calculateCacheCost(String modelId, int written, int read) {
    if (written == 0 && read == 0) return 0;
    final rates = promptCachePricing[modelId];
    if (rates == null) return 0;
    return (written * rates.$1 + read * rates.$2) / 1000000;
  }

  /// A cache read's price as a share of [modelId]'s input price (0.05 for
  /// Opus 5.5), or null for a model without cache rates.
  static double? cacheReadShare(String modelId) {
    final cache = promptCachePricing[modelId];
    final rates = chatRates(modelId);
    if (cache == null || rates == null || rates.$1 <= 0) return null;
    return cache.$2 / rates.$1;
  }

  static double calculateTranscriptionCost(int audioDurationSeconds, {String? model}) {
    final minutes = audioDurationSeconds / 60.0;
    return minutes * (transcriptionPricing[model] ?? transcriptionPerMinute);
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
  /// 'openai_compatible')
  /// of a model holo knows: built-ins by their price table or model list,
  /// custom models by the provider they were saved with. Null for anything
  /// else (a deleted custom model, an id from an older build): such an id is
  /// never routed anywhere (ChatService.providerOf).
  static String? knownProvider(String modelId) {
    // First: an OpenAI-compatible model the user saved under an id that a
    // later model list also uses still goes to the address they entered.
    final compatible = CustomModelStore.providerOf(modelId);
    if (compatible == CustomModel.providerOpenAiCompatible) return compatible;
    if (openaiPricing.containsKey(modelId)) return 'openai';
    if (anthropicPricing.containsKey(modelId)) return 'anthropic';
    if (geminiPricing.containsKey(modelId)) return 'gemini';
    if (openrouterPricing.containsKey(modelId)) return 'openrouter';
    if (bedrockPricing.containsKey(modelId)) return 'bedrock';
    final custom = CustomModelStore.providerOf(modelId);
    if (custom != null) return custom;
    if (modelId == AppConstants.transcriptionModelMuse) return 'meta';
    if (modelId == AppConstants.transcriptionModelDeepgram) return 'deepgram';
    for (final m in [...AppConstants.availableModels, ...AppConstants.transcriptionModels]) {
      if (m.id == modelId) return m.provider;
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
  static const int summaryPromptOverheadTokens = 600;

  /// Baseline length of a Standard summary; presets scale it.
  static const int summaryBaseOutputTokens = 700;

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
  static const int tagInputTokens = 650;
  static const int tagOutputTokens = 25;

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
  /// hour-long recording (≈ 12,000 tokens in, 800 out). Null when the id has
  /// no known rate.
  static double? costPerHour(String modelId) {
    final perMinute = transcriptionPricing[modelId];
    if (perMinute != null) return perMinute * 60;
    final rates = chatRates(modelId);
    if (rates == null) return null;
    final (input, output) = rates;
    return (12000 * input + 800 * output) / 1000000;
  }

  /// "$0.36/hr", "<1¢/hr", or "" when the rate is unknown.
  static String formatCostPerHour(String modelId) {
    final perHour = costPerHour(modelId);
    if (perHour == null) return '';
    if (perHour < 0.01) return '<1¢/hr';
    return '\$${perHour.toStringAsFixed(2)}/hr';
  }
}
