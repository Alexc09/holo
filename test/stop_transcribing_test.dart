// Stop transcribing: from the recording page or
// the background-work notification. A stopped first transcription leaves the
// recording "Not transcribed" ("Transcription stopped · The recording is
// kept."); a stopped Transcribe again brings back the old transcript,
// summary, tags and chat ("Your old transcript is kept."). Either way nothing
// more is sent and nothing half-made is saved; a request already answered was
// paid for, so its cost is logged (nothing else is). Cloud jobs
// use FakeHttp (a Gemini part waiting out a 429, or a job waiting offline);
// phone jobs a stand-in engine (support/phone_ai_fakes.dart).
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_pipeline.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/services/local_ai_lane.dart';
import 'package:holo/features/transcription/screens/recording_actions.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/fakes.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _gemini = AppConstants.transcriptionModelGemini;
const _geminiKey = {'gemini_api_key': 'AIza-test-key-0123456789012345678901'};

/// Connectivity whose check runs [onCheck] first.
class _HookedNet extends FakeConnectivity {
  Future<void> Function()? onCheck;

  @override
  Future<bool> isOnline() async {
    await onCheck?.call();
    return super.isOnline();
  }
}

/// Runs [onUpdate] as an update is sent to the database, once.
class _OnUpdate extends QueryInterceptor {
  void Function()? onUpdate;

