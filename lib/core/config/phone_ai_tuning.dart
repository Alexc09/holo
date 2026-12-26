// The tuning numbers of phone AI (1.1.8): the `phoneAi` block of
// assets/config/app.json (how to edit it: assets/config/README.md). The
// defaults come from S23 Ultra benchmarks of the phone models and of
// speaker detection; the voice-match numbers come from a CAM++
// calibration on real voices (voice_match.dart, 0 wrong names).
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

/// The tiered speaker merge: speakers under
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
/// holo gives it, the longest answer, the time estimate per recording for
/// Re-tag all, and [scriptTokenFactors]: how many times the usual estimate
/// (a quarter token per character) a character of each listed script
/// counts ("devanagari": 1.8), so a text in that script still fits the
/// model's window. Scripts not listed count as usual.
typedef PhoneLlm = ({
  int contextTokens,
  int inputTokens,
  int outputTokens,
  int retagSecondsPerRecording,
  Map<String, double> scriptTokenFactors,
});

/// Rough notes on the phone: part and overview sizes in tokens, points per
/// part (one per [secondsPerPoint] of audio, [minPoints] to [maxPoints]),
/// and the time estimate ([secondsPerPart] per part plus [extraSeconds]).
/// [overviewSpareTokens]: room the overview request keeps in the model's
/// window, beyond its answer, for the chat template and the token
/// estimate's error.
typedef PhoneRoughNotes = ({
  int partTokens,
  int partOutputTokens,
  int overviewInputTokens,
  int overviewOutputTokens,
  int overviewSpareTokens,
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

/// Naming saved people on a phone transcript: a speaker
/// is named when its best person's cosine is at least [acceptCosine], it
/// spoke at least [minSpeakerSeconds], and the best beats the second best
/// by [lookAlikeMargin] (else it is a look-alike of both).
typedef PhoneVoiceMatch = ({double acceptCosine, double lookAlikeMargin, double minSpeakerSeconds});

/// One slider of Settings › Local inference › Advanced, in the setting's
/// own unit (a share or seconds): its range and step, and the value each
/// live caption covers up to (the caption texts are in the app, in order).
typedef PhoneSliderRange = ({double min, double max, double step, List<double> captionsUpTo});

/// The four Advanced sliders (voice detection and speaker split).
typedef PhoneAdvancedSliders = ({
  PhoneSliderRange vadThreshold,
  PhoneSliderRange minSilenceSeconds,
  PhoneSliderRange minSpeechSeconds,
  PhoneSliderRange clusterThreshold,
});

/// The Advanced sliders on Settings › Local inference.
const PhoneAdvancedSliders defaultAdvancedSliders = (
  vadThreshold: (min: 0.3, max: 0.8, step: 0.1, captionsUpTo: [0.3, 0.4, 0.5, 0.6, 0.7, 0.8]),
  minSilenceSeconds: (min: 0.2, max: 1.5, step: 0.1, captionsUpTo: [0.3, 0.6, 1.0, 1.5]),
  minSpeechSeconds: (min: 0.1, max: 0.5, step: 0.05, captionsUpTo: [0.15, 0.3, 0.4, 0.5]),
  clusterThreshold: (min: 0.5, max: 0.9, step: 0.1, captionsUpTo: [0.5, 0.6, 0.7, 0.8, 0.9]),
);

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
    this.advancedSliders = defaultAdvancedSliders,
    this.iosMinFreeMemoryMB = 2048,
    this.besideStoppedRunMax = const Duration(minutes: 120),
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
  final PhoneAdvancedSliders advancedSliders;

  /// iPhone: a text model job starts only while iOS still lets holo use at
  /// least this much memory (os_proc_available_memory); past its limit iOS
  /// ends the app with no error to catch.
  final int iosMinFreeMemoryMB;

  /// A phone transcription starts beside a stopped one that hasn't ended yet
  /// only while the two recordings together are at most this long: each keeps
  /// its audio in memory (about 128 KB per second) for speaker detection.
  final Duration besideStoppedRunMax;
}

const _keys = {
  'minAndroidApi',
  'iosMinFreeMemoryMB',
  'autoThreadsMax',
  'besideStoppedRunMaxMinutes',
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
  'advancedSliders',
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
  final llm = r.object('llm')
    ..onlyKeys({'contextTokens', 'inputTokens', 'outputTokens', 'retagSecondsPerRecording', 'scriptTokenFactors'});
  final notes = r.object('roughNotes')
    ..onlyKeys({
      'partTokens',
      'partOutputTokens',
      'overviewInputTokens',
      'overviewOutputTokens',
      'overviewSpareTokens',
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
  final overviewOutputTokens = notes.whole('overviewOutputTokens', fallback: 160, min: 1);
  final overviewSpareTokens = notes.whole('overviewSpareTokens', fallback: 200);
  if (overviewOutputTokens + overviewSpareTokens >= contextTokens) {
    notes.report('${notes.where}: "overviewOutputTokens" + "overviewSpareTokens" must be under "contextTokens"');
  }

  final voiceDetection = (
    threshold: share(vad, 'threshold', 0.5),
    minSilenceSeconds: vad.number('minSilenceSeconds', fallback: 0.5, max: 10),
    minSpeechSeconds: vad.number('minSpeechSeconds', fallback: 0.25, max: 10),
    maxSpeechSeconds: vad.number('maxSpeechSeconds', fallback: 20, min: 1, max: 600),
  );
  final clusterThreshold = share(spk, 'clusterThreshold', 0.8);
  final sliders = r.has('advancedSliders') ? r.object('advancedSliders') : null;
  sliders?.onlyKeys({'vadThreshold', 'minSilenceSeconds', 'minSpeechSeconds', 'clusterThreshold'});
  PhoneSliderRange slider(String key, PhoneSliderRange fallback, double setting, String settingName) =>
      sliders == null ? fallback : _slider(sliders, key, fallback, setting, settingName);
  const d = defaultAdvancedSliders;

  return PhoneAiTuning(
    minAndroidApi: r.whole('minAndroidApi', fallback: 26, min: 24),
    autoThreadsMax: r.whole('autoThreadsMax', fallback: 4, min: 1),
    iosMinFreeMemoryMB: r.whole('iosMinFreeMemoryMB', fallback: 2048, min: 256),
    besideStoppedRunMax: Duration(minutes: r.whole('besideStoppedRunMaxMinutes', fallback: 120)),
    voiceDetection: voiceDetection,
    speakers: (
      clusterThreshold: clusterThreshold,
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
      scriptTokenFactors: _scriptTokenFactors(llm),
    ),
    roughNotes: (
      partTokens: notes.whole('partTokens', fallback: 2400, min: 1),
      partOutputTokens: notes.whole('partOutputTokens', fallback: 384, min: 1),
      overviewInputTokens: notes.whole('overviewInputTokens', fallback: 2800, min: 1),
      overviewOutputTokens: overviewOutputTokens,
      overviewSpareTokens: overviewSpareTokens,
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
    advancedSliders: (
      vadThreshold: slider('vadThreshold', d.vadThreshold, voiceDetection.threshold, 'voiceDetection.threshold'),
      minSilenceSeconds: slider(
          'minSilenceSeconds', d.minSilenceSeconds, voiceDetection.minSilenceSeconds, 'voiceDetection.minSilenceSeconds'),
      minSpeechSeconds: slider(
          'minSpeechSeconds', d.minSpeechSeconds, voiceDetection.minSpeechSeconds, 'voiceDetection.minSpeechSeconds'),
      clusterThreshold: slider('clusterThreshold', d.clusterThreshold, clusterThreshold, 'speakers.clusterThreshold'),
    ),
  );
}

/// One Advanced slider from [g]'s [key]. Anything that doesn't fit (min not
/// under max, a step that doesn't divide the range, the default [setting]
/// outside it, captions not rising inside it or not as many as the app's)
/// is reported and the whole slider falls back.
PhoneSliderRange _slider(ConfigReader g, String key, PhoneSliderRange fallback, double setting, String settingName) {
  if (!g.has(key)) return fallback;
  final s = g.object(key)..onlyKeys({'min', 'max', 'step', 'captionsUpTo'});
  final min = s.number('min', fallback: double.nan);
  final max = s.number('max', fallback: double.nan);
  final step = s.number('step', fallback: double.nan);
  final captions = s.numbers('captionsUpTo');
  if (min.isNaN || max.isNaN || step.isNaN || captions == null) return fallback;
  String? problem;
  final steps = (max - min) / step;
  if (!(min < max)) {
    problem = '"min" must be under "max"';
  } else if (!(step > 0) || (steps - steps.round()).abs() > _stepSlack) {
    problem = '"step" must be above 0 and divide "max" - "min"';
  } else if (setting < min - _stepSlack || setting > max + _stepSlack) {
    problem = 'the default $setting ($settingName) must be from "min" to "max"';
  } else if (captions.length != fallback.captionsUpTo.length) {
    problem = '"captionsUpTo" must have ${fallback.captionsUpTo.length} values, one per caption';
  } else if (captions.indexed.any((e) =>
      e.$2 < min - _stepSlack || e.$2 > max + _stepSlack || (e.$1 > 0 && e.$2 <= captions[e.$1 - 1]))) {
    problem = '"captionsUpTo" must rise from "min" to "max"';
  }
  if (problem != null) {
    g.report('${s.where}: $problem');
    return fallback;
  }
  return (min: min, max: max, step: step, captionsUpTo: List.unmodifiable(captions));
}

/// How far a slider's numbers may miss a whole step (rounding in the file).
const _stepSlack = 1e-6;

/// One set of stage shares; they must add up to 1.
/// `llm.scriptTokenFactors`: script name → factor, each at least 1; none
/// when absent.
Map<String, double> _scriptTokenFactors(ConfigReader llm) {
  if (!llm.has('scriptTokenFactors')) return const {};
  final g = llm.object('scriptTokenFactors');
  return {for (final k in g.keys) k: g.number(k, fallback: 1, min: 1)};
}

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
