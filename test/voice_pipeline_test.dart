// P4: voice profiles in the transcription pipeline. The lead-in decorator
// over a fake provider across two chunks, the linker keeping known voices,
// OpenAI's native references, Gemini's turn breaks, and the manager
// saving the pick.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/speaker_linker.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';
import 'package:holo/features/transcription/services/voice_lead_in_client.dart';
import 'package:holo/features/voices/models/voice_matches.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/services/voice_labels.dart';
import 'package:holo/features/voices/services/voice_lead_in.dart';

import 't1_fake_http.dart';

TranscriptionSegment seg(String spk, double start, double end, String text) =>
    TranscriptionSegment(speaker: spk, start: start, end: end, text: text);

TranscriptionResult result(List<TranscriptionSegment> segs) =>
    TranscriptionResult(fullText: segs.map((s) => s.text).join(' '), segments: segs);

/// A provider that answers each piece from [replies], keyed by the source
/// chunk the piece was built from.
class FakeProvider implements TranscriptionClient {
  FakeProvider(this.replies, {this.maxChunkSeconds = 300});

  final Map<String, TranscriptionResult> replies;

  /// Rebuilt piece → the chunk it came from (filled by the test's prepend).
  final sourceOf = <String, String>{};
  final sent = <String>[];

  @override
  final int maxChunkSeconds;

  @override
  int get maxConcurrentRequests => 4;

  @override
  int get maxUploadBytes => 10 * 1024 * 1024;

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    sent.add(filePath);
    return replies[sourceOf[filePath]]!;
  }
}

/// OpenAI-like: records the references and answers with [reply].
class FakeReferenceProvider implements SpeakerReferenceTranscriptionClient {
  FakeReferenceProvider(this.reply, {this.rejectReferences = false});

  final TranscriptionResult reply;
  final bool rejectReferences;
  final calls = <List<SpeakerReference>?>[];

  @override
  int get maxSpeakerReferences => 4;

