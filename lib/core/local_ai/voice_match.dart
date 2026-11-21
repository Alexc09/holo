import 'dart:math' as math;

import 'embedding_math.dart';

/// Names the speakers of a phone transcript from the voice profiles picked in
/// "Any known speakers?" (V2_PORT_PLAN.md §3), by comparing CAM++ voice
/// embeddings: no network, no cost. Pure Dart, no I/O and no Flutter (so
/// qa/voice-mech/phone/parity_check.dart runs it with `dart run`); the caller
/// passes [options] from app.json (`PhoneVoiceMatchOptions.fromTuning`).
///
/// Per speaker, in this order:
/// 1. Nobody picked → unnamed.
/// 2. No embedding (every turn too short to embed) → unnamed.
/// 3. Less than [PhoneVoiceMatchOptions.minSpeakerSeconds] of speech →
///    unnamed: a short speaker's one window can sound like anyone (calibration
///    2026-11-22: a 2.6 s speaker scored 0.60 against a woman he isn't).
/// 4. Score each picked person: cosine between the speaker's centroid and the
///    person's (each the normalized mean of normalized vectors, as the
///    engine's speaker centroids are). The best person below
///    [PhoneVoiceMatchOptions.acceptCosine] → unnamed, so a picked person who
///    isn't in the recording names nobody.
/// 5. Anyone else within [PhoneVoiceMatchOptions.lookAlikeMargin] of the best
///    → a look-alike holding them all: the speaker stays unnamed and the
///    transcript says they "sounded alike", like the cloud path's `vpx:`
///    labels (LeadInMapper, VoiceNameVote).
/// 6. Else the speaker is the best person.
///
/// A person may name several speakers (the phone often splits one voice in
/// two; same `vp:` label → one letter in VoiceLabelFinalizer), but a speaker
/// never takes two people.
///
/// The features side turns a verdict into the pipeline's `vp:` / `vpx:`
/// labels (core can't import VoiceLabels): `phoneVoiceLabel` in
/// features/voices/services/phone_voice_labels.dart.
Map<int, PhoneVoiceVerdict> matchVoices({
  required Map<int, PhoneSpeakerVoice> speakers,
  required List<PhonePersonVoice> people,
  required PhoneVoiceMatchOptions options,
}) {
  // A person whose clips gave no embedding can't be scored, so can't name anyone.
  final scorable = [
    for (final p in people)
      if (p.clipVectors.isNotEmpty) p,
  ];
  final personCentroids = {for (final p in scorable) p.profileId: centroidOf(p.clipVectors)};
  return {
    for (final MapEntry(key: speaker, value: voice) in speakers.entries)
      speaker: _verdict(voice, scorable, personCentroids, options),
  };
}

PhoneVoiceVerdict _verdict(
  PhoneSpeakerVoice voice,
  List<PhonePersonVoice> people,
  Map<String, List<double>> personCentroids,
  PhoneVoiceMatchOptions options,
) {
  if (people.isEmpty) return const PhoneVoiceUnnamed(PhoneVoiceUnnamedReason.nobodyPicked);
  if (voice.vectors.isEmpty) return const PhoneVoiceUnnamed(PhoneVoiceUnnamedReason.noVoice);

  final centroid = centroidOf(voice.vectors);
  final scores = {
    for (final p in people)
      p.profileId: (
        mean: cosine(centroid, personCentroids[p.profileId]!),
        bestClip: p.clipVectors.map((clip) => cosine(centroid, clip)).reduce(math.max),
      ),
  };
  if (voice.speechSeconds < options.minSpeakerSeconds) {
    return PhoneVoiceUnnamed(PhoneVoiceUnnamedReason.tooShort, scores: scores);
  }

  final ranked = scores.entries.toList()..sort((a, b) => b.value.mean.compareTo(a.value.mean));
  final best = ranked.first;
  if (best.value.mean < options.acceptCosine) {
    return PhoneVoiceUnnamed(PhoneVoiceUnnamedReason.noMatch, scores: scores);
  }
  final closeRivals = [
    for (final rival in ranked.skip(1))
      if (best.value.mean - rival.value.mean < options.lookAlikeMargin) rival.key,
  ];
  if (closeRivals.isNotEmpty) {
    return PhoneVoiceLookAlike(([best.key, ...closeRivals]..sort()), scores: scores);
  }
  return PhoneVoicePerson(best.key, scores: scores);
}

