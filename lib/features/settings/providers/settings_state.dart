// The settings holo runs with (SettingsState). Loaded and saved by
// SettingsNotifier in settings_provider.dart, which re-exports this file so
// importers don't change.

import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/prompt_texts.dart';
import 'package:holo/core/config/provider_keys.dart';

import '../../../core/utils/constants.dart';
import '../../local_ai/services/local_ai.dart' show isLocalTagModel, localTextPackOrDefault;
import '../../recording/services/audio_recorder_service.dart';

class SettingsState {
  /// The saved key of each one-key provider ([ApiProvider.keyed]), held in
  /// secure storage under [ApiProvider.secureStorageKey]. A provider missing
  /// here, or saved as '', has no key. Read it with [apiKeyFor].
  final Map<ApiProvider, String> apiKeys;
  final String bedrockRegion;

  /// Provider picked for "Turn speech into text" (onboarding). Informational:
  /// the transcription model default is what routing uses.
  final ApiProvider voiceProvider;

  /// Provider picked for "Summaries, chat and tags" (onboarding).
  final ApiProvider textProvider;
  final String defaultChatModel;
  final String defaultSummaryModel;
  final String defaultTranscriptionModel;
  final bool autoTranscribe;
  final String storageFolder;
  final bool autoTag;
  final String defaultTagModel;
  final List<String> configuredTags;
  final bool allowAiSuggestedTags;
  final int maxConcurrentChunks;
  /// The Settings › Prompts texts: the user's saved prompt, else the default
  /// file's (a const constructor can't hold a text read at startup).
  String get summaryPrompt => _summaryPrompt ?? defaultSummaryPrompt;
  final String? _summaryPrompt;
  String get tagPrompt => _tagPrompt ?? defaultTagPrompt;
  final String? _tagPrompt;
  final bool autoSummary;

  /// Settings › Prompts › Rough notes: what the phone's model is asked for
  /// each part of a recording when it writes Rough notes (rough_notes.dart
  /// adds the part's header, its lines and the language hint around it).
  /// The user's saved text, else [defaultRoughNotesPrompt].
  String get roughNotesPrompt => _roughNotesPrompt ?? defaultRoughNotesPrompt;
  final String? _roughNotesPrompt;

  /// Settings › Prompts › Local tagging prompt: what the local text models
  /// are asked when they tag a whole recording or each part of a long one.
  /// The user's saved text, else '' (the default for the switch; see
  /// [effectiveLocalTagPrompt]). Separate from [tagPrompt], which only cloud
  /// models use.
  String get localTagPrompt => _localTagPrompt ?? '';
  final String? _localTagPrompt;

  /// Settings › Language for AI notes: a `kSummaryLanguages` label for summaries
  /// and gists, or '' for "Same as the recording" (see summary_language.dart).
  final String summaryLanguage;

  /// Models & defaults › "Ask for known speakers" (voice profiles): after a
  /// stop with Auto-transcribe on, ask who was in it. Default on.
  final bool askWhoWasSpeaking;

  /// Storage & backup › "Recording quality" for new recordings: Standard
  /// (mono 64 kbps, the default) or High (stereo 128 kbps).
  final RecordingQuality recordingQuality;

  /// The Chat model menu's "Save on follow-up questions": with a Claude
  /// model, the transcript is cached for follow-up questions (Anthropic
  /// and Bedrock prompt caching). Default on.
  final bool saveOnFollowUps;

  /// Settings › Local inference › Long recordings: true = "First 15
  /// minutes only" (a local tag model tags a recording too long for one
  /// request from its first excerpt alone, one request); false = "Whole
  /// recording" (every part, then the merge or vote). Default false.
  final bool localTagsFirstPartOnly;

  /// Structured default (D-R1): the Summary tab renders overview / key points /
  /// decisions / action items. The app appends its JSON output contract after
  /// this text at run time (`SummaryPromptBuilder.outputContract`), so the
  /// prompt only has to say what to cover. `{{speakers}}` and `{{transcript}}`
  /// are filled in; the Prompts page shows them as `{speakers}` / `{transcript}`.
  /// assets/config/prompts/summary/default.md.
  static String get defaultSummaryPrompt => Prompts.summaryDefault.text;

  /// v1's default. `loadSettings` auto-persisted it for every install, so a
  /// stored prompt equal to this text is not a user edit and is upgraded to
  /// [defaultSummaryPrompt]. Anything else the user typed is left alone.
  /// assets/config/prompts/summary/default_v1.md.
  static String get legacyDefaultSummaryPrompt => Prompts.summaryDefaultV1.text;

