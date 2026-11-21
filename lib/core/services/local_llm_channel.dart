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
//   remembered by the native side (GpuInfo.reason), and [LocalLlm.gpuFallbacks]
//   tells the app.
// - The model reads at most `phoneAi.llm.contextTokens` (4,096), so callers
//   cut long texts with [localExcerpt].
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../config/app_tuning.dart';
import '../config/phone_model_facts.dart';
import '../local_ai/local_ai_settings.dart';
import '../local_ai/local_model_store.dart';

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

/// Rough token count, the bench's: one per Chinese, Japanese or Korean
/// character, one per four other characters.
int localTokenEstimate(String s) {
  var cjk = 0, other = 0;
  for (final r in s.runes) {
    if (_cjk(r)) {
      cjk++;
    } else {
      other++;
    }
  }
  return cjk + (other / _charsPerToken).ceil();
}

/// [text] when it fits in [maxTokens] (default `phoneAi.llm.inputTokens`,
/// ~15 min of talk), else its first whole lines that do (a first line longer
/// than that is cut at the budget).
String localExcerpt(String text, {int? maxTokens}) {
  final budget = maxTokens ?? appTuning.phoneAi.llm.inputTokens;
  if (localTokenEstimate(text) <= budget) return text;
  // Running counts, so the estimate of the joined lines is exact.
  final out = <String>[];
  var cjk = 0, other = 0;
  for (final line in text.split('\n')) {
    var c = cjk, o = other + (out.isEmpty ? 0 : 1);
    for (final r in line.runes) {
      _cjk(r) ? c++ : o++;
    }
    if (c + (o / _charsPerToken).ceil() > budget) {
      if (out.isEmpty) out.add(_cutAtBudget(line, budget));
      break;
    }
    out.add(line);
    (cjk, other) = (c, o);
  }
  return out.join('\n');
}

/// The start of [line] that fits in [budget] tokens.
String _cutAtBudget(String line, int budget) {
  final runes = <int>[];
  var quarterTokens = 0;
  for (final r in line.runes) {
    quarterTokens += _cjk(r) ? _charsPerToken : 1;
    if (quarterTokens > budget * _charsPerToken) break;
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
  });

  /// The native check's answer: OpenCL loads, not an old Mali / Tensor GPU,
  /// and no earlier GPU load failed or crashed.
  final bool available;

  /// Null when [available]; else [noOpenCl], [oldGpu], 'failed' or
  /// 'crashed'.
  final String? reason;

  static const noOpenCl = 'noOpenCl';
  static const oldGpu = 'oldGpu';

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

  static const none = GpuInfo(available: false, reason: noOpenCl);

  /// An earlier GPU load failed here (so the CPU is used instead).
  bool get failedBefore => reason != null && reason != noOpenCl && reason != oldGpu;

  /// No GPU holo can use at all (no OpenCL): "No GPU found on this phone".
  bool get noGpu => reason == noOpenCl;

  GpuInfo copyWith({bool? available, String? reason, bool clearReason = false}) => GpuInfo(
        available: available ?? this.available,
        reason: clearReason ? null : (reason ?? this.reason),
        renderer: renderer,
        openClVersion: openClVersion,
        socModel: socModel,
        socName: socName,
        cpuCores: cpuCores,
        fastCores: fastCores,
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
    );
  }

  @override
  bool operator ==(Object other) => other is GpuInfo && mapEquals(other.toJson(), toJson());

  @override
  int get hashCode => Object.hashAll(toJson().values);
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

bool _isAndroid() => defaultTargetPlatform == TargetPlatform.android && !kIsWeb;

/// [LocalLlmEngine] over the "holo/local_llm" channel. Off Android it
/// answers "not available": generate and gpuStatus throw, the rest do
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
/// offers it again). [jobFinished]: the job ran on the CPU instead (the app
/// tells the user); false when it was cancelled after the GPU had failed.
typedef LocalGpuFallback = ({bool jobFinished, String? error});

/// Runs one on-device job when its turn comes: speech to text and the
/// language model each want most of the phone, so they never run together.
/// The app passes its lane (features/local_ai); [runAtOnce] has none.
typedef PhoneJobLane = Future<T> Function<T>(Future<T> Function() job);

Future<T> runAtOnce<T>(Future<T> Function() job) => job();

/// Cancels the [LocalLlm.complete] calls it is given: the one running (on
/// the native side too) and every later one, at once.
class LocalLlmCancel {
  bool _cancelled = false;
  final _running = <int, LocalLlmEngine>{};

  bool get isCancelled => _cancelled;

  Future<void> cancel() async {
    _cancelled = true;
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

  /// Whether the tags model (phone_models.json `tagsPack`) is downloaded.
  Future<bool> isReady() async {
    final pack = phoneModelFacts.tagsPack;
    return pack != null && (await _store()).isReady(pack);
  }

  /// Runs [prompt] (with [system] as the system instruction) and returns the
  /// answer, at most [maxOutput] tokens (default `phoneAi.llm.outputTokens`).
  /// Waits for its turn in [lane] first ([onStart] runs when it comes).
  /// Throws [LocalLlmException], or [LocalLlmCancelled] once [cancel] is
  /// cancelled.
  Future<LocalLlmReply> complete(
    String prompt, {
    required String system,
    required String model,
    int? maxOutput,
    void Function()? onStart,
    LocalLlmCancel? cancel,
  }) =>
      lane(() async {
        if (cancel?.isCancelled ?? false) throw const LocalLlmCancelled();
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

  Future<LocalLlmReply> _complete(
    String prompt, {
    required String system,
    required String model,
    required int maxOutput,
    required int callId,
  }) async {
    final store = await _store();
    final pack = phoneModelFacts.tagsPack;
    if (pack == null || !store.isReady(pack)) {
      throw const LocalLlmException(LocalLlmException.notDownloadedMessage, notDownloaded: true);
    }
    final settings = await _settings();
    final gpu = settings.tagsOnGpu && await _gpuAvailable();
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
      });
    } on PlatformException catch (e) {
      throw LocalLlmException(LocalLlmException.failedMessage, detail: e.message);
    } on MissingPluginException catch (e) {
      // Not a PlatformException: the channel isn't attached.
      throw LocalLlmException(LocalLlmException.failedMessage, detail: e.message);
    }
    final fellBackToCpu = r['fellBackToCpu'] == true;
    // Cancel: not a failure. A GPU that failed before the cancel is still
    // reported, as not finished (no toast).
    if (r['cancelled'] == true) {
      if (fellBackToCpu) _gpuFallbacks.add((jobFinished: false, error: r['gpuError'] as String?));
      throw const LocalLlmCancelled();
    }
    if (fellBackToCpu) {
      debugPrint('[LocalLlm] GPU failed, ran on the CPU: ${r['gpuError']}');
      _gpuFallbacks.add((jobFinished: true, error: r['gpuError'] as String?));
    }
    final text = (r['text'] as String?) ?? '';
    return (
      text: text,
      inputTokens: localTokenEstimate('$system\n$prompt'),
      outputTokens: localTokenEstimate(text),
      billedModel: model,
    );
  }

  /// A GPU check that can't answer means the CPU.
  Future<bool> _gpuAvailable() async {
    try {
      return (await engine.gpuStatus()).available;
    } on Exception catch (e) {
      debugPrint('[LocalLlm] GPU check failed, using the CPU: $e');
      return false;
    } on StateError catch (e) {
      debugPrint('[LocalLlm] GPU check failed, using the CPU: $e');
      return false;
    }
  }
}
