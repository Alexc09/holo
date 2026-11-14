// QA-113 round 2 (1.1.3, 2026-11-13): Chinese summaries came back in English
// with Flash-Lite (the contract's last words were "in English"), gists ran
// past one Home row line (CJK characters are twice as wide), a silent
// recording counted as askable, citations left "3万美元 。", and a deleted
// source marker read "Source 1: 0:00, .".
import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/gist_style.dart';
import 'package:holo/core/utils/script_hint.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/chat/widgets/chat_bubbles.dart';
import 'package:holo/features/chat/widgets/citation_layout.dart';
import 'package:holo/features/home/widgets/home_search.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/services/tag_service.dart';

import 'c3_helpers.dart';
import 'screens/harness.dart';
import 't1_fake_http.dart';

const _zh = 'Megan：我们决定把发布推迟到五月十二日，因为质量保证需要一整周。Jake：预算是三万美元，第一季度用完。';

void main() {
  group('summary language', () {
    test('only the key names are fixed; every value follows the transcript, and that rule comes last', () {
      const c = SummaryPromptBuilder.outputContract;
      expect(c, isNot(contains('Keep the JSON keys exactly as shown above, in English.')));
      final keys = c.indexOf('Only the key names are fixed: keep them exactly as shown, in English.');
      final values = c.indexOf('Write every value (the overview, the points, the decisions, the action items\' text '
          'and the gist) in the same language as the transcript; if the transcript mixes languages, use the one most of the talking is in. '
          'Use ONE language for every value, including the action items and the gist.');
      expect(keys, greaterThan(0));
      expect(values, greaterThan(keys), reason: 'the language rule is the last word');
      expect(c, endsWith('Use ONE language for every value, including the action items and the gist.'));
    });

    test('a mainly-Chinese transcript names the language at the very end; English gets no hint', () {
      final zh = SummaryPromptBuilder.build(template: 'Summarize.', transcript: _zh, speakers: const ['Megan', 'Jake']);
      expect(zh, endsWith('${SummaryPromptBuilder.outputContract}\n'
          'The transcript is mainly in Chinese; write every value in that language.'));
      final en = SummaryPromptBuilder.build(
          template: 'Summarize.', transcript: 'Megan: We moved the launch to May 12.', speakers: const ['Megan']);
      expect(en, endsWith(SummaryPromptBuilder.outputContract));
      expect(en, isNot(contains('mainly in')));
    });

    test('the script detector', () {
      expect(dominantScriptLanguage(_zh), 'Chinese');
      expect(dominantScriptLanguage('会議は来週の月曜日に移動しました。カレンダーを更新してください。'), 'Japanese');
      expect(dominantScriptLanguage('회의를 다음 주 월요일로 옮겼습니다.'), 'Korean');
      expect(dominantScriptLanguage('نقلنا الاجتماع إلى يوم الاثنين القادم.'), 'Arabic');
      expect(dominantScriptLanguage('העברנו את הפגישה ליום שני הבא.'), 'Hebrew');
      expect(dominantScriptLanguage('Мы перенесли встречу на следующий понедельник.'), 'Russian or another Cyrillic-script language');
      expect(dominantScriptLanguage('हमने बैठक अगले सोमवार को कर दी।'), 'Hindi or another Devanagari-script language');
      expect(dominantScriptLanguage('เราย้ายการประชุมไปวันจันทร์หน้า'), 'Thai');
      expect(dominantScriptLanguage('We moved the meeting to next Monday.'), isNull);
      expect(dominantScriptLanguage('Café crème, señor, Größe.'), isNull, reason: 'accented Latin is Latin');
      expect(dominantScriptLanguage(''), isNull);
      expect(dominantScriptLanguage('1234 5678 !?'), isNull);
      // Mixed: an English call with one Chinese name, and a Chinese call with English names.
      expect(dominantScriptLanguage('Sarah said the supplier 华为 will ship the order to Boston next Tuesday.'), isNull);
      expect(dominantScriptLanguage('Sarah 说 Boston 的订单下周二发货，我们需要提前准备好所有文件。'), 'Chinese');
      expect(transcriptLanguageHint(_zh, what: 'the gist'), 'The transcript is mainly in Chinese; write the gist in that language.');
      expect(transcriptLanguageHint('Hello there.'), isNull);
    });

    // Lead, 2026-11-13: measure mixed transcripts in word-like units (a Han,
    // kana or Thai character ~ one word; a Latin/Cyrillic/... word = one unit)
    // and name a language only at a clear majority (>= 60 %).
    test('mixed transcripts are measured in words, not letters', () {
      const mostlyEnglish = 'Sarah: We should ask the Shanghai team first. 没问题. They said the shipment leaves on Monday, '
          '下周一, and Jake will confirm the price.'; // 21 words, 6 Han characters
      const mostlyChinese = '我们把 beta launch 推迟到 May 12，因为 QA 需要一整周的 regression testing，预算还是三万美元。'; // 22 Han, 6 words
      const half = 'Megan: The budget review moved to Friday. Jake: 好的，我们周五再讨论。'; // 8 words, 9 Han
      expect(kScriptHintShare, 0.60);
      expect(dominantScriptLanguage(mostlyEnglish), isNull);
      expect(dominantScriptLanguage(mostlyChinese), 'Chinese');
      expect(dominantScriptLanguage(half), isNull, reason: 'about 50/50: the model decides');
      // Chinese talk with long English product terms (20 Latin letters, but 3 words vs 19 Han).
      expect(dominantScriptLanguage('这个 sprint 我们先做 onboarding 的重新设计，然后 Jake 负责性能问题。'), 'Chinese');

      String build(String t) => SummaryPromptBuilder.build(template: 'Summarize.', transcript: t, speakers: const []);
      // QA-113 r3: Latin-script languages are named too (function words).
      expect(build(mostlyEnglish), endsWith('The transcript is mainly in English; write every value in that language.'));
      expect(build(half), endsWith(SummaryPromptBuilder.outputContract), reason: 'about 50/50: no hint');
      expect(build(mostlyChinese), endsWith('The transcript is mainly in Chinese; write every value in that language.'));
    });

    group('the gist prompts get the same hint', () {
      final http = FakeHttp();
      setUpAll(() => HttpOverrides.global = http);

      test('the tag call (Chinese: hint; English: none) and Prepare older', () async {
        http.handler = (_) => FakeReply.json(200, {
              'choices': [
                {'message': {'content': '{"tags": ["预算"], "gist": "Megan 把发布推迟到五月十二日"}'}}
              ],
              'usage': {'prompt_tokens': 50, 'completion_tokens': 9},
            });
        final svc = TagService(chatService: ChatService());
        String sent() => ((http.requests.last.json['messages'] as List).last as Map)['content'] as String;
        await svc.generateTags(_zh, model: AppConstants.openAiTextModel, keys: const ProviderKeys(openai: 'sk-t'), withGist: true);
        expect(sent(), endsWith('${TagService.gistInstruction}\nThe transcript is mainly in Chinese; write the gist in that language.'));
        await svc.generateTags('We talked budget.', model: AppConstants.openAiTextModel, keys: const ProviderKeys(openai: 'sk-t'), withGist: true);
        expect(sent(), endsWith(TagService.gistInstruction));
        await svc.generateTags(_zh, model: AppConstants.openAiTextModel, keys: const ProviderKeys(openai: 'sk-t'));
        expect(sent(), isNot(contains('mainly in')), reason: 'no gist asked, no hint');

        expect(LibraryAsk.gistPrompt(_zh), endsWith('The transcript is mainly in Chinese; write the gist in that language.'));
        expect(LibraryAsk.gistPrompt('We talked budget.'), endsWith('Reply with only that sentence.'));
      });
    });
  });

  group('gist length', () {
    test('the prompt asks for 45 characters, about 22 CJK', () {
      expect(kGistStyle, contains('at most 45 characters (about 22 Chinese, Japanese or Korean characters)'));
    });

    // QA-113 r3: no more hard cut at one Home line ("… set the Q3 budget for
    // ads and"). The whole sentence stays up to a 120-wide safety cap; Home
    // ellipsizes at one line and the recording page shows up to 3.
    test('cleanGist keeps the whole sentence; past the cap: sentence end, else clause, else a word and "…"', () {
      expect(kGistMaxWidth, 120);
      for (final whole in [
        'Megan and Mike set the Q3 budget for ads and events',
        'Mike books the dentist for Tuesday at nine, then Jake drives.',
        '会议决定把测试版发布推迟到五月十二日，因为质量保证需要一整周的时间，同时增加预算',
      ]) {
        expect(LibraryAsk.cleanGist(whole), whole, reason: 'under the cap: untouched');
      }
      expect(
          LibraryAsk.cleanGist('Sarah moves the beta launch to March because QA needs a full week. '
              'Jake will tell the sales team and update the roadmap tomorrow.'),
          'Sarah moves the beta launch to March because QA needs a full week.');
      expect(
          LibraryAsk.cleanGist('Sarah moves the beta launch to March because QA needs a full week, '
              'and Jake will tell the sales team and update the roadmap today'),
          'Sarah moves the beta launch to March because QA needs a full week');
      for (final none in [
        'Sarah moves the beta launch to March because QA needs a full week and Jake will tell the sales team and update the public roadmap',
        'Yes, Sarah moves the beta launch to March because QA needs a full week and Jake will tell the sales team and update the roadmap',
        'Gemini 3.5 costs \$12,000 a year and Sarah moves the beta launch to March because QA needs a full week and Jake tells the sales team',
      ]) {
        final g = LibraryAsk.cleanGist(none)!;
        expect(g, endsWith('…'), reason: 'no boundary past a third of the cap ("Yes," and "3.5" / "12,000" are not)');
        expect(LibraryAsk.gistWidth(g), lessThanOrEqualTo(kGistMaxWidth));
        final kept = g.substring(0, g.length - 1);
        expect(none, startsWith('$kept '), reason: 'cut at a word boundary: "$g"');
      }
      expect(
          LibraryAsk.cleanGist('会议决定把测试版发布推迟到五月十二日并增加预算。因为质量保证需要一整周的时间同时市场部要更新所有宣传材料并通知合作伙伴还要重新安排发布会'),
          '会议决定把测试版发布推迟到五月十二日并增加预算。');
      const zhNone = '会议决定把测试版发布推迟到五月十二日因为质量保证需要一整周的时间同时市场部要更新所有宣传材料并通知合作伙伴还要重新安排发布会场地和时间';
      final z = LibraryAsk.cleanGist(zhNone)!;
      expect(z, '${zhNone.substring(0, 59)}…', reason: 'CJK: any character, 59 × 2 + "…" = 119');
      expect(LibraryAsk.cleanGist('“Ann gets the budget approved”'), 'Ann gets the budget approved');
      expect(LibraryAsk.gistWidth('三万美元 ok'), 11);
    });

    for (final (name, raw) in [
      ('English', 'Daniel and Sarah agree to move the beta launch to March and hire two designers'),
      ('Chinese', '会议决定把测试版发布推迟到五月十二日，因为质量保证需要一整周的时间，同时增加预算'),
    ]) {
      testWidgets('a long $name gist stays one Home row line on a 384 dp phone at font 1.0 (ellipsized)', (tester) async {
        await loadAppFonts();
        final gist = LibraryAsk.cleanGist(raw)!;
        expect(gist, raw, reason: 'saved whole');
        try {
          final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: (db) => db.saveGist('t-r1', gist));
          tester.view.physicalSize = Size(384 * kDpr, 2402);
          await h.settle(800);
          final p = tester.renderObject<RenderParagraph>(find.descendant(of: find.text(gist).first, matching: find.byType(RichText)));
          expect(p.size.width, lessThanOrEqualTo(344.5));
          expect(p.maxLines, 1);
          expect(p.overflow, TextOverflow.ellipsis);
          expect(p.didExceedMaxLines, isTrue, reason: 'longer than a line: Home shows "…"');
        } finally {
          await ScreenHarness.finish(tester);
        }
      });
    }
  });

  group('silent recordings are not askable', () {
    setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

    Recording rec(String id, {required DateTime at}) => Recording(
          id: id,
          title: id,
          folder: 'Default',
          audioFilePath: '/$id.m4a',
          durationMs: 1000,
          fileSize: 1,
          isTranscribed: true,
          createdAt: at,
          jobStatus: JobStatus.idle,
        );

    test('Just “…” skips a recording whose transcript has no words', () {
      final silent = rec('silent', at: DateTime(2026, 11, 13));
      final talk = rec('talk', at: DateTime(2026, 11, 1));
      expect(askHoloTarget(const [], [silent, talk], readable: {'talk'})?.id, 'talk');
      expect(askHoloTarget(const [], [silent], readable: const {}), isNull);
      expect(askHoloTarget(const [], [silent, talk])?.id, 'silent', reason: 'still loading: isTranscribed decides');
    });

    test('the Ask scope, its count and the index leave it out', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      for (final (id, text) in [('talk', 'The budget is tight.'), ('silent', '   ')]) {
        await db.insertRecording(RecordingsCompanion.insert(id: id, title: id, audioFilePath: '/$id.m4a', isTranscribed: const Value(true)));
        await db.insertTranscript(TranscriptsCompanion.insert(id: 't$id', recordingId: id, fullText: text));
      }
      final scoped = await resolveLibraryScope(db, const LibraryScope.all());
      expect(scoped.map((s) => s.recording.id), ['talk']);
      final index = await LibraryAsk.buildIndex(db, scoped, 'budget');
      expect(index.map((e) => e.recording.id), ['talk']);
      expect(await db.watchRecordingIdsWithText().first, {'talk'});
    });
  });

  test('citations removed before Chinese or ASCII punctuation leave no space', () {
    expect(CitationParser.strip('预算是3万美元 [#4]。'), '预算是3万美元。');
    expect(CitationParser.strip('好的 [#2]，然后 [#3]！'), '好的，然后！');
    expect(CitationParser.strip('問題ない [#1]？ 「はい [#2]」'), '問題ない？ 「はい」');
    expect(CitationParser.strip('It is tight [#1]. Ask Ben [#2]!'), 'It is tight. Ask Ben!');
  });

  testWidgets('a deleted source marker says so to screen readers and does nothing', (tester) async {
    var taps = 0;
    await tester.pumpWidget(c3App(
      CitationMarker(source: const CitedLine.deleted(number: 1, recordingId: 'gone'), onTap: () => taps++),
    ));
    expect(find.bySemanticsLabel('Source 1: recording deleted'), findsOneWidget);
    await tester.tap(find.byType(CitationMarker));
    expect(taps, 0);
  });

}
