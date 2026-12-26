// The phone summary job (1.1.8): writes a recording's summary with the
// phone's own model and saves it as its summary (model
// AppConstants.roughNotesModelLocal), shown as a normal Summary with the
// line "Written on this phone · LFM2.5 1.2B" (it was "Rough notes" until
// 2026-11-22). A Summarize with that model goes here through
// BackgroundSummaryManager.startSummary. The method is
// features/local_ai/services/rough_notes.dart; this file reads the
// transcript, runs it, saves the result and tracks each run for the Summary
// tab and Home. It lives in transcription (next to BackgroundSummaryManager)
// so local_ai imports no other feature (architecture_layering_test).

import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/provider_registry.dart';
import '../../../core/api/providers/phone_text.dart';
import '../../../core/api/text_model_client.dart';
import '../../../core/config/app_text.dart';
import '../../../core/config/prompt_texts.dart';
import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/job_notifications.dart';
import '../../../core/services/local_llm_channel.dart' show LocalLlmCancelled, LocalLlmException, localTokenEstimate;
import '../../../core/services/usage_logger.dart';
import '../../../core/utils/constants.dart';
import '../../chat/services/library_ask.dart' show LibraryAsk;
import '../../home/providers/recordings_provider.dart' show databaseProvider;
import '../../local_ai/services/local_ai.dart' show aiNotesLanguageFor, localSummaryModelFor;
import '../../local_ai/services/rough_notes.dart';
import '../../settings/providers/settings_provider.dart' show settingsProvider;
import '../providers/transcription_provider.dart' show transcriptProvider;
import 'interrupted_phone_jobs.dart';
import 'summary_service.dart' show StructuredSummary;

/// [notes] as the summary the Summary tab shows: the overview and every
/// point, no decisions or action items.
StructuredSummary roughNotesSummary(RoughNotes notes) =>
    StructuredSummary(overview: notes.overview, points: notes.points, gist: notes.gist);

/// One run's line to the phone's model: [call] sends one prompt; [cancel]
/// ends the call in progress (and every later one of this run).
typedef RoughRun = ({RoughCall call, void Function() cancel});

/// The phone's model for the local summary pick [model] (Qwen's or LFM's),
/// through [ProviderRegistry.text] (a one-off request, the system line from
/// phone/rough_notes_system.md). The registry's phone client ([PhoneText])
/// runs each call in the one-job-at-a-time phone lane; its cancel ends only
/// this run's call, also one still waiting its turn. [onStart] runs each
/// time a call's turn comes.
RoughRun phoneRoughRun({String model = AppConstants.roughNotesModelQwen, void Function()? onStart}) {
  final client = ProviderRegistry.text(model, ProviderKeys.none);
  if (client is! PhoneText) {
    throw StateError('$model must route to PhoneText, got ${client.runtimeType}');
  }
  client.onStart = onStart;
  return (
    call: (prompt, maxOutputTokens) async {
      try {
        final reply = await client.complete(TextRequest(
          model: model,
          system: Prompts.phoneRoughNotesSystem.text,
          messages: [
            {'role': 'user', 'content': prompt},
          ],
          maxTokens: maxOutputTokens,
          oneOff: true,
        ));
        return reply.text;
      } on LocalLlmCancelled {
        throw const RoughNotesCancelled();
      }
    },
    cancel: () => unawaited(client.cancel()),
  );
}

/// One rough-notes run for a recording.
class RoughNotesTask {
  RoughNotesTask(this.recordingId) {
    stopwatch.start();
  }
  final String recordingId;
  final Stopwatch stopwatch = Stopwatch();

  /// Part [part] of [parts] is being read; [part] > [parts] = the overview.
  int part = 0;
  int parts = 0;

  /// Its first turn in the phone's job line hasn't come: another phone job
  /// runs, or a stopped one still winds down.
  bool isWaiting = false;
  bool cancelled = false;
  bool done = false;
  final _ended = Completer<void>();

  /// Why it didn't finish, in words for the user (not set when cancelled).
  String? error;

  bool get isRunning => !done;

  /// How far along, 0–1: the parts read, with the overview as one more step.
  double get fraction => roughNotesFraction(part, parts);
}

/// What a failed run says on the Summary tab.
String get roughNotesFailedMessage => AppText.phoneSummaryFailed;

/// Where [task] is, in words: "Waiting for the phone", "Part 3 of 9" or
/// "Overview" (the Summary tab and the notification).
String phoneSummaryStep(RoughNotesTask task) => task.isWaiting || task.parts == 0
    ? AppText.phoneSummaryWaiting
    : task.part > task.parts
        ? AppText.phoneSummaryOverviewStep
        : AppText.phoneSummaryPart(task.part, task.parts);

/// Local summary runs by recording id, one at a time per recording. A run
/// that finishes leaves the map (the saved summary shows); a failed one stays
/// with its [RoughNotesTask.error] until [dismiss]; a cancelled one leaves
/// it and saves nothing.
class RoughNotesManager extends StateNotifier<Map<String, RoughNotesTask>> {
  /// [run] replaces the phone's model (tests).
  RoughNotesManager(this._ref, {RoughRun Function()? run})
      : _testRun = run,
        super(const {});

  final Ref _ref;
  final RoughRun Function()? _testRun;
  final _runs = <String, RoughRun>{};

