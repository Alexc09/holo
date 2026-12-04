// What Home, the recording page and its cost sheet show about AI on this
// phone (1.1.8, HANDOFF 6.13; from holo v2). Reads Where AI runs and the
// models on the phone (local_ai/providers/ai_place.dart,
// local_models_provider.dart) and a recording's usage rows (which jobs ran
// on the phone). In the cloud (every 1.1.7 user) everything here is off:
// speech in the cloud, no lock, no Free rows.
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/constants.dart';
import '../../home/providers/recordings_provider.dart' show databaseProvider;
import '../../local_ai/providers/ai_place.dart';
import '../../local_ai/providers/local_ai_settings_provider.dart';
import '../../local_ai/providers/local_notes.dart' show localSpeechModelProvider;
import '../../../core/config/phone_model_facts.dart';
import '../../local_ai/services/local_ai.dart' show isLocalTagModel, isLocalTranscriptionModel, localTextPackOrDefault;
import '../../settings/providers/custom_models_provider.dart';
import '../../settings/providers/settings_provider.dart';

export '../../local_ai/providers/ai_place.dart'
    show AiPlace, CloudAiLock, JobPlace, aiPlaceProvider, aiRoutingProvider, cloudAiLockProvider;

/// Where a new transcript runs now: the phone, the cloud, or nowhere yet
/// (On this phone without the speech models). The cloud for a 1.1.7 user.
final speechPlaceProvider = Provider<JobPlace>((ref) => ref.watch(aiRoutingProvider.select((r) => r.speech)));

/// True when a new transcript runs on the phone.
final speechOnPhoneProvider = Provider<bool>((ref) => ref.watch(speechPlaceProvider) == JobPlace.phone);

/// The cloud speech model a re-transcribe from the phone uses (the one
/// picked last, else the text provider's default).
final cloudSpeechModelProvider = FutureProvider<String>((ref) {
  ref.watch(settingsProvider);
  ref.watch(aiPlaceProvider);
  return cloudTranscriptionModel();
});

/// The phone speech model's name as the app shows it ("X-ASR"), from
/// phone_models.json `speechModels`; the enum name if the file has none.
String localSpeechModelName(LocalAsrModel model, {PhoneModelFacts? facts}) {
  for (final m in (facts ?? phoneModelFacts).speechModels) {
    if (m.id == model.name) return m.name;
  }
  return model.name;
}

/// The name of the local text model behind the pick [modelId] (a tags or
/// summary id: "Qwen3.5 0.8B (fine-tuned)", "LFM2.5 1.2B"), from
/// phone_models.json; null or another id: the default local text model's.
String localTextModelName([String? modelId]) => localTextPackOrDefault(modelId)?.name ?? 'the local model';

/// The picked speech model on the phone ("X-ASR"): what runs next.
final localSpeechModelNameProvider = Provider<String>(
  (ref) => localSpeechModelName(ref.watch(localAiSettingsProvider)?.asrModel ?? LocalAsrModel.xasr),
);

/// The phone speech model that made recording [id]'s transcript (the cost
/// sheet, the line over the transcript); the current pick when nothing was
/// recorded for it.
final recordingSpeechModelNameProvider = Provider.autoDispose.family<String, String>((ref, id) {
  final m = ref.watch(localSpeechModelProvider(id));
  return m == null ? ref.watch(localSpeechModelNameProvider) : localSpeechModelName(m);
});

/// What one recording's usage rows say about work done on the phone.
@immutable
class RecordingPhoneWork {
  const RecordingPhoneWork({
    this.transcribedOnPhone = false,
    this.transcriptionFree = false,
    this.taggingFree = false,
    this.taggingModel,
    this.cloudAfterPhone,
  });

  /// The latest transcript was made on the phone.
  final bool transcribedOnPhone;

  /// Cost sheet: Transcription reads "Free" (made on the phone, nothing
  /// charged for it).
  final bool transcriptionFree;

  /// Cost sheet: Tagging reads "Free" (the tags model on the phone).
  final bool taggingFree;

  /// The model the latest tags ran with (its usage row): names the local
  /// text model in the cost sheet.
  final String? taggingModel;

