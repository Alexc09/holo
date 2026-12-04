import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/api/providers/openai_text.dart';
import 'package:holo/core/api/text_model_client.dart';

/// A custom model at an address the user entered, signed with that
/// address's own key. Its client drops `stream_options`, then streaming,
/// for a server that refuses them, so a stream may carry no usage.
class OpenAiCompatibleText extends OpenAiText {
  /// Throws `ArgumentError` for an address that isn't https. [modelId] is
  /// the model ID the server knows (`CustomModel.modelId`), when holo's id
  /// for it differs.
  OpenAiCompatibleText({required String baseUrl, required String apiKey, this.modelId})
      : super.wrapping(
          OpenAICompatibleClient(baseUrl: baseUrl, apiKey: apiKey),
          capabilities: const TextCapabilities(usageInStream: false),
        );

  final String? modelId;

  @override
  String sentModel(TextRequest r) => modelId ?? r.model;
}
