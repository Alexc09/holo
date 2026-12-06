import 'dart:async';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/phone_model_facts.dart' show LongRecordingMerge;

import '../../../core/database/app_database.dart';
import '../../../core/local_ai/local_pipeline.dart' show joinText;
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/local_llm_channel.dart' show LocalLlm, LocalLlmCancelled, LocalLlmException;
import '../../../core/services/local_text_parts.dart' show splitLocalParts;
import '../../../core/widgets/glass_toasts.dart';
import '../../chat/services/chat_service.dart';
import '../../chat/view_models/chat_view_model.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/ai_place.dart' show resolveTagModel;
import '../../local_ai/providers/local_notes.dart' show LocalNote, localNotesProvider;
import '../../local_ai/services/local_ai.dart' show isLocalSummaryModel, isLocalTagModel, localTextPackOrDefault;
import '../../transcription/providers/local_tag_jobs.dart';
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

/// [seconds] in words: "about 30 seconds", "about 4 minutes", "about 1
/// hour 15 minutes".
String localRetagDuration(int seconds) {
  if (seconds < 60) return 'about $seconds seconds';
  final minutes = (seconds / 60).ceil();
  String m(int n) => '$n minute${n == 1 ? '' : 's'}';
  if (minutes < 60) return 'about ${m(minutes)}';
  final hours = minutes ~/ 60, rest = minutes % 60;
  return 'about $hours hour${hours == 1 ? '' : 's'}${rest == 0 ? '' : ' ${m(rest)}'}';
}

/// How many requests the local tag model [model] sends for one recording,
/// as [TaggingAction] builds them: one for a text that fits (or a cloud
/// summary, R17), else its parts and, on a merge model, the merge. With
/// [firstPartOnly] (Long recordings › First 15 minutes only) always one.
({int parts, bool merge}) localTagRequests(Transcript transcript, List<TranscriptSegment> segments, String model,
    {bool firstPartOnly = false}) {
  if (firstPartOnly) return (parts: 1, merge: false);
  final cloudSummary = !transcript.isSummaryFromEarlier &&
      (transcript.summary?.trim().isNotEmpty ?? false) &&
      !isLocalSummaryModel(transcript.summaryModel);
  if (cloudSummary) return (parts: 1, merge: false);
  final text = segments.isEmpty ? transcript.fullText : localTagTextQuick(segments);
  // A text that fits is one part (needsLocalParts false), so one pass counts.
  final parts = splitLocalParts(text).length;
  if (parts == 1) return (parts: 1, merge: false);
  final merge = localTextPackOrDefault(model)?.longRecordings == LongRecordingMerge.learned;
  return (parts: parts, merge: merge);
}

/// [localTagText] in one pass: the same text, joined with [joinText]'s own
/// rule between each piece and the last non-empty one (joinAll's fold
/// copies the whole text at every segment, about half a second for twenty
/// 5-hour recordings before Re-tag all's confirm opens).
String localTagTextQuick(Iterable<TranscriptSegment> segments) {
  final out = StringBuffer();
  var last = '';
  for (final s in segments) {
    final piece = s.segmentText;
    if (piece.isEmpty) continue;
    if (last.isNotEmpty && joinText(last, piece).length > last.length + piece.length) out.write(' ');
    out.write(piece);
    last = piece;
  }
  return out.toString();
}

/// Seconds a local Re-tag all of [targets] takes on the tag model [model],
/// one recording at a time, from its pack's measured times
/// (phone_models.json `tagSecondsWhole`, `tagSecondsPerPart`,
/// `tagSecondsMerge`; without them app.json's
/// `phoneAi.llm.retagSecondsPerRecording` per request). [firstPartOnly]:
/// Long recordings › First 15 minutes only, one whole request each.
Future<int> localRetagSeconds(AppDatabase db, List<({String id, Transcript transcript})> targets, String model,
    {bool firstPartOnly = false}) async {
  final pack = localTextPackOrDefault(model);
  final fallback = appTuning.phoneAi.llm.retagSecondsPerRecording;
  final whole = pack?.tagSecondsWhole ?? fallback;
  final part = pack?.tagSecondsPerPart ?? fallback;
  final merge = pack?.tagSecondsMerge ?? 0;
  var seconds = 0;
  for (final t in targets) {
    final r = firstPartOnly
        ? localTagRequests(t.transcript, const [], model, firstPartOnly: true)
        : localTagRequests(t.transcript, await db.getSegments(t.transcript.id), model);
    seconds += r.parts == 1 ? whole : r.parts * part + (r.merge ? merge : 0);
  }
  return seconds;
}

