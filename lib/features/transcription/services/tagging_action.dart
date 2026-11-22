import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/usage_logger.dart';
import '../../../core/utils/summary_language.dart';
import '../../settings/providers/settings_provider.dart';
import 'tag_service.dart';

/// What an AI tagging run may return: the allowed tags (null when there are
/// none) and whether new tags are allowed. Null when it may return nothing
/// (no allowed tags and "Let AI suggest new tags" off): callers then make no
/// API call and show `noTagsAllowedMessage`.
({List<String>? allowedTags, bool allowNew})? tagRunScope(SettingsState s) {
  if (s.configuredTags.isEmpty && !s.allowAiSuggestedTags) return null;
  return (allowedTags: s.configuredTags.isEmpty ? null : s.configuredTags, allowNew: s.allowAiSuggestedTags);
}

/// One AI tagging run, the same for every caller: the recording page's
/// Suggest tags / Retag, auto-tag after transcription and Settings › Tags ›
/// Re-tag all. Each caller keeps its own checks (consent, keys) and words
/// the result and any error its own way.
class TaggingAction {
  TaggingAction(this._db, this._tags);

  final AppDatabase _db;
  final TagService _tags;

  /// Tags [recordingId] with the user's tag settings: the default tag model,
  /// [tagRunScope] and the effective tag prompt, reading its summary when it
  /// has one. Swaps the recording's AI tags (its own tags always stay, see
  /// [TagService.applyAutoTags]) and logs the cost as "tagging". Returns
  /// what changed and the cost; null, with nothing sent, when the settings
  /// allow no tags or the recording has no transcript text. A failed call
  /// throws and changes nothing.
  ///
  /// - [transcript]: the one the caller already read, instead of reading it.
  /// - [withGist]: the same call also writes the one-line gist "Ask across
  ///   recordings" indexes, in Settings › Summary language. A reply without
  ///   one keeps the saved gist (unless [cleanup]).
  /// - [cleanup]: the transcript is new, so the AI tags and gist of the old
  ///   text go even when the reply has none.
  Future<({int added, int removed, double cost})?> run(
    String recordingId, {
    required SettingsState settings,
    required ProviderKeys keys,
    Transcript? transcript,
    bool withGist = false,
    bool cleanup = false,
  }) async {
    final scope = tagRunScope(settings);
    if (scope == null) return null;
    final t = transcript ?? await _db.getTranscriptForRecording(recordingId);
    if (t == null || t.fullText.isEmpty) return null;

    final model = settings.defaultTagModel;
    // A summary kept from an earlier transcript (Transcribe only) may not
    // match this text: tag from the transcript alone.
    final summary = t.isSummaryFromEarlier ? null : t.summary;
    final TagReply reply;
    if (withGist) {
      reply = await _tags.generateTags(
        t.fullText,
        model: model,
        keys: keys,
        allowedTags: scope.allowedTags,
        customPrompt: settings.effectiveTagPrompt,
        allowAiSuggestedTags: scope.allowNew,
        summary: summary,
        withGist: true,
        gistLanguage: summaryLanguageForPrompt(settings.summaryLanguage),
      );
    } else {
      final s = await _tags.suggestTags(
        t.fullText,
        model: model,
        keys: keys,
        allowedTags: scope.allowedTags,
        customPrompt: settings.effectiveTagPrompt,
        allowAiSuggestedTags: scope.allowNew,
        summary: summary,
      );
      reply = (
        tags: s.tags,
        gist: null,
        inputTokens: s.inputTokens,
        outputTokens: s.outputTokens,
        billedModel: s.billedModel,
        cacheWriteTokens: s.cacheWriteTokens,
        cacheReadTokens: s.cacheReadTokens,
      );
    }

    final change = await TagService.applyAutoTags(_db, recordingId, reply.tags, clearWhenNone: cleanup);
    // Same call, so the gist costs nothing extra.
    if (withGist && (cleanup || reply.gist != null)) await _db.saveGist(t.id, reply.gist);
    final cost = await UsageLogger.text(_db, UsageOp.tagging,
        billedModel: reply.billedModel,
        inputTokens: reply.inputTokens,
        outputTokens: reply.outputTokens,
        cacheWriteTokens: reply.cacheWriteTokens,
        cacheReadTokens: reply.cacheReadTokens,
        recordingId: recordingId);
    return (added: change.added, removed: change.removed, cost: cost);
  }
}
