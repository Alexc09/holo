// Pins the links, emails and tuning numbers that move to
// assets/config/app.json, as the Dart code gives them today: the AI report
// address and length cut, the About page's FFmpeg notice, the output token
// caps, the recording qualities, the free-space thresholds, jobs at once,
// how long removed voice clips and share copies are kept, and the
// transcription retry backoff (seen through the waits a failing request
// asks for). Written on the old Dart values before they moved, so the file
// must give exactly the same answers. The FFmpeg licence entry is pinned by
// ffmpeg_licence_pin_test; caps seen only in a request body by
// text_golden_requests_test (Bedrock's 4096, chat's 512), and the voice clip
// encoding (24 kHz, AAC 64k) by r8_ffmpeg_commands_test.
//
// Regenerate (only for an intended change of a tuning value):
// UPDATE_GOLDENS=1 flutter test test/app_tuning_golden_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/app_tuning.dart' show appTuning;
import 'package:holo/core/config/phone_ai_tuning.dart';
import 'package:holo/core/services/ai_report.dart';
import 'package:holo/core/services/device_storage.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/widgets/recorder_format.dart';
import 'package:holo/features/settings/screens/about_page.dart' show ffmpegNotice;
import 'package:holo/features/transcription/services/audio_share.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';
import 'package:holo/features/voices/services/voice_clip_store.dart';
import 'package:path/path.dart' as p;

import 'support/platform_mocks.dart';

const _golden = 'test/fixtures/app_tuning_golden.json';

String _ms(Duration d) => '${d.inMilliseconds} ms';

/// Fails with [failures] retryable errors (each with [retryAfter] when
/// given), then answers.
class _FlakyClient implements TranscriptionClient {
  _FlakyClient(this.failures, {this.retryAfter});
  final int failures;
  final Duration? retryAfter;
  var calls = 0;

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    calls++;
    if (calls <= failures) {
      throw TranscriptionException('busy', statusCode: 503, isRetryable: true, retryAfter: retryAfter);
    }
    return TranscriptionResult(fullText: '', segments: const []);
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  @override
  int get maxChunkSeconds => 600;

  @override
  int get maxConcurrentRequests => 1;

  @override
  int get maxUploadBytes => 1 << 30;
}

/// A stop that never stops and records each wait instead of sleeping.
class _RecordingStop extends TranscriptionStop {
  final waits = <Duration>[];

  @override
  Future<void> sleep(Duration duration) async => waits.add(duration);
}

/// What the transcription retry does when a request keeps failing: how many
/// requests it sends and the wait before each retry.
Future<Map<String, Object?>> _retry(File audio, int failures, {Duration? retryAfter}) async {
  final client = _FlakyClient(failures, retryAfter: retryAfter);
  final stop = _RecordingStop();
  String outcome;
  try {
    await TranscriptionService().transcribe(audio.path, client, durationMs: 1000, stop: stop);
    outcome = 'answered';
  } on TranscriptionException catch (e) {
    outcome = 'gave up: ${e.message}';
  }
  return {'requests': client.calls, 'waits': [for (final w in stop.waits) _ms(w)], 'outcome': outcome};
}

/// Which share copies [sweepShareCaches] keeps, by age.
Future<Map<String, Object?>> _shareSweep(Directory cache) async {
  final copies = Directory(p.join(cache.path, 'share_plus'))..createSync(recursive: true);
  final now = DateTime.now();
  final ages = {'5 min': 5, '59 min': 59, '61 min': 61, '3 h': 180};
  for (final MapEntry(key: name, value: minutes) in ages.entries) {
    File(p.join(copies.path, name))
      ..writeAsStringSync('x')
      ..setLastModifiedSync(now.subtract(Duration(minutes: minutes)));
  }
  await sweepShareCaches();
  return {for (final name in ages.keys) name: File(p.join(copies.path, name)).existsSync() ? 'kept' : 'deleted'};
}

