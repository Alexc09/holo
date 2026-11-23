// Glue between phone AI and the rest of the app (1.1.8): the model store the
// app uses, and whether a new transcription runs on this phone. No mutable
// globals (CODING_STANDARDS §6): the store is a provider tests
// override.
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/phone_model_facts.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/local_ai/local_ai_settings.dart';
import '../../../core/local_ai/local_model_store.dart';
import '../../../core/utils/constants.dart';
import '../providers/ai_place.dart';

/// The model store: `<app support>/local_models` (the same folder as holo
/// v2, so copied models are found), with the free-space check on.
final localModelStoreProvider = FutureProvider<LocalModelStore>((ref) => LocalModelStore.open());

/// True when [modelId] is the phone's speech-to-text model.
bool isLocalTranscriptionModel(String? modelId) => modelId == AppConstants.transcriptionModelLocal;

/// True when [modelId] is the phone's tags and gist model.
bool isLocalTagModel(String? modelId) => modelId == AppConstants.tagModelLocal;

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
