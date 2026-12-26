// Money: every part of a
// cloud transcription that is answered is paid for, so it is logged once,
// tied to the recording, however the job ends.
// - A job that fails after some parts were answered logs those parts.
// - A job that goes offline part-way logs the parts answered so far and,
//   back online, sends only the parts still missing (it used to send every
//   part again: paid twice, logged once).
// - Stop transcribing with a part on its way: that part still answers in
//   the background and is billed, and the toast says so. With nothing on its
//   way, the toast is as before.
// A 2-hour recording on Deepgram (30-minute parts, so 4 parts), one part at
// a time, through FakeHttp: each /v1/listen request is one part sent.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_host.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/transcription/screens/recording_actions.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/transcription_job_steps.dart' show keptAnswersKey;
import 'package:holo/features/transcription/services/transcription_service.dart';

import 'support/app_harness.dart';
import 'support/audio_tools_fakes.dart';
import 'support/fake_http.dart';
import 'support/fakes.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _deepgram = AppConstants.transcriptionModelDeepgram;

/// 4 parts of 30 minutes.
const _durationMs = 4 * 1800 * 1000;

/// Deepgram's answer to the [n]th request: one line, "Part n."
Map<String, dynamic> _answer(int n) => {
      'results': {
        'channels': [
          {
            'alternatives': [
              {
                'transcript': 'Part $n.',
                'words': [
                  {'word': 'part', 'punctuated_word': 'Part', 'start': 1.0, 'end': 1.4, 'speaker': 0},
                  {'word': '$n', 'punctuated_word': '$n.', 'start': 1.5, 'end': 1.9, 'speaker': 0},
                ],
              }
            ],
          }
        ],
      },
    };

