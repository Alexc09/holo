// "Prepare older recordings": a user-started run that writes the one-line
// gist "Ask across recordings" indexes for recordings that have neither a
// summary nor a gist (new recordings get one free with auto-tag). Never
// automatic: the library chat shows the estimated cost and asks first.
// On the fine-tuned local model (a pack with strictListPrompt) it sends the
// trained tags + gist request instead of the gist-only one, which that model
// never saw in training, and keeps only the gist (plan R8).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/text_model_client.dart' show TextRequest;
import '../../../core/config/app_text.dart';
import '../../../core/config/app_tuning.dart';
import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/local_llm_channel.dart'
    show LocalLlm, LocalLlmCancelled, LocalLlmException, localExcerpt;
import '../../../core/services/usage_logger.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/ai_place.dart' show resolveTagModel;
import '../../local_ai/services/local_ai.dart'
    show aiNotesLanguageFor, isLocalTagModel, localTextPackFor, localTextPackOrDefault;
import '../../settings/providers/retag_provider.dart' show tagServiceProvider;
import '../../settings/providers/settings_provider.dart';
import '../../transcription/services/tag_service.dart';
import '../../transcription/services/tagging_action.dart' show tagRunScope;
import '../../settings/widgets/data_use_disclosure.dart' show hasDataUseConsent;
import '../services/chat_service.dart';
import '../services/library_ask.dart';
import '../view_models/chat_view_model.dart';
import '../view_models/library_chat_view_model.dart' show libraryChatServiceProvider;

/// What the "Prepare older recordings" card needs: how many recordings lack
/// a gist, what preparing them costs with the tag model, and whether holo
/// picks recordings at all (a library under the read-all size is read whole,
/// so gists don't matter). [seconds]: on a phone model, about how long the
/// run takes (0 in the cloud or when unknown).
class GistBackfillInfo {
  const GistBackfillInfo(
      {required this.count, required this.cost, required this.model, required this.picks, this.seconds = 0});
  final int count;
  final double cost;
  final String model;
  final bool picks;
  final int seconds;

  bool get worthIt => count > 0 && picks;
}

final gistBackfillInfoProvider = FutureProvider.autoDispose<GistBackfillInfo>((ref) async {
  final db = ref.watch(databaseProvider);
  final settings = await ref.watch(settingsProvider.future);
  final rows = await db.getRecordingsWithTranscript();
  final lines = await db.countSegmentsByTranscript();
  var tokens = 0;
  final missing = <String>[];
  for (final r in rows) {
    final t = r.transcript;
    if (t == null || t.fullText.trim().isEmpty) continue;
    tokens += LibraryAsk.transcriptTokens(t.fullText, lines[t.id] ?? 0);
    if (LibraryAsk.needsGist(t)) missing.add(t.fullText);
  }
  // The model the run will use: a phone pick stays the phone's (free; the
  // run says when it isn't downloaded).
  final model = await resolveTagModel(settings.defaultTagModel);
  return GistBackfillInfo(
    count: missing.length,
    cost: LibraryAsk.gistBackfillCost(model, missing),
    model: model,
    picks: tokens >= LibraryAsk.readAllUnderTokens,
    seconds: isLocalTagModel(model) ? missing.length * localGistSeconds(model) : 0,
  );
});

/// Seconds one recording takes to prepare on the phone's model [model]: one
/// whole request each (an excerpt that fits), from its pack's measured
/// `tagSecondsWhole` (phone_models.json), else app.json's
/// `phoneAi.llm.retagSecondsPerRecording`.
int localGistSeconds(String model) =>
    localTextPackOrDefault(model)?.tagSecondsWhole ?? appTuning.phoneAi.llm.retagSecondsPerRecording;

class GistBackfillState {
  const GistBackfillState({
    this.isRunning = false,
    this.total = 0,
    this.completed = 0,
    this.failed = 0,
    this.totalCost = 0,
    this.error,
    this.failureDetail,
    this.isDone = false,
    this.onPhone = false,
    this.stopping = false,
    this.stopped = false,
  });

  final bool isRunning;
  final int total;

  /// Running: recordings handled so far. Done: recordings prepared.
  final int completed;
  final int failed;
  final double totalCost;

  /// Why it didn't start (no key, unknown model).
  final String? error;
  final String? failureDetail;
  final bool isDone;

  /// The run uses a local model.
  final bool onPhone;

  /// Stop preparing was tapped ([stopping], until the run has ended);
  /// [stopped]: a Stop left recordings out ([completed] were prepared).
  final bool stopping;
  final bool stopped;

