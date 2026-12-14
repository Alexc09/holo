// The GPU check for the tags model (1.1.8, from holo v2): saved with its
// time (survives a restart), Detect again, a failed GPU stays failed, a
// result that takes the GPU away moves tags to the CPU (and says so once),
// setup checks once per run, a failed GPU job marks it failed, and only
// Detect again clears the native crash marker. No model runs. (The native
// map → GpuInfo names is test/local_llm_test.dart's.)
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/features/local_ai/providers/local_ai_settings_provider.dart';
import 'package:holo/features/local_ai/providers/local_gpu.dart';

class _Engine implements LocalLlmEngine {
  _Engine(this.info);
  GpuInfo info;
  var checks = 0;

  /// Thrown by the check (the channel not attached).
  Object? error;

  @override
  Future<Map<String, Object?>> generate(Map<String, Object?> args) async => const {};

  @override
  Future<GpuInfo> gpuStatus() async {
    checks++;
    if (error != null) throw error!;
    return info;
  }

  var crashCleared = 0;

  @override
  Future<void> cancel(int callId) async {}

  @override
  Future<void> clearCrash() async => crashCleared++;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const adreno = GpuInfo(available: true, renderer: 'Adreno 740', socModel: 'SM8550', socName: 'Snapdragon 8 Gen 2');
  Future<({int cores, int fast})> cpu() async => (cores: 8, fast: 4);

  LocalGpuNotifier make(_Engine e, {LocalAiSettingsNotifier? settings, DateTime? at}) =>
      LocalGpuNotifier(engine: e, cpu: cpu, settings: settings == null ? null : () => settings, now: () => at ?? DateTime(2026, 11, 15, 12));

