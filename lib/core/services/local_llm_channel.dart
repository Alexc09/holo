// The language model on the phone (LFM2.5 1.2B Instruct, for tags, gists
// and rough notes) over the "holo/local_llm" channel
// (android/app/src/main/kotlin/.../LocalLlm.kt, LiteRT-LM 0.19.1). From holo
// v2. Text requests reach it through PhoneText (core/api/providers), which
// ProviderRegistry.text picks for the phone's text models.
//
// - One prompt per job, on a fresh engine (LiteRT-LM #3165: LFM carries
//   state between conversations on one engine), one on-device job at a time
//   ([PhoneJobLane]).
// - CPU with LocalAiSettings' threads, or the GPU (FP32) when picked and the
//   phone's GPU can run it; a GPU that fails falls back to the CPU and is
//   remembered by the native side for that model file only
//   (GpuInfo.failedModels), and [LocalLlm.gpuFallbacks]
//   tells the app.
// - The model reads at most `phoneAi.llm.contextTokens` (4,096), so callers
//   cut long texts with [localExcerpt].
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../config/app_text.dart';
import '../config/app_tuning.dart';
import '../config/phone_model_facts.dart';
import '../local_ai/local_ai_settings.dart';
import '../local_ai/local_model_store.dart';
import '../local_ai/phone_speech_runs.dart';

bool _cjk(int r) =>
    (r >= 0x3040 && r <= 0x30FF) ||
    (r >= 0x3400 && r <= 0x4DBF) ||
    (r >= 0x4E00 && r <= 0x9FFF) ||
    (r >= 0xAC00 && r <= 0xD7AF) ||
    (r >= 0xF900 && r <= 0xFAFF) ||
    (r >= 0xFF00 && r <= 0xFFEF) ||
    (r >= 0x3000 && r <= 0x303F) ||
    (r >= 0x20000 && r <= 0x2FFFF);

/// Other characters per token in [localTokenEstimate].
const _charsPerToken = 4;

/// One token in the estimate's units: a Chinese, Japanese or Korean
/// character is [_unitsPerToken], another character [_unitsPerToken] /
/// [_charsPerToken] times its script's factor (1 for scripts not listed).
const _unitsPerToken = 400;
const _otherUnits = _unitsPerToken ~/ _charsPerToken;

/// The scripts `phoneAi.llm.scriptTokenFactors` may name, by Unicode block:
/// Qwen's tokenizer spends more tokens per character on them than on Latin
/// text (R14, measured on the Qwen3.5 tokenizer).
const _factorScripts = <String, List<(int, int)>>{
  'greek': [(0x0370, 0x03FF), (0x1F00, 0x1FFF)],
  'cyrillic': [(0x0400, 0x052F)],
  'armenian': [(0x0530, 0x058F)],
  'hebrew': [(0x0590, 0x05FF)],
  'arabic': [(0x0600, 0x06FF), (0x0750, 0x077F), (0x08A0, 0x08FF), (0xFB50, 0xFDFF), (0xFE70, 0xFEFF)],
  'devanagari': [(0x0900, 0x097F)],
  'bengali': [(0x0980, 0x09FF)],
  'gurmukhi': [(0x0A00, 0x0A7F)],
  'gujarati': [(0x0A80, 0x0AFF)],
  'tamil': [(0x0B80, 0x0BFF)],
  'telugu': [(0x0C00, 0x0C7F)],
  'kannada': [(0x0C80, 0x0CFF)],
  'malayalam': [(0x0D00, 0x0D7F)],
  'sinhala': [(0x0D80, 0x0DFF)],
  'thai': [(0x0E00, 0x0E7F)],
  'lao': [(0x0E80, 0x0EFF)],
  'myanmar': [(0x1000, 0x109F)],
  'georgian': [(0x10A0, 0x10FF)],
  'ethiopic': [(0x1200, 0x137F)],
  'khmer': [(0x1780, 0x17FF)],
};

/// Estimate units of each character that is not Chinese, Japanese or
/// Korean, for [factors] (script → factor; default
/// `phoneAi.llm.scriptTokenFactors`).
int Function(int rune) _otherUnitsOf(Map<String, double>? factors) {
  final f = factors ?? appTuning.phoneAi.llm.scriptTokenFactors;
  if (f.isEmpty) return (_) => _otherUnits;
  final ranges = <(int, int, int)>[
    for (final MapEntry(key: name, value: factor) in f.entries)
      for (final (a, b) in _factorScripts[name] ?? const <(int, int)>[]) (a, b, (_otherUnits * factor).round()),
  ];
  return (r) {
    if (r < 0x0370) return _otherUnits;
    for (final (a, b, units) in ranges) {
      if (r >= a && r <= b) return units;
    }
    return _otherUnits;
  };
}

