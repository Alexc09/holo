// The tuning numbers of phone AI (1.1.8): the `phoneAi` block of
// assets/config/app.json (how to edit it: assets/config/README.md). The
// defaults are holo v2's, from the S23 Ultra bench (holo-bench
// docs/benchmarks) and RESEARCH_DIARIZATION.md §9; the voice-match numbers
// come from P2a's CAM++ calibration (voice_match.dart, 0 wrong names).
// app_tuning.dart reads the block through [parsePhoneAiTuning]; this file
// only parses and checks it.

import 'package:flutter/foundation.dart' show immutable;

import 'config_reader.dart';

/// Silero VAD: speech probability [threshold]; a speech piece ends after
/// [minSilenceSeconds] of silence; speech shorter than [minSpeechSeconds]
/// is ignored; a piece is cut at [maxSpeechSeconds].
typedef PhoneVoiceDetection = ({
  double threshold,
  double minSilenceSeconds,
  double minSpeechSeconds,
  double maxSpeechSeconds,
});

/// Speaker detection (pyannote segmentation + CAM++): the clustering
/// threshold (larger = fewer speakers), the window shift for "Fast" and
/// "Thorough", the segmentation's shortest turn and gap, and the share of a
/// piece one speaker needs to own it.
typedef PhoneSpeakers = ({
  double clusterThreshold,
  double shiftFast,
  double shiftThorough,
  double minDurationOnSeconds,
  double minDurationOffSeconds,
  double pieceDominance,
});

/// The tiered speaker merge (RESEARCH_DIARIZATION §9.7): speakers under
/// max([tinySeconds], [tinyShare] × all speech) fold into their nearest;
/// two speakers merge at [bigCosine], or at [smallCosine] when the smaller
/// has under [smallShare] of all speech.
typedef PhoneSpeakerMerge = ({
  double tinySeconds,
  double tinyShare,
  double smallShare,
  double smallCosine,
  double bigCosine,
});

/// Which turns a speaker's voiceprint is taken from: its [maxTurns]
/// longest turns between [minSeconds] and [maxSeconds].
typedef PhoneEmbeddingWindows = ({int maxTurns, double minSeconds, double maxSeconds});

/// The share of the progress bar each stage of a phone transcription takes.
typedef PhoneProgressStages = ({double decode, double voiceDetection, double speech, double speakers});

/// The on-phone language model (LiteRT-LM): its context, the most input
/// holo gives it, the longest answer, and the time estimate per recording
/// for Re-tag all.
typedef PhoneLlm = ({int contextTokens, int inputTokens, int outputTokens, int retagSecondsPerRecording});

/// Rough notes on the phone: part and overview sizes in tokens, points per
/// part (one per [secondsPerPoint] of audio, [minPoints] to [maxPoints]),
/// and the time estimate ([secondsPerPart] per part plus [extraSeconds]).
typedef PhoneRoughNotes = ({
  int partTokens,
  int partOutputTokens,
  int overviewInputTokens,
  int overviewOutputTokens,
  int secondsPerPoint,
  int minPoints,
  int maxPoints,
  int secondsPerPart,
  int extraSeconds,
});

/// Model downloads: a connection silent for [idleTimeout] is dropped; the
/// free-space check keeps [spareBytes] over the model's size; a dropped
/// download is retried [quietRetries] times without telling the user,
/// waiting [retryFirstDelay] (doubling) between tries, then shows the error.
typedef PhoneDownloads = ({Duration idleTimeout, int spareBytes, int quietRetries, Duration retryFirstDelay});

/// The language check after a phone transcription: a transcript with under
/// [minCommonEnglishShare] common English words (and under [cjkShare] CJK
/// characters) is likely a language the phone's model doesn't know.
typedef PhoneLanguageCheck = ({double minCommonEnglishShare, double cjkShare});

/// Naming saved people on a phone transcript (V2_PORT_PLAN §3): a speaker
/// is named when its best person's cosine is at least [acceptCosine], it
/// spoke at least [minSpeakerSeconds], and the best beats the second best
/// by [lookAlikeMargin] (else it is a look-alike of both).
typedef PhoneVoiceMatch = ({double acceptCosine, double lookAlikeMargin, double minSpeakerSeconds});

@immutable
class PhoneAiTuning {
  const PhoneAiTuning({
    required this.minAndroidApi,
    required this.autoThreadsMax,
    required this.voiceDetection,
    required this.speakers,
    required this.speakerMerge,
    required this.embeddingWindows,
    required this.progressWithSpeakers,
    required this.progressWithoutSpeakers,
    required this.llm,
    required this.roughNotes,
    required this.downloads,
    required this.languageCheck,
    required this.voiceMatch,
  });

