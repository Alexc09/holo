import 'package:holo/core/api/transcription_client.dart' show TranscriptionStop;
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_facts.dart';
import 'package:holo/core/local_ai/local_transcription_client.dart' show PhoneSpeechSetup;

/// How a provider is told who is who.
/// - [leadIn]: the people's clips are played in front of every piece of the
///   recording (`VoiceLeadIn`) and the labels the provider gives them are
///   mapped back (`LeadInMapper`).
/// - [nativeReferences]: the provider takes named voice clips itself.
/// - [namesFromGeneralModel] (Gemini): the speech model transcribes the
///   plain piece; a general model hears the people's clips plus the same
///   piece and names its speakers; each speech-model label takes the name
///   ≥80% of its words got there, and a label holding two people is split
///   line by line (`GeminiVoiceNamesClient`). Two requests per piece; the
///   speech model never hears the clips.
/// - [onPhone] (the phone, 1.1.8): the phone compares each speaker it found
///   with the people's clips itself, offline (V2_PORT_PLAN §3). Nothing is
///   sent; the whole recording is one job.
enum VoiceStrategy { leadIn, nativeReferences, namesFromGeneralModel, onPhone }

/// OpenAI's `known_speaker_references[]` takes at most this many people,
/// one clip each (`maxVoicePeople` in assets/config/providers.json).
int get kOpenAiMaxVoicePeople => speechFactsOf(ApiProvider.openai).maxVoicePeople!;

/// A speech provider's facts, read without a client
/// (`ProviderRegistry.speechTraits`); its client reports the same limits.
/// They live in assets/config/providers.json (`speech`).
class SpeechTraits {
  const SpeechTraits({
    required this.maxChunkSeconds,
    required this.maxConcurrentRequests,
    required this.maxUploadBytes,
    required this.voiceStrategy,
    this.maxVoicePeople,
    this.minReferenceMs,
    this.maxReferenceMs,
    required this.easeSecondsPerAudioSecond,
    required this.minEaseSeconds,
  });

  /// The longest piece of a recording one request takes: what the
  /// provider's `TranscriptionClient.maxChunkSeconds` reports.
  final int maxChunkSeconds;

  /// Requests the provider tolerates at once.
  final int maxConcurrentRequests;

  /// Largest request body the provider accepts.
  final int maxUploadBytes;

  /// How the people picked for a recording are sent.
  final VoiceStrategy voiceStrategy;

  /// How many people a transcription can be told about, or null for no limit.
  final int? maxVoicePeople;

  /// The shortest and longest voice reference sent with a request (OpenAI's
  /// `known_speaker_references[]`), or null when the provider takes none.
  final int? minReferenceMs;
  final int? maxReferenceMs;

  /// The pace of the eased progress while the provider works on a sent
  /// piece (`ProgressEase`): its time constant is this share of the piece's
  /// audio length, at least [minEaseSeconds]. Gemini, OpenAI and Meta take a
  /// good part of the audio's length; Deepgram answered a 39 s clip in about
  /// a second after the upload (QA 2026-11-21).
  final double easeSecondsPerAudioSecond;
  final double minEaseSeconds;
}

/// What a transcription job hands the speech client it gets from
/// `ProviderRegistry.speech`. Gemini reads the first four, the phone reads
/// [stop] and [phone]; the others ignore them.
class SpeechOptions {
  const SpeechOptions({this.parts = 1, this.stop, this.onRateLimitWait, this.turnBreaks = const [], this.phone});

  /// Parts the recording is sent in (1 for a single file).
  final int parts;

  /// The job's stop, asked before every request. Null: never.
  final TranscriptionStop? stop;

  /// True when a request starts waiting out a rate limit, false when it is
  /// answered or gives up.
  final void Function(bool waiting)? onRateLimitWait;

  /// Times (seconds) where a speaker turn always ends: the silences of a
  /// voice lead-in.
  final List<double> turnBreaks;

  /// What a job on the phone runs with (its models, settings, work folder),
  /// prepared by the caller since `ProviderRegistry.speech` can't wait for
  /// it. Required for the phone's model, ignored by the others.
  final PhoneSpeechSetup? phone;
}
