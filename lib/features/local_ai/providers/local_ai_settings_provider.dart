// Settings › Local inference's values (phone AI, 1.1.8): CPU threads, the
// speech model, speakers on, the Advanced tunables, tags on the GPU. The data
// class and its storage are core's (core/local_ai/local_ai_settings.dart, the
// phone client reads them too); this file keeps the screen state and the CPU
// facts the CPU cores slider shows. Per phone, never in backups
// (V2_PORT_PLAN §2e).
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_tuning.dart';
import '../../../core/local_ai/local_ai_settings.dart';

export '../../../core/local_ai/local_ai_settings.dart' show LocalAiSettings, LocalAsrModel;

/// This phone's cores: all of them, and those outside the slowest cluster.
final localCpuCoresProvider = FutureProvider<({int cores, int fast})>((ref) => localCpuCores());

/// This phone's CPU for the CPU cores slider (1…[cores]): [auto] is what
/// Auto ([LocalAiSettings.autoThreads]) runs with, the fast cores up to
/// `phoneAi.autoThreadsMax` (app.json).
@immutable
class LocalCpuInfo {
  const LocalCpuInfo({required this.cores, required this.fast});
  final int cores;

  /// Cores outside the slowest cluster ([fastCoreCount]).
  final int fast;
  int get auto => math.min(appTuning.phoneAi.autoThreadsMax, fast);
}

final localCpuProvider = FutureProvider<LocalCpuInfo>((ref) async {
  final c = await ref.watch(localCpuCoresProvider.future);
  return LocalCpuInfo(cores: c.cores, fast: c.fast);
});

/// Settings › Local inference's values; null until read. [update] saves at
/// once: the next phone job reads them ([LocalAiSettings.load]).
class LocalAiSettingsNotifier extends StateNotifier<LocalAiSettings?> {
  LocalAiSettingsNotifier({this._load = LocalAiSettings.load}) : super(null) {
    _load().then((s) {
      if (mounted) state ??= s;
    });
  }

  final Future<LocalAiSettings> Function() _load;

  Future<void> update(LocalAiSettings Function(LocalAiSettings s) change) async {
    final next = change(state ?? await _load());
    if (mounted) state = next;
    await next.save();
  }

  /// Advanced › Reset to defaults. Returns the settings before, for Undo
  /// ([restore]); null when Advanced was already at the defaults.
  Future<LocalAiSettings?> resetAdvanced() async {
    final before = state ?? await _load();
    if (before.advancedAtDefaults) return null;
    await update((s) => s.withAdvancedDefaults());
    return before;
  }

  /// Undo of [resetAdvanced]: Advanced's values from [previous] (the rest as
  /// it is now).
  Future<void> restore(LocalAiSettings previous) => update((s) => s.copyWith(
        vadThreshold: previous.vadThreshold,
        minSilence: previous.minSilence,
        minSpeech: previous.minSpeech,
        clusterThreshold: previous.clusterThreshold,
        speakerShift: previous.speakerShift,
      ));
}

final localAiSettingsProvider =
    StateNotifierProvider<LocalAiSettingsNotifier, LocalAiSettings?>((ref) => LocalAiSettingsNotifier());
