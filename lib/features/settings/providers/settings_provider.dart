import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../recording/services/audio_recorder_service.dart';

const secureStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(encryptedSharedPreferences: true),
);

class SettingsState {
  final String openaiApiKey;
  final String bedrockApiKey;
  final String metaApiKey;
  final String deepgramApiKey;
  final String geminiApiKey;
  final String openrouterApiKey;
  final String anthropicApiKey;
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
  final String summaryPrompt;
  final String tagPrompt;
  final bool autoSummary;

  /// Settings › Summary language: a `kSummaryLanguages` label for summaries
  /// and gists, or '' for "Same as the recording" (see summary_language.dart).
  final String summaryLanguage;

  /// Models & defaults › "Ask who was speaking" (voice profiles): after a
  /// stop with Auto-transcribe on, ask who was in it. Default on.
  final bool askWhoWasSpeaking;

  /// Storage & backup › "Recording quality" for new recordings: Standard
  /// (mono 64 kbps, the default) or High (stereo 128 kbps).
  final RecordingQuality recordingQuality;

  /// Structured default (D-R1): the Summary tab renders overview / key points /
  /// decisions / action items. The app appends its JSON output contract after
  /// this text at run time (`SummaryPromptBuilder.outputContract`), so the
  /// prompt only has to say what to cover. `{{speakers}}` and `{{transcript}}`
  /// are filled in; the Prompts page shows them as `{speakers}` / `{transcript}`.
  static const defaultSummaryPrompt =
      'You are summarizing a recorded conversation.\n\n'
      'Speakers: {{speakers}}\n\n'
      'Write a short overview (one to three sentences), then the key points, the decisions that were made, '
      'and the action items with the person responsible for each. Use the speakers\' names. '
      'Do not invent facts; if something is unclear, leave it out.\n\n'
      'Transcript:\n{{transcript}}';

  /// v1's default. `loadSettings` auto-persisted it for every install, so a
  /// stored prompt equal to this text is not a user edit and is upgraded to
  /// [defaultSummaryPrompt]. Anything else the user typed is left alone.
  static const legacyDefaultSummaryPrompt =
      'Please provide a concise summary (under 50 words) of the following transcript, covering the key points and any decisions or action items. Output only the summary text itself — no titles, headings, labels, or markdown formatting.\n\n{{transcript}}';

  /// The tag prompt's list token before 2026-11-07; TagService still fills
  /// it, and settings loads rewrite it to `{{allowed_tags}}`.
  static const legacyTagsToken = '{{tags}}';

  /// `{{tags}}` → `{{allowed_tags}}` (the design's name for the token).
  static String migrateTagPrompt(String prompt) => prompt.replaceAll(legacyTagsToken, '{{allowed_tags}}');

  /// `{{transcript}}` holds the recording's summary, or the whole
  /// transcript when it has none (TagService.input).
  static const defaultTagPrompt =
      'Based on the following summary of a recording (or its transcript, if it has no summary), select 0-5 tags from this list that best categorize the content: [{{allowed_tags}}]. Return ONLY a JSON array of strings from the provided list, or an empty array if none are relevant. Example: ["meeting", "project update"]\n\n{{transcript}}';

  static const defaultTagPromptWithSuggestions =
      'Based on the following summary of a recording (or its transcript, if it has no summary), select 0-5 tags that best categorize the content. Prefer tags from this list: [{{allowed_tags}}], but you may also suggest other relevant tags. Return ONLY a JSON array of lowercase strings, or an empty array if none are relevant. Example: ["meeting", "project update"]\n\n{{transcript}}';

