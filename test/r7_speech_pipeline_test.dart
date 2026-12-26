// R7: the voice wiring and client chain of a transcription job
// (buildSpeechPipeline), per voice strategy. First what the manager does
// today, driven end to end with FakeHttp; then the same through
// buildSpeechPipeline on its own, without running a job.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/api/deepgram_client.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/meta_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/api/speech_traits.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/local_ai/providers/local_notes.dart';
import 'package:holo/features/transcription/services/gemini_voice_names_client.dart';
import 'package:holo/features/transcription/services/speech_pipeline.dart';
import 'package:holo/features/transcription/services/voice_lead_in_client.dart';
import 'package:holo/features/voices/models/voice_matches.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/providers/voice_providers.dart';
import 'package:holo/features/voices/services/voice_clip_store.dart';
import 'package:holo/features/voices/services/voice_lead_in.dart';
import 'package:holo/features/voices/services/voice_repository.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

final _created = DateTime(2026, 11, 21);

VoicePerson _person(String id, String name, {List<int> clipMs = const [5000]}) => VoicePerson(
      profile: VoiceProfile(id: id, name: name, colorIndex: 0, sortOrder: 0, createdAt: _created),
      clips: [
        for (final (i, ms) in clipMs.indexed)
          ProfileClip(
            id: '$id-$i',
            profileId: id,
            fileName: '$id/$i.m4a',
            durationMs: ms,
            source: VoiceClipSource.recording,
            orderIndex: i,
            createdAt: _created,
          ),
      ],
    );

Future<String> _clipPath(ProfileClip c) async => '/clips/${c.fileName}';

/// A provider with a chunk limit, for the lead-in's room check.
class _Plain implements TranscriptionClient {
  _Plain({this.maxChunkSeconds = 300});

  @override
  final int maxChunkSeconds;

  @override
  int get maxConcurrentRequests => 4;

