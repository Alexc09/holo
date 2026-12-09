// What setup needs from phone AI (1.1.8, HANDOFF 6.1 "three branches"):
// where AI runs, the model downloads and the GPU check. A seam over the
// local_ai providers (aiPlaceProvider, localModelsProvider,
// localGpuCheckProvider, localAiSettingsProvider), so setup's tests can
// swap in a fake instead of the model folder, Wi-Fi and the GPU channel.
// Only onboarding -> local_ai: local_ai never imports onboarding.

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart' show localAiOnIphone;
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/local_ai/providers/local_ai_settings_provider.dart';
import 'package:holo/features/local_ai/providers/local_gpu.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';

export 'package:holo/core/local_ai/local_model_store.dart' show formatModelSize;
export 'package:holo/features/local_ai/providers/ai_place.dart' show AiPlace;
export 'package:holo/features/local_ai/providers/local_gpu.dart' show GpuCheckPhase;
export 'package:holo/features/local_ai/providers/local_models_state.dart' show LocalModelPhase, LocalModelStatus;

/// The GPU check as setup shows it: the phase and what the check found.
typedef SetupGpu = ({GpuCheckPhase phase, String? renderer, String? openClVersion, bool noGpu});

/// What the Download step shows.
@immutable
class PhoneSetupView {
  const PhoneSetupView({
    required this.status,
    this.loaded = false,
    this.useMobileData = false,
    this.tagsOnGpu = false,
    this.gpu = noGpuCheck,
  });

  static const SetupGpu noGpuCheck = (phase: GpuCheckPhase.unknown, renderer: null, openClVersion: null, noGpu: false);

  final LocalModelStatus Function(PhoneModelPack) status;

  /// The model folder was read (the buttons wait for it).
  final bool loaded;
  final bool useMobileData;

  /// Tags, gists and summaries run on the GPU (Settings › Local inference); the CPU by default.
  final bool tagsOnGpu;
  final SetupGpu gpu;
}

/// What setup asks phone AI to do.
abstract class PhoneSetup {
  /// Where AI runs now (a replay starts there).
  Future<AiPlace> loadPlace();

  /// Saves where AI runs (and moves the speech and tag picks with it).
  Future<void> savePlace(AiPlace place, {bool movePicks = true});

  /// Starts [packs] (tap-only; Wi-Fi only unless mobile data is allowed).
  Future<void> download(List<PhoneModelPack> packs);
  void pause(PhoneModelPack pack);
  void resume(PhoneModelPack pack);
  Future<void> setUseMobileData(bool on);

  /// The GPU check, once per app run however often the step opens.
  Future<void> checkGpuForSetup();
}

/// Setup over the local_ai providers.
class _PhoneAiSetup implements PhoneSetup {
  const _PhoneAiSetup(this._ref);
  final Ref _ref;

  LocalModelsNotifier get _models => _ref.read(localModelsProvider.notifier);

  @override
  Future<AiPlace> loadPlace() => loadAiPlace();

  /// Moves the speech and tag picks too, unless [movePicks] is false.
  /// Throws StateError where phone AI can't run: setup only asks where
  /// PhoneAiSupport says yes.
  @override
  Future<void> savePlace(AiPlace place, {bool movePicks = true}) =>
      _ref.read(aiPlaceProvider.notifier).set(place, movePicks: movePicks);

  @override
  Future<void> download(List<PhoneModelPack> packs) => _models.download(packs);
  @override
  void pause(PhoneModelPack pack) => _models.pause(pack);
  @override
  void resume(PhoneModelPack pack) => _models.resume(pack);
  @override
  Future<void> setUseMobileData(bool on) => _models.setUseMobileData(on);

  @override
  Future<void> checkGpuForSetup() => _ref.read(localGpuCheckProvider.notifier).checkForSetup();
}

final phoneSetupProvider = Provider<PhoneSetup>((ref) => _PhoneAiSetup(ref));

/// Read only by the Download step, so the download notifier and the GPU
/// check start only on a phone that shows it.
final phoneSetupViewProvider = Provider<PhoneSetupView>((ref) {
  final models = ref.watch(localModelsProvider);
  final gpu = ref.watch(localGpuCheckProvider);
  final info = gpu.info;
  return PhoneSetupView(
    status: models.status,
    loaded: models.loaded,
    useMobileData: models.useMobileData,
    tagsOnGpu: ref.watch(localAiSettingsProvider.select((s) => s?.tagsOnGpu)) ?? false,
    // iPhone: the GPU isn't offered yet (CPU only), so setup shows no GPU line.
    gpu: localAiOnIphone()
        ? PhoneSetupView.noGpuCheck
        : (phase: gpu.phase, renderer: info?.renderer, openClVersion: info?.openClVersion, noGpu: info?.noGpu ?? false),
  );
});

/// Bytes on the phone once [packs] are installed (each counted once).
int installedBytesOf(Iterable<PhoneModelPack> packs) => {...packs}.fold(0, (sum, p) => sum + p.installedBytes);
