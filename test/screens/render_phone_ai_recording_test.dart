// 1.1.8 render shots: phone AI on the recording page (HANDOFF 6.13).
// Light and midnight. A cloud user's recording page is checked against
// 1.1.7's own shots (render_recording_test), which this change must leave
// untouched.
@Tags(['screens'])
library;

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_model_store.dart' show vadPackId;
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart' show AiPlaceNotifier, cloudKeyReadyProvider;
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/transcription/providers/phone_ai_view.dart';
import 'package:holo/features/transcription/services/rough_notes_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'harness.dart';

class _FrozenModels extends StateNotifier<LocalModelsState> implements LocalModelsNotifier {
  _FrozenModels(super.state);

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

/// Rough notes held at part 3 of 9.
class _FrozenRough extends RoughNotesManager {
  _FrozenRough(super.ref) {
    final task = RoughNotesTask('r4')
      ..part = 3
      ..parts = 9;
    task.stopwatch.stop();
    state = {'r4': task};
  }
}

LocalModelsState _ready() => LocalModelsState(
      catalog: phoneModelFacts.packs,
      loaded: true,
      readyPacks: {for (final p in phoneModelFacts.packs) p.id},
    );

/// HANDOFF 6.9 `downloading`: X-ASR at 42 %.
LocalModelsState _downloading() {
  final xasr = phoneModelFacts.pack('xasr')!;
  return LocalModelsState(
    catalog: phoneModelFacts.packs,
    loaded: true,
    readyPacks: {vadPackId, phoneModelFacts.defaultTextPack!.id},
    batch: {vadPackId, xasr.id},
    jobs: {
      xasr.id: LocalModelStatus(
          phase: LocalModelPhase.downloading, doneBytes: (xasr.downloadBytes * .42).round(), totalBytes: xasr.downloadBytes),
    },
  );
}

/// r1 ("Weekly product sync") transcribed and tagged on the phone.
Future<void> Function(AppDatabase) _r1OnPhone({bool miss = false}) => (db) async {
      await (db.delete(db.usageLogs)..where((t) => t.recordingId.equals('r1'))).go();
      for (final (op, model) in [('transcription', AppConstants.transcriptionModelLocal), ('tagging', AppConstants.tagModelLocal)]) {
        await db.insertUsageLog(UsageLogsCompanion.insert(
          operationType: op,
          model: model,
          provider: 'local',
          costUsd: 0,
          recordingId: const Value('r1'),
        ));
      }
      if (miss) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(PrefKeys.localRecordingNotes, '{"r1": ["littleSpeech"]}');
      }
    };

List<Override> _place(AiPlace place, {bool keyReady = true, LocalModelsState? models}) => [
      aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(place)),
      cloudKeyReadyProvider.overrideWithValue(keyReady),
      localModelsProvider.overrideWith((ref) => _FrozenModels(models ?? _ready())),
    ];

String _route(String id, RecordingTab tab) => HoloRoutes.transcript(id, tab: tab);

void main() {
  forBothThemes('phone-rec-source', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester,
        theme: theme, route: _route('r1', RecordingTab.transcript), seedExtra: _r1OnPhone(), overrides: _place(AiPlace.both));
    await h.settle(800);
    await h.shot('phone-rec-source-$s');
  });

  forBothThemes('phone-rec-miss', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester,
        theme: theme,
        route: _route('r1', RecordingTab.transcript),
        seedExtra: _r1OnPhone(miss: true),
        overrides: _place(AiPlace.both));
    await h.settle(800);
    await h.shot('phone-rec-miss-$s');
  });

  forBothThemes('phone-rec-transcribe', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester,
        theme: theme, route: _route('r8', RecordingTab.transcript), overrides: _place(AiPlace.both));
    await h.settle(800);
    await h.shot('phone-rec-transcribe-$s');
  });

  forBothThemes('phone-rec-downloading', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester,
        theme: theme,
        route: _route('r8', RecordingTab.transcript),
        overrides: _place(AiPlace.phone, models: _downloading()));
    await h.settle(800);
    await h.shot('phone-rec-downloading-$s');
  });

  forBothThemes('phone-rec-rough-offer', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester,
        theme: theme, route: _route('r4', RecordingTab.summary), overrides: _place(AiPlace.phone));
    await h.settle(800);
    await h.shot('phone-rec-rough-offer-$s');
  });

  forBothThemes('phone-rec-rough-working', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _route('r4', RecordingTab.summary), overrides: [
      ..._place(AiPlace.phone),
      roughNotesProvider.overrideWith(_FrozenRough.new),
    ]);
    await h.settle(800);
    await h.shot('phone-rec-rough-working-$s');
  });

  forBothThemes('phone-rec-where', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester,
        theme: theme, route: _route('r1', RecordingTab.transcript), seedExtra: _r1OnPhone(), overrides: _place(AiPlace.both));
    await h.settle(800);
    await h.tapLabel('More');
    await h.tapText('Transcribe again', settleMs: 1200);
    await h.shot('phone-rec-where-$s');
  });

  forBothThemes('phone-rec-cost', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester,
        theme: theme, route: _route('r1', RecordingTab.transcript), seedExtra: _r1OnPhone(), overrides: _place(AiPlace.both));
    await h.settle(800);
    await h.tapLabel('More');
    await h.tapText('Details and cost', settleMs: 1200);
    await h.shot('phone-rec-cost-$s');
  });
}
