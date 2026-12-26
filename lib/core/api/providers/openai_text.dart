import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:holo/core/api/ai_http.dart' show CancelToken, abortOnCancel;
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_facts.dart';
import 'package:holo/core/utils/pricing.dart';

/// OpenAI's chat completions, and the base of every server that speaks the
/// same API ([OpenRouterText], [OpenAiCompatibleText]): only the client
/// (address, headers, key) and [capabilities] differ. A streamed answer that
/// should tell its thinking goes to the Responses API instead, for the
/// models providers.json `thinkingModelPrefixes` names (OpenAI and Meta).
class OpenAiText implements TextModelClient {
  OpenAiText(String apiKey) : this.wrapping(OpenAIClient(apiKey: apiKey));

  OpenAiText.wrapping(this.client, {this.capabilities = const TextCapabilities()});

  final OpenAIClient client;

  @override
  final TextCapabilities capabilities;

  @override
  ApiProvider get provider => client.provider;

  /// The model name sent for [r]: its id, except where the server knows the
  /// model by another name ([OpenAiCompatibleText]). Costs and usage rows
  /// stay under [TextRequest.model].
  String sentModel(TextRequest r) => r.model;

  /// The fields that keep [r] out of the prompt cache: only for a one-off
  /// request to a model that caches by itself and bills the write
  /// (models.json `"automatic": true`, named with the provider's
  /// `noCacheModelPrefix`). Older OpenAI models refuse the field (400), and
  /// an OpenAI-compatible server has none, so they get nothing.
  Map<String, Object?> noCacheFieldsFor(TextRequest r) {
    if (!r.oneOff) return const {};
    final api = providerFacts.of(provider).api;
    final prefix = api.noCacheModelPrefix;
    if (api.noCacheFields.isEmpty || !r.model.startsWith(prefix)) return const {};
    final cachesByItself = ApiPricing.automaticCacheModels.contains(r.model.substring(prefix.length));
    return cachesByItself ? api.noCacheFields : const {};
  }

  /// OpenAI caches long prompts by itself (GPT-5.6 and later), so the
  /// reply's cache tokens come back in it; [TextRequest.cache] is not used.
  /// A one-off request opts out ([noCacheFieldsFor]).
  @override
  Future<TextReply> complete(TextRequest r) async {
    final reply = await client.chatCompletion(r.messages,
        model: sentModel(r), systemPrompt: r.system, maxTokens: r.maxTokens, extraFields: noCacheFieldsFor(r), cancel: r.cancel);
    return (
      text: reply.text,
      inputTokens: reply.inputTokens,
      outputTokens: reply.outputTokens,
      billedModel: r.model,
      cacheWriteTokens: reply.cacheWriteTokens,
      cacheReadTokens: reply.cacheReadTokens,
    );
  }

  @override
  Stream<String> stream(
    TextRequest r, {
    void Function(TextReply usage)? onUsage,
    void Function(String delta)? onThinking,
  }) {
    final fields = onThinking == null ? const <String, Object?>{} : providerFacts.of(provider).api.thinkingFieldsFor(r.model);
    return abortOnCancel((cancel) => onThinking == null || fields.isEmpty || _refusedThinking.contains(_thinkingId(r))
        ? _chatStream(r, cancel, onUsage: onUsage, onThinking: onThinking)
        : _thinkingStream(r, cancel, fields, onUsage: onUsage, onThinking: onThinking), token: r.cancel);
  }

  /// Which key was refused thinking for which model this run, so only the
  /// first question asks in vain.
  static final _refusedThinking = <(ApiProvider, String, String)>{};
  (ApiProvider, String, String) _thinkingId(TextRequest r) => (provider, client.apiKey, r.model);

  /// Forgets which keys were refused thinking.
  @visibleForTesting
  static void resetForTest() => _refusedThinking.clear();

  /// The answers that mean "not with this key, or not this way": the
  /// summary needs a verified organization (400), a restricted key has no
  /// right to the endpoint (401, 403), or it isn't there (404).
  static const _refusals = {400, 401, 403, 404};

  /// The answer through the Responses API, which tells the thinking (chat
  /// completions doesn't, at OpenAI and Meta). A refused request was never
  /// run or billed, so chat completions answers instead, without thinking;
  /// when the request itself was at fault, that fails with its own error.
  Stream<String> _thinkingStream(
    TextRequest r,
    CancelToken cancel,
    Map<String, Object?> fields, {
    void Function(TextReply usage)? onUsage,
    required void Function(String delta) onThinking,
  }) async* {
    var written = 0;
    var read = 0;
    Stream<String> answer;
    var refused = false;
    try {
      answer = await client.openResponses(
        r.messages,
        path: providerFacts.of(provider).api.path('responses'),
        model: sentModel(r),
        systemPrompt: r.system,
        extraFields: {...noCacheFieldsFor(r), ...fields},
        onThinking: onThinking,
        onCacheTokens: (w, rd) => (written, read) = (w, rd),
        onUsage: (input, output) => onUsage?.call(_usage(r, input, output, written, read)),
        cancel: cancel,
      );
    } on OpenAIException catch (e) {
      if (!_refusals.contains(e.statusCode)) rethrow;
      refused = true;
      answer = _chatStream(r, cancel, onUsage: onUsage, onThinking: onThinking);
    }
    await for (final text in answer) {
      if (refused) _refusedThinking.add(_thinkingId(r));
      yield text;
    }
  }

  TextReply _usage(TextRequest r, int input, int output, int written, int read) => (
        text: '',
        inputTokens: input,
        outputTokens: output,
        billedModel: r.model,
        cacheWriteTokens: written,
        cacheReadTokens: read,
      );

  Stream<String> _chatStream(
    TextRequest r,
    CancelToken cancel, {
    void Function(TextReply usage)? onUsage,
    void Function(String delta)? onThinking,
  }) {
    // The client reports the cache tokens just before the counts.
    var written = 0;
    var read = 0;
    return client.chatCompletionStream(
      r.messages,
      model: sentModel(r),
      systemPrompt: r.system,
      extraFields: noCacheFieldsFor(r),
      onThinking: onThinking,
      onCacheTokens: (w, rd) {
        written = w;
        read = rd;
      },
      onUsage: onUsage == null ? null : (input, output) => onUsage(_usage(r, input, output, written, read)),
      cancel: cancel,
    );
  }
}