  /// The tag prompt's list token before 2026-11-07; TagService still fills
  /// it, and settings loads rewrite it to `{{allowed_tags}}`.
  static const legacyTagsToken = '{{tags}}';

  /// `{{tags}}` → `{{allowed_tags}}` (the design's name for the token).
  static String migrateTagPrompt(String prompt) => prompt.replaceAll(legacyTagsToken, '{{allowed_tags}}');

  /// `{{transcript}}` holds the recording's summary, or the whole
  /// transcript when it has none (TagService.input).
  /// assets/config/prompts/tags/default.md.
  static String get defaultTagPrompt => Prompts.tagsDefault.text;

  /// assets/config/prompts/tags/default_suggest.md.
  static String get defaultTagPromptWithSuggestions => Prompts.tagsDefaultSuggest.text;

  /// The local tagging defaults: the frozen copies the fine-tuned local model
  /// was trained on (assets/config/prompts/phone/tags/default.md and
  /// default_suggest.md), never the cloud files.
  static String get defaultLocalTagPrompt => Prompts.phoneTagsDefault.text;

  static String get defaultLocalTagPromptWithSuggestions => Prompts.phoneTagsDefaultSuggest.text;

  /// True for a local tag prompt that is not the user's own text: blank,
  /// either local default, or a cloud default (TagService sends the local
  /// default for all of these).
  static bool isDefaultLocalTagPrompt(String prompt) =>
      prompt.trim().isEmpty ||
      prompt == defaultLocalTagPrompt ||
      prompt == defaultLocalTagPromptWithSuggestions ||
      isDefaultTagPrompt(prompt);

  /// The local default a local tag request really sends (TagService.
  /// localTagRequest): the strict one only when "Let AI suggest new tags" is
  /// off and the local model the Tags and gists pick runs (the default local
  /// model for a cloud pick) learned it (`strictListPrompt`, Qwen's); else
  /// the suggestions one (LFM2.5 1.2B always gets it).
  String get defaultLocalTagPromptForSwitch =>
      !allowAiSuggestedTags && (localTextPackOrDefault(defaultTagModel)?.strictListPrompt ?? false)
          ? defaultLocalTagPrompt
          : defaultLocalTagPromptWithSuggestions;

  /// The tag instruction every local tag request sends (whole recordings and
  /// each part): the user's own text, else the switch's local default.
  String get effectiveLocalTagPrompt =>
      isDefaultLocalTagPrompt(localTagPrompt) ? defaultLocalTagPromptForSwitch : localTagPrompt;

  /// The tag instruction for a tag request to [modelId]: the Local tagging
  /// prompt for a local tags pick, else the cloud Tagging prompt.
  String tagPromptFor(String modelId) => isLocalTagModel(modelId) ? effectiveLocalTagPrompt : effectiveTagPrompt;

  /// The tested instruction (holo v2's summary lab, "J24"); `{{max_points}}`
  /// is filled in per part. assets/config/prompts/phone/rough_notes_part.md.
  static String get defaultRoughNotesPrompt => Prompts.phoneRoughNotesPart.text;

  /// The defaults before tagging read the summary (2026-11-10), each paired
  /// with its replacement. Saved on every install, so a stored copy is not a
  /// user edit and is upgraded on load; anything else is left alone.
  /// assets/config/prompts/tags/default_v1.md and default_suggest_v1.md.
  static Map<String, String> get legacyDefaultTagPrompts => {
        Prompts.tagsDefaultV1.text: defaultTagPrompt,
        Prompts.tagsDefaultSuggestV1.text: defaultTagPromptWithSuggestions,
      };

  /// True for a stored tag prompt that is not the user's own text: empty or
  /// either default. loadSettings saves the strict default on every install,
  /// so the stored text alone can't say which default applies.
  static bool isDefaultTagPrompt(String prompt) =>
      prompt.isEmpty || prompt == defaultTagPrompt || prompt == defaultTagPromptWithSuggestions;

  /// The default for the current "Let AI suggest new tags" switch: strict
  /// (only allowed tags) when off, suggestions (prefer allowed tags) when on.
  String get defaultTagPromptForSwitch => allowAiSuggestedTags ? defaultTagPromptWithSuggestions : defaultTagPrompt;

  /// The tagging prompt every AI tagging call sends: the user's own prompt
  /// if they wrote one (it overrides both defaults), else the switch's default.
  String get effectiveTagPrompt => isDefaultTagPrompt(tagPrompt) ? defaultTagPromptForSwitch : tagPrompt;

