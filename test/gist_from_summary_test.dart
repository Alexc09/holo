// The gist is written by a summary as well as by auto-tag (user decision,
// 2026-11-13): whichever runs last wins. The summary's always-appended
// output contract asks for a "gist" with the same words as the tag call;
// a completed summary saves it; a reply without one, or a failed summary,
// leaves the old gist. The gist is never part of the summary itself.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/gist_style.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/services/tag_service.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/app_harness.dart';
import 'support/seed.dart';

const _rid = 'r1';
const _tid = 't1';

void main() {
  group('contract and parser', () {
    test('the contract asks for a gist with the shared rule, in the transcript’s language', () {
      final c = SummaryPromptBuilder.outputContract;
      expect(c, contains('"gist": "<one sentence>"}'));
      expect(c, contains('The "gist" is $kGistStyle.'));
      expect(c, contains('at most 45 characters'));
      expect(c, contains('Don’t start with “Discussion of”, “This recording”'));
      expect(c, contains('and the gist) in the same language as the transcript'));
      expect(TagService.gistInstruction, contains(kGistStyle), reason: 'the tag call uses the same words');
      expect(LibraryAsk.gistStyle, kGistStyle);
    });

    test('the parser takes the gist (English and Chinese); none or empty is null', () {
      final en = SummaryParser.parse(jsonEncode({
        'overview': 'The team moved the launch.',
        'points': ['QA needs a week.'],
        'gist': '  Sarah moves the beta launch to March  ',
      }))!;
      expect(en.gist, 'Sarah moves the beta launch to March');

      const zh = '```json\n{"overview": "团队决定把发布推迟到五月十二日。", "points": [], "decisions": [], "actions": [], '
          '"gist": "Megan 把发布推迟到五月十二日"}\n```';
      expect(SummaryParser.parse(zh)!.gist, 'Megan 把发布推迟到五月十二日');

      expect(SummaryParser.parse(jsonEncode({'overview': 'No gist here.'}))!.gist, isNull);
      expect(SummaryParser.parse(jsonEncode({'overview': 'Blank.', 'gist': '  '}))!.gist, isNull);
      expect(SummaryParser.parse('Just a paragraph.')!.gist, isNull, reason: 'legacy text has none');
    });

    test('the gist stays out of the summary: not in its text, its stored JSON or its look', () {
      final s = SummaryParser.parse(jsonEncode({'overview': 'Overview.', 'points': ['A point.'], 'gist': 'Sarah moves the launch'}))!;
      expect(s.toPlainText(), isNot(contains('Sarah moves the launch')));
      expect(s.toJsonString(), isNot(contains('gist')));
      expect(s.firstLine, 'Overview.');
      final stored = SummaryParser.fromStored(summaryJson: s.toJsonString())!;
      expect(stored.gist, isNull);
      expect(stored, s, reason: 'equality ignores the gist');
    });
  });

  group('a summary run', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final http = useFakeHttp();
    late AppDatabase db;
    late ProviderContainer container;


    setUp(() async {
      mockStorage(prefs: {'data_use_consent': true}, keys: {'openai_api_key': 'sk-t1'});
      http.requests.clear();
      db = memoryDb();
      container = dbContainer(db);
      await seedRecording(db, _rid, title: 'Budget sync', audioPath: '/r.m4a');
      await seedTranscript(db, _rid, id: _tid, fullText: 'We need a budget. The budget is approved.', gist: 'Old gist from tagging', lines: [
        ('A', 'Ann', 0, 4000, 'We need a budget.'),
      ]);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    void reply(Map<String, Object?> summary) => http.handler = (_) => FakeReply(200,
        body: jsonEncode({
          'choices': [
            {'message': {'content': jsonEncode(summary)}}
          ],
          'usage': {'prompt_tokens': 500, 'completion_tokens': 80},
        }));

    Future<Transcript> run() async {
      final m = container.read(backgroundSummaryProvider.notifier);
      await m.startSummary(_rid, modelId: AppConstants.openAiTextModel);
      await container.read(backgroundSummaryProvider)[_rid]!.future;
      return (await db.getTranscriptForRecording(_rid))!;
    }

    // User, 2026-11-25: the gist belongs to the "Tags and gists" model; a
    // summary only fills one that is missing.
    test('a completed summary keeps the tag gist', () async {
      reply({'overview': 'Ann gets the budget approved.', 'points': [], 'decisions': [], 'actions': [], 'gist': '“Ann gets the budget approved”'});
      final t = await run();
      final sent = (http.requests.single.json['messages'] as List).cast<Map>().last['content'] as String;
      expect(sent, endsWith(SummaryPromptBuilder.outputContract));
      expect(t.gist, 'Old gist from tagging');
      expect(t.summary, isNot(contains('Ann gets the budget approved”')));
    });

    test('a completed summary fills a missing gist (cleaned)', () async {
      await db.saveGist(_tid, null);
      reply({'overview': 'Ann gets the budget approved.', 'points': [], 'decisions': [], 'actions': [], 'gist': '“Ann gets the budget approved”'});
      final t = await run();
      expect(t.gist, 'Ann gets the budget approved', reason: 'cleanGist strips the quotes');
    });

    test('a summary with no gist keeps the old one', () async {
      reply({'overview': 'Budget approved.', 'points': [], 'decisions': [], 'actions': []});
      final t = await run();
      expect(t.summaryJson, isNotNull);
      expect(t.gist, 'Old gist from tagging');
    });

    test('a failed summary writes no gist', () async {
      http.handler = (_) => FakeReply.json(401, {'error': {'message': 'Incorrect API key provided'}});
      final t = await run();
      expect(t.summaryStatus, SummaryStatus.failed);
      expect(t.gist, 'Old gist from tagging');
    });
  });
}
