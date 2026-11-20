import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/features/voices/services/voice_lead_in.dart';
import 'package:holo/features/voices/voice_limits.dart';

void main() {
  // 3 people: 2 clips (8.4 s, 5.6 s), 1 clip (10 s), 3 clips (10 s each).
  // 8.4+1+5.6 = 15 · +3 · 10 · +3 · 10+1+10+1+10 = 32 · +3 trailing = 66 s.
  final clips = [
    [8400, 5600],
    [10000],
    [10000, 10000, 10000],
  ];

  test('leadInSecondsFor: clips + 1 s / 3 s gaps + trailing 3 s', () {
    expect(VoiceChunking.leadInSecondsFor(clips), 66.0);
    // Same as the plan the WAV is built from.
    final plan = LeadInPlan.compute([
      for (var i = 0; i < clips.length; i++) (profileId: 'p$i', clipSamples: [for (final ms in clips[i]) ms * 24]),
    ]);
    expect(plan.seconds, 66.0);
    expect(VoiceChunking.leadInSecondsFor([[2000]]), 5.0);
    expect(VoiceChunking.leadInSecondsFor([[], [2000]]), 5.0);
    expect(VoiceChunking.leadInSecondsFor([]), 0.0);
  });

  test('effective chunk = provider max − ceil(lead) − 30', () {
    expect(VoiceChunking.effectiveMaxChunkSeconds(1200, 41.2), 1200 - 42 - 30); // Gemini
    expect(VoiceChunking.effectiveMaxChunkSeconds(540, 63), 540 - 63 - 30); // Meta
    expect(VoiceChunking.effectiveMaxChunkSeconds(1800, 63), 1800 - 63 - 30); // Deepgram
    expect(VoiceChunking.effectiveMaxChunkSeconds(1200, 0), 1200); // no voices: today's rule
  });

  test('under 60 s left for the recording → null', () {
    expect(VoiceChunking.effectiveMaxChunkSeconds(540, 450), 60);
    expect(VoiceChunking.effectiveMaxChunkSeconds(540, 450.5), isNull);
  });

  test('request count and extra seconds', () {
    // Gemini, 1 h, 41.2 s lead-in: chunk 1128 → 4 requests (3 without voices).
    expect(VoiceChunking.requestCount(3600, 1200, 0), 3);
    expect(VoiceChunking.requestCount(3600, 1200, 41.2), 4);
    expect(VoiceChunking.extraAudioSeconds(3600, 1200, 41.2), closeTo(4 * 41.2, 1e-9));

    // Single request up to chunk + 30: 1128 + 30 = 1158.
    expect(VoiceChunking.requestCount(1158, 1200, 41.2), 1);
    expect(VoiceChunking.requestCount(1159, 1200, 41.2), 2);

    // Meta 540, 63 s lead-in: chunk 447; 20 min → ceil(1200/447) = 3.
    expect(VoiceChunking.requestCount(1200, 540, 63), 3);
    expect(VoiceChunking.extraAudioSeconds(1200, 540, 63), 189.0);

    // Deepgram 1800, 63 s: chunk 1707; 1 h → 3.
    expect(VoiceChunking.requestCount(3600, 1800, 63), 3);
    expect(VoiceChunking.extraAudioSeconds(600, 1800, 63), 63.0);

    // Lead-in that doesn't fit is not sent.
    expect(VoiceChunking.extraAudioSeconds(3600, 540, 500), 0);
    expect(VoiceChunking.requestCount(3600, 540, 500), 7);
  });

  test('strategy per provider', () {
    expect(voiceStrategyFor(ApiProvider.openai), VoiceStrategy.nativeReferences);
    expect(voiceStrategyFor(ApiProvider.gemini), VoiceStrategy.namesFromGeneralModel);
    for (final p in [ApiProvider.meta, ApiProvider.deepgram]) {
      expect(voiceStrategyFor(p), VoiceStrategy.leadIn);
    }
    expect(maxVoicePeopleFor(ApiProvider.openai), 4);
    expect(maxVoicePeopleFor(ApiProvider.gemini), isNull);
  });
}
