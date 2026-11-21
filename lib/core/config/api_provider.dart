import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/holo_icon.dart';

/// The six services the app can hold a key for, in the order Settings ›
/// API keys lists them ([keyed]), plus [openaiCompatible]: custom models at
/// an address the user entered, each with its own key (saved in Settings ›
/// Custom models, never on the API keys page). Re-exported by
/// `core/services/key_health.dart`.
///
/// `id` doubles as the `usage_logs.provider` value and the `AIModel.provider`
/// string, so it must never change.
enum ApiProvider {
  openai(
    'openai',
    'OpenAI',
    longLabel: 'OpenAI',
    speech: true,
    text: true,
    icon: HoloIcons.globe,
    defaultTextModel: AppConstants.openAiTextModel,
    defaultSpeechModel: AppConstants.transcriptionModelDiarize,
    keyLabel: 'OpenAI API key',
    keyPlaceholder: 'sk-…',
    keyHelp: 'Used for transcription, summaries and chat.',
    keyWhere: 'Find it at platform.openai.com → API keys.',
    keyUrl: 'https://platform.openai.com/api-keys',
    keyNoneHint: 'Not added · transcripts, summaries and chat',
    keyRejectedMessage:
        'OpenAI didn’t accept this key. Check that you copied all of it. It starts with “sk-”.',
    keyForms: [('sk-', 20)],
  ),
  anthropic(
    'anthropic',
    'Anthropic',
    longLabel: 'Anthropic',
    speech: false,
    text: true,
    icon: HoloIcons.prompt,
    defaultTextModel: AppConstants.anthropicHaiku,
    keyLabel: 'Anthropic API key',
    keyPlaceholder: 'sk-ant-…',
    keyHelp: 'Get a key at console.anthropic.com.',
    keyWhere: 'Find it at console.anthropic.com → API keys.',
    keyUrl: 'https://console.anthropic.com/settings/keys',
    keyNoneHint: 'Not added · Claude summaries and chat',
    keyRejectedMessage:
        'Anthropic didn’t accept this key. Create a new one at console.anthropic.com and paste it here.',
    // Keys start with `sk-ant-`, but only as a hint: `GET /v1/models` decides.
    keyForms: [('sk-ant-', 20)],
    keyFormatStrict: false,
  ),
  gemini(
    'gemini',
    'Gemini',
    longLabel: 'Google Gemini',
    speech: true,
    text: true,
    icon: HoloIcons.sun,
    defaultTextModel: AppConstants.geminiFlashLite,
    defaultSpeechModel: AppConstants.transcriptionModelGemini,
    keyLabel: 'Google Gemini API key',
    keyPlaceholder: 'AIza… or AQ.…',
    keyHelp: 'Used for transcription, summaries and chat. Recommended. Get a key at aistudio.google.com.',
    keyWhere: 'Get a key at aistudio.google.com.',
    keyUrl: 'https://aistudio.google.com/apikey',
    keyNoneHint: 'Not added · transcripts, summaries and chat',
    keyRejectedMessage:
        'Google didn’t accept this key. Create a new one in AI Studio and paste it here.',
    // Google issues two forms: "AIza…" (39 characters) and the newer
    // "AQ.…" (53 seen); both go in the x-goog-api-key header.
    keyForms: [('AIza', 30), ('AQ.', 40)],
  ),
  openrouter(
    'openrouter',
    'OpenRouter',
    longLabel: 'OpenRouter',
    speech: false,
    text: true,
    icon: HoloIcons.share,
    defaultTextModel: AppConstants.openRouterDeepSeek,
    keyLabel: 'OpenRouter API key',
    keyPlaceholder: 'sk-or-v1-…',
    keyHelp: 'Get a key at openrouter.ai/keys.',
    keyWhere: 'Get a key at openrouter.ai/keys.',
    keyUrl: 'https://openrouter.ai/keys',
    keyNoneHint: 'Not added · hundreds of models with one key',
    keyRejectedMessage:
        'OpenRouter didn’t accept this key. Create a new one at openrouter.ai/keys and paste it here.',
    // OpenRouter documents `sk-or-v1-` + 64 hex, but only as a convention:
    // the shape is a hint, never a reason to refuse. `GET /api/v1/key` decides.
    keyForms: [('sk-or-v1-', 20)],
    keyFormatStrict: false,
  ),
  bedrock(
    'bedrock',
    'Bedrock',
    longLabel: 'AWS Bedrock',
    speech: false,
    text: true,
    icon: HoloIcons.cpu,
    defaultTextModel: 'global.anthropic.claude-haiku-5-5',
    keyLabel: 'AWS Bedrock API key',
    keyPlaceholder: 'Paste key',
    keyHelp: 'Optional. Adds Claude and other Bedrock models.',
    keyWhere: 'Create one in the AWS console under Bedrock → API keys.',
    keyUrl: 'https://console.aws.amazon.com/bedrock/home#/api-keys',
    keyNoneHint: 'Not added · Claude and other Bedrock models',
    keyRejectedMessage:
        'AWS didn’t accept this key. Check the key and that Bedrock is enabled in the selected region.',
    keyForms: [('', 16)],
  ),
  meta(
    'meta',
    'Meta',
    longLabel: 'Meta',
    speech: true,
    text: false,
    icon: HoloIcons.captions,
    defaultSpeechModel: AppConstants.transcriptionModelMuse,
    keyLabel: 'Meta API key',
    keyPlaceholder: 'Paste key',
    keyHelp: 'Optional. For Muse Voice Transcribe. Get a key at dev.meta.ai.',
    keyWhere: 'Create one at dev.meta.ai.',
    keyUrl: 'https://dev.meta.ai',
    keyNoneHint: 'Not added · Muse Voice Transcribe',
    keyRejectedMessage:
        'Meta didn’t accept this key. Create a new one at dev.meta.ai and paste it here.',
    keyForms: [('', 12)],
  ),
  deepgram(
    'deepgram',
    'Deepgram',
    longLabel: 'Deepgram',
    speech: true,
    text: false,
    icon: HoloIcons.waveform,
    defaultSpeechModel: AppConstants.transcriptionModelDeepgram,
    keyLabel: 'Deepgram API key',
    keyPlaceholder: 'Paste key',
    keyHelp: 'Optional. For Deepgram Nova-3. Get a key at console.deepgram.com.',
    keyWhere: 'Create one at console.deepgram.com → API Keys.',
    keyUrl: 'https://console.deepgram.com',
    keyNoneHint: 'Not added · Deepgram Nova-3',
    keyRejectedMessage:
        'Deepgram didn’t accept this key. Create a new one at console.deepgram.com and paste it here.',
    // Deepgram documents no key shape, so this is only a hint:
    // `GET /v1/projects` decides.
    keyForms: [('', 12)],
    keyFormatStrict: false,
  ),

