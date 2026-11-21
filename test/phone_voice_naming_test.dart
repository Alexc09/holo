// Naming speakers on a phone transcript (1.1.8, V2_PORT_PLAN P2b): the
// people ticked in "Any known speakers?" are matched by voice on the phone
// (matchVoices) and their speakers get the same `vp:` / `vpx:` labels as
// cloud voice naming, so VoiceLabelFinalizer names them as before. The
// engine is a stand-in that returns recorded CAM++ embeddings
// (test/fixtures/phone_voice_embeddings.json, real LibriSpeech voices from
// the P2a calibration) or small made-up vectors (support/phone_voice_fakes
// .dart); FFmpeg is FakeAudioTools.
//
// Why no live test: the real engine can't run under `flutter test` on the
// Mac. sherpa_onnx's initBindings() looks its symbols up in the test process
// (DynamicLibrary.process() on macOS), which doesn't link the plugin's
// dylib, so the first call fails with "symbol not found" (checked
// 2026-11-22); the phone's VAD, speech and segmentation models aren't on the
// Mac either.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/local_pipeline.dart';
import 'package:holo/core/local_ai/local_speech_engine.dart';
import 'package:holo/core/local_ai/local_transcription_client.dart';
import 'package:holo/features/transcription/services/phone_transcription_queue.dart' show phoneTurnLimits;
import 'package:holo/features/transcription/services/speech_pipeline.dart';
import 'package:holo/features/transcription/services/voice_label_finalizer.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/services/phone_voice_labels.dart';
import 'package:holo/features/voices/services/voice_labels.dart';

import 'support/audio_tools_fakes.dart';
import 'support/phone_voice_fakes.dart';

PhoneVoiceRequest request(Map<String, int> clipsPerPerson) => PhoneVoiceRequest(
      people: [
        for (final MapEntry(key: id, value: n) in clipsPerPerson.entries)
          (profileId: id, clipPaths: [for (var i = 0; i < n; i++) '/voices/$id-$i.m4a']),
      ],
      labelFor: phoneVoiceLabel,
    );

