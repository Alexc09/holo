// A whole phone transcription with saved people ticked (1.1.8, V2_PORT_PLAN
// P2b): the job routing (P4) runs it on the phone, the phone matches the
// people's clips to its speakers and the transcript is saved with their
// names and the voice matches, exactly as a cloud job with voices is, and
// nothing is sent. The speech engine is a stand-in with speakers
// (support/phone_voice_fakes.dart) and real recorded CAM++
// voices where the test says so.
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/local_transcription_client.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/phone_transcription_queue.dart';
import 'package:holo/features/voices/models/voice_matches.dart';
import 'package:holo/features/voices/services/voice_repository.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/phone_ai_fakes.dart';
import 'support/phone_voice_fakes.dart';
import 'support/platform_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final ai = PhoneAi.use();

  late AppDatabase db;

  setUp(() {
    http.reset();
    ai.ready([...speechPackIds, segmentationPackId, speakerEmbeddingPackId]);
    db = memoryDb();
    // AI on this phone only, a Gemini key left from the cloud days: nothing
    // may be sent.
    mockStorage(prefs: {
      PrefKeys.aiPlace: 'phone',
      PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelGemini,
      'auto_tag': false,
    }, keys: {
      'gemini_api_key': 'AIza-test-key-0123456789012345678901',
    });
  });

  tearDown(() async {
    await pumpEventQueue();
    await db.close();
  });

  /// Phone transcriptions run [engine] with speaker detection on.
  ProviderContainer container(VoiceEngine engine) {
    final c = dbContainer(db, [
      phoneSpeechSetupProvider.overrideWithValue(() async => PhoneSpeechSetup(
            store: ai.store,
            settings: const LocalAiSettings(),
            workDir: ai.work,
            threads: 1,
            turnLimits: phoneTurnLimits,
            engine: engine,
          )),
    ]);
    addTearDown(c.dispose);
    c.listen(recordingsProvider, (_, _) {});
    return c;
  }

  /// Saved people (name → number of clips); returns name → profile id.
  Future<Map<String, String>> savePeople(Map<String, int> clips) async {
    final repo = VoiceProfileRepository(db);
    final ids = <String, String>{};
    for (final MapEntry(key: name, value: n) in clips.entries) {
      final id = ids[name] = (await repo.createPerson(name)).id;
      for (var i = 0; i < n; i++) {
        final file = File('${ai.support.path}/take_$name$i.m4a')..writeAsBytesSync(const [1, 2, 3]);
        await repo.addClip(id, audioPath: file.path, durationMs: 8000, source: VoiceClipSource.recording);
      }
    }
    return ids;
  }

  Future<void> transcribe(ProviderContainer c, List<String> people) async {
    await db.insertRecording(RecordingsCompanion(
      id: const Value('r'),
      title: const Value('Planning call'),
      audioFilePath: const Value('/nowhere/r.m4a'),
      durationMs: const Value(120000),
    ));
    final m = c.read(backgroundTranscriptionProvider.notifier);
    await m.startTranscription('r', voiceProfileIds: people);
    await m.getTask('r')!.future;
    expect(m.getTask('r')!.error, isNull);
  }

  Future<List<(String, String)>> savedSpeakers() async {
    final t = (await db.getTranscriptForRecording('r'))!;
    return [for (final s in await db.getSegments(t.id)) (s.speakerId, s.speakerLabel)];
  }

  test('two saved people (recorded voices) are named on the phone transcript; nothing is sent', () async {
    final c = recorded('twoPeople');
    final ids = await savePeople({'Eric': 3, 'Ashley': 3});
    final engine = VoiceEngine(
      // Eric, Ashley, then someone nobody saved (their own voice).
      diar: turnsFor([...c.speakers.map((s) => s.seconds), 20]),
      centroids: {
        for (final (i, s) in c.speakers.indexed) i: s.centroid,
        2: [for (var i = 0; i < 192; i++) i == 0 ? 1.0 : 0.0],
      },
      clipsOf: {ids['Eric']!: c.people['Eric']!, ids['Ashley']!: c.people['Ashley']!},
    );
    await transcribe(container(engine), [ids['Eric']!, ids['Ashley']!]);

    expect(engine.job!.voiceClips.keys, unorderedEquals(ids.values));
    expect(engine.job!.voiceClips.values.expand((p) => p), hasLength(6));
    // The unnamed speaker is A; the people get the next letters with their names.
    expect(await savedSpeakers(), [('B', 'Eric'), ('C', 'Ashley'), ('A', 'A')]);
    final matches = VoiceMatches.decode((await db.getTranscriptForRecording('r'))!.voiceMatches);
    expect({for (final e in matches.matched.entries) e.key: e.value.name}, {'B': 'Eric', 'C': 'Ashley'});
    expect(matches.lookAlike, isEmpty);
    expect(http.requests, isEmpty);
    expect(ai.work.listSync().whereType<File>().where((f) => f.path.endsWith('.pcm')), isEmpty);
  });

  test('a look-alike is saved as one (Sarah or Mike), a short speaker stays a letter', () async {
    final ids = await savePeople({'Sarah': 1, 'Mike': 1});
    final engine = VoiceEngine(
      diar: turnsFor([30, 3.5]),
      centroids: {
        0: [1, 1, 0, 0],
        1: axis(0),
      },
      clipsOf: {
        ids['Sarah']!: [axis(0)],
        ids['Mike']!: [axis(1)],
      },
    );
    await transcribe(container(engine), [ids['Sarah']!, ids['Mike']!]);
    expect(await savedSpeakers(), [('A', 'A'), ('B', 'B')]);
    final matches = VoiceMatches.decode((await db.getTranscriptForRecording('r'))!.voiceMatches);
    expect(matches.matched, isEmpty);
    expect(matches.lookAlike, {
      'A': ['Mike', 'Sarah'],
    });
  });

  test('nobody ticked: no clip is decoded, the transcript keeps its letters and has no voice matches', () async {
    await savePeople({'Sarah': 2});
    final engine = VoiceEngine(diar: turnsFor([30, 20]), centroids: {0: axis(0), 1: axis(1)});
    await transcribe(container(engine), const []);
    expect(engine.job!.voiceClips, isEmpty);
    expect(await savedSpeakers(), [('A', 'A'), ('B', 'B')]);
    expect((await db.getTranscriptForRecording('r'))!.voiceMatches, isNull);
  });
}
