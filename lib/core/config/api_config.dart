import 'config_reader.dart' show fillTemplate;
import 'api_provider.dart';
import 'provider_facts.dart';

/// Every provider's API address, paths, versions, regions, timeouts and
/// retry settings. The values live in assets/config/providers.json (`api`
/// of each provider, and `chatRetry`); this class names them for the
/// clients, so a client never spells an address or a wait itself.
class ApiConfig {
  ApiConfig._();

  static ApiFacts _api(ApiProvider p) => providerFacts.of(p).api;
  static ApiFacts get _openAi => _api(ApiProvider.openai);
  static ApiFacts get _meta => _api(ApiProvider.meta);
  static ApiFacts get _deepgram => _api(ApiProvider.deepgram);
  static ApiFacts get _gemini => _api(ApiProvider.gemini);
  static ApiFacts get _openRouter => _api(ApiProvider.openrouter);
  static ApiFacts get _anthropic => _api(ApiProvider.anthropic);
  static ApiFacts get _bedrock => _api(ApiProvider.bedrock);

  // OpenAI
  static String get openAiBaseUrl => _openAi.baseUrl;
  static String get openAiChatPath => _openAi.path('chat');
  static String get openAiTranscribePath => _openAi.path('transcribe');
  static String get openAiModelsPath => _openAi.path('models');
  static Duration get openAiConnectTimeout => _openAi.wait('connectTimeout');
  static Duration get openAiReceiveTimeout => _openAi.wait('receiveTimeout');
  // Diarized transcription of a 5-minute chunk can take about as long as the
  // audio itself server-side, so the generic limit was being hit on long
  // recordings. Dio's receiveTimeout also bounds the wait for the first
  // response byte, not just gaps between bytes.
  static Duration get openAiTranscribeReceiveTimeout => _openAi.wait('transcribeReceiveTimeout');

  // Meta Model API: Muse Voice Transcribe, and Muse Ember on its
  // OpenAI-compatible Chat Completions endpoint.
  static String get metaBaseUrl => _meta.baseUrl;
  static String get metaChatPath => _meta.path('chat');
  static String get metaTranscribePath => _meta.path('transcribe');
  static Duration get metaConnectTimeout => _meta.wait('connectTimeout');
  static Duration get metaReceiveTimeout => _meta.wait('receiveTimeout');
  // Same reasoning as openAiTranscribeReceiveTimeout: diarizing a multi-minute
  // chunk takes long enough server-side that the generic limit is not enough.
  static Duration get metaTranscribeReceiveTimeout => _meta.wait('transcribeReceiveTimeout');

  // Deepgram (pre-recorded /v1/listen, header `Authorization: Token <key>`).
  static String get deepgramBaseUrl => _deepgram.baseUrl;
  static String get deepgramListenPath => _deepgram.path('listen');
  static String get deepgramProjectsPath => _deepgram.path('projects');
  static Duration get deepgramConnectTimeout => _deepgram.wait('connectTimeout');
  // Deepgram ends a request that takes over 10 minutes to process with a 504
  // (docs: pre-recorded "Limits"), so waiting longer than that is pointless.
  static Duration get deepgramTranscribeReceiveTimeout => _deepgram.wait('transcribeReceiveTimeout');

  // Google Gemini (REST, bring-your-own-key, header x-goog-api-key)
  static String get geminiBaseUrl => _gemini.baseUrl;
  static Duration get geminiConnectTimeout => _gemini.wait('connectTimeout');
  static Duration get geminiReceiveTimeout => _gemini.wait('receiveTimeout');
  // Transcribing a 20-minute chunk with speaker labels is a long generation.
  static Duration get geminiTranscribeReceiveTimeout => _gemini.wait('transcribeReceiveTimeout');

