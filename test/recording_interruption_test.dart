// A phone call (or another app that takes the microphone) during a recording:
// holo shows "Paused", the timer stands still, and the recording goes on by
// itself afterwards. A pause of the user's own stays.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/services/microphone_watch.dart';
import 'package:holo/features/recording/services/recording_pieces.dart';
import 'package:holo/features/widgets/services/widget_data_service.dart';

import 'support/app_harness.dart';
import 'support/audio_tools_fakes.dart';
import 'support/platform_mocks.dart';

/// The phone: tells when the sound goes and comes back.
class _Phone extends MicrophoneWatch {
  final calls = <String>[];

  /// A call is on when the recording starts.
  bool isBusyAtStart = false;

  @override
  Future<void> start() async {
    calls.add('start');
    if (isBusyAtStart) onSoundLost!(true);
  }

  @override
  Future<void> newRecorder() async => calls.add('newRecorder');

  /// iOS refuses to give the microphone back.
  bool isKeeping = false;

  @override
  Future<void> takeBack() async {
    calls.add('takeBack');
    if (isKeeping) throw PlatformException(code: '560557684');
  }

  @override
  Future<void> stop() async => calls.add('stop');
}

/// The plugin's recorder without a microphone; [heard] runs while it records.
class _Recorder implements AudioRecorder {
  _Recorder(this.log, this.heard, {this.isDeaf = false, this.writes = true});
  final List<String> log;
  final Stopwatch heard;

  /// It gets no sound, as an iPhone's during a call.
  bool isDeaf;

  /// Puts something in its file, as a recorder that gets sound does.
  final bool writes;

  /// Set: a resume is reported as done, but the recorder is gone.
  bool isGone = false;

