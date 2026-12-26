import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/api_provider.dart';
import '../../../core/database/app_database.dart';
import '../../../core/router/app_router.dart' show appRouter;
import '../../../core/router/holo_routes.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/services/job_notifications.dart';
import '../../../core/services/local_llm_channel.dart' show LocalLlm;
import '../../../core/widgets/glass_toasts.dart';
import '../../chat/services/chat_service.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/ai_place.dart' show cloudAiOff, resolveTagModel;
import '../../local_ai/providers/local_notes.dart' show LocalNote, localNotesProvider;
import '../../local_ai/services/local_ai.dart' show isLocalTagModel;
import '../../local_ai/services/rough_notes.dart' show isRoughNotesModel;
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/data_use_disclosure.dart' show hasDataUseConsent;
import '../providers/local_tag_jobs.dart';
import 'background_summary_manager.dart';
import 'rough_notes_manager.dart' show roughNotesProvider;
import 'tag_service.dart';
import 'tagging_action.dart';

/// Auto-summary / auto-tag that are on but were skipped because their
/// model's provider has no key (QA A3). Said on the "Transcript ready"
/// notification ([line]) or, with holo on screen, a toast ([headline] /
/// [detail] + Add key).
@immutable
class SkippedAutoJobs {
  const SkippedAutoJobs._(this.summary, this.tags, this.summaryModel, this.tagsModel);

  /// Null when neither was skipped. [summaryModel] / [tagsModel] name an
  /// OpenAI-compatible custom model, whose key is its own.
  static SkippedAutoJobs? of({ApiProvider? summary, ApiProvider? tags, String? summaryModel, String? tagsModel}) =>
      summary == null && tags == null ? null : SkippedAutoJobs._(summary, tags, summaryModel, tagsModel);

  /// The OpenAI-compatible models' names, when their keys are missing.
  final String? summaryModel;
  final String? tagsModel;

  /// Where the missing key is added: Settings › Custom models when only an
  /// OpenAI-compatible model's key is missing, else Settings › API keys.
  bool get onlyCustomKeys =>
      (summary == null || summaryModel != null) && (tags == null || tagsModel != null);

  /// The provider whose key the summary model needs, when the summary was skipped.
  final ApiProvider? summary;

  /// The provider whose key the tagging model needs, when tagging was skipped.
  final ApiProvider? tags;

  /// "Summary skipped" / "Tags skipped" / "Summary and tags skipped".
  String get headline => summary != null && tags != null
      ? 'Summary and tags skipped'
      : summary != null
          ? 'Summary skipped'
          : 'Tags skipped';

  /// "No Anthropic key yet" / "No Anthropic or OpenAI key yet" / "No key
  /// for Groq Llama yet".
  String get detail {
    final providerKeys = {if (summaryModel == null) ?summary, if (tagsModel == null) ?tags}.map((p) => p.longLabel);
    final modelKeys = {?summaryModel, ?tagsModel};
    final parts = [
      if (providerKeys.isNotEmpty) 'No ${providerKeys.join(' or ')} key',
      if (modelKeys.isNotEmpty) '${providerKeys.isEmpty ? 'No key' : 'no key'} for ${modelKeys.join(' or ')}',
    ];
    return '${parts.join(' and ')} yet';
  }

  /// "Summary skipped: no Anthropic key yet".
  String get line => '$headline: n${detail.substring(1)}';

  @override
  bool operator ==(Object other) =>
      other is SkippedAutoJobs &&
      other.summary == summary &&
      other.tags == tags &&
      other.summaryModel == summaryModel &&
      other.tagsModel == tagsModel;

  @override
  int get hashCode => Object.hash(summary, tags, summaryModel, tagsModel);
}

/// The automatic follow-ups after a transcript is saved (Settings ›
/// "Summarize automatically" and "Tag automatically"), and the note when one
/// is on but its model has no key, for the transcription manager.
class AutoFollowUps {
  AutoFollowUps(this._ref);

  final Ref _ref;

