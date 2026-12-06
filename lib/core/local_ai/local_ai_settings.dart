// The settings of AI on the phone (speech to text, speaker detection, the
// tags model), in one object, from holo v2. Saved as one JSON string in
// SharedPreferences (PrefKeys.localAiSettings), per phone (never exported:
// models are per phone). Edited in Settings › Local inference; the notifier
// lives in features/local_ai/providers (core can't hold UI state).
//
// The Advanced values a user never moved are left out of the saved JSON
// and read from appTuning.phoneAi (assets/config/app.json) each time, so a
// tuning change there reaches everyone who kept the defaults.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_tuning.dart';
import '../config/pref_keys.dart';

/// The speech-to-text model that runs on the phone. Each name is a
/// `speechModels` id in assets/config/phone_models.json (which pack it
/// needs, its menu line).
enum LocalAsrModel {
  /// X-ASR zh-en with punctuation (INT8): Mandarin, English and mixed. Default.
  xasr,

  /// SenseVoice-Small 2024-07-17 (INT8): also Japanese, Korean, Cantonese.
  senseVoice,
}

@immutable
class LocalAiSettings {
  const LocalAiSettings({
    this.threads = autoThreads,
    this.asrModel = LocalAsrModel.xasr,
    this.speakersOn = true,
    this._vadThreshold,
    this._minSilence,
    this._minSpeech,
    this._clusterThreshold,
    this._speakerShift,
    this.tagsOnGpu = false,
  });

  /// [threads] value for "Auto" ([resolveThreads]).
  static const autoThreads = 0;

  /// The speaker count the engine is given: always Auto (the clustering
  /// threshold decides; there is no Number of speakers setting).
  static const autoSpeakers = -1;

  /// Advanced's values out of the box, for "Reset to defaults".
  static const advancedDefaults = LocalAiSettings();

  /// Speaker detection speed "Fast" / "Thorough" ([speakerShift]).
  static double get speakerShiftFast => appTuning.phoneAi.speakers.shiftFast;
  static double get speakerShiftThorough => appTuning.phoneAi.speakers.shiftThorough;

  /// CPU threads for speech to text and speaker detection; [autoThreads] =
  /// min(`phoneAi.autoThreadsMax`, fast cores). Voice detection always uses 1.
  final int threads;
  final LocalAsrModel asrModel;

  /// Speaker detection (pyannote segmentation + CAM++), the saved choice.
  /// Off, or a speaker model not downloaded: one speaker.
  final bool speakersOn;

  final double? _vadThreshold;
  final double? _minSilence;
  final double? _minSpeech;
  final double? _clusterThreshold;
  final double? _speakerShift;

  /// Silero VAD: speech probability threshold.
  double get vadThreshold => _vadThreshold ?? appTuning.phoneAi.voiceDetection.threshold;

  /// Silero VAD: seconds of silence that end a speech piece.
  double get minSilence => _minSilence ?? appTuning.phoneAi.voiceDetection.minSilenceSeconds;

  /// Silero VAD: speech shorter than this (seconds) is ignored.
  double get minSpeech => _minSpeech ?? appTuning.phoneAi.voiceDetection.minSpeechSeconds;

  /// Speaker clustering threshold; larger = fewer speakers.
  double get clusterThreshold => _clusterThreshold ?? appTuning.phoneAi.speakers.clusterThreshold;

  /// pyannote window shift ratio ([speakerShiftFast]; [speakerShiftThorough]
  /// is ~5x slower).
  double get speakerShift => _speakerShift ?? speakerShiftFast;

  /// Tags, gists and phone summaries (the picked local text model) on the
  /// GPU (FP32) instead of the CPU. Only used when the phone's GPU can run
  /// it; off by default. Memory differs by model (phone_models.json `onCpu`
  /// / `onGpu`): LFM2.5 1.2B needs about twice the memory on the GPU (bench:
  /// 2.1 GB CPU, 4.1 GB GPU peak), Qwen3.5 0.8B (fine-tuned) less (S23
  /// Ultra in holo: about 4.6 GB CPU, 1.8 GB GPU, 3.8 GB briefly while
  /// loading).
  final bool tagsOnGpu;

