import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/ios_background_work.dart';

/// The iPhone path of BackgroundWorkKeeper (ios/Runner/BackgroundWork.swift
/// on the other side of the channel): what iOS's progress UI is sent, and
/// that iOS's stop button reaches the same Stop as Android's notification.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(IosBackgroundWorkBackend.channelName);
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late bool running;

  setUp(() async {
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.minUpdateInterval = Duration.zero;
    BackgroundWorkKeeper.stopGrace = Duration.zero;
    calls = [];
    running = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'isRunning':
          return running;
        case 'start':
          running = true;
          return true;
        case 'stop':
          running = false;
      }
      return null;
    });
    BackgroundWorkKeeper.backend = IosBackgroundWorkBackend();
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> iosStops() => messenger.handlePlatformMessage(
      channel.name, channel.codec.encodeMethodCall(const MethodCall('stopRequested')), (_) {});

  test('progress for iOS comes from the job text', () {
    expect(workProgressOf('Transcribing “Call” · 42%'), 0.42);
    expect(workProgressOf('Transcribing “Call” · 30% · 2/5 parts'), 0.30);
    expect(workProgressOf('Tagging “Call” · part 1 of 4'), 0.25);
    expect(workProgressOf('Preparing recordings · 3 of 12'), 0.25);
    expect(workProgressOf('Summarizing “Call 3 of 4”…'), isNull, reason: 'a title is not progress');
    expect(workProgressOf('Summarizing…'), isNull);
    expect(workProgressOf('Importing x · 120%'), 1.0);
  });

  test('a job starts iOS work with its text and progress, and its end stops it', () async {
    await BackgroundWorkKeeper.begin('import:1', 'Importing a.m4a · 10%');
    final start = calls.singleWhere((c) => c.method == 'start');
    expect(start.arguments, {'title': 'holo', 'subtitle': 'Importing a.m4a · 10%', 'progress': 0.1});

    await BackgroundWorkKeeper.update('import:1', 'Importing a.m4a · 60%');
    expect(calls.last.method, 'update');
    expect((calls.last.arguments as Map)['progress'], 0.6);

    await BackgroundWorkKeeper.end('import:1');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(calls.last.method, 'stop');
  });

  test("iOS's stop button stops every job that can stop, like the notification's Stop", () async {
    final stopped = <String>[];
    await BackgroundWorkKeeper.begin('transcribe:r1', 'Transcribing “A”', recordingId: 'r1',
        onStop: () => stopped.add('r1'));
    await BackgroundWorkKeeper.begin('transcribe:r2', 'Waiting to transcribe “B”', recordingId: 'r2', queued: true,
        onStop: () => stopped.add('r2'));
    await BackgroundWorkKeeper.begin('summary:r3', 'Summarizing…', recordingId: 'r3');

    await iosStops();
    expect(stopped, ['r1', 'r2']);
    expect(BackgroundWorkKeeper.hasActiveJobs, isTrue, reason: 'each job ends through its own stop path');
  });
}
