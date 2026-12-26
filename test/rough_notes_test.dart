// Rough notes on the phone (features/local_ai/services/rough_notes.dart and
// transcription/services/rough_notes_manager.dart; holo v2's summary lab
// "J24", ported from v2's local_summary_test): the token estimate, the parts,
// the points kept, the overview reply and the summary saved; then the job:
// saved under the phone's model id, the gist kept when tags wrote one, Cancel
// saves nothing, a failure says so. No model runs (a fake call). The Summary
// tab's own tests belong with the tab.
// Plain tests only (a plain test after ScreenHarness widget tests
// hangs). Names: common American first names only (user rule).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/prompt_texts.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/job_notifications.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/gist_style.dart' show kGistMaxChars;
import 'package:holo/core/utils/script_hint.dart' show mainLanguage;
import 'package:holo/features/local_ai/services/local_ai_lane.dart';
import 'package:holo/features/local_ai/services/rough_notes.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';
import 'package:holo/features/transcription/services/rough_notes_manager.dart';

import 'support/app_harness.dart';
import 'support/platform_mocks.dart';

TranscriptSegment _seg(int i, String speaker, String text, {int? atMs}) => TranscriptSegment(
      id: i,
      transcriptId: 't',
      speakerId: speaker,
      speakerLabel: speaker,
      segmentText: text,
      startMs: atMs ?? i * 30000,
      endMs: (atMs ?? i * 30000) + 29000,
      orderIndex: i,
    );

/// [n] lines of about [words] words each, Michael and Emily taking turns.
List<TranscriptSegment> _talk(int n, {int words = 40}) => [
      for (var i = 0; i < n; i++) _seg(i, i.isEven ? 'Michael' : 'Emily', List.filled(words, 'launch').join(' ')),
    ];