  @override
  Future<int> runUpdate(QueryExecutor executor, String statement, List<Object?> args) {
    final run = onUpdate;
    onUpdate = null;
    run?.call();
    return super.runUpdate(executor, statement, args);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final ai = PhoneAi.use();
  final defaultCheck = TranscriptionStop.defaultCheckEvery;
  setUpAll(() => TranscriptionStop.defaultCheckEvery = const Duration(milliseconds: 20));
  tearDownAll(() => TranscriptionStop.defaultCheckEvery = defaultCheck);

  late AppDatabase db;
  late FakeConnectivity net;
  late Directory tmp;
  late Completer<void> gate;

  setUp(() {
    http.reset();
    gate = Completer<void>();
    ai.engine = FakeSpeechEngine(const [AsrSeg(start: 0, end: 5, text: 'We booked the train to Boston.')])
      ..gate = gate.future;
    ai.ready(speechPackIds);
    db = memoryDb();
    net = FakeConnectivity();
    tmp = Directory.systemTemp.createTempSync('stop_tr_');
    mockStorage(prefs: {PrefKeys.aiPlace: 'phone'});
  });

  tearDown(() async {
    if (!gate.isCompleted) gate.complete();
    await pumpEventQueue();
    await net.close();
    await db.close();
    tmp.deleteSync(recursive: true);
  });

  ProviderContainer container() {
    final c = dbContainer(db, [connectivitySourceProvider.overrideWithValue(net), ...ai.overrides]);
    addTearDown(c.dispose);
    c.listen(recordingsProvider, (_, _) {});
    return c;
  }

  Future<void> seedPlain() async {
    final audio = File(p.join(tmp.path, 'a.m4a'))..writeAsBytesSync(List.filled(2048, 7));
    await seedRecording(db, 'a', title: 'Call with Megan', audioPath: audio.path, durationMs: 3000, fileSize: 2048);
  }

  /// Recording "a" with transcript "t" (a summary, a line, an auto tag).
  Future<void> seedTranscribed() async {
    await db.insertRecording(const RecordingsCompanion(
      id: Value('a'),
      title: Value('Kickoff with Emma'),
      audioFilePath: Value('/nowhere/a.m4a'),
      durationMs: Value(11000),
      isTranscribed: Value(true),
    ));
    await db.insertTranscript(const TranscriptsCompanion(
      id: Value('t'),
      recordingId: Value('a'),
      fullText: Value('Emma: The budget is due on Monday.'),
      summary: Value('Budget due Monday.'),
      summaryModel: Value('gemini-flash'),
    ));
    await db.insertSegments([
      TranscriptSegmentsCompanion.insert(
          transcriptId: 't', speakerId: 'A', speakerLabel: 'Emma', startMs: 0, endMs: 4000,
          segmentText: 'The budget is due on Monday.', orderIndex: 0),
    ]);
    await db.insertTagsForRecording('a', ['budget'], isAutoGenerated: true);
  }

  Future<Map<String, Object?>> snapshot() async {
    final t = await db.getTranscriptForRecording('a');
    final r = (await db.getRecording('a'))!;
    return {
      'transcript': t == null ? null : (t.id, t.fullText, t.summary),
      'segments': [for (final s in await db.getSegments('t')) (s.id, s.segmentText)],
      'tags': [for (final t in await db.getTagsForRecording('a')) (t.tag, t.isAutoGenerated)],
      'recording': (r.isTranscribed, r.jobStatus, r.jobError),
    };
  }

  List<HoloToast> toasts(ProviderContainer c) {
    final t = c.read(glassToastsProvider);
    return [...t.toasts, ...t.queued];
  }

  Future<void> until(FutureOr<bool> Function() done) async {
    for (var i = 0; i < 400 && !await done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  group('a phone job', () {
    test('Transcribe again stopped mid-run: the old transcript, summary and tags come back', () async {
      final c = container();
      await seedTranscribed();
      final before = await snapshot();
      await RecordingActions(db, 'a', invalidate: c.invalidate).resetTranscription();
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => ai.engine.runs == 1);

      expect(await m.stopTranscription('a'), isTrue);
      expect(m.getTask('a'), isNull, reason: 'over at once, while the engine still runs');
      gate.complete();
      await pumpEventQueue();

      expect(await snapshot(), before, reason: 'exactly as before Transcribe again');
      expect(await db.getAllUsageLogs(), isEmpty);
      final toast = toasts(c).single;
      expect(toast.message, 'Transcription stopped');
      expect(toast.sub, 'Your old transcript is kept.');
    });

    test('a first transcription stopped mid-run: not transcribed, nothing saved', () async {
      final c = container();
      await seedPlain();
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => ai.engine.runs == 1);

      await m.stopTranscription('a');
      gate.complete();
      await until(() => m.getTask('a') == null);

      final r = (await db.getRecording('a'))!;
      expect((r.isTranscribed, r.jobStatus, r.jobError), (false, JobStatus.idle, null));
      expect(await db.getTranscriptForRecording('a'), isNull);
      expect(await db.getAllUsageLogs(), isEmpty);
      final toast = toasts(c).single;
      expect((toast.message, toast.sub), ('Transcription stopped', 'The recording is kept.'));
    });

    test('the notification’s Stop transcribing stops the job it names', () async {
      final c = container();
      await seedPlain();
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => ai.engine.runs == 1);

      final buttons = BackgroundWorkKeeper.composeButtons();
      expect([for (final b in buttons) (b.id, b.text)], [('work_stop:transcribe:a', 'Stop transcribing')]);
      BackgroundWorkKeeper.handleTaskData(buttons.single.id);
      expect(m.getTask('a'), isNull, reason: 'over at once, while the engine still runs');
      expect(BackgroundWorkKeeper.composeButtons(), isEmpty, reason: 'its notification is gone');
      gate.complete();
      await until(() => toasts(c).isNotEmpty);

      expect((await db.getRecording('a'))!.isTranscribed, isFalse);
      expect(toasts(c).single.sub, 'The recording is kept.');
    });

    test('waiting behind another phone job: Stop takes it out of the line at once', () async {
      final c = container();
      await seedPlain();
      final audio = File(p.join(tmp.path, 'b.m4a'))..writeAsBytesSync(List.filled(2048, 7));
      await seedRecording(db, 'b', title: 'Lunch with Jake', audioPath: audio.path, durationMs: 3000, fileSize: 2048);
      // Another phone job holds the phone's one job lane (tags, a summary).
      final lane = Completer<void>();
      final other = LocalAiLane.instance.run(() => lane.future);
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await m.startTranscription('b');
      await pumpEventQueue();
      expect(m.getTask('a')!.isComplete, isFalse);

      expect(await m.stopTranscription('a'), isTrue);
      expect(await m.stopTranscription('b'), isTrue);

      expect(m.getTask('a'), isNull, reason: 'it never started: no Stopping… until the lane frees');
      expect(m.getTask('b'), isNull);
      for (final id in ['a', 'b']) {
        final r = (await db.getRecording(id))!;
        expect((r.isTranscribed, r.jobStatus, r.jobError), (false, JobStatus.idle, null));
      }
      expect({for (final t in toasts(c)) (t.message, t.sub)}, {('Transcription stopped', 'The recording is kept.')});
      lane.complete();
      await other;
      gate.complete();
      await pumpEventQueue();
      expect(ai.engine.runs, 0, reason: 'nothing ran after the lane freed');
      expect(BackgroundWorkKeeper.composeButtons(), isEmpty);
    });

    test('the app killed after Stop, before the job ended: a first transcription is just stopped', () async {
      final c = container();
      await seedPlain();
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => ai.engine.runs == 1);
      // Killed right after the tap: only the Stop itself was remembered.
      await rememberStopAsked('a', asked: true);

      // The next start (the killed job never ends).
      db.heldThisRun.clear();
      final next = container();
      await next.read(interruptedJobsRecoveryProvider.future);

      final r = (await db.getRecording('a'))!;
      expect((r.isTranscribed, r.jobStatus, r.jobError), (false, JobStatus.idle, null),
          reason: 'not "Stopped when the app closed"');
      // The old process's job, let go so it ends before the test does.
      await m.stopTranscription('a');
      gate.complete();
    });

    test('the app killed after Stop of Transcribe again: the old transcript is kept, no failure', () async {
      final c = container();
      await seedTranscribed();
      final before = await snapshot();
      await RecordingActions(db, 'a', invalidate: c.invalidate).resetTranscription();
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => ai.engine.runs == 1);
      // Killed right after the tap: only the Stop itself was remembered.
      await rememberStopAsked('a', asked: true);

      db.heldThisRun.clear();
      final next = container();
      await next.read(interruptedJobsRecoveryProvider.future);

      expect(await snapshot(), before);
      final toast = toasts(next).single;
      expect((toast.message, toast.sub), ('Transcription stopped', 'Your old transcript is kept.'));
      await m.stopTranscription('a');
      gate.complete();
    });

