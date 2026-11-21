// 1.1.8 QA Bugs 1 and 2: Back out of holo during a phone transcription or
// its tagging ended the Flutter engine and the job with it. MainActivity
// keeps the activity and engine alive while RecordingHost says so; these
// tests pin that every BackgroundWorkKeeper job (queued or running, cloud or
// phone) says so, alongside a recording, and that only a recording or a
// model download blocks "Restart holo".

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/recording_host.dart';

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

void main() {
  late List<bool> sent;

  setUp(() async {
    RecordingHost.resetForTest();
    sent = [];
    RecordingHost.send = (keepAlive) async => sent.add(keepAlive);
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = _Backend();
    BackgroundWorkKeeper.minUpdateInterval = Duration.zero;
    BackgroundWorkKeeper.stopGrace = Duration.zero;
  });

  tearDown(() async {
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
    RecordingHost.resetForTest();
  });

  test('the first job keeps holo alive; ending the last one lets it go', () async {
    await BackgroundWorkKeeper.begin('transcribe:r1', 'Transcribing “A” on this phone', recordingId: 'r1', onDevice: true);
    expect(sent, [true]);
    expect(RecordingHost.keepsAlive, isTrue);

    await BackgroundWorkKeeper.begin('summary:r2', 'Summarizing…', recordingId: 'r2');
    await BackgroundWorkKeeper.update('transcribe:r1', 'Tagging “A” on this phone');
    await BackgroundWorkKeeper.end('transcribe:r1');
    expect(sent, [true], reason: 'a job is still running');

    await BackgroundWorkKeeper.end('summary:r2');
    expect(sent, [true, false]);
    expect(RecordingHost.keepsAlive, isFalse);
  });

  test('a queued job keeps holo alive too, and an unknown end sends nothing', () async {
    await BackgroundWorkKeeper.begin('transcribe:r1', 'Waiting to transcribe “A”', recordingId: 'r1', queued: true);
    await BackgroundWorkKeeper.end('transcribe:nobody');
    expect(sent, [true]);
  });

  test('a recording and a job: kept alive until both end, whichever ends first', () async {
    await RecordingHost.setActive(true);
    await BackgroundWorkKeeper.begin('transcribe:r1', 'Transcribing “A”…', recordingId: 'r1');
    await RecordingHost.setActive(false);
    expect(sent, everyElement(isTrue), reason: 'the job still runs');
    await BackgroundWorkKeeper.end('transcribe:r1');
    expect(sent.last, isFalse);

    sent.clear();
    await BackgroundWorkKeeper.begin('transcribe:r2', 'Transcribing “B”…', recordingId: 'r2');
    await RecordingHost.setActive(true);
    await BackgroundWorkKeeper.end('transcribe:r2');
    expect(sent, everyElement(isTrue), reason: 'the recording still runs');
    await RecordingHost.setActive(false);
    expect(sent.last, isFalse);
  });

  test('only a recording or a model download blocks Restart holo, not a job', () async {
    await BackgroundWorkKeeper.begin('transcribe:r1', 'Transcribing “A”…', recordingId: 'r1');
    expect(RecordingHost.blocksRestart, isFalse);
    await RecordingHost.setActive(true);
    expect(RecordingHost.blocksRestart, isTrue);
    await RecordingHost.setActive(false);
    await RecordingHost.hold('local-models', true);
    expect(RecordingHost.blocksRestart, isTrue);
    await RecordingHost.hold('local-models', false);
    expect(RecordingHost.blocksRestart, isFalse);
    expect(RecordingHost.keepsAlive, isTrue, reason: 'the job still runs');
  });

  test('a keeper reset drops its jobs\' keep-alive too', () async {
    await BackgroundWorkKeeper.begin('transcribe:r1', 'Transcribing “A”…', recordingId: 'r1');
    await BackgroundWorkKeeper.resetForTest();
    expect(sent, [true, false]);
    expect(RecordingHost.keepsAlive, isFalse);
  });
}
