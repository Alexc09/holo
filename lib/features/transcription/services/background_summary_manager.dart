import 'dart:async';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/text_model_client.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/job_notifications.dart';
import '../../../core/services/usage_logger.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/summary_language.dart';
import '../../chat/services/library_ask.dart' show LibraryAsk;
import '../../../core/utils/transcript_context.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/ai_place.dart' show cloudAiOff;
import '../../local_ai/services/rough_notes.dart' show isRoughNotesModel;
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/data_use_disclosure.dart' show hasDataUseConsent;
import '../providers/transcription_provider.dart';
import 'background_transcription_manager.dart' show interruptedJobsRecoveryProvider;
import 'rough_notes_manager.dart' show roughNotesProvider;
import 'summary_service.dart';

class SummaryTask {
  final String recordingId;
  final String modelId;
  final SummaryPreset preset;
  final Stopwatch stopwatch = Stopwatch();
  bool isComplete = false;

  /// Plain-English reason when the run failed (see [describeAiError]);
  /// null while running or after success. Also persisted on the transcript
  /// row (`summaryError`), so it survives leaving the page.
  String? error;
  final Completer<void> _completer = Completer<void>();

  SummaryTask({
    required this.recordingId,
    required this.modelId,
    this.preset = SummaryPreset.standard,
  }) {
    stopwatch.start();
  }

  Future<void> get future => _completer.future;

  void complete({String? error}) {
    isComplete = true;
    this.error = error;
    stopwatch.stop();
    if (!_completer.isCompleted) _completer.complete();
  }
}

class BackgroundSummaryManager extends StateNotifier<Map<String, SummaryTask>> {
  final Ref _ref;

  BackgroundSummaryManager(this._ref) : super({});

  /// Starts (or restarts after a failure) a summary for [recordingId].
  /// [preset] picks the style; [instructions] is the tray's edited prompt and
  /// applies to this run only (D-R2) — null means the preset's own text, or
  /// for Standard the saved Settings › Prompts summary prompt.
  ///
  /// The phone's model ([isRoughNotesModel], picked in the Summaries menu
  /// or the Summarize tray) runs the phone summary job instead
  /// ([roughNotesProvider]): nothing is sent, so no data-use check, and it
  /// uses Settings › Prompts › Local summary prompt, not [preset] or
  /// [instructions]. Returns once it has started.
  Future<void> startSummary(
    String recordingId, {
    required String modelId,
    SummaryPreset preset = SummaryPreset.standard,
    String? instructions,
  }) async {
    if (state.containsKey(recordingId) && !state[recordingId]!.isComplete) return;
    if (isRoughNotesModel(modelId)) {
      unawaited(_ref.read(roughNotesProvider.notifier).start(recordingId, model: modelId));
      return;
    }
    // A phone summary is being written for it: one summary at a time.
    if (_ref.read(roughNotesProvider)[recordingId]?.isRunning ?? false) return;

    final task = SummaryTask(recordingId: recordingId, modelId: modelId, preset: preset);
    state = {...state, recordingId: task};

    // No data-use consent, nothing sent (Summarize asks first; the
    // auto-summary just doesn't start). Nor while AI runs on this phone
    // only: the backstop under the screens' locks.
    if (!await hasDataUseConsent() || await cloudAiOff()) {
      state = Map.of(state)..remove(recordingId);
      return;
    }

    _runSummary(task, instructions);
  }

