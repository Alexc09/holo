import 'package:holo/core/api/openrouter_client.dart';
import 'package:holo/core/api/providers/openai_text.dart';

/// OpenRouter: the OpenAI chat API at openrouter.ai.
class OpenRouterText extends OpenAiText {
  OpenRouterText(String apiKey) : super.wrapping(OpenRouterClient(apiKey: apiKey));
}