  /// The defaults before tagging read the summary (2026-11-10), each paired
  /// with its replacement. Saved on every install, so a stored copy is not a
  /// user edit and is upgraded on load; anything else is left alone.
  static const legacyDefaultTagPrompts = {
    'Based on the following transcript, select 0-5 tags from this list that best categorize the content: [{{allowed_tags}}]. Return ONLY a JSON array of strings from the provided list, or an empty array if none are relevant. Example: ["meeting", "project update"]\n\n{{transcript}}':
        defaultTagPrompt,
    'Based on the following transcript, select 0-5 tags that best categorize the content. Prefer tags from this list: [{{allowed_tags}}], but you may also suggest other relevant tags. Return ONLY a JSON array of lowercase strings, or an empty array if none are relevant. Example: ["meeting", "project update"]\n\n{{transcript}}':
        defaultTagPromptWithSuggestions,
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
    this.openaiApiKey = '',
    this.bedrockApiKey = '',
    this.metaApiKey = '',
    this.deepgramApiKey = '',
    this.geminiApiKey = '',
    this.openrouterApiKey = '',
    this.anthropicApiKey = '',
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
    this.summaryPrompt = defaultSummaryPrompt,
    this.tagPrompt = defaultTagPrompt,
    this.autoSummary = false,
    this.summaryLanguage = '',
    this.askWhoWasSpeaking = true,
    this.recordingQuality = RecordingQuality.fallback,
  });

  /// The saved key for [p], '' when none.
  String apiKeyFor(ApiProvider p) => switch (p) {
        ApiProvider.openai => openaiApiKey,
        ApiProvider.anthropic => anthropicApiKey,
        ApiProvider.gemini => geminiApiKey,
        ApiProvider.openrouter => openrouterApiKey,
        ApiProvider.bedrock => bedrockApiKey,
        ApiProvider.meta => metaApiKey,
        ApiProvider.deepgram => deepgramApiKey,
        // Per base URL: [apiKeyForModel].
        ApiProvider.openaiCompatible => '',
      };

  /// The saved key a request to [model] on [p] uses, '' when none: the
  /// provider's key, or an OpenAI-compatible custom model's own key.
  String apiKeyForModel(String model, ApiProvider p) =>
      p.perModelKey ? (CustomModelKeys.keyForModel(model) ?? '') : apiKeyFor(p);

  /// Every saved key, for the AI services' `keys:` parameter.
  ProviderKeys get providerKeys => ProviderKeys(
        openai: openaiApiKey,
        anthropic: anthropicApiKey,
        gemini: geminiApiKey,
        openrouter: openrouterApiKey,
        bedrock: bedrockApiKey,
        meta: metaApiKey,
        deepgram: deepgramApiKey,
        bedrockRegion: bedrockRegion,
      );

  SettingsState copyWith({
    String? openaiApiKey,
    String? bedrockApiKey,
    String? metaApiKey,
    String? deepgramApiKey,
    String? geminiApiKey,
    String? openrouterApiKey,
    String? anthropicApiKey,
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
  }) {
    return SettingsState(
      openaiApiKey: openaiApiKey ?? this.openaiApiKey,
      bedrockApiKey: bedrockApiKey ?? this.bedrockApiKey,
      metaApiKey: metaApiKey ?? this.metaApiKey,
      deepgramApiKey: deepgramApiKey ?? this.deepgramApiKey,
      geminiApiKey: geminiApiKey ?? this.geminiApiKey,
      openrouterApiKey: openrouterApiKey ?? this.openrouterApiKey,
      anthropicApiKey: anthropicApiKey ?? this.anthropicApiKey,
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
    );
  }
}

/// Run once at startup, before onboarding can finish: records
/// [PrefKeys.installedBefore112] on the first launch of 1.1.2 or later (true
/// when onboarding was already done). Never overwritten afterwards, so a
/// fresh install that finishes onboarding later stays "fresh".
Future<void> recordInstalledBefore112(SharedPreferences prefs) async {
  if (prefs.containsKey(PrefKeys.installedBefore112)) return;
  await prefs.setBool(PrefKeys.installedBefore112, prefs.getBool(PrefKeys.onboardingComplete) ?? false);
}

