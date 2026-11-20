import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';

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
  final String? deepgram;

  /// null → `ApiConfig.defaultBedrockRegion`.
  final String? bedrockRegion;

  const ProviderKeys({
    this.openai,
    this.anthropic,
    this.gemini,
    this.openrouter,
    this.bedrock,
    this.meta,
    this.deepgram,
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
      ApiProvider.deepgram => deepgram,
      // One key per base URL, not per provider: see [forModel].
      ApiProvider.openaiCompatible => null,
    };
    return (k == null || k.trim().isEmpty) ? null : k;
  }

  bool has(ApiProvider p) => this[p] != null;

  /// The key a request to [model] (whose provider is [provider]) signs with:
  /// [this[provider]], or for an OpenAI-compatible custom model the key
  /// saved for its base URL ([CustomModelKeys]). Null when none is saved.
  String? forModel(String model, ApiProvider provider) =>
      provider.perModelKey ? CustomModelKeys.keyForModel(model) : this[provider];

  /// Whether [forModel] has a key.
  bool hasForModel(String model, ApiProvider provider) => forModel(model, provider) != null;

  /// This bundle with the legacy per-key parameters filled in where this
  /// bundle has nothing (old call sites still pass `openaiKey:` etc.).
  ProviderKeys merge({String? openai, String? bedrock, String? bedrockRegion}) => ProviderKeys(
        openai: this[ApiProvider.openai] ?? openai,
        anthropic: anthropic,
        gemini: gemini,
        openrouter: openrouter,
        bedrock: this[ApiProvider.bedrock] ?? bedrock,
        meta: meta,
        deepgram: deepgram,
        bedrockRegion: (this.bedrockRegion?.isNotEmpty ?? false) ? this.bedrockRegion : bedrockRegion,
      );
}

/// Thrown by the AI services when the model's provider has no saved key.
/// `describeAiError` reads it as "No API key".
class MissingKeyException implements Exception {
  final ApiProvider provider;

  /// The custom model's display name, for an OpenAI-compatible model (its
  /// key belongs to the model's address, not to a provider).
  final String? modelName;

  MissingKeyException(this.provider, {this.modelName});

  /// For [model] on [provider]: names an OpenAI-compatible custom model.
  factory MissingKeyException.forModel(String model, ApiProvider provider) => MissingKeyException(
        provider,
        modelName: provider.perModelKey ? (CustomModelStore.byId(model)?.displayName ?? model) : null,
      );

  String get message => modelName != null
      ? 'No key for $modelName yet. Add it in Settings › Custom models.'
      : 'No ${provider.longLabel} API key yet. Add one in Settings.';

  @override
  String toString() => 'MissingKeyException: $message';
}

/// "Add your Anthropic key first" / "Add the key for Groq Llama first in
/// Settings › Custom models": a job that can't start for want of [model]'s key.
String missingKeyLine(String model, ApiProvider provider) => provider.perModelKey
    ? 'Add the key for ${CustomModelStore.byId(model)?.displayName ?? model} first in Settings › Custom models'
    : 'Add your ${provider.longLabel} key first';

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
