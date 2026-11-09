import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/services/background_work_keeper.dart';
import 'package:vesper/features/recording/services/recording_notification.dart';

/// Drives the real recorder start/stop and the keeper's plugin backend
/// through a fake `flutter_foreground_task/methods` channel, to check which
/// service types the recorder asks for and that the hand-over still works.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_foreground_task/methods');
  final calls = <MethodCall>[];
  var running = false;

  List<String> names() => calls.map((c) => c.method).where((m) => m != 'isRunningService').toList();
  List<Object?> typesOf(MethodCall c) => (c.arguments as Map)['serviceTypes'] as List<Object?>;
  Iterable<MethodCall> starts() => calls.where((c) => c.method == 'startService');

  setUp(() async {
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
    BackgroundWorkKeeper.minUpdateInterval = Duration.zero;
    BackgroundWorkKeeper.stopGrace = Duration.zero;
    FlutterForegroundTask.resetStatic();
    initRecordingForegroundTask();
    FlutterForegroundTask.skipServiceResponseCheck = true;
    calls.clear();
    running = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'isRunningService':
          return running;
        case 'checkNotificationPermission':
          return NotificationPermission.granted.index;
        case 'startService':
          running = true;
        case 'stopService':
          running = false;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('the recorder starts the service as microphone only', () async {
    await startRecordingNotification();
    expect(starts(), hasLength(1));
    expect(typesOf(starts().single), [ForegroundServiceTypes.microphone.rawValue]);
  });

  test('a keeper-held dataSync service is restarted as microphone, then handed back on stop', () async {
    await BackgroundWorkKeeper.begin('transcribe:r1', 'Transcribing “A”', recordingId: 'r1');
    expect(typesOf(starts().single), [ForegroundServiceTypes.dataSync.rawValue]);

    await startRecordingNotification();
    expect(names(), ['startService', 'checkNotificationPermission', 'stopService', 'startService'],
        reason: 'the keeper service is stopped before the recorder starts its own');
    expect(typesOf(starts().last), [ForegroundServiceTypes.microphone.rawValue]);

    calls.clear();
    await stopRecordingNotification();
    expect(names(), ['updateService'], reason: 'hand-over keeps the running service (no stop, no restart)');
    expect(running, isTrue);
    final update = calls.firstWhere((c) => c.method == 'updateService').arguments as Map;
    expect(update['notificationContentTitle'], BackgroundWorkKeeper.title);
    expect(update['notificationContentText'], 'Transcribing “A”');
    expect(update['buttons'], isEmpty, reason: 'the recording buttons are cleared');
    expect(BackgroundWorkKeeper.shownText, 'Transcribing “A”');

    calls.clear();
    await BackgroundWorkKeeper.end('transcribe:r1');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(names(), ['stopService']);
    expect(running, isFalse);
  });

  test('a recording that stops with nothing queued stops the service', () async {
    await startRecordingNotification();
    calls.clear();
    await stopRecordingNotification();
    expect(names(), ['stopService']);
    expect(running, isFalse);
  });

  test('a job queued after the hand-over starts a fresh dataSync service', () async {
    await startRecordingNotification();
    await stopRecordingNotification();
    calls.clear();
    await BackgroundWorkKeeper.begin('transcribe:r2', 'Transcribing “B”', recordingId: 'r2');
    expect(typesOf(starts().single), [ForegroundServiceTypes.dataSync.rawValue]);
  });
}
