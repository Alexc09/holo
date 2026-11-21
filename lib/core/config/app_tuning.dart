// The links, emails and tuning numbers in assets/config/app.json (how to edit
// it: assets/config/README.md). The code reads them through [appTuning];
// this file only parses and checks the file.

import 'package:flutter/foundation.dart' show debugPrint, immutable;

import 'config_file.dart';
import 'config_reader.dart';
import 'phone_ai_tuning.dart';

export 'phone_ai_tuning.dart' show PhoneAiTuning;

const appAsset = 'assets/config/app.json';

/// Every file this part reads at startup (see lib/config_files.dart).
final List<ConfigFile> appTuningConfigFiles = [(asset: appAsset, read: readAppTuning)];

/// The links the code names; each is also a `{{name}}` in the FFmpeg texts,
/// and `{{nameBare}}` gives it without `https://`.
const appLinkNames = ['aiReportEmail', 'ffmpegHome', 'ffmpegKitWrapper', 'ffmpegKitSource', 'ffmpegSource'];

/// A recording's channels and AAC bitrate (bits per second).
typedef AudioFormat = ({int channels, int bitRate});

/// The estimate shown before a chat question is asked.
typedef ChatQuestionEstimate = ({int charsPerToken, int promptOverheadTokens, int answerTokens});

@immutable
class AppTuning {
  const AppTuning({
    required this.links,
    required this.ffmpegAboutNotice,
    required this.ffmpegLicence,
    required this.aiReportMaxChars,
    required this.anthropicMaxTokens,
    required this.anthropicStreamMaxTokens,
    required this.bedrockMaxTokens,
    required this.openAiCompatibleTestMaxTokens,
    required this.chatQuestionEstimate,
    required this.recordingSampleRateHz,
    required this.recordingQualities,
    required this.voiceTake,
    required this.blockRecordingBelowBytes,
    required this.lowStorageBytes,
    required this.transcriptionJobsAtOnce,
    required this.transcriptionRetryMaxAttempts,
    required this.transcriptionRetryFirstDelay,
    required this.singleRequestSlackSeconds,
    required this.minVoiceChunkSeconds,
    required this.voiceClipTrashKept,
    required this.shareCopiesKept,
    required this.voiceNameShare,
    required this.voiceMinSpeakerConfidence,
    required this.voicePreviewLengthMs,
    required this.voicePreviewTailMs,
    required this.phoneAi,
  });

  /// [appLinkNames] → address (or email).
  final Map<String, String> links;

  /// The About page's line and the licence page's FFmpeg entry, links filled in.
  final String ffmpegAboutNotice;
  final String ffmpegLicence;

  final int aiReportMaxChars;
  final int anthropicMaxTokens;
  final int anthropicStreamMaxTokens;
  final int bedrockMaxTokens;

  /// The reply length of a custom OpenAI-compatible model's "Test connection".
  final int openAiCompatibleTestMaxTokens;
  final ChatQuestionEstimate chatQuestionEstimate;

  final int recordingSampleRateHz;

  /// By `RecordingQuality.id`.
  final Map<String, AudioFormat> recordingQualities;

  /// A voice clip recorded in the add-a-clip flow.
  final AudioFormat voiceTake;

  /// Free space below this blocks a new recording.
  final int blockRecordingBelowBytes;

  /// Free space at or below this is "low" (decimal, like Android's storage screen).
  final int lowStorageBytes;

  final int transcriptionJobsAtOnce;
  final int transcriptionRetryMaxAttempts;
  final Duration transcriptionRetryFirstDelay;

  /// A recording up to the provider's longest piece plus this is sent in one request.
  final int singleRequestSlackSeconds;

  /// A voice lead-in that leaves pieces shorter than this doesn't fit.
  final int minVoiceChunkSeconds;

  final Duration voiceClipTrashKept;
  final Duration shareCopiesKept;
  final double voiceNameShare;
  final double voiceMinSpeakerConfidence;
  final int voicePreviewLengthMs;
  final int voicePreviewTailMs;

  /// Phone AI's numbers (phone_ai_tuning.dart).
  final PhoneAiTuning phoneAi;

  String link(String name) => links[name] ?? '';
}

AppTuning _tuning = parseAppTuning('{}');

/// The values as last read by [readAppTuning] (safe values until then).
AppTuning get appTuning => _tuning;

/// Reads [json] into [appTuning]. A file that can't be read at all (not a
/// JSON object, or any other failure) keeps the values as they were, so a
/// broken edit can't stop holo from starting.
void readAppTuning(String json) {
  try {
    _tuning = parseAppTuning(json, problem: (p) => debugPrint('App: $p'));
  } catch (e) {
    debugPrint('App: $appAsset could not be read: $e');
  }
}