  /// After Stop on a cloud model, until the run ends: recordings already
  /// sent finish. On the phone the run ends at once: null.
  String? get stoppingLine => stopping && !onPhone ? AppText.preparingStoppingCloud : null;
}

class GistBackfillNotifier extends StateNotifier<GistBackfillState> {
  GistBackfillNotifier(this._ref) : super(const GistBackfillState());
  final Ref _ref;

  static const jobId = 'gists';

  /// The running run's Stop: no recording starts after it; on the phone the
  /// request running ends too (its recording keeps no gist).
  LocalJobStop? _stop;

  /// Stop preparing: recordings already prepared keep their gists; the
  /// rest stay as they were and can be prepared later.
  Future<void> stop() async {
    final s = _stop;
    if (s == null || s.isStopped || !state.isRunning) return;
    state = GistBackfillState(
      isRunning: true,
      total: state.total,
      completed: state.completed,
      failed: state.failed,
      totalCost: state.totalCost,
      onPhone: state.onPhone,
      stopping: true,
    );
    // The notification has no Stop button: its line says it is stopping.
    final line = state.stoppingLine;
    if (line != null) unawaited(BackgroundWorkKeeper.update(jobId, line));
    await s.stop();
  }

  Future<void> start() async {
    if (state.isRunning) return;
    final settings = await _ref.read(settingsProvider.future);
    // The phone's tag model whenever AI runs on this phone only; a phone
    // pick not downloaded says so below (never the cloud).
    final model = await resolveTagModel(settings.defaultTagModel);
    final onPhone = isLocalTagModel(model);
    // On the phone nothing is sent, so no data-use consent is needed.
    if (!onPhone && !await hasDataUseConsent()) return;
    final provider = ChatService.providerOf(model);
    if (provider == null) {
      state = const GistBackfillState(error: 'This model isn’t available any more. Pick another tag model first');
      return;
    }
    if (provider.needsKey && settings.apiKeyForModel(model, provider).isEmpty) {
      state = GistBackfillState(error: missingKeyLine(model, provider));
      return;
    }
    if (onPhone && !await LocalLlm.instance.isReady(model: model)) {
      state = const GistBackfillState(error: LocalLlmException.notDownloadedMessage);
      return;
    }

    final db = _ref.read(databaseProvider);
    final todo = [
      for (final r in await db.getRecordingsWithTranscript())
        if (r.transcript != null && LibraryAsk.needsGist(r.transcript!)) r,
    ];
    if (todo.isEmpty) {
      state = const GistBackfillState(isDone: true);
      return;
    }

    final chat = _ref.read(libraryChatServiceProvider);
    final tags = _ref.read(tagServiceProvider);
    final trainedTagRequest = onPhone && (localTextPackFor(model)?.strictListPrompt ?? false);
    final stop = _stop = LocalJobStop();
    state = GistBackfillState(isRunning: true, total: todo.length, onPhone: onPhone);
    unawaited(BackgroundWorkKeeper.begin(jobId, 'Preparing recordings for questions…', onDevice: onPhone));
    var done = 0;
    var prepared = 0;
    var failed = 0;
    var cost = 0.0;
    String? failure;
    // Counts each recording as it ends, so the card and the notification
    // move one by one (the phone runs one recording at a time).
    void tally(({double cost, bool ok, String? error, bool stopped}) r) {
      if (r.stopped) return;
      done++;
      cost += r.cost;
      if (r.ok) {
        prepared++;
      } else {
        failed++;
        failure ??= r.error;
      }
      state = GistBackfillState(
        isRunning: true,
        total: todo.length,
        completed: done,
        failed: failed,
        totalCost: cost,
        onPhone: onPhone,
        stopping: stop.isStopped,
      );
      if (!stop.isStopped) {
        unawaited(BackgroundWorkKeeper.update(jobId, 'Preparing recordings · $done of ${todo.length}'));
      }
    }

    try {
      const batchSize = 5;
      for (var i = 0; i < todo.length; i += batchSize) {
        // Data use withdrawn mid-run: no further calls.
        if (!onPhone && !await hasDataUseConsent()) break;
        // Stopped: no next recording starts.
        if (stop.isStopped) break;
        final batch = todo.skip(i).take(batchSize);
        await Future.wait(batch.map((r) async {
          try {
            // A local model reads the transcript as the phone joins it (R13).
            final segments = onPhone ? await db.getSegments(r.transcript!.id) : const <TranscriptSegment>[];
            final text = segments.isEmpty ? r.transcript!.fullText : localTagText(segments);
            final language = aiNotesLanguageFor(settings.summaryLanguage, model: model);
            final TagReply reply;
            if (trainedTagRequest) {
              reply = await gistByTagRequest(tags, text,
                  model: model, settings: settings, language: language, stop: stop);
            } else if (onPhone) {
              // The local gist-only request (it names the language), run
              // with the Stop (the phone reads an excerpt that fits its
              // 4,096 tokens).
              final prompt = LibraryAsk.localGistPrompt(localExcerpt(text), language: language);
              final m = await phoneTextCall(
                TextRequest(
                  model: model,
                  system: ChatService.systemPrompt('', question: prompt),
                  messages: [
                    {'role': 'user', 'content': prompt},
                  ],
                  oneOff: true,
                ),
                stop,
              );
              reply = (
                tags: const <String>[],
                gist: LibraryAsk.cleanGist(m.text),
                inputTokens: m.inputTokens,
                outputTokens: m.outputTokens,
                billedModel: m.billedModel,
                cacheWriteTokens: m.cacheWriteTokens,
                cacheReadTokens: m.cacheReadTokens,
              );
            } else {
              final m = await chat.sendMessage(
                LibraryAsk.gistPrompt(text, language: language),
                '',
                const [],
                model: model,
                keys: settings.providerKeys,
              );
              reply = (
                tags: const <String>[],
                gist: LibraryAsk.cleanGist(m.text),
                inputTokens: m.inputTokens,
                outputTokens: m.outputTokens,
                billedModel: m.billedModel,
                cacheWriteTokens: m.cacheWriteTokens,
                cacheReadTokens: m.cacheReadTokens,
              );
            }
            final c = await UsageLogger.text(db, UsageOp.tagging,
                billedModel: reply.billedModel,
                inputTokens: reply.inputTokens,
                outputTokens: reply.outputTokens,
                cacheWriteTokens: reply.cacheWriteTokens,
                cacheReadTokens: reply.cacheReadTokens,
                recordingId: r.recording.id);
            // Only the gist is saved; the tags of a tag request are dropped.
            final gist = reply.gist;
            if (gist != null) await db.saveGist(r.transcript!.id, gist);
            tally((cost: c, ok: gist != null, error: null, stopped: false));
          } on LocalLlmCancelled {
            // Stopped: this one stays as it was; it is not a failure.
            tally((cost: 0.0, ok: false, error: null, stopped: true));
          } catch (e) {
            // A phone failure is already in plain words.
            final error = e is LocalLlmException ? e.message : ChatViewModel.describeFailure(e, provider, modelId: model).title;
            tally((cost: 0.0, ok: false, error: error, stopped: false));
          }
        }));
      }
    } finally {
      _stop = null;
      unawaited(BackgroundWorkKeeper.end(jobId));
    }
    state = GistBackfillState(
      total: todo.length,
      completed: prepared,
      failed: failed,
      totalCost: cost,
      failureDetail: failure,
      isDone: true,
      onPhone: onPhone,
      // A Stop that came after the last ones were sent left nothing out.
      stopped: stop.isStopped && done < todo.length,
    );
    _ref.invalidate(gistBackfillInfoProvider);
  }
}