class SettingsNotifier extends AsyncNotifier<SettingsState> {
  static const _keyOpenaiApiKey = 'openai_api_key';
  static const _keyBedrockApiKey = 'bedrock_api_key';
  static const _keyMetaApiKey = 'meta_api_key';
  static const _keyDeepgramApiKey = 'deepgram_api_key';
  static const _keyGeminiApiKey = 'gemini_api_key';
  static const _keyOpenrouterApiKey = 'openrouter_api_key';
  static const _keyAnthropicApiKey = 'anthropic_api_key';
  static const _keyBedrockRegion = PrefKeys.bedrockRegion;
  static const _keyDefaultChatModel = PrefKeys.defaultChatModel;
  static const _keyDefaultSummaryModel = PrefKeys.defaultSummaryModel;
  static const _keyDefaultTranscriptionModel = PrefKeys.defaultTranscriptionModel;
  static const _keyAutoTranscribe = PrefKeys.autoTranscribe;
  static const _keyStorageFolder = PrefKeys.storageFolder;
  static const _keyAutoTag = PrefKeys.autoTag;
  static const _keyDefaultTagModel = PrefKeys.defaultTagModel;
  static const _keyConfiguredTags = PrefKeys.configuredTags;
  static const _keyAllowAiSuggestedTags = PrefKeys.allowAiSuggestedTags;
  static const _keyMaxConcurrentChunks = PrefKeys.maxConcurrentChunks;
  static const _keySummaryPrompt = PrefKeys.summaryPrompt;
  static const _keyTagPrompt = PrefKeys.tagPrompt;
  static const _keyAutoSummary = PrefKeys.autoSummary;

  @override
  Future<SettingsState> build() async {
    return loadSettings();
  }

  Future<SettingsState> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();

    // Refresh the custom-model registry: a settings import may have replaced
    // it since startup, and its ids count as valid model selections below.
    await CustomModelStore.load();
    await CustomModelKeys.load();

    // Migrate API keys from SharedPreferences to secure storage (one-time)
    String openaiKey = await secureStorage.read(key: _keyOpenaiApiKey) ?? '';
    String bedrockKey = await secureStorage.read(key: _keyBedrockApiKey) ?? '';
    // No SharedPreferences migration for Meta: the key never lived there.
    final metaKey = await secureStorage.read(key: _keyMetaApiKey) ?? '';
    final deepgramKey = await secureStorage.read(key: _keyDeepgramApiKey) ?? '';
    final geminiKey = await secureStorage.read(key: _keyGeminiApiKey) ?? '';
    final openrouterKey = await secureStorage.read(key: _keyOpenrouterApiKey) ?? '';
    final anthropicKey = await secureStorage.read(key: _keyAnthropicApiKey) ?? '';
    final legacyOpenai = prefs.getString(_keyOpenaiApiKey);
    final legacyBedrock = prefs.getString(_keyBedrockApiKey);
    if (openaiKey.isEmpty && legacyOpenai != null && legacyOpenai.isNotEmpty) {
      await secureStorage.write(key: _keyOpenaiApiKey, value: legacyOpenai);
      await prefs.remove(_keyOpenaiApiKey);
      openaiKey = legacyOpenai;
    }
    if (bedrockKey.isEmpty && legacyBedrock != null && legacyBedrock.isNotEmpty) {
      await secureStorage.write(key: _keyBedrockApiKey, value: legacyBedrock);
      await prefs.remove(_keyBedrockApiKey);
      bedrockKey = legacyBedrock;
    }

    final validModelIds = {
      ...AppConstants.availableModels.map((m) => m.id),
      ...CustomModelStore.models.map((m) => m.id),
    };
    // A stale built-in id (from before a model-list upgrade) is remapped to
    // its replacement and persisted, so the picker and cost tracking agree.
    Future<String> validModel(String key, String fallback) async {
      final stored = prefs.getString(key);
      if (stored == null) return fallback;
      if (validModelIds.contains(stored)) return stored;
      final replacement = AppConstants.replacementModelId(stored, fallback);
      await prefs.setString(key, replacement);
      return replacement;
    }

    final validTranscriptionModelIds =
        AppConstants.transcriptionModels.map((m) => m.id).toSet();
    // A removed speech model (gpt-transcribe) moves to its replacement, saved;
    // any other unknown id reads as the default.
    Future<String> validTranscriptionModel(String? stored) async {
      if (stored == null) return AppConstants.defaultTranscriptionModel;
      if (validTranscriptionModelIds.contains(stored)) return stored;
      final replacement = AppConstants.replacementModelId(stored, AppConstants.defaultTranscriptionModel);
      if (!validTranscriptionModelIds.contains(replacement)) return AppConstants.defaultTranscriptionModel;
      await prefs.setString(_keyDefaultTranscriptionModel, replacement);
      return replacement;
    }

