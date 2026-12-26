import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/recording/providers/recorder_sheet_provider.dart';
import 'package:holo/features/recording/providers/recording_provider.dart';
import 'package:holo/features/recording/screens/open_recorder.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/services/recording_journal.dart';
import 'package:holo/features/recording/services/stop_recording.dart';
import 'package:holo/features/recording/services/widget_toggle_service.dart';
import 'package:holo/features/recording/widgets/recorder_format.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/widgets/services/widget_data_service.dart';
import 'support/app_harness.dart';
import 'support/audio_tools_fakes.dart';
import 'support/platform_mocks.dart';

/// Microphone without hardware: logs when it would start.
class _LoggingAudio extends AudioRecorderService {
  _LoggingAudio(this.log);
  final List<String> log;

  /// The microphone is on once this completes (null: at once).
  Completer<void>? opening;

  /// Android's permission dialog, one answer per question (none left: granted).
  final permission = <Future<bool>>[];
  int asked = 0;

  @override
  Future<bool> hasPermission() async {
    asked++;
    return permission.isEmpty ? true : await permission.removeAt(0);
  }

  /// The recorder's stop gives no path.
  bool isPathLost = false;

  /// What a stop leaves at the path.
  Future<void> Function(File file) leave = (file) => file.writeAsBytes(const [0]);

  String? _path;

  @override
  Future<void> start(String path) async {
    _path = path;
    log.add('mic');
    await opening?.future;
  }

  @override
  Future<String?> stop() async {
    final path = _path;
    if (path != null) await leave(File(path));
    return isPathLost ? null : path;
  }
}

/// Every recording's size read fails.
final class _UnreadableSizes extends IOOverrides {
  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return path.endsWith('.m4a') ? _UnreadableSize(file) : file;
  }
}

class _UnreadableSize implements File {
  _UnreadableSize(this._file);
  final File _file;

  @override
  String get path => _file.path;
  @override
  Future<bool> exists() => _file.exists();
  @override
  Future<int> length() async => throw FileSystemException('length failed', path);
  @override
  Future<File> delete({bool recursive = false}) async => fail('audio deleted: $path');
  @override
  Future<File> writeAsBytes(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) =>
      _file.writeAsBytes(bytes, mode: mode, flush: flush);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A warm widget tap once recorded with no notification: the microphone
/// started, the foreground service was refused from the background. The
/// microphone may only start after the service did, and holo hides only then.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FakeForegroundTask fgs;
  const hotkey = MethodChannel('holo/hotkey');
  final log = <String>[];
  var refuseService = false;
  late Directory docs;
  late AppDatabase db;
  late HeadlessRecordingController controller;
  late _LoggingAudio audio;

