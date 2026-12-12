// From holo v2's phone_only_privacy_test (the job and settings halves; the
// screen half is in the phone_ai_home tests): Where AI runs = On this phone means
// nothing leaves the phone. Where AI runs decides, not the speech and tag
// picks: a restored settings file's cloud picks move back to the phone (and
// a cloud phone's file with phone picks moves them to the cloud), and
// Prepare older recordings runs the phone's model. The transcription-job
// half (a cloud job or Retry refused, summaries never start) is in
// phone_jobs_test.dart. Settings that belong to one phone stay out of the
// file.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/backup/services/settings_transfer.dart';
import 'package:holo/features/chat/providers/gist_backfill_provider.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/local_ai/services/local_ai.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';

const _local = AppConstants.transcriptionModelLocal;
const _gemini = AppConstants.transcriptionModelGemini;
const _cloudTag = AppConstants.defaultTagModel;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final ai = PhoneAi.use();
  setUp(http.reset);

  group('Where AI runs decides, not the picks', () {
    test('On this phone with cloud picks: transcripts and tags still run on the phone', () async {
      mockStorage(prefs: {
        PrefKeys.aiPlace: 'phone',
        PrefKeys.defaultTranscriptionModel: _gemini,
        PrefKeys.defaultTagModel: _cloudTag,
        PrefKeys.dataUseConsent: true,
      });
      expect(await transcribesOnPhone(), isTrue);
      expect(await resolveTagModel(_cloudTag), AppConstants.tagModelQwen);
      expect(await cloudAiOff(), isTrue);
    });

    test('Both and In the cloud: the picks decide as before', () async {
      mockStorage(prefs: {
        PrefKeys.aiPlace: 'cloud',
        PrefKeys.defaultTranscriptionModel: _gemini,
        PrefKeys.defaultTagModel: _cloudTag,
      });
      expect(await transcribesOnPhone(), isFalse);
      expect(await resolveTagModel(_cloudTag), _cloudTag);
      expect(await cloudAiOff(), isFalse);
      mockStorage(prefs: {PrefKeys.aiPlace: 'both', PrefKeys.defaultTagModel: _cloudTag});
      expect(await resolveTagModel(_cloudTag), _cloudTag);
      expect(await cloudAiOff(), isFalse);
    });

    test('a restored settings file with cloud picks: the phone picks come back, the cloud ones are kept for later',
        () async {
      mockStorage(prefs: {
        PrefKeys.aiPlace: 'phone',
        PrefKeys.defaultTranscriptionModel: _local,
        PrefKeys.defaultTagModel: AppConstants.tagModelLocal,
      });
      await SettingsTransfer().applySettingsMap({
        'default_transcription_model': _gemini,
        'default_tag_model': _cloudTag,
        'voice_provider': 'gemini',
      });
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefKeys.aiPlace), 'phone', reason: 'a restore never moves Where AI runs');
      expect(prefs.getString(PrefKeys.defaultTranscriptionModel), _local);
      expect(prefs.getString(PrefKeys.defaultTagModel), AppConstants.tagModelQwen);
      expect(prefs.getString(PrefKeys.voiceProvider), 'local');
      expect(prefs.getString(PrefKeys.cloudTranscriptionModel), _gemini);
      expect(prefs.getString(PrefKeys.cloudTagModel), _cloudTag);
    });

    test('In the cloud, a restored file with phone picks moves them to the cloud', () async {
      mockStorage(prefs: {PrefKeys.aiPlace: 'cloud', PrefKeys.defaultTranscriptionModel: _gemini});
      await SettingsTransfer().applySettingsMap({
        'default_transcription_model': _local,
        'default_tag_model': AppConstants.tagModelLocal,
      });
      final prefs = await SharedPreferences.getInstance();
      expect(isLocalTranscriptionModel(prefs.getString(PrefKeys.defaultTranscriptionModel)), isFalse);
      expect(prefs.getString(PrefKeys.defaultTagModel), isNot(AppConstants.tagModelLocal));
    });

    test('a phone that can\'t run phone AI: a file with phone picks lands on cloud models', () async {
      PhoneAiSupport.instance = const PhoneAiSupport();
      mockStorage(prefs: {PrefKeys.defaultTranscriptionModel: _gemini});
      await SettingsTransfer().applySettingsMap({
        'default_transcription_model': _local,
        'default_tag_model': AppConstants.tagModelLocal,
      });
      final prefs = await SharedPreferences.getInstance();
      expect(isLocalTranscriptionModel(prefs.getString(PrefKeys.defaultTranscriptionModel)), isFalse);
      expect(isLocalTagModel(prefs.getString(PrefKeys.defaultTagModel)), isFalse);
    });
  });

  test('the settings file never carries this phone\'s own AI settings', () async {
    mockStorage(prefs: {
      PrefKeys.aiPlace: 'both',
      PrefKeys.localAiSettings: '{"threads": 2}',
      PrefKeys.localUseMobileData: true,
      PrefKeys.localRecordingNotes: '{"r": ["littleSpeech"]}',
      PrefKeys.transcriptionRetryModels: '{"r": "$_gemini"}',
    });
    final map = await SettingsTransfer().buildSettingsMap();
    final text = jsonEncode(map);
    for (final key in [
      PrefKeys.aiPlace,
      PrefKeys.localAiSettings,
      PrefKeys.localUseMobileData,
      PrefKeys.localRecordingNotes,
      PrefKeys.transcriptionRetryModels,
      PrefKeys.localModelDownloads,
      PrefKeys.localGpuCheck,
    ]) {
      expect(map.containsKey(key), isFalse, reason: key);
    }
    expect(text, isNot(contains('littleSpeech')));
  });

  test('Prepare older recordings on this phone with a cloud tag pick: the phone\'s model, nothing sent', () async {
    mockStorage(prefs: {PrefKeys.aiPlace: 'phone', PrefKeys.defaultTagModel: _cloudTag},
        keys: {'gemini_api_key': 'AIza-test-key-0123456789012345678901'});
    ai.ready(tagsPackIds);
    // Qwen gets the trained tags + gist request (R8); only the gist is kept.
    final llm = ai.llmAnswers('{"tags": ["budget"], "gist": "Planning the team budget."}');
    final db = memoryDb();
    final c = dbContainer(db);
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    await db.insertRecording(RecordingsCompanion.insert(id: 'r1', title: 'Budget sync', audioFilePath: '/r.m4a'));
    await db.insertTranscript(TranscriptsCompanion.insert(id: 't1', recordingId: 'r1', fullText: 'We need a budget.'));

    final info = await c.read(gistBackfillInfoProvider.future);
    expect(info.model, AppConstants.tagModelQwen);
    expect(info.cost, 0);
    await c.read(gistBackfillProvider.notifier).start();
    final s = c.read(gistBackfillProvider);
    expect(s.total, 1);
    expect(s.completed, 1);
    expect(llm.prompts, hasLength(1));
    expect(http.requests, isEmpty);
    expect((await db.getTranscriptForRecording('r1'))!.gist, 'Planning the team budget.');
  });

  test('Prepare older recordings on this phone without the tags model: says to download it, nothing sent', () async {
    mockStorage(prefs: {PrefKeys.aiPlace: 'phone'});
    final db = memoryDb();
    final c = dbContainer(db);
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    await c.read(gistBackfillProvider.notifier).start();
    expect(c.read(gistBackfillProvider).error, 'Download the tags model first, in Settings › Local inference.');
    expect(http.requests, isEmpty);
  });
}
