// Prepare older recordings on the local model (plan R8): the fine-tuned Qwen
// gets the trained whole tags + gist request (the lock fixture's training
// rows, byte for byte), long recordings only their first-3,000 excerpt as one
// request, and only the gist is saved (never its tags). LFM2.5 keeps the
// gist-only request. No model runs (a fake native side).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/local_llm_channel.dart' show localExcerpt, localTokenEstimate;
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/providers/gist_backfill_provider.dart';
import 'package:holo/features/chat/services/library_ask.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';

const _retrain = 'Phone prompts must match the fine-tune\'s training data; changing them needs a retrain.';

/// The stored Settings › Language for AI notes value for a prompt language.
String _stored(String language) => language == 'Simplified Chinese' ? 'Chinese (Simplified)' : language;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final ai = PhoneAi.use();
  setUp(http.reset);

  Future<AppDatabase> oneRecording(String text) async {
    final db = memoryDb();
    await db.insertRecording(RecordingsCompanion.insert(id: 'r1', title: 'Team sync', audioFilePath: '/r.m4a'));
    await db.insertTranscript(TranscriptsCompanion.insert(id: 't1', recordingId: 'r1', fullText: text));
    return db;
  }

  Future<void> backfill(AppDatabase db) async {
    final c = dbContainer(db);
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    await c.read(gistBackfillProvider.notifier).start();
  }

  group('Qwen: the trained whole tags + gist request', () {
    final fixture = jsonDecode(File('test/fixtures/phone_prompt_lock.json').readAsStringSync()) as Map<String, dynamic>;
    final cases = [
      for (final c in fixture['cases'] as List)
        if ((c as Map<String, dynamic>)['kind'] == 'whole' && c['summary'] == null && c['with_gist'] == true) c,
    ];

    test('the fixture has gist-on transcript cases', () => expect(cases, hasLength(greaterThanOrEqualTo(10))));

    for (final c in cases) {
      final row = c['row'] as Map<String, dynamic>;
      test('${c['combo']} (${row['slice']} ${row['id']})', () async {
        final language = c['language'] as String?;
        mockStorage(prefs: {
          PrefKeys.aiPlace: 'phone',
          PrefKeys.defaultTagModel: AppConstants.tagModelQwen,
          PrefKeys.configuredTags: (c['allowed_tags'] as List).cast<String>(),
          PrefKeys.allowAiSuggestedTags: c['allow_new'] as bool,
          if (language != null) PrefKeys.summaryLanguage: _stored(language),
        });
        ai.ready(tagsPackIds);
        final llm = ai.llmAnswers('{"tags": ["budget"], "gist": "Daniel plans the team budget."}');
        final db = await oneRecording(c['text'] as String);
        await backfill(db);
        expect(llm.prompts, [c['user']], reason: _retrain);
      });
    }

    test('only the gist is saved, never the tags', () async {
      mockStorage(prefs: {PrefKeys.aiPlace: 'phone', PrefKeys.defaultTagModel: AppConstants.tagModelQwen});
      ai.ready(tagsPackIds);
      ai.llmAnswers('{"tags": ["budget", "hiring"], "gist": "Daniel plans the team budget."}');
      final db = await oneRecording('Daniel: We need a budget for the new hires.');
      final c = dbContainer(db);
      addTearDown(() async {
        c.dispose();
        await db.close();
      });
      await c.read(gistBackfillProvider.notifier).start();
      expect(c.read(gistBackfillProvider).completed, 1);
      expect((await db.getTranscriptForRecording('r1'))!.gist, 'Daniel plans the team budget.');
      expect(await db.getTagsForRecording('r1'), isEmpty);
      expect(http.requests, isEmpty);
    });

    test('a long recording: one request with only its first-3,000 excerpt', () async {
      mockStorage(prefs: {PrefKeys.aiPlace: 'phone', PrefKeys.defaultTagModel: AppConstants.tagModelQwen});
      ai.ready(tagsPackIds);
      final llm = ai.llmAnswers('{"tags": [], "gist": "Sarah walks through the launch."}');
      final long = [for (var i = 0; i < 1500; i++) 'Sarah: Line $i of the launch plan, with the dates and owners.'].join('\n');
      expect(localTokenEstimate(long), greaterThan(3000 * 4));
      final db = await oneRecording(long);
      await backfill(db);
      expect(llm.prompts, hasLength(1));
      final excerpt = localExcerpt(long);
      expect(llm.prompts.single, contains(excerpt));
      expect(llm.prompts.single, isNot(contains('Line ${excerpt.split('\n').length} of the launch plan')));
    });
  });

  test('LFM2.5: the gist-only request, as before', () async {
    mockStorage(prefs: {
      PrefKeys.aiPlace: 'phone',
      PrefKeys.defaultTagModel: AppConstants.tagModelLocal,
      PrefKeys.summaryLanguage: 'Spanish',
    });
    ai.ready(tagsPackIds);
    final llm = ai.llmAnswers('Daniel planea el presupuesto.');
    const text = 'Daniel: Necesitamos un presupuesto para el equipo.';
    final db = await oneRecording(text);
    await backfill(db);
    expect(llm.prompts, [LibraryAsk.localGistPrompt(localExcerpt(text), language: 'Spanish')]);
    expect(llm.prompts.single, endsWith('Write the gist in Spanish.'));
  });

  // QA4 1.1.9: LFM2.5 wrote 22-character Chinese gists for English
  // transcripts: the cloud request's length note names Chinese, Japanese and
  // Korean, and its language rule was "the same language as the transcript".
  test('LFM2.5, Same as the recording: an English transcript asks for English by name, no Chinese', () async {
    mockStorage(prefs: {PrefKeys.aiPlace: 'phone', PrefKeys.defaultTagModel: AppConstants.tagModelLocal});
    ai.ready(tagsPackIds);
    final llm = ai.llmAnswers('Spring launch moves to April 24');
    const text = 'Sarah: Hi Mike, thanks for joining. So the launch date moves to April 24.\n'
        'Mike: Then we need to set the ad budget for the spring campaign this week.\n'
        'Sarah: What do you think about the timeline? We have to tell the team when it is ready.';
    final db = await oneRecording(text);
    await backfill(db);
    final prompt = llm.prompts.single;
    expect(prompt, endsWith('Write the gist in English.'));
    expect(prompt, isNot(contains('Chinese')));
    expect(prompt, isNot(contains('same language as the transcript')));
    expect(prompt, isNot(LibraryAsk.gistPrompt(localExcerpt(text))), reason: 'not the cloud request');
    expect((await db.getTranscriptForRecording('r1'))!.gist, 'Spring launch moves to April 24');
  });

  test('LFM2.5: a Chinese transcript asks for Chinese and keeps the Chinese length note', () {
    final p = LibraryAsk.localGistPrompt('我们今天讨论一下预算的问题，然后决定发布日期，市场部下周给出方案。');
    expect(p, endsWith('Write the gist in Chinese.'));
    expect(p, contains('(about 22 Chinese, Japanese or Korean characters)'));
  });

  // QA4 1.1.9 bug 5: the card said "0 of 3 done" until the end, because the
  // count moved once per batch of 5 and the phone runs one at a time.
  test('the count moves after every recording', () async {
    mockStorage(prefs: {PrefKeys.aiPlace: 'phone', PrefKeys.defaultTagModel: AppConstants.tagModelLocal});
    ai.ready(tagsPackIds);
    ai.llmAnswers('Daniel plans the budget');
    final db = memoryDb();
    for (var i = 1; i <= 3; i++) {
      await db.insertRecording(RecordingsCompanion.insert(id: 'r$i', title: 'Sync $i', audioFilePath: '/r$i.m4a'));
      await db.insertTranscript(
          TranscriptsCompanion.insert(id: 't$i', recordingId: 'r$i', fullText: 'Daniel: We need a budget, part $i.'));
    }
    final c = dbContainer(db);
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    final seen = <int>[];
    c.listen(gistBackfillProvider, (_, s) {
      if (s.isRunning) seen.add(s.completed);
    });
    await c.read(gistBackfillProvider.notifier).start();
    expect(seen, [0, 1, 2, 3]);
    expect(c.read(gistBackfillProvider).completed, 3);
  });
}
