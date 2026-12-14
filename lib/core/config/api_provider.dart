import 'package:holo/core/config/provider_facts.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/holo_icon.dart';

/// The seven services the app can hold a key for, in the order Settings ›
/// API keys lists them ([keyed]), plus [openaiCompatible]: custom models at
/// an address the user entered, each with its own key (saved in Settings ›
/// Custom models, never on the API keys page), and [local], the phone
/// itself, which needs no key. Re-exported by
/// `core/services/key_health.dart`.
///
/// `id` doubles as the `usage_logs.provider` value and the `AIModel.provider`
/// string, so it must never change.
enum ApiProvider {
  openai(
    'openai',
    speech: true,
    text: true,
    icon: HoloIcons.globe,
    defaultTextModel: AppConstants.openAiTextModel,
    defaultSpeechModel: AppConstants.transcriptionModelDiarize,
  ),
  anthropic(
    'anthropic',
    speech: false,
    text: true,
    icon: HoloIcons.prompt,
    defaultTextModel: AppConstants.anthropicHaiku,
  ),
  gemini(
    'gemini',
    speech: true,
    text: true,
    icon: HoloIcons.sun,
    defaultTextModel: AppConstants.geminiFlashLite,
    defaultSpeechModel: AppConstants.transcriptionModelGeminiTranscribe1,
  ),
  openrouter(
    'openrouter',
    speech: false,
    text: true,
    icon: HoloIcons.share,
    defaultTextModel: AppConstants.openRouterDeepSeek,
  ),
  bedrock(
    'bedrock',
    speech: false,
    text: true,
    icon: HoloIcons.cpu,
    defaultTextModel: 'global.anthropic.claude-haiku-5-5',
  ),
  meta(
    'meta',
    speech: true,
    text: true,
    icon: HoloIcons.captions,
    defaultTextModel: AppConstants.metaMuseEmber,
    defaultSpeechModel: AppConstants.transcriptionModelMuse,
  ),
  deepgram(
    'deepgram',
    speech: true,
    text: false,
    icon: HoloIcons.waveform,
    defaultSpeechModel: AppConstants.transcriptionModelDeepgram,
  ),

  /// Custom models at any OpenAI-compatible address (Groq, Together, a
  /// self-hosted server…). Text only. The key belongs to the model's base
  /// URL (`CustomModelKeys`), so it is not one of the [keyed] providers:
  /// `ProviderKeys[openaiCompatible]` is always null; use
  /// `ProviderKeys.forModel`.
  openaiCompatible(
    'openai_compatible',
    speech: false,
    text: true,
    icon: HoloIcons.sliders,
    perModelKey: true,
  ),

  /// The phone itself (1.1.8): speech to text with sherpa-onnx, tags and
  /// gists with LiteRT-LM, offline and free. No key, no address, nothing
  /// sent. Never a cloud choice: it is in none of [keyed], [speechProviders]
  /// and [textProviders], and its models (models.json `phoneModels`) are
  /// offered only where `PhoneAiSupport` says this phone can run them.
  local(
    'local',
    speech: true,
    text: true,
    icon: HoloIcons.cpu,
    needsKey: false,
  );

  const ApiProvider(
    this.id, {
    required this.speech,
    required this.text,
    required this.icon,
    this.defaultTextModel,
    this.defaultSpeechModel,
    this.perModelKey = false,
    this.needsKey = true,
  });

  /// False for [local]: nothing to add, nothing sent anywhere.
  final bool needsKey;

  /// True for [openaiCompatible]: each custom model's base URL has its own
  /// key, kept in Settings › Custom models rather than Settings › API keys.
  final bool perModelKey;

  /// Same strings `ApiPricing.getProvider` returns.
  final String id;

  /// This provider's names, key help and key shapes, from
  /// assets/config/providers.json.
  ProviderFacts get _facts => providerFacts.of(this);

  /// Short user-facing name ("OpenAI key stopped working", price bubble).
  String get label => _facts.label;