  /// Transcribed again in the cloud after a phone transcript: the cloud
  /// model's id and that run's cost, for the line over the transcript.
  final ({String model, double cost})? cloudAfterPhone;

  bool get anyFree => transcriptionFree || taggingFree;

  static const none = RecordingPhoneWork();

  /// From one recording's usage rows, oldest first.
  factory RecordingPhoneWork.fromLogs(List<UsageLog> logs) {
    UsageLog? lastOf(String op) => logs.where((l) => l.operationType == op).lastOrNull;
    double sumOf(String op) => logs.where((l) => l.operationType == op).fold(0.0, (a, l) => a + l.costUsd);
    final transcription = lastOf('transcription');
    final tagging = lastOf('tagging');
    final onPhone = transcription != null && isLocalTranscriptionModel(transcription.model);
    final hadPhone = logs.any((l) => l.operationType == 'transcription' && isLocalTranscriptionModel(l.model));
    return RecordingPhoneWork(
      transcribedOnPhone: onPhone,
      transcriptionFree: onPhone && sumOf('transcription') <= 0,
      taggingFree: tagging != null && isLocalTagModel(tagging.model) && sumOf('tagging') <= 0,
      taggingModel: tagging?.model,
      cloudAfterPhone: transcription != null && !onPhone && hadPhone
          ? (model: transcription.model, cost: transcription.costUsd)
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RecordingPhoneWork &&
      other.transcribedOnPhone == transcribedOnPhone &&
      other.transcriptionFree == transcriptionFree &&
      other.taggingFree == taggingFree &&
      other.taggingModel == taggingModel &&
      other.cloudAfterPhone == cloudAfterPhone;

  @override
  int get hashCode => Object.hash(transcribedOnPhone, transcriptionFree, taggingFree, taggingModel, cloudAfterPhone);
}

/// [RecordingPhoneWork] for one recording, live from its usage rows (a
/// recording made on the phone keeps its line after AI moves to the cloud).
/// One small query per open recording page; dropped with it.
final recordingPhoneWorkProvider = StreamProvider.autoDispose.family<RecordingPhoneWork, String>((ref, id) {
  return ref.watch(databaseProvider).watchUsageLogsForRecording(id).map(RecordingPhoneWork.fromLogs);
});

/// ⋮ › Summarize / Regenerate on a cloud summary while no cloud summary can
/// run: the Summary tab shows the rough-notes offer over it until Write or
/// Keep the summary. Per recording, dropped with the page.
final roughNotesOfferProvider = StateProvider.autoDispose.family<bool, String>((ref, id) => false);

/// A transcription model's name ("Gemini 3.5 Transcribe"), or the id.
String transcriptionModelName(String id) =>
    AppConstants.transcriptionModels.where((m) => m.id == id).firstOrNull?.displayName ?? id;

/// The lock on chat and Ask: [CloudAiLock.phoneOnly] while AI runs on this
/// phone only, else null. A chat pick with no key never locks them (user,
/// 2026-11-28): the normal screen shows, the composer says the pick has no
/// key with Add key, and keyless models are greyed with Add key in its menu.
final cloudLockProvider = Provider<CloudAiLock?>((ref) {
  final lock = ref.watch(cloudAiLockProvider);
  return lock == CloudAiLock.phoneOnly ? lock : null;
});

/// The model whose key the Summary tab's "Add key" asks for: the summary
/// model (Gemini unless changed).
final cloudKeyModelProvider = Provider<AIModel>((ref) {
  final s = ref.watch(settingsProvider).valueOrNull;
  return resolveModel(ref.watch(allModelsProvider), s?.defaultSummaryModel, AppConstants.defaultSummaryModel);
});

/// The model whose key chat's and Ask's "Add key" asks for: the chat model
/// (QA 1.1.8 B1: it opened the summary model's provider).
final chatKeyModelProvider = Provider<AIModel>((ref) {
  final s = ref.watch(settingsProvider).valueOrNull;
  return resolveModel(ref.watch(allModelsProvider), s?.defaultChatModel, AppConstants.defaultChatModel);
});