void main() {
  late Directory root;
  late Directory work;
  late LocalModelStore store;
  late FakeAudioTools ffmpeg;
  late void Function() restoreTools;

  setUp(() {
    root = Directory.systemTemp.createTempSync('models');
    work = Directory.systemTemp.createTempSync('work');
    store = LocalModelStore(root);
    for (final id in [vadPackId, 'xasr', segmentationPackId, speakerEmbeddingPackId]) {
      File('${store.dirOf(phonePack(id)).path}/.ok').createSync(recursive: true);
    }
    ffmpeg = FakeAudioTools();
    restoreTools = useAudioTools(ffmpeg);
  });
  tearDown(() {
    restoreTools();
    root.deleteSync(recursive: true);
    if (work.existsSync()) work.deleteSync(recursive: true);
  });

  LocalTranscriptionClient client(LocalSpeechEngine engine, {bool speakersOn = true}) => LocalTranscriptionClient(
        store: store,
        settings: LocalAiSettings(speakersOn: speakersOn),
        workDir: work,
        engine: engine,
        threads: 2,
        turnLimits: phoneTurnLimits,
      );

  List<String> speakers(TranscriptionResult r) => [for (final s in r.segments) s.speaker];

  group('mergedSpeakers', () {
    test('one voice split in two: one speaker, all their speech, the time-weighted voice', () {
      final found = mergedSpeakers(
        [DiarSeg(0, 30, 0), DiarSeg(30, 40, 1), DiarSeg(40, 50, 2)],
        // 0 and 2 are the same voice (cosine 0.96): the merge joins them.
        centroids: {
          0: [1, 0, 0],
          1: [0, 1, 0],
          2: [0.96, 0.28, 0],
        },
      );
      expect(found.turns.map((t) => t.speaker), [0, 1, 0]);
      expect(found.voices.keys, [0, 1]);
      expect(found.voices[0]!.speechSeconds, 40);
      expect(found.voices[1]!.speechSeconds, 10);
      final voice = found.voices[0]!.vectors.single;
      expect(voice[1] / voice[0], closeTo(0.28 * 10 / (30 + 0.96 * 10), 1e-9), reason: 'weighted by seconds');
    });

    test('a speaker without a centroid has no voice; no turns, no speakers', () {
      final found = mergedSpeakers([DiarSeg(0, 10, 0), DiarSeg(10, 20, 1)], mergeSpeakers: false, centroids: {
        0: [1, 0],
      });
      expect(found.voices[0]!.vectors, hasLength(1));
      expect(found.voices[1]!.vectors, isEmpty);
      expect(mergedSpeakers(const []).voices, isEmpty);
    });

    test('speakers that start together are numbered the same way every time', () {
      final diar = [DiarSeg(0, 5, 3), DiarSeg(0, 5, 1), DiarSeg(5, 9, 2)];
      expect(firstAppearanceIds(diar), {1: 0, 3: 1, 2: 2});
      expect(relabel(diar).map((d) => d.speaker), [0, 1, 2]);
    });
  });

  group('the phone client with people ticked', () {
    test('two saved people (recorded voices): each speaker gets their vp: label, then their name', () async {
      final c = recorded('twoPeople');
      final engine = VoiceEngine(
        diar: turnsFor([for (final s in c.speakers) s.seconds]),
        centroids: {for (final (i, s) in c.speakers.indexed) i: s.centroid},
        clipsOf: {'eric': c.people['Eric']!, 'ashley': c.people['Ashley']!},
      );
      final r = await client(engine)
          .withVoices(request({'eric': 3, 'ashley': 3}))
          .transcribeOnDevice('/rec.m4a');
      expect(speakers(r), [VoiceLabels.person('eric'), VoiceLabels.person('ashley')]);
      // Each clip decoded like the recording, beside it, and gone afterwards.
      expect(ffmpeg.argRuns, hasLength(1 + 6));
      expect(ffmpeg.argRuns.skip(1).map((a) => a[2]), [
        for (final id in ['eric', 'ashley'])
          for (var i = 0; i < 3; i++) '/voices/$id-$i.m4a',
      ]);
      expect(engine.job!.voiceClips.keys, ['eric', 'ashley']);
      expect(engine.job!.voiceClips['eric'], everyElement(startsWith('${work.path}/local_')));
      expect(work.listSync(), isEmpty);

      final (named, matches) = VoiceLabelFinalizer.finalize(r, {'eric': 'Eric', 'ashley': 'Ashley'});
      expect(named.segments.map((s) => s.label), ['Eric', 'Ashley']);
      expect(matches.matched.values.map((m) => m.name), unorderedEquals(['Eric', 'Ashley']));
      expect(matches.lookAlike, isEmpty);
    });

    test('a ticked person who isn’t there (recorded voices) names nobody; the others are named', () async {
      final c = recorded('oneAbsent');
      final engine = VoiceEngine(
        diar: turnsFor([for (final s in c.speakers) s.seconds]),
        centroids: {for (final (i, s) in c.speakers.indexed) i: s.centroid},
        clipsOf: {for (final e in c.people.entries) e.key.toLowerCase(): e.value},
      );
      final r = await client(engine)
          .withVoices(request({'ryan': 3, 'rachel': 3, 'laura': 3}))
          .transcribeOnDevice('/rec.m4a');
      expect(c.speakers.map((s) => s.truth), ['Ryan', 'Rachel'], reason: 'Laura isn’t in it');
      expect(speakers(r), [VoiceLabels.person('ryan'), VoiceLabels.person('rachel')]);
    });

    test('a speaker who sounds like two people gets a vpx: label: lettered, “sounded alike”', () async {
      final engine = VoiceEngine(
        diar: turnsFor([30, 20]),
        // Speaker 0 sits halfway between Sarah and Mike (0.71 to each).
        centroids: {
          0: [1, 1, 0, 0],
          1: axis(2),
        },
        clipsOf: {
          'sarah': [axis(0)],
          'mike': [axis(1)],
          'emily': [axis(2)],
        },
      );
      final r = await client(engine)
          .withVoices(request({'sarah': 1, 'mike': 1, 'emily': 1}))
          .transcribeOnDevice('/rec.m4a');
      expect(speakers(r), [VoiceLabels.lookAlike(['mike', 'sarah']), VoiceLabels.person('emily')]);
      final (named, matches) = VoiceLabelFinalizer.finalize(r, {'sarah': 'Sarah', 'mike': 'Mike', 'emily': 'Emily'});
      expect(named.segments.map((s) => (s.speaker, s.label)), [('A', null), ('B', 'Emily')]);
      expect(matches.lookAlike, {
        'A': ['Mike', 'Sarah'],
      });
    });

    test('a speaker with under 4 s of speech stays unnamed, even with the right voice', () async {
      final engine = VoiceEngine(
        // 3.5 s survives the merge (3 s floor) but is under the 4 s to be named.
        diar: turnsFor([40, 3.5]),
        centroids: {0: axis(0), 1: axis(1)},
        clipsOf: {
          'sarah': [axis(0)],
          'mike': [axis(1)],
        },
      );
      final r = await client(engine).withVoices(request({'sarah': 1, 'mike': 1})).transcribeOnDevice('/rec.m4a');
      expect(speakers(r), [VoiceLabels.person('sarah'), 'B']);
    });

    test('nobody ticked: no clip decoded or embedded, nothing matched, the letters as before', () async {
      VoiceEngine engine() => VoiceEngine(diar: turnsFor([30, 20]), centroids: {0: axis(0), 1: axis(1)});
      final plain = engine();
      final r = await client(plain).transcribeOnDevice('/rec.m4a');
      expect(ffmpeg.argRuns, hasLength(1), reason: 'only the recording');
      expect(plain.job!.voiceClips, isEmpty);
      expect(speakers(r), ['A', 'B']);

      final nobody = engine();
      final r2 = await client(nobody).withVoices(request({})).transcribeOnDevice('/rec.m4a');
      expect(nobody.job!.voiceClips, isEmpty);
      expect(speakers(r2), speakers(r));
    });

    test('speaker detection off: the clips aren’t even decoded, one speaker', () async {
      final engine = VoiceEngine(diar: const [], centroids: const {}, asr: const [
        AsrSeg(start: 0, end: 5, text: 'We booked the train.'),
        AsrSeg(start: 6, end: 9, text: 'It leaves on Friday.'),
      ]);
      final r = await client(engine, speakersOn: false)
          .withVoices(request({'sarah': 2}))
          .transcribeOnDevice('/rec.m4a');
      expect(ffmpeg.argRuns, hasLength(1));
      expect(engine.job!.voiceClips, isEmpty);
      expect(r.segments.map((s) => s.speaker).toSet(), {'A'});
    });

    test('a clip FFmpeg can’t read is left out; the person’s other clips still count', () async {
      ffmpeg.fails = (args) => args.contains('/voices/sarah-0.m4a');
      final engine = VoiceEngine(diar: turnsFor([30]), centroids: {0: axis(0)}, clipsOf: {
        'sarah': [axis(0)],
      });
      final r = await client(engine).withVoices(request({'sarah': 2})).transcribeOnDevice('/rec.m4a');
      expect(engine.job!.voiceClips['sarah'], hasLength(1));
      expect(speakers(r), [VoiceLabels.person('sarah')]);
      expect(work.listSync(), isEmpty);
    });
  });

  group('buildSpeechPipeline on the phone', () {
    VoicePerson person(String id, String name, int clips) => VoicePerson(
          profile: VoiceProfile(id: id, name: name, colorIndex: 0, sortOrder: 0, createdAt: DateTime(2026, 11, 22)),
          clips: [
            for (var i = 0; i < clips; i++)
              ProfileClip(
                id: '$id-$i',
                profileId: id,
                fileName: '$id-$i.m4a',
                durationMs: 5000,
                source: VoiceClipSource.recording,
                orderIndex: i,
                createdAt: DateTime(2026, 11, 22),
              ),
          ],
        );

    Future<SpeechPipeline> build(List<VoicePerson> people, {Future<String> Function(ProfileClip)? clipPath}) =>
        buildSpeechPipeline(
          people: people,
          provider: ApiProvider.local,
          speech: (_) => client(VoiceEngine(diar: const [], centroids: const {})),
          workDir: () async => '${work.path}/voice_run',
          clipPath: clipPath ?? (c) async => '/voices/${c.fileName}',
        );

    test('people ticked: the phone client matches their clips; their names go to the finalizer; nothing is sent',
        () async {
      final pipe = await build([person('sarah', 'Sarah', 2), person('mike', 'Mike', 1)]);
      final c = pipe.client as LocalTranscriptionClient;
      expect(c.voices!.people.map((p) => '${p.profileId}: ${p.clipPaths.join(', ')}'), [
        'sarah: /voices/sarah-0.m4a, /voices/sarah-1.m4a',
        'mike: /voices/mike-0.m4a',
      ]);
      expect(c.voices!.labelFor, phoneVoiceLabel);
      expect(pipe.voiceNames, {'sarah': 'Sarah', 'mike': 'Mike'});
      expect((pipe.leadIn, pipe.names, pipe.references, pipe.linker, pipe.extraSentSeconds), (null, null, null, null, 0));
      expect(Directory('${work.path}/voice_run').existsSync(), isFalse, reason: 'no clips are cut or copied');
    });

    test('nobody ticked: the phone client as it is, no names', () async {
      final pipe = await build(const []);
      expect((pipe.client as LocalTranscriptionClient).voices, isNull);
      expect(pipe.voiceNames, isNull);
    });

    test('a clip that can’t be found: transcribed without voices rather than not at all', () async {
      final pipe = await build([person('sarah', 'Sarah', 1)], clipPath: (_) async => throw const FileSystemException('gone'));
      expect((pipe.client as LocalTranscriptionClient).voices, isNull);
      expect(pipe.voiceNames, isNull);
    });
  });
}