  /// Full name for rows and menu groups ("Google Gemini", "AWS Bedrock").
  String get longLabel => _facts.longLabel;

  /// Offers speech to text.
  final bool speech;

  /// Offers summaries, chat and tags.
  final bool text;

  /// Row glyph in Settings › API keys and onboarding's "Choose your AI":
  /// generic icons, no brand logos.
  final HoloIcons icon;

  /// The text model (chat, summaries, tags) picked when this provider is
  /// chosen for "Summaries, chat and tags": the cheapest tier (D-S11).
  /// Null without text models (`AppConstants.defaultTextModelFor` then
  /// falls back to Gemini's).
  final String? defaultTextModel;

  /// The speech model picked when this provider is chosen for "Turn speech
  /// into text". Null without speech models
  /// (`AppConstants.defaultTranscriptionModelFor` falls back to Gemini's).
  final String? defaultSpeechModel;

  // Key tray / onboarding copy.
  String get keyLabel => _facts.key.label;
  String get keyPlaceholder => _facts.key.placeholder;
  String get keyHelp => _facts.key.help;
  String get keyWhere => _facts.key.where;

  /// Where the user gets a key; "" for none (OpenAI-compatible).
  String get keyUrl => _facts.key.pageUrl;
  String get keyNoneHint => _facts.key.noneHint;
  String get keyRejectedMessage => _facts.key.rejectedMessage;

  /// Local format check: the key must match one of these forms, each a
  /// prefix (may be empty) and the shortest length a key of that form has.
  List<(String prefix, int minLength)> get keyForms => _facts.key.forms;

  /// True when this provider's keys start with something known (Gemini:
  /// "AIza" or "AQ.") and [key] starts with none of them.
  bool hasWrongPrefix(String key) {
    final k = key.trim();
    return keyForms.every((f) => f.$1.isNotEmpty && !k.startsWith(f.$1));
  }

  /// True when a key that fails [looksLikeKey] is refused without a request
  /// (the wrong provider's key). False means the shape is only a hint:
  /// show [keyFormatError] softly and let the service decide.
  bool get keyFormatStrict => _facts.key.formatIsStrict;

  /// flutter_secure_storage key that holds this provider's API key.
  String get secureStorageKey => '${id}_api_key';

  /// The providers with one key each, as Settings › API keys lists them
  /// (everything but [openaiCompatible] and [local]).
  static List<ApiProvider> get keyed =>
      values.where((p) => !p.perModelKey && p.needsKey).toList(growable: false);

  /// Cloud providers offered for "Turn speech into text", in menu order
  /// (the phone is not one: where AI runs is its own choice).
  static List<ApiProvider> get speechProviders =>
      values.where((p) => p.speech && p.needsKey).toList(growable: false);

  /// Providers offered for "Summaries, chat and tags", in menu order
  /// (onboarding's choice; custom OpenAI-compatible models and the phone
  /// aren't one).
  static List<ApiProvider> get textProviders =>
      values.where((p) => p.text && !p.perModelKey && p.needsKey).toList(growable: false);

  static ApiProvider? fromId(String? id) {
    for (final p in values) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// True when [key] has this provider's shape. No
  /// network; a plausible key can still be rejected by the service.
  bool looksLikeKey(String key) {
    final k = key.trim();
    return keyForms.any((f) => k.startsWith(f.$1) && k.length >= f.$2);
  }

  /// The red sentence for a key that fails [looksLikeKey], or null.
  String? keyFormatError(String key) {
    final k = key.trim();
    if (k.isEmpty) return 'Paste your $longLabel key first.';
    if (looksLikeKey(k)) return null;
    if (hasWrongPrefix(k)) {
      final starts = keyForms.map((f) => '“${f.$1}”').join(' or ');
      return '$longLabel keys start with $starts. Check that you copied the whole key.';
    }
    return 'That looks too short for a $longLabel key. Check that you copied all of it.';
  }
}
