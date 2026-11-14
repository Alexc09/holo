import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/device_storage.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

({KeyVerifier verifier, _FakeAdapter adapter}) _verifier(
    ResponseBody Function(RequestOptions) handler) {
  final adapter = _FakeAdapter(handler);
  final dio = Dio()..httpClientAdapter = adapter;
  return (verifier: KeyVerifier(dio: dio), adapter: adapter);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'data_use_consent': true});
    FlutterSecureStorage.setMockInitialValues({});
    KeyHealth.resetForTest();
  });

  group('KeyHealth', () {
    test('classifies Bedrock "not available for this account" as wrong region', () {
      expect(
        KeyHealth.classify(ApiProvider.bedrock, 403,
            'AccessDeniedException: Model anthropic.claude-sonnet-5 is not available for this account.'),
        KeyIssueKind.wrongRegion,
      );
      expect(KeyHealth.classify(ApiProvider.bedrock, 403, 'The security token is invalid'),
          KeyIssueKind.invalid);
      expect(KeyHealth.classify(ApiProvider.openai, 401, 'Incorrect API key'), KeyIssueKind.invalid);
      expect(KeyHealth.classify(ApiProvider.openai, 403, 'not available for this account'),
          KeyIssueKind.invalid,
          reason: 'wrong-region mapping is Bedrock only');
      expect(KeyHealth.classify(ApiProvider.meta, 500, 'oops'), isNull);
      expect(KeyHealth.classify(ApiProvider.meta, null, 'timeout'), isNull);
    });

    test('a rejection persists, survives a reload, and clears on success', () async {
      await KeyHealth.reportRejected(ApiProvider.openai,
          statusCode: 401, serverMessage: 'Incorrect API key', apiKey: 'sk-abc1234');
      expect(KeyHealth.issues.value[ApiProvider.openai]?.kind, KeyIssueKind.invalid);
      expect(KeyHealth.issues.value[ApiProvider.openai]?.keyTail, '1234');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('key_status_openai'), isNotNull);

      // Simulated restart: memory gone, disk remains.
      KeyHealth.resetForTest();
      await KeyHealth.load();
      final issue = KeyHealth.issues.value[ApiProvider.openai]!;
      expect(issue.headline, 'OpenAI key stopped working');
      expect(issue.shortLabel, 'Rejected');

      await KeyHealth.reportSuccess(ApiProvider.openai);
      expect(KeyHealth.issues.value, isEmpty);
      expect(prefs.getString('key_status_openai'), isNull);
    });

    test('non-auth statuses are ignored', () async {
      await KeyHealth.reportRejected(ApiProvider.meta, statusCode: 429, serverMessage: 'slow down');
      expect(KeyHealth.issues.value, isEmpty);
    });

    test('an issue stops applying once the key or region changes', () {
      final issue = KeyIssue(
        provider: ApiProvider.bedrock,
        kind: KeyIssueKind.wrongRegion,
        serverMessage: 'not available for this account',
        at: DateTime(2026),
        keyTail: 'WXYZ',
        region: 'us-east-1',
      );
      expect(issue.appliesTo(currentKey: 'ABSK...WXYZ', currentRegion: 'us-east-1'), isTrue);
      expect(issue.appliesTo(currentKey: 'ABSK...0000', currentRegion: 'us-east-1'), isFalse);
      expect(issue.appliesTo(currentKey: 'ABSK...WXYZ', currentRegion: 'ap-southeast-1'), isFalse);
      expect(issue.appliesTo(currentKey: '', currentRegion: 'us-east-1'), isFalse);
      expect(issue.headline, 'Bedrock isn’t set up in us-east-1');
    });

    test('keyIssuesProvider hides an issue for a key that was since replaced', () async {
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-new-key-9999'});
      await KeyHealth.reportRejected(ApiProvider.openai,
          statusCode: 401, serverMessage: 'bad', apiKey: 'sk-old-key-1111');
      await KeyHealth.reportRejected(ApiProvider.meta,
          statusCode: 401, serverMessage: 'bad', apiKey: 'meta-key-2222');

      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.listen(keyIssuesProvider, (_, _) {});
      await container.read(settingsProvider.future);
      final shown = container.read(keyIssuesProvider);
      expect(shown.containsKey(ApiProvider.openai), isFalse, reason: 'key was replaced');
      expect(shown.containsKey(ApiProvider.meta), isFalse, reason: 'no Meta key stored any more');
      expect(container.read(hasAnyKeyProvider), isTrue);
      expect(container.read(hasKeyProvider(ApiProvider.bedrock)), isFalse);
    });

    test('hasAnyKeyProvider is false with no keys at all', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);
      expect(container.read(hasAnyKeyProvider), isFalse);
    });
  });

  group('KeyVerifier', () {
    test('OpenAI 200 is ok and 401 is invalid with the design copy', () async {
      final ok = _verifier((_) => _json(200, {'data': []}));
      final r1 = await ok.verifier.verify(ApiProvider.openai, '  sk-good  ');
      expect(r1.status, KeyCheckStatus.ok);
      expect(r1.message, 'Key works. Connected to OpenAI.');
      expect(ok.adapter.requests.single.uri.toString(), 'https://api.openai.com/v1/models');
      expect(ok.adapter.requests.single.headers['Authorization'], 'Bearer sk-good');

      final bad = _verifier((_) => _json(401, {
            'error': {'message': 'Incorrect API key provided'}
          }));
      final r2 = await bad.verifier.verify(ApiProvider.openai, 'sk-bad');
      expect(r2.status, KeyCheckStatus.invalid);
      expect(r2.message, startsWith('OpenAI didn’t accept this key'));
      expect(r2.serverMessage, 'Incorrect API key provided');
    });

    test('Bedrock calls the chosen region; "not available" still means the key works', () async {
      final v = _verifier((_) => _json(403, {
            'message': 'Model anthropic.claude-haiku-5-5 is not available for this account.'
          }));
      final r = await v.verifier.verify(ApiProvider.bedrock, 'ABSKkey', region: 'us-east-1');
      // QA live bug 1: a Nova-only account's key must save (see bedrock_key_check_test.dart).
      expect(r.status, KeyCheckStatus.ok);
      expect(r.note, contains('us-east-1'));
      expect(
        v.adapter.requests.single.uri.toString(),
        'https://bedrock-runtime.us-east-1.amazonaws.com/model/global.anthropic.claude-haiku-5-5/converse',
      );
    });

    test('Bedrock defaults to ap-southeast-1 and accepts a 200', () async {
      final v = _verifier((_) => _json(200, {
            'output': {
              'message': {
                'content': [
                  {'text': 'Hi'}
                ]
              }
            }
          }));
      final r = await v.verifier.verify(ApiProvider.bedrock, 'ABSKkey');
      expect(r.isOk, isTrue);
      expect(r.message, 'Key works. Bedrock is reachable in ap-southeast-1.');
      expect(v.adapter.requests.single.uri.host, 'bedrock-runtime.ap-southeast-1.amazonaws.com');
    });

    test('Bedrock bad token is invalid', () async {
      final v = _verifier(
          (_) => _json(403, {'message': 'The security token included in the request is invalid.'}));
      final r = await v.verifier.verify(ApiProvider.bedrock, 'nope', region: 'ap-southeast-1');
      expect(r.status, KeyCheckStatus.invalid);
      expect(r.message, startsWith('AWS didn’t accept this key'));
    });

    test('Meta: 401 invalid, 400 (silence rejected) still means the key works', () async {
      final bad = _verifier((_) => _json(401, {
            'error': {'message': 'Invalid token'}
          }));
      expect((await bad.verifier.verify(ApiProvider.meta, 'k')).status, KeyCheckStatus.invalid);

      final silence = _verifier((_) => _json(400, {'message': 'No speech detected'}));
      final r = await silence.verifier.verify(ApiProvider.meta, 'k');
      expect(r.status, KeyCheckStatus.ok);
      expect(silence.adapter.requests.single.uri.toString(), 'https://api.meta.ai/v1/asr/transcribe');
    });

    // Regression (live test, 2026-11-07): the Meta check sent no
    // Authorization header, so Meta answered 401 to every real key.
    test('Meta: sends the key as a Bearer token', () async {
      final v = _verifier((o) => o.headers['Authorization'] == 'Bearer meta-key'
          ? _json(400, {'message': 'No speech detected'})
          : _json(401, {'message': 'Unauthorized'}));
      final r = await v.verifier.verify(ApiProvider.meta, '  meta-key ');
      expect(v.adapter.requests.single.headers['Authorization'], 'Bearer meta-key');
      expect(r.status, KeyCheckStatus.ok);
    });

    test('network failures, rate limits and empty keys', () async {
      final adapter = _FakeAdapter((o) => throw DioException(
            requestOptions: o,
            type: DioExceptionType.connectionError,
          ));
      final offline = KeyVerifier(dio: Dio()..httpClientAdapter = adapter);
      final r1 = await offline.verify(ApiProvider.openai, 'sk-x');
      expect(r1.status, KeyCheckStatus.network);
      expect(r1.message, 'Couldn’t reach OpenAI. Check your connection and try again.');

      final busy = _verifier((_) => _json(429, {'message': 'Too many requests'}));
      expect((await busy.verifier.verify(ApiProvider.meta, 'k')).status, KeyCheckStatus.unavailable);

      final empty = _verifier((_) => _json(200, {}));
      final r3 = await empty.verifier.verify(ApiProvider.meta, '   ');
      expect(r3.status, KeyCheckStatus.invalid);
      expect(empty.adapter.requests, isEmpty);
    });

    test('a successful check clears a stored rejection', () async {
      await KeyHealth.reportRejected(ApiProvider.openai, statusCode: 401, serverMessage: 'bad');
      final v = _verifier((_) => _json(200, {'data': []}));
      await v.verifier.verify(ApiProvider.openai, 'sk-good');
      expect(KeyHealth.issues.value, isEmpty);
    });

    test('silent WAV header is 24 kHz mono 16-bit PCM, 0.5 s', () {
      final wav = KeyVerifier.silentWav();
      final b = ByteData.sublistView(wav);
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
      expect(b.getUint16(22, Endian.little), 1);
      expect(b.getUint32(24, Endian.little), 24000);
      expect(b.getUint16(34, Endian.little), 16);
      expect(b.getUint32(40, Endian.little), 24000);
      expect(wav.length, 44 + 24000);
    });
  });

  group('DeviceStorage', () {
    test('low-storage threshold is 2 GB inclusive', () {
      expect(DeviceStorage.isLow(2000000000), isTrue);
      expect(DeviceStorage.isLow(2000000001), isFalse);
      const s = StorageSpace(freeBytes: 1200000000, totalBytes: 128000000000);
      expect(s.isLow, isTrue);
      expect(s.usedFraction, closeTo(0.9906, 0.001));
    });
  });

  group('Transcription errors and progress', () {
    test('plain-English reasons', () {
      String d(Object e) => describeTranscriptionError(e, providerLabel: 'OpenAI');
      expect(d(TranscriptionException('timeout', isRetryable: true)),
          'Upload interrupted. Check your connection and try again.');
      expect(d(TranscriptionException('Incorrect API key', statusCode: 401)),
          'OpenAI rejected your key. Update it in Settings › API keys.');
      expect(d(TranscriptionException('You exceeded your current quota', statusCode: 429)),
          'Your OpenAI account is out of credit. Add credit, then retry.');
      expect(d(TranscriptionException('Rate limit', statusCode: 429, isRetryable: true)),
          'OpenAI is busy right now. Try again in a minute.');
      expect(d(TranscriptionException('boom', statusCode: 503, isRetryable: true)),
          'OpenAI had a problem on its side. Try again in a few minutes.');
      expect(
          d(ChunkedTranscriptionException(
              [3, 7], 18, TranscriptionException('reset', isRetryable: true))),
          'Upload interrupted. Check your connection and try again.');
      expect(d(const PathNotFoundException('/x.m4a', OSError())),
          'The audio file is missing from this phone.');
      expect(d(AudioPreparationException('split failed')),
          'Couldn’t prepare the audio for upload. The file may be damaged.');
      expect(d(StateError('?')), 'Something went wrong. Try again.');
    });

    test('overall progress bands', () {
      const split = TranscriptionProgress(phase: TranscriptionPhase.splitting, progress: 1);
      expect(split.overallFraction, closeTo(0.03, 1e-9));
      const half = TranscriptionProgress(
          phase: TranscriptionPhase.processing, progress: 0.5, totalChunks: 10);
      expect(half.overallFraction, closeTo(0.5, 1e-9));
      const uploaded = TranscriptionProgress(phase: TranscriptionPhase.processing, progress: 0);
      expect(uploaded.overallFraction, 0.40);
      expect(uploaded.isAwaitingServer, isTrue);
      const merge = TranscriptionProgress(
          phase: TranscriptionPhase.merging, progress: 1, totalChunks: 10);
      expect(merge.overallFraction, closeTo(1.0, 1e-9));
    });

    test('row labels', () {
      expect(const TranscriptionStatus(state: TranscriptionState.transcribing, progress: 0.427)
          .rowLabel, 'Transcribing 42%');
      expect(
          const TranscriptionStatus(
            state: TranscriptionState.failed,
            error: 'Upload interrupted. Check your connection and try again.',
          ).rowLabel,
          'Couldn’t transcribe · Upload interrupted');
      expect(const TranscriptionStatus(state: TranscriptionState.transcribed).rowLabel, isNull);
    });
  });

  group('BackgroundTranscriptionManager persistence', () {
    late AppDatabase db;
    late ProviderContainer container;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(overrides: [
        databaseProvider.overrideWithValue(db),
        connectivitySourceProvider.overrideWithValue(_FakeConnectivity()),
      ]);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    Future<void> insert(String id, {JobStatus status = JobStatus.idle}) => db.insertRecording(
          RecordingsCompanion(
            id: Value(id),
            title: Value('Rec $id'),
            audioFilePath: Value('/nowhere/$id.m4a'),
            durationMs: const Value(60000),
            jobStatus: Value(status),
          ),
        );

    test('a row left "transcribing" by a dead process becomes failed with Retry', () async {
      await insert('stale', status: JobStatus.transcribing);
      container.read(backgroundTranscriptionProvider.notifier);
      expect(await container.read(interruptedJobsRecoveryProvider.future), 1);

      final row = await db.getRecording('stale');
      expect(row!.jobStatus, JobStatus.failed);
      expect(row.jobError, 'Stopped when the app closed. Tap Retry to start again.');
    });

    test('a failure is persisted in plain English and Retry clears it', () async {
      await insert('r1');
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      container.listen(recordingsProvider, (_, _) {});

      await manager.startTranscription('r1');
      await manager.getTask('r1')!.future;

      var row = await db.getRecording('r1');
      expect(row!.jobStatus, JobStatus.failed);
      expect(row.jobError, 'No Gemini key yet. Add one in Settings › API keys.');
      expect(row.jobErrorAt, isNotNull);

      // The status provider reads the persisted row too.
      await container.read(recordingsProvider.future);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final status = container.read(transcriptionStatusProvider('r1'));
      expect(status.state, TranscriptionState.failed);
      expect(status.rowLabel, 'Couldn’t transcribe · No Gemini key yet');

      await manager.dismissFailure('r1');
      row = await db.getRecording('r1');
      expect(row!.jobStatus, JobStatus.idle);
      expect(row.jobError, isNull);
    });
  });

  group('Queue and offline', () {
    late AppDatabase db;
    late _FakeConnectivity net;
    late _HangingSettings settings;
    late ProviderContainer container;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      net = _FakeConnectivity();
      settings = _HangingSettings();
      container = ProviderContainer(overrides: [
        databaseProvider.overrideWithValue(db),
        connectivitySourceProvider.overrideWithValue(net),
        // Jobs sit in "running" until settings load, so slots stay taken.
        settingsProvider.overrideWith(() => settings),
      ]);
      container.listen(recordingsProvider, (_, _) {});
      container.listen(isOnlineProvider, (_, _) {});
    });

    tearDown(() async {
      container.dispose();
      await net.close();
      await db.close();
    });

    Future<void> insert(String id) => db.insertRecording(RecordingsCompanion(
          id: Value(id),
          title: Value('Rec $id'),
          audioFilePath: Value('/nowhere/$id.m4a'),
        ));

    TranscriptionStatus status(String id) => container.read(transcriptionStatusProvider(id));

    test('two run at once; the rest wait in line and start in order', () async {
      for (final id in ['a', 'b', 'c', 'd']) {
        await insert(id);
      }
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      for (final id in ['a', 'b', 'c', 'd']) {
        await manager.startTranscription(id);
      }

      expect(status('a').isRunning, isTrue);
      expect(status('b').isRunning, isTrue);
      expect(status('c').state, TranscriptionState.transcribing, reason: 'busy checks still hold');
      expect(status('c').isQueued, isTrue);
      expect(status('c').rowLabel, 'Next in line');
      expect(status('d').rowLabel, 'In line · 1 ahead');
      expect(status('c').isRunning, isFalse);
      expect((await db.getRecording('c'))!.jobStatus, JobStatus.transcribing);

      // Let settings load: a and b fail (no key), freeing slots for c and d.
      settings.release();
      for (final id in ['a', 'b', 'c', 'd']) {
        await manager.getTask(id)!.future;
      }
      expect(status('d').state, TranscriptionState.failed);
      expect((await db.getRecording('d'))!.jobError, 'No Gemini key yet. Add one in Settings › API keys.');
    });

    test('a queued job can be taken out of line', () async {
      for (final id in ['a', 'b', 'c']) {
        await insert(id);
      }
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      for (final id in ['a', 'b', 'c']) {
        await manager.startTranscription(id);
      }
      await manager.cancelQueued('c');
      expect(status('c').state, TranscriptionState.notTranscribed);
      expect((await db.getRecording('c'))!.jobStatus, JobStatus.idle);
      settings.release();
      await manager.getTask('a')!.future;
      await manager.getTask('b')!.future;
    });

    test('offline: jobs wait for a connection, then start by themselves', () async {
      await insert('a');
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      net.set(false);
      await pumpEventQueue();
      expect(container.read(offlineNoticeProvider)?.label, 'Offline');

      await manager.startTranscription('a');
      expect(status('a').isWaitingForNetwork, isTrue);
      expect(status('a').rowLabel, 'Waiting for a connection');
      expect(container.read(transcriptionsWaitingForConnectionProvider), 1);
      expect(container.read(offlineNoticeProvider)?.label, 'Offline · 1 recording waiting to upload');

      settings.release();
      net.set(true);
      await pumpEventQueue();
      expect(container.read(offlineNoticeProvider), isNull);
      await manager.getTask('a')!.future;
      // It ran (and failed for the missing key, not for the network).
      expect(status('a').state, TranscriptionState.failed);
    });

    test('only retryable status-less failures count as "no network"', () {
      expect(isNetworkFailure(TranscriptionException('reset', isRetryable: true)), isTrue);
      expect(
          isNetworkFailure(ChunkedTranscriptionException(
              [2], 9, TranscriptionException('timeout', isRetryable: true))),
          isTrue);
      expect(isNetworkFailure(TranscriptionException('wav', isRetryable: false)), isFalse);
      expect(isNetworkFailure(TranscriptionException('busy', statusCode: 503, isRetryable: true)),
          isFalse);
      expect(const OfflineNotice(2).label, 'Offline · 2 recordings waiting to upload');
    });
  });

  group('Partial transcript (COMING IN)', () {
    TranscriptionResult chunk(List<(String, double, double, String)> segs) => TranscriptionResult(
          fullText: segs.map((s) => s.$4).join(' '),
          segments: [
            for (final s in segs) TranscriptionSegment(speaker: s.$1, start: s.$2, end: s.$3, text: s.$4),
          ],
        );

    test('releases chunks only in order, shifted by the chunk offset, labels untouched', () {
      final c = InOrderChunkCollector(totalChunks: 3, chunkSeconds: 300);
      // Chunk 2 finishes first: nothing readable yet.
      expect(c.add(1, chunk([('A', 5, 9, 'second')])), isEmpty);
      expect(c.add(2, chunk([('B', 1, 2, 'third')])), isEmpty);
      expect(c.chunksInOrder, 0);

      // Chunk 1 arrives: 1, 2 and 3 all become readable at once, in order.
      final released = c.add(0, chunk([('A', 0, 4, 'first')]));
      expect(released.map((s) => s.text), ['first', 'second', 'third']);
      expect(released.map((s) => s.start), [0, 305, 601]);
      expect(released.map((s) => s.end), [4, 309, 602]);
      expect(released.map((s) => s.speaker), ['A', 'A', 'B']);
      expect(c.chunksInOrder, 3);

      // Duplicates / out of range are ignored.
      expect(c.add(0, chunk([('A', 0, 1, 'again')])), isEmpty);
      expect(c.add(7, chunk([('A', 0, 1, 'x')])), isEmpty);
    });

    test('a task keeps partials until it completes', () {
      final task = TranscriptionTask(recordingId: 'r');
      task.addPartial([TranscriptionSegment(speaker: 'A', start: 0, end: 3, text: 'hi')], 1, 4);
      expect(task.partialSegments.single.text, 'hi');
      expect(() => task.partialSegments.add(task.partialSegments.first), throwsUnsupportedError);
      expect(task.partialChunksInOrder, 1);
      expect(task.partialTotalChunks, 4);
      task.complete(error: 'boom');
      expect(task.partialSegments, isEmpty);
      expect(task.partialChunksInOrder, 0);
    });

    test('PartialTranscript changes only when a chunk lands', () {
      final segs = [TranscriptionSegment(speaker: 'A', start: 0, end: 12.5, text: 'hi')];
      final a = PartialTranscript(segments: segs, chunksDone: 1, totalChunks: 5);
      final b = PartialTranscript(segments: List.of(segs), chunksDone: 1, totalChunks: 5);
      expect(a, b);
      expect(a.coveredSeconds, 12.5);
      expect(PartialTranscript(segments: segs, chunksDone: 2, totalChunks: 5) == a, isFalse);
    });

    test('no partial for a job that is only waiting', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final settings = _HangingSettings();
      final container = ProviderContainer(overrides: [
        databaseProvider.overrideWithValue(db),
        connectivitySourceProvider.overrideWithValue(_FakeConnectivity()),
        settingsProvider.overrideWith(() => settings),
      ]);
      await db.insertRecording(const RecordingsCompanion(
        id: Value('r'),
        title: Value('R'),
        audioFilePath: Value('/nowhere/r.m4a'),
      ));
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      await manager.startTranscription('r');
      expect(container.read(partialTranscriptProvider('r')), isNull);
      settings.release();
      await manager.getTask('r')!.future;
      expect(container.read(partialTranscriptProvider('r')), isNull);
      container.dispose();
      await db.close();
    });
  });

  group('Auto-tag after transcription', () {
    test('re-transcription replaces stale AI tags and keeps manual ones', () async {
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-test-1234'});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(overrides: [
        databaseProvider.overrideWithValue(db),
        connectivitySourceProvider.overrideWithValue(_FakeConnectivity()),
        settingsProvider.overrideWith(() => _FixedSettings(const SettingsState(
              autoTag: true,
              defaultTagModel: 'gpt-6-luna',
              configuredTags: ['meeting', 'budget', 'travel'],
            ))),
      ]);
      await db.insertRecording(const RecordingsCompanion(
        id: Value('r'),
        title: Value('R'),
        audioFilePath: Value('/nowhere/r.m4a'),
      ));
      await db.insertTranscript(const TranscriptsCompanion(id: Value('t'), recordingId: Value('r'), fullText: Value('hi')));
      await db.insertTagsForRecording('r', ['mine'], isAutoGenerated: false);
      await db.insertTagsForRecording('r', ['travel']); // from the old transcript
      await container.read(settingsProvider.future);
      final manager = container.read(backgroundTranscriptionProvider.notifier);

      Future<Map<String, bool>> tags() async =>
          {for (final t in await db.getTagsForRecording('r')) t.tag: t.isAutoGenerated};

      // 1.1.3: the same call also returns the gist "Ask across recordings" indexes.
      await manager.autoTagForTest('r', _TagChat('{"tags": ["meeting", "budget"], "gist": "A **budget** meeting."}'));
      expect(await tags(), {'mine': false, 'meeting': true, 'budget': true});
      expect((await db.getTranscriptForRecording('r'))!.gist, 'A budget meeting.');

      // A transcript the model finds no tags for clears the AI tags too (and
      // a reply without a gist clears the old text's gist).
      await manager.autoTagForTest('r', _TagChat('[]'));
      expect(await tags(), {'mine': false});
      expect((await db.getTranscriptForRecording('r'))!.gist, isNull);

      container.dispose();
      await db.close();
    });
  });
}

class _FakeConnectivity implements ConnectivitySource {
  bool online = true;
  final _changes = StreamController<bool>.broadcast();

  void set(bool value) {
    online = value;
    _changes.add(value);
  }

  Future<void> close() => _changes.close();

  @override
  Future<bool> isOnline() async => online;

  @override
  Stream<bool> get onlineChanges => _changes.stream;
}

class _FixedSettings extends SettingsNotifier {
  _FixedSettings(this.value);
  final SettingsState value;

  @override
  Future<SettingsState> build() async => value;
}

class _TagChat extends ChatService {
  _TagChat(this.reply);
  final String reply;

  @override
  Future<ChatReply> sendMessage(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    String? summary,
    bool citations = false,
  }) async =>
      (text: reply, inputTokens: 10, outputTokens: 2, billedModel: model);
}

class _HangingSettings extends SettingsNotifier {
  final _gate = Completer<void>();

  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  Future<SettingsState> build() async {
    await _gate.future;
    return const SettingsState();
  }
}
