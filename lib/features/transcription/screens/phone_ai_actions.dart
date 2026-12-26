// The recording page's phone-AI steps (1.1.8):
// where a transcription runs and whether it
// can, whether ⋮ › Transcribe again's phone pick is ready, Re-transcribe in the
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
import '../../../core/utils/constants.dart';
import '../../../core/utils/model_end.dart' show speechModelEnded;
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/rich_select.dart' show aboutCostSentence;
import '../../home/providers/recordings_provider.dart' show databaseProvider;
import '../../local_ai/providers/ai_place.dart' show cloudAiOff, cloudTranscriptionModel, summaryAiLockProvider;
import '../../local_ai/providers/local_ai_settings_provider.dart';
import '../../local_ai/providers/local_models_provider.dart';
import '../../local_ai/providers/local_notes.dart';
import '../../local_ai/services/local_ai.dart' show isLocalTranscriptionModel, transcribesOnPhone;
import '../../settings/providers/settings_provider.dart';
import '../../settings/screens/phone/local_model_lines.dart'
    show downloadLocalModels, localSpeechPacks, openLocalInference;
import '../../settings/screens/phone/models_phone_parts.dart' show phoneModelMissing;
import '../../settings/services/model_pick.dart' show switchToBoth;
import '../../settings/widgets/data_use_disclosure.dart' show ensureDataUseConsent;
import '../../settings/widgets/key_tray.dart' show openKeyTray;
import '../../settings/widgets/speech_model_ended_toast.dart';
import '../../voices/widgets/who_is_in.dart' show askWhoIsIn;
import '../providers/phone_ai_view.dart';
import '../services/background_transcription_manager.dart';
import '../services/rough_notes_manager.dart' show roughNotesProvider;
import '../widgets/cloud_lock.dart';
import '../widgets/transcribe_again_dialog.dart';
import '../widgets/recording_trays.dart' show PhoneCostRows, phoneCostRowsOf;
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
  /// can't (the toast says why: no key, or the phone speech pick's models
  /// missing, as Transcribe again says it, with Download; nothing goes to a
  /// cloud model instead). On the phone it needs no key and no data-use
  /// agreement ([onPhone]). [cloudModel]: a job that runs on that cloud
  /// model (Retry of a cloud re-transcribe).
  Future<({bool onPhone})?> speechGate({String? cloudModel}) async {
    final usesPhone = ref.read(aiPlaceProvider) != AiPlace.cloud;
    if (cloudModel == null && usesPhone) {
      if (!phoneSpeechReady()) return null;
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
    // A phone pick while AI runs in the cloud (a restored backup): the
    // remembered cloud model runs, as the job does (jobSpeechModel).
    if (isLocalTranscriptionModel(model)) model = await cloudTranscriptionModel();
    final provider = _providerOf(model);
    if (!context.mounted) return null;
    if (speechModelEnded(model)) {
      showSpeechModelEndedToast(context, provider.label);
      if (cloudModel != null) await ref.read(backgroundTranscriptionProvider.notifier).forgetRetryModel(recordingId);
      return null;
    }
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
  String get cloudSpeechModel => ref.read(cloudSpeechModelProvider).valueOrNull ?? AppConstants.defaultTranscriptionModel;

  /// Re-transcribe in the cloud (the language-miss card): this recording only, on [cloudSpeechModel],
  /// with its key, "Any known speakers?" and the data-use agreement. Never
  /// while AI runs on this phone only (nothing offers it then).
  Future<void> transcribeInCloud(Recording r, {BuildContext? origin}) async {
    if (await cloudAiOff() || !context.mounted) return;
    final model = cloudSpeechModel;
    final provider = _providerOf(model);
    final settings = await ref.read(settingsProvider.future);
    if (!context.mounted) return;
    if (speechModelEnded(model)) return showSpeechModelEndedToast(context, provider.label);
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
    // A summary the phone writes is of the transcript that goes.
    ref.read(roughNotesProvider.notifier).cancel(recordingId);
    await _actions.resetTranscription(summary: summary);
    await ref
        .read(backgroundTranscriptionProvider.notifier)
        .startTranscription(recordingId, voiceProfileIds: ids, model: model);
  }

  /// ⋮ › Transcribe again uses today's Speech to text pick (no
  /// "where it runs" tray; a long-press on Transcribe picks
  /// another model). True when it can run; a phone pick that isn't ready on
  /// the phone says why ("X-ASR · Not downloaded"), with Download.
  bool phoneSpeechReady() {
    if (ref.read(aiPlaceProvider) == AiPlace.cloud) return true;
    if (!isLocalTranscriptionModel(ref.read(settingsProvider).valueOrNull?.defaultTranscriptionModel)) return true;
    final asr = ref.read(localAiSettingsProvider)?.asrModel ?? LocalAsrModel.xasr;
    final missing = phoneModelMissing(ref.read(localModelsProvider), AppConstants.transcriptionModelLocal, asr: asr);
    if (missing == null) return true;
    _toast(phoneSpeechMissingToast,
        kind: ToastKind.error,
        sub: '${ref.read(localSpeechModelNameProvider)} · $missing',
        action: ToastAction('Download', () => downloadLocalModels(context, ref, localSpeechPacks(asr))));
    return false;
  }

  /// Summarize while no cloud summary can run: true when it was handled
  /// here. The phone offers rough notes instead (over a cloud summary, too:
  /// [showSummaryTab] brings that tab up), unless it couldn't understand
  /// the speech; then a toast says why. False in the cloud.
  bool summarizeLocked({required VoidCallback showSummaryTab}) {
    // The Summary tab's own lock: open with the phone's summary pick.
    final lock = ref.read(summaryAiLockProvider);
    if (lock == CloudAiLock.open) return false;
    final missed = ref.read(localNotesProvider)[recordingId]?.contains(LocalNote.littleSpeech) ?? false;
    if (!missed) {
      ref.read(roughNotesOfferProvider(recordingId).notifier).state = true;
      showSummaryTab();
      return true;
    }
    _toast(
      CloudLockCard.titleFor(lock, ask: false),
      kind: ToastKind.info,
      sub: 'Summaries and Ask use a cloud AI.',
      action: lock == CloudAiLock.needsKey
          ? ToastAction(CloudLockCard.addKeyLabel, () => addCloudKey(context, ref))
          : ToastAction(CloudLockCard.switchToBothLabel, () => unawaited(switchToBoth(context))),
    );
    return true;
  }

  /// The cost sheet's Free rows for this recording (none in the cloud).
  PhoneCostRows get costRows => phoneCostRowsOf(
        ref.read(recordingPhoneWorkProvider(recordingId)).valueOrNull ?? RecordingPhoneWork.none,
        ref.read(recordingSpeechModelNameProvider(recordingId)),
      );
}
