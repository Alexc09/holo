// holo 1.1.2 old-Android QA (Android 7.0 / API 24 and Android 10 / API 29):
// notification Allow before Android 13, storage access for picked folders
// on Android 10 and older, the frozen notification after a killed process,
// and Play on an unreadable file.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart' show TaskStarter;
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/notification_access.dart';
import 'package:holo/core/services/storage_access.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/transcription/widgets/audio_player_bar.dart';

import 'd2_background_keeper_test.dart' show FakeBackend, settle;

/// A backend whose isRunning answers only when [gate] completes, so a test
/// can start a recording while the keeper is asking Android.
class _SlowBackend extends FakeBackend {
  Future<void> gate = Future.value();
  @override
  Future<bool> get isRunning async {
    await gate;
    return running;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NotificationAccess.ask (the one Allow)', () {
    late List<String> calls;
    late PermissionStatus status;

    setUp(() {
      calls = [];
      status = PermissionStatus.denied;
      NotificationAccess.status = () async => status;
      NotificationAccess.request = () async {
        calls.add('request');
        return status;
      };
      NotificationAccess.openSettings = () async => calls.add('settings');
    });

    test('Android 13+: asks while Android still shows its prompt', () async {
      NotificationAccess.sdkInt = () async => 34;
      expect(await NotificationAccess.ask(), NotificationAsk.denied);
      expect(calls, ['request']);
    });

    test('Android 13+, "Don’t allow" twice: opens the notification settings', () async {
      NotificationAccess.sdkInt = () async => 34;
      status = PermissionStatus.permanentlyDenied;
      expect(await NotificationAccess.ask(), NotificationAsk.openedSettings);
      expect(calls, ['settings']);
    });

    for (final sdk in [24, 29, 32]) {
      test('API $sdk (no prompt, status plain "denied"): opens the notification settings', () async {
        NotificationAccess.sdkInt = () async => sdk;
        expect(await NotificationAccess.ask(), NotificationAsk.openedSettings);
        expect(calls, ['settings'], reason: 'a request would show nothing');
      });
    }

    test('already allowed: nothing to do', () async {
      NotificationAccess.sdkInt = () async => 24;
      status = PermissionStatus.granted;
      expect(await NotificationAccess.ask(), NotificationAsk.granted);
      expect(calls, isEmpty);
    });

    test('unknown API level: keeps the Android 13+ behaviour', () async {
      NotificationAccess.sdkInt = () async => null;
      await NotificationAccess.ask();
      expect(calls, ['request']);
    });
  });

  group('StorageAccess.ensure (recordings folder, Save to phone)', () {
    late int requests;
    late PermissionStatus answer;

    setUp(() {
      requests = 0;
      answer = PermissionStatus.granted;
      StorageAccess.request = () async {
        requests++;
        return answer;
      };
    });

    for (final sdk in [30, 33, 36]) {
      test('Android 11+ (API $sdk): never asks, unchanged', () async {
        StorageAccess.sdkInt = () async => sdk;
        answer = PermissionStatus.denied;
        expect(await StorageAccess.ensure(), StorageAccessResult.granted);
        expect(requests, 0);
      });
    }

    for (final sdk in [24, 29]) {
      test('API $sdk: asks for storage before the folder pick', () async {
        StorageAccess.sdkInt = () async => sdk;
        expect(await StorageAccess.ensure(), StorageAccessResult.granted);
        expect(requests, 1);
      });
    }

    test('API 29, refused: denied; refused for good: permanently denied (Open settings)', () async {
      StorageAccess.sdkInt = () async => 29;
      answer = PermissionStatus.denied;
      expect(await StorageAccess.ensure(), StorageAccessResult.denied);
      answer = PermissionStatus.permanentlyDenied;
      expect(await StorageAccess.ensure(), StorageAccessResult.permanentlyDenied);
    });

    test('the refusal toast names the permission, not "pick a folder in Download"', () {
      expect(storageDeniedTitle, 'Storage permission is needed to save in that folder');
      expect(storageDeniedTitle, isNot(contains('Download')));
    });
  });

  group('leftover foreground service after a killed process', () {
    late _SlowBackend backend;

    setUp(() async {
      await BackgroundWorkKeeper.resetForTest();
      backend = _SlowBackend();
      BackgroundWorkKeeper.backend = backend;
      BackgroundWorkKeeper.minUpdateInterval = Duration.zero;
      BackgroundWorkKeeper.stopGrace = Duration.zero;
    });

    test('running with no recording and no job: stopped (the frozen notification goes)', () async {
      backend.running = true; // restarted by Android, still saying "Transcribing…"
      await BackgroundWorkKeeper.stopLeftoverService();
      expect(backend.calls, ['stop']);
      expect(backend.running, isFalse);
    });

    test('not running: nothing to do', () async {
      await BackgroundWorkKeeper.stopLeftoverService();
      expect(backend.calls, isEmpty);
    });

    test('a job of this run holds it: kept', () async {
      backend.running = true;
      await BackgroundWorkKeeper.begin('transcribe:r1', 'Transcribing “A”', recordingId: 'r1');
      await BackgroundWorkKeeper.stopLeftoverService();
      await settle();
      expect(backend.calls, isNot(contains('stop')));
      expect(backend.running, isTrue);
    });

    test('a recording that is starting holds it: kept', () async {
      backend.running = true;
      await BackgroundWorkKeeper.setRecordingActive(true);
      await BackgroundWorkKeeper.stopLeftoverService();
      expect(backend.calls, isEmpty);
    });

    test('a recording that starts while the keeper asks Android: kept', () async {
      backend.running = true;
      final release = Completer<void>();
      backend.gate = release.future;
      final cleanup = BackgroundWorkKeeper.stopLeftoverService();
      await settle(5);
      await BackgroundWorkKeeper.setRecordingActive(true); // widget toggle at cold start
      release.complete();
      await cleanup;
      expect(backend.calls, isEmpty);
      expect(backend.running, isTrue);
    });

    test('a task started by Android itself stops its service; one holo started keeps it', () {
      expect(stopsOnStart(TaskStarter.system), isTrue);
      expect(stopsOnStart(TaskStarter.developer), isFalse);
    });
  });

  group('Play on an unreadable file', () {
    testWidgets('says “Can’t open this recording’s audio” instead of doing nothing', (tester) async {
      final toasts = GlassToasts();
      await tester.pumpWidget(MaterialApp(
        home: GlassToastsScope(
          controller: toasts,
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => togglePlayback(context, () async => throw Exception('(0) Source error')),
              child: const Text('play'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('play'));
      await tester.pump();
      final t = toasts.toasts.single;
      expect((t.message, t.sub, t.kind), (cantOpenAudioTitle, cantOpenAudioSub, ToastKind.error));
      expect(cantOpenAudioTitle, 'Can’t open this recording’s audio');
    });

    testWidgets('a readable file plays with no toast', (tester) async {
      final toasts = GlassToasts();
      var played = false;
      await tester.pumpWidget(MaterialApp(
        home: GlassToastsScope(
          controller: toasts,
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => togglePlayback(context, () async => played = true),
              child: const Text('play'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('play'));
      await tester.pump();
      expect(played, isTrue);
      expect(toasts.toasts, isEmpty);
    });
  });
}
