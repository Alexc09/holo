// Job routing for phone AI (1.1.8): where a transcription,
// its tags and its summary run for each Where AI runs. Phone jobs run one
// at a time in the phone's lane, offline, with no data-use consent and no
// key, and log Free usage rows; in Both a phone pick waits while its
// speech models are missing (never the cloud); On this phone never sends anything
// (a cloud job or a remembered cloud Retry is refused). A killed run's
// decoded audio is swept at app start. The phone's engines are stand-ins
// (support/phone_ai_fakes.dart); the cloud is FakeHttp.
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_pipeline.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/providers/local_notes.dart';
import 'package:holo/features/local_ai/services/local_ai_lane.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/fakes.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';

const _local = AppConstants.transcriptionModelLocal;
const _gemini = AppConstants.transcriptionModelGemini;
const _diarize = AppConstants.transcriptionModelDiarize;
const _geminiKey = {'gemini_api_key': 'AIza-test-key-0123456789012345678901'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final ai = PhoneAi.use();

  late AppDatabase db;
  late FakeConnectivity net;

  setUp(() {
    http.reset();
    ai.engine = FakeSpeechEngine(const [
      AsrSeg(start: 0, end: 5, text: 'We booked the train to Boston.'),
      AsrSeg(start: 6, end: 11, text: 'It leaves on Friday morning.'),
    ]);
    ai.ready(speechPackIds);
    db = memoryDb();
    net = FakeConnectivity();
  });

  tearDown(() async {
    await pumpEventQueue();
    await net.close();
    await db.close();
  });

  ProviderContainer container() {
    final c = dbContainer(db, [connectivitySourceProvider.overrideWithValue(net), ...ai.overrides]);
    addTearDown(c.dispose);
    c.listen(recordingsProvider, (_, _) {});
    return c;
  }

  Future<void> addRecording(String id) => db.insertRecording(RecordingsCompanion(
        id: Value(id),
        title: Value('Rec $id'),
        audioFilePath: Value('/nowhere/$id.m4a'),
        durationMs: const Value(11000),
      ));

  Future<void> until(FutureOr<bool> Function() done) async {
    for (var i = 0; i < 400 && !await done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  group('On this phone', () {
    // Consent and a Gemini key left from the cloud days, and cloud picks (a
    // restored backup): none of them may send anything.
    setUp(() => mockStorage(prefs: {
          PrefKeys.aiPlace: 'phone',
          PrefKeys.defaultTranscriptionModel: _gemini,
        }, keys: _geminiKey));

    test('no consent, no key, offline: the transcript is made on the phone, nothing sent, a Free usage row', () async {
      net.online = false;
      final c = container();
      await addRecording('a');
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await m.getTask('a')!.future;

      expect(m.getTask('a')!.error, isNull);
      expect(ai.engine.runs, 1);
      expect(http.requests, isEmpty);
      final t = (await db.getTranscriptForRecording('a'))!;
      expect(t.fullText, contains('Boston'));
      final rows = await db.watchUsageLogsForRecording('a').first;
      expect(rows.single.operationType, 'transcription');
      expect(rows.single.model, '$_local#xasr', reason: 'names the speech model that ran');
      expect(rows.single.provider, 'local');
      expect(rows.single.costUsd, 0);
      expect(await db.watchLatestTranscriptionModels().first, {'a': '$_local#xasr'});
      expect(c.read(localSpeechModelsProvider)['a'], isNotNull, reason: 'which phone model made it');
    });

    test('progress says it runs on this phone', () async {
      final c = container();
      await addRecording('a');
      final seen = <TranscriptionProgress>[];
      final m = c.read(backgroundTranscriptionProvider.notifier);
      c.listen(backgroundTranscriptionProvider, (_, s) {
        final p = s['a']?.progress;
        if (p != null) seen.add(p);
      });
      await m.startTranscription('a');
      await m.getTask('a')!.future;
      expect(seen, isNotEmpty);
      expect(seen.every((p) => p.onDevice && p.label == TranscriptionProgress.onDeviceLabel), isTrue);
      expect(seen.any((p) => p.isAwaitingServer), isFalse);
      expect(ai.service.texts.any((t) => t.contains('on this phone')), isTrue);
    });

    test('two phone jobs run one at a time: the second waits, numbered, then runs', () async {
      final gate = Completer<void>();
      ai.engine.gate = gate.future;
      final c = container();
      await addRecording('a');
      await addRecording('b');
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await m.startTranscription('b');
      await until(() => ai.engine.runs == 1);
      await pumpEventQueue();
      expect(ai.engine.runs, 1);
      expect(m.getTask('a')!.isRunning, isTrue);
      expect(m.getTask('b')!.isQueued, isTrue);
      expect(m.getTask('b')!.queuePosition, 1);

      gate.complete();
      await m.getTask('a')!.future;
      await m.getTask('b')!.future;
      expect(ai.engine.runs, 2);
      expect(m.getTask('b')!.error, isNull);
    });

    test('a waiting phone job can be taken out of the line (swipe-delete); data use withdrawn stops nothing', () async {
      final gate = Completer<void>();
      ai.engine.gate = gate.future;
      final c = container();
      await addRecording('a');
      await addRecording('b');
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await m.startTranscription('b');
      await until(() => ai.engine.runs == 1);

      await m.cancelAllQueued();
      expect(m.isTranscribing('b'), isTrue, reason: 'a phone job sends nothing: withdrawing data use leaves it');
      expect(await m.cancelQueued('b'), isTrue);
      expect(m.getTask('b'), isNull);

      gate.complete();
      await m.getTask('a')!.future;
      expect(m.getTask('a')!.error, isNull);
      expect(ai.engine.runs, 1);
    });

    test('a cloud job ("Re-transcribe in the cloud", a restored pick) is refused: nothing sent, Not transcribed', () async {
      final c = container();
      await addRecording('a');
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a', model: _gemini);
      await until(() => !m.isTranscribing('a'));
      expect(m.getTask('a'), isNull);
      final row = (await db.getRecording('a'))!;
      expect(row.jobStatus, JobStatus.idle);
      expect(row.isTranscribed, isFalse);
      expect(http.requests, isEmpty);
      expect(ai.engine.runs, 0);
    });

    test('a cloud Retry remembered from before is forgotten, so Retry runs on the phone', () async {
      final c = container();
      await addRecording('a');
      final m = c.read(backgroundTranscriptionProvider.notifier);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(PrefKeys.transcriptionRetryModels, '{"a": "$_gemini"}');
      expect(await m.retryModelFor('a'), isNull);
      expect(prefs.getString(PrefKeys.transcriptionRetryModels), isNull);

      await m.retryTranscription('a');
      await m.getTask('a')!.future;
      expect(ai.engine.runs, 1);
      expect(http.requests, isEmpty);
    });

    test('a summary never starts, by hand or automatically', () async {
      (await SharedPreferences.getInstance()).setBool(PrefKeys.autoSummary, true);
      final c = container();
      await addRecording('a');
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await m.getTask('a')!.future;
      await c.read(backgroundSummaryProvider.notifier).startSummary('a', modelId: AppConstants.defaultSummaryModel);
      await pumpEventQueue();
      expect(c.read(backgroundSummaryProvider).containsKey('a'), isFalse);
      expect(http.requests, isEmpty);
    });

    test('auto-tag with the tags model downloaded: tagged on the phone, Free, nothing sent', () async {
      ai.ready(tagsPackIds);
      final llm = ai.llmAnswers('{"tags": ["travel"], "gist": "Booking the Boston train."}');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(PrefKeys.autoTag, true);
      await prefs.setStringList(PrefKeys.configuredTags, ['travel']);
      await prefs.setBool(PrefKeys.allowAiSuggestedTags, false);
      final c = container();
      await addRecording('a');
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await m.getTask('a')!.future;
      await until(() async => (await db.getTagsForRecording('a')).isNotEmpty);

      expect([for (final t in await db.getTagsForRecording('a')) t.tag], ['travel']);
      expect(llm.prompts, hasLength(1));
      expect(http.requests, isEmpty);
      final tagging = (await db.watchUsageLogsForRecording('a').first).where((r) => r.operationType == 'tagging');
      expect(tagging.single.model, AppConstants.tagModelQwen);
      expect(tagging.single.costUsd, 0);
      expect(LocalAiLane.instance.pending, 0);
    });

    test('auto-tag without the tags model: skipped with the note, nothing sent', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(PrefKeys.autoTag, true);
      await prefs.setStringList(PrefKeys.configuredTags, ['travel']);
      final c = container();
      await addRecording('a');
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await m.getTask('a')!.future;
      await until(() => c.read(localNotesProvider)['a']?.contains(LocalNote.tagsSkipped) ?? false);
      expect(c.read(localNotesProvider)['a'], contains(LocalNote.tagsSkipped));
      expect(await db.getTagsForRecording('a'), isEmpty);
      expect(http.requests, isEmpty);
    });

    test('a deleted recording\'s phone notes and Retry model go with it', () async {
      final c = container();
      await addRecording('a');
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await m.getTask('a')!.future;
      await c.read(localNotesProvider.notifier).set('a', LocalNote.tagsSkipped, true);
      expect(c.read(localSpeechModelsProvider)['a'], isNotNull);

      await db.deleteRecording('a');
      await until(() => c.read(localSpeechModelsProvider)['a'] == null && c.read(localNotesProvider)['a'] == null);
      expect(c.read(localSpeechModelsProvider)['a'], isNull);
      expect(c.read(localNotesProvider)['a'], isNull);
    });
  });

  group('Phone and cloud', () {
    test('the speech models downloaded: on the phone, no consent asked', () async {
      mockStorage(prefs: {PrefKeys.aiPlace: 'both', PrefKeys.defaultTranscriptionModel: _local}, keys: _geminiKey);
      final c = container();
      await addRecording('a');
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      await m.getTask('a')!.future;
      expect(ai.engine.runs, 1);
      expect(http.requests, isEmpty);
    });

    test('the speech models missing: nothing starts or is sent; a cloud model picked with Transcribe with… runs',
        () async {
      ai.support.listSync().whereType<Directory>().where((d) => d.path.endsWith('local_models')).forEach((d) => d.deleteSync(recursive: true));
      mockStorage(prefs: {
        PrefKeys.aiPlace: 'both',
        PrefKeys.defaultTranscriptionModel: _local,
        PrefKeys.cloudTranscriptionModel: _diarize,
        PrefKeys.dataUseConsent: true,
      }, keys: {'openai_api_key': 'sk-test'});
      final audio = File('${ai.support.path}/a.m4a')..writeAsBytesSync(List.filled(2048, 7));
      http.reset((r) => FakeReply.json(200, {
            'text': 'We booked the train.',
            'segments': [
              {'speaker': 'A', 'start': 0.0, 'end': 3.0, 'text': 'We booked the train.'},
            ],
          }));
      final c = container();
      await db.insertRecording(RecordingsCompanion.insert(
          id: 'a', title: 'Rec a', audioFilePath: audio.path, durationMs: const Value(3000), fileSize: const Value(2048)));
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      expect(m.getTask('a'), isNull, reason: 'it waits for the phone models (it used to run on the cloud model)');
      expect(http.requests, isEmpty);
      expect((await db.getRecording('a'))!.jobStatus, JobStatus.idle);

      // Transcribe with… a cloud model: that pick becomes the default, then it runs.
      await c.read(settingsProvider.notifier).setTranscriptionModel(_diarize);
      await m.startTranscription('a');
      await m.getTask('a')!.future;
      expect(m.getTask('a')!.error, isNull);
      expect(ai.engine.runs, 0);
      expect(http.requests.where((r) => r.uri.path == '/v1/audio/transcriptions'), hasLength(1));
      expect((await db.watchUsageLogsForRecording('a').first).single.model, _diarize);
    });

    test('a remembered cloud Retry is kept: Retry uses the cloud model again', () async {
      mockStorage(prefs: {PrefKeys.aiPlace: 'both', PrefKeys.transcriptionRetryModels: '{"a": "$_gemini"}'});
      final c = container();
      expect(await c.read(backgroundTranscriptionProvider.notifier).retryModelFor('a'), _gemini);
    });
  });

  test('In the cloud (1.1.7 upgrader, nothing saved): no consent, nothing starts, as before', () async {
    mockStorage(prefs: {PrefKeys.defaultTranscriptionModel: _gemini}, keys: _geminiKey);
    final c = container();
    await addRecording('a');
    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('a');
    expect(m.getTask('a'), isNull, reason: 'a cloud job without consent never starts');
    expect(ai.engine.runs, 0);
    expect(http.requests, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.localRecordingNotes), isNull);
    expect(prefs.getString(PrefKeys.transcriptionRetryModels), isNull);
  });

  test('app start: a killed phone job\'s decoded audio is freed before any job runs; other files stay', () async {
    mockStorage();
    ai.work.createSync(recursive: true);
    File('${ai.work.path}/local_1794755704665769.pcm').writeAsBytesSync(List.filled(3200, 0));
    File('${ai.work.path}/local_1794755704665769.stop').createSync();
    File('${ai.work.path}/other.bin').createSync();
    final c = container();
    await c.read(interruptedJobsRecoveryProvider.future);
    expect([for (final f in ai.work.listSync()) f.uri.pathSegments.last], ['other.bin']);
    expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
  });
}