/// The recordings Re-tag all re-tags: each one whose transcript has text,
/// minus a phone transcript in a language the phone doesn't know ([missed]:
/// its tags and gist would be invented), like auto-tag. The confirm dialog
/// counts this same list, so its number is the number the run tags.
Future<List<({String id, Transcript transcript})>> retagTargets(AppDatabase db, Set<String> missed) async {
  final targets = <({String id, Transcript transcript})>[];
  for (final r in await db.select(db.recordings).get()) {
    if (missed.contains(r.id)) continue;
    final transcript = await db.getTranscriptForRecording(r.id);
    if (transcript != null && transcript.fullText.isNotEmpty) targets.add((id: r.id, transcript: transcript));
  }
  return targets;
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

  /// A local model tagging a long recording: its part running now
  /// ([part] of [parts]); 0 otherwise. [merging]: all its parts are done
  /// and are being combined.
  final int part;
  final int parts;
  final bool merging;

  /// Stop re-tagging was tapped ([stopping], until the run has ended);
  /// [stopped]: the run ended at a Stop ([completed] were re-tagged).
  final bool stopping;
  final bool stopped;

  /// A local run: one recording at a time, so every line numbers the one
  /// being tagged ([current]); a cloud run (parallel batches) counts the
  /// finished ones ([completed]).
  final bool local;

  const RetagState({
    this.isRunning = false,
    this.total = 0,
    this.completed = 0,
    this.failed = 0,
    this.totalCost = 0,
    this.error,
    this.failureDetail,
    this.isDone = false,
    this.part = 0,
    this.parts = 0,
    this.merging = false,
    this.stopping = false,
    this.stopped = false,
    this.local = false,
  });

  double get progress => total > 0 ? completed / total : 0;

  /// The recording being tagged now, from 1 (never above [total]): the part
  /// and merge lines name it ("12 of 12 · part 1 of 4"), and on a local run
  /// the plain line too.
  int get current => currentOf(completed, total);

  static int currentOf(int completed, int total) => completed < total ? completed + 1 : total;

  /// The progress line, on Settings › Tags and in a local run's
  /// notification. A local run after Stop: the stopping line (the model
  /// finishes reading first); a cloud run keeps its count.
  String get line {
    if (!local) return AppText.retagProgress(completed, total);
    if (stopping) return parts > 1 ? AppText.taggingStoppingParts : AppText.taggingStoppingWhole;
    if (parts <= 1) return AppText.retagProgress(current, total);
    return merging ? AppText.retagMergeProgress(current, total) : AppText.retagPartProgress(current, total, part, parts);
  }
}

class RetagNotifier extends StateNotifier<RetagState> {
  final Ref _ref;

  RetagNotifier(this._ref) : super(const RetagState());

  /// The running run's Stop: a local request ends at once; no recording
  /// starts after it.
  LocalJobStop? _stop;

  /// On a local model, the Stop of the recording being tagged now (its job
  /// in [localTagJobsProvider], under [_currentId]).
  LocalJobStop? _current;
  String? _currentId;

  /// Stop re-tagging: the recording being tagged keeps its old tags and
  /// gist; the ones already re-tagged keep their new ones. A cloud run's
  /// calls already on their way finish and count.
  Future<void> stop() async {
    final s = _stop;
    if (s == null || s.isStopped || !state.isRunning) return;
    state = RetagState(
      isRunning: true,
      total: state.total,
      completed: state.completed,
      failed: state.failed,
      totalCost: state.totalCost,
      part: state.part,
      parts: state.parts,
      merging: state.merging,
      stopping: true,
      local: state.local,
    );
    // A local run's notification: the stopping line, and its Stop button
    // goes (it would do nothing more).
    if (state.local) {
      unawaited(BackgroundWorkKeeper.clearStop(_phoneJobId));
      unawaited(BackgroundWorkKeeper.update(_phoneJobId, state.line));
    }
    await s.stop();
    // Through the jobs, so the recording page shows its stopping line too.
    final id = _currentId;
    if (id != null && !await _ref.read(localTagJobsProvider.notifier).stop(id)) await _current?.stop();
  }

