import 'package:holo/core/config/api_provider.dart';

/// Every provider key the app may hold, so services route a request by the
/// model's provider without a per-key parameter. Empty strings count as no
/// key.
class ProviderKeys {
  final String? openai;
  final String? anthropic;
  final String? gemini;
  final String? openrouter;
  final String? bedrock;
  final String? meta;

  /// null → `ApiConfig.defaultBedrockRegion`.
  final String? bedrockRegion;

  const ProviderKeys({
    this.openai,
    this.anthropic,
    this.gemini,
    this.openrouter,
    this.bedrock,
    this.meta,
    this.bedrockRegion,
  });

  static const none = ProviderKeys();

  /// The key for [p], or null when none is saved.
  String? operator [](ApiProvider p) {
    final k = switch (p) {
      ApiProvider.openai => openai,
      ApiProvider.anthropic => anthropic,
      ApiProvider.gemini => gemini,
      ApiProvider.openrouter => openrouter,
      ApiProvider.bedrock => bedrock,
      ApiProvider.meta => meta,
    };
    return (k == null || k.trim().isEmpty) ? null : k;
  }

  bool has(ApiProvider p) => this[p] != null;

  /// This bundle with the legacy per-key parameters filled in where this
  /// bundle has nothing (old call sites still pass `openaiKey:` etc.).
  ProviderKeys merge({String? openai, String? bedrock, String? bedrockRegion}) => ProviderKeys(
        openai: this[ApiProvider.openai] ?? openai,
        anthropic: anthropic,
        gemini: gemini,
        openrouter: openrouter,
        bedrock: this[ApiProvider.bedrock] ?? bedrock,
        meta: meta,
        bedrockRegion: (this.bedrockRegion?.isNotEmpty ?? false) ? this.bedrockRegion : bedrockRegion,
      );
}

/// Thrown by the AI services when the model's provider has no saved key.
/// `describeAiError` reads it as "No API key".
class MissingKeyException implements Exception {
  final ApiProvider provider;

  MissingKeyException(this.provider);

  String get message => 'No ${provider.longLabel} API key yet. Add one in Settings.';

  @override
  String toString() => 'MissingKeyException: $message';
}

/// Thrown instead of sending when a model id isn't a built-in or saved
/// custom model (deleted, renamed, or from an older build): its provider is
/// unknown, so the request never goes anywhere. `describeAiError` reads it
/// as "Model not found".
class ModelNotAvailableException implements Exception {
  final String model;

  ModelNotAvailableException(this.model);

  @override
  String toString() => 'ModelNotAvailableException: This model isn’t available any more ($model)';
}
