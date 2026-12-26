import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/transcription_client.dart';
import '../../../core/config/app_text.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/local_ai/local_transcription_client.dart' show LocalTranscriptionException;
import '../../../core/services/job_notifications.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/local_notes.dart' show LocalNote, localNotesProvider;
import '../providers/transcription_provider.dart';
import 'interrupted_phone_jobs.dart';
import 'phone_transcription_queue.dart';
import 'transcription_service.dart';

/// Recording rows left as importing/transcribing by a process that died
/// (swipe-away, crash) are turned into "failed" rows with Retry, once per app
/// start. Both background managers await this before marking a job running,
/// so it can never clobber a job started in this session. A Transcribe
/// again the app died in gets its old transcript back instead
/// ([keepOldTranscript]). A job the user had pressed Stop for ends as a
/// stopped one ([rememberStopAsked]): a first transcription goes back to
/// "Not transcribed", Transcribe again keeps the old transcript. Phone jobs
/// with no database row ([takeInterruptedPhoneJobs]) are told the same way: a
/// tag run as a note under the recording's tags, a phone summary as a
/// failed summary with Retry.
final interruptedJobsRecoveryProvider = FutureProvider<int>((ref) async {
  // A job the app was killed in left its decoded or cut audio behind. Jobs
  // wait for this provider, so none is running yet.
  await sweepInterruptedPhoneRuns();
  await sweepCutAudio();
  final stopped = await _takeStopsAsked();
  try {
    // Before the failures below, so these rows end transcribed, not failed.
    final db = ref.read(databaseProvider);
    for (final id in await db.restoreEarlierHeldTranscripts()) {
      await _toastKept(ref, id, stopped: stopped.contains(id));
    }
  } catch (e) {
    if (kDebugMode) debugPrint('[Transcription] held transcripts not restored: $e');
  }
  try {
    final db = ref.read(databaseProvider);
    for (final id in stopped) {
      if ((await db.getRecording(id))?.jobStatus == JobStatus.transcribing) await db.markJobIdle(id);
    }
  } catch (e) {
    // Those rows show "Stopped when the app closed" with Retry instead.
    if (kDebugMode) debugPrint('[Transcription] stopped jobs not reset: $e');
  }
  var changed = 0;
  try {
    changed = await ref.read(databaseProvider).markInterruptedJobs(error: AppText.jobStoppedAppClosed);
  } catch (e) {
    if (kDebugMode) debugPrint('[Transcription] interrupted-job recovery failed: $e');
  }
  try {
    final db = ref.read(databaseProvider);
    for (final id in await takeInterruptedPhoneJobs(PhoneJobKind.tags)) {
      if (await db.getRecording(id) == null) continue;
      await ref.read(localNotesProvider.notifier).set(id, LocalNote.tagsInterrupted, true);
    }
    for (final id in await takeInterruptedPhoneJobs(PhoneJobKind.summary)) {
      final t = await db.getTranscriptForRecording(id);
      if (t == null) continue;
      await db.markSummaryFailed(t.id, error: AppText.jobStoppedAppClosed);
      changed++;
    }
  } catch (e) {
    if (kDebugMode) debugPrint('[Transcription] interrupted phone jobs not told: $e');
  }
  return changed;
});

/// Remembers that Stop was tapped for recording [recordingId]'s
/// transcription ([asked]) until its job ends (false), so an app kill in
/// between ends it as stopped at the next start
/// ([interruptedJobsRecoveryProvider]).
Future<void> rememberStopAsked(String recordingId, {required bool asked}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final ids = {...?prefs.getStringList(PrefKeys.transcriptionStopsAsked)};
    if (!(asked ? ids.add(recordingId) : ids.remove(recordingId))) return;
    ids.isEmpty
        ? await prefs.remove(PrefKeys.transcriptionStopsAsked)
        : await prefs.setStringList(PrefKeys.transcriptionStopsAsked, ids.toList());
  } catch (e) {
    // Only an app kill before the job ends would show it as failed.
    if (kDebugMode) debugPrint('[Transcription] stop not remembered: $e');
  }
}

/// The recordings [rememberStopAsked] left (a kill before their job
/// ended), forgotten as they're read.
Future<Set<String>> _takeStopsAsked() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final ids = {...?prefs.getStringList(PrefKeys.transcriptionStopsAsked)};
    if (ids.isNotEmpty) await prefs.remove(PrefKeys.transcriptionStopsAsked);
    return ids;
  } catch (e) {
    // Unreadable: those jobs show as interrupted, as before.
    if (kDebugMode) debugPrint('[Transcription] stops not read: $e');
    return {};
  }
}

/// Transcribe again ended without a new transcript (failed, stopped): the
/// old transcript, summary, auto tags and chat come back as they were
/// (HeldTranscriptQueries), with a toast saying so; [reason] is the
/// failure's own message, shown before "Your old transcript is kept.";
/// [stopped]: Stop transcribing was tapped, so the toast says "Transcription
/// stopped" instead of "Couldn’t transcribe … again"; [note] goes after
/// "Your old transcript is kept." (a part still charged); [action] is the
/// toast's button. True when the old
/// one came back; false when none was held, so the caller marks the job as
/// before.
Future<bool> keepOldTranscript(Ref ref, String recordingId,
    {String? reason, bool stopped = false, String? note, ToastAction? action}) async {
  final bool kept;
  try {
    kept = await ref.read(databaseProvider).restoreHeldTranscript(recordingId);
  } catch (e) {
    // Left held: the next start tries again. The run's failure shows as before.
    if (kDebugMode) debugPrint('[Transcription] old transcript not restored: $e');
    return false;
  }
  if (kept) await _toastKept(ref, recordingId, reason: reason, stopped: stopped, note: note, action: action);
  return kept;
}