Future<String> _capture(Directory cache) async {
  final audio = File(p.join(cache.path, 'one.m4a'))..writeAsBytesSync(List.filled(64, 1));
  final data = <String, Object?>{
    'aiReport': {
      'email': aiReportEmail,
      'maxChars': aiReportMaxChars,
      'truncate': {
        for (final n in [0, 3999, 4000, 4001, 9000]) '$n': truncateForReport('a' * n).length,
        'cut line': truncateForReport('b' * 4010).substring(4000),
      },
    },
    'ffmpegNotice': ffmpegNotice,
    'outputTokenCaps': {
      'anthropicMaxTokens': AnthropicClient.maxTokens,
      'anthropicStreamMaxTokens': AnthropicClient.streamMaxTokens,
      'openAiCompatibleTestMaxTokens': OpenAICompatibleClient.testMaxTokens,
    },
    'recordingQualities': {
      for (final q in RecordingQuality.values)
        q.id: {
          'numChannels': q.numChannels,
          'bitRate': q.bitRate,
          'encoder': q.config.encoder.name,
          'sampleRate': q.config.sampleRate,
          'configChannels': q.config.numChannels,
          'configBitRate': q.config.bitRate,
        },
      'fallback': RecordingQuality.fallback.id,
      'fromId unknown': RecordingQuality.fromId('nope').id,
    },
    'storage': {
      'lowStorageThresholdBytes': DeviceStorage.lowStorageThresholdBytes,
      'recorderBlockBelowBytes': recorderBlockBelowBytes,
      'recorderLowStorageBytes': recorderLowStorageBytes,
      'verdicts': {
        for (final b in [
          null,
          0,
          199999999,
          200000000,
          200000001,
          1999999999,
          2000000000,
          2000000001,
          64000000000,
        ])
          '$b': {
            'recorder': recorderStorageVerdict(b).name,
            if (b != null) 'deviceIsLow': DeviceStorage.isLow(b),
          },
      },
    },
    'jobs': {'maxConcurrentJobs': BackgroundTranscriptionManager.maxConcurrentJobs},
    'kept': {
      'voiceClipTrash': _ms(VoiceClipStore.trashKeep),
      'shareCopies': await _shareSweep(cache),
    },
    'transcriptionRetry': {
      'fails once': await _retry(audio, 1),
      'fails 3 times': await _retry(audio, 3),
      'always fails': await _retry(audio, 99),
      'Retry-After 7 s': await _retry(audio, 2, retryAfter: const Duration(seconds: 7)),
    },
    'phoneAi': _phoneAi(appTuning.phoneAi),
    'askAcrossRecordings': {
      'maxPicks': LibraryAsk.maxPicks,
      'readAllUnderTokens': LibraryAsk.readAllUnderTokens,
      'maxCitations': LibraryAsk.maxCitations,
    },
  };
  return const JsonEncoder.withIndent('  ').convert(data);
}

/// Every phone AI number as the code reads it (app.json `phoneAi`).
Map<String, Object?> _phoneAi(PhoneAiTuning t) {
  Map<String, Object?> stages(PhoneProgressStages s) =>
      {'decode': s.decode, 'voiceDetection': s.voiceDetection, 'speech': s.speech, 'speakers': s.speakers};
  final v = t.voiceDetection, k = t.speakers, m = t.speakerMerge, w = t.embeddingWindows;
  final l = t.llm, n = t.roughNotes, d = t.downloads;
  return {
    'minAndroidApi': t.minAndroidApi,
    'autoThreadsMax': t.autoThreadsMax,
    'besideStoppedRunMaxMinutes': t.besideStoppedRunMax.inMinutes,
    'voiceDetection': {
      'threshold': v.threshold,
      'minSilenceSeconds': v.minSilenceSeconds,
      'minSpeechSeconds': v.minSpeechSeconds,
      'maxSpeechSeconds': v.maxSpeechSeconds,
    },
    'speakers': {
      'clusterThreshold': k.clusterThreshold,
      'shiftFast': k.shiftFast,
      'shiftThorough': k.shiftThorough,
      'minDurationOnSeconds': k.minDurationOnSeconds,
      'minDurationOffSeconds': k.minDurationOffSeconds,
      'pieceDominance': k.pieceDominance,
    },
    'speakerMerge': {
      'tinySeconds': m.tinySeconds,
      'tinyShare': m.tinyShare,
      'smallShare': m.smallShare,
      'smallCosine': m.smallCosine,
      'bigCosine': m.bigCosine,
    },
    'embeddingWindows': {'maxTurns': w.maxTurns, 'minSeconds': w.minSeconds, 'maxSeconds': w.maxSeconds},
    'progressWithSpeakers': stages(t.progressWithSpeakers),
    'progressWithoutSpeakers': stages(t.progressWithoutSpeakers),
    'llm': {
      'contextTokens': l.contextTokens,
      'inputTokens': l.inputTokens,
      'outputTokens': l.outputTokens,
      'retagSecondsPerRecording': l.retagSecondsPerRecording,
    },
    'roughNotes': {
      'partTokens': n.partTokens,
      'partOutputTokens': n.partOutputTokens,
      'overviewInputTokens': n.overviewInputTokens,
      'overviewOutputTokens': n.overviewOutputTokens,
      'overviewSpareTokens': n.overviewSpareTokens,
      'secondsPerPoint': n.secondsPerPoint,
      'minPoints': n.minPoints,
      'maxPoints': n.maxPoints,
      'secondsPerPart': n.secondsPerPart,
      'extraSeconds': n.extraSeconds,
    },
    'downloads': {
      'idleTimeout': _ms(d.idleTimeout),
      'spareBytes': d.spareBytes,
      'quietRetries': d.quietRetries,
      'retryFirstDelay': _ms(d.retryFirstDelay),
    },
    'languageCheck': {
      'minCommonEnglishShare': t.languageCheck.minCommonEnglishShare,
      'cjkShare': t.languageCheck.cjkShare,
    },
    'voiceMatch': {
      'acceptCosine': t.voiceMatch.acceptCosine,
      'lookAlikeMargin': t.voiceMatch.lookAlikeMargin,
      'minSpeakerSeconds': t.voiceMatch.minSpeakerSeconds,
    },
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('links, emails and tuning numbers match the golden', () async {
    mockStorage();
    final (root, _, cache) = await mockAppDirs('holo_tuning_');
    addTearDown(() => root.deleteSync(recursive: true));
    final now = await _capture(cache);
    final file = File(_golden);
    if (Platform.environment['UPDATE_GOLDENS'] == '1') file.writeAsStringSync('$now\n');
    expect(now, file.readAsStringSync().trimRight());
  });
}