/// Rough token count, the bench's: one per Chinese, Japanese or Korean
/// character, one per four other characters, times the script's factor
/// for the scripts [factors] lists (default
/// `phoneAi.llm.scriptTokenFactors`; Latin, Chinese, Japanese and Korean
/// text always counts the bench's way).
int localTokenEstimate(String s, {Map<String, double>? factors}) {
  final other = _otherUnitsOf(factors);
  var cjk = 0, units = 0;
  for (final r in s.runes) {
    if (_cjk(r)) {
      cjk++;
    } else {
      units += other(r);
    }
  }
  return cjk + _tokens(units);
}

/// Whole tokens for [units] of non-CJK text (rounded up).
int _tokens(int units) => (units + _unitsPerToken - 1) ~/ _unitsPerToken;

/// [text] when it fits in [maxTokens] (default `phoneAi.llm.inputTokens`,
/// ~15 min of talk), else its first whole lines that do (a first line longer
/// than that is cut at the budget). A text that fits comes back unchanged,
/// so cutting twice gives the same text.
String localExcerpt(String text, {int? maxTokens, Map<String, double>? factors}) {
  final budget = maxTokens ?? appTuning.phoneAi.llm.inputTokens;
  if (localTokenEstimate(text, factors: factors) <= budget) return text;
  final unitsOf = _otherUnitsOf(factors);
  // Running counts, so the estimate of the joined lines is exact.
  final out = <String>[];
  var cjk = 0, units = 0;
  for (final line in text.split('\n')) {
    var c = cjk, u = units + (out.isEmpty ? 0 : _otherUnits);
    for (final r in line.runes) {
      if (_cjk(r)) {
        c++;
      } else {
        u += unitsOf(r);
      }
    }
    if (c + _tokens(u) > budget) {
      if (out.isEmpty) out.add(_cutAtBudget(line, budget, unitsOf));
      break;
    }
    out.add(line);
    (cjk, units) = (c, u);
  }
  return out.join('\n');
}

/// The start of [line] that fits in [budget] tokens.
String _cutAtBudget(String line, int budget, int Function(int rune) unitsOf) {
  final runes = <int>[];
  var units = 0;
  for (final r in line.runes) {
    units += _cjk(r) ? _unitsPerToken : unitsOf(r);
    if (units > budget * _unitsPerToken) break;
    runes.add(r);
  }
  return String.fromCharCodes(runes);
}

/// Whether this phone's GPU can run the model, and what the phone is.
@immutable
class GpuInfo {
  const GpuInfo({
    required this.available,
    this.reason,
    this.renderer,
    this.openClVersion,
    this.socModel,
    this.socName,
    this.cpuCores,
    this.fastCores,
    this.failedModels = const {},
  });

  /// The native check's answer: OpenCL loads, not an old Mali / Tensor GPU,
  /// and no earlier GPU load failed or crashed.
  final bool available;

  /// Null when [available]; else [noOpenCl], [oldGpu], 'failed' or
  /// 'crashed'.
  final String? reason;

  static const noOpenCl = 'noOpenCl';
  static const oldGpu = 'oldGpu';

  /// iPhone (LocalLlm.swift): the GPU isn't offered until it is tested on a
  /// real iPhone. Not a failure: nothing moves to the CPU or says so.
  static const iphoneNotTested = 'iphoneNotTested';

  /// The GPU's name ("Adreno 740", "Mali-G715"), or null when unreadable.
  final String? renderer;

  /// "OpenCL 3.0", or null (not readable yet).
  final String? openClVersion;

  /// Build.SOC_MODEL ("SM8550"; Android 12+), or null.
  final String? socModel;

  /// The chip's name ("Snapdragon 8 Gen 2", from phone_models.json
  /// `socNames`), else [socModel].
  final String? socName;
  final int? cpuCores;
  final int? fastCores;

  /// Model file → 'failed' / 'crashed': the local text models whose own GPU
  /// run failed here. They run on the CPU; the others keep the GPU.
  final Map<String, String> failedModels;

