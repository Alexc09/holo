import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';

/// One row of OpenRouter's `GET /api/v1/models` list. Prices are USD per 1M
/// tokens (OpenRouter publishes USD per token as strings).
class OpenRouterModelInfo {
  final String id;
  final String name;
  final double inputPerMillion;
  final double outputPerMillion;

  const OpenRouterModelInfo({
    required this.id,
    required this.name,
    required this.inputPerMillion,
    required this.outputPerMillion,
  });

  static OpenRouterModelInfo? fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String?;
    if (id == null || id.isEmpty) return null;
    final pricing = json['pricing'];
    double perMillion(Object? v) {
      final perToken = v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0;
      return perToken * 1000000;
    }

    return OpenRouterModelInfo(
      id: id,
      name: (json['name'] as String?)?.trim().isNotEmpty == true ? (json['name'] as String).trim() : id,
      inputPerMillion: pricing is Map ? perMillion(pricing['prompt']) : 0,
      outputPerMillion: pricing is Map ? perMillion(pricing['completion']) : 0,
    );
  }
}

/// OpenRouter: OpenAI's chat-completions shape at `https://openrouter.ai/api/v1`
/// with `Authorization: Bearer sk-or-…`. Model ids are `maker/model`. Chat
/// and streaming come from [OpenAIClient]; this adds the model list with
/// OpenRouter's prices.
class OpenRouterClient extends OpenAIClient {
  OpenRouterClient({required super.apiKey})
      : super(
          baseUrl: ApiConfig.openRouterBaseUrl,
          provider: ApiProvider.openrouter,
          headers: ApiConfig.openRouterHeaders,
          chatPath: ApiConfig.openRouterChatPath,
        );

  /// Every model OpenRouter offers, with prices. Public endpoint (no key
  /// needed: construct with `apiKey: ''` and no Authorization header is
  /// sent), so it also works before the user has pasted one.
  Future<List<OpenRouterModelInfo>> listModels() async {
    final response = await dio.get<Map<String, dynamic>>(ApiConfig.openRouterModelsPath);
    return parseModelList(response.data ?? const {});
  }

  /// Prices for one model id, or null when OpenRouter doesn't list it. For
  /// the custom-model tray ("fetch prices").
  Future<(double input, double output)?> fetchModelPricing(String id) async {
    final wanted = id.trim();
    for (final m in await listModels()) {
      if (m.id == wanted) return (m.inputPerMillion, m.outputPerMillion);
    }
    return null;
  }

  static List<OpenRouterModelInfo> parseModelList(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is! List) return const [];
    return [
      for (final row in data)
        if (row is Map<String, dynamic>) ?OpenRouterModelInfo.fromJson(row),
    ];
  }
}
