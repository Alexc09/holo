// Settings › Models & defaults › Summary language (1.1.3, user-approved):
// summaries and gists in one picked language; "Same as the recording" (the
// default) keeps the same-language rule and the script hint. Chat and Ask
// across recordings are untouched; tags are untouched.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/summary_language.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/screens/models_page.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/harness.dart' show installChannelMocks;
import 't1_fake_http.dart';

const _zh = 'Megan：我们决定把发布推迟到五月十二日，因为质量保证需要一整周。Jake：预算是三万美元。';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final http = FakeHttp();
  setUpAll(() => HttpOverrides.global = http);

  group('prompts', () {
    test('the stored value maps to a prompt language; anything else is "Same as the recording"', () {
      expect(summaryLanguageForPrompt(''), isNull);
      expect(summaryLanguageForPrompt(null), isNull);
      expect(summaryLanguageForPrompt('Klingon'), isNull);
      expect(summaryLanguageForPrompt('English'), 'English');
      expect(summaryLanguageForPrompt('Chinese (Simplified)'), 'Simplified Chinese');
      // Removed in 1.1.3 (user): a stored or imported value falls back.
      expect(summaryLanguageForPrompt('Chinese (Traditional)'), isNull);
      expect(summaryLanguageLabel('Chinese (Traditional)'), kSameAsRecording);
      expect(kSummaryLanguages, isNot(contains('Chinese (Traditional)')));
      expect(summaryLanguageLabel(''), kSameAsRecording);
      expect(summaryLanguageLabel('Japanese'), 'Japanese');
      expect(kSummaryLanguages, hasLength(18));
    });

    test('the default path is unchanged: same-language rule last, then the script hint', () {
      expect(SummaryPromptBuilder.contractFor(null), SummaryPromptBuilder.outputContract);
      final zh = SummaryPromptBuilder.build(template: 'Summarize.', transcript: _zh, speakers: const ['Megan']);
      expect(zh, endsWith('${SummaryPromptBuilder.outputContract}\n'
          'The transcript is mainly in Chinese; write every value in that language.'));
    });

    test('a picked language replaces the same-language rule and the hint, and stays last', () {
      final p = SummaryPromptBuilder.build(template: 'Summarize.', transcript: _zh, speakers: const ['Megan'], language: 'English');
      expect(p, endsWith('Only the key names are fixed: keep them exactly as shown, in English. Write every value (the '
          'overview, the points, the decisions, the action items\' text and the gist) in English.'));
      expect(p, isNot(contains('same language as the transcript')));
      expect(p, isNot(contains('mainly in')));
      expect(p, contains('"gist": "<one sentence>"}'), reason: 'same shape');
      final zhPick = SummaryPromptBuilder.build(
          template: 'Summarize.', transcript: 'We moved the launch.', speakers: const [], language: summaryLanguageForPrompt('Chinese (Simplified)'));
      expect(zhPick, endsWith('and the gist) in Simplified Chinese.'));
    });

    test('the gist follows it: tag call and Prepare older; no pick keeps the old wording', () async {
      http.handler = (_) => FakeReply.json(200, {
            'choices': [
              {'message': {'content': '{"tags": ["budget"], "gist": "Megan delays the launch to May 12"}'}}
            ],
            'usage': {'prompt_tokens': 50, 'completion_tokens': 9},
          });
      final svc = TagService(chatService: ChatService());
      String sent() => ((http.requests.last.json['messages'] as List).last as Map)['content'] as String;
      await svc.generateTags(_zh,
          model: AppConstants.openAiTextModel, keys: const ProviderKeys(openai: 'sk-t'), withGist: true, gistLanguage: 'English');
      expect(sent(), endsWith(TagService.gistInstructionIn('English')));
      expect(sent(), contains('Write it in English.'));
      expect(sent(), isNot(contains('mainly in')));
      expect(sent(), isNot(contains('same language as the text above')));
      await svc.generateTags(_zh, model: AppConstants.openAiTextModel, keys: const ProviderKeys(openai: 'sk-t'), withGist: true);
      expect(sent(), contains(TagService.gistInstruction));
      expect(sent(), endsWith('The transcript is mainly in Chinese; write the gist in that language.'));

      final picked = LibraryAsk.gistPrompt(_zh, language: 'English');
      expect(picked, endsWith('Write it in English. Reply with only that sentence.'));
      expect(picked, isNot(contains('mainly in')));
      expect(LibraryAsk.gistPrompt(_zh), endsWith('write the gist in that language.'));
    });

    test('chat and Ask across recordings are not affected', () {
      const rule = 'Answer in the language of the user\'s question';
      final chat = ChatService.systemPrompt('[#1 0:00] Megan: 你好。', citations: true);
      final across = LibraryAsk.systemPrompt('T', today: DateTime(2026, 11, 13), scopeLabel: 'All recordings');
      for (final p in [chat, across]) {
        expect(p, contains(rule));
        expect(p, isNot(contains('Write every value')));
      }
    });
  });

  group('the setting', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({'data_use_consent': true});
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-t1'});
      KeyHealth.resetForTest();
      http.requests.clear();
    });

    test('persists, reloads, and survives export / import (and so backup, which carries the same map)', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect((await c.read(settingsProvider.future)).summaryLanguage, '', reason: 'default: same as the recording');
      await c.read(settingsProvider.notifier).setSummaryLanguage('Japanese');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.summaryLanguage), 'Japanese');
      final c2 = ProviderContainer();
      addTearDown(c2.dispose);
      expect((await c2.read(settingsProvider.future)).summaryLanguage, 'Japanese');

      final service = BackupService();
      final map = await service.buildSettingsMap();
      expect(map['summary_language'], 'Japanese');
      final json = jsonDecode(jsonEncode(map)) as Map<String, dynamic>;
      SharedPreferences.setMockInitialValues({});
      expect((await service.buildSettingsMap())['summary_language'], '', reason: 'fresh install exports the default');
      await service.applySettingsMap(json);
      expect((await SharedPreferences.getInstance()).getString(PrefKeys.summaryLanguage), 'Japanese');
    });

    test('a summary run sends the picked language', () async {
      SharedPreferences.setMockInitialValues({'data_use_consent': true, PrefKeys.summaryLanguage: 'English'});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final c = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
      addTearDown(() async {
        c.dispose();
        await db.close();
      });
      await db.insertRecording(RecordingsCompanion.insert(id: 'r1', title: 'Launch', audioFilePath: '/r.m4a'));
      await db.insertTranscript(TranscriptsCompanion.insert(id: 't1', recordingId: 'r1', fullText: _zh));
      await db.insertSegments([
        TranscriptSegmentsCompanion.insert(
            transcriptId: 't1', speakerId: 'A', speakerLabel: 'Megan', startMs: 0, endMs: 4000, segmentText: _zh, orderIndex: 0),
      ]);
      http.handler = (_) => FakeReply(200,
          body: jsonEncode({
            'choices': [
              {'message': {'content': jsonEncode({'overview': 'Launch moves to May 12.', 'gist': 'Megan moves the launch to May 12'})}}
            ],
            'usage': {'prompt_tokens': 500, 'completion_tokens': 80},
          }));
      await c.read(settingsProvider.future);
      await c.read(backgroundSummaryProvider.notifier).startSummary('r1', modelId: AppConstants.openAiTextModel);
      await c.read(backgroundSummaryProvider)['r1']!.future;
      final sent = (http.requests.single.json['messages'] as List).cast<Map>().last['content'] as String;
      expect(sent, endsWith(SummaryPromptBuilder.pickedLanguageRule('English')));
      expect((await db.getTranscriptForRecording('r1'))!.gist, 'Megan moves the launch to May 12');
    });
  });

  testWidgets('Models & defaults: "Summary language" under the summary model; the tray picks and saves', (tester) async {
    SharedPreferences.setMockInitialValues({PrefKeys.dataUseConsent: true});
    FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-t1'});
    KeyHealth.resetForTest();
    installChannelMocks();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final c = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    await tester.runAsync(() => c.read(settingsProvider.future));
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(theme: AppTheme.fromMode(HoloThemeId.light), home: const ModelsPage()),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    expect(find.text('Summary language'), findsOneWidget);
    expect(find.text(kSameAsRecording), findsOneWidget);
    final summaries = tester.getTopLeft(find.byWidgetPredicate((w) => w is RichSelect<AIModel> && w.semanticLabel == 'Summaries model'));
    final chat = tester.getTopLeft(find.byWidgetPredicate((w) => w is RichSelect<AIModel> && w.semanticLabel == 'Chat model'));
    final row = tester.getTopLeft(find.byKey(const ValueKey('summary-language')));
    expect(row.dy, greaterThan(summaries.dy));
    expect(row.dy, lessThan(chat.dy), reason: 'right after the summary model');

    await tester.tap(find.byKey(const ValueKey('summary-language')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Chinese (Simplified)'), findsOneWidget);
    expect(find.text('Chinese (Traditional)'), findsNothing);
    await tester.ensureVisible(find.text('English').last);
    await tester.tap(find.text('English').last);
    await settle();
    expect((await tester.runAsync(SharedPreferences.getInstance))!.getString(PrefKeys.summaryLanguage), 'English');
    expect(c.read(settingsProvider).requireValue.summaryLanguage, 'English');
    expect(tester.widget<RichSelect<String>>(find.byKey(const ValueKey('summary-language'))).value, 'English');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    c.dispose();
    await tester.runAsync(db.close);
  });

  // 1.1.3: Chinese (Traditional) was removed from the menu. A phone that
  // saved it (or a backup / settings file that carries it) shows and uses
  // "Same as the recording": no crash, no blank field.
  testWidgets('a stored "Chinese (Traditional)" shows "Same as the recording"', (tester) async {
    SharedPreferences.setMockInitialValues({PrefKeys.dataUseConsent: true, PrefKeys.summaryLanguage: 'Chinese (Traditional)'});
    FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-t1'});
    KeyHealth.resetForTest();
    installChannelMocks();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final c = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    await tester.runAsync(() => c.read(settingsProvider.future));
    expect(summaryLanguageForPrompt(c.read(settingsProvider).requireValue.summaryLanguage), isNull);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(theme: AppTheme.fromMode(HoloThemeId.light), home: const ModelsPage()),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
    expect(tester.widget<RichSelect<String>>(find.byKey(const ValueKey('summary-language'))).value, '');
    expect(find.text(kSameAsRecording), findsOneWidget);
    expect(find.text('Chinese (Traditional)'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    c.dispose();
    await tester.runAsync(db.close);
  });
}