Future<void> _toastKept(Ref ref, String recordingId,
    {String? reason, bool stopped = false, String? note, ToastAction? action}) async {
  ref.invalidate(transcriptProvider(recordingId));
  try {
    final title = (await ref.read(databaseProvider).getRecording(recordingId))?.title ?? '';
    ref.read(glassToastsProvider).show(
          stopped ? AppText.transcriptionStopped : AppText.transcribeAgainKeptTitle(JobNotifications.quote(title)),
          kind: stopped ? ToastKind.info : ToastKind.error,
          sub: [?reason, AppText.transcribeAgainKept, ?note].join(' '),
          action: action,
        );
  } catch (e) {
    // The old transcript is back either way; only the note is missing.
    if (kDebugMode) debugPrint('[Transcription] kept-transcript toast: $e');
  }
}

/// A transcription stopped on purpose ([TranscriptionStop]), not a failure.
bool isStoppedFailure(Object error) =>
    error is TranscriptionStoppedException ||
    (error is ChunkedTranscriptionException && error.cause is TranscriptionStoppedException);

/// Turns a transcription failure into one or two short sentences for the
/// row ("Couldn’t transcribe · first sentence") and the recording page.
/// A failure that only means "no network": a dropped connection or timeout
/// after the service's own retries (no HTTP status, retryable).
bool isNetworkFailure(Object error) {
  final e = error is ChunkedTranscriptionException ? error.cause : error;
  return e is TranscriptionException && e.statusCode == null && e.isRetryable;
}

String describeTranscriptionError(Object error, {required String providerLabel}) {
  var e = error;
  if (e is ChunkedTranscriptionException) e = e.cause;
  // A phone job words its own failures.
  if (e is LocalTranscriptionException) return e.message;

  if (e is TranscriptionException) {
    final code = e.statusCode;
    final msg = e.message.toLowerCase();
    if (code == null) {
      // Network failures are retryable; a non-retryable failure without a
      // status is local (Meta's WAV conversion) or a cancel.
      return e.isRetryable
          ? 'Upload interrupted. Check your connection and try again.'
          : 'Couldn’t prepare the audio for upload. The file may be damaged.';
    }
    if (code == 401 || code == 403) {
      return '$providerLabel rejected your key. Update it in Settings › API keys.';
    }
    if (code == 429) {
      // Gemini words its rate limits "quota … billing" too, so its 429s say
      // what they are ([TranscriptionFailure]) instead of "out of credit".
      switch (e.failure) {
        case TranscriptionFailure.dailyQuota:
          return 'Your $providerLabel key has used today’s quota. '
              'Try again tomorrow or add billing in Google AI Studio.';
        case TranscriptionFailure.rateLimitPersisted:
          return '$providerLabel’s rate limit didn’t clear. Try again later.';
        case TranscriptionFailure.modelGone:
        case null:
          break;
      }
      if (msg.contains('quota') || msg.contains('billing') || msg.contains('credit')) {
        return 'Your $providerLabel account is out of credit. Add credit, then retry.';
      }
      return '$providerLabel is busy right now. Try again in a minute.';
    }
    if (code == 413) return 'This recording is too large to upload.';
    // Deepgram: "Project does not have enough credits".
    if (code == 402) return 'Your $providerLabel account is out of credit. Add credit, then retry.';
    // A retired or unknown model: a 404 from the transcription request
    // itself (Gemini's interactions), or an error that names the model
    // (OpenAI's model_not_found, "The model `x` does not exist").
    if (e.failure == TranscriptionFailure.modelGone ||
        (msg.contains('model') &&
            (msg.contains('model_not_found') ||
                msg.contains('does not exist') ||
                msg.contains('invalid model') ||
                msg.contains('not found')))) {
      return '$providerLabel doesn’t offer this transcription model any more. '
          'Pick another one in Settings › Models & defaults, then retry.';
    }
    // Any other 404: the uploaded audio expired or is gone (Gemini's
    // files.get while it waits for the upload).
    if (code == 404) return 'The upload expired on $providerLabel’s side. Try again.';
    if (code == 400 || code == 415 || code == 422) {
      return '$providerLabel couldn’t read this audio. The file may be damaged or in an unsupported format.';
    }
    if (code >= 500) return '$providerLabel had a problem on its side. Try again in a few minutes.';
    return '$providerLabel returned an error ($code). Try again.';
  }
  if (e is AudioPreparationException) {
    final part = e.part;
    if (part != null) {
      return AppText.transcribePartUncut(DurationFormat.length(Duration(seconds: part.from)),
          DurationFormat.length(Duration(seconds: part.to)));
    }
    return 'Couldn’t prepare the audio for upload. The file may be damaged.';
  }
  if (e is FileSystemException) return 'The audio file is missing from this phone.';
  return 'Something went wrong. Try again.';
}
