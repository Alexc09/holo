// Transcription jobs on this phone (1.1.8, from holo v2), beside
// BackgroundTranscriptionManager's cloud line:
// - they wait in their own line and run one at a time inside the phone's
//   one job lane (LocalAiLane), online or not; speech to text and the
//   language model never run together;
// - they send nothing, so they need no data-use consent and no key;
// - their cloud follow-ups (cloud tags, the auto-summary) run after the job
//   leaves the lane, so a network wait never holds the next phone job.
// Also here: what a phone job runs with (phoneSpeechSetupProvider), the
// notes a phone transcript leaves (language miss, which phone model), the
// per-recording Retry model, and the app-start sweep of a killed run's
// decoded audio.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/transcription_client.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/local_ai/local_ai_settings.dart';
import '../../../core/local_ai/local_pipeline.dart' show TurnLimits;
import '../../../core/local_ai/local_transcription_client.dart';
import '../../local_ai/providers/ai_place.dart' show cloudAiOff;
import '../../local_ai/providers/local_notes.dart';
import '../../local_ai/services/local_ai.dart' show localModelStoreProvider;
import '../../local_ai/services/local_ai_lane.dart';
import 'transcript_turns.dart';

/// TranscriptTurns' limits, so phone turns join like the cloud's.
const TurnLimits phoneTurnLimits = (
  maxGapSeconds: TranscriptTurns.maxGapSeconds,
  maxTurnSeconds: TranscriptTurns.maxTurnSeconds,
  maxTurnChars: TranscriptTurns.maxTurnChars,
);

/// Prepares what one phone transcription runs with (`SpeechOptions.phone`):
/// the model store, Settings › Local inference, the work folder and the
/// thread count. `ProviderRegistry.speech` can't wait, so the job calls this
/// first. Tests override it with a fake engine.
final phoneSpeechSetupProvider = Provider<Future<PhoneSpeechSetup> Function()>((ref) => () async {
      final settings = await LocalAiSettings.load();
      return PhoneSpeechSetup(
        store: await ref.read(localModelStoreProvider.future),
        settings: settings,
        workDir: await localWorkDir(),
        threads: await settings.resolveThreads(),
        turnLimits: phoneTurnLimits,
      );
    });

/// The line phone transcriptions wait in, oldest first. One runs at a time,
/// inside [LocalAiLane.instance] (behind any phone tags or rough notes
/// already there). [J] is the manager's own job type.
class PhoneTranscriptionQueue<J> {
  PhoneTranscriptionQueue({
    required this.run,
    required this.onStart,
    required this.onWaiting,
    required this.onFinished,
  });

  /// Runs the job (already inside the lane).
  final Future<void> Function(J job) run;

  /// The job's turn in the lane has come.
  final void Function(J job) onStart;

  /// The job waits; [position] is 1 for "Next in line".
  final void Function(J job, int position) onWaiting;

  /// The job is done and has left the lane: its cloud follow-ups may run.
  final void Function(J job) onFinished;

  final _waiting = <J>[];
  bool _isRunning = false;

  /// The job handed to the lane that hasn't started yet: it waits behind
  /// another phone job there (tags, a summary), so it can still be taken
  /// out ([removeWhere]).
  J? _inLane;

  /// Jobs not yet started.
  List<J> get waiting => List.unmodifiable([?_inLane, ..._waiting]);

  void add(J job) {
    _waiting.add(job);
    pump();
  }

  /// Takes the first job [test] matches that hasn't started out of the
  /// line, also one waiting in the lane; null when none (a running job
  /// can't be taken out).
  J? removeWhere(bool Function(J job) test) {
    final inLane = _inLane;
    if (inLane != null && test(inLane)) {
      // Its turn in the lane then passes without running it.
      _inLane = null;
      pump();
      return inLane;
    }
    final index = _waiting.indexWhere(test);
    if (index < 0) return null;
    final job = _waiting.removeAt(index);
    pump();
    return job;
  }

  /// Starts the next job when none runs, and numbers the rest.
  void pump() {
    if (!_isRunning && _waiting.isNotEmpty) {
      final job = _inLane = _waiting.removeAt(0);
      _isRunning = true;
      var ran = false;
      unawaited(LocalAiLane.instance.run(() async {
        // Taken out while it waited in the lane.
        if (!identical(_inLane, job)) return;
        _inLane = null;
        ran = true;
        onStart(job);
        await run(job);
      }).whenComplete(() {
        _isRunning = false;
        pump();
        if (ran) onFinished(job);
      }));
    }
    for (var i = 0; i < _waiting.length; i++) {
      onWaiting(_waiting[i], i + 1);
    }
  }
}

