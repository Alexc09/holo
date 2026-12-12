// From holo v2's v2_tag_fallback_test (the Re-tag all half; Suggest tags on
// the recording page is tested elsewhere): with the phone's tag model (LFM2.5) picked
// but not downloaded, Re-tag all follows auto-tag: in Both as On this
// phone it says "Download the tags model first" and sends nothing (it used
// to run on the cloud tag model in Both, quietly). Downloaded, it re-tags
// on the phone with no consent and logs Free rows. Fake network.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final ai = PhoneAi.use();
  const cloud = AppConstants.openAiTextModel;

  Future<(RetagState, AppDatabase)> retag(String place, {bool consent = true}) async {
    mockStorage(prefs: {
      PrefKeys.dataUseConsent: consent,
      PrefKeys.aiPlace: place,
      PrefKeys.defaultTagModel: AppConstants.tagModelLocal,
      PrefKeys.cloudTagModel: cloud,
      PrefKeys.configuredTags: ['travel'],
      PrefKeys.allowAiSuggestedTags: false,
    }, keys: {'openai_api_key': 'sk-test'});
    http.reset((_) => FakeReply(200,
        body: jsonEncode({
          'choices': [
            {
              'message': {'content': '["travel"]'},
            },
          ],
          'usage': {'prompt_tokens': 100, 'completion_tokens': 5},
        })));
    final db = memoryDb();
    final c = dbContainer(db);
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    await db.insertRecording(RecordingsCompanion.insert(id: 'r', title: 'r', audioFilePath: '/r.m4a'));
    await db.insertTranscript(TranscriptsCompanion.insert(id: 'tr', recordingId: 'r', fullText: 'We booked the train.'));
    await c.read(settingsProvider.future);
    await c.read(retagProvider.notifier).startRetag();
    return (c.read(retagProvider), db);
  }

  test('Re-tag all in Both without LFM2.5: says to download it, nothing goes to the cloud tag model', () async {
    final (s, _) = await retag('both');
    expect(s.error, LocalLlmException.notDownloadedMessage);
    expect(http.requests, isEmpty, reason: 'never a quiet cloud run instead (LESSONS rules 3 and 6)');
  });

  test('Re-tag all on this phone only without LFM2.5: refused, nothing sent', () async {
    final (s, _) = await retag('phone');
    expect(s.error, LocalLlmException.notDownloadedMessage);
    expect(http.requests, isEmpty);
  });

  test('Re-tag all on this phone with LFM2.5, no consent: tagged on the phone, Free, nothing sent', () async {
    ai.ready(tagsPackIds);
    final llm = ai.llmAnswers('{"tags": ["travel"], "gist": "Booking a train."}');
    final (s, db) = await retag('phone', consent: false);
    expect(s.error, isNull);
    expect(s.completed, 1);
    expect(llm.prompts, hasLength(1));
    expect(http.requests, isEmpty);
    expect([for (final t in await db.getTagsForRecording('r')) t.tag], ['travel']);
    final row = (await db.watchUsageLogsForRecording('r').first).single;
    expect(row.model, AppConstants.tagModelLocal);
    expect(row.costUsd, 0);
    // A local run numbers the recording being tagged (QA2 bug 2).
    expect(ai.service.texts, contains('Re-tagging recordings… 1 of 1'));
  });

  test('a phone failure is shown in its own words', () {
    expect(tagFailureText(const LocalLlmException(LocalLlmException.failedMessage), AppConstants.tagModelLocal),
        LocalLlmException.failedMessage);
  });

  test('Re-tag all\'s time on the phone in words (the seconds: local_tag_jobs_test)', () {
    expect(localRetagDuration(30), 'about 30 seconds');
    expect(localRetagDuration(60), 'about 1 minute');
    expect(localRetagDuration(270), 'about 5 minutes');
    expect(localRetagDuration(3600), 'about 1 hour');
    expect(localRetagDuration(4500), 'about 1 hour 15 minutes');
  });
}