  /// [phoneModel]: the local model the user chose for this run in the
  /// no-key dialog (Tag on this phone); the Tags and gists pick stays.
  Future<void> startRetag({String? phoneModel}) async {
    if (state.isRunning) return;
    final settings = _ref.read(settingsProvider).valueOrNull;
    if (settings == null) return;
    // The phone's tag model whenever AI runs on this phone only; a phone
    // pick not downloaded says so below, like auto-tag (never the cloud).
    final model = phoneModel ?? await resolveTagModel(settings.defaultTagModel);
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
    final withTranscripts = await retagTargets(db, await _ref.read(localNotesProvider.notifier).missedSpeechIds());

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
    if (onPhone && !await LocalLlm.instance.isReady(model: model)) {
      state = const RetagState(error: LocalLlmException.notDownloadedMessage);
      return;
    }

    var total = withTranscripts.length;
    final stop = _stop = LocalJobStop();
    state = RetagState(isRunning: true, total: total, local: onPhone);
    // A recording deleted meanwhile leaves the run: its job stops (see
    // localTagJobsProvider), it isn't counted, and nothing is saved for it.
    final gone = <String>{};
    final deleted = db.deletedRecordings.listen((id) {
      if (withTranscripts.any((r) => r.id == id) && gone.add(id)) total--;
    });

    final tagSettings = model == settings.defaultTagModel ? settings : settings.copyWith(defaultTagModel: model);
    final tagging = TaggingAction(db, _ref.read(tagServiceProvider));
    // On the phone the calls run one at a time (the phone's job lane), for
    // minutes: the background-work notification keeps holo alive meanwhile,
    // with Stop re-tagging. Every call catches its own failure, so the loop
    // always ends it.
    if (onPhone) {
      unawaited(BackgroundWorkKeeper.begin(_phoneJobId, state.line,
          onDevice: true, onStop: () => unawaited(this.stop()), stopLabel: AppText.stopRetag));
    }
    int tagged = 0;
    int failed = 0;
    String? failureDetail;
    double totalCost = 0;

    void show({int part = 0, int parts = 0, bool merging = false}) {
      if (!mounted) return;
      state = RetagState(
        isRunning: true,
        total: total,
        completed: tagged + failed,
        failed: failed,
        totalCost: totalCost,
        part: part,
        parts: parts,
        merging: merging,
        stopping: stop.isStopped,
        local: onPhone,
      );
      if (onPhone) unawaited(BackgroundWorkKeeper.update(_phoneJobId, state.line));
    }

    // One local job per recording: the recording page shows this one's
    // part and Stop, and offers no second Suggest tags meanwhile.
    final jobs = _ref.read(localTagJobsProvider.notifier);
    // A vote model (LFM) runs no merge request: no combining line.
    final merges = onPhone && localTagMergeRequest(model);
    Future<({int added, int removed, double cost})?> tagOne(({String id, Transcript transcript}) rec) {
      // With the gist "Ask across recordings" indexes (same call).
      if (!onPhone) {
        return tagging.run(rec.id, settings: tagSettings, keys: providerKeys, transcript: rec.transcript, withGist: true);
      }
      // No title: with notify off it shows nowhere (Re-tag all's own
      // notification says the run).
      return jobs.run(rec.id, title: '', notify: false, mergeRequest: merges, job: (onProgress, own) async {
        _current = own;
        _currentId = rec.id;
        try {
          // Re-tag all's Stop, tapped while this one waited its turn.
          if (stop.isStopped) await own.stop();
          return await tagging.run(rec.id,
              settings: tagSettings,
              keys: providerKeys,
              transcript: rec.transcript,
              withGist: true,
              onProgress: (done, all) {
                onProgress(done, all);
                show(part: done < all ? done + 1 : all, parts: all, merging: merges && all > 1 && done >= all);
              },
              stop: own);
        } finally {
          if (_current == own) {
            _current = null;
            _currentId = null;
          }
        }
      });
    }


    // Cloud: parallel batches of 20. On the phone one at a time (they'd
    // queue in its lane anyway), so the part progress is this recording's.
    final batchSize = onPhone ? 1 : 20;
    for (var i = 0; i < withTranscripts.length; i += batchSize) {
      if (stop.isStopped) break;
      // Data use withdrawn mid-run: no further batches.
      if (!onPhone && !await hasDataUseConsent()) break;
      final batch = withTranscripts.skip(i).take(batchSize).where((r) => !gone.contains(r.id)).toList();
      // Generate first, then swap the AI tags in one step: a failed call
      // (offline, key rejected, provider down) or a Stop leaves the old
      // tags alone. The progress moves as each recording finishes.
      await Future.wait(batch.map((rec) async {
        try {
          final run = await tagOne(rec);
          // Null: deleted meanwhile (it left the count), nothing saved.
          if (run == null) {
            if (gone.add(rec.id)) total--;
            show();
            return;
          }
          if (onPhone) unawaited(_ref.read(localNotesProvider.notifier).set(rec.id, LocalNote.tagsSkipped, false));
          unawaited(_ref.read(localNotesProvider.notifier).set(rec.id, LocalNote.tagsInterrupted, false));
          tagged++;
          totalCost += run.cost;
        } on LocalLlmCancelled {
          // Stopped: this one keeps its tags; it is not a failure.
          return;
        } catch (e) {
          failed++;
          failureDetail ??= tagFailureText(e, model);
        }
        show();
      }));
    }

    if (onPhone) unawaited(BackgroundWorkKeeper.end(_phoneJobId));
    _stop = null;
    _current = null;
    _currentId = null;
    await deleted.cancel();

    _ref.invalidate(allDistinctTagsProvider);
    final stopped = stop.isStopped;
    state = RetagState(
      isRunning: false,
      total: total,
      completed: tagged,
      failed: failed,
      totalCost: totalCost,
      failureDetail: failureDetail,
      isDone: true,
      stopped: stopped,
    );
    if (stopped) _ref.read(glassToastsProvider).show(AppText.retagStopped(tagged, total), kind: ToastKind.info);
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
