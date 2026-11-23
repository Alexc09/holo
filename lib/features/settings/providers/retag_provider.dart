import 'dart:async';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/local_llm_channel.dart' show LocalLlm, LocalLlmException;
import '../../chat/services/chat_service.dart';
import '../../chat/view_models/chat_view_model.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/ai_place.dart' show resolveTagModel;
import '../../local_ai/providers/local_notes.dart' show LocalNote, localNotesProvider;
import '../../local_ai/services/local_ai.dart' show isLocalTagModel;
import '../../transcription/providers/tag_provider.dart';
import '../../transcription/services/tag_service.dart';
import '../../transcription/services/tagging_action.dart';
import 'settings_provider.dart';
import '../widgets/data_use_disclosure.dart' show hasDataUseConsent;

// Settings › Tags and the recording page read the tagging scope from here.
export '../../transcription/services/tagging_action.dart' show tagRunScope;

/// The tag service every AI tagging run uses (bulk Retag here, the
/// recording page's Suggest tags / Retag); overridden in tests.
final tagServiceProvider = Provider<TagService>((ref) => TagService());

/// The toast for a tagging run [tagRunScope] refuses (message, sub).
const noTagsAllowedMessage = ('Add an allowed tag first', 'Or turn on “Let AI suggest new tags”');

/// How long Re-tag all of [count] recordings takes on the phone, one at a
/// time (`phoneAi.llm.retagSecondsPerRecording` each, app.json): "about 30
/// seconds", "about 4 minutes", "about 1 hour 15 minutes".
String localRetagDuration(int count) {
  final seconds = count * appTuning.phoneAi.llm.retagSecondsPerRecording;
  if (seconds < 60) return 'about $seconds seconds';
  final minutes = (seconds / 60).ceil();
  String m(int n) => '$n minute${n == 1 ? '' : 's'}';
  if (minutes < 60) return 'about ${m(minutes)}';
  final hours = minutes ~/ 60, rest = minutes % 60;
  return 'about $hours hour${hours == 1 ? '' : 's'}${rest == 0 ? '' : ' ${m(rest)}'}';
}

class RetagState {
  final bool isRunning;
  final int total;
  /// While running: recordings processed so far. When done: recordings
  /// re-tagged successfully.
  final int completed;
  /// Recordings whose call failed; they keep the tags they had.
  final int failed;
  final double totalCost;
  final String? error;
  /// First failure's message, shown when some or all calls failed.
  final String? failureDetail;
  final bool isDone;

  const RetagState({
    this.isRunning = false,
    this.total = 0,
    this.completed = 0,
    this.failed = 0,
    this.totalCost = 0,
    this.error,
    this.failureDetail,
    this.isDone = false,
  });

  double get progress => total > 0 ? completed / total : 0;
}

class RetagNotifier extends StateNotifier<RetagState> {
  final Ref _ref;

  RetagNotifier(this._ref) : super(const RetagState());

