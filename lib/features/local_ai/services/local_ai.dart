// Glue between phone AI and the rest of the app (1.1.8): the model store the
// app uses, and whether a new transcription runs on this phone. No mutable
// globals: the store is a provider tests
// override.
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/phone_model_facts.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/local_ai/local_ai_settings.dart';
import '../../../core/local_ai/local_model_store.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/summary_language.dart' show summaryLanguageForPrompt;
import '../providers/ai_place.dart';

/// The model store: `<app support>/local_models` (the same folder as holo
/// v2, so copied models are found), with the free-space check on.
final localModelStoreProvider = FutureProvider<LocalModelStore>((ref) => LocalModelStore.open());

/// True when [modelId] is the phone's speech-to-text model: the saved pick,
/// or a usage row's id, which also names the speech model
/// ("this-phone#xasr").
bool isLocalTranscriptionModel(String? modelId) =>
    modelId != null && AppConstants.menuBaseId(modelId) == AppConstants.transcriptionModelLocal;

/// True when [modelId] is a local tags and gist pick (Qwen's or LFM's).
bool isLocalTagModel(String? modelId) => AppConstants.localTextPicks.values.any((p) => p.tags == modelId);

/// True when [modelId] is a local summary pick (Qwen's or LFM's).
bool isLocalSummaryModel(String? modelId) => AppConstants.localTextPicks.values.any((p) => p.summary == modelId);

/// True when [modelId] runs on a local text model: one of the four tag and
/// summary picks.
bool isLocalTextModel(String? modelId) => isLocalTagModel(modelId) || isLocalSummaryModel(modelId);

/// The local text model behind the pick [modelId] (a tags or a summary id),
/// or null for any other id or one phone_models.json doesn't list.
PhoneTextModel? localTextModelFor(String? modelId, {PhoneModelFacts? facts}) =>
    (facts ?? phoneModelFacts).textModelForPick(modelId);

/// The pack the pick [modelId] (a tags or a summary id) runs, or null.
PhoneModelPack? localTextPackFor(String? modelId, {PhoneModelFacts? facts}) =>
    (facts ?? phoneModelFacts).textPackForPick(modelId);

/// The Tags and gists pick of the local text model [textModelId] ("qwen").
String? localTagModelOf(String? textModelId) => AppConstants.localTextPicks[textModelId]?.tags;

/// The Summaries pick of the local text model [textModelId] ("qwen").
String? localSummaryModelOf(String? textModelId) => AppConstants.localTextPicks[textModelId]?.summary;

/// The Tags and gists pick a new setup gets on the phone: the default
/// local text model's (Qwen3.5 0.8B fine-tuned).
String defaultLocalTagModel({PhoneModelFacts? facts}) =>
    localTagModelOf((facts ?? phoneModelFacts).defaultTextModel?.id) ?? AppConstants.tagModelQwen;

/// The Summaries pick a new setup gets on the phone (see
/// [defaultLocalTagModel]).
String defaultLocalSummaryModel({PhoneModelFacts? facts}) =>
    localSummaryModelOf((facts ?? phoneModelFacts).defaultTextModel?.id) ?? AppConstants.roughNotesModelQwen;

/// The local tags pick a job on the phone runs for the Tags and gists pick
/// [pick]: [pick] when it is a local one, else the default
/// ([defaultLocalTagModel]).
String localTagModelFor(String? pick, {PhoneModelFacts? facts}) =>
    isLocalTagModel(pick) ? pick! : defaultLocalTagModel(facts: facts);

/// The local summary pick a summary written on the phone runs for the
/// Summaries pick [pick]: [pick] when it is a local one, else the default
/// ([defaultLocalSummaryModel]; the phone's offer when no cloud summary can
/// run).
String localSummaryModelFor(String? pick, {PhoneModelFacts? facts}) =>
    isLocalSummaryModel(pick) ? pick! : defaultLocalSummaryModel(facts: facts);

/// The pack a local job with the pick [modelId] runs: its own, else (no or
/// an unknown pick) the default local text model's.
PhoneModelPack? localTextPackOrDefault(String? modelId, {PhoneModelFacts? facts}) =>
    (facts ?? phoneModelFacts).textPackForPickOrDefault(modelId);

/// True when the local text model of the pick [model] can write [language]
/// (a Settings › Language for AI notes label): its pack's `outputLanguages`.
/// [model] null: the default local text model.
bool phoneModelWrites(String? language, {String? model, PhoneModelFacts? facts}) =>
    localTextPackOrDefault(model, facts: facts)?.outputLanguages.contains(language) ?? false;

/// The language a summary, gist or new tags are written in for Settings ›
/// Language for AI notes [stored], as a prompt names it; null for the
/// recording's own. A local model gets only the languages it can write
/// ([phoneModelWrites]); the setting itself never changes. Pass the job's
/// pick as [model] (it says whether it runs locally, and on which model);
/// [onPhone] without [model] means the default local text model.
String? aiNotesLanguageFor(String? stored, {bool onPhone = false, String? model, PhoneModelFacts? facts}) {
  final local = model != null ? isLocalTextModel(model) : onPhone;
  return !local || phoneModelWrites(stored, model: model, facts: facts) ? summaryLanguageForPrompt(stored) : null;
}

/// Speech to text can run on the phone from [store] with [settings]' speech
/// model: every pack of [phoneSpeechPackIds] (Silero VAD, that model and
/// both speaker packs) is downloaded and checked.
bool phoneSpeechReady(LocalModelStore store, LocalAiSettings settings, {PhoneModelFacts? facts}) {
  final f = facts ?? phoneModelFacts;
  return phoneSpeechPackIds(settings.asrModel, facts: f)?.every((id) {
        final pack = f.pack(id);
        return pack != null && store.isReady(pack);
      }) ??
      false;
}

/// True when a new transcription runs on this phone: such a job sends
/// nothing anywhere, so it needs no data-use consent and no network. Always
/// when AI runs on this phone only, whatever the picked model says (a
/// restored backup, a kill mid-switch); in Both, when the Speech to text
/// pick is the phone's. Never on a phone that can't run phone AI, and never
/// for a 1.1.7 user who didn't opt in ([loadAiPlace] = cloud). Whether its
/// models are all there is [phoneSpeechMissing]'s: a phone pick never runs
/// on a cloud model in their place.
Future<bool> transcribesOnPhone() async {
  final place = await loadAiPlace();
  if (place == AiPlace.phone) return true;
  if (place == AiPlace.cloud) return false;
  final prefs = await SharedPreferences.getInstance();
  return isLocalTranscriptionModel(prefs.getString(PrefKeys.defaultTranscriptionModel));
}

/// True when a new transcription would run on this phone
/// ([transcribesOnPhone]) but its speech or speaker models aren't all on
/// the phone: it can't start. Nothing is sent instead; the recording shows
/// it waits for them, with Download (JobPlace.none). False when the model
/// folder can't be read (the phone job then says what is missing).
Future<bool> phoneSpeechMissing({Future<LocalModelStore> Function() store = LocalModelStore.open}) async {
  if (!await transcribesOnPhone()) return false;
  try {
    return !phoneSpeechReady(await store(), await LocalAiSettings.load());
  } catch (e) {
    // No model folder to look in: the phone job says what is missing.
    if (kDebugMode) debugPrint('[LocalAi] no model folder: $e');
    return false;
  }
}
