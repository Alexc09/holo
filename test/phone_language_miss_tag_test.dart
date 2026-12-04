// From holo v2's v2_qa_language_miss_tag_test: a phone transcript of a
// language the phone doesn't know (made-up English from X-ASR) gets the
// language card and is NOT auto-tagged or re-tagged by Re-tag all (tags and
// a gist of it would be invented). Transcribing it again in the cloud clears
// the card and tags it as usual. Fake engine and fake network.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_pipeline.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/providers/local_notes.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';

FakeReply _tagsReply() => FakeReply(200,
    body: jsonEncode({
      'choices': [
        {
          'message': {'content': '["travel"]'},
        },
      ],
      'usage': {'prompt_tokens': 100, 'completion_tokens': 5},
    }));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final ai = PhoneAi.use();

  test('made-up English on the phone: the card, no tags; again in the cloud: tagged, no card', () async {
    mockStorage(prefs: {
      PrefKeys.dataUseConsent: true,
      PrefKeys.aiPlace: 'both',
      PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal,
      PrefKeys.defaultTagModel: AppConstants.openAiTextModel,
      PrefKeys.autoTag: true,
      PrefKeys.configuredTags: ['travel'],
      PrefKeys.allowAiSuggestedTags: false,
    }, keys: {'openai_api_key': 'sk-qa'});
    http.reset((r) {
      if (r.uri.path == '/v1/audio/transcriptions') {
        return FakeReply.json(200, {
          'text': 'On organise le voyage.',
          'segments': [
            {'speaker': 'A', 'start': 0.0, 'end': 21.0, 'text': 'On organise le voyage.'},
          ],
        });
      }
      if (r.uri.path == '/v1/chat/completions') return _tagsReply();
      return FakeReply.json(404, {'error': 'unexpected ${r.uri}'});
    });
    ai.ready(speechPackIds);
    ai.engine = FakeSpeechEngine(const [AsrSeg(start: 0, end: 21, text: frenchAsWords)]);

    final audio = File('${ai.support.path}/fr.m4a')..writeAsBytesSync(List.filled(2048, 7));
    final db = memoryDb();
    final c = dbContainer(db, ai.overrides);
    addTearDown(() async {
      await pumpEventQueue();
      c.dispose();
      await db.close();
    });
    c.listen(recordingsProvider, (_, _) {});
    await db.insertRecording(RecordingsCompanion.insert(
      id: 'fr',
      title: 'French',
      audioFilePath: audio.path,
      durationMs: const Value(21838),
      fileSize: const Value(2048),
    ));
    final m = c.read(backgroundTranscriptionProvider.notifier);
    Future<void> settle() async {
      for (var i = 0; i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    // On the phone: the card, and nothing sent to tag it.
    await m.startTranscription('fr');
    await m.getTask('fr')!.future;
    await settle();
    expect(ai.engine.runs, 1);
    expect(c.read(localNotesProvider)['fr'], contains(LocalNote.littleSpeech));
    expect(await db.getTagsForRecording('fr'), isEmpty);
    expect(http.requests.where((r) => r.uri.path == '/v1/chat/completions'), isEmpty);
    expect((await db.getTranscriptForRecording('fr'))!.gist, isNull);

    // Again in the cloud (Re-transcribe in the cloud resets the transcript
    // first): tagged as usual, the card goes.
    m.dismissTask('fr');
    await db.resetTranscription('fr');
    await m.startTranscription('fr', model: AppConstants.transcriptionModelDiarize);
    await m.getTask('fr')!.future;
    for (var i = 0; i < 200 && (await db.getTagsForRecording('fr')).isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(m.getTask('fr')!.error, isNull);
    expect(ai.engine.runs, 1);
    expect([for (final t in await db.getTagsForRecording('fr')) t.tag], ['travel']);
    expect(c.read(localNotesProvider)['fr'] ?? const <LocalNote>{}, isNot(contains(LocalNote.littleSpeech)));
    expect(c.read(localSpeechModelsProvider)['fr'], isNull, reason: 'a cloud transcript clears the phone model');
  });

  test('Re-tag all skips a recording with the language card', () async {
    mockStorage(prefs: {
      PrefKeys.dataUseConsent: true,
      PrefKeys.defaultTagModel: AppConstants.openAiTextModel,
      PrefKeys.configuredTags: ['travel'],
      PrefKeys.allowAiSuggestedTags: false,
    }, keys: {'openai_api_key': 'sk-qa'});
    http.reset((_) => _tagsReply());
    final db = memoryDb();
    final c = dbContainer(db);
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    for (final id in ['en', 'fr']) {
      await db.insertRecording(RecordingsCompanion.insert(id: id, title: id, audioFilePath: '/$id.m4a'));
      await db.insertTranscript(TranscriptsCompanion.insert(
          id: 't$id', recordingId: id, fullText: id == 'fr' ? frenchAsWords : 'We booked the train.'));
    }
    await c.read(localNotesProvider.notifier).set('fr', LocalNote.littleSpeech, true);
    await c.read(settingsProvider.future);

    await c.read(retagProvider.notifier).startRetag();
    final s = c.read(retagProvider);
    expect(s.isDone, isTrue);
    expect(s.total, 1);
    expect([for (final t in await db.getTagsForRecording('en')) t.tag], ['travel']);
    expect(await db.getTagsForRecording('fr'), isEmpty);
    expect(http.requests, hasLength(1));
    expect(await c.read(localNotesProvider.notifier).missedSpeechIds(), {'fr'});
  });

  // QA8j (2026-11-25): the dialog said "Re-tag 8 recordings?" and 10 ran. It
  // took every phone-language mark off the count, also marks on recordings
  // with no text (or deleted ones). It now counts the run's own list.
  group('Re-tag all count and progress', () {
    Future<(AppDatabase, ProviderContainer)> setUpRetag(Map<String, String> texts) async {
      mockStorage(prefs: {
        PrefKeys.dataUseConsent: true,
        PrefKeys.defaultTagModel: AppConstants.openAiTextModel,
        PrefKeys.configuredTags: ['travel'],
        PrefKeys.allowAiSuggestedTags: false,
      }, keys: {'openai_api_key': 'sk-qa'});
      final db = memoryDb();
      final c = dbContainer(db);
      addTearDown(() async {
        c.dispose();
        await db.close();
      });
      for (final e in texts.entries) {
        await db.insertRecording(RecordingsCompanion.insert(id: e.key, title: e.key, audioFilePath: '/${e.key}.m4a'));
        await db.insertTranscript(TranscriptsCompanion.insert(id: 't${e.key}', recordingId: e.key, fullText: e.value));
      }
      await c.read(settingsProvider.future);
      return (db, c);
    }

    test('a mark on a recording with no text, or a deleted one, doesn\'t lower the count', () async {
      final (db, c) = await setUpRetag({'en': 'We booked the train.', 'fr': frenchAsWords, 'quiet': ''});
      http.reset((_) => _tagsReply());
      final notes = c.read(localNotesProvider.notifier);
      for (final id in ['fr', 'quiet', 'gone']) {
        await notes.set(id, LocalNote.littleSpeech, true);
      }
      final missed = await notes.missedSpeechIds();
      // The old count: 2 with text − 3 marks = 0, "Nothing to re-tag yet".
      expect([for (final t in await retagTargets(db, missed)) t.id], ['en']);
      await c.read(retagProvider.notifier).startRetag();
      expect(c.read(retagProvider).total, 1, reason: 'the dialog\'s number is the run\'s');
    });

    test('the progress moves as each recording finishes, not after the whole batch', () async {
      final (_, c) = await setUpRetag({'a': 'We booked the train.', 'b': 'The hotel is near the station.', 'c': 'Pack light.'});
      final replies = <Completer<FakeReply>>[];
      http.reset((_) {
        final r = Completer<FakeReply>();
        replies.add(r);
        return r.future;
      });
      final run = c.read(retagProvider.notifier).startRetag();
      for (var i = 0; i < 200 && replies.length < 3; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(replies, hasLength(3));
      expect((c.read(retagProvider).completed, c.read(retagProvider).total), (0, 3));
      replies[0].complete(_tagsReply());
      for (var i = 0; i < 200 && c.read(retagProvider).completed == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(c.read(retagProvider).isRunning, isTrue);
      expect(c.read(retagProvider).completed, 1, reason: '"Re-tagging recordings… 1 of 3"');
      replies[1].complete(_tagsReply());
      replies[2].complete(_tagsReply());
      await run;
      final s = c.read(retagProvider);
      expect((s.isDone, s.completed, s.total), (true, 3, 3));
    });
  });
}
