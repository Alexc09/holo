import 'dart:convert';

import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/script_hint.dart';
import '../../chat/services/chat_service.dart';
import '../../chat/services/library_ask.dart';

/// Tags proposed by the model for one recording, before anything is saved.
/// Callers show them (pre-selected) and then call [TagService.applyAutoTags]
/// with the ones the user kept.
class TagSuggestion {
  final List<String> tags;
  final int inputTokens;
  final int outputTokens;

  /// The model to price and log this call under (see [ChatReply]).
  final String billedModel;

  const TagSuggestion({
    required this.tags,
    required this.inputTokens,
    required this.outputTokens,
    required this.billedModel,
  });
}

class TagService {
  final ChatService _chatService;

  TagService({ChatService? chatService})
      : _chatService = chatService ?? ChatService();

  /// Prompt tokens replaced by the configured tag list: the v1 `{{tags}}`
  /// and `{{allowed_tags}}` (shown as the "{allowed_tags}" chip).
  static const tagTokens = ['{{tags}}', '{{allowed_tags}}'];

  /// What tagging reads, and what `{{transcript}}` becomes: the recording's
  /// summary when it has one (the stored plain text), else the WHOLE
  /// transcript. Before 2026-11-10 it was the transcript's first 2,000
  /// characters.
  static ({String text, bool isSummary}) input({required String transcriptText, String? summary}) {
    final s = summary?.trim() ?? '';
    return s.isNotEmpty ? (text: s, isSummary: true) : (text: transcriptText, isSummary: false);
  }

  /// What `{{allowed_tags}}` / `{{tags}}` become: "meeting, product, planning".
  static String tagList(List<String> tags) => tags.join(', ');

  /// Appended when [generateTags] also wants a gist: the one-line "what
  /// this recording is about" that "Ask across recordings" indexes, got
  /// from the tagging call already being made (no extra call).
  static const gistInstruction =
      'Also write a gist of this recording: ${LibraryAsk.gistStyle}. Write it in the same language as the text above; '
      '${LibraryAsk.gistMixedClause} $_gistReply';

  static const _gistReply =
      'Reply with ONLY a JSON object instead of a bare array: {"tags": [the tags], "gist": "the sentence"}';

  /// [gistInstruction] with a Summary language picked: "Write it in
  /// [language]." instead of the text’s own language (no script hint).
  static String gistInstructionIn(String language) =>
      'Also write a gist of this recording: ${LibraryAsk.gistStyle}. Write it in $language. $_gistReply';