/// One speaker the phone's speaker detection found.
class PhoneSpeakerVoice {
  const PhoneSpeakerVoice({required this.vectors, required this.speechSeconds});

  /// CAM++ embeddings of the speaker's speech: one per embedded turn, or the
  /// single (time-weighted) centroid of speakers the merge joined. Their
  /// normalized mean is the speaker's voice.
  final List<List<double>> vectors;

  /// All of the speaker's speech in the recording, in seconds.
  final double speechSeconds;
}

/// A person picked in "Any known speakers?", with their clips' embeddings.
class PhonePersonVoice {
  const PhonePersonVoice({required this.profileId, required this.clipVectors});

  final String profileId;

  /// One CAM++ embedding per voice clip (the whole clip).
  final List<List<double>> clipVectors;
}

/// The matching numbers, from app.json `phoneAi.voiceMatch`
/// ([fromTuning]). Calibrated on 2026-11-22 with the phone's CAM++ model on
/// real voices (qa/voice-mech/phone/report.md, NOTES.md "On-phone voice
/// matching"): acceptCosine 0.62, lookAlikeMargin 0.10, minSpeakerSeconds 4
/// gave 0 wrong names on every case, including absent people and over-split
/// speakers.
class PhoneVoiceMatchOptions {
  const PhoneVoiceMatchOptions({
    required this.acceptCosine,
    required this.lookAlikeMargin,
    required this.minSpeakerSeconds,
  });

  /// From app.json `phoneAi.voiceMatch` (`appTuning.phoneAi.voiceMatch`, a
  /// `PhoneVoiceMatch`; spelled out so this file needs no Flutter import).
  PhoneVoiceMatchOptions.fromTuning(({double acceptCosine, double lookAlikeMargin, double minSpeakerSeconds}) tuning)
      : this(
          acceptCosine: tuning.acceptCosine,
          lookAlikeMargin: tuning.lookAlikeMargin,
          minSpeakerSeconds: tuning.minSpeakerSeconds,
        );

  /// The cosine the best person needs. The middle of the measured gap:
  /// different people reached 0.585 at most, the same person 0.659 or more
  /// (apart from two hard cases that stay unnamed, 0.45–0.59).
  final double acceptCosine;

  /// How far ahead of the next person the best one must be; closer means
  /// they sounded alike and the speaker isn't named.
  final double lookAlikeMargin;

  /// The speech a speaker needs before anyone is named after them.
  final double minSpeakerSeconds;
}

/// Cosine against one person: against their clips' centroid (what decides)
/// and their best single clip (logged, for calibration).
typedef PhoneVoiceScore = ({double mean, double bestClip});

/// What [matchVoices] decided for one speaker. [scores] (profile id → score)
/// are empty when no scoring was done (nobody picked, no voice).
sealed class PhoneVoiceVerdict {
  const PhoneVoiceVerdict({this.scores = const {}});

  final Map<String, PhoneVoiceScore> scores;
}

/// The speaker is this person.
final class PhoneVoicePerson extends PhoneVoiceVerdict {
  const PhoneVoicePerson(this.profileId, {super.scores});

  final String profileId;
}

/// The speaker sounded like all of [profileIds] (two or more, sorted), so
/// they aren't named.
final class PhoneVoiceLookAlike extends PhoneVoiceVerdict {
  const PhoneVoiceLookAlike(this.profileIds, {super.scores});

  final List<String> profileIds;
}

enum PhoneVoiceUnnamedReason { nobodyPicked, noVoice, tooShort, noMatch }

/// The speaker keeps their own label.
final class PhoneVoiceUnnamed extends PhoneVoiceVerdict {
  const PhoneVoiceUnnamed(this.reason, {super.scores});

  final PhoneVoiceUnnamedReason reason;
}