  /// Custom models at any OpenAI-compatible address (Groq, Together, a
  /// self-hosted server…). Text only. The key belongs to the model's base
  /// URL (`CustomModelKeys`), so it is not one of the [keyed] providers:
  /// `ProviderKeys[openaiCompatible]` is always null; use
  /// `ProviderKeys.forModel`.
  openaiCompatible(
    'openai_compatible',
    'OpenAI-compatible',
    longLabel: 'OpenAI-compatible',
    speech: false,
    text: true,
    icon: HoloIcons.sliders,
    keyLabel: 'API key',
    keyPlaceholder: 'Paste key',
    keyHelp: 'Sent only to the address you entered.',
    keyWhere: 'Find it in your provider’s console.',
    keyUrl: '',
    keyNoneHint: 'Not added',
    keyRejectedMessage: 'The key was refused. Check that you copied all of it.',
    keyForms: [('', 1)],
    keyFormatStrict: false,
    perModelKey: true,
  );

  const ApiProvider(
    this.id,
    this.label, {
    required this.longLabel,
    required this.speech,
    required this.text,
    required this.icon,
    this.defaultTextModel,
    this.defaultSpeechModel,
    required this.keyLabel,
    required this.keyPlaceholder,
    required this.keyHelp,
    required this.keyWhere,
    required this.keyUrl,
    required this.keyNoneHint,
    required this.keyRejectedMessage,
    required this.keyForms,
    this.keyFormatStrict = true,
    this.perModelKey = false,
  });

  /// True for [openaiCompatible]: each custom model's base URL has its own
  /// key, kept in Settings › Custom models rather than Settings › API keys.
  final bool perModelKey;

  /// Same strings `ApiPricing.getProvider` returns.
  final String id;

  /// Short user-facing name ("OpenAI key stopped working", price bubble).
  final String label;

  /// Full name for rows and menu groups ("Google Gemini", "AWS Bedrock").
  final String longLabel;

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
  final String keyLabel;
  final String keyPlaceholder;
  final String keyHelp;
  final String keyWhere;
  final String keyUrl;
  final String keyNoneHint;
  final String keyRejectedMessage;

  /// Local format check: the key must match one of these forms, each a
  /// prefix (may be empty) and the shortest length a key of that form has.
  final List<(String prefix, int minLength)> keyForms;

  /// True when this provider's keys start with something known (Gemini:
  /// "AIza" or "AQ.") and [key] starts with none of them.
  bool hasWrongPrefix(String key) {
    final k = key.trim();
    return keyForms.every((f) => f.$1.isNotEmpty && !k.startsWith(f.$1));
  }

  /// True when a key that fails [looksLikeKey] is refused without a request
  /// (the wrong provider's key). False means the shape is only a hint:
  /// show [keyFormatError] softly and let the service decide.
  final bool keyFormatStrict;

  /// flutter_secure_storage key that holds this provider's API key.
  String get secureStorageKey => '${id}_api_key';

  /// The providers with one key each, as Settings › API keys lists them
  /// (everything but [openaiCompatible]).
  static List<ApiProvider> get keyed =>
      values.where((p) => !p.perModelKey).toList(growable: false);

  /// Providers offered for "Turn speech into text", in menu order.
  static List<ApiProvider> get speechProviders =>
      values.where((p) => p.speech).toList(growable: false);

  /// Providers offered for "Summaries, chat and tags", in menu order
  /// (onboarding's choice; custom OpenAI-compatible models aren't one).
  static List<ApiProvider> get textProviders =>
      values.where((p) => p.text && !p.perModelKey).toList(growable: false);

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
