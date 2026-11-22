// The recording page's phone-AI steps (1.1.8, HANDOFF 6.13; from holo
// v2's transcript_viewer_screen): where a transcription runs and whether it
// can, ⋮ › Transcribe again's "where it runs" tray, Re-transcribe in the
// cloud, the lock on Summarize, and the cost sheet's Free rows. In the cloud
// (every 1.1.7 user) each step falls through to the page's own path: the
// same key check and toasts as before.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/api_provider.dart';
import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/services/key_health.dart' show hasKeyProvider;
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/rich_select.dart' show aboutCostSentence;
import '../../../core/widgets/phone_glyph.dart';
import '../../home/providers/recordings_provider.dart' show databaseProvider;
import '../../local_ai/providers/ai_place.dart' show cloudAiOff, cloudTranscriptionModel;
import '../../local_ai/providers/local_ai_settings_provider.dart';
import '../../local_ai/providers/local_models_provider.dart';
import '../../local_ai/providers/local_notes.dart';
import '../../local_ai/services/local_ai.dart' show isLocalTranscriptionModel, transcribesOnPhone;
import '../../settings/providers/settings_provider.dart';
import '../../settings/screens/phone/local_model_lines.dart'
    show downloadLocalModels, localPickMissing, localSpeechPacks, openLocalInference;
import '../../settings/widgets/data_use_disclosure.dart' show ensureDataUseConsent;
import '../../settings/widgets/key_tray.dart' show openKeyTray;
import '../../voices/widgets/who_is_in.dart' show askWhoIsIn;
import '../providers/phone_ai_view.dart';
import '../services/background_transcription_manager.dart';
import '../widgets/cloud_lock.dart';
import '../widgets/transcribe_again_dialog.dart';
import '../widgets/recording_trays.dart' show PhoneCostRows, TranscribeWhere, phoneCostRowsOf, showTranscribeWhereTray;
import 'recording_actions.dart';

/// The toast when AI runs on this phone only and speech to text isn't on
/// the phone yet.
const phoneSpeechMissingToast = 'Speech to text on this phone isn’t downloaded yet';

ApiProvider _providerOf(String model) => ApiProvider.fromId(ApiPricing.getProvider(model)) ?? ApiProvider.openai;

/// The page's phone-AI steps for one recording. Built per call, like
/// [RecordingActions]: it reads what it needs when a step runs.
class PhoneAiActions {
  PhoneAiActions(this.context, this.ref, this.recordingId);

  final BuildContext context;
  final WidgetRef ref;
  final String recordingId;

  RecordingActions get _actions =>
      RecordingActions(ref.read(databaseProvider), recordingId, invalidate: ref.invalidate);

  void _toast(String message, {ToastKind? kind, String? sub, ToastAction? action}) =>
      showHoloToast(context, message, kind: kind, sub: sub, action: action);

  /// Before a transcription: where it runs and whether it can. Null when it
  /// can't (the toast says why: no key, or the phone's speech models
  /// missing while AI runs on this phone only). On the phone it needs no
  /// key and no data-use agreement ([onPhone]). [cloudModel]: a job that
  /// runs on that cloud model (Retry of a cloud re-transcribe).
  Future<({bool onPhone})?> speechGate({String? cloudModel}) async {
    final usesPhone = ref.read(aiPlaceProvider) != AiPlace.cloud;
    if (cloudModel == null && usesPhone) {
      if (ref.read(speechPlaceProvider) == JobPlace.none) {
        _toast(phoneSpeechMissingToast,
            kind: ToastKind.error,
            sub: 'Download it in Settings › Local inference.',
            action: ToastAction('Show', () => openLocalInference(context)));
        return null;
      }
      if (await transcribesOnPhone()) return (onPhone: true);
    }
    final settings = await ref.read(settingsProvider.future);
    var model = cloudModel ?? settings.defaultTranscriptionModel;
    // Phone and cloud with the speech models missing: the cloud model runs.
    if (isLocalTranscriptionModel(model)) model = await cloudTranscriptionModel();
    final provider = _providerOf(model);
    if (!context.mounted) return null;
    if (settings.apiKeyFor(provider).isEmpty) {
      _toast(
        'No ${provider.label} key yet',
        kind: ToastKind.error,
        sub: 'Add one in Settings › API keys',
        action: ToastAction('Add key', () => context.push(HoloRoutes.settingsPage(SettingsPage.keys))),
      );
      return null;
    }
    return (onPhone: false);
  }

  /// The cloud speech model a re-transcribe from the phone uses.
  String get cloudSpeechModel => ref.read(cloudSpeechModelProvider).valueOrNull ?? AppConstants.transcriptionModelGemini;

