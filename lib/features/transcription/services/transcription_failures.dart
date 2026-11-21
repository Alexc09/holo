import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/transcription_client.dart';
import '../../../core/database/app_database.dart';
import '../../../core/local_ai/local_transcription_client.dart' show LocalTranscriptionException;
import '../../home/providers/recordings_provider.dart';
import 'phone_transcription_queue.dart';
import 'transcription_service.dart';

/// Recording rows left as importing/transcribing by a process that died
/// (swipe-away, crash) are turned into "failed" rows with Retry, once per app
/// start. Both background managers await this before marking a job running,
/// so it can never clobber a job started in this session.
final interruptedJobsRecoveryProvider = FutureProvider<int>((ref) async {
  // A phone job the app was killed in left its decoded audio behind. Jobs
  // wait for this provider, so none is running yet.
  await sweepInterruptedPhoneRuns();
  try {
    return await ref.read(databaseProvider).markInterruptedJobs(
          error: 'Stopped when the app closed. Tap Retry to start again.',
        );
  } catch (e) {
    if (kDebugMode) debugPrint('[Transcription] interrupted-job recovery failed: $e');
    return 0;
  }
});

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
    return 'Couldn’t prepare the audio for upload. The file may be damaged.';
  }
  if (e is FileSystemException) return 'The audio file is missing from this phone.';
  return 'Something went wrong. Try again.';
}