  /// After [recording]'s transcript is saved: its auto-summary and
  /// auto-tags. A phone job ([onDevice]) tags on the phone here, inside the
  /// phone's lane, and returns its cloud tags and summary to run once the
  /// lane is free; they end background work [jobId]. Null when all ran here.
  /// [missed]: the phone missed the speech, so nothing is tagged.
  /// [summaryPlan]: Transcribe again's summary choice ([summaryWanted]).
  Future<Future<void> Function()?> afterTranscript(Recording recording,
      {required String jobId,
      required bool onDevice,
      required bool missed,
      TranscribeAgainSummary summaryPlan = TranscribeAgainSummary.asSettings}) async {
    // Started before this job lets go of the foreground service, so the
    // summary can keep using it (Android 14 won't start a new one from the
    // background).
    final autoSummary = maybeAutoSummarize(recording.id, summaryPlan: summaryPlan);
    final picked = _ref.read(settingsProvider).valueOrNull?.defaultTagModel;
    // A phone pick stays on the phone (without its model it says so).
    final tagsOnPhone = picked != null && isLocalTagModel(await resolveTagModel(picked));
    Future<void> tag() async {
      // Tags and a gist of a transcript the phone missed would be invented.
      if (missed) return;
      final q = JobNotifications.quote(recording.title);
      BackgroundWorkKeeper.update(jobId, tagsOnPhone ? 'Tagging $q on this phone' : 'Tagging $q…');
      await maybeAutoTag(recording.id, jobId: jobId, title: recording.title);
    }

    if (onDevice) {
      // Phone tags run here, inside the phone's lane; cloud tags and the
      // summary wait for the network after it is free.
      if (tagsOnPhone) await tag();
      return () async {
        try {
          if (!tagsOnPhone) await tag();
          await autoSummary;
        } catch (e) {
          if (kDebugMode) debugPrint('[Transcription] ${recording.id} follow-up failed: $e');
        } finally {
          BackgroundWorkKeeper.end(jobId);
        }
      };
    } else {
      await tag();
      await autoSummary;
    }
    return null;
  }

