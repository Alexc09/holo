import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
// Circular on purpose (speaker_linker imports this file for the result
// types); Dart allows it and it keeps SpeakerLinks next to the result.
import 'package:holo/features/transcription/services/speaker_linker.dart';

class TranscriptionSegment {
  final String speaker;
  final double start;
  final double end;
  final String text;

  /// The name shown for [speaker] when it differs from the id (a speaker
  /// named from a voice profile: id "C", label "Sarah"); null = [speaker].
  final String? label;

  /// How sure the provider is of [speaker] for this segment, 0–1 (Deepgram's
  /// per-word `speaker_confidence`, averaged); null when it doesn't say.
  /// Only read by LeadInMapper, right after the provider answers; not saved.
  final double? speakerConfidence;

  TranscriptionSegment({
    required this.speaker,
    required this.start,
    required this.end,
    required this.text,
    this.label,
    this.speakerConfidence,
  });
}

class TranscriptionResult {
  final String fullText;
  final List<TranscriptionSegment> segments;

  /// How chunk labels were joined into one set of speakers. Set by the
  /// chunked path only; null for a single request.
  final SpeakerLinks? speakerLinks;

  /// Tokens the speaker linker spent (0 when it didn't run), for the
  /// `speaker_link` usage log.
  final int linkInputTokens;
  final int linkOutputTokens;

  /// Speaker detection was meant to run on the phone (Detect speakers on,
  /// both speaker models here) but failed, so every line has one speaker.
  /// The transcript says so (LocalNote.speakersMissed).
  final bool speakersMissed;

  /// People were picked, but the request that names them failed for this
  /// audio. The transcript says so (LocalNote.voicesMissed).
  final bool voicesMissed;

  TranscriptionResult({
    required this.fullText,
    required this.segments,
    this.speakerLinks,
    this.linkInputTokens = 0,
    this.linkOutputTokens = 0,
    this.speakersMissed = false,
    this.voicesMissed = false,
  });
}

/// A 2–10 s clip of one known speaker, sent so the provider labels that
/// voice with [name] in a later chunk.
class SpeakerReference {
  final String name;
  final String filePath;

  const SpeakerReference({required this.name, required this.filePath});
}

/// Thrown by any transcription backend, so `TranscriptionService`'s retry loop
/// works the same whichever provider is selected.
class TranscriptionException implements Exception {
  final String message;
  final int? statusCode;

  /// True for transient failures worth retrying: timeouts, dropped
  /// connections, rate limits (429) and server errors (5xx).
  final bool isRetryable;

  /// Honoured for 429s when the server sends a `Retry-After` header.
  final Duration? retryAfter;

  /// What the failure means when the status alone doesn't say it (see
  /// [TranscriptionFailure]); null for the rest.
  final TranscriptionFailure? failure;

  TranscriptionException(
    this.message, {
    this.statusCode,
    this.isRetryable = false,
    this.retryAfter,
    this.failure,
  });

  @override
  String toString() => 'TranscriptionException($statusCode): $message';
}

/// Failures `describeTranscriptionError` words on their own.
enum TranscriptionFailure {
  /// The model isn't offered (a 404 from the transcription request itself).
  modelGone,

  /// A 429 that was waited out in the client until its cap and never cleared.
  rateLimitPersisted,

  /// A daily quota ("PerDay"): waiting minutes won't help today.
  dailyQuota,
}

/// Thrown instead of sending when a transcription was stopped (the user's
/// cancel, data use withdrawn, the recording deleted). Never retried, never
/// shown as a failure.
class TranscriptionStoppedException implements Exception {
  const TranscriptionStoppedException();

  @override
  String toString() => 'TranscriptionStoppedException: stopped, no new request sent';
}

/// Stops one transcription job between requests. [stop] wakes any [sleep]
/// and ends any [race] at once; [check] (data use withdrawn, recording deleted) is asked before
/// every request ([shouldStop]) and every [checkEvery] while sleeping, so a
/// part waiting out a rate limit never sends again after either.
class TranscriptionStop {
  TranscriptionStop({this.check, Duration? checkEvery}) : checkEvery = checkEvery ?? defaultCheckEvery;