  const SettingsState({
    this.apiKeys = const {},
    this.bedrockRegion = ApiConfig.defaultBedrockRegion,
    this.voiceProvider = ApiProvider.gemini,
    this.textProvider = ApiProvider.gemini,
    this.defaultChatModel = AppConstants.defaultChatModel,
    this.defaultSummaryModel = AppConstants.defaultSummaryModel,
    this.defaultTranscriptionModel = AppConstants.defaultTranscriptionModel,
    this.autoTranscribe = false,
    this.storageFolder = '',
    this.autoTag = true,
    this.defaultTagModel = AppConstants.defaultTagModel,
    this.configuredTags = const [],
    this.allowAiSuggestedTags = true,
    this.maxConcurrentChunks = 15,
    this._summaryPrompt,
    this._tagPrompt,
    this.autoSummary = false,
    this.summaryLanguage = '',
    this.askWhoWasSpeaking = true,
    this.recordingQuality = RecordingQuality.fallback,
    this.saveOnFollowUps = true,
    this._roughNotesPrompt,
    this._localTagPrompt,
    this.localTagsFirstPartOnly = false,
  });

  /// The saved key for [p], '' when none.
  /// (OpenAI-compatible keys are per base URL: [apiKeyForModel].)
  String apiKeyFor(ApiProvider p) => p.perModelKey ? '' : apiKeys[p] ?? '';

  /// The saved key a request to [model] on [p] uses, '' when none: the
  /// provider's key, or an OpenAI-compatible custom model's own key.
  String apiKeyForModel(String model, ApiProvider p) =>
      p.perModelKey ? (CustomModelKeys.keyForModel(model) ?? '') : apiKeyFor(p);

  /// Every saved key, for the AI services' `keys:` parameter.
  ProviderKeys get providerKeys => ProviderKeys.fromMap(apiKeys, bedrockRegion: bedrockRegion);

  SettingsState copyWith({
    Map<ApiProvider, String>? apiKeys,
    String? bedrockRegion,
    ApiProvider? voiceProvider,
    ApiProvider? textProvider,
    String? defaultChatModel,
    String? defaultSummaryModel,
    String? defaultTranscriptionModel,
    bool? autoTranscribe,
    String? storageFolder,
    bool? autoTag,
    String? defaultTagModel,
    List<String>? configuredTags,
    bool? allowAiSuggestedTags,
    int? maxConcurrentChunks,
    String? summaryPrompt,
    String? tagPrompt,
    bool? autoSummary,
    String? summaryLanguage,
    bool? askWhoWasSpeaking,
    RecordingQuality? recordingQuality,
    bool? saveOnFollowUps,
    String? roughNotesPrompt,
    String? localTagPrompt,
    bool? localTagsFirstPartOnly,
  }) {
    return SettingsState(
      apiKeys: apiKeys ?? this.apiKeys,
      bedrockRegion: bedrockRegion ?? this.bedrockRegion,
      voiceProvider: voiceProvider ?? this.voiceProvider,
      textProvider: textProvider ?? this.textProvider,
      defaultChatModel: defaultChatModel ?? this.defaultChatModel,
      defaultSummaryModel: defaultSummaryModel ?? this.defaultSummaryModel,
      defaultTranscriptionModel: defaultTranscriptionModel ?? this.defaultTranscriptionModel,
      autoTranscribe: autoTranscribe ?? this.autoTranscribe,
      storageFolder: storageFolder ?? this.storageFolder,
      autoTag: autoTag ?? this.autoTag,
      defaultTagModel: defaultTagModel ?? this.defaultTagModel,
      configuredTags: configuredTags ?? this.configuredTags,
      allowAiSuggestedTags: allowAiSuggestedTags ?? this.allowAiSuggestedTags,
      maxConcurrentChunks: maxConcurrentChunks ?? this.maxConcurrentChunks,
      summaryPrompt: summaryPrompt ?? this.summaryPrompt,
      tagPrompt: tagPrompt ?? this.tagPrompt,
      autoSummary: autoSummary ?? this.autoSummary,
      summaryLanguage: summaryLanguage ?? this.summaryLanguage,
      askWhoWasSpeaking: askWhoWasSpeaking ?? this.askWhoWasSpeaking,
      recordingQuality: recordingQuality ?? this.recordingQuality,
      saveOnFollowUps: saveOnFollowUps ?? this.saveOnFollowUps,
      roughNotesPrompt: roughNotesPrompt ?? _roughNotesPrompt,
      localTagPrompt: localTagPrompt ?? _localTagPrompt,
      localTagsFirstPartOnly: localTagsFirstPartOnly ?? this.localTagsFirstPartOnly,
    );
  }
}
