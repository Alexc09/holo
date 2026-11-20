import 'package:holo/core/config/api_provider.dart';

/// The mascot drawn next to a model in menus, the summary by-line and the
/// chat model chip. The more capable the model, the more formidable the
/// creature. Custom models are
/// matched by name pattern; anything unrecognised is the Blob.
enum ModelCreature {
  parrot(tier: 0, label: 'Parrot', role: 'transcription model'),
  blob(tier: 0, label: 'Blob', role: 'custom model'),
  hummingbird(tier: 1, label: 'Hummingbird', role: 'quick model'),
  fox(tier: 2, label: 'Fox', role: 'everyday model'),
  wolf(tier: 3, label: 'Wolf', role: 'powerful model'),
  owl(tier: 3, label: 'Owl', role: 'reasoning model'),
  dragon(tier: 4, label: 'Dragon', role: 'most capable model');

  const ModelCreature({required this.tier, required this.label, required this.role});

  /// 0–4. Tier 3 and up draw a thin ring around the badge.
  final int tier;
  final String label;
  final String role;

  /// Asset folder name under `assets/creatures/`.
  String get assetName => name;

  // First match wins, matched case-insensitively against "<id> <display name>".
  static final List<(RegExp, ModelCreature)> _rules = [
    (RegExp(r'transcri|whisper|\basr\b|speech|voice|audio'), ModelCreature.parrot),
    (RegExp(r'deepseek|\br1\b|\bcarbon\b'), ModelCreature.owl),
    (RegExp(r'flash-lite|flash lite'), ModelCreature.hummingbird),
    (RegExp(r'fable|astra'), ModelCreature.dragon),
    (RegExp(r'opus|\bsol\b|\bpro\b|\blarge\b|argon'), ModelCreature.wolf),
    (RegExp(r'sonnet|terra|\bflash\b|maverick|hydrogen|\bember\b'), ModelCreature.fox),
    (RegExp(r'haiku|luna|\bmini\b|\bsmall\b|\bnano\b|\blite\b'), ModelCreature.hummingbird),
  ];

  /// Creature for a model id + display name, by pattern (used for custom
  /// models; built-ins carry an explicit [AIModel.creature]).
  static ModelCreature forName(String idAndName) {
    final haystack = idAndName.toLowerCase();
    for (final (pattern, creature) in _rules) {
      if (pattern.hasMatch(haystack)) return creature;
    }
    return ModelCreature.blob;
  }

  static ModelCreature forModel(AIModel model) =>
      model.creature ?? forName('${model.id} ${model.displayName}');
}

class AIModel {
  final String id;
  final String displayName;
  final String provider;

  /// One-line strength shown under the name in model menus, e.g.
  /// "Fastest · great for tags". Null for custom models (callers show a
  /// generic "Your Bedrock model").
  final String? strength;

  /// Explicit creature for built-in models; custom models leave this null
  /// and are matched by name pattern through [ModelCreature.forModel].
  final ModelCreature? creature;

  /// A short warning that leads the line under the name, like "Needs a key"
  /// does: "Ends Feb 2027" for a model the provider is shutting down.
  final String? notice;

  const AIModel({
    required this.id,
    required this.displayName,
    required this.provider,
    this.strength,
    this.creature,
    this.notice,
  });

  /// Capability tier 0–4, from the creature.
  int get tier => ModelCreature.forModel(this).tier;

  /// Strength line with the custom-model fallback applied.
  /// Custom models: "Your Bedrock model" (short name, as the design).
  String get strengthLabel => strength ?? 'Your ${apiProvider.label} model';

  /// Provider as users see it in menus ("Google Gemini", "AWS Bedrock").
  String get providerLabel => ApiProvider.fromId(provider)?.longLabel ?? provider;

  /// The provider whose key this model needs.
  ApiProvider get apiProvider => ApiProvider.fromId(provider) ?? ApiProvider.openai;

