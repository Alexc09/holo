import 'dart:async';

// Circular on purpose (speaker_linker imports this file for the result
// types); Dart allows it and it keeps SpeakerLinks next to the result.
import 'package:vesper/features/transcription/services/speaker_linker.dart';

class TranscriptionSegment {
  final String speaker;
  final double start;
  final double end;
  final String text;

  TranscriptionSegment({
    required this.speaker,
    required this.start,
    required this.end,
    required this.text,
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

  TranscriptionResult({
    required this.fullText,
    required this.segments,
    this.speakerLinks,
    this.linkInputTokens = 0,
    this.linkOutputTokens = 0,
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

  TranscriptionException(
    this.message, {
    this.statusCode,
    this.isRetryable = false,
    this.retryAfter,
  });

  @override
  String toString() => 'TranscriptionException($statusCode): $message';
}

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
