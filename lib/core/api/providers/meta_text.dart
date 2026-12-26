import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/providers/openai_text.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';

/// Meta Model API (Muse Ember): the OpenAI chat API at api.meta.ai, signed
/// with the Meta key (dev.meta.ai/docs/protocols/chat-completions), and the
/// Responses API for a chat answer that tells its thinking. Meta
/// caches prompt prefixes by itself, bills no cache write and offers no
/// opt-out, so a one-off request sends nothing extra (providers.json has no
/// `noCacheFields` for Meta).
class MetaText extends OpenAiText {
  MetaText(String apiKey)
      : super.wrapping(OpenAIClient(
          apiKey: apiKey,
          baseUrl: ApiConfig.metaBaseUrl,
          provider: ApiProvider.meta,
          chatPath: ApiConfig.metaChatPath,
          connectTimeout: ApiConfig.metaConnectTimeout,
          receiveTimeout: ApiConfig.metaReceiveTimeout,
        ));
}
