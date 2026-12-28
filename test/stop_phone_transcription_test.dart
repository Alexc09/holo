// Stop ends a phone transcription at once, whatever step it is in, although
// the phone's speech engine can't always be interrupted (speaker detection is
// one native call). The stopped run winds down unseen: its progress, result
// and errors are ignored, its files stay until it ends, at most one winds
// down beside a new transcription, and the phone's language model waits for
// it. The engine here never answers by itself, not even after the stop flag,
// until the test lets it.
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_pipeline.dart';
import 'package:holo/core/local_ai/local_speech_engine.dart';
import 'package:holo/core/local_ai/local_transcription_client.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/services/local_ai_lane.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/screens/recording_actions.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/phone_transcription_queue.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/audio_tools_fakes.dart';
import 'support/fakes.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';

/// One engine run the test ends by hand.
class _Run {
  _Run(this.job, this.onProgress);
  final LocalSpeechJob job;
  final void Function(LocalStage, double) onProgress;
  final _answer = Completer<LocalSpeechOutput>();

  bool get sawStop => File(job.stopFlagPath).existsSync();
  void says(String text) => _end(() => _answer.complete(LocalSpeechOutput(asr: [AsrSeg(start: 0, end: 5, text: text)])));
  void stops() => _end(() => _answer.complete(const LocalSpeechOutput(asr: [], stopped: true)));
  void fails() => _end(() => _answer.completeError(StateError('native')));
  void _end(void Function() end) {
    if (!_answer.isCompleted) end();
  }
}

class _HeldEngine extends FakeSpeechEngine {
  _HeldEngine() : super(const []);
  final all = <_Run>[];

  @override
  Future<LocalSpeechOutput> run(LocalSpeechJob job, void Function(LocalStage, double) onProgress) {
    runs++;
    final run = _Run(job, onProgress);
    all.add(run);
    return run._answer.future;
  }
}

/// FFmpeg that decodes only once [gate] opens.
class _HeldDecode extends FakeAudioTools {
  final gate = Completer<void>();

  @override
  Future<bool> ffmpegArgs(List<String> args) async {
    await gate.future;
    return super.ffmpegArgs(args);
  }
}

/// A phone language model that answers only when the test says so.
class _HeldLlm extends FakeLlmEngine {
  _HeldLlm() : super('');
  final answer = Completer<Map<String, Object?>>();
  int calls = 0;