  @override
  Future<TranscriptionResult> transcribe(String filePath,
      {void Function(double progress)? onUploadProgress, List<SpeakerReference>? knownSpeakers}) async {
    calls.add(knownSpeakers);
    if (rejectReferences && knownSpeakers != null) throw TranscriptionException('bad reference', statusCode: 400);
    return reply;
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  @override
  int get maxChunkSeconds => 300;

  @override
  int get maxConcurrentRequests => 15;

  @override
  int get maxUploadBytes => 24 * 1024 * 1024;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  final sarah = VoiceLabels.person('s1');
  const names = {'s1': 'Sarah'};
  // Sarah's 4 s clip at 0–4 s, then 3 s of silence: the recording starts at 7 s.
  final plan = LeadInPlan.compute([
    (profileId: 's1', clipSamples: [24000 * 4]),
  ]);
  final leadIn = VoiceLeadIn(wavPath: '/unused/lead_in.wav', plan: plan, names: names);

  group('VoiceLeadInClient', () {
    test('two chunks: Sarah is named in both, though the provider gave her clip a different letter each time',
        () async {
      final tmp = await Directory.systemTemp.createTemp('vp_pipe_');
      addTearDown(() => tmp.delete(recursive: true));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(4000, 1));
      await db.insertRecording(RecordingsCompanion.insert(
          id: 'r1', title: 'Offsite', audioFilePath: audio.path, durationMs: const Value(400000)));
      final c0 = p.join(tmp.path, 'c0.m4a'), c1 = p.join(tmp.path, 'c1.m4a');
      for (final c in [c0, c1]) {
        File(c).writeAsBytesSync([1]);
      }

      final provider = FakeProvider({
        // Chunk 1: the clip is "A", and Sarah opens the meeting as "A".
        c0: result([
          seg('A', 0.2, 3.8, 'Hi, this is Sarah with my voice sample.'),
          seg('A', 7.5, 10, 'Welcome everyone.'),
          seg('B', 10.5, 13, 'Thanks, Sarah.'),
        ]),
        // Chunk 2: the other person speaks first, so the clip is "B" now.
        c1: result([
          seg('B', 0.3, 3.7, 'Hi, this is Sarah with my voice sample.'),
          seg('A', 7.2, 9, 'Next item is the budget.'),
          seg('B', 9.5, 12, 'I agree with that.'),
        ]),
      });
      final client = VoiceLeadInClient.wrap(provider, leadIn,
          workDir: tmp.path,
          prependForTest: (chunk, out) async {
            File(out).writeAsBytesSync([2]);
            provider.sourceOf[out] = chunk;
          })!;
      final prompts = <String>[];
      final linker = SpeakerLinker(
        model: 'm',
        voiceNames: names,
        send: (prompt) async {
          prompts.add(prompt);
          return (text: '{"mapping": {"A": "B"}, "new": [], "cues": [], "confidence": 0.9}', inputTokens: 10, outputTokens: 5);
        },
      );
      final partialSpeakers = <String>[];

      final out = await TranscriptionService(splitAudioForTest: (_, durationSec, chunkSec) async {
        expect((durationSec, chunkSec), (400, 300 - 7 - 30), reason: 'the chunk shrinks by the lead-in + slack');
        return [c0, c1];
      }).transcribe(
        audio.path,
        client,
        database: db,
        recordingId: 'r1',
        durationMs: 400000,
        speakerLinker: linker,
        voiceNames: names,
        onPartialSegments: (segs, _, _, _) => partialSpeakers.addAll(segs.map((s) => s.speaker)),
      );

      // Saved: the other person is "A", Sarah "B" (named), in both chunks.
      final t = (await db.getTranscriptForRecording('r1'))!;
      final segs = await db.getSegments(t.id);
      expect([for (final s in segs) (s.speakerId, s.speakerLabel, s.segmentText)], [
        ('B', 'Sarah', 'Welcome everyone.'),
        ('A', 'A', 'Thanks, Sarah.'),
        ('A', 'A', 'Next item is the budget.'),
        ('B', 'Sarah', 'I agree with that.'),
      ]);
      expect([for (final s in segs) s.startMs], [500, 3500, 263200, 265500], reason: 'times without the lead-in');
      expect(t.fullText, isNot(contains('voice sample')));
      expect(VoiceMatches.decode(t.voiceMatches).matched, {'B': const VoiceMatch(profileId: 's1', name: 'Sarah')});
      final links = SpeakerLinks.decode(t.speakerLinks)!;
      expect(links.speakers, ['B', 'A']);
      expect(links.unlinked, isEmpty);
      expect(out.segments.length, 4);

      // The linker saw Sarah by name, was asked only about the letters.
      expect(prompts.single, contains('Sarah: Welcome everyone.'));
      expect(prompts.single, contains('PART 1 (speakers: B)'));
      expect(prompts.single, isNot(contains('vp:')));
      // The live text showed names, never vp: labels.
      expect(partialSpeakers, contains('Sarah'));
      expect(partialSpeakers.where((s) => s.startsWith('vp')), isEmpty);
      // One lead-in per request; the rebuilt pieces were deleted.
      expect(client.sentSeconds, 2 * plan.seconds);
      expect(provider.sent.where((f) => File(f).existsSync()), isEmpty);
    });

    test('limits shrink by the lead-in; no room for the recording → null (too many people)', () {
      final c = VoiceLeadInClient.wrap(FakeProvider(const {}), leadIn, workDir: '/tmp')!;
      expect(c.maxChunkSeconds, 300 - 7 - 30);
      expect(c.maxUploadBytes, 10 * 1024 * 1024 - 7 * 8000);
      final wav = VoiceLeadInClient.wrap(FakeProvider(const {}), leadIn, workDir: '/tmp', extension: '.wav')!;
      expect(wav.maxUploadBytes, 10 * 1024 * 1024 - 7 * 48000);
      expect(VoiceLeadInClient.wrap(FakeProvider(const {}, maxChunkSeconds: 90), leadIn, workDir: '/tmp'), isNull);
      expect(tooManyVoicesMessage('Meta'), 'Too many people picked for Meta. Pick fewer.');
    });

    test('Gemini turn breaks sit in the middle of every silence', () {
      final two = LeadInPlan.compute([
        (profileId: 's1', clipSamples: [24000 * 4, 24000 * 2]),
        (profileId: 'm1', clipSamples: [24000 * 3]),
      ]);
      // s1: 0–4, 5–7; m1: 10–13; recording at 16.
      expect(VoiceLeadInClient.turnBreaks(two), [4.5, 8.5, 14.5]);
    });
  });