  /// The GPU can run the model file [file] (null: any model).
  bool canRun(String? file) => available && (file == null || !failedModels.containsKey(file));

  static const none = GpuInfo(available: false, reason: noOpenCl);

  /// An earlier GPU load failed here (so the CPU is used instead).
  bool get failedBefore =>
      reason != null && reason != noOpenCl && reason != oldGpu && reason != iphoneNotTested;

  /// iPhone: the GPU isn't offered yet ([iphoneNotTested]).
  bool get notOnIphoneYet => reason == iphoneNotTested;

  /// No GPU holo can use at all (no OpenCL): "No GPU found on this phone".
  bool get noGpu => reason == noOpenCl;

  GpuInfo copyWith({bool? available, String? reason, bool clearReason = false, Map<String, String>? failedModels}) =>
      GpuInfo(
        available: available ?? this.available,
        reason: clearReason ? null : (reason ?? this.reason),
        renderer: renderer,
        openClVersion: openClVersion,
        socModel: socModel,
        socName: socName,
        cpuCores: cpuCores,
        fastCores: fastCores,
        failedModels: failedModels ?? this.failedModels,
      );

  Map<String, Object?> toJson() => {
        'available': available,
        'reason': reason,
        'renderer': renderer,
        'openClVersion': openClVersion,
        'socModel': socModel,
        'socName': socName,
        'cpuCores': cpuCores,
        'fastCores': fastCores,
        if (failedModels.isNotEmpty) 'failedModels': failedModels,
      };

  /// The native map ([LocalLlmEngine.gpuStatus]) or a saved [toJson].
  factory GpuInfo.fromJson(Map<String, Object?> m) {
    String? text(String k) => m[k] is String && (m[k] as String).trim().isNotEmpty ? (m[k] as String).trim() : null;
    int? whole(String k) => m[k] is num ? (m[k] as num).toInt() : null;
    final soc = text('socModel');
    return GpuInfo(
      available: m['available'] == true,
      reason: text('reason'),
      renderer: cleanGpuName(text('renderer')),
      openClVersion: text('openClVersion'),
      socModel: soc,
      socName: text('socName') ?? phoneModelFacts.socName(soc),
      cpuCores: whole('cpuCores'),
      fastCores: whole('fastCores'),
      failedModels: {
        if (m['failedModels'] case final Map<Object?, Object?> f)
          for (final MapEntry(:key, :value) in f.entries)
            if (key is String && key.isNotEmpty) key: value is String && value.isNotEmpty ? value : 'failed',
      },
    );
  }

  /// [toJson] without the nested map, which [mapEquals] compares by identity.
  Map<String, Object?> get _flat => toJson()..remove('failedModels');

  @override
  bool operator ==(Object other) =>
      other is GpuInfo && mapEquals(other._flat, _flat) && mapEquals(other.failedModels, failedModels);

  @override
  int get hashCode => Object.hash(
      Object.hashAll(_flat.values),
      Object.hashAllUnordered([for (final e in failedModels.entries) Object.hash(e.key, e.value)]));
}

/// "Adreno (TM) 740" → "Adreno 740"; null stays null.
String? cleanGpuName(String? raw) {
  if (raw == null) return null;
  final s = raw.replaceAll(RegExp(r'\((TM|R)\)', caseSensitive: false), '').replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.isEmpty ? null : s;
}

/// The native side, faked in tests.
abstract class LocalLlmEngine {
  /// One prompt on a fresh engine; see LocalLlm.kt `generate`.
  Future<Map<String, Object?>> generate(Map<String, Object?> args);

  /// Throws when it can't answer, so a failed check is never saved.
  Future<GpuInfo> gpuStatus();

  /// Ends generate call [callId] (its reply comes back as {cancelled: true}),
  /// also when it hasn't reached the native side yet.
  Future<void> cancel(int callId);

  /// Detect again: lifts a "crashed" GPU verdict on the native side (a real
  /// "failed" one stays). The next GPU job's marker catches a real crash.
  Future<void> clearCrash();
}

// iPhone (2026-12-02): ios/Runner/LocalLlm.swift answers the same channel.
bool _isAndroid() => (defaultTargetPlatform == TargetPlatform.android && !kIsWeb) || (!kIsWeb && Platform.isIOS);

