/// Central registry of all SharedPreferences keys used in the app.
///
/// These string values are the on-disk persistence contract: changing any of
/// them silently abandons users' existing saved settings. Keep the values
/// exactly as they were when first shipped.
///
/// (API keys are NOT here — those live in flutter_secure_storage.)
class PrefKeys {
  PrefKeys._();

  // Onboarding
  static const onboardingComplete = 'onboarding_complete';

  /// Written once, at the first launch of 1.1.2 or later: true when onboarding
  /// was already done (holo was in use before 1.1.2 made Gemini the default),
  /// false on a fresh install. Not exported in backups.
  static const installedBefore112 = 'installed_before_1_1_2';

  // Recording / transcription
  static const autoTranscribe = 'auto_transcribe';
  static const storageFolder = 'storage_folder';
  static const maxConcurrentChunks = 'max_concurrent_chunks';

  /// String, `RecordingQuality.id`: 'standard' (mono 64 kbps, the default
  /// when unset) or 'high' (stereo 128 kbps). Settings › Storage & backup;
  /// read when a recording starts. Exported.
  static const recordingQuality = 'recording_quality';

  // Home organization
  static const customFolders = 'custom_folders';
  static const folderOrder = 'folder_order';
  static const sortOrder = 'sort_order';

  // Models
  static const defaultChatModel = 'default_chat_model';
  static const defaultSummaryModel = 'default_summary_model';

  /// Settings › Models & defaults › Language for AI notes: a `kSummaryLanguages`
  /// label, or '' / unset for "Same as the recording". Exported.
  static const summaryLanguage = 'summary_language';
  static const defaultTagModel = 'default_tag_model';

  /// bool, default true. The Chat model menu's "Save on follow-up
  /// questions" (Claude models only): cache the transcript so questions
  /// within 5 minutes cost less. One app-wide switch for the recording
  /// chat and Ask across recordings. Exported.
  static const saveOnFollowUps = 'save_on_follow_ups';
  static const defaultTranscriptionModel = 'default_transcription_model';
  static const customModels = 'custom_models';

  // Tags
  static const configuredTags = 'configured_tags';
  static const allowAiSuggestedTags = 'allow_ai_suggested_tags';
  static const autoTag = 'auto_tag';

  // Prompts
  static const summaryPrompt = 'summary_prompt';
  static const tagPrompt = 'tag_prompt';

  /// The per-part instruction of Rough notes on the phone ('' or unset =
  /// the default). Exported.
  static const roughNotesPrompt = 'rough_notes_prompt';

  /// Settings › Prompts › Local tagging prompt, for the local text models
  /// ('' or unset = the default for the "Let AI suggest new tags" switch).
  /// Exported.
  static const localTagPrompt = 'local_tag_prompt';

  /// bool, default false. Settings › Local inference › Long recordings:
  /// true = "First 15 minutes only" (one tag + gist request on the first
  /// excerpt), false or unset = "Whole recording" (every part, then the
  /// merge or vote). Exported.
  static const localTagsFirstPartOnly = 'local_tags_first_part_only';

  // Theme / appearance
  static const appThemeMode = 'app_theme_mode';

  /// bool, default false. Every glass surface turns solid (no blur) and
  /// toasts use the solid `inverse` colour. Read through
  /// `reduceTransparencyProvider` / `context.holo.solidGlass`.
  static const reduceTransparency = 'reduce_transparency';

  // Summaries
  /// bool, default false. Start a summary with the default summary model as
  /// soon as a transcription finishes (like auto-tag).
  static const autoSummary = 'auto_summary';

  // Privacy (Play Store prominent disclosure). Per install: never imported
  // from a settings file — consent must be given on this device.
  /// bool. true = the user tapped "Agree & continue"; false = declined
  /// (record-only mode); missing = never asked.
  static const dataUseConsent = 'data_use_consent';

  /// String, ISO-8601 time of the last answer to the data-use step.
  static const dataUseConsentAt = 'data_use_consent_at';

  // Search
  /// `List<String>`, newest first, at most 5 entries.
  static const recentSearches = 'recent_searches';

  // Folders
  /// String: JSON object `{folderName: lastUsedEpochMs}`, updated when a
  /// recording is moved into or recorded to a folder. Drives the 6 most
  /// recently used folder chips on Home.
  static const folderLastUsed = 'folder_last_used';

  // Export
  /// String: Android SAF tree URI of the folder "Save to device" writes
  /// transcript exports to (persisted permission). Per install, not exported.
  static const exportFolderUri = 'export_folder_uri';

  /// String: path of the folder "Save to phone" last saved a backup, a
  /// settings file or a voice profile file to, offered again next time.
  /// Per install, not exported (Import settings never changes it).
  static const saveToPhoneFolder = 'save_to_phone_folder';

  /// String, iPhone only: the name Files shows for [saveToPhoneFolder]
  /// ("On My iPhone"), which its path doesn't tell. Per install, not exported.
  static const saveToPhoneFolderName = 'save_to_phone_folder_name';