    // 1.1.2 made Gemini the default for everything (OpenAI's transcription
    // models end in Feb 2027; one Gemini key covers both jobs). Someone who
    // never picked a model was on OpenAI's, and keeps it (saved, so adding a
    // Gemini key later doesn't switch them either) when they have an OpenAI
    // key and either holo was in use before 1.1.2 (even with a Gemini key
    // too) or there is no Gemini key. Only fresh installs get Gemini.
    // The job's provider is saved along with its model, if it was unset too.
    final installedBefore = prefs.getBool(PrefKeys.installedBefore112) ?? false;
    if (openaiKey.isNotEmpty && (geminiKey.isEmpty || installedBefore)) {
      for (final (key, model, providerKey) in [
        (_keyDefaultTranscriptionModel, AppConstants.transcriptionModelDiarize, PrefKeys.voiceProvider),
        (_keyDefaultChatModel, AppConstants.openAiTextModel, PrefKeys.textProvider),
        (_keyDefaultSummaryModel, AppConstants.openAiTextModel, null),
        (_keyDefaultTagModel, AppConstants.openAiTextModel, null),
      ]) {
        if (prefs.getString(key) != null) continue;
        await prefs.setString(key, model);
        if (providerKey != null && prefs.getString(providerKey) == null) {
          await prefs.setString(providerKey, ApiProvider.openai.id);
        }
      }
    }
    final transcriptionModel = await validTranscriptionModel(prefs.getString(_keyDefaultTranscriptionModel));
    final chatModel = await validModel(_keyDefaultChatModel, AppConstants.defaultChatModel);

    // Ensure prompts are persisted so they appear in exports
    if (!prefs.containsKey(_keyTagPrompt)) {
      await prefs.setString(_keyTagPrompt, SettingsState.defaultTagPrompt);
    }
    // One-time rename of the tag list token (also catches an imported
    // backup from before the rename): {{tags}} → {{allowed_tags}}.
    final storedTagPrompt = prefs.getString(_keyTagPrompt);
    if (storedTagPrompt != null && storedTagPrompt.contains(SettingsState.legacyTagsToken)) {
      await prefs.setString(_keyTagPrompt, SettingsState.migrateTagPrompt(storedTagPrompt));
    }
    final upgradedTagPrompt = SettingsState.legacyDefaultTagPrompts[prefs.getString(_keyTagPrompt)];
    if (upgradedTagPrompt != null) await prefs.setString(_keyTagPrompt, upgradedTagPrompt);
    // The old plain-text default was auto-persisted on every install, so it
    // is upgraded to the structured default; real user edits are kept.
    if (!prefs.containsKey(_keySummaryPrompt) ||
        prefs.getString(_keySummaryPrompt) == SettingsState.legacyDefaultSummaryPrompt) {
      await prefs.setString(_keySummaryPrompt, SettingsState.defaultSummaryPrompt);
    }

