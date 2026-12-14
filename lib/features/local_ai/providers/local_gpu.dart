// The GPU check for the tags model (1.1.8): once per setup, and
// again from Detect GPU on Settings › Local inference. Runs the native gpuStatus
// (LocalLlm.kt through core/services/local_llm_channel.dart), saves the
// answer with its time (PrefKeys.localGpuCheck, per phone, never in
// backups) and moves tags to the CPU when the GPU can't run them.
// - [LocalGpuNotifier.detect]: Detect GPU / Detect again.
// - [LocalGpuNotifier.checkForSetup]: setup's Download step, once per app run.
// - A GPU that failed stays failed: a later check can't bring it back (the
//   native side remembers it too). Only a real failure is kept this way, not
//   "no OpenCL" or "old GPU"; Detect again lifts a "crashed" verdict (the
//   native marker catches a real crash on the next GPU job).
// - A check whose channel call threw (not attached) changes nothing.
// - A tags job whose GPU run failed (LocalLlm.gpuFallbacks) marks the GPU
//   failed for that model file only (GpuInfo.failedModels): the other local
//   model keeps the GPU, and "run on" stays as the user set it.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';
import '../../../core/local_ai/local_ai_settings.dart';
import '../../../core/services/local_llm_channel.dart';
import 'local_ai_settings_provider.dart';

enum GpuCheckPhase {
  /// Never checked on this phone ("Not checked yet").
  unknown,
  checking,

  /// The GPU can run the tags model.
  ok,

  /// It can't ([GpuInfo.reason]; [GpuInfo.noGpu]: there is none).
  failed,
}

/// The native verdict Detect again may lift (a crash marker, not a real
/// failure of the GPU).
const kGpuCrashedReason = 'crashed';

/// The verdict a failed GPU tags job leaves.
const kGpuFailedReason = 'failed';

@immutable
class GpuCheckState {
  const GpuCheckState({
    this.loaded = false,
    this.phase = GpuCheckPhase.unknown,
    this.info,
    this.checkedAt,
    this.checkedThisSession = false,
    this.tagsMovedToCpu = 0,
  });

  /// False until the saved check was read.
  final bool loaded;
  final GpuCheckPhase phase;

  /// The last answer (also while checking again).
  final GpuInfo? info;

  /// When [info] was found ("Checked 3 min ago").
  final DateTime? checkedAt;

  /// [info] comes from a check in this app run ("Checked just now").
  final bool checkedThisSession;

  /// Goes up each time a check or a failed GPU job moved tags off the GPU:
  /// listen and toast "Tags, gists and summaries moved to the CPU".
  final int tagsMovedToCpu;

  bool get canUseGpu => phase == GpuCheckPhase.ok;

  /// The GPU can run the model file [file]: [canUseGpu] and that model's
  /// own GPU run never failed here.
  bool canUseGpuFor(String? file) => canUseGpu && !(file != null && (info?.failedModels.containsKey(file) ?? false));

  GpuCheckState copyWith({
    bool? loaded,
    GpuCheckPhase? phase,
    GpuInfo? info,
    DateTime? checkedAt,
    bool? checkedThisSession,
    int? tagsMovedToCpu,
  }) =>
      GpuCheckState(
        loaded: loaded ?? this.loaded,
        phase: phase ?? this.phase,
        info: info ?? this.info,
        checkedAt: checkedAt ?? this.checkedAt,
        checkedThisSession: checkedThisSession ?? this.checkedThisSession,
        tagsMovedToCpu: tagsMovedToCpu ?? this.tagsMovedToCpu,
      );

  @override
  bool operator ==(Object other) =>
      other is GpuCheckState &&
      other.loaded == loaded &&
      other.phase == phase &&
      other.info == info &&
      other.checkedAt == checkedAt &&
      other.checkedThisSession == checkedThisSession &&
      other.tagsMovedToCpu == tagsMovedToCpu;

  @override
  int get hashCode => Object.hash(loaded, phase, info, checkedAt, checkedThisSession, tagsMovedToCpu);
}

/// One check's answer.
typedef GpuCheckOutcome = ({GpuInfo info, bool movedTagsToCpu});

class LocalGpuNotifier extends StateNotifier<GpuCheckState> {
  LocalGpuNotifier({
    required this._engine,
    this.settings,
    Future<({int cores, int fast})> Function()? cpu,
    DateTime Function()? now,
  })  : _cpu = cpu ?? localCpuCores,
        _now = now ?? DateTime.now,
        super(const GpuCheckState()) {
    _loading = _load();
  }

  final LocalLlmEngine _engine;
  final Future<({int cores, int fast})> Function() _cpu;
  final DateTime Function() _now;

  /// Tags, gists and summaries run on (null in tests without settings).
  final LocalAiSettingsNotifier Function()? settings;
  late final Future<void> _loading;
  Future<GpuCheckOutcome>? _running;
  var _setupChecked = false;