/// [LocalLlmEngine] over the "holo/local_llm" channel. Off Android and
/// iPhone it answers "not available": generate and gpuStatus throw, the rest do
/// nothing.
class ChannelLocalLlmEngine implements LocalLlmEngine {
  const ChannelLocalLlmEngine({this.isAndroid = _isAndroid});

  static const channel = MethodChannel('holo/local_llm');

  /// Tests that mock [channel] say true.
  final bool Function() isAndroid;

  @override
  Future<Map<String, Object?>> generate(Map<String, Object?> args) async {
    if (!isAndroid()) throw const LocalLlmException(LocalLlmException.notAvailableMessage);
    return (await channel.invokeMapMethod<String, Object?>('generate', args)) ?? const {};
  }

  @override
  Future<GpuInfo> gpuStatus() async {
    if (!isAndroid()) throw StateError('No GPU check off Android');
    final m = await channel.invokeMapMethod<String, Object?>('gpuStatus');
    if (m == null) throw StateError('No GPU check reply');
    return GpuInfo.fromJson(m);
  }

  @override
  Future<void> cancel(int callId) => _tell('cancel', {'callId': callId});

  @override
  Future<void> clearCrash() => _tell('clearCrash');

  Future<void> _tell(String method, [Map<String, Object?>? args]) async {
    if (!isAndroid()) return;
    try {
      await channel.invokeMethod<void>(method, args);
    } on MissingPluginException catch (e) {
      // Not attached (a background engine): nothing is running there to tell.
      debugPrint('[LocalLlm] $method not delivered: $e');
    } on PlatformException catch (e) {
      // Nothing to cancel or clear; the caller doesn't wait on an answer.
      debugPrint('[LocalLlm] $method failed: $e');
    }
  }
}

/// iPhone: the name of the local model whose job the last run never finished
/// (a crash, iOS ending holo for memory, or a swipe-away: iOS can't tell
/// which), once; null when every job finished or the channel can't answer.
/// [take] is LocalLlm.swift's takeStoppedJob (the model's file name); tests
/// pass their own.
Future<String?> takeStoppedLocalJob({Future<String?> Function()? take}) async {
  final String? file;
  try {
    file = (await (take ?? _takeStoppedJob)())?.trim();
  } on Exception catch (e) {
    // Not attached or no answer: nothing to say.
    debugPrint('[LocalLlm] takeStoppedJob failed: $e');
    return null;
  }
  if (file == null || file.isEmpty) return null;
  return phoneModelFacts.packWithFile(file)?.name ?? 'the local model';
}

Future<String?> _takeStoppedJob() => ChannelLocalLlmEngine.channel.invokeMethod<String>('takeStoppedJob');

/// Deletes the XNNPack weight caches of the local model file [fileName]
/// (`<file>_<mtime s>_<size>.xnnpack_cache` in the app cache dir; Qwen's is
/// about 760 MB). The native side runs it after the job in progress, so a
/// cache in use never goes. Off Android and iPhone, or not attached: nothing.
Future<void> dropLocalModelCaches(String fileName) async {
  if (!_isAndroid()) return;
  try {
    await ChannelLocalLlmEngine.channel.invokeMethod<int>('dropCaches', {'file': fileName});
  } on MissingPluginException catch (e) {
    // Not attached (a background engine): the next job start drops stale ones.
    debugPrint('[LocalLlm] dropCaches not delivered: $e');
  } on PlatformException catch (e) {
    // Left on disk; Android may clear the cache dir itself when space runs low.
    debugPrint('[LocalLlm] dropCaches failed: $e');
  }
}

/// A language-model failure on the phone, worded for a toast or the Tags
/// page.
class LocalLlmException implements Exception {
  const LocalLlmException(this.message, {this.notDownloaded = false, this.detail});
  final String message;

  /// The model isn't on the phone (offer the Download).
  final bool notDownloaded;
  final String? detail;

  static const notDownloadedMessage = 'Download the tags model first, in Settings › Local inference.';
  static const failedMessage = 'The tags model couldn’t run on this phone. Try again.';
  static const notAvailableMessage = 'The tags model only runs on an Android phone.';

  @override
  String toString() => 'LocalLlmException: $message${detail == null ? '' : ' ($detail)'}';
}

/// The call was ended by a cancel ([LocalLlmCancel]): nothing to show or save.
class LocalLlmCancelled extends LocalLlmException {
  const LocalLlmCancelled() : super('Stopped.');
}