  group('SpeakerLinker with known voices', () {
    final mike = VoiceLabels.person('m1');

    test('compose: known voices are themselves in every chunk, never new, never unlinked', () {
      final chunks = [
        result([seg(sarah, 0, 3, 'a b'), seg('A', 3, 6, 'c d')]),
        result([seg('A', 0, 3, 'e f'), seg(sarah, 3, 4, 'g'), seg('B', 4, 9, 'h i')]),
        result([seg(mike, 0, 1, 'j'), seg('A', 1, 5, 'k l')]),
      ];
      final r = SpeakerLinker.compose(chunks, const [
        RawBoundary({'A': 'A'}, {'B'}, 0.3, null), // uncertain: B goes to unlinked
        RawBoundary({'A': 'B'}, {}, 0.9, null),
      ], chunkStartSec: [0, 600, 1200], threshold: 0.8, source: 'llm');

      expect([for (final c in r.chunks) [for (final s in c.segments) s.speaker]], [
        [sarah, 'A'],
        ['A', sarah, 'B'], // Sarah speaks 1 s here: still Sarah, not Unknown
        [mike, 'B'], // Mike first heard in chunk 3, under 2 s
      ]);
      expect(r.links.speakers, [sarah, 'A', 'B', mike]);
      expect(r.links.boundaries[0].newSpeakers, ['B']);
      expect(r.links.boundaries[1].newSpeakers, isEmpty);
      expect(r.links.unlinked, ['B']);
    });

    test('link: a side with only known voices needs no question', () async {
      var asked = 0;
      final linker = SpeakerLinker(
        model: 'm',
        voiceNames: names,
        send: (_) async {
          asked++;
          return (text: '{}', inputTokens: 0, outputTokens: 0);
        },
      );
      final r = await linker.link([
        result([seg(sarah, 0, 5, 'hello there')]),
        result([seg(sarah, 0, 5, 'more words'), seg('A', 5, 9, 'and mine')]),
      ], chunkStartSec: [0, 600]);
      expect(asked, 0);
      expect(r.links.speakers, [sarah, 'A']);
      expect(r.links.boundaries.single.uncertain, isFalse);
    });

    test('the model mapping a known voice is ignored', () {
      final raw = SpeakerLinker.parseResponse('{"mapping": {"Sarah": "A", "A": "Sarah"}, "confidence": 0.9}',
          prevSpeakers: SpeakerLinker.unpinned([sarah, 'A']), nextSpeakers: SpeakerLinker.unpinned(['A', sarah]));
      expect(raw.mapping, isEmpty);
      expect(raw.newSpeakers, {'A'});
    });

    test('displayLabel: names for known voices, "or" for look-alikes, the rest as is', () {
      const both = {'s1': 'Sarah', 'm1': 'Mike'};
      expect(SpeakerLinker.displayLabel(sarah, both), 'Sarah');
      expect(SpeakerLinker.displayLabel(VoiceLabels.lookAlike(['s1', 'm1']), both), 'Mike or Sarah');
      expect(SpeakerLinker.displayLabel('B', both), 'B');
      expect(SpeakerLinker.displayLabel(VoiceLabels.person('gone'), both), 'Known voice');
    });

    test('a prompt without known voices is unchanged', () {
      final a = result([seg('A', 0, 2, 'hello Dan'), seg('B', 2, 4, 'hi Sam')]);
      expect(SpeakerLinker.buildPrompt(a, a), isNot(contains('recognised by their voice')));
      expect(SpeakerLinker.buildPrompt(a, a), SpeakerLinker.buildPrompt(a, a, names: names));
    });
  });

  group('VoiceReferencesClient (OpenAI)', () {
    final refs = [(profileId: 's1', path: '/clips/s.m4a'), (profileId: 'm1', path: '/clips/m.m4a')];

    test('every request carries vp1, vp2…; they come back as the people', () async {
      final inner = FakeReferenceProvider(result([seg('vp2', 0, 2, 'one'), seg('A', 2, 4, 'two'), seg('vp1', 4, 6, 'three')]));
      final client = VoiceReferencesClient(inner, refs);
      final r = await client.transcribe('/chunk.m4a');
      expect([for (final s in r.segments) s.speaker], [VoiceLabels.person('m1'), 'A', sarah]);
      expect([for (final k in inner.calls.single!) (k.name, k.filePath)], [('vp1', '/clips/s.m4a'), ('vp2', '/clips/m.m4a')]);
      expect(client is SpeakerReferenceTranscriptionClient, isFalse, reason: 'no in-recording two-wave references');
    });

    test('references stay under 10 s: OpenAI refuses an m4a of exactly 10.0 s', () async {
      expect(VoiceReferencesClient.maxReferenceMs, 9500);
      VoicePerson person(String id, List<int> clipMs) => VoicePerson(
            profile: VoiceProfile(id: id, name: id, colorIndex: 0, sortOrder: 0, createdAt: DateTime(2026, 11, 21)),
            clips: [
              for (var i = 0; i < clipMs.length; i++)
                ProfileClip(
                  id: '$id-$i',
                  profileId: id,
                  fileName: '$id/$i.m4a',
                  durationMs: clipMs[i],
                  source: VoiceClipSource.recording,
                  orderIndex: i,
                  createdAt: DateTime(2026, 11, 21),
                ),
            ],
          );
      // A clip of exactly 9.5 s goes as it is (a longer one is cut to 9.5 s).
      final out = await VoiceReferencesClient.prepare([person('s1', [3000, 9500])],
          workDir: '/tmp', clipPath: (c) async => '/clips/${c.fileName}');
      expect(out, [(profileId: 's1', path: '/clips/s1/1.m4a')]);
    });

    test('references refused (400): sent again without them', () async {
      final inner = FakeReferenceProvider(result([seg('A', 0, 2, 'one')]), rejectReferences: true);
      final client = VoiceReferencesClient(inner, refs);
      final r = await client.transcribe('/chunk.m4a');
      expect(r.segments.single.speaker, 'A');
      expect(inner.calls.length, 2);
      expect(inner.calls.last, isNull);
      expect(client.referencesRejected, isTrue);
    });
  });