bool _isOverview(String prompt) => prompt.startsWith('You are summarizing');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('the token estimate', () {
    test('CJK characters, Latin words, digits and symbols, half a token a line', () {
      expect(estimateTokensLfm('hello world'), 3); // 2 words + 0.5 → 2.5 rounds up
      expect(estimateTokensLfm('我们明天开会'), 7); // 6 + 0.5
      expect(estimateTokensLfm('[1:02] Michael: ok'), 8); // 3×0.65 + 4 symbols + 2 words + 0.5 = 8.45
      expect(estimateTokensLfm('a\nb'), 3); // 2 words + 2 lines × 0.5
    });
  });

  group('the parts', () {
    test('a short talk is one part with its time span', () {
      final parts = roughNotesParts(roughNotesLines(_talk(4)));
      expect(parts.length, 1);
      expect(parts.single.span, '0:00–1:30');
      expect(parts.single.lines.first, startsWith('[0:00] Michael: launch'));
    });

    test('a long talk: parts of at most partTokens (app.json), each after the first repeats one line', () {
      expect(appTuning.phoneAi.roughNotes.partTokens, 2400);
      final lines = roughNotesLines(_talk(200));
      final parts = roughNotesParts(lines);
      expect(parts.length, greaterThan(3));
      for (final p in parts) {
        expect(estimateTokensLfm(p.text), lessThanOrEqualTo(2400));
      }
      for (var i = 1; i < parts.length; i++) {
        expect(parts[i].from, parts[i - 1].to - 1);
      }
      expect(parts.last.to, lines.length);
      expect(roughNotesPartCount(_talk(200)), parts.length);
    });

    test('one line longer than half a part is cut, each piece keeping its speaker', () {
      final lines = roughNotesLines([_seg(0, 'Emily', List.filled(3000, 'budget').join(' '))]);
      final parts = roughNotesParts(lines);
      expect(parts.length, greaterThan(1));
      for (final p in parts) {
        expect(estimateTokensLfm(p.text), lessThanOrEqualTo(2400));
        expect(p.lines.every((l) => l.startsWith('[0:00] Emily: ')), isTrue);
      }
    });

    test('the part prompt asks for bullets, with the language hint for Chinese', () {
      final parts = roughNotesParts(roughNotesLines([
        _seg(0, 'Michael', '我们下周三发布测试版，Emily负责文档。'),
        _seg(1, 'Emily', '好的，我周一之前写完。'),
      ]));
      final prompt = roughPartPrompt(parts.single, 1, 1);
      expect(prompt, startsWith('Here is part 1 of 1 of a recorded conversation (0:00–0:30). '));
      expect(prompt, contains('each starting with "- "'));
      expect(prompt, contains('Chinese'));
    });
  });

  group('the points kept', () {
    test('markers removed; with none, every line', () {
      expect(parseRoughBullets('Here they are:\n- Michael fixes the bug\n* Emily ships Friday\n2. Demo on Monday'),
          ['Michael fixes the bug', 'Emily ships Friday', 'Demo on Monday']);
      expect(parseRoughBullets('Michael fixes the bug\n\nEmily ships Friday'), ['Michael fixes the bug', 'Emily ships Friday']);
    });

    test('every point kept, exact repeats dropped, empty parts left out', () {
      final kept = keepRoughPoints([
        (label: 'Part 1', points: ['a', 'b', 'a', 'c', 'd', 'e', 'f']),
        (label: 'Part 2', points: ['a', 'b']),
        for (var p = 3; p <= 12; p++) (label: 'Part $p', points: [for (var i = 0; i < 9; i++) 'p$p-$i']),
      ]);
      expect(kept.first.points, ['a', 'b', 'c', 'd', 'e', 'f']);
      expect(kept.map((p) => p.label), isNot(contains('Part 2')));
      expect(kept.fold<int>(0, (n, p) => n + p.points.length), 6 + 10 * 9);
    });

    test('caps: each part keeps its first points, after repeats', () {
      final kept = keepRoughPoints([
        (label: 'Part 1', points: ['a', 'a', 'b', 'c']),
        (label: 'Part 2', points: ['b', 'd', 'e']),
        (label: 'Part 3', points: ['f']),
      ], caps: [2, 1, 10]);
      expect([for (final p in kept) p.points], [
        ['a', 'b'],
        ['d'],
        ['f'],
      ]);
    });

    test('long lists: the overview call gets each part\'s first 2 points', () {
      final parts = [
        for (var p = 1; p <= 9; p++)
          (
            label: 'Part $p',
            points: [
              for (var i = 0; i < 10; i++)
                'Michael and Emily agree on budget item $p-$i for the spring launch, after a long talk about the '
                    'venue, the travel and who pays for what',
            ]
          ),
      ];
      final prompt = roughOverviewPrompt(parts, ['Michael', 'Emily']);
      expect(prompt, contains('budget item 9-1 '));
      expect(prompt, isNot(contains('budget item 9-2 ')));
      final short = roughOverviewPrompt([parts.first], ['Michael', 'Emily']);
      expect(short, contains('budget item 1-9 '));
    });
  });

  group('the overview request fits the phone model\'s window (TODO: very long recordings)', () {
    final t = appTuning.phoneAi;
    int overviewTokens(String prompt) =>
        estimateTokensLfm(Prompts.phoneRoughNotesSystem.text) +
        estimateTokensLfm(prompt) +
        t.roughNotes.overviewOutputTokens +
        t.roughNotes.overviewSpareTokens;

    // The rule before the fix, as the fine-tuned model was trained on it
    // (its training data's overview prompt): all points, or each
    // part's first 2 when they are over overviewInputTokens.
    String before(List<RoughPartPoints> parts, List<String> speakers, {String? language}) {
      String join(List<RoughPartPoints> ps) =>
          ps.map((p) => '${p.label}:\n${p.points.map((x) => '- $x').join('\n')}').join('\n\n');
      var points = join(parts);
      if (estimateTokensLfm(points) > t.roughNotes.overviewInputTokens) {
        points = join([for (final p in parts) (label: p.label, points: p.points.take(2).toList())]);
      }
      final prompt = Prompts.phoneRoughNotesOverview.fill({
        'speakers': speakers.isEmpty ? 'unknown' : speakers.join(', '),
        'points': points,
        'gist_style': Prompts.phoneGistStyle.fill({'max_chars': '$kGistMaxChars'}),
      });
      final line = language != null
          ? Prompts.phoneLanguage.fill({'what': 'both lines', 'language': language})
          : switch (mainLanguage(points)) {
              final main? => Prompts.phoneTranscriptLanguageHint.fill({'language': main, 'what': 'both lines'}),
              null => null,
            };
      return line == null ? prompt : '$prompt\n$line';
    }

    /// [n] parts of [perPart] points, about 20 words each, as a ~9-minute part gives.
    List<RoughPartPoints> partsOf(int n, {int perPart = 10, bool chinese = false}) => [
          for (var p = 1; p <= n; p++)
            (
              label: 'Part $p (${(p - 1) * 9}:00–${p * 9}:00)',
              points: [
                for (var i = 0; i < perPart; i++)
                  chinese
                      ? '王经理和李工程师讨论了第$p部分第$i项预算，决定把春季发布的场地和差旅费用重新分配给市场团队。'
                      : 'Michael and Emily agree on budget item $p-$i for the spring launch, after a long talk about '
                          'the venue and the travel.',
              ],
            ),
        ];

    test('every request that fit before is sent byte for byte as before', () {
      var compared = 0;
      for (final chinese in [false, true]) {
        for (final perPart in [2, 10]) {
          for (var n = 1; n <= 80; n++) {
            final parts = partsOf(n, perPart: perPart, chinese: chinese);
            for (final language in [null, 'French']) {
              final old = before(parts, ['Michael', 'Emily'], language: language);
              if (overviewTokens(old) > t.llm.contextTokens) continue;
              expect(roughOverviewPrompt(parts, ['Michael', 'Emily'], language: language), old,
                  reason: '$n parts of $perPart points, chinese $chinese, language $language');
              compared++;
            }
          }
        }
      }
      // English with 10 points a part fits up to about 28 parts as before.
      expect(before(partsOf(28), ['Michael', 'Emily']), roughOverviewPrompt(partsOf(28), ['Michael', 'Emily']));
      expect(compared, greaterThan(200));
    });

    for (final (hours, chinese) in [(5, false), (10, false), (10, true)]) {
      test('a $hours h ${chinese ? 'Chinese' : 'English'} recording: the overview fits; the summary keeps every point',
          () async {
        // A line every 20 s of about 95 words (or 140 characters): parts of
        // about 8 minutes, as the summary pilot's long English meetings.
        final segs = [
          for (var i = 0; i < hours * 180; i++)
            _seg(i, i.isEven ? 'Michael' : 'Emily',
                chinese ? List.filled(14, '我们讨论预算和场地安排').join() : List.filled(95, 'launch').join(' '),
                atMs: i * 20000),
        ];
        final parts = roughNotesParts(roughNotesLines(segs)).length;
        expect(parts, greaterThan(hours * 6));
        final sent = <String>[];
        var part = 0;
        final notes = await writeRoughNotes(segs, call: (p, max) async {
          sent.add(p);
          if (_isOverview(p)) return 'Overview: Plans.\nGist: Launch';
          part++;
          return [
            for (var i = 0; i < 10; i++)
              chinese
                  ? '- 王经理和李工程师讨论了第$part部分第$i项预算，决定把春季发布的场地费用重新分配。'
                  : '- Michael and Emily agree on budget item $part-$i for the spring launch, after a long talk about '
                      'the venue, the travel, the hotel rooms and who pays for the dinner on the second night.',
          ].join('\n');
        });
        final overview = sent.last;
        expect(_isOverview(overview), isTrue);
        expect(overviewTokens(overview), lessThanOrEqualTo(t.llm.contextTokens), reason: '$parts parts');
        // The rule before the fix passed the window here.
        final split = roughNotesParts(roughNotesLines(segs));
        final spans = [for (final p in split) p.span];
        var k = 0;
        final kept = [
          for (final points in sent.where((p) => !_isOverview(p)).map((_) => ++k))
            (
              label: 'Part $points (${spans[points - 1]})',
              points: [
                for (var i = 0; i < math.min(10, roughPointsCap(split[points - 1])); i++)
                  chinese
                      ? '王经理和李工程师讨论了第$points部分第$i项预算，决定把春季发布的场地费用重新分配。'
                      : 'Michael and Emily agree on budget item $points-$i for the spring launch, after a long talk about '
                          'the venue, the travel, the hotel rooms and who pays for the dinner on the second night.',
              ],
            ),
        ];
        expect(overviewTokens(before(kept, ['Michael', 'Emily'])), greaterThan(t.llm.contextTokens));
        // The first and the last part are always in the overview's input.
        expect(overview, contains(chinese ? '第1部分第0项' : 'budget item 1-0 '));
        expect(overview, contains(chinese ? '第$parts部分第0项' : 'budget item $parts-0 '));
        // The summary keeps every part's points (up to its cap), uncut.
        final caps = [for (final p in split) math.min(10, roughPointsCap(p))];
        expect(notes.points.length, caps.fold<int>(0, (a, b) => a + b));
      });
    }

    test('very many parts: evenly spaced parts, one point each, labels kept', () {
      final parts = partsOf(200);
      final prompt = roughOverviewPrompt(parts, ['Michael', 'Emily']);
      expect(overviewTokens(prompt), lessThanOrEqualTo(t.llm.contextTokens));
      expect(prompt, contains('Part 1 (0:00–9:00):\n- Michael and Emily agree on budget item 1-0 '));
      expect(prompt, isNot(contains('budget item 1-1 ')));
      expect(prompt, contains('Part 200 ('));
      expect(prompt, isNot(contains('Part 2 (')));
    });
  });

  group('the overview and the summary', () {
    test('two labelled lines; bold or no label still read', () {
      expect(parseRoughOverview('Overview: Michael and Emily plan the beta.\nGist: Emily ships the beta Friday'),
          (overview: 'Michael and Emily plan the beta.', gist: 'Emily ships the beta Friday'));
      expect(parseRoughOverview('**Overview:** ** They plan.\n**Gist:** Beta Friday'), (overview: 'They plan.', gist: 'Beta Friday'));
      expect(parseRoughOverview('They plan the beta.\nMore.'), (overview: 'They plan the beta.', gist: null));
    });

    test('a Gist: or Overview: on the same line is split off (QA 1.1.8 Bug 8)', () {
      expect(
          parseRoughOverview('Overview: Nicole felt excluded. Nicole wanted to write more. Gist: Nicole asks for more content'),
          (overview: 'Nicole felt excluded. Nicole wanted to write more.', gist: 'Nicole asks for more content'));
      expect(parseRoughOverview('Nicole felt excluded. gist: Nicole asks for more'),
          (overview: 'Nicole felt excluded.', gist: 'Nicole asks for more'));
      expect(parseRoughOverview('**Overview:** They plan. **GIST:** Beta Friday'), (overview: 'They plan.', gist: 'Beta Friday'));
      expect(parseRoughOverview('Gist: Beta Friday overview: They plan the beta.'), (overview: 'They plan the beta.', gist: 'Beta Friday'));
      expect(parseRoughOverview('Overview: They talk about the logistics plan.'), (overview: 'They talk about the logistics plan.', gist: null));
    });

    test('the overview prompt lists the parts and asks for two lines', () {
      final prompt = roughOverviewPrompt([
        (label: 'Part 1 (0:00–10:13)', points: ['Michael fixes the login bug']),
      ], ['Michael', 'Emily']);
      expect(prompt, contains('Speakers: Michael, Emily'));
      expect(prompt, contains('Part 1 (0:00–10:13):\n- Michael fixes the login bug'));
      expect(prompt, contains('Overview: <at most three sentences>\nGist: <the gist>'));
      expect(roughOverviewPrompt([(label: 'Part 1', points: ['a'])], const []), contains('Speakers: unknown'));
    });

    test('the saved JSON: overview, every kept point, no decisions or action items', () {
      final s = roughNotesSummary(roughNotesOf([
        (label: 'Part 1', points: ['Michael fixes the login bug']),
        (label: 'Part 2', points: ['Emily ships Friday']),
      ], 'Overview: They plan the beta.\nGist: Emily ships Friday'));
      final json = jsonDecode(s.toJsonString()) as Map<String, dynamic>;
      expect(json['overview'], 'They plan the beta.');
      expect(json['points'], ['Michael fixes the login bug', 'Emily ships Friday']);
      expect(json['decisions'], isEmpty);
      expect(json['actions'], isEmpty);
      expect(s.gist, 'Emily ships Friday');
    });

    test('a run: one call a part, then the overview, with app.json\'s output caps; Cancel stops it', () async {
      final prompts = <(String, int)>[];
      final segs = _talk(200);
      final parts = roughNotesParts(roughNotesLines(segs)).length;
      final progress = <int>[];
      final s = await writeRoughNotes(segs, call: (p, max) async {
        prompts.add((p, max));
        return _isOverview(p) ? 'Overview: Plans.\nGist: Launch' : '- Michael: point ${prompts.length}';
      }, progress: (part, _) => progress.add(part));
      expect(prompts.length, parts + 1);
      expect(prompts.take(parts).every((x) => x.$2 == 384), isTrue);
      expect(prompts.last.$2, 160);
      expect(progress, [for (var i = 1; i <= parts + 1; i++) i]);
      expect(s.overview, 'Plans.');
      expect(s.points.length, parts);

      var calls = 0;
      await expectLater(
        writeRoughNotes(segs, call: (p, max) async => '- point ${++calls}', cancelled: () => calls >= 2),
        throwsA(isA<RoughNotesCancelled>()),
      );
      expect(calls, 2);
    });

    test('only the phone\'s notes id is rough notes', () {
      expect(isRoughNotesModel(AppConstants.roughNotesModelLocal), isTrue);
      expect(isRoughNotesModel('this-phone-notes'), isTrue);
      expect(isRoughNotesModel('gemini-3.5-flash'), isFalse);
      expect(isRoughNotesModel(null), isFalse);
    });

    test('progress: the parts, then the overview as one more step', () {
      expect(roughNotesFraction(0, 0), 0);
      expect(roughNotesFraction(1, 1), 0);
      expect(roughNotesFraction(2, 1), 0.5);
      expect(roughNotesFraction(3, 3), 0.5);
    });
  });

  test('time estimate per local model (phone_models.json pack times)', () {
    // LFM2.5 1.2B: 30 s a part + 15 s overview.
    expect(roughNotesMinutes(1, model: AppConstants.roughNotesModelLocal), 1);
    expect(roughNotesMinutes(9, model: AppConstants.roughNotesModelLocal), 5);
    // Qwen3.5 0.8B (fine-tuned): 45 s a part + 45 s overview.
    expect(roughNotesMinutes(1, model: AppConstants.roughNotesModelQwen), 2);
    expect(roughNotesMinutes(9, model: AppConstants.roughNotesModelQwen), 8);
  });

  group('the job', () {
    late AppDatabase db;

    setUp(() async {
      mockStorage();
      await BackgroundWorkKeeper.resetForTest();
      BackgroundWorkKeeper.backend = _NoService();
      db = memoryDb();
      await db.insertRecording(
          const RecordingsCompanion(id: Value('r'), title: Value('Launch sync'), audioFilePath: Value('/nowhere/r.m4a')));
      await db.insertTranscript(const TranscriptsCompanion(id: Value('t'), recordingId: Value('r'), fullText: Value('hi')));
      await db.insertSegments([
        for (var i = 0; i < 4; i++)
          TranscriptSegmentsCompanion(
            transcriptId: const Value('t'),
            speakerId: const Value('A'),
            speakerLabel: const Value('Emily'),
            startMs: Value(i * 5000),
            endMs: Value(i * 5000 + 4000),
            segmentText: Value('Emily line $i about the launch plan.'),
            orderIndex: Value(i),
          ),
      ]);
    });

    tearDown(() async {
      await db.close();
      await BackgroundWorkKeeper.resetForTest();
      BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
    });

    test('saves the notes as the summary under the phone\'s id, with the gist', () async {
      final c = dbContainer(db, [
        roughNotesProvider.overrideWith((ref) => RoughNotesManager(ref,
            run: () => (
                  call: (p, max) async => _isOverview(p)
                      ? 'Overview: Emily walks through the launch plan.\nGist: Emily’s launch plan'
                      : '- Emily lists the launch steps',
                  cancel: () {},
                ))),
      ]);
      addTearDown(c.dispose);
      await c.read(roughNotesProvider.notifier).start('r');
      final t = (await db.getTranscriptForRecording('r'))!;
      expect(t.summaryModel, AppConstants.roughNotesModelQwen);
      expect(jsonDecode(t.summaryJson!)['points'], ['Emily lists the launch steps']);
      expect(t.summary, contains('Emily walks through the launch plan.'));
      expect(t.gist, 'Emily’s launch plan');
      expect(c.read(roughNotesProvider)['r'], isNull, reason: 'a finished run leaves the map');
      // One usage row, like the phone tags' (Settings › Usage lists it).
      final rows = await db.getAllUsageLogs();
      expect(rows, hasLength(1));
      expect(rows.single.operationType, UsageOp.summary.id);
      expect(rows.single.model, AppConstants.roughNotesModelQwen);
      expect(rows.single.provider, 'local');
      expect(rows.single.costUsd, 0);
      expect(rows.single.recordingId, 'r');
      expect(rows.single.inputTokens, greaterThan(0));
      expect(rows.single.outputTokens, greaterThan(0));
    });

    test('a cancelled or failed phone summary writes no usage row', () async {
      final c = dbContainer(db, [
        roughNotesProvider.overrideWith((ref) => RoughNotesManager(ref,
            run: () => (call: (p, max) async => throw StateError('broke'), cancel: () {}))),
      ]);
      addTearDown(c.dispose);
      await c.read(roughNotesProvider.notifier).start('r');
      expect(await db.getAllUsageLogs(), isEmpty);
    });

    test('Summarize with the phone\'s model (the menu pick) runs this job through the normal summary path', () async {
      var cloudCalls = 0;
      final c = dbContainer(db, [
        roughNotesProvider.overrideWith((ref) => RoughNotesManager(ref,
            run: () => (
                  call: (p, max) async => _isOverview(p) ? 'Overview: Emily plans the launch.\nGist: The launch' : '- a point',
                  cancel: () {},
                ))),
      ]);
      addTearDown(c.dispose);
      c.listen(backgroundSummaryProvider, (_, _) => cloudCalls++);
      await c.read(backgroundSummaryProvider.notifier).startSummary('r', modelId: AppConstants.roughNotesModelLocal);
      // The phone job runs on its own; let it finish.
      while (c.read(roughNotesProvider)['r']?.isRunning ?? false) {
        await pumpEventQueue();
      }
      await pumpEventQueue();
      final t = (await db.getTranscriptForRecording('r'))!;
      expect(t.summaryModel, AppConstants.roughNotesModelLocal);
      expect(t.summary, contains('Emily plans the launch.'));
      expect(c.read(backgroundSummaryProvider), isEmpty, reason: 'no cloud summary job');
      expect(cloudCalls, 0);
    });

    test('a gist the tags wrote stays', () async {
      await db.saveGist('t', 'Tags’ gist');
      final c = dbContainer(db, [
        roughNotesProvider.overrideWith((ref) => RoughNotesManager(ref,
            run: () => (
                  call: (p, max) async => _isOverview(p) ? 'Overview: Plans.\nGist: Notes’ gist' : '- a point',
                  cancel: () {},
                ))),
      ]);
      addTearDown(c.dispose);
      await c.read(roughNotesProvider.notifier).start('r');
      expect((await db.getTranscriptForRecording('r'))!.gist, 'Tags’ gist');
    });

    test('Cancel during a call: the call is ended, nothing saved, no message', () async {
      final release = Completer<String>();
      var cancels = 0;
      final c = dbContainer(db, [
        roughNotesProvider.overrideWith((ref) => RoughNotesManager(ref,
            run: () => (
                  call: (p, max) => release.future,
                  cancel: () => cancels++,
                ))),
      ]);
      addTearDown(c.dispose);
      final notifier = c.read(roughNotesProvider.notifier);
      final run = notifier.start('r');
      await pumpEventQueue();
      expect(c.read(roughNotesProvider)['r']!.isRunning, isTrue);
      expect(c.read(roughNotesProvider)['r']!.parts, 1);
      notifier.cancel('r');
      expect(cancels, 1);
      release.complete('- a point');
      await run;
      expect(c.read(roughNotesProvider)['r'], isNull);
      expect((await db.getTranscriptForRecording('r'))!.summary, isNull);
    });

    for (final stopped in [false, true]) {
      test(stopped ? 'Cancel while the summary is being saved: no “Summary ready”' : 'a finished one says “Summary ready”', () async {
        final posted = <Map<String, Object?>>[];
        final (post, visible) = (JobNotifications.post, JobNotifications.appVisible);
        JobNotifications.post = (args) async => posted.add(args);
        JobNotifications.appVisible = () => false;
        addTearDown(() {
          JobNotifications.post = post;
          JobNotifications.appVisible = visible;
        });
        final c = dbContainer(db, [
          roughNotesProvider.overrideWith((ref) => RoughNotesManager(ref,
              run: () => (
                    call: (p, max) async =>
                        _isOverview(p) ? 'Overview: Emily plans the launch.\nGist: The launch' : '- a point',
                    cancel: () {},
                  ))),
        ]);
        addTearDown(c.dispose);
        final notes = c.read(roughNotesProvider.notifier);
        if (stopped) {
          final saved = db.select(db.transcripts).watch().listen((rows) {
            if (rows.any((t) => t.summary != null)) notes.cancel('r');
          });
          addTearDown(saved.cancel);
        }
        await notes.start('r');
        await pumpEventQueue();
        expect(posted, hasLength(stopped ? 0 : 1));
      });
    }

    group('on the phone (PhoneText through the registry, a fake native side)', () {
      late Directory root;
      late LocalLlm before;
      setUp(() {
        root = Directory.systemTemp.createTempSync('rough');
        before = LocalLlm.instance;
      });
      tearDown(() {
        LocalLlm.instance = before;
        root.deleteSync(recursive: true);
      });

      void usePhone(_Engine engine, {bool downloaded = true, PhoneJobLane lane = runAtOnce}) {
        final store = LocalModelStore(Directory('${root.path}/models'));
        if (downloaded) File('${store.dirOf(phoneModelFacts.defaultTextPack!).path}/.ok').createSync(recursive: true);
        LocalLlm.instance = LocalLlm(
            engine: engine, store: () async => store, settings: () async => const LocalAiSettings(threads: 1), lane: lane);
      }

      test('a run: the notes model, the system line, app.json\'s caps; saved', () async {
        final engine = _Engine();
        usePhone(engine);
        final c = dbContainer(db);
        addTearDown(c.dispose);
        await c.read(roughNotesProvider.notifier).start('r');
        expect(engine.calls.map((a) => a['maxOutput']), [384, 160]);
        expect(engine.calls.first['system'], "You are a helpful assistant. Follow the user's instructions exactly.");
        expect(engine.calls.first['prompt'], startsWith('Here is part 1 of 1 of a recorded conversation'));
        expect((await db.getTranscriptForRecording('r'))!.summaryModel, AppConstants.roughNotesModelQwen);
      });

      test('Cancel ends the native call: no error, nothing saved', () async {
        final engine = _Engine()..hold = Completer<void>();
        usePhone(engine);
        final c = dbContainer(db);
        addTearDown(c.dispose);
        final notifier = c.read(roughNotesProvider.notifier);
        final run = notifier.start('r');
        while (engine.calls.isEmpty) {
          await pumpEventQueue();
        }
        notifier.cancel('r');
        await run;
        expect(engine.cancelled, hasLength(1));
        expect(engine.calls, hasLength(1), reason: 'the run stopped at the cancelled call');
        expect(c.read(roughNotesProvider)['r'], isNull, reason: 'no "didn’t finish" message');
        expect((await db.getTranscriptForRecording('r'))!.summary, isNull);
      });

      test('Stop while the model can\'t be interrupted: over at once; the next summary waits for the lane, and can be stopped there',
          () async {
        LocalAiLane.instance = LocalAiLane();
        final engine = _Engine()
          ..hold = Completer<void>()
          ..ignoresCancel = true;
        usePhone(engine, lane: LocalAiLane.instance.run);
        final c = dbContainer(db);
        addTearDown(c.dispose);
        final notifier = c.read(roughNotesProvider.notifier);
        RoughNotesTask? task() => c.read(roughNotesProvider)['r'];
        Future<void> until(bool Function() done) async {
          for (var i = 0; i < 200 && !done(); i++) {
            await pumpEventQueue();
          }
          expect(done(), isTrue);
        }

        final first = notifier.start('r');
        await until(() => engine.calls.isNotEmpty);
        expect(phoneSummaryStep(task()!), 'Part 1 of 1');
        notifier.cancel('r');
        await first.timeout(const Duration(seconds: 2));
        expect(task(), isNull);
        expect(BackgroundWorkKeeper.hasActiveJobs, isFalse, reason: 'its notification goes');
        expect(engine.cancelled, hasLength(1));
        expect(LocalAiLane.instance.pending, 1, reason: 'the old call keeps the phone\'s lane');

        // Started again at once: it waits, says so, and Stop ends the wait.
        final second = notifier.start('r');
        await until(() => task()?.parts == 1);
        expect(phoneSummaryStep(task()!), 'Waiting for the phone');
        expect(BackgroundWorkKeeper.composeText(), 'Summarizing on this phone · Waiting for the phone…');
        notifier.cancel('r');
        await second.timeout(const Duration(seconds: 2));
        expect(task(), isNull);

        final third = notifier.start('r');
        await until(() => task()?.parts == 1);
        expect(engine.calls, hasLength(1), reason: 'never beside the old call');
        final old = engine.hold!;
        engine.hold = null;
        old.complete();
        await third;
        expect(engine.calls, hasLength(3), reason: 'the third run\'s part and overview');
        expect((await db.getTranscriptForRecording('r'))!.summary, contains('Emily plans the launch.'));
        expect(await db.getAllUsageLogs(), hasLength(1), reason: 'the stopped runs left nothing');
        expect(LocalAiLane.instance.pending, 0);
      });

      test('the model not downloaded: the phone\'s own reason', () async {
        usePhone(_Engine(), downloaded: false);
        final c = dbContainer(db);
        addTearDown(c.dispose);
        await c.read(roughNotesProvider.notifier).start('r');
        expect(c.read(roughNotesProvider)['r']!.error, LocalLlmException.notDownloadedMessage);
      });
    });

    test('a failure stays with its message until dismissed; a second start while running does nothing', () async {
      var calls = 0;
      final release = Completer<void>();
      final c = dbContainer(db, [
        roughNotesProvider.overrideWith((ref) => RoughNotesManager(ref,
            run: () => (
                  call: (p, max) async {
                    calls++;
                    await release.future;
                    throw StateError('engine gone');
                  },
                  cancel: () {},
                ))),
      ]);
      addTearDown(c.dispose);
      final notifier = c.read(roughNotesProvider.notifier);
      final first = notifier.start('r');
      await pumpEventQueue();
      await notifier.start('r'); // already running: returns at once
      release.complete();
      await first;
      expect(calls, 1);
      expect(c.read(roughNotesProvider)['r']!.error, roughNotesFailedMessage);
      expect((await db.getTranscriptForRecording('r'))!.summary, isNull);
      notifier.dismiss('r');
      expect(c.read(roughNotesProvider)['r'], isNull);
    });
  });
}