  // Identity is the model id: dropdowns compare their selected value against
  // the items list, and the merged built-in + custom list is rebuilt as new
  // instances, so reference equality would break selection.
  @override
  bool operator ==(Object other) => other is AIModel && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class AppConstants {
  AppConstants._();

  static const List<AIModel> availableModels = [
    AIModel(
      id: 'gpt-6-astra',
      displayName: 'GPT-6 Astra',
      provider: 'openai',
      strength: 'Deepest reasoning · tricky questions',
      creature: ModelCreature.dragon,
    ),
    AIModel(
      id: 'gpt-6.1-sol',
      displayName: 'GPT-6.1 Sol',
      provider: 'openai',
      strength: 'Best for long meetings',
      creature: ModelCreature.wolf,
    ),
    AIModel(
      id: 'gpt-6.1-terra',
      displayName: 'GPT-6.1 Terra',
      provider: 'openai',
      strength: 'Balanced · everyday summaries',
      creature: ModelCreature.fox,
    ),
    AIModel(
      id: 'gpt-6-luna',
      displayName: 'GPT-6 Luna',
      provider: 'openai',
      strength: 'Fastest · great for tags',
      creature: ModelCreature.hummingbird,
    ),
    AIModel(
      id: anthropicFable,
      displayName: 'Claude Fable 5.2',
      provider: 'anthropic',
      strength: 'Deepest reasoning · most careful',
      creature: ModelCreature.dragon,
    ),
    AIModel(
      id: anthropicOpus,
      displayName: 'Claude Opus 5.5',
      provider: 'anthropic',
      strength: 'Best for long meetings',
      creature: ModelCreature.wolf,
    ),
    AIModel(
      id: anthropicSonnet,
      displayName: 'Claude Sonnet 5.5',
      provider: 'anthropic',
      strength: 'Balanced · great at chat',
      creature: ModelCreature.fox,
    ),
    AIModel(
      id: anthropicHaiku,
      displayName: 'Claude Haiku 5.5',
      provider: 'anthropic',
      strength: 'Fastest · great for tags',
      creature: ModelCreature.hummingbird,
    ),
    AIModel(
      id: geminiCarbon,
      displayName: 'Gemini 4 Carbon',
      provider: 'gemini',
      strength: 'Strongest Gemini · deep reasoning',
      creature: ModelCreature.owl,
    ),
    AIModel(
      id: geminiPro,
      displayName: 'Gemini 4 Argon',
      provider: 'gemini',
      strength: 'Best for long meetings',
      creature: ModelCreature.wolf,
    ),
    AIModel(
      id: geminiHydrogen,
      displayName: 'Gemini 4 Hydrogen',
      provider: 'gemini',
      strength: 'Balanced · everyday summaries',
      creature: ModelCreature.fox,
    ),
    AIModel(
      id: geminiFlash,
      displayName: 'Gemini 3.8 Flash',
      provider: 'gemini',
      strength: 'Fast and low cost',
      creature: ModelCreature.fox,
    ),
    AIModel(
      id: geminiFlashLite,
      displayName: 'Gemini 3.5 Flash-Lite',
      provider: 'gemini',
      strength: 'Low cost · great for tags',
      creature: ModelCreature.hummingbird,
    ),
    AIModel(
      id: geminiFlashLite31,
      displayName: 'Gemini 3.1 Flash-Lite',
      provider: 'gemini',
      strength: 'Cheapest · older model',
      creature: ModelCreature.hummingbird,
      notice: geminiFlashLite31Notice,
    ),
    AIModel(
      id: openRouterMistralLarge,
      displayName: 'Mistral Large 4',
      provider: 'openrouter',
      strength: 'Strong all-rounder · long meetings',
      creature: ModelCreature.wolf,
    ),
    AIModel(
      id: openRouterDeepSeek,
      displayName: 'DeepSeek V4.1 Flash',
      provider: 'openrouter',
      strength: 'Low cost · careful reasoning',
      creature: ModelCreature.owl,
    ),
    AIModel(
      id: openRouterMuseEmber,
      displayName: 'Meta Muse Ember',
      provider: 'openrouter',
      strength: 'Balanced · everyday summaries',
      creature: ModelCreature.fox,
    ),
    AIModel(
      id: bedrockFable,
      displayName: 'Claude Fable 5.2',
      provider: 'bedrock',
      strength: 'Deepest reasoning · most careful',
      creature: ModelCreature.dragon,
    ),
    AIModel(
      id: 'global.anthropic.claude-opus-5-5',
      displayName: 'Claude Opus 5.5',
      provider: 'bedrock',
      strength: 'Best for long meetings',
      creature: ModelCreature.wolf,
    ),
    AIModel(
      id: 'global.anthropic.claude-sonnet-5-5',
      displayName: 'Claude Sonnet 5.5',
      provider: 'bedrock',
      strength: 'Balanced · great at chat',
      creature: ModelCreature.fox,
    ),
    AIModel(
      id: 'global.anthropic.claude-haiku-5-5',
      displayName: 'Claude Haiku 5.5',
      provider: 'bedrock',
      strength: 'Fastest · great for tags',
      creature: ModelCreature.hummingbird,
    ),
  ];

  // Google Gemini API model ids (REST `models/<id>`). Verified 2026-11-07 on
  // aistudio.google.com/docs/models and /docs/pricing (Gemini 4 Argon, 3.8
  // Flash, 3.5 Flash-Lite); Gemini 4 Carbon (Google: "our strongest reasoning
  // model") and 4 Hydrogen (the everyday tier) added 2026-11-13. Argon, 3.8
  // Flash and Flash-Lite are kept.
  static const String geminiCarbon = 'gemini-4-carbon';
  static const String geminiPro = 'gemini-4-argon';
  static const String geminiHydrogen = 'gemini-4-hydrogen';
  static const String geminiFlash = 'gemini-3.8-flash';
  static const String geminiFlashLite = 'gemini-3.5-flash-lite';

  /// Older and cheaper than 3.5 Flash-Lite. Added 2026-11-16 (verified on
  /// aistudio.google.com/docs/models, /docs/pricing and /docs/deprecations).
  /// Google's earliest shutdown date is 2027-05-07 (replacement: 3.5
  /// Flash-Lite); when it goes, remap it in [replacementModelId].
  static const String geminiFlashLite31 = 'gemini-3.1-flash-lite';
  static const String geminiFlashLite31Notice = 'Ends May 2027';

  // OpenRouter ids are `maker/model`; prices are OpenRouter's. Verified
  // 2026-11-07 against GET openrouter.ai/api/v1/models (the design's
  // "Mistral Large 3" / "DeepSeek V4" / "Llama 5 Maverick" → the latest
  // listed: Large 4, V4.1 Flash, Llama 4 Maverick). 2026-11-13: DeepSeek is
  // the dated V4.1 Flash snapshot (the undated id now bills $0.30/$1.20) and
  // Meta Muse Ember replaces Llama 4 Maverick.
  static const String openRouterMistralLarge = 'mistralai/mistral-large-4-0';
  static const String openRouterDeepSeek = 'deepseek/deepseek-v4.1-flash-1017';
  static const String openRouterMuseEmber = 'meta/muse-ember';

  // Anthropic (Claude API direct) ids: bare, no `global.` prefix and no
  // date suffix. Verified 2026-11-07 against Anthropic's model list; Fable
  // 5.2 replaced 5.1 on 2026-11-13.
  static const String anthropicFable = 'claude-fable-5-2';
  static const String anthropicOpus = 'claude-opus-5-5';
  static const String anthropicSonnet = 'claude-sonnet-5-5';
  static const String anthropicHaiku = 'claude-haiku-5-5';

  static const String bedrockFable = 'global.anthropic.claude-fable-5-2';

  /// Models a Claude server-side fallback can answer with. Named (and priced
  /// in `ApiPricing.anthropicPricing`) only so a rescued request's usage row
  /// reads properly; never offered in a picker, so not in [availableModels].
  static const List<AIModel> anthropicFallbackModels = [
    AIModel(id: 'claude-opus-5', displayName: 'Claude Opus 5', provider: 'anthropic'),
    AIModel(id: 'claude-opus-4-8', displayName: 'Claude Opus 4.8', provider: 'anthropic'),
    AIModel(id: 'claude-sonnet-5', displayName: 'Claude Sonnet 5', provider: 'anthropic'),
  ];

  /// Built-ins replaced by a newer model ([replacementModelId] moves saved
  /// defaults off them). Named (and still priced in `ApiPricing`) only so
  /// older chats, summaries and usage rows read properly; never offered in a
  /// picker, so not in [availableModels].
  static const List<AIModel> retiredModels = [
    AIModel(id: 'claude-fable-5-1', displayName: 'Claude Fable 5.1', provider: 'anthropic'),
    AIModel(id: 'global.anthropic.claude-fable-5-1', displayName: 'Claude Fable 5.1', provider: 'bedrock'),
    AIModel(id: 'deepseek/deepseek-v4.1-flash', displayName: 'DeepSeek V4.1 Flash', provider: 'openrouter'),
    AIModel(id: 'meta-llama/llama-4-maverick', displayName: 'Llama 4 Maverick', provider: 'openrouter'),
  ];

  /// OpenAI's cheapest text model: its default for summaries, chat and
  /// tags, and the app-wide default until 1.1.2.
  static const String openAiTextModel = 'gpt-6-luna';

  // Defaults for new installs: Gemini for everything since 1.1.2, so one
  // Google Gemini key covers both jobs. Installs that relied on the old
  // OpenAI defaults are kept on them (SettingsNotifier.loadSettings).
  static const String defaultChatModel = geminiFlashLite;
  static const String defaultSummaryModel = geminiFlashLite;
  static const String defaultTagModel = geminiFlashLite;

  /// Default text model (chat + summaries) when [p] is the provider picked
  /// for "Summaries, chat and tags": the cheapest tier everywhere (D-S11:
  /// Luna / Haiku). Non-text providers fall back to Gemini's.
  static String defaultTextModelFor(ApiProvider p) => switch (p) {
        ApiProvider.anthropic => anthropicHaiku,
        ApiProvider.openai => openAiTextModel,
        ApiProvider.openrouter => openRouterDeepSeek,
        ApiProvider.bedrock => 'global.anthropic.claude-haiku-5-5',
        ApiProvider.gemini ||
        ApiProvider.meta ||
        ApiProvider.deepgram ||
        ApiProvider.openaiCompatible =>
          geminiFlashLite,
      };

  /// Default tag model for [p]; the same cheapest tier.
  static String defaultTagModelFor(ApiProvider p) => defaultTextModelFor(p);

  /// Default speech-to-text model when [p] is the provider picked for "Turn
  /// speech into text". Non-speech providers fall back to Gemini's.
  static String defaultTranscriptionModelFor(ApiProvider p) => switch (p) {
        ApiProvider.openai => transcriptionModelDiarize,
        ApiProvider.meta => transcriptionModelMuse,
        ApiProvider.deepgram => transcriptionModelDeepgram,
        ApiProvider.gemini ||
        ApiProvider.anthropic ||
        ApiProvider.openrouter ||
        ApiProvider.bedrock ||
        ApiProvider.openaiCompatible =>
          defaultTranscriptionModel,
      };

  /// Replacement for a stored model id that is no longer built-in, e.g. a
  /// default saved before a model-list upgrade. Callers must first check that
  /// [id] is neither built-in nor a custom model — this assumes it is stale.
  static String replacementModelId(String id, String fallback) {
    if (id == 'gpt-5.6-terra') return 'gpt-6.1-terra';
    // Speech: gpt-transcribe (offered only in 1.1.3 test builds) gave one
    // block of text with no speakers.
    if (id == 'gpt-transcribe') return transcriptionModelDiarize;
    // 2026-11-13 model-list update.
    if (id == 'claude-fable-5-1') return anthropicFable;
    if (id.startsWith('global.anthropic.claude-fable-')) return bedrockFable;
    if (id == 'deepseek/deepseek-v4.1-flash') return openRouterDeepSeek;
    if (id == 'meta-llama/llama-4-maverick') return openRouterMuseEmber;
    if (id.startsWith('global.anthropic.claude-opus-')) return 'global.anthropic.claude-opus-5-5';
    if (id.startsWith('global.anthropic.claude-sonnet-')) return 'global.anthropic.claude-sonnet-5-5';
    // gpt-5.6-luna, gpt-5-nano, gpt-5.4*, gpt-4o*: stay with OpenAI (their
    // key), not the Gemini default.
    if (id.startsWith('gpt-')) return openAiTextModel;
    // Anything unknown.
    return fallback;
  }

  // Transcription models (OpenAI). The diarized variant is the one offered
  // (the default until 1.1.2); the plain variant is the fallback when
  // diarization is off.
  // gpt-4o-transcribe-diarize is deprecated (shutdown 2027-02-26), but its
  // successor gpt-transcribe returns no speakers, so it stays and
  // gpt-transcribe isn't offered.
  static const String transcriptionModel = 'gpt-4o-transcribe';
  static const String transcriptionModelDiarize = 'gpt-4o-transcribe-diarize';
  static const String transcriptionModelMuse = 'muse-voice-transcribe-1.0';

  /// Deepgram Nova-3 with `language=multi`: one model for 55 languages that
  /// also follows a switch of language mid-recording. holo's own id (stored
  /// in prefs and usage logs, so it must never change); the request sends
  /// `model=nova-3&language=multi` (DeepgramClient). Not the bare `nova-3`, so
  /// a custom model saved under that id can't take its routing.
  static const String transcriptionModelDeepgram = 'deepgram-nova-3-multi';

  /// Google's dedicated speech-to-text model (Interactions API only):
  /// automatic language detection, speaker diarization, word timestamps.
  static const String transcriptionModelGemini = 'gemini-3.5-transcribe';

  /// Shown on OpenAI's transcription model: OpenAI shuts down all of its
  /// transcription models (whisper-1, gpt-4o-transcribe, gpt-4o-mini-transcribe,
  /// gpt-4o-transcribe-diarize) on 2027-02-26.
  static const String openAiTranscriptionNotice = 'Ends Feb 2027';

  // Selectable transcription backends, in menu order: Gemini first (the
  // default since 1.1.2). `transcriptionModel` is not offered — it is only
  // the internal fallback when diarization is off.
  static const List<AIModel> transcriptionModels = [
    AIModel(
      id: transcriptionModelGemini,
      displayName: 'Gemini 3.5 Transcribe',
      provider: 'gemini',
      strength: 'Low cost',
      creature: ModelCreature.parrot,
    ),
    AIModel(
      id: transcriptionModelDiarize,
      displayName: 'GPT-4o Transcribe',
      provider: 'openai',
      strength: 'Most accurate',
      creature: ModelCreature.parrot,
      notice: openAiTranscriptionNotice,
    ),
    AIModel(
      id: transcriptionModelMuse,
      displayName: 'Muse Voice Transcribe 1.0',
      provider: 'meta',
      strength: 'Cheapest · quick drafts',
      creature: ModelCreature.parrot,
    ),
    AIModel(
      id: transcriptionModelDeepgram,
      displayName: 'Deepgram Nova-3',
      provider: 'deepgram',
      strength: 'Handles mixed languages',
      creature: ModelCreature.parrot,
    ),
  ];

  /// For new installs. Existing installs that relied on the old OpenAI
  /// default are kept on it (SettingsNotifier.loadSettings).
  static const String defaultTranscriptionModel = transcriptionModelGemini;
}