  Future<void> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(PrefKeys.localGpuCheck);
      if (raw != null) {
        final saved = (jsonDecode(raw) as Map).cast<String, Object?>();
        final info = GpuInfo.fromJson((saved['info'] as Map).cast<String, Object?>());
        if (mounted && state.phase != GpuCheckPhase.checking) {
          state = state.copyWith(
            phase: info.available ? GpuCheckPhase.ok : GpuCheckPhase.failed,
            info: info,
            checkedAt: DateTime.tryParse(saved['at'] as String? ?? ''),
          );
        }
      }
    } catch (e) {
      // Unreadable: "Not checked yet", Detect GPU checks again.
      if (kDebugMode) debugPrint('[LocalGpu] saved check unreadable: $e');
    }
    if (mounted) state = state.copyWith(loaded: true);
  }

  Future<void> _save(GpuInfo info, DateTime at) async {
    try {
      await (await SharedPreferences.getInstance())
          .setString(PrefKeys.localGpuCheck, jsonEncode({'info': info.toJson(), 'at': at.toIso8601String()}));
    } catch (e) {
      // Not saved: this run knows the answer; the next one checks again.
      if (kDebugMode) debugPrint('[LocalGpu] check not saved: $e');
    }
  }

  /// Detect GPU / Detect again: also lifts a "crashed" verdict. A check
  /// already running is joined.
  Future<GpuCheckOutcome> detect() => _check(again: true);

  Future<GpuCheckOutcome> _check({required bool again}) =>
      _running ??= _detect(again: again).whenComplete(() => _running = null);

  Future<GpuCheckOutcome> _detect({required bool again}) async {
    if (mounted) state = state.copyWith(phase: GpuCheckPhase.checking);
    await _loading;
    final before = state.info;
    GpuInfo info;
    try {
      if (again) await _engine.clearCrash();
      info = await _engine.gpuStatus();
    } catch (e) {
      // No answer (channel not attached): the saved check stays as it was.
      if (kDebugMode) debugPrint('[LocalGpu] check failed: $e');
      if (mounted) {
        state = state.copyWith(
          phase: before == null ? GpuCheckPhase.unknown : (before.available ? GpuCheckPhase.ok : GpuCheckPhase.failed),
        );
      }
      return (info: before ?? GpuInfo.none, movedTagsToCpu: false);
    }
    try {
      final cpu = await _cpu();
      info = GpuInfo.fromJson({...info.toJson(), 'cpuCores': info.cpuCores ?? cpu.cores, 'fastCores': cpu.fast});
    } catch (e) {
      // No CPU facts (/sys unreadable): the GPU answer stands on its own.
      if (kDebugMode) debugPrint('[LocalGpu] CPU facts unreadable: $e');
    }
    // A GPU that really failed stays failed (a lifted crash may try again).
    if (info.available && before != null && before.failedBefore && !(again && before.reason == kGpuCrashedReason)) {
      info = info.copyWith(available: false, reason: before.reason);
    }
    // So does each model's own failure (the native side keeps them too).
    final kept = {
      for (final MapEntry(:key, :value) in (before?.failedModels ?? const <String, String>{}).entries)
        if (!(again && value == kGpuCrashedReason)) key: value,
    };
    if (kept.isNotEmpty) info = info.copyWith(failedModels: {...kept, ...info.failedModels});
    return _apply(info);
  }

  Future<GpuCheckOutcome> _apply(GpuInfo info) async {
    final at = _now();
    await _save(info, at);
    // iPhone's "not tested yet" isn't a failure: Tags, gists and summaries run on stays as it is.
    final moved = !info.available && !info.notOnIphoneYet && await _moveTagsToCpu();
    if (mounted) {
      state = GpuCheckState(
        loaded: true,
        phase: info.available ? GpuCheckPhase.ok : GpuCheckPhase.failed,
        info: info,
        checkedAt: at,
        checkedThisSession: true,
        tagsMovedToCpu: state.tagsMovedToCpu + (moved ? 1 : 0),
      );
    }
    return (info: info, movedTagsToCpu: moved);
  }

  Future<bool> _moveTagsToCpu() async {
    final n = settings?.call();
    if (n == null) return false;
    final s = n.state ?? await LocalAiSettings.load();
    if (!s.tagsOnGpu) return false;
    await n.update((x) => x.copyWith(tagsOnGpu: false));
    return true;
  }

  /// Setup's Download step: the check once per app run (never twice, not
  /// while one runs).
  Future<void> checkForSetup() async {
    if (_setupChecked) return;
    _setupChecked = true;
    await _check(again: false);
  }

  /// A tags job's GPU run of the model file [file] failed (it ran on the
  /// CPU): that model runs on the CPU from now on; the GPU stays for the
  /// others, and "run on" isn't changed. Without [file] (unknown model):
  /// failed for every model.
  Future<void> markFailed({String? file}) async {
    await _loading;
    final before = state.info ?? GpuInfo.none;
    if (file == null) {
      await _apply(before.copyWith(available: false, reason: kGpuFailedReason));
      return;
    }
    final info = before.copyWith(failedModels: {...before.failedModels, file: kGpuFailedReason});
    final at = _now();
    await _save(info, at);
    if (mounted) state = state.copyWith(info: info, checkedAt: at);
  }
}

/// The GPU check. App-wide: it also hears every GPU tags job that fell back
/// to the CPU ([LocalLlm.gpuFallbacks]) for as long as it lives.
final localGpuCheckProvider = StateNotifierProvider<LocalGpuNotifier, GpuCheckState>((ref) {
  final llm = LocalLlm.instance;
  final n = LocalGpuNotifier(engine: llm.engine, settings: () => ref.read(localAiSettingsProvider.notifier));
  final fallbacks = llm.gpuFallbacks.listen((e) => unawaited(n.markFailed(file: e.file)));
  ref.onDispose(fallbacks.cancel);
  return n;
});
