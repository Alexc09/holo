import 'package:holo/core/config/api_provider.dart';

/// Voice profiles: limits shared by the data layer, the add-a-clip flow and
/// the transcription pipeline.

/// 30 s of voice per person. Pauses between clips don't count.
const kVoiceMaxMs = 30000;

/// A clip shorter than this can't be saved.
const kVoiceMinClipMs = 2000;

/// Silence between two clips of the same person in the lead-in.
const kVoiceGapSameMs = 1000;

/// Silence between two people in the lead-in.
const kVoiceGapPeopleMs = 3000;

/// Silence between the last voice sample and the recording.
const kVoiceGapRecordingMs = 3000;

/// OpenAI's `known_speaker_references[]` takes at most 4 people, one clip
/// each (its length limit is `VoiceReferencesClient.maxReferenceMs`).
const kOpenAiMaxVoicePeople = 4;
const kVoiceRefMinMs = 2000;

/// How a provider is told who is who.
/// - [leadIn]: the people's clips are played in front of every piece of the
///   recording ([VoiceLeadIn]) and the labels the provider gives them are
///   mapped back ([LeadInMapper]).
/// - [nativeReferences]: the provider takes named voice clips itself.
/// - [namesFromGeneralModel] (Gemini): the speech model transcribes the
///   plain piece; a general model hears the people's clips plus the same
///   piece and names its speakers; each speech-model label takes the name
///   ≥80% of its words got there, and a label holding two people is split
///   line by line (`GeminiVoiceNamesClient`). Two requests per piece; the
///   speech model never hears the clips.
enum VoiceStrategy { leadIn, nativeReferences, namesFromGeneralModel }

/// The one place to switch a provider's strategy (a live trial may change
/// Gemini or turn a provider's voices off).
VoiceStrategy voiceStrategyFor(ApiProvider p) {
  switch (p) {
    case ApiProvider.openai:
      return VoiceStrategy.nativeReferences;
    // gemini-3.5-transcribe named people wrongly with a lead-in (live test
    // 2026-11-21: up to 31% of words wrong); it can't take text either.
    case ApiProvider.gemini:
      return VoiceStrategy.namesFromGeneralModel;
    case ApiProvider.meta:
      return VoiceStrategy.leadIn;
    case ApiProvider.deepgram:
      return VoiceStrategy.leadIn;
    // Text-only providers never transcribe; listed so the switch stays
    // exhaustive when a provider is added.
    case ApiProvider.anthropic:
    case ApiProvider.openrouter:
    case ApiProvider.bedrock:
    case ApiProvider.openaiCompatible:
      return VoiceStrategy.leadIn;
  }
}

/// How many people a transcription can be told about, or null for no limit.
int? maxVoicePeopleFor(ApiProvider p) => p == ApiProvider.openai ? kOpenAiMaxVoicePeople : null;

/// Chunk maths when a lead-in rides in front of every request. Mirrors
/// `TranscriptionService.transcribe`: one request when the recording is at
/// most chunk + [slackSeconds], else ceil(recording / chunk) pieces.
class VoiceChunking {
  static const slackSeconds = 30, minChunkSeconds = 60;

  /// Longest piece of the recording per request so that lead-in + piece
  /// (+ the single-request slack) stays within [providerMax]:
  /// `providerMax - ceil(lead) - 30`. Null when that is under 60 s (too many
  /// voices for this provider). No lead-in → [providerMax], today's rule.
  static int? effectiveMaxChunkSeconds(int providerMax, double leadInSec) {
    if (leadInSec <= 0) return providerMax;
    final e = providerMax - leadInSec.ceil() - slackSeconds;
    return e < minChunkSeconds ? null : e;
  }

  /// Requests a recording of [recordingSec] takes with this lead-in. When
  /// the lead-in doesn't fit ([effectiveMaxChunkSeconds] null) it is counted
  /// as sent without voices.
  static int requestCount(int recordingSec, int providerMax, double leadInSec) {
    final chunk = effectiveMaxChunkSeconds(providerMax, leadInSec) ?? providerMax;
    if (recordingSec <= chunk + slackSeconds) return 1;
    return (recordingSec / chunk).ceil();
  }

  /// Audio sent on top of the recording: one lead-in per request (0 when it
  /// doesn't fit).
  static double extraAudioSeconds(int recordingSec, int providerMax, double leadInSec) {
    if (leadInSec <= 0 || effectiveMaxChunkSeconds(providerMax, leadInSec) == null) return 0;
    return requestCount(recordingSec, providerMax, leadInSec) * leadInSec;
  }

  /// Length of the lead-in for these clips (ms, per person): each person's
  /// clips with [kVoiceGapSameMs] between them, [kVoiceGapPeopleMs] between
  /// people and [kVoiceGapRecordingMs] before the recording. People with no
  /// clips are left out; nobody → 0.
  static double leadInSecondsFor(List<List<int>> clipMsPerPerson) {
    var ms = 0;
    var people = 0;
    for (final clips in clipMsPerPerson) {
      final kept = clips.where((c) => c > 0).toList();
      if (kept.isEmpty) continue;
      if (people > 0) ms += kVoiceGapPeopleMs;
      ms += kept.fold(0, (a, b) => a + b) + (kept.length - 1) * kVoiceGapSameMs;
      people++;
    }
    if (people == 0) return 0;
    return (ms + kVoiceGapRecordingMs) / 1000;
  }
}