  static String geminiGenerateUrl(String model) => fillTemplate(_gemini.path('generate'), {'model': model});
  static String geminiStreamUrl(String model) => fillTemplate(_gemini.path('stream'), {'model': model});
  static String get geminiModelsPath => _gemini.path('models');
  // The Interactions API (beta) is the only way to call the Gemini speech
  // models (gemini-3.5-transcribe, gemini-transcribe-1).
  static String get geminiInteractionsPath => _gemini.path('interactions');
  static String get geminiApiRevision => _gemini.version;
  // Files API: audio chunks are uploaded here (resumable protocol), polled at
  // `geminiFilesPath/<name>` until ACTIVE, referenced by `uri` and deleted.
  static String get geminiUploadPath => _gemini.path('upload');
  static String get geminiFilesPath => _gemini.path('files');
  static Duration get geminiFilePollInterval => _gemini.wait('filePollInterval');
  static Duration get geminiFileMaxWait => _gemini.wait('fileMaxWait');
  // A transcription request answered 429 is sent again (same uploaded file)
  // after Google's delay, else [geminiRateLimitDelay], until this much waiting
  // in total. Tier 1 allows 10,000 input tokens a minute (~25 tokens per
  // second of audio, so ~6.7 min of audio a minute; a 20-minute part is
  // ~30,000), so parallel parts can need several minutes to get their turn.
  // At least [geminiRateLimitWait], or this per part of the recording when
  // that is more (GeminiClient.rateLimitWait): a long recording's later parts
  // wait behind the earlier ones. Tier 1 probe 2026-11-12: one 20-min part
  // (30,001 tokens) passes alone; 429s come from parallel bursts.
  static Duration get geminiRateLimitWait => _gemini.wait('rateLimitWait');
  static Duration get geminiRateLimitWaitPerPart => _gemini.wait('rateLimitWaitPerPart');
  static Duration get geminiRateLimitDelay => _gemini.wait('rateLimitDelay');

  // OpenRouter (OpenAI-compatible)
  static String get openRouterBaseUrl => _openRouter.baseUrl;
  static String get openRouterChatPath => _openRouter.path('chat');
  // Optional header OpenRouter uses to name the app in its activity view
  // (HTTP-Referer is also optional; the app has no site to point it at).
  static Map<String, String> get openRouterHeaders => _openRouter.headers;
  static String get openRouterKeyPath => _openRouter.path('key');
  static String get openRouterModelsPath => _openRouter.path('models');

  // Anthropic (Claude API direct, header x-api-key + anthropic-version)
  static String get anthropicBaseUrl => _anthropic.baseUrl;
  static String get anthropicMessagesPath => _anthropic.path('messages');
  static String get anthropicModelsPath => _anthropic.path('models');
  static String get anthropicVersion => _anthropic.version;

  /// The `anthropic-beta` value that turns server-side fallback on.
  static String get anthropicFallbackBeta => _anthropic.fallbackBeta;
  static Duration get anthropicConnectTimeout => _anthropic.wait('connectTimeout');
  // Opus 5.5 and Fable 5.2 always think, so a non-streamed summary of a long
  // transcript can take several minutes before the first byte.
  static Duration get anthropicReceiveTimeout => _anthropic.wait('receiveTimeout');

  // Bedrock
  /// The region a new install and a backup without one use. A Dart const
  /// because `const SettingsState()` needs it; providers_content_test
  /// checks that [bedrockRegions] offers it.
  static const defaultBedrockRegion = 'ap-southeast-1';
  static Duration get bedrockConnectTimeout => _bedrock.wait('connectTimeout');
  // Non-streaming summaries of hour-long transcripts routinely exceed 2 min.
  static Duration get bedrockReceiveTimeout => _bedrock.wait('receiveTimeout');

  /// Regions offered in the Settings dropdown.
  static List<String> get bedrockRegions => _bedrock.regions;

  /// Words in a Bedrock error that mean the model needs AWS review data
  /// retention turned on in this region (providers.json `awsReviewErrors`).
  static List<String> get bedrockAwsReviewErrors => _bedrock.awsReviewErrors;

  /// [region] when holo offers it, else null. The region is part of the host
  /// the key is sent to, so a saved or imported one is only used through this.
  static String? offeredBedrockRegion(Object? region) =>
      region is String && bedrockRegions.contains(region) ? region : null;

  static String bedrockConverseUrl(String region, String modelId) => _bedrockUrl('converse', region, modelId);

  static String bedrockConverseStreamUrl(String region, String modelId) =>
      _bedrockUrl('converseStream', region, modelId);

  /// Throws for a region holo doesn't offer: no address, so no request.
  static String _bedrockUrl(String name, String region, String modelId) {
    if (offeredBedrockRegion(region) == null) {
      throw ArgumentError.value(region, 'region', 'not a Bedrock region holo offers');
    }
    return fillTemplate(_bedrock.url(name), {'region': region, 'model': modelId});
  }

  // Retry for the non-streaming chat calls (OpenAIClient.chatCompletion and
  // BedrockClient.invokeModel): [chatMaxAttempts] attempts in total, the
  // wait doubling from [chatRetryBaseDelay]. Streaming calls are never
  // retried since a retry after partial output would duplicate text.
  // Transcription has its own retry in TranscriptionService.
  static int get chatMaxAttempts => providerFacts.chatRetryMaxAttempts;
  static Duration get chatRetryBaseDelay => providerFacts.chatRetryFirstDelay;

  static Duration chatRetryDelay(int attempt) => chatRetryBaseDelay * (1 << (attempt - 1));
}
