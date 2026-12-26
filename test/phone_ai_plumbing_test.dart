// Phone AI plumbing (1.1.8, P3): one phone job at a time (LocalAiLane), the
// activity hold for model downloads (RecordingHost.hold), phone jobs marked
// for the mediaProcessing service type (BackgroundWorkKeeper), and the
// licence texts main.dart registers ship as assets.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/features/local_ai/services/local_ai_lane.dart';
import 'package:holo/core/services/recording_host.dart';

void main() {
  group('LocalAiLane', () {
    test('jobs run one at a time, oldest first', () async {
      final lane = LocalAiLane();
      final log = <String>[];
      final firstGate = Completer<void>();
      final first = lane.run(() async {
        log.add('a start');
        await firstGate.future;
        log.add('a end');
        return 1;
      });
      final second = lane.run(() async {
        log.add('b');
        return 2;
      });
      await Future<void>.delayed(Duration.zero);
      expect(log, ['a start']);
      expect(lane.pending, 2);
      firstGate.complete();
      expect(await first, 1);
      expect(await second, 2);
      expect(log, ['a start', 'a end', 'b']);
      expect(lane.pending, 0);
    });

    test('a job asked for inside a running job runs at once (no deadlock)', () async {
      final lane = LocalAiLane();
      final inner = await lane.run(() => lane.run(() async => 'tags'));
      expect(inner, 'tags');
    });

    test('a job that returns while a part of it still runs: the next one waits for that part', () async {
      final lane = LocalAiLane();
      final gate = Completer<void>();
      final outer = await lane.run(() async {
        unawaited(lane.run(() => gate.future));
        return 'stopped';
      });
      expect(outer, 'stopped', reason: 'its own caller doesn\'t wait');
      var hasStarted = false;
      final next = lane.run(() async => hasStarted = true);
      await pumpEventQueue();
      expect(hasStarted, isFalse);
      gate.complete();
      await next;
      expect(lane.pending, 0);
    });

    test('a failed job lets the next one run', () async {
      final lane = LocalAiLane();
      final bad = lane.run<int>(() async => throw StateError('engine'));
      final good = lane.run(() async => 7);
      await expectLater(bad, throwsStateError);
      expect(await good, 7);
    });
  });

  group('RecordingHost.hold', () {
    late List<bool> sent;
    setUp(() {
      RecordingHost.resetForTest();
      sent = [];
      RecordingHost.send = (active) async => sent.add(active);
    });
    tearDown(RecordingHost.resetForTest);

    test('a download hold keeps the activity alive after a recording ends', () async {
      await RecordingHost.setActive(true);
      await RecordingHost.hold('local-models', true);
      await RecordingHost.setActive(false);
      expect(sent.last, isTrue);
      await RecordingHost.hold('local-models', false);
      expect(sent.last, isFalse);
    });

    test('the same hold twice sends nothing new', () async {
      await RecordingHost.hold('local-models', true);
      await RecordingHost.hold('local-models', true);
      expect(sent, [true]);
    });
  });

  group('BackgroundWorkKeeper on-device jobs', () {
    setUp(() async {
      await BackgroundWorkKeeper.resetForTest();
      BackgroundWorkKeeper.backend = _Backend();
      BackgroundWorkKeeper.minUpdateInterval = Duration.zero;
      BackgroundWorkKeeper.stopGrace = Duration.zero;
    });
    tearDown(() async {
      await BackgroundWorkKeeper.resetForTest();
      BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
    });

    test('only a job begun with onDevice counts, and an update keeps it', () async {
      await BackgroundWorkKeeper.begin('cloud', 'Transcribing');
      expect(BackgroundWorkKeeper.hasOnDeviceJobs, isFalse);
      await BackgroundWorkKeeper.begin('phone', 'Transcribing on this phone', onDevice: true);
      await BackgroundWorkKeeper.update('phone', 'Transcribing on this phone · 40%');
      expect(BackgroundWorkKeeper.hasOnDeviceJobs, isTrue);
      await BackgroundWorkKeeper.end('phone');
      expect(BackgroundWorkKeeper.hasOnDeviceJobs, isFalse);
    });
  });

  test('every licence text main.dart registers is a bundled asset', () {
    final main = File('lib/main.dart').readAsStringSync();
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final paths = RegExp(r"'(assets/licenses/[^']+)'").allMatches(main).map((m) => m.group(1)!).toSet();
    expect(paths, containsAll(['assets/licenses/onnxruntime-ThirdPartyNotices.txt', 'assets/licenses/LiteRT-LM-THIRD_PARTY_NOTICE.txt']));
    for (final path in paths) {
      expect(File(path).existsSync(), isTrue, reason: path);
      expect(pubspec.contains('- $path') || pubspec.contains('- assets/licenses/\n'), isTrue, reason: '$path in pubspec.yaml');
      expect(File(path).readAsStringSync().contains('\r'), isFalse, reason: '$path has Windows line ends');
    }
  });
}

class _Backend implements ForegroundServiceBackend {
  bool running = false;

  @override
  Future<bool> get isRunning async => running;

  @override
  Future<bool> start({required String title, required String text, required String route}) async => running = true;

  @override
  Future<void> update({required String title, required String text, required String route}) async {}

  @override
  Future<void> stop() async => running = false;
}