/// Four 60 s parts; answers "Part n." for the [n]th request, and refuses
/// (a 400) every part whose index is in [refuse].
class _CountingClient implements TranscriptionClient {
  _CountingClient({this.refuse = const {}});
  final Set<int> refuse;
  final sent = <String>[];

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    sent.add(p.basename(filePath));
    if (refuse.contains(int.parse(p.basenameWithoutExtension(filePath).substring(4)))) {
      throw TranscriptionException('Bad Request', statusCode: 400);
    }
    final n = sent.length;
    return TranscriptionResult(
        fullText: 'Part $n.', segments: [TranscriptionSegment(speaker: 'A', start: 1, end: 2, text: 'Part $n.')]);
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);
  @override
  int get maxChunkSeconds => 60;
  @override
  int get maxConcurrentRequests => 1;
  @override
  int get maxUploadBytes => 1 << 30;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final appJson = File('assets/config/app.json').readAsStringSync();

  late AppDatabase db;
  late FakeConnectivity net;
  late Directory tmp;
  late void Function() undoAudio;

  setUp(() async {
    http.reset();
    db = memoryDb();
    net = FakeConnectivity();
    tmp = (await mockAppDirs('part_costs_')).$1;
    undoAudio = useAudioTools(FakeAudioTools());
    mockStorage(
      prefs: {
        PrefKeys.dataUseConsent: true,
        PrefKeys.defaultTranscriptionModel: _deepgram,
        PrefKeys.maxConcurrentChunks: 1,
        'auto_tag': false,
      },
      keys: {'deepgram_api_key': 'dg-test-key-0123456789'},
    );
  });

  tearDown(() async {
    undoAudio();
    readAppTuning(appJson);
    await pumpEventQueue();
    await net.close();
    await db.close();
    tmp.deleteSync(recursive: true);
  });

  ProviderContainer container() {
    final c = dbContainer(db, [connectivitySourceProvider.overrideWithValue(net)]);
    addTearDown(c.dispose);
    c.listen(recordingsProvider, (_, _) {});
    return c;
  }

  Future<void> seedLong({int durationMs = _durationMs}) async {
    final audio = File(p.join(tmp.path, 'a.m4a'))..writeAsBytesSync(List.filled(4096, 7));
    await seedRecording(db, 'a', title: 'Planning with Megan', audioPath: audio.path, durationMs: durationMs, fileSize: 4096);
  }

  /// Recording "a", transcribed before (for Transcribe again).
  Future<void> seedTranscribed() async {
    await seedLong();
    await db.updateRecording(const RecordingsCompanion(id: Value('a'), isTranscribed: Value(true)));
    await db.insertTranscript(const TranscriptsCompanion(
        id: Value('t'), recordingId: Value('a'), fullText: Value('Megan: The plan is ready.')));
  }

  int sent() => http.requests.where((r) => r.uri.path == '/v1/listen').length;

  /// The audio seconds of each transcription usage row, in order.
  Future<List<int?>> loggedSeconds() async => [
        for (final l in await db.getAllUsageLogs())
          if (l.operationType == 'transcription' && l.recordingId == 'a') l.audioDurationSeconds,
      ];

  List<HoloToast> toasts(ProviderContainer c) {
    final t = c.read(glassToastsProvider);
    return [...t.toasts, ...t.queued];
  }

  Future<void> until(FutureOr<bool> Function() done) async {
    for (var i = 0; i < 600 && !await done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  group('kept part answers (the service)', () {
    TranscriptionService service() => TranscriptionService(splitAudioForTest: (path, durationSec, chunkSec) async => [
          for (var i = 0; i < (durationSec / chunkSec).ceil(); i++)
            (File(p.join(tmp.path, 'part$i.m4a'))..writeAsBytesSync([i])).path,
        ]);

    test('the same key: only the parts not answered are sent; another key sends them all', () async {
      final audio = File(p.join(tmp.path, 'a.m4a'))..writeAsBytesSync([1, 2, 3]);
      final keep = KeptChunkAnswers()..useFor('model-1');
      final first = _CountingClient(refuse: {2, 3});
      final run1 = service();
      await expectLater(run1.transcribe(audio.path, first, durationMs: 240000, keep: keep), throwsA(anything));
      expect(keep.length, 2);
      expect((run1.answeredSeconds, run1.reusedSeconds), (120.0, 0));

      final again = _CountingClient();
      final run2 = service();
      keep.useFor('model-1');
      final result = await run2.transcribe(audio.path, again, durationMs: 240000, keep: keep);
      expect(again.sent, ['part2.m4a', 'part3.m4a']);
      expect((run2.answeredSeconds, run2.reusedSeconds), (120.0, 120));
      expect(result.fullText, 'Part 1. Part 2. Part 1. Part 2.', reason: 'kept answers first, then the new ones');

      final other = _CountingClient();
      keep.useFor('model-2');
      await service().transcribe(audio.path, other, durationMs: 240000, keep: keep);
      expect(other.sent.length, 4, reason: 'never answers from two models in one transcript');
    });

    test('a kept answer without its names check still says so after the retry', () async {
      final audio = File(p.join(tmp.path, 'a.m4a'))..writeAsBytesSync([1, 2, 3]);
      final keep = KeptChunkAnswers()
        ..useFor('k')
        ..keep(0, null, TranscriptionResult(fullText: 'x', segments: const [], voicesMissed: true));
      final run = service();
      await run.transcribe(audio.path, _CountingClient(), durationMs: 240000, keep: keep);
      expect(run.reusedVoicesMissed, isTrue);
      final fresh = service();
      await fresh.transcribe(audio.path, _CountingClient(), durationMs: 240000);
      expect(fresh.reusedVoicesMissed, isFalse);
    });

    test('a part sent with voice references is reused only with the same references', () {
      final keep = KeptChunkAnswers()..useFor('k');
      final clip = File(p.join(tmp.path, 'ref_0_A.m4a'))..writeAsBytesSync([1, 2]);
      final refs = [SpeakerReference(name: 'A', filePath: clip.path)];
      keep.keep(1, refs, TranscriptionResult(fullText: 'x', segments: const []));
      expect(keep.answerFor(1, refs), isNotNull);
      expect(keep.answerFor(1, null), isNull);
      expect(keep.answerFor(1, [SpeakerReference(name: 'B', filePath: clip.path)]), isNull);
      clip.writeAsBytesSync([1, 2, 3]);
      expect(keep.answerFor(1, refs), isNull, reason: 'a clip cut from other lines');
    });

    test('the key changes with the model, the audio and its length', () async {
      final audio = File(p.join(tmp.path, 'a.m4a'))..writeAsBytesSync([1, 2, 3]);
      Future<String> key(String model, int ms) =>
          keptAnswersKey(model: model, people: const [], audioPath: audio.path, durationMs: ms);
      final base = await key(_deepgram, 1000);
      expect(await key(_deepgram, 1000), base);
      expect(await key(AppConstants.transcriptionModelGemini, 1000), isNot(base));
      expect(await key(_deepgram, 2000), isNot(base));
      audio.writeAsBytesSync([1, 2, 3, 4]);
      expect(await key(_deepgram, 1000), isNot(base));
    });
  });

  test('all 4 parts answered: one transcription row for the whole recording (as before)', () async {
    http.reset((r) => FakeReply.json(200, _answer(http.requests.length)));
    final c = container();
    await seedLong();
    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('a');
    await m.getTask('a')!.future.timeout(const Duration(seconds: 10));

    expect(sent(), 4);
    expect(await loggedSeconds(), [7200]);
    expect((await db.getTranscriptForRecording('a'))?.fullText, 'Part 1. Part 2. Part 3. Part 4.');
  });

  test('fails after 2 of 4 parts were answered: those 2 are logged once; Retry logs only what it sends', () async {
    var failing = true;
    http.reset((r) {
      final n = http.requests.length;
      if (failing && n > 2) return FakeReply.json(400, {'err_msg': 'Bad Request: failed to process audio'});
      return FakeReply.json(200, _answer(n));
    });
    final c = container();
    await seedLong();
    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('a');
    await m.getTask('a')!.future.timeout(const Duration(seconds: 10));

    expect(m.getTask('a')!.hasFailed, isTrue);
    expect(sent(), 4, reason: 'parts 3 and 4 were refused');
    expect(await loggedSeconds(), [3600], reason: 'parts 1 and 2 were answered, so paid for');
    expect(await db.getTranscriptForRecording('a'), isNull);

    failing = false;
    await m.retryTranscription('a');
    await m.getTask('a')!.future.timeout(const Duration(seconds: 10));
    expect(sent(), 8, reason: 'Retry is a new job: it sends every part');
    expect(await loggedSeconds(), unorderedEquals([3600, 7200]), reason: 'each part sent is logged once, nothing twice');
  });

  test('offline after 2 of 4: back online it sends only parts 3 and 4; all 4 are logged once', () async {
    // One try per part, so the dropped connection ends the job at once.
    final tuning = jsonDecode(appJson) as Map<String, dynamic>;
    (tuning['transcription'] as Map<String, dynamic>)['retryMaxAttempts'] = 1;
    readAppTuning(jsonEncode(tuning));
    http.reset((r) {
      final n = http.requests.length;
      if (n > 2 && !net.online) throw const SocketException('Network is unreachable');
      if (n == 3) {
        net.online = false;
        throw const SocketException('Network is unreachable');
      }
      return FakeReply.json(200, _answer(n));
    });
    final c = container();
    await seedLong();
    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('a');
    await until(() => m.getTask('a')?.isWaitingForNetwork ?? false);
    expect(m.getTask('a')!.isWaitingForNetwork, isTrue);
    await until(() async => (await loggedSeconds()).isNotEmpty);
    expect(await loggedSeconds(), [3600], reason: 'parts 1 and 2 were answered before the connection dropped');
    final before = sent();

    net.online = true;
    await until(() => m.getTask('a')?.isComplete ?? false);
    await m.getTask('a')!.future.timeout(const Duration(seconds: 10));

    expect(sent() - before, 2, reason: 'only the parts not answered yet are sent again');
    final logged = await loggedSeconds();
    expect(logged.fold<int>(0, (a, b) => a + b!), 7200, reason: 'every part logged once: $logged');
    expect((await db.getTranscriptForRecording('a'))?.fullText, 'Part 1. Part 2. Part 5. Part 6.',
        reason: 'the kept answers to parts 1 and 2, then the new ones');
  });

  test('Stop with a part on its way: the toast says it is still charged; it is logged once, the rest never sent',
      () async {
    final answer = Completer<void>();
    http.reset((r) async {
      await answer.future;
      return FakeReply.json(200, _answer(http.requests.length));
    });
    final c = container();
    await seedLong();
    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('a');
    await until(() => sent() == 1);

    expect(await m.stopTranscription('a'), isTrue);
    expect(m.getTask('a'), isNull);
    final toast = toasts(c).single;
    expect((toast.message, toast.sub),
        ('Transcription stopped', 'The recording is kept. The part already sent is still charged by Deepgram.'));

    answer.complete();
    await until(() async => (await loggedSeconds()).isNotEmpty);
    await pumpEventQueue();
    expect(await loggedSeconds(), [1800], reason: 'the part on its way answered, so it is paid for, once');
    expect(sent(), 1, reason: 'parts 2 to 4 are never sent');
    expect(await db.getTranscriptForRecording('a'), isNull);
  });

  test('Stop of Transcribe again with a part on its way: the old transcript is kept, and the part is charged',
      () async {
    final answer = Completer<void>();
    http.reset((r) async {
      await answer.future;
      return FakeReply.json(200, _answer(http.requests.length));
    });
    final c = container();
    await seedTranscribed();
    await RecordingActions(db, 'a', invalidate: c.invalidate).resetTranscription();
    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('a');
    await until(() => sent() == 1);

    await m.stopTranscription('a');
    final toast = toasts(c).single;
    expect((toast.message, toast.sub),
        ('Transcription stopped', 'Your old transcript is kept. The part already sent is still charged by Deepgram.'));
    answer.complete();
    await until(() async => (await loggedSeconds()).isNotEmpty);
    expect(await loggedSeconds(), [1800]);
    expect((await db.getTranscriptForRecording('a'))?.fullText, 'Megan: The plan is ready.');
  });

  // How many parts were sent decides the Stop's charge sentence (QA
  // 2026-12-14: both parts of a 2-part recording were sent, and billed, but
  // the toast said "The part already sent…"). Parts of 30 minutes; request n
  // answers when [answer] says so.
  group('the Stop toast names what is still charged', () {
    late Set<int> answerAtOnce;
    late Completer<void> hold;
    setUp(() {
      answerAtOnce = {};
      hold = Completer<void>();
      http.reset((r) async {
        final n = http.requests.length;
        if (!answerAtOnce.contains(n)) await hold.future;
        return FakeReply.json(200, _answer(n));
      });
    });

    /// Recording "a" in [parts] parts, [atOnce] sent at the same time.
    Future<BackgroundTranscriptionManager> start(ProviderContainer Function() make,
        {required int parts, required int atOnce, bool again = false}) async {
      mockStorage(
        prefs: {
          PrefKeys.dataUseConsent: true,
          PrefKeys.defaultTranscriptionModel: _deepgram,
          PrefKeys.maxConcurrentChunks: atOnce,
          'auto_tag': false,
        },
        keys: {'deepgram_api_key': 'dg-test-key-0123456789'},
      );
      final c = make();
      await seedLong(durationMs: parts * 1800 * 1000);
      if (again) {
        await db.updateRecording(const RecordingsCompanion(id: Value('a'), isTranscribed: Value(true)));
        await db.insertTranscript(const TranscriptsCompanion(
            id: Value('t'), recordingId: Value('a'), fullText: Value('Megan: The plan is ready.')));
        await RecordingActions(db, 'a', invalidate: c.invalidate).resetTranscription();
      }
      final m = c.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('a');
      return m;
    }

    Future<String?> stopWhenSent(ProviderContainer c, BackgroundTranscriptionManager m, int requests) async {
      await until(() => sent() == requests);
      expect(sent(), requests);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(await m.stopTranscription('a'), isTrue);
      final sub = toasts(c).single.sub;
      hold.complete();
      await until(() async => (await loggedSeconds()).isNotEmpty);
      await pumpEventQueue();
      return sub;
    }

    test('1 of 2 parts on its way, the other never sent: the part already sent', () async {
      late ProviderContainer c;
      final m = await start(() => c = container(), parts: 2, atOnce: 1);
      expect(await stopWhenSent(c, m, 1),
          'The recording is kept. The part already sent is still charged by Deepgram.');
      expect(sent(), 1, reason: 'part 2 is never sent');
    });

    test('2 of 3 parts on their way, 1 never sent: the 2 parts already sent', () async {
      late ProviderContainer c;
      final m = await start(() => c = container(), parts: 3, atOnce: 2);
      expect(await stopWhenSent(c, m, 2),
          'The recording is kept. The 2 parts sent are still charged by Deepgram.');
      expect(sent(), 2, reason: 'part 3 is never sent');
    });

    test('both of 2 parts on their way: the whole recording', () async {
      late ProviderContainer c;
      final m = await start(() => c = container(), parts: 2, atOnce: 2);
      expect(await stopWhenSent(c, m, 2),
          'The recording is kept. All parts were sent and are charged by Deepgram.');
      final logged = await loggedSeconds();
      expect(logged.fold<int>(0, (a, b) => a + b!), 3600, reason: 'both parts answered and logged: $logged');
    });

    test('2 of 3 parts answered and the last on its way: the whole recording', () async {
      answerAtOnce = {1, 2};
      late ProviderContainer c;
      final m = await start(() => c = container(), parts: 3, atOnce: 1);
      expect(await stopWhenSent(c, m, 3),
          'The recording is kept. All parts were sent and are charged by Deepgram.');
    });

    test('Transcribe again, both of 2 parts on their way: the old transcript is kept, the whole recording charged',
        () async {
      late ProviderContainer c;
      final m = await start(() => c = container(), parts: 2, atOnce: 2, again: true);
      expect(await stopWhenSent(c, m, 2),
          'Your old transcript is kept. All parts were sent and are charged by Deepgram.');
      expect((await db.getTranscriptForRecording('a'))?.fullText, 'Megan: The plan is ready.');
    });

    test('parts waiting out a rate limit are not on their way, so not counted', () {
      String? note({required int inFlight, int rateLimited = 0, required int total, int answered = 0}) =>
          stopChargeNote('Gemini', inFlight: inFlight, rateLimited: rateLimited, total: total, answered: answered);
      expect(note(inFlight: 2, rateLimited: 1, total: 3), AppText.partStillCharged('Gemini'));
      expect(note(inFlight: 3, rateLimited: 1, total: 3), AppText.partsStillCharged(2, 'Gemini'),
          reason: 'the part waiting was never billed, so not every part');
      expect(note(inFlight: 2, rateLimited: 1, total: 2), AppText.partStillCharged('Gemini'));
      expect(note(inFlight: 2, rateLimited: 2, total: 2), isNull);
      expect(note(inFlight: 1, total: 1), AppText.partStillCharged('Gemini'), reason: 'one request, the whole file');
      expect(note(inFlight: 0, total: 3, answered: 2), isNull);
    });
  });

  test('Stop with nothing on its way (a part waiting out a rate limit): no charge sentence, nothing logged', () async {
    http.reset((r) => FakeReply(429, body: '{"err_msg":"Too many requests"}', headers: {'retry-after': '600'}));
    final c = container();
    await seedLong();
    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('a');
    await until(() => sent() == 1);
    // The 429 is back and the part waits to resend.
    await Future<void>.delayed(const Duration(milliseconds: 50));

    await m.stopTranscription('a');
    final toast = toasts(c).single;
    expect((toast.message, toast.sub), ('Transcription stopped', 'The recording is kept.'));
    await pumpEventQueue();
    expect(sent(), 1);
    expect(await loggedSeconds(), isEmpty);
  });

  // The toast's line in full, with and without the charge sentences, on a
  // 320 dp phone at text size 100 % and 170 %. (At 200 % the longer line
  // passes the toast's 4-line limit for it and ends in "…".)
  for (final scale in [1.0, 1.7]) {
    for (final sub in [
      AppText.recordingKept,
      '${AppText.recordingKept} ${AppText.partStillCharged('OpenAI')}',
      '${AppText.transcribeAgainKept} ${AppText.partStillCharged('OpenRouter')}',
      '${AppText.transcribeAgainKept} ${AppText.allPartsStillCharged('OpenRouter')}',
      '${AppText.transcribeAgainKept} ${AppText.partsStillCharged(12, 'OpenRouter')}',
    ]) {
      testWidgets('the stopped toast at text size ${scale * 100} % shows its whole line: $sub', (tester) async {
        await tester.runAsync(loadAppFonts);
        tester.view.physicalSize = const Size(320 * 3, 800 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        final toastsShown = GlassToasts();
        addTearDown(toastsShown.dispose);
        await tester.pumpWidget(ProviderScope(
          child: MaterialApp(
            theme: AppTheme.fromMode(HoloThemeId.pastel),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
              child: ToastHost(controller: toastsShown, child: child!),
            ),
            home: const Scaffold(body: SizedBox.expand()),
          ),
        ));
        final shown = toastsShown.show(AppText.transcriptionStopped, kind: ToastKind.info, sub: sub);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text(AppText.transcriptionStopped), findsOneWidget);
        final line = find.text(sub);
        expect(line, findsOneWidget);
        expect(tester.renderObject<RenderParagraph>(line).didExceedMaxLines, isFalse, reason: 'the line is cut off');
        shown.dismiss();
        await tester.pump(const Duration(seconds: 1));
      });
    }
  }
}
