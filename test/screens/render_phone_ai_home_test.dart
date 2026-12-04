// 1.1.8 render shots: phone AI on Home and the chat / Ask lock (HANDOFF
// 6.13). Light and midnight. A cloud-only Home is checked against 1.1.7's
// own shots (render_home_test), which this change must leave untouched.
@Tags(['screens'])
library;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_model_store.dart' show vadPackId;
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart' show AiPlaceNotifier, cloudKeyReadyProvider;
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/transcription/providers/phone_ai_view.dart';

import 'harness.dart';

class _FrozenModels extends StateNotifier<LocalModelsState> implements LocalModelsNotifier {
  _FrozenModels(super.state);

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

/// HANDOFF 6.9 `downloading`: X-ASR at 42 %, the default local text model waiting for Wi-Fi.
LocalModelsState _downloading() {
  final xasr = phoneModelFacts.pack('xasr')!;
  final text = phoneModelFacts.defaultTextPack!;
  return LocalModelsState(
    catalog: phoneModelFacts.packs,
    loaded: true,
    readyPacks: {vadPackId},
    batch: {vadPackId, xasr.id},
    jobs: {
      xasr.id: LocalModelStatus(
          phase: LocalModelPhase.downloading, doneBytes: (xasr.downloadBytes * .42).round(), totalBytes: xasr.downloadBytes),
      text.id: LocalModelStatus(phase: LocalModelPhase.waitingForWifi, doneBytes: 0, totalBytes: text.downloadBytes),
    },
  );
}

/// r1 ("Weekly product sync") and r2 transcribed on the phone last.
Future<void> _onPhone(AppDatabase db) async {
  for (final id in ['r1', 'r2']) {
    await db.insertUsageLog(UsageLogsCompanion.insert(
      operationType: 'transcription',
      model: AppConstants.transcriptionModelLocal,
      provider: 'local',
      costUsd: 0,
      recordingId: Value(id),
      createdAt: Value(DateTime.now()),
    ));
  }
}

final _phoneOnlyWithKey = <Override>[
  aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.phone)),
  cloudKeyReadyProvider.overrideWithValue(true),
];

void main() {
  forBothThemes('phone-home-download', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, overrides: [
      phoneAiSupportProvider.overrideWith((ref) async => true),
      localModelsProvider.overrideWith((ref) => _FrozenModels(_downloading())),
      aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.both)),
    ]);
    await h.settle(600);
    await h.shot('phone-home-download-$s');
  });

  forBothThemes('phone-home-marker', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, seedExtra: _onPhone, overrides: [
      phoneAiSupportProvider.overrideWith((ref) async => true),
      localModelsProvider.overrideWith((ref) => _FrozenModels(LocalModelsState(catalog: phoneModelFacts.packs, loaded: true))),
      aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.both)),
      speechPlaceProvider.overrideWithValue(JobPlace.phone),
    ]);
    await h.settle(600);
    // Down to "Weekly product sync" and the interview, made on the phone.
    await tester.drag(find.text('Study group — exam prep').first, const Offset(0, -420));
    await h.settle(800);
    await h.shot('phone-home-marker-$s');
  });

  forBothThemes('phone-ask-locked', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, overrides: _phoneOnlyWithKey);
    h.router.push(HoloRoutes.askAcross());
    await h.settle(1400);
    await h.shot('phone-ask-locked-$s');
  });

  forBothThemes('phone-ask-needs-key', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, overrides: [
      aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.phone)),
      cloudKeyReadyProvider.overrideWithValue(false),
    ]);
    h.router.push(HoloRoutes.askAcross());
    await h.settle(1400);
    await h.shot('phone-ask-needs-key-$s');
  });

  forBothThemes('phone-chat-locked', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, overrides: _phoneOnlyWithKey);
    h.router.push(HoloRoutes.transcript('r-emptychat', tab: RecordingTab.chat));
    await h.settle(1400);
    await h.shot('phone-chat-locked-$s');
  });

  forBothThemes('phone-search-locked', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, overrides: _phoneOnlyWithKey);
    await h.tapLabel('Search recordings');
    await tester.enterText(find.byType(EditableText).first, 'budget');
    await h.settle(900);
    await h.shot('phone-search-locked-$s');
  });
}
