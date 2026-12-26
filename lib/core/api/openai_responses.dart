import 'dart:convert';

import 'package:holo/core/api/thinking_relay.dart';

/// The Responses API (`POST /v1/responses`) of OpenAI and Meta, which
/// streams a summary of the model's thinking; their chat completions never
/// do. This file knows the request and the events, `OpenAIClient` sends it.

/// The body of a streamed answer. [systemPrompt] goes first as a `developer`
/// message, not as `instructions`: OpenAI puts those after the conversation
/// from GPT-6.2 on, where they are never cached
/// (developers.openai.com/api/docs/guides/prompt-caching). `store: false`:
/// the provider keeps no copy of the conversation to continue from.
Map<String, dynamic> responsesBody(
  List<Map<String, String>> messages, {
  required String model,
  String? systemPrompt,
  Map<String, Object?> extraFields = const {},
}) =>
    {
      'model': model,
      'stream': true,
      'store': false,
      'input': [
        if (systemPrompt != null) {'role': 'developer', 'content': systemPrompt},
        ...messages,
      ],
      ...extraFields,
    };

/// Reads a Responses stream line by line: answer text comes out of [read],
/// thinking goes to [_thinking], and [usage] holds the counts once the
/// response ended ([isOver]).
class ResponsesEventReader {
  ResponsesEventReader(this._thinking);

  final ThinkingRelay _thinking;

  /// `response.usage` of the final event, a failed one's too; null until
  /// then, or when it has none.
  Map<String, dynamic>? usage;

  /// The final event came. Every response ends with one, so a stream that
  /// ends without it was cut off.
  bool isOver = false;

  /// The model declined to answer: its reason came as refusal text instead
  /// of an answer (documented by OpenAI).
  bool isRefused = false;

  /// The failure the stream reported, as an `{"error": {...}}` body.
  Map<String, dynamic>? error;

  /// The answer text in one SSE [line], or null. Events holo has no use for
  /// (Meta's `keepalive`, the `done` copies of finished text) are skipped.
  String? read(String line) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('data:')) return null;
    final Map<String, dynamic> event;
    try {
      event = jsonDecode(trimmed.substring(5)) as Map<String, dynamic>;
    } catch (_) {
      return null; // [DONE], or a malformed event: skipped, the stream goes on
    }
    switch (event['type']) {
      case 'response.reasoning_summary_text.delta':
        _thinking.add(event['delta'] as String?, part: (event['output_index'], event['summary_index']));
      case 'response.output_text.delta':
        final text = event['delta'] as String?;
        if (text == null || text.isEmpty) return null;
        _thinking.answered();
        return text;
      case 'response.refusal.delta' || 'response.refusal.done':
        isRefused = true;
      // Incomplete: the model hit its output limit; what it wrote stands.
      case 'response.completed' || 'response.incomplete':
        isOver = true;
        usage = _response(event)?['usage'] as Map<String, dynamic>?;
      case 'response.failed':
        isOver = true;
        usage = _response(event)?['usage'] as Map<String, dynamic>?;
        error = {'error': _response(event)?['error'] ?? const <String, dynamic>{}};
      case 'error':
        // The fields sit in the event itself, or in an `error` object.
        error = {'error': event['error'] is Map ? event['error'] : {'code': event['code'], 'message': event['message']}};
    }
    return null;
  }

  static Map<String, dynamic>? _response(Map<String, dynamic> event) => event['response'] as Map<String, dynamic>?;
}
