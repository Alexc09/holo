import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/utils/model_catalog.dart';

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

  /// Creature for a model id + display name, by pattern (used for custom
  /// models; built-ins carry an explicit [AIModel.creature]).
  static ModelCreature forName(String idAndName) {
    final haystack = idAndName.toLowerCase();
    // First match wins (models.json `creatureRules`).
    for (final (pattern, creature) in modelCatalog.creatureRules) {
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

  /// The most input tokens the model takes (models.json `maxInputTokens`).
  /// Null for custom models and models without one: Ask across recordings
  /// then uses app.json's `defaultMaxInputTokens`.
  final int? maxInputTokens;

  const AIModel({
    required this.id,
    required this.displayName,
    required this.provider,
    this.strength,
    this.creature,
    this.notice,
    this.maxInputTokens,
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

  // The model lists, prices and remaps live in assets/config/models.json
  // (how to edit: assets/config/README.md), read at startup into
  // [modelCatalog]. The ids below are the ones the code names; each must be
  // in that file (test/model_catalog_content_test.dart checks).

  /// Offered in the text model menus, in menu order (models.json `textModels`).
  static List<AIModel> get availableModels => modelCatalog.textModels;

  /// Every id holo itself names: text, fallback, retired, speech and phone
  /// models. An OpenAI-compatible custom model with one of these model IDs
  /// is saved under its own id, so it never gets the built-in's speech
  /// refusal, prices or cache rates ([CustomModel.compatibleId]).
  static Set<String> get builtInModelIds => {
        for (final m in [...availableModels, ...anthropicFallbackModels, ...retiredModels, ...transcriptionModels, ...phoneModels])
          m.id,
      };

  // Google Gemini API model ids (REST `models/<id>`).
  static const String geminiCarbon = 'gemini-4-carbon';
  static const String geminiHydrogen = 'gemini-4-hydrogen';
  static const String geminiFlash = 'gemini-3.8-flash';
  static const String geminiFlashLite = 'gemini-3.5-flash-lite';

  /// Older and cheaper than 3.5 Flash-Lite; Google shuts it down from
  /// 2027-05-07 (retire it in models.json then).
  static const String geminiFlashLite31 = 'gemini-3.1-flash-lite';
  /// Its `notice` in models.json.
  static String get geminiFlashLite31Notice => _noticeOf(geminiFlashLite31);

  // OpenRouter ids are `maker/model`.
  static const String openRouterMistralLarge = 'mistralai/mistral-large-4-0';
  static const String openRouterDeepSeek = 'deepseek/deepseek-v4.1-flash-1017';

  /// Meta Muse Ember 1.1 on Meta Model API, Meta's default text model
  /// (Meta's own id). Earlier: `meta/muse-ember` on OpenRouter until
  /// 2026-11-21, then `muse-ember-1.0` until 2026-12-14.
  static const String metaMuseEmber = 'muse-ember-1.1';

  // Anthropic (Claude API direct) ids: bare, no `global.` prefix and no
  // date suffix.
  static const String anthropicFable = 'claude-fable-5-2';
  static const String anthropicOpus = 'claude-opus-5-5';
  static const String anthropicSonnet = 'claude-sonnet-5-5';
  static const String anthropicHaiku = 'claude-haiku-5-5';

  static const String bedrockFable = 'global.anthropic.claude-fable-5-2';

  /// Models a Claude server-side fallback can answer with (models.json
  /// `fallbackModels`). Named and priced only so a rescued request's usage row
  /// reads properly; never offered in a picker, so not in [availableModels].
  static List<AIModel> get anthropicFallbackModels => modelCatalog.fallbackModels;

  /// Built-ins replaced by a newer model (models.json `retiredModels`;
  /// [replacementModelId] moves saved defaults off them). Named and priced only so
  /// older chats, summaries and usage rows read properly; never offered in a
  /// picker, so not in [availableModels].
  static List<AIModel> get retiredModels => modelCatalog.retiredModels;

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
  /// Each provider's own is `ApiProvider.defaultTextModel`.
  static String defaultTextModelFor(ApiProvider p) => p.defaultTextModel ?? geminiFlashLite;

  /// Default tag model for [p]; the same cheapest tier.
  static String defaultTagModelFor(ApiProvider p) => defaultTextModelFor(p);

  /// Default speech-to-text model when [p] is the provider picked for "Turn
  /// speech into text". Non-speech providers fall back to Gemini's.
  /// Each provider's own is `ApiProvider.defaultSpeechModel`.
  static String defaultTranscriptionModelFor(ApiProvider p) => p.defaultSpeechModel ?? defaultTranscriptionModel;

  /// Replacement for a stored model id that is no longer built-in, e.g. a
  /// default saved before a model-list upgrade. Callers must first check that
  /// [id] is neither built-in nor a custom model — this assumes it is stale.
  /// The remaps are models.json `replacements` (exact ids, checked first)
  /// and `replacementPrefixes` (in order); anything else gets [fallback].
  static String replacementModelId(String id, String fallback) {
    final exact = modelCatalog.replacements[id];
    if (exact != null) return exact;
    for (final (prefix, to) in modelCatalog.replacementPrefixes) {
      if (id.startsWith(prefix)) return to;
    }
    return fallback;
  }

  // Transcription models (OpenAI). The diarized variant is the one offered
  // (the default until 1.1.2); the plain variant is the fallback when
  // diarization is off (models.json `unlistedModels`).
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

  /// Google's newer speech-to-text model, same request as
  /// [transcriptionModelGemini] but speaker labels only on parts up to
  /// 15 minutes (its own part length in models.json). The default since
  /// 2026-12-14.
  static const String transcriptionModelGeminiTranscribe1 = 'gemini-transcribe-1';

  /// The `notice` on OpenAI's transcription model in models.json.
  static String get openAiTranscriptionNotice => _noticeOf(transcriptionModelDiarize);

  /// Offered in the speech model menu, in menu order (models.json
  /// `speechModels`).
  static List<AIModel> get transcriptionModels => modelCatalog.speechModels;

  /// For new installs. Existing installs that relied on the old OpenAI
  /// default are kept on it (SettingsNotifier.loadSettings).
  static const String defaultTranscriptionModel = transcriptionModelGeminiTranscribe1;

  // The phone's own models ([ApiProvider.local], models.json `phoneModels`).
  // holo's ids, stored in settings, summaries and usage rows: never change
  // them. Which speech model or file runs is phone_models.json's business.

  /// Speech to text on the phone (X-ASR or SenseVoice).
  static const String transcriptionModelLocal = 'this-phone';

  /// Tags and the one-line gist on the phone with LFM2.5 1.2B (the second
  /// local text model).
  static const String tagModelLocal = 'this-phone-lfm';

  /// A summary written on the phone with LFM2.5 1.2B.
  static const String roughNotesModelLocal = 'this-phone-notes';

  /// Tags and the one-line gist on the phone with Qwen3.5 0.8B (fine-tuned),
  /// the default local text model (1.1.9).
  static const String tagModelQwen = 'this-phone-qwen';

  /// A summary written on the phone with Qwen3.5 0.8B (fine-tuned).
  static const String roughNotesModelQwen = 'this-phone-qwen-notes';

  /// Each local text model's two picks (Tags and gists, Summaries), by its
  /// phone_models.json `textModels` id. Which pack and file runs is
  /// phone_models.json's business (local_ai.dart localTextPackFor).
  static const Map<String, ({String tags, String summary})> localTextPicks = {
    'qwen': (tags: tagModelQwen, summary: roughNotesModelQwen),
    'lfm': (tags: tagModelLocal, summary: roughNotesModelLocal),
  };

  /// The Transcription menu lists each phone speech model under a menu-only
  /// id, "this-phone#" and the model ("this-phone#senseVoice"); the saved
  /// pick stays [transcriptionModelLocal]. This maps such an id back (for
  /// prices and groups); any other id is returned as it is.
  static String menuBaseId(String id) =>
      id.startsWith('$transcriptionModelLocal#') ? transcriptionModelLocal : id;

  /// The phone's models (models.json `phoneModels`): never in
  /// [availableModels] or [transcriptionModels]; a menu adds them only where
  /// `PhoneAiSupport` says this phone can run them.
  static List<AIModel> get phoneModels => modelCatalog.phoneModels;

  static String _noticeOf(String id) {
    for (final m in [...availableModels, ...transcriptionModels]) {
      if (m.id == id) return m.notice ?? '';
    }
    return '';
  }
}