  /// Re-transcribe in the cloud (the language-miss card, ⋮ › Transcribe
  /// again › In the cloud): this recording only, on [cloudSpeechModel],
  /// with its key, "Any known speakers?" and the data-use agreement. Never
  /// while AI runs on this phone only (nothing offers it then).
  Future<void> transcribeInCloud(Recording r, {BuildContext? origin}) async {
    if (await cloudAiOff() || !context.mounted) return;
    final model = cloudSpeechModel;
    final provider = _providerOf(model);
    final settings = await ref.read(settingsProvider.future);
    if (!context.mounted) return;
    BuildContext? from() => origin != null && origin.mounted ? origin : null;
    if (settings.apiKeyFor(provider).isEmpty) return openKeyTray(context, provider, origin: from());
    // Over a summary: Transcribe only or Transcribe and summarize.
    final summary = await askTranscribeAgain(
      context,
      ref,
      recordingId: recordingId,
      title: 'Re-transcribe in the cloud?',
      message: 'The audio goes to ${provider.longLabel}. '
          '${aboutCostSentence(ApiPricing.calculateTranscriptionCost(r.durationMs ~/ 1000, model: model), 'for this recording')}. '
          '${AppText.transcribeAgainMessage(r.title)}',
      confirmLabel: 'Re-transcribe',
    );
    if (summary == null || !context.mounted) return;
    final ids = await askWhoIsIn(context, ref, recordingId: recordingId, origin: from(), model: model);
    if (ids == null || !context.mounted) return;
    if (!await ensureDataUseConsent(context) || !context.mounted) return;
    await _actions.resetTranscription(summary: summary);
    await ref
        .read(backgroundTranscriptionProvider.notifier)
        .startTranscription(recordingId, voiceProfileIds: ids, model: model);
  }

  /// ⋮ › Transcribe again: true when the page goes on with its own
  /// Transcribe again (always in the cloud). While AI uses the phone it asks
  /// where first ([pickWhere]); the cloud and Download are handled there.
  Future<bool> goOnWithTranscribeAgain(Recording r, {BuildContext? origin}) async {
    if (ref.read(aiPlaceProvider) == AiPlace.cloud) return true;
    return await pickWhere(r, origin: origin) == TranscribeWhere.phone;
  }

  /// ⋮ › Transcribe again while AI uses the phone: the "where it runs"
  /// tray. [TranscribeWhere.phone]: go on with the page's own Transcribe
  /// again. A cloud pick runs [transcribeInCloud] here; Download starts the
  /// speech models; null: closed (or handled).
  Future<TranscribeWhere?> pickWhere(Recording r, {BuildContext? origin}) async {
    final cloud = cloudSpeechModel;
    final needsKey = !ref.read(hasKeyProvider(_providerOf(cloud)));
    final missed = ref.read(localNotesProvider)[recordingId]?.contains(LocalNote.littleSpeech) ?? false;
    final phoneOnly = ref.read(aiPlaceProvider) == AiPlace.phone;
    final packs = localSpeechPacks(ref.read(localAiSettingsProvider)?.asrModel ?? LocalAsrModel.xasr);
    // Not on the phone (deleted, or inside a Delete's Undo window): greyed
    // out, with a Download.
    final phoneMissing = localPickMissing(ref.read(localModelsProvider), packs);
    final name = ref.read(localSpeechModelNameProvider);
    final where = await showTranscribeWhereTray(
      context,
      phoneIcon: PhoneGlyph(size: 22, color: context.holo.textMuted),
      phoneHelp: phoneMissing != null
          ? name
          : '$name · ${missed ? 'couldn’t understand it last time' : 'nothing is uploaded'}',
      phoneMissing: phoneMissing,
      cloudModel: phoneOnly ? null : transcriptionModelName(cloud),
      cloudNeedsKey: needsKey,
      cloudEstimate: '≈ ${ApiPricing.formatCost(ApiPricing.calculateTranscriptionCost(r.durationMs ~/ 1000, model: cloud))}',
      origin: origin != null && origin.mounted ? origin : null,
    );
    if (!context.mounted || where == null) return null;
    switch (where) {
      case TranscribeWhere.download:
        downloadLocalModels(context, ref, packs);
        return null;
      case TranscribeWhere.cloud:
        await transcribeInCloud(r, origin: origin);
        return null;
      case TranscribeWhere.phone:
        return where;
    }
  }

  /// Summarize while no cloud summary can run: true when it was handled
  /// here. The phone offers rough notes instead (over a cloud summary, too:
  /// [showSummaryTab] brings that tab up), unless it couldn't understand
  /// the speech; then a toast says why. False in the cloud.
  bool summarizeLocked({required VoidCallback showSummaryTab}) {
    final lock = ref.read(cloudLockProvider);
    if (lock == null) return false;
    final missed = ref.read(localNotesProvider)[recordingId]?.contains(LocalNote.littleSpeech) ?? false;
    if (!missed) {
      ref.read(roughNotesOfferProvider(recordingId).notifier).state = true;
      showSummaryTab();
      return true;
    }
    _toast(
      CloudLockCard.summaryTitle,
      kind: ToastKind.info,
      sub: 'Summaries and Ask use a cloud AI.',
      action: lock == CloudAiLock.needsKey
          ? ToastAction(CloudLockCard.addKeyLabel, () => addCloudKey(context, ref))
          : ToastAction(CloudLockCard.changePlaceLabel, () => changeWhereAiRuns(context)),
    );
    return true;
  }

  /// The cost sheet's Free rows for this recording (none in the cloud).
  PhoneCostRows get costRows => phoneCostRowsOf(
        ref.read(recordingPhoneWorkProvider(recordingId)).valueOrNull ?? RecordingPhoneWork.none,
        ref.read(recordingSpeechModelNameProvider(recordingId)),
      );
}