  Future<void> loaded(LocalGpuNotifier n) async {
    for (var i = 0; i < 100 && !n.state.loaded; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  test('not checked yet until Detect; the result is saved with its time and read back after a restart', () async {
    final e = _Engine(adreno);
    final n = make(e);
    await loaded(n);
    expect(n.state.phase, GpuCheckPhase.unknown);
    final f = n.detect();
    expect(n.state.phase, GpuCheckPhase.checking);
    final out = await f;
    expect(out.movedTagsToCpu, isFalse);
    expect(n.state.phase, GpuCheckPhase.ok);
    expect(n.state.checkedThisSession, isTrue);
    expect(n.state.info!.renderer, 'Adreno 740');
    expect(n.state.info!.socName, 'Snapdragon 8 Gen 2');
    expect((n.state.info!.cpuCores, n.state.info!.fastCores), (8, 4));
    n.dispose();

    final again = make(_Engine(adreno));
    await loaded(again);
    expect(again.state.phase, GpuCheckPhase.ok);
    expect(again.state.checkedAt, DateTime(2026, 11, 15, 12));
    expect(again.state.checkedThisSession, isFalse);
    expect(again.state.info!.renderer, 'Adreno 740');
    again.dispose();
  });

  test('a GPU that can\'t run it moves tags to the CPU once; a failure stays failed when checked again', () async {
    final settings = LocalAiSettingsNotifier();
    await settings.update((s) => s.copyWith(tagsOnGpu: true));
    final e = _Engine(const GpuInfo(available: false, reason: kGpuFailedReason, renderer: 'Adreno 740'));
    final n = make(e, settings: settings);
    final out = await n.detect();
    expect(out.movedTagsToCpu, isTrue);
    expect(n.state.phase, GpuCheckPhase.failed);
    expect(n.state.tagsMovedToCpu, 1);
    expect(settings.state!.tagsOnGpu, isFalse);

    e.info = adreno; // the native side says fine now
    expect((await n.detect()).info.available, isFalse);
    expect(n.state.phase, GpuCheckPhase.failed);
    expect(n.state.tagsMovedToCpu, 1, reason: 'tags were already on the CPU');
    n.dispose();
    settings.dispose();
  });

  test('only a real failure is kept: no OpenCL or an old GPU then a GPU that works says ok', () async {
    for (final reason in [GpuInfo.noOpenCl, GpuInfo.oldGpu]) {
      SharedPreferences.setMockInitialValues({});
      final e = _Engine(GpuInfo(available: false, reason: reason));
      final n = make(e);
      await n.detect();
      expect(n.state.phase, GpuCheckPhase.failed, reason: reason);
      e.info = adreno;
      expect((await n.detect()).info.available, isTrue, reason: reason);
      expect(n.state.phase, GpuCheckPhase.ok, reason: reason);
      n.dispose();
    }
  });

  test('a crash: setup\'s check keeps it; Detect again lifts it when the GPU answers again', () async {
    final e = _Engine(const GpuInfo(available: false, reason: kGpuCrashedReason));
    final n = make(e);
    await n.detect();
    expect(n.state.info!.reason, kGpuCrashedReason);
    e.info = adreno; // native: the crash verdict was lifted
    await n.checkForSetup();
    expect((n.state.phase, n.state.info!.reason), (GpuCheckPhase.failed, kGpuCrashedReason));
    expect(e.crashCleared, 1, reason: 'only Detect clears the native crash marker');
    await n.detect();
    expect(e.crashCleared, 2);
    expect(n.state.phase, GpuCheckPhase.ok);
    expect(n.state.info!.reason, isNull);
    n.dispose();
  });

  test('a check that can\'t answer (channel not attached) changes nothing and isn\'t saved', () async {
    final e = _Engine(adreno);
    final n = make(e);
    await n.detect();
    final saved = (await SharedPreferences.getInstance()).getString(PrefKeys.localGpuCheck);
    e.error = MissingPluginException('No implementation found for method gpuStatus');
    final out = await n.detect();
    expect(out.info, n.state.info);
    expect(n.state.phase, GpuCheckPhase.ok);
    expect((await SharedPreferences.getInstance()).getString(PrefKeys.localGpuCheck), saved);
    n.dispose();

    SharedPreferences.setMockInitialValues({});
    final fresh = make(_Engine(adreno)..error = MissingPluginException());
    await loaded(fresh);
    await fresh.detect();
    expect(fresh.state.phase, GpuCheckPhase.unknown);
    expect((await SharedPreferences.getInstance()).getString(PrefKeys.localGpuCheck), isNull);
    fresh.dispose();
  });

  test('setup checks once per run; Detect again still runs', () async {
    final e = _Engine(adreno);
    final n = make(e);
    await n.checkForSetup();
    await n.checkForSetup();
    expect(e.checks, 1);
    await n.detect();
    expect(e.checks, 2);
    n.dispose();
  });

  test('a GPU tags job that fell back to the CPU marks the GPU failed', () async {
    final settings = LocalAiSettingsNotifier();
    await settings.update((s) => s.copyWith(tagsOnGpu: true));
    final n = make(_Engine(adreno), settings: settings);
    await n.detect();
    await n.markFailed();
    expect(n.state.phase, GpuCheckPhase.failed);
    expect(n.state.info!.reason, kGpuFailedReason);
    expect(n.state.info!.renderer, 'Adreno 740', reason: 'the name is kept');
    expect(n.state.tagsMovedToCpu, 1);
    n.dispose();
    settings.dispose();
  });

  test('a GPU job of one model that fell back: only that model moves to the CPU; the setting and the other model keep the GPU',
      () async {
    final settings = LocalAiSettingsNotifier();
    await settings.update((s) => s.copyWith(tagsOnGpu: true));
    final engine = _Engine(adreno);
    final n = make(engine, settings: settings);
    await n.detect();
    await n.markFailed(file: 'Qwen.litertlm');
    expect(n.state.phase, GpuCheckPhase.ok);
    expect(n.state.canUseGpuFor('Qwen.litertlm'), isFalse);
    expect(n.state.canUseGpuFor('LFM.litertlm'), isTrue);
    expect(settings.state!.tagsOnGpu, isTrue, reason: '"run on" stays as the user set it');
    expect(n.state.tagsMovedToCpu, 0, reason: 'nothing moved for every model');

    // Kept across a restart and a check (the native side forgets nothing
    // either, but a check that doesn't list it still keeps it).
    final again = make(engine, settings: settings);
    await loaded(again);
    expect(again.state.canUseGpuFor('Qwen.litertlm'), isFalse);
    await again.detect();
    expect(again.state.canUseGpuFor('Qwen.litertlm'), isFalse, reason: 'a real failure stays');
    n.dispose();
    again.dispose();
    settings.dispose();
  });

  test('Detect again lifts a model\'s crash verdict, not a real failure', () async {
    final engine = _Engine(const GpuInfo(available: true, failedModels: {'A.litertlm': 'crashed', 'B.litertlm': 'failed'}));
    final n = make(engine);
    await n.checkForSetup();
    expect(n.state.canUseGpuFor('A.litertlm'), isFalse);
    engine.info = const GpuInfo(available: true, failedModels: {'B.litertlm': 'failed'});
    await n.detect();
    expect(n.state.canUseGpuFor('A.litertlm'), isTrue);
    expect(n.state.canUseGpuFor('B.litertlm'), isFalse);
    n.dispose();
  });

  test('iPhone "not tested yet" is no failure: Tags, gists and summaries run on stays, no move toast, nothing kept', () async {
    const iphone = GpuInfo(available: false, reason: GpuInfo.iphoneNotTested, renderer: 'Apple A16 GPU');
    expect(iphone.failedBefore, isFalse);
    expect(iphone.notOnIphoneYet, isTrue);
    expect(iphone.noGpu, isFalse);
    // Android's verdicts are unchanged.
    expect(const GpuInfo(available: false, reason: kGpuFailedReason).failedBefore, isTrue);
    expect(const GpuInfo(available: false, reason: kGpuCrashedReason).failedBefore, isTrue);
    expect(const GpuInfo(available: false, reason: GpuInfo.noOpenCl).notOnIphoneYet, isFalse);

    final settings = LocalAiSettingsNotifier();
    await settings.update((s) => s.copyWith(tagsOnGpu: true));
    final n = make(_Engine(iphone), settings: settings);
    await n.checkForSetup();
    final out = await n.detect();
    expect(out.movedTagsToCpu, isFalse);
    expect(n.state.tagsMovedToCpu, 0);
    expect(settings.state!.tagsOnGpu, isTrue, reason: 'no path flips it on iPhone');
    n.dispose();
    settings.dispose();
  });
}