    return SettingsState(
      openaiApiKey: openaiKey,
      bedrockApiKey: bedrockKey,
      metaApiKey: metaKey,
      deepgramApiKey: deepgramKey,
      geminiApiKey: geminiKey,
      openrouterApiKey: openrouterKey,
      anthropicApiKey: anthropicKey,
      bedrockRegion: prefs.getString(_keyBedrockRegion) ?? ApiConfig.defaultBedrockRegion,
      // Unset: the provider of the transcription model in use.
      voiceProvider: ApiProvider.fromId(prefs.getString(PrefKeys.voiceProvider)) ??
          AppConstants.transcriptionModels.firstWhere((m) => m.id == transcriptionModel).apiProvider,
      // Unset: the provider of the chat model in use.
      textProvider: ApiProvider.fromId(prefs.getString(PrefKeys.textProvider)) ??
          ApiProvider.fromId(ApiPricing.getProvider(chatModel)) ??
          ApiProvider.gemini,
      defaultChatModel: chatModel,
      defaultSummaryModel: await validModel(_keyDefaultSummaryModel, AppConstants.defaultSummaryModel),
      defaultTranscriptionModel: transcriptionModel,
      autoTranscribe: prefs.getBool(_keyAutoTranscribe) ?? false,
      storageFolder: prefs.getString(_keyStorageFolder) ?? '',
      autoTag: prefs.getBool(_keyAutoTag) ?? true,
      defaultTagModel: await validModel(_keyDefaultTagModel, AppConstants.defaultTagModel),
      configuredTags: prefs.getStringList(_keyConfiguredTags) ?? [],
      // On unless the user turned it off (2026-11-11): an unset key means
      // they never touched the switch, so it gets the new default.
      allowAiSuggestedTags: prefs.getBool(_keyAllowAiSuggestedTags) ?? true,
      maxConcurrentChunks: prefs.getInt(_keyMaxConcurrentChunks) ?? 15,
      summaryPrompt: prefs.getString(_keySummaryPrompt) ?? SettingsState.defaultSummaryPrompt,
      tagPrompt: prefs.getString(_keyTagPrompt) ?? SettingsState.defaultTagPrompt,
      autoSummary: prefs.getBool(_keyAutoSummary) ?? false,
      summaryLanguage: prefs.getString(PrefKeys.summaryLanguage) ?? '',
      askWhoWasSpeaking: prefs.getBool(PrefKeys.askWhoWasSpeaking) ?? true,
      // Unset or unknown: Standard.
      recordingQuality: RecordingQuality.fromId(prefs.getString(PrefKeys.recordingQuality)),
    );
  }

  Future<void> saveApiKey(String key, String value) async {
    if (key == _keyOpenaiApiKey ||
        key == _keyBedrockApiKey ||
        key == _keyMetaApiKey ||
        key == _keyDeepgramApiKey ||
        key == _keyGeminiApiKey ||
        key == _keyOpenrouterApiKey ||
        key == _keyAnthropicApiKey) {
      await secureStorage.write(key: key, value: value);
    } else {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    }
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(switch (key) {
      _keyOpenaiApiKey => current.copyWith(openaiApiKey: value),
      _keyBedrockApiKey => current.copyWith(bedrockApiKey: value),
      _keyMetaApiKey => current.copyWith(metaApiKey: value),
      _keyDeepgramApiKey => current.copyWith(deepgramApiKey: value),
      _keyGeminiApiKey => current.copyWith(geminiApiKey: value),
      _keyOpenrouterApiKey => current.copyWith(openrouterApiKey: value),
      _keyAnthropicApiKey => current.copyWith(anthropicApiKey: value),
      _keyBedrockRegion => current.copyWith(bedrockRegion: value),
      _ => current,
    });
  }

  Future<void> setVoiceProvider(ApiProvider p) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.voiceProvider, p.id);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(voiceProvider: p));
  }

  Future<void> setTextProvider(ApiProvider p) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.textProvider, p.id);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(textProvider: p));
  }

  /// Onboarding "Choose your AI": records both providers and sets the four
  /// model defaults to each provider's default for the job (so a later Skip
  /// keeps them). Settings › Models & defaults can change any of them after.
  Future<void> saveProviderDefaults({
    required ApiProvider voice,
    required ApiProvider text,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final transcription = AppConstants.defaultTranscriptionModelFor(voice);
    final textModel = AppConstants.defaultTextModelFor(text);
    final tagModel = AppConstants.defaultTagModelFor(text);
    await prefs.setString(PrefKeys.voiceProvider, voice.id);
    await prefs.setString(PrefKeys.textProvider, text.id);
    await prefs.setString(_keyDefaultTranscriptionModel, transcription);
    await prefs.setString(_keyDefaultChatModel, textModel);
    await prefs.setString(_keyDefaultSummaryModel, textModel);
    await prefs.setString(_keyDefaultTagModel, tagModel);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(
      voiceProvider: voice,
      textProvider: text,
      defaultTranscriptionModel: transcription,
      defaultChatModel: textModel,
      defaultSummaryModel: textModel,
      defaultTagModel: tagModel,
    ));
  }

  Future<void> saveModel(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(switch (key) {
      _keyDefaultChatModel => current.copyWith(defaultChatModel: value),
      _keyDefaultSummaryModel => current.copyWith(defaultSummaryModel: value),
      _ => current,
    });
  }

  Future<void> toggleAutoTranscribe() async {
    final prefs = await SharedPreferences.getInstance();
    final current = state.valueOrNull ?? const SettingsState();
    final newValue = !current.autoTranscribe;
    await prefs.setBool(_keyAutoTranscribe, newValue);
    state = AsyncData(current.copyWith(autoTranscribe: newValue));
  }

  Future<void> setStorageFolder(String path) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyStorageFolder, path);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(storageFolder: path));
  }

  Future<void> toggleAutoTag() async {
    final prefs = await SharedPreferences.getInstance();
    final current = state.valueOrNull ?? const SettingsState();
    final newValue = !current.autoTag;
    await prefs.setBool(_keyAutoTag, newValue);
    state = AsyncData(current.copyWith(autoTag: newValue));
  }

  Future<void> saveTagModel(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyDefaultTagModel, value);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(defaultTagModel: value));
  }

  Future<void> setTranscriptionModel(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyDefaultTranscriptionModel, value);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(defaultTranscriptionModel: value));
  }

  Future<void> setConfiguredTags(List<String> tags) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyConfiguredTags, tags);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(configuredTags: tags));
  }

  Future<void> addConfiguredTag(String tag) async {
    final current = state.valueOrNull ?? const SettingsState();
    final updated = [...current.configuredTags, tag];
    await setConfiguredTags(updated);
  }

  Future<void> removeConfiguredTag(String tag) async {
    final current = state.valueOrNull ?? const SettingsState();
    final updated = current.configuredTags.where((t) => t != tag).toList();
    await setConfiguredTags(updated);
  }

  Future<void> toggleAllowAiSuggestedTags() async {
    final prefs = await SharedPreferences.getInstance();
    final current = state.valueOrNull ?? const SettingsState();
    final newValue = !current.allowAiSuggestedTags;
    await prefs.setBool(_keyAllowAiSuggestedTags, newValue);
    state = AsyncData(current.copyWith(allowAiSuggestedTags: newValue));
  }

  Future<void> setMaxConcurrentChunks(int value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyMaxConcurrentChunks, value);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(maxConcurrentChunks: value));
  }

  Future<void> setSummaryPrompt(String prompt) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySummaryPrompt, prompt);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(summaryPrompt: prompt));
  }

  Future<void> setAutoSummary(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyAutoSummary, value);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(autoSummary: value));
  }

  /// '' = "Same as the recording".
  Future<void> setSummaryLanguage(String language) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.summaryLanguage, language);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(summaryLanguage: language));
  }

  Future<void> setAskWhoWasSpeaking(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(PrefKeys.askWhoWasSpeaking, value);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(askWhoWasSpeaking: value));
  }

  /// Used from the next recording that starts.
  Future<void> setRecordingQuality(RecordingQuality quality) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.recordingQuality, quality.id);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(recordingQuality: quality));
  }

  Future<void> toggleAutoSummary() async {
    final current = state.valueOrNull ?? const SettingsState();
    await setAutoSummary(!current.autoSummary);
  }

  Future<void> setTagPrompt(String prompt) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyTagPrompt, prompt);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(tagPrompt: prompt));
  }
}

