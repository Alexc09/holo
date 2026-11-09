import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/services/background_work_keeper.dart';
import 'package:vesper/core/services/job_notifications.dart';
import 'package:vesper/features/transcription/services/background_transcription_manager.dart';
import 'package:vesper/features/transcription/services/transcription_service.dart';

/// Records the foreground-service calls the keeper makes.
class FakeBackend implements ForegroundServiceBackend {
  bool running = false;
  bool refuseStart = false;
  final calls = <String>[];
  String? text;
  String? route;

  @override
  Future<bool> get isRunning async => running;

  @override
  Future<bool> start({required String title, required String text, required String route}) async {
    calls.add('start');
    if (refuseStart) return false;
    running = true;
    this.text = text;
    this.route = route;
    return true;
  }

  @override
  Future<void> update({required String title, required String text, required String route}) async {
    calls.add('update');
    this.text = text;
    this.route = route;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    running = false;
  }
}

Future<void> settle([int ms = 30]) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late FakeBackend backend;

  setUp(() async {
    await BackgroundWorkKeeper.resetForTest();
    backend = FakeBackend();
    BackgroundWorkKeeper.backend = backend;
    BackgroundWorkKeeper.minUpdateInterval = Duration.zero;
    BackgroundWorkKeeper.stopGrace = Duration.zero;
  });

  group('service lifecycle', () {
    test('starts when the first job queues and stops when the queue drains', () async {
      expect(backend.running, isFalse);
      await BackgroundWorkKeeper.begin('transcribe:r1', 'Waiting to transcribe “A”', recordingId: 'r1', queued: true);
      expect(backend.calls, ['start']);
      expect(backend.running, isTrue);

      await BackgroundWorkKeeper.begin('transcribe:r2', 'Waiting to transcribe “B”', recordingId: 'r2', queued: true);
      expect(backend.calls, ['start', 'update'], reason: 'the running service is reused');

      await BackgroundWorkKeeper.end('transcribe:r1');
      await settle();
      expect(backend.running, isTrue, reason: 'one job left');
      await BackgroundWorkKeeper.end('transcribe:r2');
      await settle();
      expect(backend.calls.last, 'stop');
      expect(backend.running, isFalse);
      expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    });

    test('a job that starts within the grace period reuses the service (no stop/start)', () async {
      BackgroundWorkKeeper.stopGrace = const Duration(milliseconds: 200);
      await BackgroundWorkKeeper.begin('transcribe:r1', 'Transcribing “A”', recordingId: 'r1');
      await BackgroundWorkKeeper.end('transcribe:r1');
      await settle(20);
      // Auto-summary arrives just after the transcript is done.
      await BackgroundWorkKeeper.begin('summary:r1', 'Summarizing “A”…', recordingId: 'r1');
      await settle(300);
      expect(backend.calls, ['start', 'update']);
      expect(backend.running, isTrue);
      await BackgroundWorkKeeper.end('summary:r1');
      await settle(300);
      expect(backend.calls.last, 'stop');
    });

    test('updates are throttled to the minimum interval and end on the latest text', () async {
      BackgroundWorkKeeper.minUpdateInterval = const Duration(milliseconds: 150);
      await BackgroundWorkKeeper.begin('transcribe:r1', 'Uploading “A” · 0%', recordingId: 'r1');
      for (var p = 1; p <= 40; p++) {
        await BackgroundWorkKeeper.update('transcribe:r1', 'Uploading “A” · $p%');
      }
      expect(backend.calls, ['start'], reason: 'nothing pushed inside the interval');
      await settle(250);
      expect(backend.calls, ['start', 'update']);
      expect(backend.text, 'Uploading “A” · 40%');
    });

    test('a refused start (app in the background) is not retried on every tick', () async {
      backend.refuseStart = true;
      BackgroundWorkKeeper.minUpdateInterval = const Duration(seconds: 5);
      await BackgroundWorkKeeper.begin('transcribe:r1', 'Uploading “A” · 0%', recordingId: 'r1');
      for (var p = 1; p <= 10; p++) {
        await BackgroundWorkKeeper.update('transcribe:r1', 'Uploading “A” · $p%');
      }
      expect(backend.calls, ['start']);
    });

    test('while recording the keeper stays hands-off, then takes the service over', () async {
      await BackgroundWorkKeeper.setRecordingActive(true);
      backend.running = true; // the recorder's own service
      await BackgroundWorkKeeper.begin('transcribe:r1', 'Waiting to transcribe “A”', recordingId: 'r1', queued: true);
      expect(backend.calls, isEmpty);
      await BackgroundWorkKeeper.setRecordingActive(false);
      expect(backend.calls, ['update']);
      expect(backend.text, 'Waiting to transcribe “A”');
    });

    test('a recording that stops with nothing queued stops the service at once', () async {
      BackgroundWorkKeeper.stopGrace = const Duration(seconds: 30);
      await BackgroundWorkKeeper.setRecordingActive(true);
      backend.running = true;
      await BackgroundWorkKeeper.setRecordingActive(false);
      expect(backend.calls, ['stop']);
    });
  });

  group('notification text and tap target', () {
    test('one job: its own text, tap opens the recording', () async {
      await BackgroundWorkKeeper.begin('transcribe:r1', 'Transcribing “Weekly sync” · 2/8 parts', recordingId: 'r1');
      expect(backend.text, 'Transcribing “Weekly sync” · 2/8 parts');
      expect(backend.route, '/transcript/r1');
    });

    test('only queued jobs: "N recordings in queue", tap opens Home', () async {
      await BackgroundWorkKeeper.begin('transcribe:r1', 'Waiting to transcribe “A”', recordingId: 'r1', queued: true);
      await BackgroundWorkKeeper.begin('transcribe:r2', 'Waiting to transcribe “B”', recordingId: 'r2', queued: true);
      expect(backend.text, '2 recordings in queue');
      expect(backend.route, '/');
    });

    test('running plus queued: the running job, then " · N more"', () async {
      await BackgroundWorkKeeper.begin('transcribe:r1', 'Waiting to transcribe “A”', recordingId: 'r1', queued: true);
      await BackgroundWorkKeeper.begin('transcribe:r2', 'Waiting to transcribe “B”', recordingId: 'r2', queued: true);
      await BackgroundWorkKeeper.begin('transcribe:r3', 'Waiting to transcribe “C”', recordingId: 'r3', queued: true);
      await BackgroundWorkKeeper.update('transcribe:r1', 'Uploading “A” · 31%', queued: false);
      expect(backend.text, 'Uploading “A” · 31% · 2 more');
    });

    test('transcription and summary of the same recording still open that recording', () async {
      await BackgroundWorkKeeper.begin('transcribe:r1', 'Tagging “A”…', recordingId: 'r1');
      await BackgroundWorkKeeper.begin('summary:r1', 'Summarizing “A”…', recordingId: 'r1');
      expect(backend.text, 'Tagging “A”… · 1 more');
      expect(backend.route, '/transcript/r1');
    });

    test('progress text per phase', () {
      String t(TranscriptionPhase phase, {double p = 0, int total = 1, int done = 0}) =>
          transcriptionNotificationText('Weekly sync',
              TranscriptionProgress(phase: phase, progress: p, totalChunks: total, completedChunks: done));
      expect(t(TranscriptionPhase.splitting), 'Preparing “Weekly sync”…');
      expect(t(TranscriptionPhase.uploading, p: 0.312), 'Uploading “Weekly sync” · 31%');
      expect(t(TranscriptionPhase.uploading, total: 8, done: 2), 'Transcribing “Weekly sync” · 2/8 parts');
      expect(t(TranscriptionPhase.processing), 'Transcribing “Weekly sync”…');
      expect(t(TranscriptionPhase.processing, total: 8, done: 7), 'Transcribing “Weekly sync” · 7/8 parts');
      expect(t(TranscriptionPhase.merging), 'Finishing “Weekly sync”…');
    });

    test('long titles are cut to 40 characters', () {
      expect(JobNotifications.quote('A' * 60), '“${'A' * 39}…”');
      expect(JobNotifications.quote('  '), '“Untitled”');
    });
  });

  group('finished-job notifications', () {
    late List<Map<String, Object?>> posted;
    var visible = false;
    setUp(() {
      posted = [];
      visible = false;
      JobNotifications.post = (args) async => posted.add(args);
      JobNotifications.appVisible = () => visible;
    });

    test('posted while holo is in the background; ready replaces failed for the same recording', () async {
      await JobNotifications.transcriptFailed('r1', 'Weekly sync');
      await JobNotifications.transcriptReady('r1', 'Weekly sync');
      expect(posted.map((p) => p['title']), ['Couldn’t transcribe “Weekly sync”', 'Transcript ready']);
      expect(posted.map((p) => p['text']), ['Tap to retry', 'Weekly sync']);
      expect(posted[0]['id'], posted[1]['id']);
      expect(posted[0]['recordingId'], 'r1');
    });

    test('summary uses its own id', () async {
      await JobNotifications.transcriptReady('r1', 'A');
      await JobNotifications.summaryReady('r1', 'A');
      expect(posted[0]['id'], isNot(posted[1]['id']));
      expect(posted[1]['title'], 'Summary ready');
    });

    test('not posted while holo is on screen', () async {
      visible = true;
      await JobNotifications.transcriptReady('r1', 'A');
      expect(posted, isEmpty);
    });
  });
}