  /// Writes [recordingId]'s summary on the phone and saves it, with the
  /// local summary pick [model] (the Summarize tray's pick), else the
  /// Summaries pick's local model, else the default one.
  /// Returns when the run ends (finished, failed or cancelled); does
  /// nothing while one is already running for it.
  Future<void> start(String recordingId, {String? model}) async {
    if (state[recordingId]?.isRunning ?? false) return;
    final task = RoughNotesTask(recordingId);
    state = {...state, recordingId: task};
    final jobId = 'rough-notes:$recordingId';
    unawaited(BackgroundWorkKeeper.begin(jobId, AppText.phoneSummaryNotice, recordingId: recordingId, onDevice: true));
    final db = _ref.read(databaseProvider);
    var title = '';
    try {
      // Noted while it works: a kill shows the summary as stopped when the
      // app closed at the next start, like a cloud summary.
      await markPhoneJob(PhoneJobKind.summary, recordingId, running: true);
      // Cancelled while the note was written: [cancel] may have cleared it first.
      if (task.cancelled) await markPhoneJob(PhoneJobKind.summary, recordingId, running: false);
      final settings = await _ref.read(settingsProvider.future);
      // The Summaries pick's local model (Qwen or LFM), else the default
      // one: it writes, and the summary is saved under it.
      final writer = localSummaryModelFor(model ?? settings.defaultSummaryModel);
      void showStep() {
        if (mounted) state = {...state};
        unawaited(BackgroundWorkKeeper.update(jobId, AppText.phoneSummaryNoticeStep(phoneSummaryStep(task))));
      }

      task.isWaiting = _testRun == null;
      final run = _runs[recordingId] = _testRun?.call() ??
          phoneRoughRun(
            model: writer,
            onStart: () {
              if (!task.isWaiting) return;
              task.isWaiting = false;
              showStep();
            },
          );
      title = (await db.getRecording(recordingId))?.title ?? '';
      final transcript = await db.getTranscriptForRecording(recordingId);
      if (transcript == null) throw StateError('No transcript for recording $recordingId');
      final segments = await db.getSegments(transcript.id);
      // Token counts for the usage row, estimated as PhoneText does for the
      // phone tags' rows (system line + prompt in, answer out).
      var inputTokens = 0, outputTokens = 0;
      Future<String> counted(String prompt, int maxOutputTokens) async {
        final text = await run.call(prompt, maxOutputTokens);
        inputTokens += localTokenEstimate('${Prompts.phoneRoughNotesSystem.text}\n$prompt');
        outputTokens += localTokenEstimate(text);
        return text;
      }

      final notes = await writeRoughNotes(
        segments,
        instruction: settings.roughNotesPrompt,
        language: aiNotesLanguageFor(settings.summaryLanguage, model: writer),
        call: counted,
        cancelled: () => task.cancelled,
        progress: (part, parts) {
          task
            ..part = part
            ..parts = parts;
          showStep();
        },
      );
      final summary = roughNotesSummary(notes);
      await db.saveSummary(
        transcript.id,
        summary: summary.toPlainText(),
        summaryJson: summary.toJsonString(),
        model: writer,
      );
      final gist = notes.gist == null ? null : LibraryAsk.cleanGist(notes.gist!);
      // A gist the tags already wrote stays, as with cloud summaries.
      if (gist != null) await db.saveGistIfEmpty(transcript.id, gist);
      // One usage row, like the phone tags': nothing billed (cost 0), so
      // Settings › Usage lists phone summaries too.
      await UsageLogger.text(db, UsageOp.summary,
          billedModel: writer, inputTokens: inputTokens, outputTokens: outputTokens, recordingId: recordingId);
      _ref.invalidate(transcriptProvider(recordingId));
      if (!task.cancelled) unawaited(JobNotifications.summaryReady(recordingId, title));
    } on RoughNotesCancelled {
      // Stopped by the user: nothing saved, nothing to say.
    } catch (e) {
      // A failure that raced a Cancel says nothing either.
      // The phone's own reason ("Download the … model first") when it has one.
      if (!task.cancelled) task.error = e is LocalLlmException ? e.message : roughNotesFailedMessage;
      if (kDebugMode) debugPrint('[RoughNotes] $e');
    } finally {
      _runs.remove(recordingId);
      task
        ..done = true
        ..stopwatch.stop();
      if (mounted) state = task.error == null ? ({...state}..remove(recordingId)) : {...state};
      unawaited(BackgroundWorkKeeper.end(jobId));
      unawaited(markPhoneJob(PhoneJobKind.summary, recordingId, running: false));
      task._ended.complete();
    }
  }

  /// Stops [recordingId]'s run at once; nothing is saved. The phone's model
  /// may still wind down unseen (LocalLlm.complete): the next phone job waits
  /// for it in the lane.
  void cancel(String recordingId) {
    final task = state[recordingId];
    if (task == null || !task.isRunning) return;
    task.cancelled = true;
    state = {...state};
    // The user stopped it: an app kill before the run ends is no
    // interruption to tell at the next start.
    unawaited(markPhoneJob(PhoneJobKind.summary, recordingId, running: false));
    _runs[recordingId]?.cancel();
  }

  /// Completes once a run stopped by [cancel] is over, so that the next
  /// summary can start; at once when none is ending.
  Future<void> stopped(String recordingId) async {
    final task = state[recordingId];
    if (task != null && task.isRunning && task.cancelled) await task._ended.future;
  }

  /// Clears a failed run's message.
  void dismiss(String recordingId) {
    if (state[recordingId]?.isRunning ?? true) return;
    state = {...state}..remove(recordingId);
  }
}

/// Rough-notes runs by recording id (app-wide, like backgroundSummaryProvider:
/// a run goes on after its page closes).
final roughNotesProvider = StateNotifierProvider<RoughNotesManager, Map<String, RoughNotesTask>>(
  (ref) => RoughNotesManager(ref),
);
