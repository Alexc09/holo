// The rules behind "Any known speakers?" (who_is_in.dart): when a stop asks
// it, which speech model a transcription will use, and the cost line under
// the chips. Plain functions, no widgets.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/provider_registry.dart';
import '../../../core/config/api_provider.dart';
import '../../../core/config/provider_facts.dart' show speechChunkSecondsOf;
import '../../../core/local_ai/local_transcription_client.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../local_ai/providers/ai_place.dart' show JobPlace, aiRoutingProvider;
import '../../local_ai/services/local_ai.dart' show isLocalTranscriptionModel;
import '../../settings/providers/settings_provider.dart';
import '../../transcription/services/gemini_voice_names_client.dart';
import '../../transcription/services/phone_transcription_queue.dart' show phoneSpeechSetupProvider;
import '../../transcription/services/voice_lead_in_client.dart' show VoiceReferencesClient;
import '../models/voice_models.dart';
import '../voice_limits.dart';

/// Whether a stop should ask "Any known speakers?" instead of transcribing
/// at once: Auto-transcribe on, data use agreed, the Ask for known speakers
/// switch on, at least one voice profile saved, and a screen to ask on ([canAsk]:
/// the recorder's Stop; the widget and the notification can't).
bool shouldAskWhoWasSpeaking({
  required bool autoTranscribe,
  required bool consent,
  required bool askPref,
  required int people,
  required bool canAsk,
}) =>
    autoTranscribe && consent && askPref && people > 0 && canAsk;

/// The speech model a transcription would use now (the manager's rule: a
/// stale id falls back to the default) and its provider, always one with
/// speech models.
({String model, ApiProvider provider}) currentSpeechModel(SettingsState s) {
  final model = AppConstants.transcriptionModels.any((m) => m.id == s.defaultTranscriptionModel)
      ? s.defaultTranscriptionModel
      : AppConstants.defaultTranscriptionModel;
  return (model: model, provider: ProviderRegistry.speechProviderOf(model) ?? ApiProvider.openai);
}

/// The speech model "Any known speakers?" is about, where the job will run
/// (the manager's rule, [transcribesOnPhone]): [model] when the caller runs
/// that cloud model (Re-transcribe in the cloud); this phone's while speech
/// runs here ([speechPlace] not cloud; a phone pick with its models missing
/// too, which waits for them); else the cloud pick, which is the remembered
/// [cloudPick] ([cloudTranscriptionModel]) while a phone pick is left over
/// in the cloud. Only the phone's is free and has no limit on people.
({String model, ApiProvider provider}) whoIsInSpeechModel(
  SettingsState settings, {
  required JobPlace speechPlace,
  String? model,
  String? cloudPick,
}) {
  ({String model, ApiProvider provider}) cloud(String id) =>
      (model: id, provider: ProviderRegistry.speechProviderOf(id) ?? ApiProvider.openai);
  if (model != null) return cloud(model);
  if (speechPlace != JobPlace.cloud) return (model: AppConstants.transcriptionModelLocal, provider: ApiProvider.local);
  if (cloudPick != null && isLocalTranscriptionModel(settings.defaultTranscriptionModel)) return cloud(cloudPick);
  return currentSpeechModel(settings);
}

/// False when this transcription runs on the phone ([whoIsInSpeechModel]:
/// no cloud [model], speech on the phone) without speaker detection (Detect
/// speakers off, or its models not on the phone): the phone can't tell
/// voices apart, so nobody could be named and "Any known speakers?" isn't
/// asked. It asks what the job itself will ([phoneSpeechSetupProvider],
/// [LocalTranscriptionClient.speakersReady]). Always true in the cloud.
Future<bool> canNameSpeakers(ProviderContainer container, {String? model}) async {
  if (model != null || container.read(aiRoutingProvider).speech == JobPlace.cloud) return true;
  final setup = await container.read(phoneSpeechSetupProvider)();
  return LocalTranscriptionClient.fromSetup(setup).speakersReady;
}

/// The longest piece of a recording one request to [p] takes, through the
/// speech [model] when given (a model can have its own, models.json
/// `maxChunkSeconds`): the same number as the client's own
/// `maxChunkSeconds`.
int speechChunkSecondsFor(ApiProvider p, [String? model]) => speechChunkSecondsOf(p, model);

/// What picking people does with [provider]'s speech model, the start of
/// the cost line.
String whoIsInCostSentence(ApiProvider provider) => switch (voiceStrategyFor(provider)) {
      VoiceStrategy.namesFromGeneralModel => 'Asks Gemini Flash who’s speaking in each piece',
      VoiceStrategy.nativeReferences => 'Sends one short clip per person with each piece',
      VoiceStrategy.leadIn => 'Adds up to 30 s of audio per person (plus short gaps) to each piece',
      // The user's wording (2026-11-21, approved for 1.1.8): only while the
      // job runs on the phone ([whoIsInSpeechModel]).
      VoiceStrategy.onPhone => 'Matched on this phone · free',
    };

/// The cost line under the chips: "[whoIsInCostSentence] · about $0.02
/// more" for [picked] on a recording of [recordingSec] through [model]: for
/// Gemini the general-model requests that name voices
/// ([GeminiVoiceNamesClient.estimateCostUsd]), for OpenAI one reference clip
/// per person and piece, else the lead-in audio. Nobody picked (or the
/// voices don't fit a piece) → just the sentence; a model without a price →
/// "· cost unknown".
String whoIsInCostLine({
  required List<VoicePerson> picked,
  required int recordingSec,
  required String model,
  required ApiProvider provider,
}) {
  final base = whoIsInCostSentence(provider);
  // On the phone nothing is sent, so there is nothing to price.
  if (picked.isEmpty || voiceStrategyFor(provider) == VoiceStrategy.onPhone) return '$base.';
  if (ApiPricing.transcriptionPricing[model] == null) return '$base · cost unknown';
  final chunk = speechChunkSecondsFor(provider, model);
  final double extra;
  switch (voiceStrategyFor(provider)) {
    case VoiceStrategy.namesFromGeneralModel:
      // Gemini: a second request per piece (the piece + the clips) to the
      // general model that names the voices.
      if (recordingSec <= 0) return '$base.';
      final cost = GeminiVoiceNamesClient.estimateCostUsd(
        recordingSec: recordingSec,
        clipSeconds: picked.fold(0, (n, p) => n + p.totalMs) / 1000,
        chunkSeconds: chunk,
      );
      if (cost == null) return '$base · cost unknown';
      return '$base · about ${ApiPricing.formatCost(cost)} more';
    case VoiceStrategy.nativeReferences:
      // OpenAI: each person's clearest clip, cut to the reference limit,
      // with every piece.
      final refMs = picked.fold<int>(0, (n, p) {
        final c = VoiceReferencesClient.clearestClip(p.clips);
        return c == null ? n : n + c.durationMs.clamp(0, VoiceReferencesClient.maxReferenceMs);
      });
      extra = VoiceChunking.requestCount(recordingSec, chunk, 0) * refMs / 1000;
    case VoiceStrategy.leadIn:
      final lead = VoiceChunking.leadInSecondsFor([
        for (final p in picked) [for (final c in p.clips) c.durationMs],
      ]);
      extra = VoiceChunking.extraAudioSeconds(recordingSec, chunk, lead);
    case VoiceStrategy.onPhone:
      extra = 0; // returned above
  }
  if (extra <= 0) return '$base.';
  final cost = ApiPricing.calculateTranscriptionCost(extra.ceil(), model: model);
  return '$base · about ${ApiPricing.formatCost(cost)} more';
}
