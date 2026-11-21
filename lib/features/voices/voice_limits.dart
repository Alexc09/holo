import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/api/speech_traits.dart';
import 'package:holo/core/config/api_provider.dart';

export 'package:holo/core/api/speech_traits.dart' show VoiceStrategy, kOpenAiMaxVoicePeople;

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

const kVoiceRefMinMs = 2000;

/// The one place to switch a provider's strategy is its entry in
/// `ProviderRegistry.speechTraits` (a live trial may change Gemini or turn a
/// provider's voices off). Only for providers with speech models.
VoiceStrategy voiceStrategyFor(ApiProvider p) => ProviderRegistry.speechTraits(p).voiceStrategy;

/// How many people a transcription can be told about, or null for no limit.
int? maxVoicePeopleFor(ApiProvider p) => ProviderRegistry.speechTraits(p).maxVoicePeople;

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