/// The native side: answers part prompts with a point and the overview with
/// two lines; with [hold], waits until cancelled (then answers cancelled).
class _Engine implements LocalLlmEngine {
  final calls = <Map<String, Object?>>[];
  final cancelled = <int>[];
  Completer<void>? hold;

  /// The real engine while it loads or reads: a cancel changes nothing.
  bool ignoresCancel = false;

  @override
  Future<Map<String, Object?>> generate(Map<String, Object?> args) async {
    calls.add(args);
    if (hold != null) {
      await hold!.future;
      return {'text': '', 'cancelled': true, 'fellBackToCpu': false};
    }
    final prompt = args['prompt'] as String;
    return {
      'text': _isOverview(prompt) ? 'Overview: Emily plans the launch.\nGist: Launch plan' : '- Emily plans the launch',
      'fellBackToCpu': false,
    };
  }

  @override
  Future<GpuInfo> gpuStatus() async => GpuInfo.none;

  @override
  Future<void> cancel(int callId) async {
    cancelled.add(callId);
    if (!ignoresCancel && !(hold?.isCompleted ?? true)) hold!.complete();
  }

  @override
  Future<void> clearCrash() async {}
}

class _NoService implements ForegroundServiceBackend {
  @override
  Future<bool> get isRunning async => false;
  @override
  Future<bool> start({required String title, required String text, required String route}) async => true;
  @override
  Future<void> update({required String title, required String text, required String route}) async {}
  @override
  Future<void> stop() async {}
}