  /// iOS refuses its resume: reported as done, but it hears nothing and its
  /// level stays at the last one.
  bool isStuck = false;
  int _reads = 0;
  String? _path;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    _path = path;
    log.add('start');
    File(path).writeAsBytesSync([if (writes) 1]);
    heard.start();
  }

  @override
  Future<void> pause() async {
    log.add('pause');
    heard.stop();
  }

  @override
  Future<void> resume() async {
    log.add('resume');
    if (!isGone && !isStuck) heard.start();
  }

  @override
  Future<bool> isRecording() async => !isGone;

  @override
  Future<String?> stop() async {
    log.add('stop');
    heard.stop();
    return _path;
  }

  @override
  Future<void> dispose() async {}

  @override
  Future<Amplitude> getAmplitude() async {
    if (!isStuck) _reads++;
    return Amplitude(current: isDeaf ? -160 : -30 - (_reads % 7) / 10, max: 0);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  const homeWidget = MethodChannel('home_widget');

  late Directory root;
  late AppDatabase db;
  late FakeForegroundTask fgs;
  late void Function() undoTools;
  late Future<String> Function() oldRoot;
  late bool Function() oldInPieces;
  late _Phone phone;
  late List<String> log;
  late Stopwatch heard;
  late List<_Recorder> recorders;
  late AudioRecorderService audio;
  late HeadlessRecordingController controller;

  /// Makes the recorder and the controller; [make] is the n-th recorder.
  void build({bool isIphone = false, _Recorder Function(int n)? make}) {
    audio = AudioRecorderService(
      microphone: phone,
      overlapPieces: isIphone,
      createRecorder: () {
        final r = make?.call(recorders.length + 1) ?? _Recorder(log, heard);
        recorders.add(r);
        return r;
      },
    )
      ..pieceTick = const Duration(milliseconds: 10)
      ..pieceLength = const Duration(hours: 1);
    controller = HeadlessRecordingController(audio, db, WidgetDataService(db));
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('rec_interrupted_');
    SharedPreferences.setMockInitialValues({});
    oldRoot = recordingPiecesRoot;
    oldInPieces = recordsInPieces;
    recordingPiecesRoot = () async => p.join(root.path, 'pieces');
    recordsInPieces = () => true;
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
    BackgroundWorkKeeper.stopGrace = Duration.zero;
    fgs = FakeForegroundTask()..install();
    messenger.setMockMethodCallHandler(pathProvider, (call) async => root.path);
    messenger.setMockMethodCallHandler(homeWidget, (call) async => true);
    undoTools = useAudioTools(FakeAudioTools());
    db = memoryDb();
    phone = _Phone();
    log = [];
    heard = Stopwatch();
    recorders = [];
  });

  tearDown(() async {
    controller.dispose();
    await audio.dispose();
    await db.close();
    undoTools();
    fgs.uninstall();
    messenger.setMockMethodCallHandler(pathProvider, null);
    messenger.setMockMethodCallHandler(homeWidget, null);
    recordingPiecesRoot = oldRoot;
    recordsInPieces = oldInPieces;
    await root.delete(recursive: true);
  });

  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await wait(5);
    }
    expect(done(), isTrue, reason: 'still waiting after 2 s; the recorder did: $log');
  }

  Future<void> sound({required bool lost}) async {
    phone.onSoundLost!(lost);
    await wait(30);
  }

  bool isPaused() => controller.state.isPaused;
  bool isRecording() => controller.state.status == HeadlessRecordingStatus.recording;

  /// The text the notification shows now.
  String notification() =>
      ((fgs.calls.lastWhere((c) => c.method == 'updateService').arguments as Map)['notificationContentText']) as String;

  test('a call: paused everywhere, the timer stands still, then it goes on by itself; twice', () async {
    build();
    await controller.startRecording();
    for (var call = 1; call <= 2; call++) {
      await wait(600);
      await sound(lost: true);
      expect((isPaused(), notification().startsWith('Paused')), (true, true), reason: 'call $call');
      final elapsed = controller.state.elapsed;
      final recorded = heard.elapsed;
      await wait(700);
      expect((controller.state.elapsed, heard.elapsed), (elapsed, recorded), reason: 'call $call');
      await sound(lost: false);
      expect((isRecording(), notification().startsWith('Paused')), (true, false), reason: 'after call $call');
    }
    await wait(600);
    expect(log, ['start', 'pause', 'resume', 'pause', 'resume']);
    expect((controller.state.elapsed - heard.elapsed).inMilliseconds.abs(), lessThan(550),
        reason: 'the timer is shown every 500 ms and counts what was recorded');
    expect(controller.state.elapsed, greaterThan(const Duration(milliseconds: 1200)));
    await controller.cancelRecording();
  });

  test('a call already on when the recording starts', () async {
    build();
    phone.isBusyAtStart = true;
    await controller.startRecording();
    await wait(30);
    expect(isPaused(), isTrue);
    await sound(lost: false);
    expect(isRecording(), isTrue);
    await controller.cancelRecording();
  });

  group('the user\'s own choice wins', () {
    test('paused before the call: still paused after it', () async {
      build();
      await controller.startRecording();
      await controller.togglePause();
      await sound(lost: true);
      expect(controller.state.isWaitingForSound, isFalse);
      await sound(lost: false);
      expect(isPaused(), isTrue);
      expect(log, ['start', 'pause']);
      await controller.cancelRecording();
    });

    test('Pause tapped just as the call pauses it: that is the user\'s pause, and it stays', () async {
      build();
      await controller.startRecording();
      phone.onSoundLost!(true);
      await controller.togglePause();
      expect(isPaused(), isTrue);
      await sound(lost: false);
      expect(isPaused(), isTrue);
      await controller.cancelRecording();
    });

    test('Resume while the phone lets it hear during the call, then Pause: still paused after it', () async {
      build();
      await controller.startRecording();
      await sound(lost: true);
      await controller.togglePause();
      expect(isRecording(), isTrue);
      await controller.togglePause();
      await sound(lost: false);
      expect(isPaused(), isTrue);
      await controller.cancelRecording();
    });

    test('Stop during the call: saved, and nothing starts again', () async {
      build();
      await controller.startRecording();
      await sound(lost: true);
      final id = controller.stopRecording().timeout(const Duration(seconds: 5));
      await sound(lost: false); // The call ends while it is being saved.
      expect(await id, isNotNull);
      expect((controller.state.isActive, phone.calls.last), (false, 'stop'));
      expect(log, ['start', 'pause', 'stop']);
    });

    test('Discard during the call: gone, and nothing starts again', () async {
      build();
      await controller.startRecording();
      await sound(lost: true);
      final discarded = controller.cancelRecording().timeout(const Duration(seconds: 5));
      await sound(lost: false);
      await discarded;
      expect(controller.state.lastEnd!.kind, RecordingEndKind.discarded);
      expect(log, ['start', 'pause', 'stop']);
    });
  });

  test('the recorder is gone after the call: it still says Paused, and Stop saves what there is', () async {
    build();
    await controller.startRecording();
    await sound(lost: true);
    recorders.last.isGone = true;
    await sound(lost: false);
    expect((isPaused(), notification().startsWith('Paused')), (true, true));
    await controller.togglePause();
    expect(isPaused(), isTrue, reason: 'no timer without sound');
    expect(await controller.stopRecording(), isNotNull);
  });

  for (final isIphone in [false, true]) {
    test('Resume during the call hears nothing (${isIphone ? 'iPhone' : 'Android'}): paused, and it goes on by itself '
        'after it', () async {
      build(isIphone: isIphone);
      await controller.startRecording();
      recorders.last.isDeaf = true;
      await sound(lost: true);
      await controller.togglePause();
      expect((isPaused(), controller.state.isWaitingForSound), (true, true), reason: 'no timer without sound');
      recorders.last.isDeaf = false;
      await sound(lost: false);
      await until(isRecording);
      expect(controller.state.isWaitingForSound, isFalse);
      await controller.cancelRecording();
    });
  }

  group('iPhone refuses to resume after the interruption', () {
    void goTo(List<AppLifecycleState> states) =>
        states.forEach(TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged);
    void leave() => goTo([AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    void comeBack() => goTo([AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);

    setUp(() => goTo([AppLifecycleState.resumed]));

    Future<void> interrupted({List<int> retriesMs = const [50]}) async {
      build(isIphone: true);
      controller.resumeRetries = [for (final ms in retriesMs) Duration(milliseconds: ms)];
      await controller.startRecording();
      await sound(lost: true);
      recorders.last.isStuck = true;
    }

    (bool, bool) shown() => (isPaused(), controller.state.isWaitingForSound);

    test('still Paused, no timer; it tries again by itself until it hears something', () async {
      await interrupted(retriesMs: [50, 50, 50, 50]);
      final elapsed = controller.state.elapsed;
      await sound(lost: false);
      await until(() => log.where((l) => l == 'resume').length == 2);
      expect((shown(), controller.state.elapsed), ((true, true), elapsed));
      recorders.last.isStuck = false;
      await until(isRecording);
      expect(shown(), (false, false));
      await controller.cancelRecording();
    });

    test('the microphone is taken back before each resume after an interruption, and only then', () async {
      build(isIphone: true);
      controller.resumeRetries = const [Duration(milliseconds: 50)];
      await controller.startRecording();
      await controller.togglePause();
      await controller.togglePause();
      expect((isRecording(), phone.calls.join(' ')), (true, 'start'), reason: 'the user\'s own Pause and Resume');

      phone.isKeeping = true;
      await sound(lost: true);
      final resumes = log.where((l) => l == 'resume').length;
      await sound(lost: false);
      expect((shown(), phone.calls.join(' ')), ((true, true), 'start takeBack'));
      expect(log.where((l) => l == 'resume').length, resumes, reason: 'no resume without the microphone');
      phone.isKeeping = false;
      await until(isRecording);
      expect(phone.calls, ['start', 'takeBack', 'takeBack']);

      await controller.togglePause();
      await controller.togglePause();
      expect((isRecording(), phone.calls.length), (true, 3), reason: 'the interruption is over');
      await controller.cancelRecording();
    });

    test('refused every time off screen: it goes on when holo is opened again', () async {
      await interrupted();
      leave();
      await sound(lost: false);
      await until(() => log.where((l) => l == 'pause').length == 3);
      await wait(200);
      expect((shown(), log.where((l) => l == 'resume').length), ((true, true), 2), reason: 'no endless tries');
      recorders.last.isStuck = false;
      comeBack();
      await until(isRecording);
      await controller.cancelRecording();
    });

    test('iOS never told that the interruption is over: opening holo goes on', () async {
      await interrupted();
      leave();
      recorders.last.isStuck = false;
      comeBack();
      await until(isRecording);
      expect(audio.isSoundLost, isFalse);
      await controller.cancelRecording();
    });

    test('refused every time in front: the screen asks for Resume, and that works', () async {
      await interrupted();
      await sound(lost: false);
      await until(() => shown() == (true, false));
      recorders.last.isStuck = false;
      await controller.togglePause();
      expect(isRecording(), isTrue);
      await controller.cancelRecording();
    });

    test('a pause of the user\'s own is not ended by opening holo', () async {
      await interrupted();
      recorders.last.isStuck = false;
      await controller.togglePause(); // Resumed by the user...
      await controller.togglePause(); // ...who then pauses.
      leave();
      comeBack();
      await wait(300);
      expect(shown(), (true, false));
      await controller.cancelRecording();
    });

    test('Stop between two tries: saved, and nothing starts again', () async {
      await interrupted();
      await sound(lost: false);
      await until(() => log.where((l) => l == 'pause').length == 2);
      expect(await controller.stopRecording(), isNotNull);
      final done = log.length;
      await wait(200);
      expect((log.length, controller.state.isActive), (done, false));
    });
  });

  group('iPhone', () {
    test('a call in the middle of the switch to the next piece: paused, not ended', () async {
      build(isIphone: true, make: (n) => _Recorder(log, heard, isDeaf: n == 3, writes: false));
      audio.pieceLength = const Duration(milliseconds: 100);
      await controller.startRecording(); // Recorder 1 only asks for the permission.
      await until(() => recorders.length == 3);
      await sound(lost: true);
      await until(isPaused);
      audio.pieceLength = const Duration(hours: 1);
      await sound(lost: false);
      await until(isRecording);
      expect(recorders.length, 3, reason: 'the piece before goes on');
      await controller.cancelRecording();
    });
  });

  test('Android: the next piece is not started during the call, and is after it', () async {
    build();
    audio.pieceLength = const Duration(milliseconds: 200);
    await controller.startRecording();
    await sound(lost: true);
    await wait(400);
    expect(log, ['start', 'pause']);
    await sound(lost: false);
    await until(() => log.length >= 5);
    expect(log.take(5), ['start', 'pause', 'resume', 'stop', 'start']);
    expect(phone.calls, contains('newRecorder'));
    // And a call during the second piece.
    audio.pieceLength = const Duration(hours: 1);
    await sound(lost: true);
    expect(isPaused(), isTrue);
    await sound(lost: false);
    expect(isRecording(), isTrue);
    await controller.cancelRecording();
  });

  test('the plugin itself never pauses the recorder', () {
    build();
    for (final q in RecordingQuality.values) {
      expect(q.config.audioInterruption, AudioInterruptionMode.none);
      expect(q.laterPieceConfig.audioInterruption, AudioInterruptionMode.none);
    }
  });
}