  /// Suggest-only: asks the model for tags (and, with [withGist], a gist)
  /// and returns them. Nothing is written to the database — see
  /// [applyAutoTags] and `AppDatabase.saveGist`.
  Future<({List<String> tags, String? gist, int inputTokens, int outputTokens, String billedModel})> generateTags(
    String transcriptText, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    List<String>? allowedTags,
    String? customPrompt,
    bool allowAiSuggestedTags = false,
    String? summary,
    bool withGist = false,
    String? gistLanguage,
  }) async {
    final src = input(transcriptText: transcriptText, summary: summary);
    final noun = src.isSummary ? 'summary' : 'transcript';
    // Text the prompt doesn't place itself goes first, labelled, so "the
    // summary above" / "the transcript above" is true either way.
    final labelled = '${src.isSummary ? 'Summary' : 'Transcript'}:\n${src.text}\n\n';

    String prompt;

    if (customPrompt != null && customPrompt.isNotEmpty) {
      // `{{allowed_tags}}` is the design's token (editor chip "{allowed_tags}");
      // `{{tags}}` is the v1 spelling, still accepted for stored prompts.
      final wantsTags = tagTokens.any(customPrompt.contains);
      if (wantsTags && (allowedTags == null || allowedTags.isEmpty)) {
        prompt = '${labelled}Based on the $noun above, generate 0-5 short tags (1-3 words each) that categorize this content. Return ONLY a JSON array of lowercase strings, or an empty array if none are relevant. Example: ["meeting", "project update", "quarterly review"]';
      } else {
        String expanded = customPrompt;
        if (allowedTags != null && allowedTags.isNotEmpty) {
          for (final token in tagTokens) {
            expanded = expanded.replaceAll(token, tagList(allowedTags));
          }
        }
        prompt = expanded.contains('{{transcript}}')
            ? expanded.replaceAll('{{transcript}}', src.text)
            : '$labelled$expanded';
      }
    } else {
      if (allowedTags != null && allowedTags.isNotEmpty) {
        prompt = allowAiSuggestedTags
            ? '${labelled}Based on the $noun above, select 0-5 tags that best categorize the content. Prefer tags from this list: [${allowedTags.join(", ")}], but you may also suggest other relevant tags. Return ONLY a JSON array of lowercase strings, or an empty array if none are relevant. Example: ["meeting", "project update"]'
            : '${labelled}Based on the $noun above, select 0-5 tags from this list that best categorize the content: [${allowedTags.join(", ")}]. Return ONLY a JSON array of strings from the provided list, or an empty array if none are relevant. Example: ["meeting", "project update"]';
      } else {
        prompt = '${labelled}Based on the $noun above, generate 0-5 short tags (1-3 words each) that categorize this content. Return ONLY a JSON array of lowercase strings, or an empty array if none are relevant. Example: ["meeting", "project update", "quarterly review"]';
      }
    }

    if (withGist && gistLanguage != null) {
      // Settings › Summary language: the gist follows it, like summaries.
      prompt = '$prompt\n\n${gistInstructionIn(gistLanguage)}';
    } else if (withGist) {
      prompt = '$prompt\n\n$gistInstruction';
      // Names the language when a non-Latin script dominates (as summaries).
      final hint = transcriptLanguageHint(src.text, what: 'the gist');
      if (hint != null) prompt = '$prompt\n$hint';
    }

    // No separate context: the text is in the prompt, so the plain system
    // prompt is used (not the chat assistant's "Transcript:" one).
    final result = await _chatService.sendMessage(
      prompt,
      '',
      [],
      model: model,
      keys: keys,
      openaiKey: openaiKey,
      bedrockApiKey: bedrockApiKey,
      bedrockRegion: bedrockRegion,
    );

    final reply = parseTagReply(result.text, allowedTags: allowAiSuggestedTags ? null : allowedTags);
    return (
      tags: reply.tags,
      gist: withGist ? reply.gist : null,
      inputTokens: result.inputTokens,
      outputTokens: result.outputTokens,
      billedModel: result.billedModel,
    );
  }

  /// Same as [generateTags], as a [TagSuggestion].
  Future<TagSuggestion> suggestTags(
    String transcriptText, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    List<String>? allowedTags,
    String? customPrompt,
    bool allowAiSuggestedTags = false,
    String? summary,
  }) async {
    final r = await generateTags(
      transcriptText,
      model: model,
      keys: keys,
      openaiKey: openaiKey,
      bedrockApiKey: bedrockApiKey,
      bedrockRegion: bedrockRegion,
      allowedTags: allowedTags,
      customPrompt: customPrompt,
      allowAiSuggestedTags: allowAiSuggestedTags,
      summary: summary,
    );
    return TagSuggestion(tags: r.tags, inputTokens: r.inputTokens, outputTokens: r.outputTokens, billedModel: r.billedModel);
  }

  /// Replaces a recording's AI-generated tags with [tags], keeping every tag
  /// the user added by hand ("your own tags always stay"). A suggested tag
  /// that already exists as a manual tag is left as manual, not duplicated.
  /// Use this for retag and auto-tag instead of `deleteTagsForRecording`.
  ///
  /// When nothing usable comes back (an empty reply, or only tags the user
  /// already added by hand) the recording keeps the tags it has, unless
  /// [clearWhenNone] (auto-tag after a new transcript, whose old AI tags
  /// came from the old text). Returns how many AI tags were added and removed.
  static Future<({int added, int removed})> applyAutoTags(
    AppDatabase db,
    String recordingId,
    List<String> tags, {
    bool clearWhenNone = false,
  }) async {
    final existing = await db.getTagsForRecording(recordingId);
    final manual = {for (final t in existing) if (!t.isAutoGenerated) t.tag};
    final fresh = tags.where((t) => !manual.contains(t)).toSet();
    if (fresh.isEmpty && !clearWhenNone) return (added: 0, removed: 0);
    final stale = existing.where((t) => t.isAutoGenerated && !fresh.contains(t.tag)).toList();
    for (final t in stale) {
      await db.deleteTag(t.id);
    }
    final oldAuto = {for (final t in existing) if (t.isAutoGenerated) t.tag};
    final added = fresh.difference(oldAuto);
    if (added.isNotEmpty) await db.insertTagsForRecording(recordingId, added.toList());
    return (added: added.length, removed: stale.length);
  }

  /// Parses the model's JSON array of tags. When [allowedTags] is given only
  /// tags from that list (case-insensitive) are kept.
  static List<String> parseTags(String response, {List<String>? allowedTags}) {
    try {
      final decoded = jsonDecode(_unfence(response));
      if (decoded is List) return _cleanTags(decoded, allowedTags);
    } catch (_) {}
    return [];
  }

  /// The reply to a [gistInstruction] prompt: `{"tags": [...], "gist": "..."}`
  /// (also inside a code fence or a sentence), or a bare tag array when the
  /// model ignored the gist. A gist is one plain line that fits a Home row
  /// ([LibraryAsk.cleanGist]).
  static ({List<String> tags, String? gist}) parseTagReply(String response, {List<String>? allowedTags}) {
    final cleaned = _unfence(response);
    Object? decoded;
    try {
      decoded = jsonDecode(cleaned);
    } catch (_) {
      final a = cleaned.indexOf('{');
      final b = cleaned.lastIndexOf('}');
      if (a >= 0 && b > a) {
        try {
          decoded = jsonDecode(cleaned.substring(a, b + 1));
        } catch (_) {}
      }
    }
    if (decoded is List) return (tags: _cleanTags(decoded, allowedTags), gist: null);
    if (decoded is! Map) return (tags: const <String>[], gist: null);
    final tags = decoded['tags'];
    final gist = decoded['gist'];
    return (
      tags: tags is List ? _cleanTags(tags, allowedTags) : const <String>[],
      gist: gist is String ? LibraryAsk.cleanGist(gist) : null,
    );
  }

  static String _unfence(String response) {
    final cleaned = response.trim();
    if (!cleaned.startsWith('```')) return cleaned;
    return cleaned.replaceAll(RegExp(r'^```\w*\n?'), '').replaceAll(RegExp(r'\n?```$'), '').trim();
  }

  static List<String> _cleanTags(List<dynamic> decoded, List<String>? allowedTags) {
    var tags = decoded
        .whereType<String>()
        .map((t) => t.toLowerCase().trim())
        .where((t) => t.isNotEmpty && t.length <= 40)
        .take(5)
        .toList();
    if (allowedTags != null && allowedTags.isNotEmpty) {
      final allowedLower = allowedTags.map((t) => t.toLowerCase()).toSet();
      tags = tags.where((t) => allowedLower.contains(t)).toList();
    }
    return tags;
  }
}