  LocalAiSettings copyWith({
    int? threads,
    LocalAsrModel? asrModel,
    bool? speakersOn,
    double? vadThreshold,
    double? minSilence,
    double? minSpeech,
    double? clusterThreshold,
    double? speakerShift,
    bool? tagsOnGpu,
  }) =>
      LocalAiSettings(
        threads: threads ?? this.threads,
        asrModel: asrModel ?? this.asrModel,
        speakersOn: speakersOn ?? this.speakersOn,
        vadThreshold: vadThreshold ?? _vadThreshold,
        minSilence: minSilence ?? _minSilence,
        minSpeech: minSpeech ?? _minSpeech,
        clusterThreshold: clusterThreshold ?? _clusterThreshold,
        speakerShift: speakerShift ?? _speakerShift,
        tagsOnGpu: tagsOnGpu ?? this.tagsOnGpu,
      );

  /// What is saved: the Advanced values only when the user set them.
  Map<String, Object?> toJson() => {
        'threads': threads,
        'asrModel': asrModel.name,
        'speakersOn': speakersOn,
        if (_vadThreshold != null) 'vadThreshold': _vadThreshold,
        if (_minSilence != null) 'minSilence': _minSilence,
        if (_minSpeech != null) 'minSpeech': _minSpeech,
        if (_clusterThreshold != null) 'clusterThreshold': _clusterThreshold,
        if (_speakerShift != null) 'speakerShift': _speakerShift,
        'tagsOnGpu': tagsOnGpu,
      };

  /// Every value as it runs (defaults filled in), for comparing.
  Map<String, Object?> get _effective => {
        'threads': threads,
        'asrModel': asrModel.name,
        'speakersOn': speakersOn,
        'vadThreshold': vadThreshold,
        'minSilence': minSilence,
        'minSpeech': minSpeech,
        'clusterThreshold': clusterThreshold,
        'speakerShift': speakerShift,
        'tagsOnGpu': tagsOnGpu,
      };

  /// Missing or malformed values fall back to their defaults one by one.
  factory LocalAiSettings.fromJson(Map<String, Object?> j) {
    const d = LocalAiSettings();
    int whole(String k, int fallback) => j[k] is num ? (j[k] as num).toInt() : fallback;
    double? number(String k) => j[k] is num ? (j[k] as num).toDouble() : null;
    bool flag(String k, bool fallback) => j[k] is bool ? j[k] as bool : fallback;
    return LocalAiSettings(
      threads: whole('threads', d.threads),
      asrModel: LocalAsrModel.values.where((m) => m.name == j['asrModel']).firstOrNull ?? d.asrModel,
      speakersOn: flag('speakersOn', d.speakersOn),
      vadThreshold: number('vadThreshold'),
      minSilence: number('minSilence'),
      minSpeech: number('minSpeech'),
      clusterThreshold: number('clusterThreshold'),
      speakerShift: number('speakerShift'),
      tagsOnGpu: flag('tagsOnGpu', d.tagsOnGpu),
    );
  }

  /// The five Advanced values equal [advancedDefaults]'.
  bool get advancedAtDefaults => withAdvancedDefaults() == this;

  /// These settings with Advanced back at [advancedDefaults] (the rest kept).
  LocalAiSettings withAdvancedDefaults() => LocalAiSettings(
        threads: threads,
        asrModel: asrModel,
        speakersOn: speakersOn,
        tagsOnGpu: tagsOnGpu,
      );

