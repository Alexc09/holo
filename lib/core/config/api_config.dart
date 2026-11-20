/// Centralized API endpoint, region, and timeout configuration.
///
/// Previously these were scattered across the API clients and several call
/// sites, and the Bedrock default region had drifted (settings/backup used
/// 'ap-southeast-1' while some fallbacks used 'us-east-1'). The default is
/// unified here on 'ap-southeast-1' to match the value shown in Settings.
class ApiConfig {
  ApiConfig._();

  // OpenAI
  static const openAiBaseUrl = 'https://api.openai.com';
  static const openAiConnectTimeout = Duration(seconds: 30);
  static const openAiReceiveTimeout = Duration(minutes: 5);
  // Diarized transcription of a 5-minute chunk can take about as long as the
  // audio itself server-side, so the generic 5-minute limit was being hit on
  // long recordings. Dio's receiveTimeout also bounds the wait for the first
  // response byte, not just gaps between bytes.
  static const openAiTranscribeReceiveTimeout = Duration(minutes: 20);

  // Meta Muse Voice Transcribe
  static const metaBaseUrl = 'https://api.meta.ai';
  static const metaConnectTimeout = Duration(seconds: 30);
  // Same reasoning as openAiTranscribeReceiveTimeout: diarizing a multi-minute
  // chunk takes long enough server-side that the generic limit is not enough.
  static const metaTranscribeReceiveTimeout = Duration(minutes: 20);

  // Deepgram (pre-recorded /v1/listen, header `Authorization: Token <key>`).
  static const deepgramBaseUrl = 'https://api.deepgram.com';
  static const deepgramConnectTimeout = Duration(seconds: 30);
  // Deepgram ends a request that takes over 10 minutes to process with a 504
  // (docs: pre-recorded "Limits"), so waiting longer than that is pointless.
  static const deepgramTranscribeReceiveTimeout = Duration(minutes: 12);

  // Google Gemini (REST, bring-your-own-key, header x-goog-api-key)
  static const geminiBaseUrl = 'https://generativelanguage.googleapis.com';
  static const geminiConnectTimeout = Duration(seconds: 30);
  static const geminiReceiveTimeout = Duration(minutes: 5);
  // Transcribing a 10-minute chunk with speaker labels is a long generation.
  static const geminiTranscribeReceiveTimeout = Duration(minutes: 20);

  static String geminiGenerateUrl(String model) => '/v1beta/models/$model:generateContent';
  static String geminiStreamUrl(String model) => '/v1beta/models/$model:streamGenerateContent?alt=sse';
  static const geminiModelsPath = '/v1beta/models';
  // The Interactions API (beta) is the only way to call gemini-3.5-transcribe.
  static const geminiInteractionsPath = '/v1beta/interactions';
  static const geminiApiRevision = '2026-05-20';
  // Files API: audio chunks are uploaded here (resumable protocol), polled at
  // `geminiFilesPath/<name>` until ACTIVE, referenced by `uri` and deleted.
  static const geminiUploadPath = '/upload/v1beta/files';
  static const geminiFilesPath = '/v1beta/files';
  static const geminiFilePollInterval = Duration(seconds: 2);
  static const geminiFileMaxWait = Duration(minutes: 5);
  // A transcription request answered 429 is sent again (same uploaded file)
  // after Google's delay, else [geminiRateLimitDelay], until this much waiting
  // in total. Tier 1 allows 10,000 input tokens a minute (~25 tokens per
  // second of audio, so ~6.7 min of audio a minute; a 20-minute part is
  // ~30,000), so parallel parts can need several minutes to get their turn.
  // At least [geminiRateLimitWait], or this per part of the recording when
  // that is more (GeminiClient.rateLimitWait): a long recording's later parts
  // wait behind the earlier ones. Tier 1 probe 2026-11-12: one 20-min part
  // (30,001 tokens) passes alone; 429s come from parallel bursts.
  static const geminiRateLimitWait = Duration(minutes: 15);
  static const geminiRateLimitWaitPerPart = Duration(minutes: 4);
  static const geminiRateLimitDelay = Duration(seconds: 30);

  // OpenRouter (OpenAI-compatible)
  static const openRouterBaseUrl = 'https://openrouter.ai/api/v1';
  // Optional header OpenRouter uses to name the app in its activity view
  // (HTTP-Referer is also optional; the app has no site to point it at).
  static const openRouterHeaders = {'X-Title': 'holo'};
  static const openRouterKeyPath = '/key';
  static const openRouterModelsPath = '/models';

  // Anthropic (Claude API direct, header x-api-key + anthropic-version)
  static const anthropicBaseUrl = 'https://api.anthropic.com';
  static const anthropicMessagesPath = '/v1/messages';
  static const anthropicModelsPath = '/v1/models';
  static const anthropicVersion = '2026-10-21';
  static const anthropicConnectTimeout = Duration(seconds: 30);
  // Opus 5.5 and Fable 5.2 always think, so a non-streamed summary of a long
  // transcript can take several minutes before the first byte.
  static const anthropicReceiveTimeout = Duration(minutes: 10);

  // Bedrock
  static const defaultBedrockRegion = 'ap-southeast-1';
  static const bedrockConnectTimeout = Duration(seconds: 30);
  // Non-streaming summaries of hour-long transcripts routinely exceed 2 min.
  static const bedrockReceiveTimeout = Duration(minutes: 5);

  /// Regions offered in the Settings dropdown.
  static const bedrockRegions = ['us-east-1', 'us-west-2', 'eu-west-1', 'ap-southeast-1'];

  static String bedrockConverseUrl(String region, String modelId) =>
      'https://bedrock-runtime.$region.amazonaws.com/model/$modelId/converse';

  static String bedrockConverseStreamUrl(String region, String modelId) =>
      'https://bedrock-runtime.$region.amazonaws.com/model/$modelId/converse-stream';

  // Retry for the non-streaming chat calls (OpenAIClient.chatCompletion and
  // BedrockClient.invokeModel): 4 attempts total with 3s/6s/12s backoff.
  // Streaming calls are never retried since a retry after partial output
  // would duplicate text. Transcription has its own retry in
  // TranscriptionService.
  static const chatMaxAttempts = 4;
  static const chatRetryBaseDelay = Duration(seconds: 3);

  static Duration chatRetryDelay(int attempt) => chatRetryBaseDelay * (1 << (attempt - 1));
}