/// Turns app JSON into values. [problem] hears each entry that had to fall
/// back: an unknown key, a wrong type, a value out of range, a non-https
/// link, an unknown `{{placeholder}}`. Throws only a [FormatException] when
/// [json] is not a JSON object.
AppTuning parseAppTuning(String json, {void Function(String problem)? problem}) {
  final root = ConfigReader.root(json, 'app.json', problem ?? (_) {});
  root.onlyKeys({
    'links',
    'ffmpeg',
    'aiReport',
    'outputTokenCaps',
    'chatQuestionEstimate',
    'recording',
    'storage',
    'transcription',
    'keptMinutes',
    'voiceMatching',
    'voicePreview',
    'phoneAi',
  });

  final l = root.object('links')..onlyKeys(appLinkNames.toSet());
  final links = {
    for (final name in appLinkNames)
      name: name == 'aiReportEmail' ? _email(l, name) : l.url(name, fallback: ''),
  };
  final ffmpeg = root.object('ffmpeg')..onlyKeys({'aboutNotice', 'licence'});
  String filled(String key) => _fill(ffmpeg, key, links);

  final report = root.object('aiReport')..onlyKeys({'maxChars'});
  final caps = root.object('outputTokenCaps')..onlyKeys({'anthropic', 'anthropicStream', 'bedrock', 'openaiCompatibleTest'});
  final estimate = root.object('chatQuestionEstimate')..onlyKeys({'charsPerToken', 'promptOverheadTokens', 'answerTokens'});

  final rec = root.object('recording')..onlyKeys({'sampleRateHz', 'qualities', 'voiceTake'});
  AudioFormat format(ConfigReader f) {
    f.onlyKeys({'channels', 'bitRate'});
    return (channels: f.whole('channels', fallback: 1, min: 1), bitRate: f.whole('bitRate', fallback: 64000, min: 8000));
  }

  final qualities = rec.object('qualities');
  final storage = root.object('storage')..onlyKeys({'blockRecordingBelowMB', 'lowAtOrBelowGB'});
  final job = root.object('transcription')
    ..onlyKeys({'jobsAtOnce', 'retryMaxAttempts', 'retryFirstDelaySeconds', 'singleRequestSlackSeconds', 'minVoiceChunkSeconds'});
  final kept = root.object('keptMinutes')..onlyKeys({'voiceClipTrash', 'shareCopies'});
  final matching = root.object('voiceMatching')..onlyKeys({'nameShare', 'minSpeakerConfidence'});
  final preview = root.object('voicePreview')..onlyKeys({'lengthMs', 'tailMs'});

  return AppTuning(
    links: Map.unmodifiable(links),
    ffmpegAboutNotice: filled('aboutNotice'),
    ffmpegLicence: filled('licence'),
    aiReportMaxChars: report.whole('maxChars', fallback: 4000, min: 100),
    anthropicMaxTokens: caps.whole('anthropic', fallback: 4096, min: 1),
    anthropicStreamMaxTokens: caps.whole('anthropicStream', fallback: 4096, min: 1),
    bedrockMaxTokens: caps.whole('bedrock', fallback: 4096, min: 1),
    openAiCompatibleTestMaxTokens: caps.whole('openaiCompatibleTest', fallback: 16, min: 1),
    chatQuestionEstimate: (
      charsPerToken: estimate.whole('charsPerToken', fallback: 4, min: 1),
      promptOverheadTokens: estimate.whole('promptOverheadTokens', fallback: 0),
      answerTokens: estimate.whole('answerTokens', fallback: 0),
    ),
    recordingSampleRateHz: rec.whole('sampleRateHz', fallback: 44100, min: 8000),
    recordingQualities: Map.unmodifiable({
      for (final id in qualities.keys) id: format(qualities.object(id)),
    }),
    voiceTake: format(rec.object('voiceTake')),
    blockRecordingBelowBytes: storage.whole('blockRecordingBelowMB', fallback: 200) * 1000 * 1000,
    lowStorageBytes: storage.whole('lowAtOrBelowGB', fallback: 2) * 1000 * 1000 * 1000,
    transcriptionJobsAtOnce: job.whole('jobsAtOnce', fallback: 1, min: 1),
    transcriptionRetryMaxAttempts: job.whole('retryMaxAttempts', fallback: 1, min: 1),
    transcriptionRetryFirstDelay: job.seconds('retryFirstDelaySeconds', fallback: const Duration(seconds: 5)),
    singleRequestSlackSeconds: job.whole('singleRequestSlackSeconds', fallback: 0),
    minVoiceChunkSeconds: job.whole('minVoiceChunkSeconds', fallback: 60, min: 1),
    voiceClipTrashKept: Duration(minutes: kept.whole('voiceClipTrash', fallback: 60)),
    shareCopiesKept: Duration(minutes: kept.whole('shareCopies', fallback: 60)),
    voiceNameShare: matching.number('nameShare', fallback: 0.8, max: 1),
    voiceMinSpeakerConfidence: matching.number('minSpeakerConfidence', fallback: 0.7, max: 1),
    voicePreviewLengthMs: preview.whole('lengthMs', fallback: 5000, min: 500),
    voicePreviewTailMs: preview.whole('tailMs', fallback: 500),
    phoneAi: parsePhoneAiTuning(root.object('phoneAi')),
  );
}

String _email(ConfigReader l, String name) {
  final v = l.text(name, fallback: '');
  if (v.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) {
    l.report('${l.where}: "$name" must be an email address, not "$v"');
    return '';
  }
  return v;
}

/// The text at [key] with each `{{link}}` (or `{{linkBare}}`, without
/// `https://`) filled in from [links].
String _fill(ConfigReader r, String key, Map<String, String> links) {
  final values = {
    for (final e in links.entries) ...{e.key: e.value, '${e.key}Bare': e.value.replaceFirst('https://', '')},
  };
  return r.text(key, fallback: '').replaceAllMapped(RegExp(r'\{\{(\w+)\}\}'), (m) {
    final v = values[m[1]];
    if (v == null) r.report('${r.where}: unknown placeholder "${m[0]}" in "$key"');
    return v ?? '';
  });
}