    test('the app killed mid-run without a Stop: still "Stopped when the app closed"', () async {
      final c = container();
      await seedPlain();
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => ai.engine.runs == 1);

      final next = container();
      await next.read(interruptedJobsRecoveryProvider.future);

      final r = (await db.getRecording('a'))!;
      expect(r.jobStatus, JobStatus.failed);
      expect(r.jobError, startsWith('Stopped when the app closed'));
      await m.stopTranscription('a');
      gate.complete();
      await until(() => m.getTask('a') == null);
    });

    test('a finished job keeps no Stop while its tags still run under it', () async {
      final c = container();
      await seedPlain();
      gate.complete();
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await m.getTask('a')!.future;

      expect(BackgroundWorkKeeper.composeButtons(), isEmpty);
      expect(await m.stopTranscription('a'), isFalse, reason: 'nothing to stop');
      expect((await db.getRecording('a'))!.isTranscribed, isTrue);
    });
  });

  group('a cloud job', () {
    setUp(() {
      mockStorage(
        prefs: {PrefKeys.dataUseConsent: true, PrefKeys.defaultTranscriptionModel: _gemini, 'auto_tag': false},
        keys: _geminiKey,
      );
    });

    test('waiting offline: Stop takes it out of the line, nothing is sent', () async {
      net.online = false;
      final c = container();
      await seedPlain();
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => m.getTask('a')?.isWaitingForNetwork ?? false);

      expect(await m.stopTranscription('a'), isTrue);

      expect(m.getTask('a'), isNull);
      expect(http.requests, isEmpty);
      final r = (await db.getRecording('a'))!;
      expect((r.isTranscribed, r.jobStatus), (false, JobStatus.idle));
      expect(toasts(c).single.message, 'Transcription stopped');
    });

    /// The network drops while the first request is on its way.
    void dropNetwork(void Function() onDropped) {
      // One try, so the test doesn't wait out the pauses between tries.
      final json = File(appAsset).readAsStringSync();
      readAppTuning(json.replaceFirst('"retryMaxAttempts": 4', '"retryMaxAttempts": 1'));
      addTearDown(() => readAppTuning(json));
      http.reset((_) {
        net.online = false;
        onDropped();
        throw const SocketException('gone');
      });
    }

    Future<void> expectStopped(ProviderContainer c, BackgroundTranscriptionManager m) async {
      await pumpEventQueue();
      expect(m.getTask('a'), isNull);
      expect((await db.getRecording('a'))!.jobStatus, JobStatus.idle);
      expect(toasts(c).single.message, 'Transcription stopped');
      final sent = http.requests.length;
      net.online = true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(http.requests, hasLength(sent), reason: 'nothing starts again once the network is back');
      expect((await db.getRecording('a'))!.jobStatus, JobStatus.idle);
      expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    }

    test('Stop while holo checks whether the network is gone: the job doesn’t wait for it', () async {
      final hooked = net = _HookedNet();
      late BackgroundTranscriptionManager m;
      bool? stopped;
      dropNetwork(() => hooked.onCheck = () async {
            hooked.onCheck = null;
            stopped = await m.stopTranscription('a');
          });
      final c = container();
      await seedPlain();
      m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => stopped != null);

      expect(stopped, isTrue);
      await expectStopped(c, m);
    });

    test('Stop while the job is being put back in the line: it leaves the line', () async {
      await db.close();
      final hook = _OnUpdate();
      db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(hook));
      late BackgroundTranscriptionManager m;
      bool? stopped;
      // The next update marks the job as waiting.
      dropNetwork(() => hook.onUpdate = () => unawaited(m.stopTranscription('a').then((v) => stopped = v)));
      final c = container();
      await seedPlain();
      m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => stopped != null);

      expect(stopped, isTrue);
      await expectStopped(c, m);
    });

    test('Transcribe again waiting offline: Stop brings the old one back', () async {
      net.online = false;
      final c = container();
      await seedTranscribed();
      final before = await snapshot();
      await RecordingActions(db, 'a', invalidate: c.invalidate).resetTranscription();
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => m.getTask('a')?.isWaitingForNetwork ?? false);

      await m.stopTranscription('a');

      expect(await snapshot(), before);
      expect(http.requests, isEmpty);
      expect(toasts(c).single.sub, 'Your old transcript is kept.');
    });

    test('Stop while the answer is on its way: nothing saved, but the paid request is logged', () async {
      late BackgroundTranscriptionManager m;
      Map<String, dynamic> word(String text, double s) =>
          {'type': 'word_info', 'text': text, 'speaker': 'spk:0', 'start_offset': '${s}s', 'end_offset': '${s + 0.4}s'};
      http.reset((r) async {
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
          // Stop tapped while Gemini is answering: the answer still comes
          // (and is billed), then thrown away.
          await m.stopTranscription('a');
          return FakeReply.json(200, {
            'status': 'completed',
            'steps': [
              {
                'type': 'model_output',
                'content': [
                  {
                    'type': 'text',
                    'text': 'We booked the train.',
                    'annotations': [for (final (i, w) in ['We', 'booked', 'the', 'train.'].indexed) word(w, i * 0.5)],
                  },
                ],
              },
            ],
          });
        }
        return FakeReply.json(200, {});
      });
      final c = container();
      await seedPlain();
      m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      final task = m.getTask('a')!;
      await task.future.timeout(const Duration(seconds: 5));
      await until(() => m.getTask('a') == null);
      // The answer is logged in the background, after the job ended.
      await until(() async => (await db.getAllUsageLogs()).isNotEmpty);

      expect(await db.getTranscriptForRecording('a'), isNull, reason: 'nothing half-made is saved');
      final logs = await db.getAllUsageLogs();
      expect([for (final l in logs) (l.operationType, l.model, l.audioDurationSeconds)], [('transcription', _gemini, 3)],
          reason: 'the 3 s recording was sent and answered, so paid for');
      expect(toasts(c).single.sub, 'The recording is kept. The part already sent is still charged by Gemini.');
    });

    // QA 1.1.8 N3: a cloud Stop showed "Stopping…" for ~2 min while it
    // waited for a part already sent. Now the job ends for the user at once;
    // the part answers in the background, its cost logged, its transcript
    // thrown away, and it can't touch a new run of the same recording.
    test('Stop with a part on its way ends at once; a new Transcribe right after keeps its own transcript', () async {
      Map<String, dynamic> answer(String text) => {
            'status': 'completed',
            'steps': [
              {
                'type': 'model_output',
                'content': [
                  {
                    'type': 'text',
                    'text': text,
                    'annotations': [
                      {'type': 'word_info', 'text': text, 'speaker': 'spk:0', 'start_offset': '0s', 'end_offset': '1s'}
                    ],
                  },
                ],
              },
            ],
          };
      final firstAnswer = Completer<void>();
      var asked = 0;
      http.reset((r) async {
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
          if (++asked == 1) {
            // The first run's part: answered only after the second run is done.
            await firstAnswer.future;
            return FakeReply.json(200, answer('The old answer.'));
          }
          return FakeReply.json(200, answer('The new answer.'));
        }
        return FakeReply.json(200, {});
      });
      final c = container();
      await seedPlain();
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await until(() => asked == 1);

      expect(await m.stopTranscription('a'), isTrue);
      expect(m.getTask('a'), isNull, reason: 'over at once: the button is Transcribe again, not Stopping…');
      expect(BackgroundWorkKeeper.composeButtons(), isEmpty, reason: 'its notification is gone');
      var r = (await db.getRecording('a'))!;
      expect((r.isTranscribed, r.jobStatus, r.jobError), (false, JobStatus.idle, null));
      expect([for (final t in toasts(c)) (t.message, t.sub)],
          [('Transcription stopped', 'The recording is kept. The part already sent is still charged by Gemini.')]);

      // Transcribe again right away: it runs and saves its own transcript.
      await m.startTranscription('a');
      final next = m.getTask('a')!;
      await next.future.timeout(const Duration(seconds: 5));
      expect((await db.getTranscriptForRecording('a'))?.fullText, contains('The new answer.'));

      // The old part answers now: its cost is logged, nothing else changes.
      firstAnswer.complete();
      await until(() async => (await db.getAllUsageLogs()).length == 2);
      await pumpEventQueue();
      expect((await db.getTranscriptForRecording('a'))?.fullText, contains('The new answer.'),
          reason: 'the old answer is thrown away, never saved over the new one');
      final logs = await db.getAllUsageLogs();
      expect([for (final l in logs) (l.operationType, l.audioDurationSeconds)], [('transcription', 3), ('transcription', 3)],
          reason: 'both requests were answered, so both were paid for');
      r = (await db.getRecording('a'))!;
      expect((r.isTranscribed, r.jobStatus), (true, JobStatus.idle));
      expect(toasts(c).where((t) => t.message == 'Transcription stopped').length, 1, reason: 'no second toast');
    });

    test('a part waiting out a rate limit: Stop wakes it, nothing is resent or saved, no cost', () async {
      var waiting = false;
      http.reset((r) {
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
          waiting = true;
          return FakeReply.json(429, {
            'error': {
              'code': 429,
              'message': 'Rate limit exceeded (limit: 10000 input tokens per minute on Tier 1)',
              'status': 'RESOURCE_EXHAUSTED',
              'details': [
                {'@type': 'type.googleapis.com/google.rpc.RetryInfo', 'retryDelay': '600s'}
              ],
            }
          });
        }
        return FakeReply.json(200, {});
      });
      final c = container();
      await seedPlain();
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      final task = m.getTask('a')!;
      await until(() => waiting);
      expect(waiting, isTrue, reason: 'the part reached its 429 wait');
      // The fake has sent its 429; wait until holo itself is waiting out the
      // rate limit, or under load Stop can land while the part is on its way.
      await until(() => task.progress?.rateLimited ?? false);
      expect(task.progress?.rateLimited, isTrue, reason: 'holo is waiting out the rate limit');

      await m.stopTranscription('a');
      await task.future.timeout(const Duration(seconds: 5));
      await until(() => m.getTask('a') == null);

      expect(http.requests.where((r) => r.uri.path == '/v1beta/interactions').length, 1, reason: 'never sent again');
      expect(await db.getTranscriptForRecording('a'), isNull);
      expect(await db.getAllUsageLogs(), isEmpty);
      final r = (await db.getRecording('a'))!;
      expect((r.isTranscribed, r.jobStatus, r.jobError), (false, JobStatus.idle, null));
      expect(toasts(c).single.sub, 'The recording is kept.');
    });
  });

  group('the background-work notification', () {
    test('Stop transcribing only on a stoppable job it names; never on "N recordings in queue"', () async {
      var stops = 0;
      await BackgroundWorkKeeper.begin('transcribe:x', 'Waiting to transcribe “A”', queued: true, onStop: () => stops++);
      expect(BackgroundWorkKeeper.composeButtons().single.id, 'work_stop:transcribe:x');

      await BackgroundWorkKeeper.begin('transcribe:y', 'Waiting to transcribe “B”', queued: true, onStop: () {});
      expect(BackgroundWorkKeeper.composeText(), '2 recordings in queue');
      expect(BackgroundWorkKeeper.composeButtons(), isEmpty);

      await BackgroundWorkKeeper.begin('summary:z', 'Summarizing…');
      expect(BackgroundWorkKeeper.composeButtons(), isEmpty, reason: 'it names the summary');

      await BackgroundWorkKeeper.update('transcribe:x', 'Transcribing “A” · 10%', queued: false);
      await BackgroundWorkKeeper.end('summary:z');
      expect(BackgroundWorkKeeper.composeButtons().single.text, 'Stop transcribing',
          reason: 'an update keeps the Stop');
      BackgroundWorkKeeper.handleTaskData('rec_stop');
      expect(stops, 0, reason: 'the recording notification’s Stop is not ours');
      BackgroundWorkKeeper.handleTaskData('work_stop:transcribe:x');
      expect(stops, 1);

      await BackgroundWorkKeeper.clearStop('transcribe:x');
      expect(BackgroundWorkKeeper.composeButtons(), isEmpty);
    });
  });
}
