import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/services/local_llm_channel.dart';

/// The phone's own text models (`this-phone-qwen` / `this-phone-lfm` for
/// tags and gists, `this-phone-qwen-notes` / `this-phone-notes` for
/// summaries): Qwen3.5 0.8B (fine-tuned) or LFM2.5 1.2B through [LocalLlm],
/// which runs the request's model's own file, on the phone, at no cost.
/// Nothing goes over HTTP.
///
/// Only one-off requests ([TextRequest.oneOff]) with a single user message
/// run here: holo has no chat on the phone, so
/// a chat request is a [ModelNotAvailableException] by construction. The
/// input isn't cut: the caller fits it to the model with `localExcerpt`.
/// Token counts are estimates ([localTokenEstimate]); nothing is cached.
class PhoneText implements TextModelClient {
  PhoneText({required this.model, this._llm, this.onStart});

  final String model;
  final LocalLlm? _llm;

  /// Runs each time a call's turn on the phone comes (it may wait for
  /// another on-device job first).
  void Function()? onStart;

  final _cancel = LocalLlmCancel();

  LocalLlm get _engine => _llm ?? LocalLlm.instance;

  @override
  ApiProvider get provider => ApiProvider.local;

  @override
  TextCapabilities get capabilities => const TextCapabilities();

  /// Ends this client's call in progress (rough notes' Cancel) at once, also
  /// one still waiting for its turn, and refuses every later call: each throws
  /// [LocalLlmCancelled].
  Future<void> cancel() => _cancel.cancel();

  @override
  Future<TextReply> complete(TextRequest r) async {
    final prompt = _promptOf(r);
    final reply = await _engine.complete(
      prompt,
      system: r.system ?? '',
      model: r.model,
      maxOutput: r.maxTokens,
      onStart: onStart,
      cancel: _cancel,
    );
    return (
      text: reply.text,
      inputTokens: reply.inputTokens,
      outputTokens: reply.outputTokens,
      billedModel: reply.billedModel,
      cacheWriteTokens: 0,
      cacheReadTokens: 0,
    );
  }

  /// The whole answer in one piece: the phone writes it in one go, and
  /// tells no thinking.
  @override
  Stream<String> stream(
    TextRequest r, {
    void Function(TextReply usage)? onUsage,
    void Function(String delta)? onThinking,
  }) async* {
    final reply = await complete(r);
    onUsage?.call(reply);
    yield reply.text;
  }

  String _promptOf(TextRequest r) {
    if (!r.oneOff) throw ModelNotAvailableException(r.model);
    if (r.messages.length != 1 || r.messages.single['role'] != 'user') {
      throw ArgumentError('A phone request is one user message, got ${r.messages.map((m) => m['role']).toList()}');
    }
    return r.messages.single['content'] ?? '';
  }
}
