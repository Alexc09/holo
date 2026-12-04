// Phone AI (1.1.8) for the store and landing shots: the overrides of
// test/screens/render_local_inference_test.dart, with every model a new
// phone AI user downloads on the phone (SenseVoice, the optional extra, is
// not).
import 'dart:ffi' show Abi;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/services/local_llm_channel.dart' show GpuInfo;
import 'package:holo/features/local_ai/providers/ai_place.dart'
    show AiPlace, AiPlaceNotifier, aiPlaceProvider, cloudKeyReadyProvider;
import 'package:holo/features/local_ai/providers/local_ai_settings_provider.dart' show LocalCpuInfo, localCpuProvider;
import 'package:holo/features/local_ai/providers/local_gpu.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';

class _FrozenModels extends StateNotifier<LocalModelsState> implements LocalModelsNotifier {
  _FrozenModels(super.state);

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class _FrozenGpu extends StateNotifier<GpuCheckState> implements LocalGpuNotifier {
  _FrozenGpu(super.state);

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

/// Every model on the phone but the optional SenseVoice ([everyModel]:
/// SenseVoice too).
LocalModelsState _downloaded({bool everyModel = false}) => LocalModelsState(
  catalog: phoneModelFacts.packs,
  loaded: true,
  readyPacks: {
    for (final p in phoneModelFacts.packs)
      if (everyModel || p.id != 'sensevoice_2024') p.id,
  },
);

const _adreno = GpuInfo(
  available: true,
  renderer: 'Adreno 740',
  socName: 'Snapdragon 8 Gen 2',
  cpuCores: 8,
  fastCores: 4,
);

/// A phone that runs phone AI, with Where AI runs = [place] (Both unless
/// a shot needs another); [everyModel] adds the optional SenseVoice, so no
/// menu row says "Not downloaded".
List<Override> phoneAiOverrides({AiPlace place = AiPlace.both, bool everyModel = false}) => [
  phoneAiSupportProvider.overrideWith((ref) async => true),
  localModelsProvider.overrideWith((ref) => _FrozenModels(_downloaded(everyModel: everyModel))),
  localGpuCheckProvider.overrideWith(
    (ref) => _FrozenGpu(
      GpuCheckState(loaded: true, phase: GpuCheckPhase.ok, info: _adreno, checkedAt: DateTime(2026, 11, 20)),
    ),
  ),
  localCpuProvider.overrideWith((ref) async => const LocalCpuInfo(cores: 8, fast: 4)),
  aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(place)),
  cloudKeyReadyProvider.overrideWithValue(true),
];

/// The route to Local inference asks [PhoneAiSupport.instance] itself:
/// an arm64 phone on Android 14 until the test ends.
void usePhoneAiPhone(void Function(void Function()) addTearDown) {
  PhoneAiSupport.instance = PhoneAiSupport(
    isAndroid: () => true,
    abi: () => Abi.androidArm64,
    androidSdk: () async => 34,
  );
  addTearDown(() => PhoneAiSupport.instance = const PhoneAiSupport());
}