/// One reply: the text and estimated token counts (nothing is billed).
typedef LocalLlmReply = ({String text, int inputTokens, int outputTokens, String billedModel});

/// A job asked for the GPU and the GPU failed (the native side then never
/// offers it to that model again). [jobFinished]: the job ran on the CPU
/// instead (the app tells the user); false when it was cancelled after the
/// GPU had failed. [model]: the name of the local text model that ran
/// ("Qwen3.5 0.8B (fine-tuned)"); [file]: its model file, the failure's key.
typedef LocalGpuFallback = ({bool jobFinished, String? error, String model, String file});

/// Runs one on-device job when its turn comes: speech to text and the
/// language model each want most of the phone, so they never run together.
/// The app passes its lane (features/local_ai); [runAtOnce] has none.
typedef PhoneJobLane = Future<T> Function<T>(Future<T> Function() job);

Future<T> runAtOnce<T>(Future<T> Function() job) => job();

/// Cancels the [LocalLlm.complete] calls it is given: the one running (on
/// the native side too), one still waiting for its turn and every later one,
/// at once.
class LocalLlmCancel {
  final _asked = Completer<void>();
  final _running = <int, LocalLlmEngine>{};

  bool get isCancelled => _asked.isCompleted;

  Future<void> cancel() async {
    if (!isCancelled) _asked.complete();
    for (final MapEntry(key: callId, value: engine) in [..._running.entries]) {
      await engine.cancel(callId);
    }
  }
}

class LocalLlm {
  LocalLlm({
    this.engine = const ChannelLocalLlmEngine(),
    Future<LocalModelStore> Function()? store,
    Future<LocalAiSettings> Function()? settings,
    this.lane = runAtOnce,
  })  : _store = store ?? LocalModelStore.open,
        _settings = settings ?? LocalAiSettings.load,
        // Increasing call ids, also across a Dart restart (the native side
        // outlives it and remembers cancelled ids).
        _lastCallId = DateTime.now().microsecondsSinceEpoch;

  /// The one holo uses (PhoneText's default). The app sets it once at start
  /// with its lane; tests swap it (and put it back).
  static LocalLlm instance = LocalLlm();

  final LocalLlmEngine engine;
  final PhoneJobLane lane;
  final Future<LocalModelStore> Function() _store;
  final Future<LocalAiSettings> Function() _settings;
  int _lastCallId;

  final _gpuFallbacks = StreamController<LocalGpuFallback>.broadcast();

  /// Each GPU failure a job saw (see [LocalGpuFallback]).
  Stream<LocalGpuFallback> get gpuFallbacks => _gpuFallbacks.stream;

  /// Whether the local text model of the pick [model] (a tags or summary
  /// id; null: the default one, phone_models.json `textModels`) is
  /// downloaded.
  Future<bool> isReady({String? model}) async {
    final pack = phoneModelFacts.textPackForPickOrDefault(model);
    return pack != null && (await _store()).isReady(pack);
  }

  /// Runs [prompt] (with [system] as the system instruction) and returns the
  /// answer, at most [maxOutput] tokens (default `phoneAi.llm.outputTokens`).
  /// Waits for its turn in [lane] first ([onStart] runs when it comes), and
  /// until no stopped transcription still winds down ([PhoneSpeechRuns]:
  /// each wants most of the memory). That wait is outside the lane, so a new
  /// transcription doesn't wait behind it.
  /// Throws [LocalLlmException], or [LocalLlmCancelled] as soon as [cancel]
  /// is cancelled, also while the model loads or reads, when the engine can't
  /// be interrupted: that call winds down unseen and keeps its turn in
  /// [lane] until it ends, so no other phone job starts beside it.
  Future<LocalLlmReply> complete(
    String prompt, {
    required String system,
    required String model,
    int? maxOutput,
    void Function()? onStart,
    LocalLlmCancel? cancel,
  }) async {
    final runs = PhoneSpeechRuns.instance;
    while (true) {
      if (cancel?.isCancelled ?? false) throw const LocalLlmCancelled();
      if (runs.isWindingDown) await _orCancelled(runs.waitForWindDown(), cancel);
      final turn = lane<LocalLlmReply?>(() async {
        if (cancel?.isCancelled ?? false) throw const LocalLlmCancelled();
        // A transcription ahead of it was stopped meanwhile: wait again.
        if (runs.isWindingDown) return null;
        final callId = ++_lastCallId;
        cancel?._running[callId] = engine;
        try {
          onStart?.call();
          return await _complete(prompt,
              system: system,
              model: model,
              maxOutput: maxOutput ?? appTuning.phoneAi.llm.outputTokens,
              callId: callId);
        } finally {
          cancel?._running.remove(callId);
        }
      });
      final reply = await _orCancelled(turn, cancel);
      if (reply != null) return reply;
    }
  }