  group('Gemini', () {
    test('a turn breaks at a lead-in silence even when the voice goes on', () {
      Map<String, dynamic> word(String text, double start) =>
          {'type': 'word_info', 'text': text, 'speaker': 'spk:0', 'start_offset': '${start}s', 'end_offset': '${start + 0.4}s'};
      final json = {
        'steps': [
          {
            'type': 'model_output',
            'content': [
              {
                'type': 'text',
                'text': 'Hi Sarah here Welcome all',
                'annotations': [word('Hi', 0.2), word('Sarah', 0.7), word('here', 1.2), word('Welcome', 7.3), word('all', 7.8)],
              }
            ],
          }
        ],
      };
      expect(GeminiClient.parseTranscript(json).segments, hasLength(1));
      final split = GeminiClient.parseTranscript(json, breaks: VoiceLeadInClient.turnBreaks(plan));
      expect([for (final s in split.segments) (s.speaker, s.text)], [('A', 'Hi Sarah here'), ('A', 'Welcome all')]);
    });
  });

  group('BackgroundTranscriptionManager', () {
    final http = FakeHttp();
    late Directory tmp;
    late AppDatabase db;
    late ProviderContainer container;

    setUp(() async {
      HttpOverrides.global = http;
      SharedPreferences.setMockInitialValues({'data_use_consent': true, 'auto_tag': false});
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-vp'});
      KeyHealth.resetForTest();
      http.requests.clear();
      http.handler = (r) => FakeReply.json(200, {
            'text': 'Hello.',
            'segments': [
              {'speaker': 'A', 'start': 0.0, 'end': 1.0, 'text': 'Hello.'},
            ],
          });
      tmp = await Directory.systemTemp.createTemp('vp_mgr_');
      final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(512, 7));
      db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
      await db.insertRecording(RecordingsCompanion.insert(
          id: 'r1', title: 'Hi', audioFilePath: audio.path, durationMs: const Value(1000), fileSize: const Value(512)));
    });

    tearDown(() async {
      container.dispose();
      await db.close();
      await tmp.delete(recursive: true);
    });

    Future<void> run({List<String>? ids}) async {
      final m = container.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('r1', voiceProfileIds: ids);
      await m.getTask('r1')!.future;
    }

    test('the pick is saved; people who no longer exist leave today\'s path unchanged', () async {
      await run(ids: ['deleted-person']);
      expect(jsonDecode((await db.getRecording('r1'))!.voicePick!), ['deleted-person']);
      final t = (await db.getTranscriptForRecording('r1'))!;
      expect(t.voiceMatches, isNull);
      expect((await db.getSegments(t.id)).single.speakerLabel, 'A');
      expect(http.requests.single.body, isNot(contains('known_speaker')));
    });

    test('Skip / nobody saved ([]) is stored as an empty pick', () async {
      await db.setVoicePick('r1', const ['s1']);
      await run(ids: const []);
      expect((await db.getRecording('r1'))!.voicePick, '[]');
      expect((await db.getTranscriptForRecording('r1'))!.voiceMatches, isNull);
    });

    test('no pick given keeps the stored one', () async {
      await db.setVoicePick('r1', const []);
      await run();
      expect((await db.getRecording('r1'))!.voicePick, '[]');
    });
  });
}
