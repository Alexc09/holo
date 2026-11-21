import 'package:holo/core/api/deepgram_client.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/meta_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/providers/anthropic_text.dart';
import 'package:holo/core/api/providers/bedrock_text.dart';
import 'package:holo/core/api/providers/gemini_text.dart';
import 'package:holo/core/api/providers/openai_compatible_text.dart';
import 'package:holo/core/api/providers/openai_text.dart';
import 'package:holo/core/api/providers/openrouter_text.dart';
import 'package:holo/core/api/speech_traits.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';

/// Which company serves a model, and the client that talks to it. The one
/// place a text or speech request is routed: a new text provider is one
/// adapter in `core/api/providers/` plus one line in [_client]; a new speech
/// provider is one line in [speech] and one in [speechTraits].
class ProviderRegistry {
  ProviderRegistry._();

  /// The provider [model] routes to (built-ins and custom models by
  /// `ApiPricing.knownProvider`; a known `anthropic.` id is Bedrock). Null
  /// for an id holo doesn't know (a deleted custom model): it is never sent,
  /// least of all to a provider the user didn't choose.
  static ApiProvider? providerOf(String model) {
    final known = ApiProvider.fromId(ApiPricing.knownProvider(model));
    if (known == null) return null;
    // An OpenAI-compatible model goes to its own address, whatever its id.
    if (known == ApiProvider.openaiCompatible) return known;
    return model.contains('anthropic.') ? ApiProvider.bedrock : known;
  }

  /// Whether [keys] hold the key a request to [model] needs (its provider's,
  /// or an OpenAI-compatible model's own). False for an unknown model.
  static bool hasKeyFor(String model, ProviderKeys keys) {
    final p = providerOf(model);
    return p != null && keys.hasForModel(model, p);
  }

  /// The client for [model], signed with the key it needs from [keys] (none
  /// when null). Throws [ModelNotAvailableException] for a model holo
  /// doesn't know or whose provider has no text models (Meta, Deepgram:
  /// speech only), and [MissingKeyException] when the key isn't saved.
  /// Nothing is sent until the client is used.
  static TextModelClient text(String model, ProviderKeys? keys) {
    final merged = keys ?? ProviderKeys.none;
    final provider = providerOf(model);
    if (provider == null || !provider.text) throw ModelNotAvailableException(model);
    final key = merged.forModel(model, provider);
    if (key == null) throw MissingKeyException.forModel(model, provider);
    return _client(provider, key, merged, model);
  }

  /// The client for a custom model that isn't saved yet, so [providerOf]
  /// can't route it: [provider] is the one the user picked, with its key
  /// from [keys]. Throws [MissingKeyException] when that key isn't saved
  /// (always for OpenAI-compatible, whose key belongs to an address; those
  /// are checked with `OpenAICompatibleClient.testConnection`), and
  /// [ArgumentError] for a provider custom models can't use.
  static TextModelClient textOn(ApiProvider provider, ProviderKeys keys) {
    final key = keys[provider];
    if (key == null) throw MissingKeyException(provider);
    return switch (provider) {
      ApiProvider.bedrock => BedrockText(key, region: keys.bedrockRegion),
      ApiProvider.openrouter => OpenRouterText(key),
      _ => throw ArgumentError('Custom models are Bedrock, OpenRouter or OpenAI-compatible, not ${provider.id}'),
    };
  }

  static TextModelClient _client(ApiProvider provider, String key, ProviderKeys keys, String model) =>
      switch (provider) {
        ApiProvider.openai => OpenAiText(key),
        ApiProvider.anthropic => AnthropicText(key),
        ApiProvider.gemini => GeminiText(key),
        ApiProvider.openrouter => OpenRouterText(key),
        ApiProvider.bedrock => BedrockText(key, region: keys.bedrockRegion),
        ApiProvider.openaiCompatible => OpenAiCompatibleText(baseUrl: _baseUrlOf(model), apiKey: key),
        ApiProvider.meta || ApiProvider.deepgram => throw ModelNotAvailableException(model),
      };

  /// The provider of the listed speech model [model], or null for any other
  /// id (unknown, a text model, a provider without speech models): never
  /// sent to a provider the user didn't choose.
  static ApiProvider? speechProviderOf(String model) {
    if (!AppConstants.transcriptionModels.any((m) => m.id == model)) return null;
    final p = ApiProvider.fromId(ApiPricing.knownProvider(model));
    return p != null && p.speech ? p : null;
  }

  /// The speech-to-text client for [model], signed with its provider's key
  /// from [keys]. Throws [ModelNotAvailableException] for an id that isn't
  /// a known speech model, and [MissingKeyException] when the key isn't
  /// saved. Nothing is sent until the client is used.
  static TranscriptionClient speech(String model, ProviderKeys keys, [SpeechOptions options = const SpeechOptions()]) {
    final provider = speechProviderOf(model);
    if (provider == null) throw ModelNotAvailableException(model);
    final key = keys[provider];
    if (key == null) throw MissingKeyException(provider);
    return switch (provider) {
      ApiProvider.openai => OpenAIClient(apiKey: key),
      ApiProvider.gemini => GeminiClient(
          apiKey: key,
          transcriptionModel: model,
          parts: options.parts,
          onRateLimitWait: options.onRateLimitWait,
          stop: options.stop,
          turnBreaks: options.turnBreaks,
        ),
      ApiProvider.meta => MetaClient(apiKey: key),
      ApiProvider.deepgram => DeepgramClient(apiKey: key),
      ApiProvider.anthropic ||
      ApiProvider.openrouter ||
      ApiProvider.bedrock ||
      ApiProvider.openaiCompatible =>
        throw ModelNotAvailableException(model),
    };
  }

  /// [p]'s speech facts, read without a client: `maxChunkSeconds` equals
  /// what [speech]'s client reports (pinned by r4_provider_facts_test).
  /// Throws [ArgumentError] for a provider without speech models.
  static SpeechTraits speechTraits(ApiProvider p) => switch (p) {
        ApiProvider.openai => const SpeechTraits(
            maxChunkSeconds: 300,
            voiceStrategy: VoiceStrategy.nativeReferences,
            maxVoicePeople: kOpenAiMaxVoicePeople,
          ),
        // gemini-3.5-transcribe named people wrongly with a lead-in (live
        // test 2026-11-21: up to 31% of words wrong); it can't take text
        // either.
        ApiProvider.gemini => const SpeechTraits(
            maxChunkSeconds: 1200,
            voiceStrategy: VoiceStrategy.namesFromGeneralModel,
          ),
        ApiProvider.meta => const SpeechTraits(maxChunkSeconds: 540, voiceStrategy: VoiceStrategy.leadIn),
        // Answers in seconds: at Gemini's pace (20 s and more) the bar
        // hardly moved before the transcript was back.
        ApiProvider.deepgram => const SpeechTraits(
            maxChunkSeconds: 1800,
            voiceStrategy: VoiceStrategy.leadIn,
            easeSecondsPerAudioSecond: 0.05,
            minEaseSeconds: 2,
          ),
        ApiProvider.anthropic ||
        ApiProvider.openrouter ||
        ApiProvider.bedrock ||
        ApiProvider.openaiCompatible =>
          throw ArgumentError('${p.id} has no speech models'),
      };

  /// The address the OpenAI-compatible custom model [model] was saved with.
  static String _baseUrlOf(String model) =>
      CustomModelStore.byId(model)?.baseUrl ?? (throw ModelNotAvailableException(model));
}