  /// [work], or [LocalLlmCancelled] as soon as [cancel] is cancelled;
  /// nobody hears how [work] ends then.
  static Future<T> _orCancelled<T>(Future<T> work, LocalLlmCancel? cancel) {
    if (cancel == null) return work;
    final cancelled = cancel._asked.future.then<T>((_) => throw const LocalLlmCancelled());
    return Future.any([work, cancelled]);
  }

  Future<LocalLlmReply> _complete(
    String prompt, {
    required String system,
    required String model,
    required int maxOutput,
    required int callId,
  }) async {
    final store = await _store();
    // The pick's own model file (Qwen or LFM); an id that isn't a local pick
    // (a test's) runs the default one.
    final pack = phoneModelFacts.textPackForPickOrDefault(model);
    if (pack == null || !store.isReady(pack)) {
      throw const LocalLlmException(LocalLlmException.notDownloadedMessage, notDownloaded: true);
    }
    final settings = await _settings();
    final file = pack.files.single.name;
    // Another model's GPU failure leaves this one the GPU.
    final gpu = settings.tagsOnGpu && await _gpuAvailable(file);
    final Map<String, Object?> r;
    try {
      r = await engine.generate({
        'modelPath': store.onlyFileOf(pack),
        'backend': gpu ? 'gpu' : 'cpu',
        'threads': await settings.resolveThreads(),
        'maxTokens': appTuning.phoneAi.llm.contextTokens,
        'prompt': prompt,
        'system': system,
        'maxOutput': maxOutput,
        'callId': callId,
        // iPhone: the memory iOS must still allow holo before a job starts.
        if (Platform.isIOS) 'minFreeMemoryMB': appTuning.phoneAi.iosMinFreeMemoryMB,
      });
    } on PlatformException catch (e) {
      // The runtime refused greedy decoding, the only way the model was
      // trained and tested: a retry fails the same way, so say so.
      if (e.code == 'greedy_refused') {
        throw LocalLlmException(AppText.localModelGreedyRefused(pack.name), detail: e.message);
      }
      // iPhone: iOS left holo too little memory to start (past its limit iOS
      // ends the app). Only LocalLlm.swift sends this code.
      if (e.code == 'low_memory') {
        throw LocalLlmException(AppText.localModelLowMemory(pack.name), detail: e.message);
      }
      throw LocalLlmException(LocalLlmException.failedMessage, detail: e.message);
    } on MissingPluginException catch (e) {
      // Not a PlatformException: the channel isn't attached.
      throw LocalLlmException(LocalLlmException.failedMessage, detail: e.message);
    }
    final fellBackToCpu = r['fellBackToCpu'] == true;
    // Cancel: not a failure. A GPU that failed before the cancel is still
    // reported, as not finished (no toast).
    if (r['cancelled'] == true) {
      if (fellBackToCpu) {
        _gpuFallbacks.add((jobFinished: false, error: r['gpuError'] as String?, model: pack.name, file: file));
      }
      throw const LocalLlmCancelled();
    }
    if (fellBackToCpu) {
      debugPrint('[LocalLlm] GPU failed, ran on the CPU: ${r['gpuError']}');
      _gpuFallbacks.add((jobFinished: true, error: r['gpuError'] as String?, model: pack.name, file: file));
    }
    final text = (r['text'] as String?) ?? '';
    return (
      text: text,
      inputTokens: localTokenEstimate('$system\n$prompt'),
      outputTokens: localTokenEstimate(text),
      billedModel: model,
    );
  }

  /// The GPU can run the model file [file]; a GPU check that can't answer
  /// means the CPU.
  Future<bool> _gpuAvailable(String file) async {
    try {
      return (await engine.gpuStatus()).canRun(file);
    } on Exception catch (e) {
      debugPrint('[LocalLlm] GPU check failed, using the CPU: $e');
      return false;
    } on StateError catch (e) {
      debugPrint('[LocalLlm] GPU check failed, using the CPU: $e');
      return false;
    }
  }
}
