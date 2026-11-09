import 'dart:convert';

import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../chat/services/chat_service.dart';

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

  /// Only the first [maxChars] characters of a transcript are sent.
  static const int maxChars = 2000;

  /// Suggest-only: asks the model for tags and returns them. Nothing is
  /// written to the database — see [applyAutoTags].
  Future<({List<String> tags, int inputTokens, int outputTokens, String billedModel})> generateTags(
    String transcriptText, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    List<String>? allowedTags,
    String? customPrompt,
    bool allowAiSuggestedTags = false,
  }) async {
    final truncated = transcriptText.length > maxChars
        ? transcriptText.substring(0, maxChars)
        : transcriptText;

    final String prompt;
    final String context;

    if (customPrompt != null && customPrompt.isNotEmpty) {
      // `{{allowed_tags}}` is the design's token (editor chip "{allowed_tags}");
      // `{{tags}}` is the v1 spelling, still accepted for stored prompts.
      final wantsTags = tagTokens.any(customPrompt.contains);
      if (wantsTags && (allowedTags == null || allowedTags.isEmpty)) {
        prompt = 'Based on the text above, generate 0-5 short tags (1-3 words each) that categorize this content. Return ONLY a JSON array of lowercase strings, or an empty array if none are relevant. Example: ["meeting", "project update", "quarterly review"]';
        context = truncated;
      } else {
        String expanded = customPrompt;
        if (allowedTags != null && allowedTags.isNotEmpty) {
          for (final token in tagTokens) {
            expanded = expanded.replaceAll(token, allowedTags.join(', '));
          }
        }
        if (expanded.contains('{{transcript}}')) {
          expanded = expanded.replaceAll('{{transcript}}', truncated);
          prompt = expanded;
          context = '';
        } else {
          prompt = expanded;
          context = truncated;
        }
      }
    } else {
      if (allowedTags != null && allowedTags.isNotEmpty) {
        prompt = allowAiSuggestedTags
            ? 'Based on the text above, select 0-5 tags that best categorize the content. Prefer tags from this list: [${allowedTags.join(", ")}], but you may also suggest other relevant tags. Return ONLY a JSON array of lowercase strings, or an empty array if none are relevant. Example: ["meeting", "project update"]'
            : 'Based on the text above, select 0-5 tags from this list that best categorize the content: [${allowedTags.join(", ")}]. Return ONLY a JSON array of strings from the provided list, or an empty array if none are relevant. Example: ["meeting", "project update"]';
      } else {
        prompt = 'Based on the text above, generate 0-5 short tags (1-3 words each) that categorize this content. Return ONLY a JSON array of lowercase strings, or an empty array if none are relevant. Example: ["meeting", "project update", "quarterly review"]';
      }
      context = truncated;
    }

    final result = await _chatService.sendMessage(
      prompt,
      context,
      [],
      model: model,
      keys: keys,
      openaiKey: openaiKey,
      bedrockApiKey: bedrockApiKey,
      bedrockRegion: bedrockRegion,
    );

    final tags = parseTags(result.text, allowedTags: allowAiSuggestedTags ? null : allowedTags);
    return (tags: tags, inputTokens: result.inputTokens, outputTokens: result.outputTokens, billedModel: result.billedModel);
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
    );
    return TagSuggestion(tags: r.tags, inputTokens: r.inputTokens, outputTokens: r.outputTokens, billedModel: r.billedModel);
  }

  /// Replaces a recording's AI-generated tags with [tags], keeping every tag
  /// the user added by hand ("your own tags always stay"). A suggested tag
  /// that already exists as a manual tag is left as manual, not duplicated.
  /// Use this for retag and auto-tag instead of `deleteTagsForRecording`.
  static Future<void> applyAutoTags(AppDatabase db, String recordingId, List<String> tags) async {
    await db.deleteAutoTagsForRecording(recordingId);
    if (tags.isNotEmpty) {
      await db.insertTagsForRecording(recordingId, tags);
    }
  }

  /// Parses the model's JSON array of tags. When [allowedTags] is given only
  /// tags from that list (case-insensitive) are kept.
  static List<String> parseTags(String response, {List<String>? allowedTags}) {
    String cleaned = response.trim();
    if (cleaned.startsWith('```')) {
      cleaned = cleaned
          .replaceAll(RegExp(r'^```\w*\n?'), '')
          .replaceAll(RegExp(r'\n?```$'), '')
          .trim();
    }
    try {
      final decoded = jsonDecode(cleaned);
      if (decoded is List) {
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
    } catch (_) {}
    return [];
  }
}