  Future<void> startRetag() async {
    if (state.isRunning) return;
    final settings = _ref.read(settingsProvider).valueOrNull;
    if (settings == null) return;
    // The phone's tag model whenever AI runs on this phone only; a phone
    // pick not downloaded says so below, like auto-tag (never the cloud).
    final model = await resolveTagModel(settings.defaultTagModel);
    final onPhone = isLocalTagModel(model);
    // No data-use consent, nothing sent (Re-tag all asks first). On the
    // phone nothing is sent, so none is needed.
    if (!onPhone && !await hasDataUseConsent()) return;

    final configuredTags = settings.configuredTags;
    final allowAiSuggested = settings.allowAiSuggestedTags;
    if (configuredTags.isEmpty && !allowAiSuggested) {
      state = const RetagState(error: 'Add an allowed tag or turn on AI-suggested tags first');
      return;
    }

    final db = _ref.read(databaseProvider);
    final recordings = await db.select(db.recordings).get();
    // A phone transcript in a language the phone doesn't know isn't
    // re-tagged (its tags and gist would be invented), like auto-tag.
    final missed = await _ref.read(localNotesProvider.notifier).missedSpeechIds();
    final withTranscripts = <({String id, Transcript transcript})>[];
    for (final r in recordings) {
      if (missed.contains(r.id)) continue;
      final transcript = await db.getTranscriptForRecording(r.id);
      if (transcript != null && transcript.fullText.isNotEmpty) {
        withTranscripts.add((id: r.id, transcript: transcript));
      }
    }

    if (withTranscripts.isEmpty) {
      state = const RetagState(error: 'No transcribed recordings yet');
      return;
    }

    final keys = await loadApiKeysSecure();
    // The same saved keys the check below reads (settings in memory can lag).
    final providerKeys = await loadProviderKeys();

    // A tag model holo no longer knows is never sent anywhere; any of the
    // six providers: refuse up front when its key is missing.
    final apiProvider = ChatService.providerOf(model);
    if (apiProvider == null) {
      state = const RetagState(error: 'This model isn’t available any more. Pick another tag model first');
      return;
    }
    final saved = !apiProvider.needsKey
        ? 'none needed'
        : apiProvider.perModelKey
            ? CustomModelKeys.keyForModel(model)
            : keys[apiProvider.secureStorageKey];
    if ((saved ?? '').trim().isEmpty) {
      state = RetagState(error: missingKeyLine(model, apiProvider));
      return;
    }
    if (onPhone && !await LocalLlm.instance.isReady()) {
      state = const RetagState(error: LocalLlmException.notDownloadedMessage);
      return;
    }

    state = RetagState(isRunning: true, total: withTranscripts.length);

    final tagSettings = model == settings.defaultTagModel ? settings : settings.copyWith(defaultTagModel: model);
    final tagging = TaggingAction(db, _ref.read(tagServiceProvider));
    // On the phone the calls run one at a time (the phone's job lane), for
    // minutes: the background-work notification keeps holo alive meanwhile.
    // Every call catches its own failure, so the loop always ends it.
    if (onPhone) unawaited(BackgroundWorkKeeper.begin(_phoneJobId, 'Tagging recordings on this phone…', onDevice: true));
    int tagged = 0;
    int failed = 0;
    String? failureDetail;
    double totalCost = 0;

    // Process in parallel batches of 20
    const batchSize = 20;
    for (var i = 0; i < withTranscripts.length; i += batchSize) {
      // Data use withdrawn mid-run: no further batches.
      if (!onPhone && !await hasDataUseConsent()) break;
      final batch = withTranscripts.skip(i).take(batchSize).toList();
      // Generate first, then swap the AI tags in one step: a failed call
      // (offline, key rejected, provider down) leaves the old tags alone.
      final futures = batch.map<Future<({double cost, String? error})>>((rec) async {
        try {
          // With the gist "Ask across recordings" indexes (same call).
          final run = await tagging.run(rec.id,
              settings: tagSettings, keys: providerKeys, transcript: rec.transcript, withGist: true);
          if (onPhone) unawaited(_ref.read(localNotesProvider.notifier).set(rec.id, LocalNote.tagsSkipped, false));
          return (cost: run!.cost, error: null);
        } catch (e) {
          return (cost: 0.0, error: tagFailureText(e, model));
        }
      });

      final results = await Future.wait(futures);
      for (final r in results) {
        if (r.error == null) {
          tagged++;
        } else {
          failed++;
          failureDetail ??= r.error;
        }
        totalCost += r.cost;
      }
      state = RetagState(
        isRunning: true,
        total: withTranscripts.length,
        completed: (i + batch.length).clamp(0, withTranscripts.length),
        failed: failed,
        totalCost: totalCost,
      );
    }

    if (onPhone) unawaited(BackgroundWorkKeeper.end(_phoneJobId));

    _ref.invalidate(allDistinctTagsProvider);
    state = RetagState(
      isRunning: false,
      total: withTranscripts.length,
      completed: tagged,
      failed: failed,
      totalCost: totalCost,
      failureDetail: failureDetail,
      isDone: true,
    );
  }

  void dismiss() {
    state = const RetagState();
  }

  static const _phoneJobId = 'retag';
}

final retagProvider = StateNotifierProvider<RetagNotifier, RetagState>((ref) {
  return RetagNotifier(ref);
});

/// A failed tag run in plain words: the chat's wording
/// ([ChatViewModel.describeFailure]) named after the tag model's real
/// provider, e.g. "OpenRouter doesn’t recognise this model. Check the ID
/// “qa/x” in Settings › Custom models." Never raw exception text. Used by
/// Retag and by a recording's Suggest tags.
String tagFailureText(Object error, String model) {
  // A phone failure is already in plain words.
  if (error is LocalLlmException) return error.message;
  final f = ChatViewModel.describeFailure(error, ChatService.providerOf(model), modelId: model);
  // Tags have no Retry button (the chat's "then tap Retry").
  return '${f.title}. ${f.detail.replaceFirst(', then tap Retry.', '.')}';
}