  @override
  int get maxUploadBytes => 10 * 1024 * 1024;

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) =>
      throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the manager today, per voice strategy', () {
    final http = useFakeHttp();
    late Directory tmp;
    late AppDatabase db;
    late ProviderContainer container;
    late VoiceProfileRepository repo;

    final deepgramReply = jsonDecode(File('test/fixtures/deepgram/c3_baseline.json').readAsStringSync());
    var openAiSegments = <Map<String, Object>>[];
    String? flashText; // what the names model answers, when not its turns

    FakeReply gemini(FakeRequestLog r) {
      final path = r.uri.path;
      if (path == '/upload/v1beta/files' && !r.uri.hasQuery) {
        return FakeReply.json(200, {},
            headers: {'x-goog-upload-url': 'https://generativelanguage.googleapis.com/upload/v1beta/files?upload_id=u1'});
      }
      if (r.uri.hasQuery) {
        return FakeReply.json(200, {
          'file': {'name': 'files/abc', 'uri': 'https://generativelanguage.googleapis.com/v1beta/files/abc', 'state': 'ACTIVE'},
        });
      }
      if (path == '/v1beta/interactions') {
        return FakeReply.json(200, {
          'status': 'completed',
          'steps': [
            {
              'type': 'model_output',
              'content': [
                {
                  'type': 'text',
                  'text': 'Hello there.',
                  'annotations': [
                    {'type': 'word_info', 'text': 'Hello', 'speaker': 'spk:0', 'start_offset': '0.1s', 'end_offset': '0.5s'},
                    {'type': 'word_info', 'text': 'there.', 'speaker': 'spk:0', 'start_offset': '0.6s', 'end_offset': '0.9s'},
                  ],
                },
              ],
            },
          ],
        });
      }
      if (path.endsWith(':generateContent')) {
        return FakeReply.json(200, {
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'text': flashText ??
                        jsonEncode([
                          {'speaker': 'Person 1', 'start': 0, 'end': 1, 'text': 'Hello there.'},
                        ]),
                  },
                ],
              },
              'finishReason': 'STOP',
            },
          ],
          'usageMetadata': {'promptTokenCount': 30, 'candidatesTokenCount': 8},
        });
      }
      if (r.method == 'DELETE') return FakeReply.json(200, {});
      return FakeReply.json(404, {'error': 'unexpected ${r.method} ${r.uri}'});
    }

    Future<void> start(String model, Map<String, String> keys) async {
      flashText = null;
      mockStorage(
        prefs: {'data_use_consent': true, 'auto_tag': false, 'default_transcription_model': model},
        keys: keys,
      );
      http.reset((r) => switch (r.uri.host) {
            'api.openai.com' => FakeReply.json(200, {'text': 'Hello there.', 'segments': openAiSegments}),
            'api.deepgram.com' => FakeReply.json(200, deepgramReply),
            'generativelanguage.googleapis.com' => gemini(r),
            _ => FakeReply.json(404, {'error': 'unexpected ${r.uri}'}),
          });
      openAiSegments = [
        {'speaker': 'A', 'start': 0.0, 'end': 1.0, 'text': 'Hello there.'},
      ];
      tmp = await Directory.systemTemp.createTemp('r7_mgr_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tmp.path,
      );
      final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(512, 7));
      db = memoryDb();
      repo = VoiceProfileRepository(db, store: VoiceClipStore(root: () async => Directory(p.join(tmp.path, 'voices'))));
      container = dbContainer(db, [voiceRepositoryProvider.overrideWithValue(repo)]);
      await seedRecording(db, 'r1', title: 'Hi', audioPath: audio.path, durationMs: 2000, fileSize: 512);
    }

    tearDown(() async {
      container.dispose();
      await db.close();
      // The job's own clean-up deletes its voice folder just after its future
      // completes; deleting tmp at the same time races it (PathNotFound).
      final voiceRun = Directory(p.join(tmp.path, 'voice_run_r1'));
      for (var i = 0; i < 200 && voiceRun.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      // The job may still be removing other files of its own; a file it took
      // away first is not an error. Try again until tmp is gone.
      for (var i = 0; i < 5 && tmp.existsSync(); i++) {
        try {
          await tmp.delete(recursive: true);
        } on PathNotFoundException {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }
    });

    /// The job's clean-up runs just after its future completes.
    Future<bool> voiceRunDirGone() async {
      final dir = Directory(p.join(tmp.path, 'voice_run_r1'));
      for (var i = 0; i < 200 && dir.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      return !dir.existsSync();
    }

    Future<String?> run({List<String>? people}) async {
      final m = container.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('r1', voiceProfileIds: people);
      await m.getTask('r1')!.future;
      return container.read(backgroundTranscriptionProvider)['r1']?.error;
    }

    Future<String> person(String name) async {
      final v = await repo.createPerson(name);
      final clip = File(p.join(tmp.path, '$name.m4a'))..writeAsBytesSync(List.filled(64, 3));
      await repo.addClip(v.id, audioPath: clip.path, durationMs: 5000, source: VoiceClipSource.recording);
      return v.id;
    }

    Future<(Transcript, List<String>)> saved() async {
      final t = (await db.getTranscriptForRecording('r1'))!;
      return (t, [for (final s in await db.getSegments(t.id)) s.speakerLabel]);
    }

    test('no voices: one plain request, labels as the provider gave them', () async {
      await start(AppConstants.transcriptionModelDiarize, {'openai_api_key': 'sk-r7'});
      expect(await run(), isNull);
      expect(http.requests.single.body, isNot(contains('known_speaker')));
      final (t, labels) = await saved();
      expect(t.voiceMatches, isNull);
      expect(labels, ['A']);
    });

    test('nativeReferences (OpenAI): vp1, vp2 sent; vp1 comes back as Sarah', () async {
      await start(AppConstants.transcriptionModelDiarize, {'openai_api_key': 'sk-r7'});
      final ids = [await person('Sarah'), await person('Mike')];
      openAiSegments = [
        {'speaker': 'vp1', 'start': 0.0, 'end': 1.0, 'text': 'Hello there.'},
        {'speaker': 'A', 'start': 1.0, 'end': 2.0, 'text': 'Hi.'},
      ];
      expect(await run(people: ids), isNull);
      final body = http.requests.single.body;
      expect(body, allOf(contains('known_speaker_references[]'), contains('vp1'), contains('vp2')));
      final (t, labels) = await saved();
      expect(labels.first, 'Sarah');
      expect(labels.last, isNot('Sarah'));
      expect(VoiceMatches.decode(t.voiceMatches).matched.values.map((m) => m.name), ['Sarah']);
    });

    test('leadIn (Deepgram): the lead-in needs FFmpeg, which tests lack, so it goes without voices', () async {
      await start(AppConstants.transcriptionModelDeepgram, {'deepgram_api_key': 'dg-r7-key-0123'});
      final ids = [await person('Sarah')];
      expect(await run(people: ids), isNull);
      expect(http.requests.single.uri.path, '/v1/listen');
      final (t, _) = await saved();
      expect(t.voiceMatches, isNull);
      final log = (await db.getAllUsageLogs()).single;
      expect(log.audioDurationSeconds, 2, reason: 'no lead-in seconds billed');
      expect(await voiceRunDirGone(), isTrue);
    });

    test('namesFromGeneralModel (Gemini): Transcribe plus one Flash request with the clip names Sarah', () async {
      await start(AppConstants.transcriptionModelGemini, {'gemini_api_key': 'AIza${'g' * 35}'});
      final ids = [await person('Sarah')];
      expect(await run(people: ids), isNull);
      final interaction = http.requests.singleWhere((r) => r.uri.path == '/v1beta/interactions');
      expect(jsonDecode(interaction.body)['input'], hasLength(1));
      final flash = http.requests.singleWhere((r) => r.uri.path.endsWith(':generateContent'));
      expect(flash.uri.path, contains(AppConstants.geminiFlash));
      final (_, labels) = await saved();
      expect(labels, ['Sarah']);
      final logs = await db.getAllUsageLogs();
      expect(logs.where((l) => l.model == AppConstants.geminiFlash && l.operationType == 'speaker_link'), hasLength(1));
      expect(container.read(localNotesProvider)['r1'], isNull);
    });

    test('Gemini’s names answer can’t be read: the transcript is saved, says names are missing, and the answer is '
        'logged once with its tokens', () async {
      await start(AppConstants.transcriptionModelGemini, {'gemini_api_key': 'AIza${'g' * 35}'});
      final ids = [await person('Sarah')];
      flashText = '[{"speaker": "Person 1", "sta'; // cut off
      expect(await run(people: ids), isNull);
      final (_, labels) = await saved();
      expect(labels, ['A']);
      final names = (await db.getAllUsageLogs()).where((l) => l.model == AppConstants.geminiFlash).single;
      expect((names.operationType, names.inputTokens, names.outputTokens), ('speaker_link', 30, 8));
      expect(container.read(localNotesProvider)['r1'], {LocalNote.voicesMissed});

      // Transcribed again with names: the note goes.
      flashText = null;
      await db.delete(db.transcriptSegments).go();
      await db.delete(db.transcripts).go();
      expect(await run(people: ids), isNull);
      expect((await saved()).$2, ['Sarah']);
      expect(container.read(localNotesProvider)['r1'], isNull);
    });
  });

  group('buildSpeechPipeline', () {
    late Directory tmp;
    setUp(() async => tmp = await Directory.systemTemp.createTemp('r7_pipe_'));
    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    final sarah = _person('s1', 'Sarah');
    final mike = _person('m1', 'Mike', clipMs: [3000, 4000]);
    const keys = ProviderKeys(
      openai: 'sk-r7',
      gemini: 'AIzaR7xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
      meta: 'meta-r7-key',
      deepgram: 'dg-r7-key',
    );

    /// The real provider client, as the manager makes it; records the turn
    /// breaks it was given.
    final turnBreaksSeen = <List<double>>[];
    TranscriptionClient Function(List<double>) speech(String model, {ProviderKeys k = keys}) => (breaks) {
          turnBreaksSeen.add(breaks);
          return ProviderRegistry.speech(model, k, SpeechOptions(turnBreaks: breaks));
        };
    setUp(turnBreaksSeen.clear);

    var workDirAsked = 0;
    setUp(() => workDirAsked = 0);
    Future<String> workDir() async {
      workDirAsked++;
      return p.join(tmp.path, 'voice_run_r1');
    }

    /// Stands in for VoiceLeadIn.build (FFmpeg): a plan from the clip lengths.
    final leadInsBuilt = <List<LeadInPersonInput>>[];
    setUp(leadInsBuilt.clear);
    Future<VoiceLeadIn> fakeLeadIn(List<LeadInPersonInput> people, {required String workDir}) async {
      leadInsBuilt.add(people);
      await Directory(workDir).create(recursive: true);
      final wav = File(p.join(workDir, 'lead_in.wav'))..writeAsBytesSync([1, 2, 3]);
      return VoiceLeadIn(
        wavPath: wav.path,
        plan: LeadInPlan.compute([
          for (final person in people) (profileId: person.profileId, clipSamples: [for (final _ in person.clipPaths) 24000 * 4]),
        ]),
        names: {for (final person in people) person.profileId: person.name},
      );
    }

    test('no voices: the provider client as it is, no names, no folder', () async {
      for (final (provider, model, type) in [
        (ApiProvider.openai, AppConstants.transcriptionModelDiarize, OpenAIClient),
        (ApiProvider.gemini, AppConstants.transcriptionModelGemini, GeminiClient),
        (ApiProvider.meta, AppConstants.transcriptionModelMuse, MetaClient),
        (ApiProvider.deepgram, AppConstants.transcriptionModelDeepgram, DeepgramClient),
      ]) {
        final pipe = await buildSpeechPipeline(
            people: const [], provider: provider, speech: speech(model), workDir: workDir, clipPath: _clipPath);
        expect(pipe.client.runtimeType, type, reason: provider.id);
        expect(identical(pipe.client, pipe.inner), isTrue);
        expect((pipe.voiceNames, pipe.leadIn, pipe.leadInClient, pipe.names, pipe.references, pipe.linker),
            (null, null, null, null, null, null));
        expect(pipe.extraSentSeconds, 0);
        await pipe.dispose();
      }
      expect(workDirAsked, 0);
      expect(turnBreaksSeen, everyElement(isEmpty));
    });

    test('leadIn (Meta): clips in front, WAV pieces, Gemini-style turn breaks handed to the client, everyone named',
        () async {
      final pipe = await buildSpeechPipeline(
        people: [sarah, mike],
        provider: ApiProvider.meta,
        speech: speech(AppConstants.transcriptionModelMuse),
        workDir: workDir,
        clipPath: _clipPath,
        buildLeadIn: fakeLeadIn,
      );
      expect(pipe.inner, isA<MetaClient>());
      expect(pipe.client, isA<VoiceLeadInClient>());
      expect(identical(pipe.client, pipe.leadInClient), isTrue);
      expect(pipe.leadInClient!.extension, '.wav');
      expect(pipe.leadInClient!.workDir, p.join(tmp.path, 'voice_run_r1'));
      expect([for (final x in leadInsBuilt.single) '${x.profileId} ${x.name} ${x.clipPaths}'], [
        's1 Sarah [/clips/s1/0.m4a]',
        'm1 Mike [/clips/m1/0.m4a, /clips/m1/1.m4a]',
      ]);
      expect(turnBreaksSeen.single, VoiceLeadInClient.turnBreaks(pipe.leadIn!.plan));
      expect(pipe.voiceNames, {'s1': 'Sarah', 'm1': 'Mike'});
      expect((pipe.names, pipe.references), (null, null));
      expect(workDirAsked, 1);
      final wav = File(pipe.leadIn!.wavPath);
      expect(wav.existsSync(), isTrue);
      await pipe.dispose();
      expect(wav.existsSync(), isFalse);
      expect(Directory(p.join(tmp.path, 'voice_run_r1')).existsSync(), isFalse);
    });

    test('leadIn (Deepgram): AAC pieces', () async {
      final pipe = await buildSpeechPipeline(
        people: [sarah],
        provider: ApiProvider.deepgram,
        speech: speech(AppConstants.transcriptionModelDeepgram),
        workDir: workDir,
        clipPath: _clipPath,
        buildLeadIn: fakeLeadIn,
      );
      expect(pipe.inner, isA<DeepgramClient>());
      expect(pipe.leadInClient!.extension, '.m4a');
      expect(pipe.voiceNames, {'s1': 'Sarah'});
      await pipe.dispose();
    });

    test('leadIn with the real builder and no FFmpeg (tests): transcribed without voices, as the manager does',
        () async {
      final pipe = await buildSpeechPipeline(
        people: [sarah],
        provider: ApiProvider.deepgram,
        speech: speech(AppConstants.transcriptionModelDeepgram),
        workDir: workDir,
        clipPath: _clipPath,
      );
      expect(pipe.client, isA<DeepgramClient>());
      expect((pipe.voiceNames, pipe.leadIn, pipe.leadInClient), (null, null, null));
      expect(turnBreaksSeen.single, isEmpty);
      await pipe.dispose();
    });

    test('leadIn with no room left for the recording: too many voices, nothing left behind', () async {
      VoiceLeadIn? built;
      await expectLater(
        buildSpeechPipeline(
          people: [sarah, mike],
          provider: ApiProvider.deepgram,
          speech: (_) => _Plain(maxChunkSeconds: 40),
          workDir: workDir,
          clipPath: _clipPath,
          buildLeadIn: (people, {required workDir}) async => built = await fakeLeadIn(people, workDir: workDir),
        ),
        throwsA(isA<TooManyVoicesException>()),
      );
      expect(File(built!.wavPath).existsSync(), isFalse);
      expect(Directory(p.join(tmp.path, 'voice_run_r1')).existsSync(), isFalse);
    });

    test('nativeReferences (OpenAI): one clip per person as known speakers, everyone named', () async {
      final pipe = await buildSpeechPipeline(
        people: [sarah, mike],
        provider: ApiProvider.openai,
        speech: speech(AppConstants.transcriptionModelDiarize),
        workDir: workDir,
        clipPath: _clipPath,
      );
      expect(pipe.inner, isA<OpenAIClient>());
      expect(pipe.client, isA<VoiceReferencesClient>());
      expect(pipe.references, [(profileId: 's1', path: '/clips/s1/0.m4a'), (profileId: 'm1', path: '/clips/m1/1.m4a')]);
      expect(pipe.voiceNames, {'s1': 'Sarah', 'm1': 'Mike'});
      expect((pipe.leadIn, pipe.names), (null, null));
      expect(turnBreaksSeen.single, isEmpty);
      await pipe.dispose();
    });

    test('nativeReferences: more people than OpenAI takes is refused before any work', () async {
      await expectLater(
        buildSpeechPipeline(
          people: [for (final n in ['a', 'b', 'c', 'd', 'e']) _person(n, n)],
          provider: ApiProvider.openai,
          speech: speech(AppConstants.transcriptionModelDiarize),
          workDir: workDir,
          clipPath: _clipPath,
        ),
        throwsA(isA<TooManyVoicesException>()),
      );
      expect(workDirAsked, 0);
      expect(turnBreaksSeen, isEmpty);
    });

    test('nativeReferences: clips that can\'t be read → no voices; a client without references → no voices',
        () async {
      final broken = await buildSpeechPipeline(
        people: [sarah],
        provider: ApiProvider.openai,
        speech: speech(AppConstants.transcriptionModelDiarize),
        workDir: workDir,
        clipPath: (_) async => throw const FileSystemException('gone'),
      );
      expect(broken.client, isA<OpenAIClient>());
      expect((broken.voiceNames, broken.references), (null, null));

      final plain = await buildSpeechPipeline(
        people: [sarah],
        provider: ApiProvider.openai,
        speech: (_) => _Plain(),
        workDir: workDir,
        clipPath: _clipPath,
      );
      expect(plain.client, isA<_Plain>());
      expect(plain.references, isNotEmpty);
      expect(plain.voiceNames, isNull);
    });

    test('namesFromGeneralModel (Gemini): Transcribe wrapped by the Flash namer with every clip', () async {
      final pipe = await buildSpeechPipeline(
        people: [sarah, mike],
        provider: ApiProvider.gemini,
        speech: speech(AppConstants.transcriptionModelGemini),
        workDir: workDir,
        clipPath: _clipPath,
      );
      expect(pipe.inner, isA<GeminiClient>());
      final names = pipe.client as GeminiVoiceNamesClient;
      expect(identical(pipe.names, names), isTrue);
      expect(identical(names.inner, pipe.inner), isTrue);
      expect(names.namesModel, AppConstants.geminiFlash);
      expect([for (final x in names.people) '${x.profileId} ${x.name} ${x.clipPaths}'], [
        's1 Sarah [/clips/s1/0.m4a]',
        'm1 Mike [/clips/m1/0.m4a, /clips/m1/1.m4a]',
      ]);
      expect(pipe.voiceNames, {'s1': 'Sarah', 'm1': 'Mike'});
      expect(turnBreaksSeen.single, isEmpty);
      await pipe.dispose();
    });

    test('namesFromGeneralModel: only over a GeminiClient', () async {
      final pipe = await buildSpeechPipeline(
        people: [sarah],
        provider: ApiProvider.gemini,
        speech: (_) => _Plain(),
        workDir: workDir,
        clipPath: _clipPath,
      );
      expect(pipe.client, isA<_Plain>());
      expect((pipe.names, pipe.voiceNames), (null, null));
    });

    test('the speaker linker: built with the tag model\'s key, shown the people by name; none without the key',
        () async {
      final withKey = await buildSpeechPipeline(
        people: [sarah],
        provider: ApiProvider.openai,
        speech: speech(AppConstants.transcriptionModelDiarize),
        workDir: workDir,
        clipPath: _clipPath,
        linkModel: AppConstants.defaultTagModel,
        keys: keys,
      );
      expect(withKey.linker!.model, AppConstants.defaultTagModel);
      expect(withKey.linker!.voiceNames, {'s1': 'Sarah'});

      final noVoices = await buildSpeechPipeline(
        people: const [],
        provider: ApiProvider.openai,
        speech: speech(AppConstants.transcriptionModelDiarize),
        workDir: workDir,
        clipPath: _clipPath,
        linkModel: AppConstants.defaultTagModel,
        keys: keys,
      );
      expect(noVoices.linker!.voiceNames, isEmpty);

      final noKey = await buildSpeechPipeline(
        people: const [],
        provider: ApiProvider.openai,
        speech: speech(AppConstants.transcriptionModelDiarize),
        workDir: workDir,
        clipPath: _clipPath,
        linkModel: AppConstants.defaultTagModel,
        keys: const ProviderKeys(openai: 'sk-r7'),
      );
      expect(noKey.linker, isNull);
    });
  });
}
