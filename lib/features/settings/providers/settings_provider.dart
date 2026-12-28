import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/local_ai/phone_ai_support.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/model_end.dart' show speechModelEnded;
import '../../../core/utils/pricing.dart';
import '../../local_ai/services/local_ai.dart' show isLocalSummaryModel, isLocalTagModel;
import '../../recording/services/audio_recorder_service.dart';
import 'settings_state.dart';

export 'settings_state.dart';

const secureStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(encryptedSharedPreferences: true),
);

/// iPhone only, at startup before [recordInstalledBefore112]: deletes the API
/// keys an earlier, deleted holo left behind. iOS keeps them when an app is
/// deleted, but the privacy policy says uninstalling removes everything.
///
/// Only a first start does this: no database ([databaseExists]) and no
/// setting saved yet. Both, because settings can read as empty while the
/// iPhone is locked; the database file can be seen even then.
Future<void> forgetKeysOfDeletedInstall(SharedPreferences prefs, {required bool databaseExists}) async {
  if (databaseExists || prefs.containsKey(PrefKeys.installedBefore112)) return;
  await secureStorage.deleteAll();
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
  /// Secure-storage name → its provider, for [saveApiKey].
  static final _providerByStorageKey = {for (final p in ApiProvider.keyed) p.secureStorageKey: p};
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
    // One secure-storage call for every key (E13): the provider keys and the
    // custom-model keys.
    final secure = await secureStorage.readAll();
    CustomModelKeys.loadFrom(secure[CustomModelKeys.storageKey]);

    final apiKeys = _providerKeysIn(secure);
    // Migrate API keys from SharedPreferences to secure storage (one-time).
    // Only OpenAI and Bedrock (v1) ever kept theirs in prefs, under the same
    // name.
    for (final p in const [ApiProvider.openai, ApiProvider.bedrock]) {
      final legacy = prefs.getString(p.secureStorageKey);
      if (apiKeys[p]!.isEmpty && legacy != null && legacy.isNotEmpty) {
        await secureStorage.write(key: p.secureStorageKey, value: legacy);
        await prefs.remove(p.secureStorageKey);
        apiKeys[p] = legacy;
      }
    }

    // The phone's own tag and speech models are saved picks too, but only on
    // a phone that can run them (PhoneAiSupport); elsewhere they move to the
    // replacement or default like any unknown id.
    final phoneIds = await PhoneAiSupport.instance.isAvailable()
        ? {
            AppConstants.transcriptionModelLocal,
            for (final p in AppConstants.localTextPicks.values) ...[p.tags, p.summary],
          }
        : const <String>{};
    final validModelIds = {
      ...AppConstants.availableModels.map((m) => m.id),
      ...CustomModelStore.models.map((m) => m.id),
    };
    // A stale built-in id (from before a model-list upgrade) is remapped to
    // its replacement and persisted, so the picker and cost tracking agree.
    // [isPhone]: the phone models this key may also hold.
    Future<String> validModel(String key, String fallback, {bool Function(String id)? isPhone}) async {
      final stored = prefs.getString(key);
      if (stored == null) return fallback;
      if (validModelIds.contains(stored) || ((isPhone?.call(stored) ?? false) && phoneIds.contains(stored))) {
        return stored;
      }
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
      final isPhonePick = stored == AppConstants.transcriptionModelLocal && phoneIds.contains(stored);
      if (validTranscriptionModelIds.contains(stored) || isPhonePick) return stored;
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
    if (apiKeys[ApiProvider.openai]!.isNotEmpty && (apiKeys[ApiProvider.gemini]!.isEmpty || installedBefore)) {
      for (final (key, model, providerKey) in [
        (_keyDefaultTranscriptionModel, AppConstants.transcriptionModelDiarize, PrefKeys.voiceProvider),
        (_keyDefaultChatModel, AppConstants.openAiTextModel, PrefKeys.textProvider),
        (_keyDefaultSummaryModel, AppConstants.openAiTextModel, null),
        (_keyDefaultTagModel, AppConstants.openAiTextModel, null),
      ]) {
        if (prefs.getString(key) != null) continue;
        // Never a new pick on a model OpenAI has switched off: a fresh
        // install keeps the default, which asks for its key. (In use before
        // 1.1.2, OpenAI's was their model: it stays, and says it ended.)
        if (!installedBefore && speechModelEnded(model)) continue;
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
      apiKeys: Map.unmodifiable(apiKeys),
      bedrockRegion: ApiConfig.offeredBedrockRegion(prefs.get(_keyBedrockRegion)) ?? ApiConfig.defaultBedrockRegion,
      // Unset: the provider of the transcription model in use.
      voiceProvider: ApiProvider.fromId(prefs.getString(PrefKeys.voiceProvider)) ??
          [...AppConstants.transcriptionModels, ...AppConstants.phoneModels]
              .firstWhere((m) => m.id == transcriptionModel)
              .apiProvider,
      // Unset: the provider of the chat model in use.
      textProvider: ApiProvider.fromId(prefs.getString(PrefKeys.textProvider)) ??
          ApiProvider.fromId(ApiPricing.getProvider(chatModel)) ??
          ApiProvider.gemini,
      defaultChatModel: chatModel,
      defaultSummaryModel: await validModel(_keyDefaultSummaryModel, AppConstants.defaultSummaryModel,
          isPhone: isLocalSummaryModel),
      defaultTranscriptionModel: transcriptionModel,
      autoTranscribe: prefs.getBool(_keyAutoTranscribe) ?? false,
      storageFolder: prefs.getString(_keyStorageFolder) ?? '',
      autoTag: prefs.getBool(_keyAutoTag) ?? true,
      defaultTagModel: await validModel(_keyDefaultTagModel, AppConstants.defaultTagModel, isPhone: isLocalTagModel),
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
      saveOnFollowUps: prefs.getBool(PrefKeys.saveOnFollowUps) ?? true,
      // Unset or blank (a settings file's '') is the default, never saved,
      // so a fresh install follows the default file.
      roughNotesPrompt: switch (prefs.getString(PrefKeys.roughNotesPrompt)) {
        final saved? when saved.trim().isNotEmpty => saved,
        _ => null,
      },
      // Unset or blank is the default for the switch, like the Rough notes
      // prompt; the cloud Tagging prompt is never copied here.
      localTagPrompt: switch (prefs.getString(PrefKeys.localTagPrompt)) {
        final saved? when saved.trim().isNotEmpty => saved,
        _ => null,
      },
      // Unset: Whole recording.
      localTagsFirstPartOnly: prefs.getBool(PrefKeys.localTagsFirstPartOnly) ?? false,
    );
  }

  /// [key] is a provider's [ApiProvider.secureStorageKey] (saved to secure
  /// storage) or a pref name such as [PrefKeys.bedrockRegion].
  Future<void> saveApiKey(String key, String value) async {
    final provider = _providerByStorageKey[key];
    if (provider != null) {
      await secureStorage.write(key: key, value: value);
    } else {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    }
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(provider != null
        ? current.copyWith(apiKeys: Map.unmodifiable({...current.apiKeys, provider: value}))
        : key == _keyBedrockRegion
            ? current.copyWith(bedrockRegion: value)
            : current);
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

  /// Settings › Prompts › Rough notes.
  Future<void> setRoughNotesPrompt(String prompt) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.roughNotesPrompt, prompt);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(roughNotesPrompt: prompt));
  }

  /// Settings › Prompts › Local tagging prompt.
  Future<void> setLocalTagPrompt(String prompt) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.localTagPrompt, prompt);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(localTagPrompt: prompt));
  }

  /// Settings › Local inference › Long recordings; used from the next tag run.
  Future<void> setLocalTagsFirstPartOnly(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(PrefKeys.localTagsFirstPartOnly, value);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(localTagsFirstPartOnly: value));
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

  /// Used from the next question sent.
  Future<void> setSaveOnFollowUps(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(PrefKeys.saveOnFollowUps, value);
    final current = state.valueOrNull ?? const SettingsState();
    state = AsyncData(current.copyWith(saveOnFollowUps: value));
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

/// Each one-key provider's key in [secure] (everything in secure storage,
/// from one `readAll`); '' when none.
Map<ApiProvider, String> _providerKeysIn(Map<String, String> secure) =>
    {for (final p in ApiProvider.keyed) p: secure[p.secureStorageKey] ?? ''};

/// Every one-key provider's saved key by its secure-storage name ('' when
/// none), plus [PrefKeys.bedrockRegion] (null when unset or
/// not one holo offers). Read fresh on each call (one secure-storage call),
/// so a job sees a key saved a moment ago.
Future<Map<String, String?>> loadApiKeysSecure() async {
  final prefs = await SharedPreferences.getInstance();
  final secure = await secureStorage.readAll();
  // Custom-model keys ride along: a job can start before main's unawaited
  // CustomModelKeys.load() or the settings load has filled them (E13).
  CustomModelKeys.loadFrom(secure[CustomModelKeys.storageKey]);
  final keys = _providerKeysIn(secure);
  return {
    for (final e in keys.entries) e.key.secureStorageKey: e.value,
    PrefKeys.bedrockRegion: ApiConfig.offeredBedrockRegion(prefs.get(PrefKeys.bedrockRegion)),
  };
}

/// Every saved key as a [ProviderKeys], for code without a Riverpod ref
/// (background managers).
Future<ProviderKeys> loadProviderKeys() async {
  final keys = await loadApiKeysSecure();
  return ProviderKeys.fromMap(
    {for (final p in ApiProvider.keyed) p: keys[p.secureStorageKey]},
    bedrockRegion: keys[PrefKeys.bedrockRegion],
  );
}