  /// Auto-summary / auto-tag that are on but whose model has no key, so
  /// [maybeAutoSummarize] / [maybeAutoTag] will skip them. [summaryPlan]:
  /// Transcribe again's summary choice. Never throws.
  Future<SkippedAutoJobs?> skippedForMissingKey({TranscribeAgainSummary summaryPlan = TranscribeAgainSummary.asSettings}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final settings = await _ref.read(settingsProvider.future);
      final keys = await loadProviderKeys();
      // An unknown model (deleted custom model) isn't a missing key: the
      // job is skipped without a key note (nothing is ever sent for it).
      ApiProvider? keyless(String model) {
        final p = ChatService.providerOf(model);
        return p == null || keys.hasForModel(model, p) ? null : p;
      }

      // On this phone only, summaries are off: nothing was skipped.
      final summaryOn = summaryWanted(summaryPlan, prefs) && !await cloudAiOff();
      final tagsOn = settings.autoTag && (settings.configuredTags.isNotEmpty || settings.allowAiSuggestedTags);
      final tagModel = await resolveTagModel(settings.defaultTagModel);
      final summary = summaryOn ? keyless(settings.defaultSummaryModel) : null;
      final tags = tagsOn ? keyless(tagModel) : null;
      String? nameOf(ApiProvider? p, String model) =>
          p != null && p.perModelKey ? (CustomModelStore.byId(model)?.displayName ?? model) : null;
      return SkippedAutoJobs.of(
        summary: summary,
        tags: tags,
        summaryModel: nameOf(summary, settings.defaultSummaryModel),
        tagsModel: nameOf(tags, tagModel),
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] missing-key check failed: $e');
      return null;
    }
  }

  /// Skips already told in a toast this run: one toast per cause, not one
  /// per recording (the notification still says it every time).
  final _toldSkipped = <SkippedAutoJobs>{};

  /// With holo on screen (no notification then): "Summary skipped · No
  /// Anthropic key yet" [Add key], once per cause per run.
  void toastSkipped(SkippedAutoJobs skipped) {
    try {
      if (!JobNotifications.onScreen || !_toldSkipped.add(skipped)) return;
      _ref.read(glassToastsProvider).show(
            skipped.headline,
            kind: ToastKind.info,
            sub: skipped.detail,
            action: ToastAction(
              'Add key',
              () => appRouter.push(
                HoloRoutes.settingsPage(skipped.onlyCustomKeys ? SettingsPage.custom : SettingsPage.keys),
              ),
            ),
          );
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] skipped toast: $e');
    }
  }

  /// Whether a summary follows the new transcript: Settings › "Summarize
  /// automatically" (pref `auto_summary`, default off), unless Transcribe
  /// again chose: Transcribe only keeps the old
  /// summary, Transcribe and summarize always makes one.
  static bool summaryWanted(TranscribeAgainSummary summaryPlan, SharedPreferences prefs) => switch (summaryPlan) {
        TranscribeAgainSummary.keep => false,
        TranscribeAgainSummary.remake => true,
        TranscribeAgainSummary.asSettings => prefs.getBool(PrefKeys.autoSummary) ?? false,
      };

  /// Queues a summary with the default summary model once the transcript is
  /// saved, when [summaryWanted]. Skipped when that model's key is missing,
  /// so a missing key never turns into a failed-summary row;
  /// [skippedForMissingKey] says so.
  Future<void> maybeAutoSummarize(String recordingId,
      {TranscribeAgainSummary summaryPlan = TranscribeAgainSummary.asSettings}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!summaryWanted(summaryPlan, prefs)) return;
      final settings = await _ref.read(settingsProvider.future);
      final model = settings.defaultSummaryModel;
      // On this phone only: cloud summaries are off; the phone's own model
      // (Settings › Summaries) still writes one, as Summarize does.
      if (!isRoughNotesModel(model) && await cloudAiOff()) return;
      final keys = await loadProviderKeys();
      if (!ChatService.hasKeyFor(model, keys)) return;

      // The old transcript's summary on the phone may still be ending
      // (Transcribe again stopped it): one summary at a time.
      await _ref.read(roughNotesProvider.notifier).stopped(recordingId);
      await _ref.read(backgroundSummaryProvider.notifier).startSummary(recordingId, modelId: model);
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] auto-summary not started: $e');
    }
  }

  /// Auto-tag [recordingId] (titled [title]) after its transcript. On a
  /// local model a long recording shows its part and Stop tagging on the
  /// recording page and on background-work job [jobId]'s notification; a
  /// Stop keeps the tags and gist it had.
  Future<void> maybeAutoTag(String recordingId, {ChatService? chat, String? jobId, String title = ''}) async {
    try {
      final settings = _ref.read(settingsProvider).valueOrNull;
      if (settings == null || !settings.autoTag) return;
      // A phone pick stays the phone's: without its model, the note below.
      final model = await resolveTagModel(settings.defaultTagModel);
      final onPhone = isLocalTagModel(model);
      // On the phone nothing is sent, so no data-use consent is needed.
      if (!onPhone && !await hasDataUseConsent()) return;
      // The tags model isn't on the phone yet: the recording says so, with
      // a Download button.
      if (onPhone && !await LocalLlm.instance.isReady(model: model)) {
        await _ref.read(localNotesProvider.notifier).set(recordingId, LocalNote.tagsSkipped, true);
        return;
      }

      final keys = await loadProviderKeys();
      if (!ChatService.hasKeyFor(model, keys)) return;

      // No allowed tags and AI suggestions off: no call. Replaces the AI tags
      // and the gist of an earlier transcript (even with none: they came
      // from the old text); manual tags stay.
      final tagSettings = model == settings.defaultTagModel ? settings : settings.copyWith(defaultTagModel: model);
      final action = TaggingAction(_ref.read(databaseProvider), TagService(chatService: chat));
      if (onPhone) {
        // A tag job still running for this recording (Retag, Re-tag all)
        // read the old transcript: it stops, saving nothing, and the new
        // transcript is tagged now.
        await _ref.read(localTagJobsProvider.notifier).run(
              recordingId,
              title: title,
              keeperJobId: jobId,
              replace: true,
              mergeRequest: localTagMergeRequest(model),
              job: (onProgress, stop) => action.run(recordingId,
                  settings: tagSettings,
                  keys: keys,
                  withGist: true,
                  cleanup: true,
                  onProgress: onProgress,
                  stop: stop),
            );
      } else {
        // A phone tag job still running for this recording read the old
        // transcript: it stops, saving nothing, so the newer finisher can't
        // overwrite these tags.
        await _ref.read(localTagJobsProvider.notifier).stop(recordingId);
        await action.run(recordingId, settings: tagSettings, keys: keys, withGist: true, cleanup: true);
      }
      unawaited(_ref.read(localNotesProvider.notifier).set(recordingId, LocalNote.tagsSkipped, false));
      unawaited(_ref.read(localNotesProvider.notifier).set(recordingId, LocalNote.tagsInterrupted, false));
    } catch (e) {
      // Tagging is best-effort: log it, never fail the transcript.
      if (kDebugMode) debugPrint('[Transcription] auto-tag failed for $recordingId: $e');
    }
  }
}
