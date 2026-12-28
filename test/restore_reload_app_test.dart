// iPhone, after a restore: "Reload holo" builds the whole app a second time in
// the same process (InPlaceReload, main.dart). This test reloads the real
// HoloApp, so anything in it that can only be set up once fails here.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/app.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/app_router.dart';
import 'package:holo/core/services/app_restart.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/widgets/in_place_reload.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/recording/providers/recording_provider.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/services/recording_journal.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

import 'support/app_harness.dart';
import 'support/fakes.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

void main() {
  testWidgets('Reload holo shows Home with the restored library, twice in a row', (tester) async {
    phoneWidth(tester, 400);
    installChannelMocks();

    // One library per start of the app: what was there, then two restores.
    final titles = ['Before the restore', 'First restore', 'Second restore'];
    final dbs = <AppDatabase>[];
    mockStorage(prefs: {PrefKeys.onboardingComplete: true});
    await tester.runAsync(() async {
      for (final title in titles) {
        final db = memoryDb();
        await seedRecording(db, 'r1', title: title);
        dbs.add(db);
      }
    });

    var start = 0;
    await tester.pumpWidget(InPlaceReload(
      prepare: () async => start++,
      builder: (_) {
        final db = dbs[start];
        final audio = FakeAudioRecorderService();
        return ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            interruptedJobsRecoveryProvider.overrideWith((ref) async => 0),
            interruptedRecordingsRecoveryProvider.overrideWith((ref) async => const []),
            headlessRecordingProvider.overrideWith((ref) => FakeRecorder(db, audio)),
            audioRecorderServiceProvider.overrideWithValue(audio),
            connectivitySourceProvider.overrideWithValue(FakeConnectivity(online: true)),
          ],
          child: const HoloApp(),
        );
      },
    ));
    await settleAsync(tester);
    expect(find.text(titles[0]), findsOneWidget);

    for (var i = 1; i < titles.length; i++) {
      // Away from Home, as a restore starts in Settings.
      appRouter.push(HoloRoutes.settings);
      await settleAsync(tester);
      final before = appRouter;

      await tester.runAsync(AppRestart.inPlaceReload!);
      await settleAsync(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(appRouter, isNot(same(before)));
      expect(find.text(titles[i]), findsOneWidget);
      expect(find.text(titles[i - 1]), findsNothing);
    }

    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.runAsync(() async {
      for (final db in dbs) {
        await db.close();
      }
    });
  });
}