final settingsProvider = AsyncNotifierProvider<SettingsNotifier, SettingsState>(
  SettingsNotifier.new,
);

Future<Map<String, String?>> loadApiKeysSecure() async {
  final prefs = await SharedPreferences.getInstance();
  return {
    'openai_api_key': await secureStorage.read(key: 'openai_api_key') ?? '',
    'bedrock_api_key': await secureStorage.read(key: 'bedrock_api_key') ?? '',
    'meta_api_key': await secureStorage.read(key: 'meta_api_key') ?? '',
    'deepgram_api_key': await secureStorage.read(key: 'deepgram_api_key') ?? '',
    'gemini_api_key': await secureStorage.read(key: 'gemini_api_key') ?? '',
    'openrouter_api_key': await secureStorage.read(key: 'openrouter_api_key') ?? '',
    'anthropic_api_key': await secureStorage.read(key: 'anthropic_api_key') ?? '',
    PrefKeys.bedrockRegion: prefs.getString(PrefKeys.bedrockRegion),
  };
}

/// Every saved key as a [ProviderKeys], for code without a Riverpod ref
/// (background managers).
Future<ProviderKeys> loadProviderKeys() async {
  final keys = await loadApiKeysSecure();
  return ProviderKeys(
    openai: keys['openai_api_key'],
    anthropic: keys['anthropic_api_key'],
    gemini: keys['gemini_api_key'],
    openrouter: keys['openrouter_api_key'],
    bedrock: keys['bedrock_api_key'],
    meta: keys['meta_api_key'],
    deepgram: keys['deepgram_api_key'],
    bedrockRegion: keys[PrefKeys.bedrockRegion],
  );
}
