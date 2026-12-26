import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../../core/utils/model_end.dart' show speechModelEnded;
import '../../local_ai/services/local_ai.dart' show phoneSpeechMissing, transcribesOnPhone;
import '../../settings/widgets/data_use_disclosure.dart' show hasDataUseConsent;
import '../../transcription/services/background_transcription_manager.dart';
import '../../voices/providers/voice_providers.dart';
import '../../voices/widgets/who_is_in.dart' show shouldAskWhoWasSpeaking, showWhoWasSpeakingSheet;
import 'headless_recording_controller.dart';

/// `ref.read`, `container.read` or `WidgetRef.read`.
typedef ProviderReader = T Function<T>(ProviderListenable<T> provider);

/// Every way a recording is stopped ends here: Stop in the recorder, the
/// home-screen widget, and the notification's Stop (recorder open or not).
/// That way they can't drift apart.
///
/// Stops and saves the recording. When "Transcribe automatically" is on, it
/// then queues the transcription through the transcription manager, which
/// checks data-use consent and keys itself. Without consent nothing is
/// queued, and the outcome doesn't say "transcribing".
///
/// [canAskPeople]: the caller can ask "Any known speakers?" (the
/// recorder's Stop). With voice profiles saved and Ask for known speakers on,
/// the recording is saved and nothing is queued (`askPeople`): the caller asks
/// and starts the job ([showWhoWasSpeakingSheet]). The widget and the
/// notification have no screen to ask on, so they transcribe at once with
/// nobody picked.
///
/// A placeholder job holds the foreground service across the stop. From the
/// background, Android won't start a new one, so the microphone service is
/// handed over to the transcription instead of being torn down.
///
/// Returns the saved id (null when nothing was saved), whether a
/// transcription was queued, and whether the caller must ask who was in it.
Future<({String? id, bool transcribing, bool askPeople})> stopRecordingAndTranscribe(
  ProviderReader read, {
  bool canAskPeople = false,
}) async {
  var auto = false;
  var consent = false;
  var askPref = true;
  // The picked speech model was switched off: the job only says so, so
  // nobody is asked who was speaking.
  var ended = false;
  try {
    final prefs = await SharedPreferences.getInstance();
    auto = prefs.getBool(PrefKeys.autoTranscribe) ?? false;
    askPref = prefs.getBool(PrefKeys.askWhoWasSpeaking) ?? true;
    ended = speechModelEnded(prefs.getString(PrefKeys.defaultTranscriptionModel) ?? '') && !await transcribesOnPhone();
    // A job on this phone sends nothing, so it needs no data-use consent.
    // Its models not all on the phone: it can't start (nor goes to the
    // cloud), so nothing is asked; the recording shows it waits for them.
    consent = auto && !await phoneSpeechMissing() && (await transcribesOnPhone() || await hasDataUseConsent());
  } catch (e) {
    // Unreadable settings: the recording is still saved, just not transcribed by itself.
    if (kDebugMode) debugPrint('[StopRecording] settings not read: $e');
  }
  var people = 0;
  if (canAskPeople && auto && consent && askPref) {
    try {
      people = await read(voiceRepositoryProvider).countPeople();
    } catch (e) {
      // No count: holo just doesn't ask who was speaking.
      if (kDebugMode) debugPrint('[StopRecording] voice profiles not counted: $e');
    }
  }
  final ask = shouldAskWhoWasSpeaking(
    autoTranscribe: auto,
    consent: consent,
    askPref: askPref,
    people: people,
    canAsk: canAskPeople && !ended,
  );
  final transcribe = auto && consent && !ask;
  const handoff = 'stop-auto-transcribe';
  if (transcribe) await BackgroundWorkKeeper.begin(handoff, 'Preparing transcription…');
  try {
    final id = await read(headlessRecordingProvider.notifier).stopRecording(transcribing: transcribe);
    if (id != null && transcribe) {
      await read(backgroundTranscriptionProvider.notifier).startTranscription(id);
    }
    return (id: id, transcribing: id != null && transcribe, askPeople: id != null && ask);
  } finally {
    if (transcribe) await BackgroundWorkKeeper.end(handoff);
  }
}
