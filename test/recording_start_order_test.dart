import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/services/recording_notification.dart';
import 'package:holo/features/recording/services/widget_toggle_service.dart';
import 'package:holo/features/recording/widgets/recorder_format.dart';
import 'package:holo/features/widgets/services/widget_data_service.dart';

/// Microphone without hardware: logs when it would start.
class _LoggingAudio extends AudioRecorderService {
  _LoggingAudio(this.log);
  final List<String> log;

  @override
  Future<bool> hasPermission() async => true;

  String? _path;

  @override
  Future<void> start(String path) async {
    _path = path;
    log.add('mic');
  }

  @override
  Future<String?> stop() async {
    final path = _path;
    if (path != null) await File(path).writeAsBytes(const [0]);
    return path;
  }
}

/// A warm widget tap once recorded with no notification: the microphone
/// started, the foreground service was refused from the background. The
/// microphone may only start after the service did, and holo hides only then.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const fgs = MethodChannel('flutter_foreground_task/methods');
  const hotkey = MethodChannel('holo/hotkey');
  final log = <String>[];
  var refuseService = false;
  var running = false;
  late Directory docs;
  late AppDatabase db;
  late HeadlessRecordingController controller;

  setUp(() async {
    log.clear();
    refuseService = false;
    running = false;
    docs = await Directory.systemTemp.createTemp('rec_order_');
    SharedPreferences.setMockInitialValues({});
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
    BackgroundWorkKeeper.stopGrace = Duration.zero;
    FlutterForegroundTask.resetStatic();
    initRecordingForegroundTask();
    FlutterForegroundTask.skipServiceResponseCheck = true;
    messenger.setMockMethodCallHandler(fgs, (call) async {
      switch (call.method) {
        case 'isRunningService':
          return running;
        case 'checkNotificationPermission':
          return NotificationPermission.granted.index;
        case 'startService':
          // What the plugin reports when Android refuses startForeground.
          if (refuseService) throw PlatformException(code: 'fgs', message: 'not allowed from background');
          running = true;
          log.add('service');
        case 'stopService':
          running = false;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => docs.path,
    );
    messenger.setMockMethodCallHandler(const MethodChannel('home_widget'), (call) async => true);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    controller = HeadlessRecordingController(_LoggingAudio(log), db, WidgetDataService(db));
  });

  tearDown(() async {
    controller.dispose();
    await db.close();
    for (final c in [fgs, hotkey, const MethodChannel('plugins.flutter.io/path_provider'), const MethodChannel('home_widget')]) {
      messenger.setMockMethodCallHandler(c, null);
    }
    await docs.delete(recursive: true);
  });

  test('the microphone starts only after the foreground service, with the pill’s title', () async {
    final before = recorderDefaultTitle(DateTime.now());
    expect(await controller.startRecording(), isTrue);
    expect(log, ['service', 'mic']);
    expect(controller.state.isActive, isTrue);
    final after = recorderDefaultTitle(DateTime.now());
    expect(controller.state.title, anyOf(before, after), reason: 'same title as a pill recording');
  });

  // QA: the Home row showed the stop time (8:50) of a recording titled
  // "Recording Nov 11, 8:47 AM". createdAt is when it started.
  test('the saved recording is dated when it started, not when it stopped', () async {
    // just_audio (the stop's duration probe): an inert player reporting 5 s.
    const audio = MethodChannel('com.ryanheise.just_audio.methods');
    messenger.setMockMethodCallHandler(audio, (call) async {
      if (call.method == 'init') {
        final id = (call.arguments as Map)['id'] as String;
        messenger.setMockMethodCallHandler(MethodChannel('com.ryanheise.just_audio.methods.$id'), (c) async {
          if (c.method == 'load') return {'duration': 5000000};
          return <String, dynamic>{};
        });
        for (final ch in ['com.ryanheise.just_audio.events.$id', 'com.ryanheise.just_audio.data.$id']) {
          messenger.setMockStreamHandler(EventChannel(ch), MockStreamHandler.inline(onListen: (_, _) {}));
        }
      }
      return <String, dynamic>{};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(audio, null));
    expect(await controller.startRecording(), isTrue);
    final started = DateTime.now();
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final id = await controller.stopRecording();
    final saved = (await db.getRecording(id!))!;
    // Stored to the second: the start's second, not the stop's (1.1 s+ later).
    expect(saved.createdAt.millisecondsSinceEpoch ~/ 1000, lessThanOrEqualTo(started.millisecondsSinceEpoch ~/ 1000));
    await Future<void>.delayed(const Duration(milliseconds: 50)); // the widget sync after the save
  });

  test('a refused foreground service records nothing and says why', () async {
    refuseService = true;
    await expectLater(controller.startRecording(), throwsA(isA<RecordingStartException>()));
    expect(log, isEmpty, reason: 'the microphone never started');
    expect(controller.state.isActive, isFalse);
    expect(running, isFalse);
  });

  group('widget toggle hides holo only after the start', () {
    final calls = <(String, Object?)>[];
    setUp(() {
      calls.clear();
      messenger.setMockMethodCallHandler(hotkey, (call) async {
        calls.add((call.method, call.arguments));
        return null;
      });
    });

    test('started: toggleDone(hide: true) comes after the service and the microphone', () async {
      final toggle = WidgetToggleService();
      final started = await toggle.startThenHide(() async {
        final ok = await controller.startRecording();
        log.add('started');
        expect(calls, isEmpty, reason: 'not hidden while starting');
        return ok;
      });
      expect(started, isTrue);
      expect(log, ['service', 'mic', 'started']);
      expect(calls, [('toggleDone', true)]);
    });

    test('refused: holo stays in front (toggleDone(hide: false)) and nothing records', () async {
      refuseService = true;
      final toggle = WidgetToggleService();
      await expectLater(toggle.startThenHide(controller.startRecording), throwsA(isA<RecordingStartException>()));
      expect(calls, [('toggleDone', false)]);
      expect(log, isEmpty);
    });
  });
}