  @override
  Future<Map<String, Object?>> generate(Map<String, Object?> args) {
    calls++;
    return answer.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ai = PhoneAi.use();
  late _HeldEngine engine;

  setUp(() {
    ai.engine = engine = _HeldEngine();
    ai.ready(speechPackIds);
  });
  // Every run ends with its test.
  tearDown(() async {
    for (var i = 0; i < 5; i++) {
      for (final r in [...engine.all]) {
        r.stops();
      }
      await pumpEventQueue();
    }
  });

  Future<void> until(FutureOr<bool> Function() done) async {
    for (var i = 0; i < 400 && !await done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(await done(), isTrue, reason: 'waited 2 s');
  }

  List<String> workFiles() =>
      ai.work.existsSync() ? [for (final f in ai.work.listSync()) f.uri.pathSegments.last] : const [];

  group('the client', () {
    // The poll never comes in a test: only the Stop itself can end the job.
    LocalTranscriptionClient client(
            {Duration stopPoll = const Duration(hours: 1),
            Duration? length = const Duration(minutes: 1),
            void Function(bool)? onWait}) =>
        LocalTranscriptionClient(
          store: ai.store,
          settings: const LocalAiSettings(),
          workDir: ai.work,
          threads: 1,
          turnLimits: phoneTurnLimits,
          engine: engine,
          stopPoll: stopPoll,
          audioLength: length,
          onWaitForStopped: onWait,
        );

    /// Starts a job and keeps how it ended ('' while it runs).
    ({TranscriptionStop stop, List<double> progress, String Function() ended}) start(
        {Future<bool> Function()? check,
        Duration stopPoll = const Duration(hours: 1),
        Duration? length = const Duration(minutes: 1),
        void Function(bool)? onWait}) {
      final stop = TranscriptionStop(check: check);
      final progress = <double>[];
      var ended = '';
      unawaited(client(stopPoll: stopPoll, length: length, onWait: onWait).transcribeOnDevice('/rec.m4a', stop: stop, onProgress: progress.add).then(
          (r) => ended = r.fullText,
          onError: (Object e) => ended = e is TranscriptionStoppedException ? 'stopped' : '$e'));
      return (stop: stop, progress: progress, ended: () => ended);
    }

    for (final stage in [LocalStage.vad, LocalStage.asr, LocalStage.speakers]) {
      test('Stop during ${stage.name}: over at once, the flag raised, later progress and result ignored', () async {
        final job = start();
        await until(() => engine.runs == 1);
        final run = engine.all.single..onProgress(stage, 0.5);
        final seen = [...job.progress];

        job.stop.stop();
        await Future<void>.delayed(Duration.zero);
        expect(job.ended(), 'stopped');
        expect(run.sawStop, isTrue, reason: 'raised at the Stop, not at the next poll');

        run.onProgress(stage, 1);
        run.says('Too late.');
        await pumpEventQueue();
        expect(job.progress, seen);
        expect(job.ended(), 'stopped');
        expect(workFiles(), isEmpty, reason: 'its files go when it really ends');
      });
    }

    test('Stop while FFmpeg decodes: over at once, and the engine never starts', () async {
      final ffmpeg = _HeldDecode();
      final undo = useAudioTools(ffmpeg);
      addTearDown(undo);
      final job = start();
      await pumpEventQueue();
      job.stop.stop();
      await Future<void>.delayed(Duration.zero);
      expect(job.ended(), 'stopped');
      ffmpeg.gate.complete();
      await until(() => workFiles().isEmpty);
      await pumpEventQueue();
      expect(engine.runs, 0);
    });

    test('a stopped run that fails later: no unhandled error, its files gone', () async {
      final job = start();
      await until(() => engine.runs == 1);
      job.stop.stop();
      await pumpEventQueue();
      engine.all.single.fails();
      await pumpEventQueue();
      expect(job.ended(), 'stopped');
      expect(workFiles(), isEmpty);
    });

    test('the recording deleted mid-run: over at the next poll', () async {
      var deleted = false;
      final job = start(check: () async => deleted, stopPoll: const Duration(milliseconds: 10));
      await until(() => engine.runs == 1);
      deleted = true;
      await until(() => job.ended() == 'stopped');
      expect(engine.all.single.sawStop, isTrue);
    });

    test('a new run’s sweep leaves the stopped run’s files, and frees a killed one’s', () async {
      final first = start();
      await until(() => engine.runs == 1);
      first.stop.stop();
      await pumpEventQueue();
      File('${ai.work.path}/local_1.pcm').createSync();

      final second = start();
      await until(() => engine.runs == 2);
      expect(engine.all[0].sawStop, isTrue, reason: 'without its flag it would carry on');
      expect(File(engine.all[0].job.pcmPath).existsSync(), isTrue);
      expect(workFiles(), isNot(contains('local_1.pcm')));

      engine.all[0].stops();
      await pumpEventQueue();
      expect(File(engine.all[0].job.pcmPath).existsSync(), isFalse);
      expect(engine.all[0].sawStop, isFalse);
      expect(File(engine.all[1].job.pcmPath).existsSync(), isTrue);
      expect(engine.all[1].sawStop, isFalse, reason: 'the new run isn’t stopped');
      engine.all[1].says('The new one.');
      await until(() => second.ended() == 'The new one.');
      expect(workFiles(), isEmpty);
    });

    test('two stopped runs still winding down: the third waits for one to end; a Stop while waiting ends at once',
        () async {
      for (var i = 0; i < 2; i++) {
        final job = start();
        await until(() => engine.runs == i + 1);
        job.stop.stop();
        await pumpEventQueue();
        expect(job.ended(), 'stopped');
      }
      final waiting = start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(engine.runs, 2);
      waiting.stop.stop();
      await Future<void>.delayed(Duration.zero);
      expect(waiting.ended(), 'stopped');

      final third = start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(engine.runs, 2);
      engine.all[0].stops();
      await until(() => engine.runs == 3);
      engine.all[2].says('The third one.');
      await until(() => third.ended() == 'The third one.');
      expect(engine.runs, 3, reason: 'the one stopped while waiting never ran');
    });
  });

  group('recordings too long to run side by side (app.json: 2 hours together)', () {
    LocalTranscriptionClient client(Duration? length, [void Function(bool)? onWait]) => LocalTranscriptionClient(
          store: ai.store,
          settings: const LocalAiSettings(),
          workDir: ai.work,
          threads: 1,
          turnLimits: phoneTurnLimits,
          engine: engine,
          audioLength: length,
          onWaitForStopped: onWait,
        );

    /// Leaves a stopped run of [length] winding down.
    Future<void> stopOne(Duration? length) async {
      final stop = TranscriptionStop();
      final over = expectLater(
          client(length).transcribeOnDevice('/a.m4a', stop: stop), throwsA(isA<TranscriptionStoppedException>()));
      await until(() => engine.runs == 1);
      stop.stop();
      await over;
    }

    for (final (name, stopped, next, waits) in [
      ('exactly 2 hours together', const Duration(minutes: 70), const Duration(minutes: 50), false),
      ('a second over 2 hours', const Duration(minutes: 70), const Duration(minutes: 50, seconds: 1), true),
      ('a stopped one of unknown length', null, const Duration(minutes: 1), true),
      ('a new one of unknown length', const Duration(minutes: 1), null, true),
    ]) {
      test('$name: the new one ${waits ? 'waits for the stopped one, and says so' : 'starts beside it'}', () async {
        await stopOne(stopped);
        final said = <bool>[];
        final result = client(next, said.add).transcribeOnDevice('/b.m4a', stop: TranscriptionStop());
        if (waits) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(engine.runs, 1);
          expect(said, [true]);
          engine.all[0].stops();
        }
        await until(() => engine.runs == 2);
        expect(said, waits ? [true, false] : isEmpty);
        engine.all[1].says('The new one.');
        expect((await result).fullText, 'The new one.');
      });
    }

    test('a Stop ends the wait at once', () async {
      await stopOne(const Duration(hours: 5));
      final stop = TranscriptionStop();
      var over = false;
      unawaited(client(const Duration(hours: 5))
          .transcribeOnDevice('/b.m4a', stop: stop)
          .then((_) {}, onError: (Object _) => over = true));
      await pumpEventQueue();
      stop.stop();
      await Future<void>.delayed(Duration.zero);
      expect(over, isTrue);
      expect(engine.runs, 1);
    });

    test('a long recording with nothing winding down starts at once', () async {
      final result = client(const Duration(hours: 5)).transcribeOnDevice('/b.m4a');
      await until(() => engine.runs == 1);
      engine.all[0].says('Long.');
      expect((await result).fullText, 'Long.');
    });
  });

  group('the app', () {
    late AppDatabase db;
    late FakeConnectivity net;
    late ProviderContainer c;
    late BackgroundTranscriptionManager m;

    setUp(() async {
      mockStorage(prefs: {PrefKeys.aiPlace: 'phone', PrefKeys.autoTag: false});
      db = memoryDb();
      net = FakeConnectivity();
      c = dbContainer(db, [connectivitySourceProvider.overrideWithValue(net), ...ai.overrides]);
      c.listen(recordingsProvider, (_, _) {});
      m = c.read(backgroundTranscriptionProvider.notifier);
      await db.insertRecording(const RecordingsCompanion(
        id: Value('a'),
        title: Value('Call with Megan'),
        audioFilePath: Value('/nowhere/a.m4a'),
        durationMs: Value(11000),
      ));
    });
    tearDown(() async {
      for (final r in engine.all) {
        r.stops();
      }
      await pumpEventQueue();
      c.dispose();
      await net.close();
      await db.close();
    });

    List<HoloToast> toasts() => [...c.read(glassToastsProvider).toasts, ...c.read(glassToastsProvider).queued];

    for (final late in ['result', 'error']) {
      test('Stop, then Transcribe again: starts at once and keeps its own transcript; the old run’s late $late is ignored',
          () async {
        await m.startTranscription('a');
        await until(() => engine.runs == 1);
        final old = engine.all[0]..onProgress(LocalStage.speakers, 0.4);

        final stopping = m.stopTranscription('a');
        expect(m.getTask('a'), isNull, reason: 'no Stopping… to wait through');
        expect(BackgroundWorkKeeper.composeButtons(), isEmpty, reason: 'its notification is gone');
        expect(await stopping, isTrue);
        final row = (await db.getRecording('a'))!;
        expect((row.jobStatus, row.jobError), (JobStatus.idle, null));
        expect(toasts().last.message, 'Transcription stopped');

        await m.startTranscription('a');
        await until(() => engine.runs == 2);
        final task = m.getTask('a')!;
        old.onProgress(LocalStage.speakers, 1);
        final before = task.progress?.progress;
        late == 'result' ? old.says('The old one.') : old.fails();
        await pumpEventQueue();
        expect(task.isComplete, isFalse);
        expect(task.progress?.progress, before);
        expect(before ?? 0, lessThan(0.5), reason: 'the old run’s progress never shows');

        engine.all[1].says('The new one after a late $late.');
        await task.future;
        expect(task.error, isNull);
        expect((await db.getTranscriptForRecording('a'))!.fullText, contains('The new one after a late $late.'));
        await until(() => workFiles().isEmpty);
      });
    }

    test('a 3-hour recording stopped and transcribed again: the page says what it waits for, Stop still works', () async {
      await (db.update(db.recordings)..where((r) => r.id.equals('a')))
          .write(const RecordingsCompanion(durationMs: Value(3 * 60 * 60 * 1000)));
      await m.startTranscription('a');
      await until(() => engine.runs == 1);
      await m.stopTranscription('a');

      await m.startTranscription('a');
      await until(() => m.getTask('a')?.progress?.isWaitingForStopped ?? false);
      expect(m.getTask('a')!.progress!.label, 'Finishing the stopped transcription first…');
      expect(BackgroundWorkKeeper.composeText(), 'Waiting to transcribe “Call with Megan” on this phone');
      expect(await m.stopTranscription('a'), isTrue);
      expect(m.getTask('a'), isNull);
      expect(engine.runs, 1);

      await m.startTranscription('a');
      await until(() => m.getTask('a')?.progress?.isWaitingForStopped ?? false);
      final task = m.getTask('a')!;
      engine.all[0].stops();
      await until(() => engine.runs == 2);
      expect(task.progress!.isWaitingForStopped, isFalse);
      engine.all[1].says('The new one.');
      await task.future;
      expect(task.error, isNull);
    });

    test('Transcribe again stopped: the old transcript, summary and tags are back, and stay when the old run ends',
        () async {
      await db.insertTranscript(const TranscriptsCompanion(
        id: Value('t'),
        recordingId: Value('a'),
        fullText: Value('Emma: The budget is due on Monday.'),
        summary: Value('Budget due Monday.'),
      ));
      await db.insertTagsForRecording('a', ['budget'], isAutoGenerated: true);
      await (db.update(db.recordings)..where((r) => r.id.equals('a')))
          .write(const RecordingsCompanion(isTranscribed: Value(true)));
      Future<Object> saved() async {
        final t = (await db.getTranscriptForRecording('a'))!;
        return '${t.id} ${t.fullText} ${t.summary} ${[for (final g in await db.getTagsForRecording('a')) g.tag]} '
            '${(await db.getRecording('a'))!.isTranscribed}';
      }

      final before = await saved();
      await RecordingActions(db, 'a', invalidate: c.invalidate).resetTranscription();
      await m.startTranscription('a');
      await until(() => engine.runs == 1);
      await m.stopTranscription('a');
      expect(await saved(), before);
      expect(toasts().single.sub, 'Your old transcript is kept.');

      engine.all.single.says('Too late.');
      await pumpEventQueue();
      expect(await saved(), before);
      expect(await db.getAllUsageLogs(), isEmpty);
    });

    // The run whose transcript is saved still tags on the phone: Stop has to
    // reach the new one waiting behind it, not that run.
    test('Transcribe again while its tags are still being written: Stop ends the waiting job, and its hold outlives the '
        'old run', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(PrefKeys.autoTag, true);
      await prefs.setString(PrefKeys.defaultTagModel, AppConstants.tagModelQwen);
      c.invalidate(settingsProvider);
      await c.read(settingsProvider.future);
      ai.ready([...speechPackIds, ...tagsPackIds]);
      final llm = _HeldLlm();
      LocalLlm.instance = LocalLlm(engine: llm, lane: LocalAiLane.instance.run);

      await m.startTranscription('a');
      await until(() => engine.runs == 1);
      engine.all[0].says('The budget is due on Monday.');
      await until(() => llm.calls == 1);
      final old = (await db.getTranscriptForRecording('a'))!.fullText;

      Future<void> again() async {
        await RecordingActions(db, 'a', invalidate: c.invalidate).resetTranscription();
        await m.startTranscription('a');
        expect(m.getTask('a')!.phase, TranscriptionJobPhase.queued, reason: 'the tags hold the phone');
      }

      await again();
      expect(await m.stopTranscription('a'), isTrue);
      expect(m.getTask('a'), isNull);
      expect((await db.getTranscriptForRecording('a'))!.fullText, old);
      expect(toasts().last.sub, 'Your old transcript is kept.');
      expect(BackgroundWorkKeeper.composeText(), 'Tagging “Call with Megan”…', reason: 'the tags still need it');
      expect(BackgroundWorkKeeper.composeButtons(), isEmpty);

      // Again, and this time it runs: the old run's end must not end the new
      // job's background work, which has the same id.
      await again();
      llm.answer.complete({'text': '{"tags": ["budget"], "gist": "The budget is due on Monday"}'});
      await until(() => engine.runs == 2);
      await pumpEventQueue();
      expect(BackgroundWorkKeeper.hasActiveJobs, isTrue);
      expect(BackgroundWorkKeeper.composeButtons(), isNotEmpty);
      expect(await db.getTagsForRecording('a'), isEmpty, reason: 'the old tags are out of sight with their transcript');
      await m.stopTranscription('a');
      expect(m.getTask('a'), isNull);
      final back = (await db.getTranscriptForRecording('a'))!;
      expect(back.fullText, old);
      // The tags the old run finished meanwhile come back with it.
      expect([for (final t in await db.getTagsForRecording('a')) t.tag], ['budget']);
      expect(back.gist, 'The budget is due on Monday');
    });

    test('the recording deleted mid-run: the job ends and nothing is saved', () async {
      await m.startTranscription('a');
      await until(() => engine.runs == 1);
      await db.deleteRecording('a');
      await until(() => m.getTask('a') == null);
      expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
      engine.all.single.says('Too late.');
      await pumpEventQueue();
      expect(await db.getTranscriptForRecording('a'), isNull);
    });

    test('the phone’s language model waits until no stopped run is left; a new transcription goes first', () async {
      ai.ready(tagsPackIds);
      final llm = ai.llmAnswers('Tags.');
      await m.startTranscription('a');
      await until(() => engine.runs == 1);
      // Asked for while the transcription ran, and again after its Stop.
      final asked = [LocalLlm.instance.complete('one', system: '', model: AppConstants.tagModelQwen)];
      await m.stopTranscription('a');
      asked.add(LocalLlm.instance.complete('two', system: '', model: AppConstants.tagModelQwen));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(llm.prompts, isEmpty);

      await m.startTranscription('a');
      await until(() => engine.runs == 2);
      engine.all[0].stops();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(llm.prompts, isEmpty, reason: 'the new transcription runs now');
      engine.all[1].says('The new one.');
      await Future.wait(asked);
      expect(llm.prompts.toSet(), {'one', 'two'});
    });
  });
}