/// The trained whole tags + gist request for [transcript] on the local
/// model [model]: the user's tag settings as a Retag sends them
/// ([tagRunScope], the effective tag prompt; with no tags allowed at all,
/// the no-list mode, since the tags are dropped anyway), the gist in
/// [language]. A long recording sends only its first-3,000 excerpt as one
/// whole request (a trained request), never parts and a merge, so Ask across
/// recordings doesn't wait minutes per recording: the text is cut before
/// TagService sees it, and an excerpt that fits is never cut again. [stop]
/// ends it (it then throws `LocalLlmCancelled`).
Future<TagReply> gistByTagRequest(
  TagService tags,
  String transcript, {
  required String model,
  required SettingsState settings,
  String? language,
  LocalJobStop? stop,
}) {
  final scope = tagRunScope(settings) ?? (allowedTags: null, allowNew: true);
  return tags.generateTags(
    localExcerpt(transcript),
    model: model,
    keys: settings.providerKeys,
    allowedTags: scope.allowedTags,
    customPrompt: settings.tagPromptFor(model),
    allowAiSuggestedTags: scope.allowNew,
    withGist: true,
    language: language,
    stop: stop,
  );
}

final gistBackfillProvider =
    StateNotifierProvider<GistBackfillNotifier, GistBackfillState>((ref) => GistBackfillNotifier(ref));
