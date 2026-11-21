// From holo v2's v2_qa_lane_release_test: a phone transcription lets go of
// the phone's job lane (LocalAiLane) once its transcript is saved and any
// phone tags are done. Cloud tags and the auto-summary then wait for the
// network outside the lane, so the next phone job never waits behind them,
// and the background work (the foreground service) stays up until they
// finish. Also: an import whose length is still 0 gets the language check
// over the transcript's own length. Fake engine and fake network.
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_pipeline.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/providers/local_notes.dart';
import 'package:holo/features/local_ai/services/local_ai_lane.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final ai = PhoneAi.use();

  /// A container whose phone transcriptions return [text]; one recording
  /// 'r' of [durationMs]. Both, the phone's speech models downloaded, an
  /// OpenAI tag model with its key.
  Future<(ProviderContainer, AppDatabase)> setUpRun(String text, int durationMs) async {
    mockStorage(prefs: {
      PrefKeys.dataUseConsent: true,
      PrefKeys.aiPlace: 'both',
      PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal,
      PrefKeys.defaultTagModel: AppConstants.openAiTextModel,
      PrefKeys.autoTag: true,
      PrefKeys.configuredTags: ['travel'],
      PrefKeys.allowAiSuggestedTags: false,
    }, keys: {'openai_api_key': 'sk-qa'});
    http.reset();
    ai.ready(speechPackIds);
    ai.engine = FakeSpeechEngine([AsrSeg(start: 0, end: 21, text: text)]);
    final db = memoryDb();
    final c = dbContainer(db, ai.overrides);
    addTearDown(() async {
      await pumpEventQueue();
      c.dispose();
      await db.close();
    });
    c.listen(recordingsProvider, (_, _) {});
    await db.insertRecording(RecordingsCompanion.insert(
      id: 'r',
      title: 'Trip',
      audioFilePath: '/nowhere/r.m4a',
      durationMs: Value(durationMs),
      fileSize: const Value(2048),
    ));
    return (c, db);
  }

  Future<void> until(FutureOr<bool> Function() done) async {
    for (var i = 0; i < 300 && !await done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('cloud tags after a phone transcription run outside the phone lane', () async {
    final (c, db) = await setUpRun('We booked the train to Boston for Friday morning.', 5000);
    final tagReply = Completer<void>();
    http.handler = (r) async {
      if (r.uri.path != '/v1/chat/completions') return FakeReply.json(404, {'error': 'unexpected ${r.uri}'});
      await tagReply.future;
      return FakeReply(200,
          body: jsonEncode({
            'choices': [
              {
                'message': {'content': '["travel"]'},
              },
            ],
            'usage': {'prompt_tokens': 100, 'completion_tokens': 5},
          }));
    };

    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('r');
    await m.getTask('r')!.future;
    await until(() => http.requests.any((r) => r.uri.path == '/v1/chat/completions'));
    expect(http.requests.where((r) => r.uri.path == '/v1/chat/completions'), hasLength(1));

    // The cloud tag request hangs: the lane is free (the next phone job runs
    // at once) and the background work is still up.
    var ran = false;
    await LocalAiLane.instance.run(() async => ran = true).timeout(const Duration(seconds: 2));
    expect(ran, isTrue);
    expect(LocalAiLane.instance.pending, 0);
    expect(BackgroundWorkKeeper.hasActiveJobs, isTrue);
    expect(await db.getTagsForRecording('r'), isEmpty);

    // The reply lands: tagged, and the background work ends.
    tagReply.complete();
    await until(() async => (await db.getTagsForRecording('r')).isNotEmpty && !BackgroundWorkKeeper.hasActiveJobs);
    expect([for (final t in await db.getTagsForRecording('r')) t.tag], ['travel']);
    expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
  });

  test('an import with no length yet still gets the language card for made-up English', () async {
    final (c, db) = await setUpRun(frenchAsWords, 0);
    http.handler = (r) => FakeReply.json(404, {'error': 'unexpected ${r.uri}'});
    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('r');
    await m.getTask('r')!.future;
    await until(() => c.read(localNotesProvider)['r']?.contains(LocalNote.littleSpeech) ?? false);
    expect(c.read(localNotesProvider)['r'], contains(LocalNote.littleSpeech));
    expect(http.requests.where((r) => r.uri.path == '/v1/chat/completions'), isEmpty);
    expect(await db.getTagsForRecording('r'), isEmpty);
  });
}
