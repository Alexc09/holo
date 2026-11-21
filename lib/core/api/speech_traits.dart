import 'package:holo/core/api/transcription_client.dart' show TranscriptionStop;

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
enum VoiceStrategy { leadIn, nativeReferences, namesFromGeneralModel }

/// OpenAI's `known_speaker_references[]` takes at most 4 people, one clip
/// each (its length limit is `VoiceReferencesClient.maxReferenceMs`).
const kOpenAiMaxVoicePeople = 4;

/// A speech provider's facts that are read without a client
/// (`ProviderRegistry.speechTraits`).
class SpeechTraits {
  const SpeechTraits({
    required this.maxChunkSeconds,
    required this.voiceStrategy,
    this.maxVoicePeople,
    this.easeSecondsPerAudioSecond = 0.6,
    this.minEaseSeconds = 20,
  });

  /// The longest piece of a recording one request takes: the same number the
  /// provider's `TranscriptionClient.maxChunkSeconds` reports.
  final int maxChunkSeconds;

  /// How the people picked for a recording are sent.
  final VoiceStrategy voiceStrategy;

  /// How many people a transcription can be told about, or null for no limit.
  final int? maxVoicePeople;

  /// The pace of the eased progress while the provider works on a sent
  /// piece (`ProgressEase`): its time constant is this share of the piece's
  /// audio length, at least [minEaseSeconds]. Gemini, OpenAI and Meta take a
  /// good part of the audio's length; Deepgram answered a 39 s clip in about
  /// a second after the upload (QA 2026-11-21).
  final double easeSecondsPerAudioSecond;
  final double minEaseSeconds;
}

/// What a transcription job hands the speech client it gets from
/// `ProviderRegistry.speech`. Only Gemini reads these today; the others
/// ignore them.
class SpeechOptions {
  const SpeechOptions({this.parts = 1, this.stop, this.onRateLimitWait, this.turnBreaks = const []});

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
}
