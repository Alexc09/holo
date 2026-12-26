// D2: a silent recording finishes as "No speech found" (notification and
// manager flag for the page's toast), and a recording opened as the first
// route (background-work notification on a cold start) has Home under it,
// so Back lands on Home instead of leaving the app.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/app_router.dart' show openAskFromOutside, openRecordingFromOutside;
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/job_notifications.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/home/screens/home_screen.dart';
import 'package:holo/features/recording/screens/recording_screen.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';
import 'package:holo/features/transcription/screens/transcript_viewer_screen.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

import 'screens/harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/app_harness.dart';
import 'support/seed.dart';

const _running = HeadlessRecordingState(status: HeadlessRecordingStatus.recording, title: 'Team sync');

void main() {
  group('silent recording', () {
    TranscriptionSegment seg(String text) => TranscriptionSegment(speaker: 'A', start: 0, end: 1, text: text);

    test('no segments, or only blank ones, is no speech', () {
      expect(hasNoSpeech([]), isTrue);
      expect(hasNoSpeech([seg(''), seg('  \n')]), isTrue);
      expect(hasNoSpeech([seg(''), seg('Hello')]), isFalse);
    });

    late List<Map<String, Object?>> posted;
    late Directory tmp;
    late AppDatabase db;
    late ProviderContainer container;
    final http = useFakeHttp();

    setUp(() async {
      posted = [];
      JobNotifications.post = (args) async => posted.add(args);
      JobNotifications.appVisible = () => false;
      http.requests.clear();
      mockStorage(prefs: {'auto_tag': false, 'data_use_consent': true}, keys: {'openai_api_key': 'sk-d2'});
      tmp = await Directory.systemTemp.createTemp('d2_silent_');
      final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(2048, 0));
      db = memoryDb();
      container = dbContainer(db);
      await seedRecording(db, 'r1', title: 'Quiet room', audioPath: audio.path, durationMs: 6000, fileSize: 2048);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
      await tmp.delete(recursive: true);
    });

    Future<TranscriptionTask> transcribe(Map<String, Object> reply) async {
      http.handler = (r) => r.uri.path == '/v1/audio/transcriptions'
          ? FakeReply.json(200, reply)
          : FakeReply.json(404, {'error': 'unexpected ${r.uri}'});
      final m = container.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('r1');
      final task = m.getTask('r1')!;
      await task.future;
      return task;
    }

    test('an empty transcript posts "No speech found" with the title, not "Transcript ready"', () async {
      final task = await transcribe({'text': '', 'segments': <Object>[]});
      expect(task.error, isNull);
      expect(task.noSpeech, isTrue);
      expect(posted.map((p) => (p['title'], p['text'])), [('No speech found', 'Quiet room')]);
    });

    test('a transcript with words still posts "Transcript ready"', () async {
      final task = await transcribe({
        'text': 'Hello there.',
        'segments': [
          {'speaker': 'A', 'start': 0.0, 'end': 1.0, 'text': 'Hello there.'},
        ],
      });
      expect(task.noSpeech, isFalse);
      expect(posted.map((p) => (p['title'], p['text'])), [('Transcript ready', 'Quiet room')]);
    });

    test('a silent result skips auto-tag and auto-summary even when both are on', () async {
      SharedPreferences.setMockInitialValues({
        'data_use_consent': true,
        'auto_tag': true,
        'auto_summary': true,
        'configured_tags': ['travel', 'work'],
      });
      // A blank line the old code would still have sent off to be tagged.
      final task = await transcribe({
        'text': ' ',
        'segments': [
          {'speaker': 'A', 'start': 0.0, 'end': 6.0, 'text': ' '},
        ],
      });
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(task.noSpeech, isTrue);
      expect(http.requests.map((r) => r.uri.path), ['/v1/audio/transcriptions'], reason: 'no tag or summary call');
      expect(container.read(backgroundSummaryProvider), isEmpty);
      expect((await db.getAllUsageLogs()).map((l) => l.operationType), ['transcription']);
    });

    test('"No speech found" replaces an earlier failure for the same recording', () async {
      await JobNotifications.transcriptFailed('r1', 'Quiet room');
      await JobNotifications.transcriptNoSpeech('r1', 'Quiet room');
      expect(posted[0]['id'], posted[1]['id']);
      expect(posted[1]['recordingId'], 'r1');
    });
  });

  group('recording opened as the first route', () {
    Future<void> run(WidgetTester tester, Future<void> Function() body) async {
      await loadAppFonts();
      try {
        await body();
      } finally {
        await ScreenHarness.finish(tester);
      }
    }

    testWidgets('cold start on /transcript/<id>: Home is underneath and Back lands on it', (tester) async {
      // What flutter_foreground_task's notification `route` extra becomes on
      // a cold start (FlutterActivity.getInitialRoute).
      tester.binding.platformDispatcher.defaultRouteNameTestValue = HoloRoutes.transcript('r1');
      addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
      await run(tester, () async {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
        expect(find.byType(TranscriptViewerScreen), findsOneWidget);
        expect(h.router.canPop(), isTrue, reason: 'nothing under the recording page');
        // The same recording's job notification tapped right after.
        openRecordingFromOutside(h.router, 'r1');
        await h.settle(600);
        expect(h.router.routerDelegate.currentConfiguration.matches.length, 2);

        await tester.binding.handlePopRoute();
        await h.settle(1200);
        expect(find.byType(TranscriptViewerScreen), findsNothing);
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(h.router.routerDelegate.currentConfiguration.uri.path, HoloRoutes.home);
      });
    });

    testWidgets('cold start on /record: the recorder opens over Home and Back lands on Home', (tester) async {
      // The recording notification's `notificationInitialRoute` on a cold start
      // (that notification only exists while a recording runs).
      tester.binding.platformDispatcher.defaultRouteNameTestValue = HoloRoutes.record;
      addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
      await run(tester, () async {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, recording: _running);
        expect(find.byType(RecordingScreen), findsOneWidget);
        expect(h.recorder.state.title, 'Team sync', reason: 'attached, not restarted');
        expect(h.router.canPop(), isTrue, reason: 'nothing under the recorder');

        await tester.binding.handlePopRoute();
        await h.settle(1500);
        expect(find.byType(RecordingScreen), findsNothing);
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(h.router.routerDelegate.currentConfiguration.uri.path, HoloRoutes.home);
      });
    });

    testWidgets('cold start on /record with nothing running: starts nothing, ends on Home', (tester) async {
      // A `route` extra from another app. Only the in-app opener may start a recording.
      tester.binding.platformDispatcher.defaultRouteNameTestValue = HoloRoutes.record;
      addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
      await run(tester, () async {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
        await h.settle(1500);
        expect(h.recorder.state.isActive, isFalse, reason: 'no recording started');
        expect(find.byType(RecordingScreen), findsNothing);
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(h.router.routerDelegate.currentConfiguration.uri.path, HoloRoutes.home);
      });
    });

    testWidgets('in-app push from Home still adds only the recording page', (tester) async {
      await run(tester, () async {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
        h.router.push(HoloRoutes.transcript('r1'));
        await h.settle(1200);
        expect(find.byType(TranscriptViewerScreen), findsOneWidget);
        expect(h.router.routerDelegate.currentConfiguration.matches.length, 2);

        await tester.binding.handlePopRoute();
        await h.settle(1200);
        expect(find.byType(TranscriptViewerScreen), findsNothing);
        expect(find.byType(HomeScreen), findsOneWidget);
      });
    });

    testWidgets('notification for the recording already on top: no second copy, one Back reaches Home', (tester) async {
      await run(tester, () async {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
        h.router.push(HoloRoutes.transcript('r1'));
        await h.settle(1200);
        openRecordingFromOutside(h.router, 'r1');
        await h.settle(1200);
        expect(h.router.routerDelegate.currentConfiguration.matches.length, 2);
        expect(find.byType(TranscriptViewerScreen), findsOneWidget);

        await tester.binding.handlePopRoute();
        await h.settle(1200);
        expect(find.byType(TranscriptViewerScreen), findsNothing);
        expect(find.byType(HomeScreen), findsOneWidget);
      });
    });

    testWidgets('the notification while Ask answers: opens Ask once, one Back reaches Home', (tester) async {
      await run(tester, () async {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
        openAskFromOutside(h.router);
        await h.settle(1200);
        openAskFromOutside(h.router);
        await h.settle(1200);
        final config = h.router.routerDelegate.currentConfiguration;
        expect(config.last.matchedLocation, HoloRoutes.askAcrossPath);
        expect(config.matches.length, 2);

        await tester.binding.handlePopRoute();
        await h.settle(1200);
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(h.router.routerDelegate.currentConfiguration.matches.length, 1);
      });
    });

    testWidgets('notification for a different recording still pushes it', (tester) async {
      await run(tester, () async {
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
        h.router.push(HoloRoutes.transcript('r1'));
        await h.settle(1200);
        openRecordingFromOutside(h.router, 'r-lecture');
        await h.settle(1200);
        final config = h.router.routerDelegate.currentConfiguration;
        expect(config.matches.length, 3);
        expect(config.last.matchedLocation, HoloRoutes.transcript('r-lecture'));

        await tester.binding.handlePopRoute();
        await h.settle(1200);
        expect(h.router.routerDelegate.currentConfiguration.last.matchedLocation, HoloRoutes.transcript('r1'));
      });
    });
  });
}