  /// True when the job must stop. Errors count as "keep going".
  final Future<bool> Function()? check;
  final Duration checkEvery;

  /// How often a sleeping job asks [check] (tests shorten it).
  static Duration defaultCheckEvery = const Duration(seconds: 5);

  final _signal = Completer<void>();

  bool get isStopped => _signal.isCompleted;

  void stop() {
    if (!_signal.isCompleted) _signal.complete();
  }

  /// Stopped already, or [check] says so now (which stops it).
  Future<bool> shouldStop() async {
    if (isStopped) return true;
    try {
      if (check != null && await check!()) stop();
    } catch (e) {
      // A failed check counts as "keep going" ([check]); logged so it shows up.
      if (kDebugMode) debugPrint('[Transcription] stop check failed: $e');
    }
    return isStopped;
  }

  /// What [work] gives, or a [TranscriptionStoppedException] the moment the
  /// job is stopped. [work] itself carries on; how it ends is then ignored.
  Future<T> race<T>(Future<T> work) =>
      Future.any([work, _signal.future.then((_) => throw const TranscriptionStoppedException())]);

  /// Throws [TranscriptionStoppedException] when [shouldStop].
  Future<void> throwIfStopped() async {
    if (await shouldStop()) throw const TranscriptionStoppedException();
  }

  /// The answer is being saved: a Stop now comes too late, and the job ends
  /// with its transcript ([beginSave]).
  bool get saving => _saving;
  bool _saving = false;

  /// Right before the transcript is saved: throws
  /// [TranscriptionStoppedException] when stopped, else marks it [saving].
  /// The last check and the mark happen together, so a Stop either comes in
  /// time (nothing is saved) or sees [saving].
  Future<void> beginSave() async {
    await throwIfStopped();
    if (isStopped) throw const TranscriptionStoppedException();
    _saving = true;
  }

  /// Waits [duration], or less when stopped meanwhile.
  Future<void> sleep(Duration duration) async {
    if (isStopped) return;
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    final timer = Timer(duration, finish);
    final poll = check == null
        ? null
        : Timer.periodic(checkEvery, (_) async {
            if (await shouldStop()) finish();
          });
    unawaited(_signal.future.then((_) => finish()));
    await done.future;
    timer.cancel();
    poll?.cancel();
  }
}

/// [duration], cut short by [stop] when there is one.
Future<void> sleepUnlessStopped(Duration duration, TranscriptionStop? stop) =>
    stop == null ? Future<void>.delayed(duration) : stop.sleep(duration);

/// An audio file ready to upload, plus cleanup for any temp file created to
/// produce it.
class PreparedAudio {
  final String path;
  final Future<void> Function()? _onDispose;

  PreparedAudio(this.path, {this._onDispose});

  Future<void> dispose() async => _onDispose?.call();
}

abstract class TranscriptionClient {
  Future<TranscriptionResult> transcribe(
    String filePath, {
    void Function(double progress)? onUploadProgress,
  });

  /// Convert/repackage a chunk into what this provider accepts.
  Future<PreparedAudio> prepareUpload(String sourcePath);

  /// Longest audio the provider accepts in one request.
  int get maxChunkSeconds;

  /// Concurrent requests the provider tolerates.
  int get maxConcurrentRequests;

  /// Largest request body the provider accepts.
  int get maxUploadBytes;
}

/// A backend that can be told who is speaking (OpenAI
/// `known_speaker_names[]` / `known_speaker_references[]`). Kept as a
/// separate interface so the other `implements TranscriptionClient` classes
/// (Meta, Gemini) don't have to change.
abstract class SpeakerReferenceTranscriptionClient implements TranscriptionClient {
  /// Max references per request (provider limit).
  int get maxSpeakerReferences;

  @override
  Future<TranscriptionResult> transcribe(
    String filePath, {
    void Function(double progress)? onUploadProgress,
    List<SpeakerReference>? knownSpeakers,
  });
}

extension SpeakerReferenceSupport on TranscriptionClient {
  bool get supportsSpeakerReferences => this is SpeakerReferenceTranscriptionClient;
}
