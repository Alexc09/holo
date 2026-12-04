// Every caller of local tagging (1.1.9, plan R13, R17, M7, M8):
// - TaggingAction on a local tag model reads the segments joined as the
//   phone joins them (R13), the recording's length, the Local tagging
//   prompt and the language the picked model can write; a summary written
//   by a local model is not read (R17), a cloud one is. The cloud path is
//   unchanged.
// - A long local job shows "Tagging part 3 of 20" and Stop tagging on the
//   recording page and the notification; Stop saves nothing (LESSONS rule 4).
// - Re-tag all on a local model has Stop: what is done stays, the one
//   running and the rest keep their tags; its progress shows the part.
// - Re-tag all's time estimate counts each long recording's parts, per pack.
// - One local tag job per recording: Re-tag all's current one shows on the
//   recording page; a second job waits, auto-tag (replace) stops the old one;
//   a job's end never removes a newer one's Stop or progress.
// - Deleting a recording stops its job; nothing is saved for a deleted one.
// - Parts count as parts; then "Combining the parts".
// Names: common American first names only (user rule).
import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/providers/local_tag_jobs.dart';
import 'package:holo/features/transcription/providers/tag_provider.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/transcription/services/tagging_action.dart';
import 'package:holo/features/transcription/widgets/tag_chips.dart';

import 'support/app_harness.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';

/// Keeps what each generateTags call was given; answers "budget".
class _Spy extends TagService {
  final calls =
      <
        ({
          String text,
          String? summary,
          String? prompt,
          String? language,
          Duration? length,
          bool firstPartOnly,
        })
      >[];

  @override
  Future<TagReply> generateTags(
    String transcriptText, {
    required String model,
    ProviderKeys? keys,
    List<String>? allowedTags,
    String? customPrompt,
    bool allowAiSuggestedTags = false,
    String? summary,
    bool withGist = false,
    String? language,
    Duration? recordingLength,
    void Function(int done, int total)? onProgress,
    LocalJobStop? stop,
    bool localFirstPartOnly = false,
  }) async {
    calls.add((
      text: transcriptText,
      summary: summary,
      prompt: customPrompt,
      language: language,
      length: recordingLength,
      firstPartOnly: localFirstPartOnly,
    ));
    return (
      tags: <String>['budget'],
      gist: null,
      inputTokens: 1,
      outputTokens: 1,
      billedModel: model,
      cacheWriteTokens: 0,
      cacheReadTokens: 0,
    );
  }
}

TextReply _reply(TextRequest r, String text) => (
  text: text,
  inputTokens: 1,
  outputTokens: 1,
  billedModel: r.model,
  cacheWriteTokens: 0,
  cacheReadTokens: 0,
);

/// [lines] lines of about 20 estimate tokens each (150 lines: over one request).
List<String> _talk(int lines) => List.generate(
  lines,
  (i) =>
      '${['Sarah', 'Mike'][i % 2]}: We went over the launch budget, item $i, and agreed on the next step.',
);

