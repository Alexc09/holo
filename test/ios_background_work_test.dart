import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_tuning.dart';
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
    expect(start.arguments, {'title': 'holo', 'subtitle': 'Importing a.m4a · 10%', 'progress': 0.1, 'delaySeconds': 0});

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

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));
  Iterable<String> started() => calls.where((c) => c.method == 'start').map((c) => (c.arguments as Map)['subtitle'] as String);
  Object? delayOf(MethodCall call) => (call.arguments as Map)['delaySeconds'];

  group('an answer', () {
    test('waits before iOS shows its progress; a long job that joins shows it at once', () async {
      await BackgroundWorkKeeper.begin('chat:r1', 'Answering your question…', isBrief: true, onStop: () {});
      expect(delayOf(calls.last), appTuning.iosBriefWorkDelay.inSeconds);
      expect(appTuning.iosBriefWorkDelay, greaterThan(Duration.zero));
      await BackgroundWorkKeeper.beginRequest('request:1', 'Working…');
      await BackgroundWorkKeeper.begin('summary:r2', 'Summarizing…');
      expect((calls.last.method, delayOf(calls.last)), ('update', 0));
    });

    test('a request inside a long job doesn’t make that job brief', () async {
      await BackgroundWorkKeeper.beginRequest('request:1', 'Working…');
      expect(delayOf(calls.last), greaterThan(0));
      await BackgroundWorkKeeper.begin('summary:r2', 'Working…');
      expect((calls.last.method, delayOf(calls.last)), ('update', 0), reason: 'also with the same words');
    });

    test('ends the iOS work at once, a long job after the pause for follow-on work', () async {
      BackgroundWorkKeeper.stopGrace = const Duration(milliseconds: 200);
      await BackgroundWorkKeeper.begin('chat:r1', 'Answering your question…', isBrief: true);
      await BackgroundWorkKeeper.end('chat:r1');
      await settle();
      expect(calls.last.method, 'stop');
      await BackgroundWorkKeeper.begin('summary:r2', 'Summarizing…');
      await BackgroundWorkKeeper.end('summary:r2');
      await settle();
      expect(running, isTrue);
    });
  });

  group('after iOS’s stop button', () {
    // As BackgroundWork.swift answers once iOS has ended the task.
    Future<void> press() async {
      running = false;
      await iosStops();
    }

    test('iOS hears that the stopped work is over, and the next question is held again', () async {
      await BackgroundWorkKeeper.begin('chat:r1', 'Answering your question…',
          isBrief: true, onStop: () => BackgroundWorkKeeper.end('chat:r1'));
      await press();
      await settle();
      expect(calls.last.method, 'stop');
      await BackgroundWorkKeeper.begin('chat:r1', 'Answering your question…', isBrief: true);
      expect(started(), hasLength(2));
    });

    test('a request that can’t be stopped starts no new task and doesn’t block or outlast the next question', () async {
      await BackgroundWorkKeeper.beginRequest('request:1', 'Working…');
      await press();
      await settle();
      expect(started(), ['Working…']);
      await BackgroundWorkKeeper.begin('ask', 'Answering your question…', isBrief: true);
      expect(started(), ['Working…', 'Answering your question…']);
      await BackgroundWorkKeeper.end('ask');
      await settle();
      expect(running, isFalse);
      await BackgroundWorkKeeper.end('request:1');
      await settle();
      expect(started(), hasLength(2));
    });

    test('a job that is still stopping gets no new task from its own updates; work begun meanwhile does after it', () async {
      await BackgroundWorkKeeper.begin('retag', 'Re-tagging 1 of 9', isBrief: true, onStop: () {});
      await press();
      await BackgroundWorkKeeper.update('retag', 'Re-tagging 2 of 9');
      await BackgroundWorkKeeper.begin('chat:r1', 'Answering your question…', isBrief: true);
      await settle();
      expect(started(), ['Re-tagging 1 of 9']);
      await BackgroundWorkKeeper.end('retag');
      await settle();
      expect(started(), ['Re-tagging 1 of 9', 'Answering your question…']);
    });
  });
}