  /// The saved settings; the defaults when none are saved or they can't be
  /// read.
  static Future<LocalAiSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(PrefKeys.localAiSettings);
    if (raw == null) return const LocalAiSettings();
    try {
      return LocalAiSettings.fromJson((jsonDecode(raw) as Map).cast<String, Object?>());
    } on FormatException catch (e) {
      debugPrint('[LocalAiSettings] saved settings unreadable, using the defaults: $e');
      return const LocalAiSettings();
    } on TypeError catch (e) {
      // Valid JSON that isn't an object.
      debugPrint('[LocalAiSettings] saved settings unreadable, using the defaults: $e');
      return const LocalAiSettings();
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PrefKeys.localAiSettings, jsonEncode(toJson()));
  }

  /// The thread count to run with: [threads] (at most the core count), or
  /// for Auto min(`phoneAi.autoThreadsMax`, fast cores) ([fastCoreCount]),
  /// counting all cores when the CPU frequencies can't be read. iPhone:
  /// the performance cores iOS reports ([iosPerformanceCores]; no /sys).
  Future<int> resolveThreads({String cpuRoot = cpuSysRoot, int? cores, bool? ios}) async {
    final all = math.max(1, cores ?? Platform.numberOfProcessors);
    if (threads > 0) return threads.clamp(1, all);
    final fast = (ios ?? Platform.isIOS)
        ? await iosPerformanceCores()
        : fastCoreCount(await readMaxFrequencies(cpuRoot, all));
    return math.min(appTuning.phoneAi.autoThreadsMax, fast ?? all);
  }

  @override
  bool operator ==(Object other) => other is LocalAiSettings && mapEquals(other._effective, _effective);

  @override
  int get hashCode => Object.hashAll(_effective.values);
}

/// Where Linux lists the CPU cores.
const cpuSysRoot = '/sys/devices/system/cpu';

/// `cpuinfo_max_freq` (kHz) of each core (`cpu0` up to [cores] − 1);
/// unreadable cores are left out.
Future<List<int>> readMaxFrequencies(String cpuRoot, int cores) async {
  final out = <int>[];
  for (var c = 0; c < cores; c++) {
    try {
      final v = int.tryParse((await File('$cpuRoot/cpu$c/cpufreq/cpuinfo_max_freq').readAsString()).trim());
      if (v != null && v > 0) out.add(v);
    } on FileSystemException {
      // A core whose frequency can't be read is left out (offline, or not exposed).
    }
  }
  return out;
}

/// Cores outside the slowest cluster (cores grouped by their max
/// frequency); every core when they all share one frequency. Null when
/// nothing could be read.
int? fastCoreCount(List<int> maxFrequencies) {
  if (maxFrequencies.isEmpty) return null;
  final slowest = maxFrequencies.reduce(math.min);
  final fast = maxFrequencies.where((f) => f > slowest).length;
  return fast == 0 ? maxFrequencies.length : fast;
}

/// This phone's cores: all of them, and those outside the slowest cluster
/// ([fastCoreCount]; all of them when the frequencies can't be read).
/// iPhone: the performance cores iOS reports ([iosPerformanceCores]).
Future<({int cores, int fast})> localCpuCores({String cpuRoot = cpuSysRoot, int? cores, bool? ios}) async {
  final all = math.max(1, cores ?? Platform.numberOfProcessors);
  final fast = (ios ?? Platform.isIOS)
      ? await iosPerformanceCores()
      : fastCoreCount(await readMaxFrequencies(cpuRoot, all));
  return (cores: all, fast: math.min(fast ?? all, all));
}

/// iPhone: the performance cores (sysctl hw.perflevel0.logicalcpu) from
/// ios/Runner/LocalLlm.swift on the "holo/local_llm" channel; null when it
/// can't say. iOS has no /sys/devices/system/cpu to read.
Future<int?> iosPerformanceCores() async {
  try {
    final n = await const MethodChannel('holo/local_llm').invokeMethod<int>('performanceCores');
    return n != null && n > 0 ? n : null;
  } on PlatformException catch (e) {
    debugPrint('[LocalAi] performance cores unreadable: $e');
  } on MissingPluginException catch (e) {
    debugPrint('[LocalAi] performance cores unreadable: $e');
  }
  return null;
}