Future<void> _recording(
  AppDatabase db,
  String id, {
  required List<String> segments,
  String? fullText,
  String? summary,
  String? summaryModel,
  int durationMs = 600000,
}) async {
  await db.insertRecording(
    RecordingsCompanion(
      id: Value(id),
      title: Value('Kickoff with Sarah $id'),
      audioFilePath: Value('/nowhere/$id.m4a'),
      durationMs: Value(durationMs),
      isTranscribed: const Value(true),
    ),
  );
  await db.insertTranscript(
    TranscriptsCompanion(
      id: Value('t$id'),
      recordingId: Value(id),
      fullText: Value(fullText ?? segments.join(' ')),
      summary: Value(summary),
      summaryModel: Value(summaryModel),
    ),
  );
  await db.insertSegments([
    for (var i = 0; i < segments.length; i++)
      TranscriptSegmentsCompanion.insert(
        transcriptId: 't$id',
        speakerId: 'A',
        speakerLabel: 'Sarah',
        startMs: i * 1000,
        endMs: i * 1000 + 900,
        segmentText: segments[i],
        orderIndex: i,
      ),
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TaggingAction', () {
    late AppDatabase db;
    setUp(() => db = memoryDb());
    tearDown(() => db.close());

    SettingsState settings(String model) => SettingsState(
      defaultTagModel: model,
      configuredTags: const ['budget'],
      summaryLanguage: 'Korean',
      tagPrompt: 'Cloud tags for {{transcript}}',
    );

    test(
      'local: segments joined as the phone joins them, the length, the Local tagging prompt, the language',
      () async {
        await _recording(
          db,
          'a',
          segments: const ['今日は', '会議です。'],
          fullText: '今日は 会議です。',
          durationMs: 42000,
        );
        final spy = _Spy();
        final s = settings(AppConstants.tagModelQwen);
        await TaggingAction(
          db,
          spy,
        ).run('a', settings: s, keys: ProviderKeys.none, withGist: true);
        await TaggingAction(
          db,
          spy,
        ).run('a', settings: s, keys: ProviderKeys.none);
        for (final c in spy.calls) {
          expect(
            c.text,
            '今日は会議です。',
            reason: 'R13: joinAll, not the stored full text',
          );
          expect(c.length, const Duration(milliseconds: 42000));
          expect(c.prompt, s.tagPromptFor(AppConstants.tagModelQwen));
          expect(c.language, 'Korean');
        }
        expect(
          s.tagPromptFor(AppConstants.tagModelQwen),
          isNot('Cloud tags for {{transcript}}'),
        );
      },
    );

    test(
      'cloud: the stored full text and the cloud Tagging prompt, as before',
      () async {
        await _recording(
          db,
          'a',
          segments: const ['今日は', '会議です。'],
          fullText: '今日は 会議です。',
        );
        final spy = _Spy();
        final s = settings('gpt-6-luna');
        await TaggingAction(
          db,
          spy,
        ).run('a', settings: s, keys: ProviderKeys.none, withGist: true);
        expect(spy.calls.single.text, '今日は 会議です。');
        expect(spy.calls.single.prompt, s.effectiveTagPrompt);
        expect(spy.calls.single.length, isNull);
      },
    );

    test(
      'R17: a local summary is not read by a local model; a cloud summary is',
      () async {
        await _recording(
          db,
          'local',
          segments: const ['Sarah: The budget is due Monday.'],
          summary: 'Overview\n\n- Key point',
          summaryModel: AppConstants.localTextPicks.values.first.summary,
        );
        await _recording(
          db,
          'cloud',
          segments: const ['Sarah: The budget is due Monday.'],
          summary: 'Cloud overview',
          summaryModel: 'gpt-6-luna',
        );
        final spy = _Spy();
        for (final id in ['local', 'cloud']) {
          await TaggingAction(db, spy).run(
            id,
            settings: settings(AppConstants.tagModelQwen),
            keys: ProviderKeys.none,
            withGist: true,
          );
        }
        expect(spy.calls.map((c) => c.summary), [null, 'Cloud overview']);
        // A cloud tag model still reads a local summary, as before.
        await TaggingAction(db, spy).run(
          'local',
          settings: settings('gpt-6-luna'),
          keys: ProviderKeys.none,
          withGist: true,
        );
        expect(spy.calls.last.summary, 'Overview\n\n- Key point');
      },
    );

    test(
      'Stop during a long local job: nothing saved, the old tags and gist stay',
      () async {
        await _recording(db, 'a', segments: _talk(400));
        await db.insertTagsForRecording('a', ['old'], isAutoGenerated: true);
        await db.saveGist('ta', 'Old gist');
        final stop = LocalJobStop();
        final progress = <(int, int)>[];
        var calls = 0;
        final tags = TagService(
          localCall: (r, s) async {
            if (++calls == 2) await stop.stop();
            return _reply(
              r,
              '{"tags": ["budget"], "gist": "Sarah moves the launch"}',
            );
          },
        );
        await expectLater(
          TaggingAction(db, tags).run(
            'a',
            settings: settings(AppConstants.tagModelQwen),
            keys: ProviderKeys.none,
            withGist: true,
            cleanup: true,
            onProgress: (d, t) => progress.add((d, t)),
            stop: stop,
          ),
          throwsA(isA<LocalLlmCancelled>()),
        );
        expect(
          [for (final t in await db.getTagsForRecording('a')) t.tag],
          ['old'],
        );
        expect((await db.getTranscriptForRecording('a'))!.gist, 'Old gist');
        expect(
          progress.first.$2,
          greaterThan(1),
          reason: 'a long one counts its parts',
        );
      },
    );
  });

  group('the running job: part progress and Stop', () {
    final ai = PhoneAi.use();

    test(
      'a long job: part n of m, a notification with Stop tagging; the button stops it',
      () async {
        final c = ProviderContainer();
        addTearDown(c.dispose);
        final jobs = c.read(localTagJobsProvider.notifier);
        LocalJobStop? seen;
        final run = jobs.run(
          'a',
          title: 'Kickoff',
          job: (onProgress, stop) async {
            seen = stop;
            onProgress(0, 1);
            expect(
              BackgroundWorkKeeper.hasActiveJobs,
              isFalse,
              reason: 'one request: today\'s look, no notification',
            );
            onProgress(2, 5);
            await pumpEventQueue();
            expect(c.read(localTagJobsProvider)['a']!.part, 3);
            expect(ai.service.texts.last, 'Tagging “Kickoff” · part 3 of 5');
            expect(
              BackgroundWorkKeeper.composeButtons().single.text,
              'Stop tagging',
            );
            BackgroundWorkKeeper.handleTaskData(
              BackgroundWorkKeeper.stopButtonId('tag:a'),
            );
            await pumpEventQueue();
            expect(c.read(localTagJobsProvider)['a']!.stopping, isTrue);
            stop.check();
            return 1;
          },
        );
        await expectLater(run, throwsA(isA<LocalLlmCancelled>()));
        expect(seen!.isStopped, isTrue);
        expect(c.read(localTagJobsProvider), isEmpty);
        await pumpEventQueue();
        expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
      },
    );

    test(
      'under a transcription\'s job: the same text and Stop on that job, then the Stop goes',
      () async {
        final c = ProviderContainer();
        addTearDown(c.dispose);
        await BackgroundWorkKeeper.begin(
          'transcribe:a',
          'Tagging “Kickoff” on this phone',
          recordingId: 'a',
        );
        await c
            .read(localTagJobsProvider.notifier)
            .run(
              'a',
              title: 'Kickoff',
              keeperJobId: 'transcribe:a',
              job: (onProgress, stop) async {
                onProgress(0, 4);
                await pumpEventQueue();
                expect(
                  BackgroundWorkKeeper.composeText(),
                  'Tagging “Kickoff” · part 1 of 4',
                );
                expect(
                  BackgroundWorkKeeper.composeButtons().single.text,
                  'Stop tagging',
                );
                return 1;
              },
            );
        await pumpEventQueue();
        expect(BackgroundWorkKeeper.composeButtons(), isEmpty);
        expect(
          BackgroundWorkKeeper.hasActiveJobs,
          isTrue,
          reason: 'the transcription\'s job is its own to end',
        );
      },
    );
  });

  group('the recording page chip', () {
    Future<void> pump(WidgetTester tester, LocalTagProgress p) =>
        tester.pumpWidget(
          narrowApp(
            const TagChips(recordingId: 'r', hasTranscript: true),
            overrides: [
              tagsForRecordingProvider(
                'r',
              ).overrideWith((ref) => Stream.value(const <RecordingTag>[])),
              localTagJobsProvider.overrideWith((ref) => _Running({'r': p})),
            ],
          ),
        );

    testWidgets('a long job: "Tagging part 3 of 20" and Stop tagging', (
      tester,
    ) async {
      await pump(tester, const LocalTagProgress(2, 20));
      await tester.pump();
      expect(find.text('Tagging part 3 of 20'), findsOneWidget);
      expect(find.text('Stop tagging'), findsOneWidget);
    });

    testWidgets('one request: today\'s "Tagging…", no Stop', (tester) async {
      await pump(tester, const LocalTagProgress(0, 1));
      await tester.pump();
      expect(find.text('Tagging…'), findsOneWidget);
      expect(find.text('Stop tagging'), findsNothing);
    });

    testWidgets('every part done: "Combining the parts", Stop still there', (tester) async {
      await pump(tester, const LocalTagProgress(20, 20));
      await tester.pump();
      expect(find.text('Combining the parts'), findsOneWidget);
      expect(find.text('Tagging part 20 of 20'), findsNothing);
      expect(find.text('Stop tagging'), findsOneWidget);
    });

    testWidgets('after a tap: Stopping…', (tester) async {
      await pump(tester, const LocalTagProgress(1, 6, stopping: true));
      await tester.pump();
      expect(find.text('Stopping…'), findsOneWidget);
    });
  });

  group('Re-tag all on a local model', () {
    final ai = PhoneAi.use();

    test(
      'Stop: the done one keeps its new tags, the running one and the rest their old ones',
      () async {
        mockStorage(
          prefs: {
            PrefKeys.aiPlace: 'both',
            PrefKeys.defaultTagModel: AppConstants.tagModelQwen,
            PrefKeys.configuredTags: ['budget'],
            PrefKeys.allowAiSuggestedTags: false,
          },
        );
        ai.ready(tagsPackIds);
        final db = memoryDb();
        late ProviderContainer c;
        var calls = 0;
        final buttons = <String>[];
        c = dbContainer(db, [
          tagServiceProvider.overrideWithValue(
            TagService(
              localCall: (r, s) async {
                calls++;
                buttons.add(BackgroundWorkKeeper.composeButtons().single.text);
                // The second recording's request: Stop re-tagging meanwhile.
                if (calls == 2) await c.read(retagProvider.notifier).stop();
                return _reply(
                  r,
                  '{"tags": ["budget"], "gist": "Sarah moves the launch"}',
                );
              },
            ),
          ),
        ]);
        addTearDown(() async {
          c.dispose();
          await db.close();
        });
        for (final id in ['a', 'b', 'c']) {
          await _recording(
            db,
            id,
            segments: const ['Sarah: The budget is due Monday.'],
          );
          await db.insertTagsForRecording(id, ['old'], isAutoGenerated: true);
        }
        await c.read(settingsProvider.future);

        await c.read(retagProvider.notifier).startRetag();
        final s = c.read(retagProvider);
        expect(
          (s.isDone, s.stopped, s.completed, s.failed, s.total),
          (true, true, 1, 0, 3),
        );
        final tagged = {
          for (final id in ['a', 'b', 'c'])
            id: [for (final t in await db.getTagsForRecording(id)) t.tag],
        };
        // The run goes newest first or by id; either way one has the new tags.
        expect(
          tagged.values
              .where((t) => t.contains('budget') && !t.contains('old'))
              .length,
          1,
        );
        expect(
          tagged.values.where((t) => t.length == 1 && t.single == 'old').length,
          2,
        );
        expect(calls, 2, reason: 'nothing starts after a Stop');
        expect(buttons.toSet(), {'Stop re-tagging'});
        expect(
          c.read(glassToastsProvider).toasts.map((t) => t.message),
          contains('Stopped. 1 of 3 re-tagged; the rest keep their tags.'),
        );
      },
    );
  });

  group('one job per recording, and deleted recordings', () {
    final ai = PhoneAi.use();

    test('the notification says "combining the parts" once every part is done', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      await c.read(localTagJobsProvider.notifier).run(
        'a',
        title: 'Kickoff',
        job: (onProgress, stop) async {
          onProgress(19, 20);
          await pumpEventQueue();
          expect(ai.service.texts.last, 'Tagging “Kickoff” · part 20 of 20');
          onProgress(20, 20);
          await pumpEventQueue();
          expect(ai.service.texts.last, 'Tagging “Kickoff” · combining the parts');
          expect(c.read(localTagJobsProvider)['a']!.merging, isTrue);
          return 1;
        },
      );
    });

    test('a second job waits; one that replaces stops the first, whose end leaves the new one\'s Stop and progress', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final jobs = c.read(localTagJobsProvider.notifier);
      final release = Completer<void>();
      final order = <String>[];
      final a = jobs.run('a', title: 'Kickoff', job: (onProgress, stop) async {
        onProgress(1, 5);
        await release.future;
        order.add('first');
        return 1;
      });
      await pumpEventQueue();
      final b = jobs.run('a', title: 'Kickoff', job: (onProgress, stop) async {
        order.add('second');
        return 2;
      });
      await pumpEventQueue();
      expect(order, isEmpty, reason: 'the second waits for the first');
      expect(c.read(localTagJobsProvider)['a']!.part, 2);
      release.complete();
      expect(await a, 1);
      expect(await b, 2);
      expect(order, ['first', 'second']);

      // Replace (auto-tag after a new transcript): the running one stops at
      // once and the new one runs meanwhile.
      final hold = Completer<void>();
      LocalJobStop? first;
      final old = jobs.run('a', title: 'Kickoff', job: (onProgress, stop) async {
        first = stop;
        onProgress(2, 9);
        await hold.future;
        stop.check();
        return 1;
      });
      await pumpEventQueue();
      final newer = Completer<void>();
      final fresh = jobs.run('a', title: 'Kickoff', replace: true, job: (onProgress, stop) async {
        onProgress(0, 4);
        await newer.future;
        stop.check();
        return 2;
      });
      await pumpEventQueue();
      expect(first!.isStopped, isTrue);
      hold.complete();
      await expectLater(old, throwsA(isA<LocalLlmCancelled>()));
      expect(c.read(localTagJobsProvider)['a']!.total, 4, reason: 'the old job\'s end keeps the new progress');
      expect(await jobs.stop('a'), isTrue, reason: 'the new job\'s Stop is still there');
      newer.complete();
      await expectLater(fresh, throwsA(isA<LocalLlmCancelled>()));
      expect(c.read(localTagJobsProvider), isEmpty);
    });

    test('deleting the recording stops its long job; no tags are saved for it', () async {
      final db = memoryDb();
      final c = dbContainer(db);
      addTearDown(() async {
        c.dispose();
        await db.close();
      });
      await _recording(db, 'a', segments: _talk(400));
      var calls = 0;
      final tags = TagService(
        localCall: (r, s) async {
          if (++calls == 2) await db.deleteRecording('a');
          return _reply(r, '{"tags": ["budget"], "gist": "Sarah moves the launch"}');
        },
      );
      final run = c.read(localTagJobsProvider.notifier).run(
        'a',
        title: 'Kickoff',
        job: (onProgress, stop) => TaggingAction(db, tags).run('a',
            settings: SettingsState(defaultTagModel: AppConstants.tagModelQwen, configuredTags: const ['budget']),
            keys: ProviderKeys.none,
            withGist: true,
            onProgress: onProgress,
            stop: stop),
      );
      await expectLater(run, throwsA(isA<LocalLlmCancelled>()));
      expect(calls, 2, reason: 'no request after the delete');
      expect(await db.getAllDistinctTags(), isEmpty);
      expect(c.read(localTagJobsProvider), isEmpty);
      await pumpEventQueue();
      expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    });

    test('a recording deleted while its reply comes in: nothing saved (no Stop involved)', () async {
      final db = memoryDb();
      addTearDown(db.close);
      await _recording(db, 'a', segments: const ['Sarah: The budget is due Monday.']);
      final tags = TagService(
        localCall: (r, s) async {
          await db.deleteRecording('a');
          return _reply(r, '{"tags": ["budget"], "gist": "Sarah moves the launch"}');
        },
      );
      final run = await TaggingAction(db, tags).run('a',
          settings: SettingsState(defaultTagModel: AppConstants.tagModelQwen, configuredTags: const ['budget']),
          keys: ProviderKeys.none,
          withGist: true);
      expect(run, isNull);
      expect(await db.select(db.recordingTags).get(), isEmpty);
    });

    test('Re-tag all: its current recording is a job the page sees; one deleted meanwhile leaves the run', () async {
      mockStorage(
        prefs: {
          PrefKeys.aiPlace: 'both',
          PrefKeys.defaultTagModel: AppConstants.tagModelQwen,
          PrefKeys.configuredTags: ['budget'],
          PrefKeys.allowAiSuggestedTags: false,
        },
      );
      ai.ready(tagsPackIds);
      final db = memoryDb();
      late ProviderContainer c;
      final seen = <Set<String>>[];
      String? deleted;
      c = dbContainer(db, [
        tagServiceProvider.overrideWithValue(
          TagService(
            localCall: (r, s) async {
              final running = c.read(localTagJobsProvider).keys.toSet();
              seen.add(running);
              // The first request: delete one of the other two.
              if (deleted == null) {
                deleted = ['a', 'b', 'c'].firstWhere((id) => !running.contains(id));
                await db.deleteRecording(deleted!);
              }
              return _reply(r, '{"tags": ["budget"], "gist": "Sarah moves the launch"}');
            },
          ),
        ),
      ]);
      addTearDown(() async {
        c.dispose();
        await db.close();
      });
      for (final id in ['a', 'b', 'c']) {
        await _recording(db, id, segments: const ['Sarah: The budget is due Monday.']);
      }
      await c.read(settingsProvider.future);
      await c.read(retagProvider.notifier).startRetag();
      expect(seen, hasLength(2), reason: 'the deleted one is never tagged');
      expect(seen.every((s) => s.length == 1), isTrue, reason: 'each request runs as that recording\'s job');
      final s = c.read(retagProvider);
      expect((s.isDone, s.completed, s.failed, s.total), (true, 2, 0, 2));
      expect(await db.getTagsForRecording(deleted!), isEmpty);
      expect(c.read(localTagJobsProvider), isEmpty);
    });
  });

  group('Re-tag all\'s time estimate (M7)', () {
    late AppDatabase db;
    setUp(() => db = memoryDb());
    tearDown(() => db.close());

    test('phone_models.json gives each local model its measured times', () {
      final qwen = phoneModelFacts.textPackForPick(AppConstants.tagModelQwen)!;
      final lfm = phoneModelFacts.textPackForPick(AppConstants.tagModelLocal)!;
      expect(
        (qwen.tagSecondsWhole, qwen.tagSecondsPerPart, qwen.tagSecondsMerge),
        (20, 32, 13),
      );
      expect((qwen.summarySecondsPerPart, qwen.summaryExtraSeconds), (45, 45));
      expect(
        (lfm.tagSecondsWhole, lfm.tagSecondsPerPart, lfm.tagSecondsMerge),
        (30, 30, 0),
      );
      expect((lfm.summarySecondsPerPart, lfm.summaryExtraSeconds), (30, 15));
    });

    test(
      'a short one is one request; a long one its parts (+ the merge on Qwen); a cloud summary one',
      () async {
        await _recording(
          db,
          'short',
          segments: const ['Sarah: The budget is due Monday.'],
        );
        await _recording(db, 'long', segments: _talk(400));
        await _recording(
          db,
          'summed',
          segments: _talk(400),
          summary: 'Cloud overview',
          summaryModel: 'gpt-6-luna',
        );
        await _recording(
          db,
          'local',
          segments: _talk(400),
          summary: 'Overview',
          summaryModel: AppConstants.localTextPicks.values.first.summary,
        );
        final targets = await retagTargets(db, const {});
        Future<int> secs(String id, String model) => localRetagSeconds(
          db,
          targets.where((t) => t.id == id).toList(),
          model,
        );
        final long = await db.getTranscriptForRecording('long');
        final parts = localTagRequests(
          long!,
          await db.getSegments(long.id),
          AppConstants.tagModelQwen,
        ).parts;
        expect(parts, greaterThan(1));
        expect(await secs('short', AppConstants.tagModelQwen), 20);
        expect(await secs('long', AppConstants.tagModelQwen), parts * 32 + 13);
        expect(await secs('long', AppConstants.tagModelLocal), parts * 30);
        expect(await secs('summed', AppConstants.tagModelQwen), 20);
        expect(
          await secs('local', AppConstants.tagModelQwen),
          parts * 32 + 13,
          reason: 'R17: a local summary isn\'t read',
        );
        expect(localRetagDuration(parts * 32 + 13 + 20), startsWith('about '));
      },
    );
  });
}

class _Running extends LocalTagJobs {
  _Running(Map<String, LocalTagProgress> jobs) {
    state = jobs;
  }
}