  Future<void> _runSummary(SummaryTask task, String? instructions) async {
    final recordingId = task.recordingId;
    final modelId = task.modelId;
    final jobId = 'summary:$recordingId';
    BackgroundWorkKeeper.begin(jobId, 'Summarizing…', recordingId: recordingId);
    final db = _ref.read(databaseProvider);
    Transcript? transcript;
    var title = '';
    try {
      title = (await db.getRecording(recordingId))?.title ?? '';
      BackgroundWorkKeeper.update(jobId, 'Summarizing ${JobNotifications.quote(title)}…');
      transcript = await db.getTranscriptForRecording(recordingId);
      if (transcript == null || transcript.fullText.isEmpty) {
        task.complete(error: 'No transcript found');
        state = {...state};
        return;
      }
      // Start-up recovery flips any summary still marked "running" to failed;
      // let it finish first so it cannot catch this one.
      try {
        await _ref.read(interruptedJobsRecoveryProvider.future);
      } catch (_) {
        // A failed clean-up must not block summarizing.
      }
      await db.markSummaryRunning(transcript.id);

      final keys = await loadProviderKeys();
      final settings = _ref.read(settingsProvider).valueOrNull ?? const SettingsState();

      // Prefer a speaker-labeled transcript so the model can attribute points
      // and action items to specific speakers (using the user-editable labels).
      final segments = await db.getSegments(transcript.id);
      final summaryInput =
          TranscriptContext.speakerLabeledText(segments) ?? transcript.fullText;
      final speakers = TranscriptContext.speakers(segments);

      final template = SummaryPromptBuilder.template(
        preset: task.preset,
        savedSummaryPrompt: settings.summaryPrompt,
        override: instructions,
      );

      final result = await SummaryService().summarize(
        summaryInput,
        model: modelId,
        template: template,
        speakers: speakers,
        unnamedSpeakers: TranscriptContext.unnamedSpeakers(segments),
        keys: keys,
        language: summaryLanguageForPrompt(settings.summaryLanguage),
      );

      await db.saveSummary(
        transcript.id,
        summary: result.summary.toPlainText(),
        summaryJson: result.summary.toJsonString(),
        model: modelId,
        preset: task.preset.id,
        prompt: template,
      );
      // The gist comes from the "Tags and gists" model:
      // a summary only fills one the transcript doesn't have yet.
      final gist = result.summary.gist == null ? null : LibraryAsk.cleanGist(result.summary.gist!);
      if (gist != null) await db.saveGistIfEmpty(transcript.id, gist);

      final inputReported = result.inputTokens > 0 || result.cacheWriteTokens > 0 || result.cacheReadTokens > 0;
      final inputTokens = inputReported
          ? result.inputTokens
          : ApiPricing.estimateTokens(summaryInput) + ApiPricing.summaryPromptOverheadTokens;
      final outputTokens = result.outputTokens > 0
          ? result.outputTokens
          : ApiPricing.estimateTokens(result.raw);
      await UsageLogger.text(db, UsageOp.summary,
          billedModel: result.billedModel,
          inputTokens: inputTokens,
          outputTokens: outputTokens,
          cacheWriteTokens: result.cacheWriteTokens,
          cacheReadTokens: result.cacheReadTokens,
          recordingId: recordingId);

      _ref.invalidate(transcriptProvider(recordingId));
      task.complete();
      state = {...state};
      unawaited(JobNotifications.summaryReady(recordingId, title));
    } catch (e) {
      final reason = describeAiError(e);
      if (e is EmptySummaryError) await _logEmptyReply(recordingId, e.reply);
      if (transcript != null) {
        try {
          await db.markSummaryFailed(transcript.id, error: reason, model: modelId);
          _ref.invalidate(transcriptProvider(recordingId));
        } catch (_) {
          // The in-memory task still carries the error.
        }
      }
      task.complete(error: reason);
      state = {...state};
      unawaited(JobNotifications.summaryFailed(recordingId, title));
    } finally {
      BackgroundWorkKeeper.end(jobId);
    }
  }

  /// An empty summary was billed too: logged when the provider told the
  /// token counts, never estimated.
  Future<void> _logEmptyReply(String recordingId, TextReply reply) async {
    if (reply.promptTokens == 0 && reply.outputTokens == 0) return;
    try {
      await UsageLogger.text(_ref.read(databaseProvider), UsageOp.summary,
          billedModel: reply.billedModel,
          inputTokens: reply.inputTokens,
          outputTokens: reply.outputTokens,
          cacheWriteTokens: reply.cacheWriteTokens,
          cacheReadTokens: reply.cacheReadTokens,
          recordingId: recordingId);
    } catch (e) {
      // The summary's own failure matters more to the user than its cost line.
      if (kDebugMode) debugPrint('[Summary] empty reply not logged: $e');
    }
  }

  void dismissTask(String recordingId) {
    final task = state[recordingId];
    if (task != null && task.isComplete) {
      state = Map.from(state)..remove(recordingId);
    }
  }
}

final backgroundSummaryProvider =
    StateNotifierProvider<BackgroundSummaryManager, Map<String, SummaryTask>>(
  (ref) => BackgroundSummaryManager(ref),
);
