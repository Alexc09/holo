// "Prepare older recordings": a user-started run that writes the one-line
// gist "Ask across recordings" indexes for recordings that have neither a
// summary nor a gist (new recordings get one free with auto-tag). Never
// automatic: the library chat shows the estimated cost and asks first.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/local_llm_channel.dart' show LocalLlm, LocalLlmException, localExcerpt;
import '../../../core/services/usage_logger.dart';
import '../../../core/utils/summary_language.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/ai_place.dart' show resolveTagModel;
import '../../local_ai/services/local_ai.dart' show isLocalTagModel;
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/data_use_disclosure.dart' show hasDataUseConsent;
import '../services/chat_service.dart';
import '../services/library_ask.dart';
import '../view_models/chat_view_model.dart';
import '../view_models/library_chat_view_model.dart' show libraryChatServiceProvider;

/// What the "Prepare older recordings" card needs: how many recordings lack
/// a gist, what preparing them costs with the tag model, and whether holo
/// picks recordings at all (a library under the read-all size is read whole,
/// so gists don't matter).
class GistBackfillInfo {
  const GistBackfillInfo({required this.count, required this.cost, required this.model, required this.picks});
  final int count;
  final double cost;
  final String model;
  final bool picks;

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
  // The model the run will use: in Both, the phone's (free) or the cloud
  // one while the phone's isn't downloaded.
  final model = await resolveTagModel(settings.defaultTagModel);
  return GistBackfillInfo(
    count: missing.length,
    cost: LibraryAsk.gistBackfillCost(model, missing),
    model: model,
    picks: tokens >= LibraryAsk.readAllUnderTokens,
  );
});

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
}

class GistBackfillNotifier extends StateNotifier<GistBackfillState> {
  GistBackfillNotifier(this._ref) : super(const GistBackfillState());
  final Ref _ref;

  static const jobId = 'gists';

  Future<void> start() async {
    if (state.isRunning) return;
    final settings = await _ref.read(settingsProvider.future);
    // The phone's tag model whenever AI runs on this phone only; in Both,
    // the cloud one while the phone's isn't downloaded.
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
    if (onPhone && !await LocalLlm.instance.isReady()) {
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
    state = GistBackfillState(isRunning: true, total: todo.length);
    unawaited(BackgroundWorkKeeper.begin(jobId, 'Preparing recordings for questions…', onDevice: onPhone));
    var done = 0;
    var prepared = 0;
    var failed = 0;
    var cost = 0.0;
    String? failure;
    try {
      const batchSize = 5;
      for (var i = 0; i < todo.length; i += batchSize) {
        // Data use withdrawn mid-run: no further calls.
        if (!onPhone && !await hasDataUseConsent()) break;
        final batch = todo.skip(i).take(batchSize);
        final results = await Future.wait(batch.map((r) async {
          try {
            final text = r.transcript!.fullText;
            final reply = await chat.sendMessage(
              // The phone reads an excerpt that fits its 4,096 tokens.
              LibraryAsk.gistPrompt(onPhone ? localExcerpt(text) : text,
                  language: summaryLanguageForPrompt(settings.summaryLanguage)),
              '',
              const [],
              model: model,
              keys: settings.providerKeys,
            );
            final c = await UsageLogger.text(db, UsageOp.tagging,
                billedModel: reply.billedModel,
                inputTokens: reply.inputTokens,
                outputTokens: reply.outputTokens,
                cacheWriteTokens: reply.cacheWriteTokens,
                cacheReadTokens: reply.cacheReadTokens,
                recordingId: r.recording.id);
            final gist = LibraryAsk.cleanGist(reply.text);
            if (gist != null) await db.saveGist(r.transcript!.id, gist);
            return (cost: c, ok: gist != null, error: null as String?);
          } catch (e) {
            // A phone failure is already in plain words.
            final error = e is LocalLlmException ? e.message : ChatViewModel.describeFailure(e, provider, modelId: model).title;
            return (cost: 0.0, ok: false, error: error);
          }
        }));
        for (final r in results) {
          done++;
          cost += r.cost;
          if (r.ok) {
            prepared++;
          } else {
            failed++;
            failure ??= r.error;
          }
        }
        state = GistBackfillState(isRunning: true, total: todo.length, completed: done, failed: failed, totalCost: cost);
        unawaited(BackgroundWorkKeeper.update(jobId, 'Preparing recordings · $done of ${todo.length}'));
      }
    } finally {
      unawaited(BackgroundWorkKeeper.end(jobId));
    }
    state = GistBackfillState(
      total: todo.length,
      completed: prepared,
      failed: failed,
      totalCost: cost,
      failureDetail: failure,
      isDone: true,
    );
    _ref.invalidate(gistBackfillInfoProvider);
  }
}

final gistBackfillProvider =
    StateNotifierProvider<GistBackfillNotifier, GistBackfillState>((ref) => GistBackfillNotifier(ref));