  // Key health: String, JSON-encoded last auth failure of a provider's key,
  // removed when the key works again or is edited. Per install, not exported.
  static const keyStatusOpenai = 'key_status_openai';
  static const keyStatusBedrock = 'key_status_bedrock';
  static const keyStatusMeta = 'key_status_meta';
  static const keyStatusGemini = 'key_status_gemini';
  static const keyStatusOpenrouter = 'key_status_openrouter';

  /// `key_status_<providerId>` for `openai` / `gemini` / `openrouter` /
  /// `bedrock` / `meta`.
  static String keyStatus(String providerId) => 'key_status_$providerId';

  // Bedrock
  static const bedrockRegion = 'bedrock_region';

  // Providers picked in onboarding ("Choose your AI"): `ApiProvider.id`
  // strings, default 'openai'. Exported with settings.
  /// String: provider for "Turn speech into text" (openai / gemini / meta).
  static const voiceProvider = 'voice_provider';

  /// String: provider for "Summaries, chat and tags" (openai / gemini /
  /// openrouter / bedrock).
  static const textProvider = 'text_provider';

  /// bool: the one-time "Turn on notifications to know when it's ready" hint
  /// on a transcription start has been shown (QA B5). Per install, not
  /// exported.
  static const notificationHintShown = 'notification_hint_shown';

  /// String list (JSON each): recordings the microphone is writing right
  /// now, from start until their row is saved or they are discarded
  /// (RecordingJournal). One left over at the next start means the process
  /// died mid-recording: its audio is added to the library. Not exported.
  static const recordingsInProgress = 'recordings_in_progress';

  // Voice profiles
  /// bool, default true. Settings › Models & defaults › "Ask for known
  /// speakers": after a stop with Auto-transcribe on, ask who was in the
  /// recording (only when voice profiles exist). Exported.
  static const askWhoWasSpeaking = 'ask_who_was_speaking';

  /// bool: the "Before you save" voice reminder was accepted (VoiceConsent).
  /// Per install, not exported.
  static const voiceConsentSeen = 'voice_consent_seen';

  // Phone AI (1.1.8). The models are per phone, so none of these is
  // exported; a 1.1.7 install has none of them.

  /// String: JSON of `LocalAiSettings` (CPU threads, speech model, speaker
  /// detection and its tunables, tags on the GPU).
  static const localAiSettings = 'local_ai_settings';

  /// String list: ids of the phone models the user tapped Download on that
  /// haven't finished (they resume on Wi-Fi without another tap).
  static const localModelDownloads = 'local_model_downloads';

  /// String list: ids of phone models the user paused (Resume carries on
  /// from the partial file).
  static const localModelsPaused = 'local_models_paused';

  /// bool: phone model downloads may use mobile data (Settings › Local
  /// inference › Use mobile data). Off or missing: Wi-Fi only.
  static const localUseMobileData = 'local_use_mobile_data';

  /// String: where AI runs, 'phone' | 'cloud' | 'both' (`AiPlace`).
  /// Missing (every 1.1.7 install): worked out once from the saved models,
  /// which gives 'cloud'.
  static const aiPlace = 'ai_place';

  /// Strings: the cloud speech-to-text and tag models picked last, put back
  /// when AI moves to the cloud.
  static const cloudTranscriptionModel = 'cloud_transcription_model';
  static const cloudTagModel = 'cloud_tag_model';

  /// String: the cloud summary model picked last, put back when AI moves to
  /// the cloud over a phone Summaries pick.
  static const cloudSummaryModel = 'cloud_summary_model';

  /// Every key that holds a saved text model's id: the chat, summary and tag
  /// defaults and the remembered cloud picks.
  static const textModelPicks = [defaultChatModel, defaultSummaryModel, defaultTagModel, cloudTagModel, cloudSummaryModel];

  /// String: JSON of the last GPU check (`GpuInfo` and when).
  static const localGpuCheck = 'local_gpu_check';

  /// String: JSON {recording id: [note names]}, the notes a recording shows
  /// about on-phone AI (`LocalNote`: language miss, little speech).
  static const localRecordingNotes = 'local_recording_notes';

  /// String: JSON {recording id: 'xasr' | 'senseVoice'}, the phone speech
  /// model that made each transcript.
  static const localSpeechModels = 'local_speech_models';

  /// String: JSON {recording id: transcription model} for a transcription
  /// started with a model of its own ("Transcribe with Gemini"), so Retry
  /// uses it again.
  static const transcriptionRetryModels = 'transcription_retry_models';

  /// String list: recordings whose transcription Stop was tapped for and
  /// hadn't ended yet. An app kill before it ended leaves the recording
  /// stopped at the next start, not "Stopped when the app closed".
  static const transcriptionStopsAsked = 'transcription_stops_asked';

  /// String list: recordings with a tag run on the phone working now. A kill
  /// before it ended leaves the id, and the next start shows "Tagging
  /// stopped because holo was closed" on the recording.
  static const phoneTagRunsRunning = 'phone_tag_runs_running';

  /// String list: recordings with a phone summary being written now; a kill
  /// before it ended shows the summary as stopped when the app closed.
  static const phoneSummariesRunning = 'phone_summaries_running';
}