  /// Phone AI is offered from this Android API level on (LiteRT-LM's native
  /// library is built for API 26; holo itself still runs from API 24).
  final int minAndroidApi;

  /// "Auto" CPU threads: the phone's fast cores, at most this many.
  final int autoThreadsMax;

  final PhoneVoiceDetection voiceDetection;
  final PhoneSpeakers speakers;
  final PhoneSpeakerMerge speakerMerge;
  final PhoneEmbeddingWindows embeddingWindows;
  final PhoneProgressStages progressWithSpeakers;
  final PhoneProgressStages progressWithoutSpeakers;
  final PhoneLlm llm;
  final PhoneRoughNotes roughNotes;
  final PhoneDownloads downloads;
  final PhoneLanguageCheck languageCheck;
  final PhoneVoiceMatch voiceMatch;
}

const _keys = {
  'minAndroidApi',
  'autoThreadsMax',
  'voiceDetection',
  'speakers',
  'speakerMerge',
  'embeddingWindows',
  'progressStages',
  'llm',
  'roughNotes',
  'downloads',
  'languageCheck',
  'voiceMatch',
};

/// The `phoneAi` block in [r]; each bad or missing value is reported and
/// replaced by holo v2's own.
PhoneAiTuning parsePhoneAiTuning(ConfigReader r) {
  r.onlyKeys(_keys);
  double share(ConfigReader g, String key, double fallback) => g.number(key, fallback: fallback, max: 1);

  final vad = r.object('voiceDetection')
    ..onlyKeys({'threshold', 'minSilenceSeconds', 'minSpeechSeconds', 'maxSpeechSeconds'});
  final spk = r.object('speakers')
    ..onlyKeys({
      'clusterThreshold',
      'shiftFast',
      'shiftThorough',
      'minDurationOnSeconds',
      'minDurationOffSeconds',
      'pieceDominance',
    });
  final merge = r.object('speakerMerge')..onlyKeys({'tinySeconds', 'tinyShare', 'smallShare', 'smallCosine', 'bigCosine'});
  final windows = r.object('embeddingWindows')..onlyKeys({'maxTurns', 'minSeconds', 'maxSeconds'});
  final stages = r.object('progressStages')..onlyKeys({'withSpeakers', 'withoutSpeakers'});
  final llm = r.object('llm')..onlyKeys({'contextTokens', 'inputTokens', 'outputTokens', 'retagSecondsPerRecording'});
  final notes = r.object('roughNotes')
    ..onlyKeys({
      'partTokens',
      'partOutputTokens',
      'overviewInputTokens',
      'overviewOutputTokens',
      'secondsPerPoint',
      'minPoints',
      'maxPoints',
      'secondsPerPart',
      'extraSeconds',
    });
  final dl = r.object('downloads')..onlyKeys({'idleTimeoutSeconds', 'spareMB', 'quietRetries', 'retryFirstDelaySeconds'});
  final lang = r.object('languageCheck')..onlyKeys({'minCommonEnglishShare', 'cjkShare'});
  final match = r.object('voiceMatch')..onlyKeys({'acceptCosine', 'lookAlikeMargin', 'minSpeakerSeconds'});

  final minPoints = notes.whole('minPoints', fallback: 1, min: 1);
  final maxPoints = notes.whole('maxPoints', fallback: 10, min: 1);
  if (maxPoints < minPoints) notes.report('${notes.where}: "maxPoints" must be at least "minPoints"');
  final contextTokens = llm.whole('contextTokens', fallback: 4096, min: 256);
  final inputTokens = llm.whole('inputTokens', fallback: 3000, min: 1);
  final outputTokens = llm.whole('outputTokens', fallback: 160, min: 1);
  if (inputTokens + outputTokens > contextTokens) {
    llm.report('${llm.where}: "inputTokens" + "outputTokens" must fit in "contextTokens"');
  }

  return PhoneAiTuning(
    minAndroidApi: r.whole('minAndroidApi', fallback: 26, min: 24),
    autoThreadsMax: r.whole('autoThreadsMax', fallback: 4, min: 1),
    voiceDetection: (
      threshold: share(vad, 'threshold', 0.5),
      minSilenceSeconds: vad.number('minSilenceSeconds', fallback: 0.5, max: 10),
      minSpeechSeconds: vad.number('minSpeechSeconds', fallback: 0.25, max: 10),
      maxSpeechSeconds: vad.number('maxSpeechSeconds', fallback: 20, min: 1, max: 600),
    ),
    speakers: (
      clusterThreshold: share(spk, 'clusterThreshold', 0.8),
      shiftFast: share(spk, 'shiftFast', 0.5),
      shiftThorough: share(spk, 'shiftThorough', 0.1),
      minDurationOnSeconds: spk.number('minDurationOnSeconds', fallback: 0.3, max: 10),
      minDurationOffSeconds: spk.number('minDurationOffSeconds', fallback: 0.5, max: 10),
      pieceDominance: share(spk, 'pieceDominance', 0.9),
    ),
    speakerMerge: (
      tinySeconds: merge.number('tinySeconds', fallback: 3, max: 600),
      tinyShare: share(merge, 'tinyShare', 0.005),
      smallShare: share(merge, 'smallShare', 0.05),
      smallCosine: share(merge, 'smallCosine', 0.6),
      bigCosine: share(merge, 'bigCosine', 0.8),
    ),
    embeddingWindows: (
      maxTurns: windows.whole('maxTurns', fallback: 8, min: 1),
      minSeconds: windows.number('minSeconds', fallback: 1, max: 60),
      maxSeconds: windows.number('maxSeconds', fallback: 8, max: 60),
    ),
    progressWithSpeakers: _stages(
      stages.object('withSpeakers'),
      (decode: 0.03, voiceDetection: 0.07, speech: 0.40, speakers: 0.50),
    ),
    progressWithoutSpeakers: _stages(
      stages.object('withoutSpeakers'),
      (decode: 0.06, voiceDetection: 0.14, speech: 0.80, speakers: 0.0),
    ),
    llm: (
      contextTokens: contextTokens,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      retagSecondsPerRecording: llm.whole('retagSecondsPerRecording', fallback: 30, min: 1),
    ),
    roughNotes: (
      partTokens: notes.whole('partTokens', fallback: 2400, min: 1),
      partOutputTokens: notes.whole('partOutputTokens', fallback: 384, min: 1),
      overviewInputTokens: notes.whole('overviewInputTokens', fallback: 2800, min: 1),
      overviewOutputTokens: notes.whole('overviewOutputTokens', fallback: 160, min: 1),
      secondsPerPoint: notes.whole('secondsPerPoint', fallback: 45, min: 1),
      minPoints: minPoints,
      maxPoints: maxPoints,
      secondsPerPart: notes.whole('secondsPerPart', fallback: 30, min: 1),
      extraSeconds: notes.whole('extraSeconds', fallback: 15),
    ),
    downloads: (
      idleTimeout: dl.seconds('idleTimeoutSeconds', fallback: const Duration(seconds: 30)),
      spareBytes: dl.whole('spareMB', fallback: 100) * 1000 * 1000,
      quietRetries: dl.whole('quietRetries', fallback: 3),
      retryFirstDelay: dl.seconds('retryFirstDelaySeconds', fallback: const Duration(seconds: 5)),
    ),
    languageCheck: (
      minCommonEnglishShare: share(lang, 'minCommonEnglishShare', 0.6),
      cjkShare: share(lang, 'cjkShare', 0.2),
    ),
    voiceMatch: (
      acceptCosine: share(match, 'acceptCosine', 0.62),
      lookAlikeMargin: share(match, 'lookAlikeMargin', 0.1),
      minSpeakerSeconds: match.number('minSpeakerSeconds', fallback: 4, max: 600),
    ),
  );
}

/// One set of stage shares; they must add up to 1.
PhoneProgressStages _stages(ConfigReader g, PhoneProgressStages fallback) {
  g.onlyKeys({'decode', 'voiceDetection', 'speech', 'speakers'});
  final read = (
    decode: g.number('decode', fallback: fallback.decode, max: 1),
    voiceDetection: g.number('voiceDetection', fallback: fallback.voiceDetection, max: 1),
    speech: g.number('speech', fallback: fallback.speech, max: 1),
    speakers: g.number('speakers', fallback: fallback.speakers, max: 1),
  );
  final total = read.decode + read.voiceDetection + read.speech + read.speakers;
  if ((total - 1).abs() > _shareSlack) {
    g.report('${g.where}: the shares must add up to 1, not $total');
    return fallback;
  }
  return read;
}

/// How far a set of stage shares may miss 1 (rounding in the file).
const _shareSlack = 0.001;
