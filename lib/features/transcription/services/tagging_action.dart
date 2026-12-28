import 'dart:async';
import 'dart:io' show Platform;

import '../../../core/config/app_text.dart';
import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/cloud_work.dart';
import '../../../core/services/local_llm_channel.dart' show LocalLlmCancelled;
import '../../../core/services/usage_logger.dart';
import '../../local_ai/services/local_ai.dart' show aiNotesLanguageFor, isLocalSummaryModel, isLocalTagModel;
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

  /// Whether the system's own progress has a stop button for [runAsJob]
  /// (iPhone; Android's notification shows none for it); replaced in tests.
  static bool hasSystemStop = Platform.isIOS;

  /// Tags [recordingId] with the user's tag settings: the default tag model,
  /// [tagRunScope] and the effective tag prompt, reading its summary when it
  /// has one. Swaps the recording's AI tags (its own tags always stay, see
  /// [TagService.applyAutoTags]) and logs the cost as "tagging". Returns
  /// what changed and the cost; null, with nothing sent, when the settings
  /// allow no tags or the recording has no transcript text, and null with
  /// nothing saved when the recording is gone (deleted before or while it
  /// ran). Also null when Transcribe again set the transcript aside while it
  /// ran: the tags are kept with it ([HeldTranscriptQueries.saveHeldTags]).
  /// A failed call throws and changes nothing.
  ///
  /// - [transcript]: the one the caller already read, instead of reading it.
  /// - [withGist]: the same call also writes the one-line gist "Ask across
  ///   recordings" indexes, in Settings › Language for AI notes. A reply without
  ///   one keeps the saved gist (unless [cleanup]).
  /// - [cleanup]: the transcript is new, so the AI tags and gist of the old
  ///   text go even when the reply has none.
  /// - [onProgress] / [stop]: a local tag model's requests done of all (a
  ///   long recording runs in parts) and its Stop. A stopped run throws
  ///   `LocalLlmCancelled` and changes nothing.
  ///
  /// A local tag model reads the transcript as the phone joins it
  /// ([localTagText], R13), with the recording's length for the part times,
  /// and never a summary written by a local model (R17: it was trained on
  /// the cloud summary's layout); a cloud summary is read as on the cloud.
  Future<({int added, int removed, double cost})?> run(
    String recordingId, {
    required SettingsState settings,
    required ProviderKeys keys,
    Transcript? transcript,
    bool withGist = false,
    bool cleanup = false,
    void Function(int done, int total)? onProgress,
    LocalJobStop? stop,
  }) async {
    final scope = tagRunScope(settings);
    if (scope == null) return null;
    if (await _db.getRecording(recordingId) == null) return null;
    final t = transcript ?? await _db.getTranscriptForRecording(recordingId);
    if (t == null || t.fullText.isEmpty) return null;

    final model = settings.defaultTagModel;
    final local = isLocalTagModel(model);
    // A summary kept from an earlier transcript (Transcribe only) may not
    // match this text: tag from the transcript alone. A local model also
    // skips a local summary (R17).
    final summary = t.isSummaryFromEarlier || (local && isLocalSummaryModel(t.summaryModel)) ? null : t.summary;
    final language = aiNotesLanguageFor(settings.summaryLanguage, model: model);
    final customPrompt = settings.tagPromptFor(model);
    final TagReply reply;
    if (local) {
      final segments = await _db.getSegments(t.id);
      final recording = await _db.getRecording(recordingId);
      reply = await _tags.generateTags(
        segments.isEmpty ? t.fullText : localTagText(segments),
        model: model,
        keys: keys,
        allowedTags: scope.allowedTags,
        customPrompt: customPrompt,
        allowAiSuggestedTags: scope.allowNew,
        summary: summary,
        withGist: withGist,
        language: language,
        recordingLength: Duration(milliseconds: recording?.durationMs ?? 0),
        onProgress: onProgress,
        stop: stop,
        // Settings › Local inference › Long recordings.
        localFirstPartOnly: settings.localTagsFirstPartOnly,
      );
    } else if (withGist) {
      reply = await _tags.generateTags(
        t.fullText,
        model: model,
        keys: keys,
        allowedTags: scope.allowedTags,
        customPrompt: customPrompt,
        allowAiSuggestedTags: scope.allowNew,
        summary: summary,
        withGist: true,
        language: language,
      );
    } else {
      final s = await _tags.suggestTags(
        t.fullText,
        model: model,
        keys: keys,
        allowedTags: scope.allowedTags,
        customPrompt: customPrompt,
        allowAiSuggestedTags: scope.allowNew,
        summary: summary,
        language: language,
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
    Future<double> logUsage() => UsageLogger.text(_db, UsageOp.tagging,
        billedModel: reply.billedModel,
        inputTokens: reply.inputTokens,
        outputTokens: reply.outputTokens,
        cacheWriteTokens: reply.cacheWriteTokens,
        cacheReadTokens: reply.cacheReadTokens,
        recordingId: recordingId);
    // A Stop while the last reply came in: nothing is saved, but a cloud
    // reply was billed.
    if (!local && (stop?.isStopped ?? false)) await logUsage();
    stop?.check();

    // Deleted while it ran: no tag rows for an id that no longer exists
    // (they have no foreign key). In one transaction, so no other statement
    // comes between the check and the writes. deleteRecording removes the
    // transcript before the tags and the recording last: with the
    // transcript still there, its tag delete comes after these writes.
    var heldBack = false;
    final change = await _db.transaction(() async {
      // A Stop while the transaction waited to start (a newer tag job
      // replaced this one): nothing is saved.
      stop?.check();
      if (await _db.getRecording(recordingId) == null) return null;
      // Same call, so the gist costs nothing extra.
      final saveGist = withGist && (cleanup || reply.gist != null);
      if (await _db.getTranscriptForRecording(recordingId) == null) {
        // Transcribe again set this transcript aside meanwhile.
        heldBack = await _db.saveHeldTags(recordingId, t.id, reply.tags,
            clearWhenNone: cleanup, withGist: saveGist, gist: reply.gist);
        return null;
      }
      final c = await TagService.applyAutoTags(_db, recordingId, reply.tags, clearWhenNone: cleanup);
      if (saveGist) await _db.saveGist(t.id, reply.gist);
      return c;
    });
    if (heldBack) await logUsage();
    if (change == null) return null;
    return (added: change.added, removed: change.removed, cost: await logUsage());
  }

  /// [run] on a cloud model as a background job of its own ("Suggesting
  /// tags…"): the recording page's Suggest tags / Retag, which goes on when
  /// the user leaves holo. The other callers have a job of their own.
  ///
  /// iOS always shows a stop button with its progress ([hasSystemStop]): it
  /// ends the job at once with [LocalLlmCancelled] and the old tags stay; the
  /// request on its way ends unseen.
  Future<({int added, int removed, double cost})?> runAsJob(
    String recordingId, {
    required SettingsState settings,
    required ProviderKeys keys,
    Transcript? transcript,
  }) async {
    final stop = hasSystemStop ? LocalJobStop() : null;
    final stopped = Completer<Never>();
    final work = CloudWork.begin('suggest-tags:$recordingId', AppText.suggestingTagsNotice,
        recordingId: recordingId,
        onStop: stop == null
            ? null
            : () {
                unawaited(stop.stop());
                if (!stopped.isCompleted) stopped.completeError(const LocalLlmCancelled());
              });
    try {
      final tagging = run(recordingId, settings: settings, keys: keys, transcript: transcript, stop: stop);
      return await (stop == null ? tagging : Future.any([tagging, stopped.future]));
    } finally {
      work.end();
    }
  }
}
