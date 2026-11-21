// 1.1.8 render shots: Settings with the Local inference row, the Local
// inference page (HANDOFF 6.12) and Models & defaults with Where AI runs and
// the phone's models (HANDOFF 6.8). Light and midnight. Where the phone
// can't run phone AI, Settings is 1.1.7's own shots (render_settings_test).
@Tags(['screens'])
library;

import 'dart:ffi' show Abi;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/local_ai/local_model_store.dart' show vadPackId;
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/local_llm_channel.dart' show GpuInfo;
import 'package:holo/features/local_ai/providers/ai_place.dart' show AiPlaceNotifier;
import 'package:holo/features/local_ai/providers/local_ai_settings_provider.dart' show LocalCpuInfo, localCpuProvider;
import 'package:holo/features/local_ai/providers/local_gpu.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/settings/screens/phone/local_inference_page.dart';
import 'package:holo/features/transcription/providers/phone_ai_view.dart';

import 'harness.dart';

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

/// The speech set (VAD + X-ASR) on the phone, SenseVoice downloading,
/// the speaker models and LFM2.5 1.2B not downloaded.
LocalModelsState _models() {
  final xasr = phoneModelFacts.pack('xasr')!;
  final sense = phoneModelFacts.pack('sensevoice_2024')!;
  return LocalModelsState(
    catalog: phoneModelFacts.packs,
    loaded: true,
    readyPacks: {vadPackId, xasr.id},
    jobs: {
      sense.id: LocalModelStatus(
          phase: LocalModelPhase.downloading, doneBytes: (sense.downloadBytes * .42).round(), totalBytes: sense.downloadBytes),
    },
  );
}

const _adreno = GpuInfo(available: true, renderer: 'Adreno 740', socName: 'Snapdragon 8 Gen 2', cpuCores: 8, fastCores: 4);

List<Override> _phone() => [
      phoneAiSupportProvider.overrideWith((ref) async => true),
      localModelsProvider.overrideWith((ref) => _FrozenModels(_models())),
      localGpuCheckProvider.overrideWith((ref) => _FrozenGpu(
          GpuCheckState(loaded: true, phase: GpuCheckPhase.ok, info: _adreno, checkedAt: DateTime(2026, 11, 20)))),
      localCpuProvider.overrideWith((ref) async => const LocalCpuInfo(cores: 8, fast: 4)),
      aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.both)),
    ];

void main() {
  // The route to Local inference asks PhoneAiSupport itself.
  setUp(() => PhoneAiSupport.instance =
      PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34));
  tearDown(() => PhoneAiSupport.instance = const PhoneAiSupport());

  forBothThemes('settings-phone', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: HoloRoutes.settings, overrides: _phone());
    await h.settle(600);
    await h.shot('settings-phone-$s');
  });

  forBothThemes('settings-local-inference', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester,
        theme: theme, route: HoloRoutes.settingsPage(SettingsPage.phone), overrides: _phone());
    await h.settle(600);
    await h.shot('settings-local-inference-$s');
  });

  forBothThemes('settings-local-inference-advanced', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester,
        theme: theme, route: HoloRoutes.settingsPage(SettingsPage.phone), overrides: _phone());
    await h.settle(600);
    // The page builds lazily: scroll Advanced into view, open it, then
    // scroll to its Reset to defaults.
    final list = find.descendant(of: find.byType(LocalInferencePage), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.byKey(const ValueKey('local-advanced')), 300, scrollable: list);
    await tester.ensureVisible(find.byKey(const ValueKey('local-advanced')));
    await h.settle(300);
    await tester.tap(find.byKey(const ValueKey('local-advanced')));
    await h.settle(700);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('local-advanced-reset')), 300, scrollable: list);
    await tester.ensureVisible(find.byKey(const ValueKey('local-advanced-reset')));
    await h.settle(400);
    await h.shot('settings-local-inference-advanced-$s');
  });

  forBothThemes('settings-models-phone', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester,
        theme: theme, route: HoloRoutes.settingsPage(SettingsPage.models), overrides: _phone());
    await h.settle(600);
    await h.shot('settings-models-phone-$s');
  });
}
