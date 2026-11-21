import 'dart:math' as math;

import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/features/transcription/services/speaker_linker.dart';

import 'voice_labels.dart';
import 'voice_lead_in.dart';

/// Turns a provider's reply for lead-in + piece into the piece's own
/// transcript, with known people's labels swapped for [VoiceLabels].
///
/// 1. Each label adds up the seconds its segments overlap each person's
///    clips (any segment, wherever its middle is; gaps don't count).
/// 2. A label with at least [nameShare] of its overlap seconds on one person
///    becomes `vp:<id>` (several labels for the same person all do, so a
///    voice split in two is joined again). A label below that becomes
///    `vpx:<ids>` with everyone it overlapped (they sounded alike). A label
///    that overlaps no clip is kept. A short slip into someone else's clip
///    no longer costs a person their name, and a segment running over
///    several clips of one person still counts for them (live test,
///    qa/voice-mech, 2026-11-21).
/// 2b. A label the provider itself doubts over the clips stays as it is
///    (unnamed): the mean speaker confidence of its segments, weighted by
///    their overlap seconds with the clips, below [minSpeakerConfidence].
///    Only providers that give one (Deepgram); the rest are never gated.
///    Deepgram joins the clips of a picked person who isn't in the recording
///    to someone who is when that person is the only one picked, so the
///    overlap vote alone named the wrong voice (qa, 2026-11-21: clip words
///    of such joins 0.07–0.65, right matches 0.77–1.0).
/// 3. A segment whose middle is before [LeadInPlan.seconds] is lead-in and
///    always dropped; kept segments move back by the lead-in (clamped at 0).
/// 4. fullText is rebuilt from the kept segments, so clip speech is gone.
/// 5. A person whose clips got no label is simply not matched.
class LeadInMapper {
  /// Share of a label's overlap seconds one person needs for the label to
  /// be named after them (app.json `voiceMatching`).
  static double get nameShare => appTuning.voiceNameShare;

  /// Overlap-weighted mean speaker confidence over the clips a label needs
  /// to be named (see 2b).
  static double get minSpeakerConfidence => appTuning.voiceMinSpeakerConfidence;

  static TranscriptionResult apply(TranscriptionResult raw, LeadInPlan plan) {
    final overlap = <String, Map<String, double>>{}; // label → profile id → seconds
    final confSum = <String, double>{}, confSeconds = <String, double>{}; // over the clips
    final kept = <TranscriptionSegment>[];
    for (final s in raw.segments) {
      if ((s.start + s.end) / 2 >= plan.seconds) kept.add(s);
      if (!SpeakerLinker.isSpeakerLabel(s.speaker)) continue;
      for (final span in plan.spans) {
        final o = math.min(s.end, span.end) - math.max(s.start, span.start);
        if (o <= 0) continue;
        final byPerson = overlap.putIfAbsent(s.speaker, () => {});
        byPerson[span.profileId] = (byPerson[span.profileId] ?? 0) + o;
        final c = s.speakerConfidence;
        if (c != null) {
          confSum[s.speaker] = (confSum[s.speaker] ?? 0) + c * o;
          confSeconds[s.speaker] = (confSeconds[s.speaker] ?? 0) + o;
        }
      }
    }

    final relabels = <String, String>{};
    overlap.forEach((label, byPerson) {
      final total = byPerson.values.fold(0.0, (a, b) => a + b);
      final top = byPerson.entries.reduce((a, b) => b.value > a.value ? b : a);
      if (top.value < nameShare * total) {
        relabels[label] = VoiceLabels.lookAlike(byPerson.keys);
        return;
      }
      final seconds = confSeconds[label] ?? 0;
      if (seconds > 0 && confSum[label]! / seconds < minSpeakerConfidence) return;
      relabels[label] = VoiceLabels.person(top.key);
    });

    double shift(double t) {
      final v = t - plan.seconds;
      return v < 0 ? 0 : v;
    }

    final segments = [
      for (final s in kept)
        TranscriptionSegment(speaker: relabels[s.speaker] ?? s.speaker, start: shift(s.start), end: shift(s.end), text: s.text),
    ];
    return TranscriptionResult(
      fullText: GeminiClient.joinTokens(segments.map((s) => s.text.trim())),
      segments: segments,
      speakerLinks: raw.speakerLinks,
      linkInputTokens: raw.linkInputTokens,
      linkOutputTokens: raw.linkOutputTokens,
    );
  }
}
