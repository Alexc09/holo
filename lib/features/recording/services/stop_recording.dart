import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';
import '../../../core/services/background_work_keeper.dart';
import '../../settings/widgets/data_use_disclosure.dart' show hasDataUseConsent;
import '../../transcription/services/background_transcription_manager.dart';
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
/// A placeholder job holds the foreground service across the stop. From the
/// background, Android won't start a new one, so the microphone service is
/// handed over to the transcription instead of being torn down.
///
/// Returns the saved id (null when nothing was saved) and whether a
/// transcription was queued.
Future<({String? id, bool transcribing})> stopRecordingAndTranscribe(ProviderReader read) async {
  var transcribe = false;
  try {
    final prefs = await SharedPreferences.getInstance();
    transcribe = (prefs.getBool(PrefKeys.autoTranscribe) ?? false) && await hasDataUseConsent();
  } catch (_) {}
  const handoff = 'stop-auto-transcribe';
  if (transcribe) await BackgroundWorkKeeper.begin(handoff, 'Preparing transcription…');
  try {
    final id = await read(headlessRecordingProvider.notifier).stopRecording(transcribing: transcribe);
    if (id != null && transcribe) {
      await read(backgroundTranscriptionProvider.notifier).startTranscription(id);
    }
    return (id: id, transcribing: id != null && transcribe);
  } finally {
    if (transcribe) await BackgroundWorkKeeper.end(handoff);
  }
}