  setUp(() async {
    log.clear();
    refuseService = false;
    docs = await Directory.systemTemp.createTemp('rec_order_');
    SharedPreferences.setMockInitialValues({});
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
    BackgroundWorkKeeper.stopGrace = Duration.zero;
    fgs = FakeForegroundTask()
      ..onStart = () {
        // What the plugin reports when Android refuses startForeground.
        if (refuseService) throw PlatformException(code: 'fgs', message: 'not allowed from background');
        log.add('service');
      }
      ..install();
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => docs.path,
    );
    messenger.setMockMethodCallHandler(const MethodChannel('home_widget'), (call) async => true);
    db = memoryDb();
    controller = HeadlessRecordingController(audio = _LoggingAudio(log), db, WidgetDataService(db));
  });

  tearDown(() async {
    controller.dispose();
    await db.close();
    fgs.uninstall();
    for (final c in [hotkey, const MethodChannel('plugins.flutter.io/path_provider'), const MethodChannel('home_widget')]) {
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
    mockJustAudio(duration: const Duration(seconds: 5));
    addTearDown(() => messenger.setMockMethodCallHandler(justAudioChannel, null));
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
    expect(fgs.running, isFalse);
  });

  group('a tap on the notification before the microphone is on', () {
    late Completer<void> opening;
    late Future<bool> start;

    /// The notification is up, the microphone still opens.
    Future<void> beginStart() async {
      mockJustAudio(duration: const Duration(seconds: 5));
      addTearDown(() => messenger.setMockMethodCallHandler(justAudioChannel, null));
      opening = audio.opening = Completer<void>();
      start = controller.startRecording();
      while (!log.contains('mic')) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(controller.state.isActive, isFalse);
      expect(fgs.running, isTrue);
    }

    Future<List<File>> audioFiles() async =>
        [for (final f in docs.listSync(recursive: true)) if (f is File && f.path.endsWith('.m4a')) f];

    test('Discard: no file, no row, no note and no notification are left', () async {
      await beginStart();
      final discard = controller.cancelRecording();
      opening.complete();
      expect(await start, isTrue);
      await discard;
      expect(controller.state.isActive, isFalse);
      expect(controller.state.lastEnd?.kind, RecordingEndKind.discarded);
      expect(await audioFiles(), isEmpty);
      expect(await db.select(db.recordings).get(), isEmpty);
      expect(await RecordingJournal.entries(), isEmpty);
      expect(fgs.running, isFalse);
    });

    test('Stop: saved like a Stop right after the start; a Discard tapped after it is too late', () async {
      await beginStart();
      final stop = controller.handleStopAction();
      final late = controller.cancelRecording();
      opening.complete();
      await Future.wait([start, stop, late]);
      expect(controller.state.isActive, isFalse);
      expect(controller.state.lastEnd?.kind, RecordingEndKind.saved);
      expect(await db.select(db.recordings).get(), hasLength(1));
      expect(await RecordingJournal.entries(), isEmpty);
      expect(fgs.running, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 50)); // the widget sync after the save
    });

    test('a second start joins the first: one microphone, one recording', () async {
      await beginStart();
      final second = controller.startRecording(title: 'Second');
      opening.complete();
      expect(await Future.wait([start, second]), [true, true]);
      expect(log, ['service', 'mic']);
      expect(controller.state.isActive, isTrue);
      expect(controller.state.title, isNot('Second'));
    });

    test('the start fails after the tap: its caller gets the error, and the next recording is not ended', () async {
      await beginStart();
      final discard = controller.cancelRecording();
      final failed = expectLater(start, throwsA(anything));
      opening.completeError(StateError('microphone in use'));
      await failed;
      await discard;
      expect(controller.state.isActive, isFalse);
      expect(fgs.running, isFalse);

      audio.opening = null;
      expect(await controller.startRecording(), isTrue);
      await pumpEventQueue();
      expect(controller.state.isActive, isTrue);
    });
  });

  group('a Stop with no audio in the file', () {
    late ProviderContainer c;
    late void Function() undoAudio;
    final widgetIsRecording = <Object?>[];

    setUp(() {
      undoAudio = useAudioTools(FakeAudioTools(lengthMs: (_) => 5000));
      widgetIsRecording.clear();
      messenger.setMockMethodCallHandler(const MethodChannel('home_widget'), (call) async {
        final args = call.arguments;
        if (call.method == 'saveWidgetData' && args is Map && args['id'] == 'widget_is_recording') {
          widgetIsRecording.add(args['data']);
        }
        return true;
      });
      SharedPreferences.setMockInitialValues({PrefKeys.autoTranscribe: true, PrefKeys.dataUseConsent: true});
      c = dbContainer(db, [audioRecorderServiceProvider.overrideWithValue(audio)]);
    });
    tearDown(() {
      c.dispose();
      undoAudio();
    });

    HeadlessRecordingController recorder() => c.read(headlessRecordingProvider.notifier);
    List<(String, String?)> said() => [for (final t in c.read(glassToastsProvider).toasts) (t.message, t.sub)];
    const nothing = ('Couldn’t save the recording', 'Nothing was recorded.');

    Future<void> expectNothingLeft() async {
      await Future<void>.delayed(const Duration(milliseconds: 50)); // the widget sync
      final state = c.read(headlessRecordingProvider);
      expect((state.isActive, state.lastEnd?.kind, state.lastEnd?.nothingRecorded), (false, RecordingEndKind.failed, true));
      expect(await db.select(db.recordings).get(), isEmpty);
      expect(await RecordingJournal.entries(), isEmpty);
      expect(docs.listSync(recursive: true).whereType<File>(), isEmpty);
      expect(c.read(backgroundTranscriptionProvider), isEmpty);
      expect(fgs.running, isFalse);
      expect(widgetIsRecording.last, isFalse);
    }

    for (final (what, leave) in [
      ('missing', (File f) async {}),
      ('empty', (File f) async => f.writeAsBytes(const [])),
    ]) {
      test('$what file, Stop in the notification: nothing saved or transcribed, said once', () async {
        audio.leave = leave;
        await recorder().startRecording();
        await recorder().handleStopAction();
        await expectNothingLeft();
        expect(said(), [nothing]);
      });
    }

    test('the widget’s Stop, and one before the microphone is on, say it too', () async {
      audio.leave = (_) async {};
      final toggle = WidgetToggleService();
      messenger.setMockMethodCallHandler(hotkey, (call) async => null);
      await recorder().startRecording();
      await toggleRecordingFromWidget(c, toggle, c.read(glassToastsProvider));
      await expectNothingLeft();
      expect(said(), [nothing]);

      c.read(glassToastsProvider).hideAll();
      final opening = audio.opening = Completer<void>();
      log.clear();
      final start = startRecorderRecording(c, c.read(glassToastsProvider));
      while (!log.contains('mic')) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      final stop = recorder().handleStopAction();
      opening.complete();
      expect(await start, isFalse);
      await stop;
      await expectNothingLeft();
      expect(said(), [nothing]);
    });

    test('with the recorder on screen or closing after its Stop, the recorder says it', () async {
      audio.leave = (_) async {};
      for (final flag in [recorderSheetOpenProvider, recorderFinishingProvider]) {
        await recorder().startRecording();
        c.read(flag.notifier).state = true;
        final result = await stopRecordingAndTranscribe(c.read, canAskPeople: true);
        expect(result, (id: null, transcribing: false, askPeople: false));
        expect(said(), isEmpty);
        c.read(flag.notifier).state = false;
      }
      await expectNothingLeft();
    });

    test('the recorder gives no path: the same end', () async {
      audio
        ..leave = ((_) async {})
        ..isPathLost = true;
      await recorder().startRecording();
      await recorder().stopRecording();
      await expectNothingLeft();
    });

    test('the recorder gives no path but there is audio: the note stays for the next start', () async {
      audio.isPathLost = true;
      await recorder().startRecording();
      final path = c.read(headlessRecordingProvider).recordingPath!;
      expect(await recorder().stopRecording(), isNull);
      expect(File(path).existsSync(), isTrue);
      expect((await RecordingJournal.entries()).single.path, path);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(widgetIsRecording.last, isFalse);
    });

    test('a file written just after the stop, or one whose size can’t be read, is saved', () async {
      audio.leave = (f) async =>
          unawaited(Future<void>.delayed(const Duration(milliseconds: 100), () => f.writeAsBytesSync(const [1, 2])));
      await recorder().startRecording();
      final late = await recorder().stopRecording(transcribing: false);
      final row = (await db.getRecording(late!))!;
      expect((row.fileSize, File(row.audioFilePath).existsSync()), (2, true));

      audio.leave = (f) => f.writeAsBytes(const [1, 2]);
      await recorder().startRecording();
      final unread = await IOOverrides.runWithIOOverrides(() => recorder().stopRecording(), _UnreadableSizes());
      expect(File((await db.getRecording(unread!))!.audioFilePath).lengthSync(), 2);
      expect(said(), isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
  });

  group('the microphone permission', () {
    test('a dialog Android dropped: the next tap asks again and records', () async {
      audio.permission.add(Completer<bool>().future);
      unawaited(controller.startRecording());
      await pumpEventQueue();
      expect(controller.isStarting, isFalse);
      expect(await controller.startRecording(folder: 'Work').timeout(const Duration(seconds: 2)), isTrue);
      expect((audio.asked, controller.state.isActive, controller.state.folder), (2, true, 'Work'));
    });

    test('two taps in a row: one recording, and both started it', () async {
      final answers = [Completer<bool>(), Completer<bool>()];
      audio.permission.addAll([for (final a in answers) a.future]);
      final taps = [controller.startRecording(), controller.startRecording()];
      for (final a in answers) {
        a.complete(true);
      }
      expect(await Future.wait(taps), [true, true]);
      expect(log, ['service', 'mic']);
    });

    test('an answer that comes after another tap’s recording ended starts nothing', () async {
      final late = Completer<bool>();
      audio.permission.add(late.future);
      final first = controller.startRecording();
      expect(await controller.startRecording(), isTrue);
      await controller.cancelRecording();
      late.complete(true);
      await first;
      expect(log, ['service', 'mic']);
      expect(controller.state.isActive, isFalse);
    });

    test('refused: nothing starts', () async {
      audio.permission.add(Future.value(false));
      expect(await controller.startRecording(), isFalse);
      expect(log, isEmpty);
      expect(controller.state.isActive, isFalse);
    });

    test('the folder is renamed while the dialog is open: the recording goes to the new name', () async {
      final answer = Completer<bool>();
      audio.permission.add(answer.future);
      final start = controller.startRecording(folder: 'Work');
      controller.folderMoved('Work', 'Office');
      answer.complete(true);
      await start;
      expect(controller.state.folder, 'Office');
    });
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

    test('tapped again before the microphone is on: one recording, stopped, and holo hides', () async {
      mockJustAudio(duration: const Duration(seconds: 5));
      addTearDown(() => messenger.setMockMethodCallHandler(justAudioChannel, null));
      final opening = audio.opening = Completer<void>();
      final c = ProviderContainer(overrides: [headlessRecordingProvider.overrideWith((ref) => controller)]);
      final toasts = GlassToasts();
      final toggle = WidgetToggleService();
      final first = toggleRecordingFromWidget(c, toggle, toasts);
      while (!log.contains('mic')) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      final second = toggleRecordingFromWidget(c, toggle, toasts);
      await pumpEventQueue();
      expect(calls, isEmpty, reason: 'in front until the microphone is on');
      opening.complete();
      await Future.wait([first, second]);
      expect(log, ['service', 'mic']);
      expect(controller.state.isActive, isFalse);
      expect(await db.select(db.recordings).get(), hasLength(1));
      expect(calls.last, ('toggleDone', true));
      expect(toasts.toasts, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 50)); // the widget sync after the save
    });
  });
}