/// After a transcript is saved: an on-phone transcript with little or no
/// text, or made-up English (a language the phone doesn't know), gets the
/// language note offering the cloud, and the phone model that made it is
/// remembered; a cloud transcript clears both. True when the phone missed
/// the speech: such a transcript isn't auto-tagged (its tags and gist would
/// be invented). A phone transcript whose speaker detection failed gets the
/// one-speaker note; a cloud transcript whose picked people couldn't be
/// looked for in all of it ([voicesMissed]) gets the missing-names note.
Future<bool> notePhoneTranscript(
  Ref ref, {
  required String recordingId,
  required TranscriptionResult result,
  required TranscriptionClient client,
  required int durationMs,
  bool voicesMissed = false,
}) async {
  final phone = client is LocalTranscriptionClient ? client : null;
  // An import may not know its length yet (0): the transcript's end.
  final ms = durationMs > 0 ? durationMs : (result.segments.fold<double>(0, (m, s) => math.max(m, s.end)) * 1000).round();
  final missed = phone != null && localSpeechMissed(result.segments.map((s) => s.text), ms);
  try {
    await ref.read(localNotesProvider.notifier).set(recordingId, LocalNote.littleSpeech, missed);
    await ref
        .read(localNotesProvider.notifier)
        .set(recordingId, LocalNote.speakersMissed, phone != null && result.speakersMissed);
    await ref
        .read(localNotesProvider.notifier)
        .set(recordingId, LocalNote.voicesMissed, voicesMissed && result.segments.isNotEmpty);
    await ref.read(localSpeechModelsProvider.notifier).set(recordingId, phone?.settings.asrModel);
  } catch (e) {
    // Hints only; the transcript is saved either way.
    if (kDebugMode) debugPrint('[Transcription] phone notes not saved: $e');
  }
  return missed;
}

/// A deleted recording: its phone notes, phone model and Retry model go.
Future<void> forgetPhoneNotes(Ref ref, String recordingId) async {
  try {
    await ref.read(localNotesProvider.notifier).clear(recordingId);
    await ref.read(localSpeechModelsProvider.notifier).set(recordingId, null);
    await setRetryModel(recordingId, null);
  } catch (e) {
    // Hints only, keyed by an id that no longer exists.
    if (kDebugMode) debugPrint('[Transcription] phone notes not cleared: $e');
  }
}

Future<Map<String, String>> _retryModels() async {
  final raw = (await SharedPreferences.getInstance()).getString(PrefKeys.transcriptionRetryModels);
  if (raw == null) return {};
  try {
    return (jsonDecode(raw) as Map).map((k, v) => MapEntry(k as String, v as String));
  } on Object catch (e) {
    // Unreadable (an edit by hand): Retry uses the default model.
    if (kDebugMode) debugPrint('[Transcription] retry models unreadable: $e');
    return {};
  }
}

/// Remembers [model] as the one recording [recordingId]'s transcription was
/// started with for that job only ("Re-transcribe in the cloud"), so Retry,
/// also after a restart, uses it again. Null forgets it.
Future<void> setRetryModel(String recordingId, String? model) async {
  final models = await _retryModels();
  if (models[recordingId] == model) return;
  model == null ? models.remove(recordingId) : models[recordingId] = model;
  final prefs = await SharedPreferences.getInstance();
  models.isEmpty
      ? await prefs.remove(PrefKeys.transcriptionRetryModels)
      : await prefs.setString(PrefKeys.transcriptionRetryModels, jsonEncode(models));
}

/// The model [setRetryModel] remembered for [recordingId]; null = the
/// default. While AI runs on this phone only a remembered cloud model is
/// forgotten, so Retry runs on the phone (no consent asked, nothing sent).
/// One its provider has ended is still returned, so Retry says so before it
/// is forgotten; the Retry after that uses the user's own speech pick.
Future<String?> retryModelOf(String recordingId) async {
  final model = (await _retryModels())[recordingId];
  if (model != null && await cloudAiOff()) {
    await setRetryModel(recordingId, null);
    return null;
  }
  return model;
}

/// App start, before any job runs: deletes the decoded audio (32 KB per
/// second of recording) and stop flags a phone job left when the app was
/// killed mid-run. Each run also sweeps first; this frees the space even
/// when no phone job runs again. Never throws.
Future<void> sweepInterruptedPhoneRuns({Future<Directory> Function() workDir = localWorkDir}) async {
  try {
    await LocalTranscriptionClient.sweepStaleFiles(await workDir());
  } catch (e) {
    // No temp folder to look in (tests, a platform without one): nothing to free.
    if (kDebugMode) debugPrint('[Transcription] phone work folder not swept: $e');
  }
}
