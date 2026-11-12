// Review M1 (1.1.2): a Gemini part waiting out a 429 (up to 24 min) went on
// to send the audio again even after the user withdrew data use or deleted
// the recording, and saved a transcript. Now the job stops before its next
// request and ends quietly (back to "Not transcribed", no failure).
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/settings/screens/about_page.dart' show withdrawDataUse;
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';

import 't1_fake_http.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = FakeHttp();
  final defaultCheck = TranscriptionStop.defaultCheckEvery;
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    HttpOverrides.global = http;
    TranscriptionStop.defaultCheckEvery = const Duration(milliseconds: 20);
  });
  tearDownAll(() {
    HttpOverrides.global = null;
    TranscriptionStop.defaultCheckEvery = defaultCheck;
  });

  late Directory tmp;
  late AppDatabase db;
  late ProviderContainer container;

  /// Called on each transcription request (Interactions API); Gemini answers
  /// every one with a 429 asking for a 10-minute wait.
  late void Function() onInteraction;

  FakeReply gemini(FakeRequestLog r) {
    final path = r.uri.path;
    if (path == '/upload/v1beta/files' && !r.uri.hasQuery) {
      return FakeReply.json(200, {}, headers: {
        'x-goog-upload-url': 'https://generativelanguage.googleapis.com/upload/v1beta/files?upload_id=u1',
      });
    }
    if (r.uri.hasQuery) {
      return FakeReply.json(200, {
        'file': {'name': 'files/abc', 'uri': 'https://generativelanguage.googleapis.com/v1beta/files/abc', 'state': 'ACTIVE'}
      });
    }
    if (path == '/v1beta/interactions') {
      onInteraction();
      return FakeReply.json(429, {
        'error': {
          'code': 429,
          'message': 'Rate limit exceeded for model gemini-3.5-transcribe (limit: 10000 input tokens per minute on Tier 1)',
          'status': 'RESOURCE_EXHAUSTED',
          'details': [
            {'@type': 'type.googleapis.com/google.rpc.RetryInfo', 'retryDelay': '600s'}
          ],
        }
      });
    }
    if (path == '/v1beta/files/abc' && r.method == 'DELETE') return FakeReply.json(200, {});
    return FakeReply.json(404, {'error': 'unexpected ${r.method} ${r.uri}'});
  }

  int interactions() => http.requests.where((r) => r.uri.path == '/v1beta/interactions').length;
  int uploads() => http.requests.where((r) => r.uri.path == '/upload/v1beta/files').length;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'data_use_consent': true, 'auto_tag': false});
    FlutterSecureStorage.setMockInitialValues({'gemini_api_key': 'AIzaSTOP${'x' * 31}'});
    KeyHealth.resetForTest();
    http.requests.clear();
    http.handler = gemini;
    onInteraction = () {};
    tmp = await Directory.systemTemp.createTemp('stop_');
    final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(2048, 7));
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    await db.insertRecording(RecordingsCompanion.insert(
      id: 'r1',
      title: 'Budget sync',
      audioFilePath: audio.path,
      durationMs: const Value(3000),
      fileSize: const Value(2048),
    ));
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await tmp.delete(recursive: true);
  });

  /// Starts the job; [during] runs once the first request got its 429 and
  /// the part is waiting. Returns how long the job took to end after that.
  Future<Duration> runAndStopDuringWait(Future<void> Function() during) async {
    final m = container.read(backgroundTranscriptionProvider.notifier);
    var waiting = false;
    onInteraction = () => waiting = true;
    await m.startTranscription('r1');
    final task = m.getTask('r1')!;
    for (var i = 0; i < 500 && !waiting; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(waiting, isTrue, reason: 'the part reached its 429 wait');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final clock = Stopwatch()..start();
    await during();
    await task.future.timeout(const Duration(seconds: 10));
    return clock.elapsed;
  }

  test('data use withdrawn during the 429 wait: woken at once, nothing resent, back to "Not transcribed"', () async {
    final took = await runAndStopDuringWait(() => withdrawDataUse(container.read));
    expect(took, lessThan(const Duration(seconds: 2)));
    expect(interactions(), 1, reason: 'never sent again');
    expect(uploads(), 2, reason: 'one upload (start + bytes), no second one');
    final r = (await db.getRecording('r1'))!;
    expect(r.isTranscribed, isFalse);
    expect(r.jobStatus, JobStatus.idle);
    expect(r.jobError, isNull, reason: 'a stop is not a failure');
    expect(await db.getTranscriptForRecording('r1'), isNull);
    expect(container.read(backgroundTranscriptionProvider)['r1'], isNull);
  });

  test('recording deleted during the 429 wait: noticed within seconds, nothing resent, no transcript', () async {
    final took = await runAndStopDuringWait(() => db.deleteRecording('r1'));
    expect(took, lessThan(const Duration(seconds: 2)));
    expect(interactions(), 1);
    expect(await db.getTranscriptForRecording('r1'), isNull);
    expect(container.read(backgroundTranscriptionProvider)['r1'], isNull, reason: 'no failure row or toast');
  });

  // The service's own retry (every provider): 5/10/20 s backoff, then the
  // upload again. A stop during the backoff sends nothing more.
  test('a stop during the service\'s retry backoff: no new attempt, no upload', () async {
    final stop = TranscriptionStop();
    final client = _FailingClient(onCall: stop.stop);
    final clock = Stopwatch()..start();
    await expectLater(
      TranscriptionService().transcribe(p.join(tmp.path, 'r1.m4a'), client, durationMs: 3000, stop: stop),
      throwsA(isA<TranscriptionStoppedException>()),
    );
    expect(client.calls, 1);
    expect(clock.elapsed, lessThan(const Duration(seconds: 3)), reason: 'the 5 s backoff was cut short');
  });

  test('isStoppedFailure: a stop (alone or as a part\'s cause) is not a failure', () {
    expect(isStoppedFailure(const TranscriptionStoppedException()), isTrue);
    expect(isStoppedFailure(TranscriptionException('x', statusCode: 429)), isFalse);
  });
}

/// Fails every call with a retryable 503, calling [onCall] first.
class _FailingClient implements TranscriptionClient {
  _FailingClient({required this.onCall});
  final void Function() onCall;
  int calls = 0;

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    calls++;
    onCall();
    throw TranscriptionException('Service unavailable', statusCode: 503, isRetryable: true);
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  @override
  int get maxChunkSeconds => 1200;

  @override
  int get maxConcurrentRequests => 1;

  @override
  int get maxUploadBytes => 100 * 1024 * 1024;
}
