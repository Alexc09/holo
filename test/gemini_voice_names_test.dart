// Gemini voice names (VoiceStrategy.namesFromGeneralModel): the speech
// model's labels take the people a general model gave the same words (it
// knows them only as "Person 1", "Person 2"…: no name leaves the phone). Text
// alignment and the 80% vote with fakes, the decorator (pinned labels,
// failure → unnamed, a retry doesn't resend the names request), a look-alike
// label split per segment through the linker and the finalizer, the cost
// estimate, and the manager running the real two-request flow over fake HTTP.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/gemini_voice_names_client.dart';
import 'package:holo/features/transcription/services/speaker_linker.dart';
import 'package:holo/features/transcription/services/voice_label_finalizer.dart';
import 'package:holo/features/voices/models/voice_matches.dart';
import 'package:holo/features/voices/providers/voice_providers.dart';
import 'package:holo/features/voices/services/voice_clip_store.dart';
import 'package:holo/features/voices/services/voice_labels.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'package:holo/features/voices/voice_limits.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/app_harness.dart';
import 'support/seed.dart';

TranscriptionSegment seg(String spk, String text, [double start = 0]) =>
    TranscriptionSegment(speaker: spk, start: start, end: start + 1, text: text);

NamedTurn turn(String who, String text) => (speaker: who, text: text);

/// Answers every piece with [reply]; throws [failFirst] once first.
class FakeSpeech implements TranscriptionClient {
  FakeSpeech(this.reply, {this.failFirst});

  final TranscriptionResult reply;
  TranscriptionException? failFirst;
  final sent = <String>[];

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    sent.add(filePath);
    final f = failFirst;
    if (f != null) {
      failFirst = null;
      throw f;
    }
    return reply;
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  @override
  int get maxChunkSeconds => 1200;

  @override
  int get maxConcurrentRequests => 4;

  @override
  int get maxUploadBytes => 100 << 20;
}

void main() {
  // What GeminiVoiceNamesClient passes: neutral label → profile id.
  const people = {'Person 1': 's1', 'Person 2': 'd1'};

  group('VoiceNameVote', () {
    test('E12: the vote off the UI isolate gives exactly the in-place result', () async {
      // ~3,000 words over 4 labels, a look-alike label, pinned and junk
      // labels, and a named transcript with ~8% of the words changed.
      final words = ['the', 'budget', 'venue', 'friday', 'we', 'can', 'ok', 'hotel', 'invite', 'deposit', '我', '们'];
      final labels = ['A', 'B', 'C', 'D', VoiceLabels.person('x9'), 'Unknown'];
      final who = ['Person 1', 'Person 2', 'Unknown 1', 'Person 1'];
      final segments = <TranscriptionSegment>[];
      final named = <NamedTurn>[];
      var n = 0;
      for (var i = 0; i < 300; i++) {
        final text = [for (var k = 0; k < 10; k++) words[(i * 7 + k * k + n++) % words.length]].join(' ');
        segments.add(seg(labels[i % labels.length], text, i.toDouble()));
        final changed = [
          for (final (k, w) in text.split(' ').indexed) (i + k) % 12 == 0 ? 'changed' : w,
        ].join(' ');
        named.add(turn(i % 6 == 2 ? who[(i ~/ 6) % 2] : who[i % 4], changed));
      }
      final inPlace = VoiceNameVote.speakersFor(segments, named, people);
      expect(inPlace.toSet().length, greaterThan(2), reason: 'the input names some labels');
      expect(await VoiceNameVote.speakersInBackground(segments, named, people), inPlace);
      expect(await VoiceNameVote.speakersInBackground(const [], const [], people), isEmpty);
    });

    test('tokens: lower case, no apostrophes, CJK per character', () {
      expect(VoiceNameVote.tokens("Don't STOP, Sarah's 2 cats."), ['dont', 'stop', 'sarahs', '2', 'cats']);
      expect(VoiceNameVote.tokens('我们 meet 明天'), ['我', '们', 'meet', '明', '天']);
    });

    test('matching blocks are difflib\'s (autojunk off)', () {
      // difflib.SequenceMatcher(None, a, b, autojunk=False).get_matching_blocks()
      List<String> w(String s) => s.split(' ');
      expect(VoiceNameVote.matchingBlocks(w('a b c d e f'), w('a x c d e y f')), [(0, 0, 1), (2, 2, 3), (5, 6, 1)]);
      expect(VoiceNameVote.matchingBlocks(w('the cat the dog'), w('dog the cat')), [(0, 1, 2)]);
      expect(VoiceNameVote.matchingBlocks(w('a b'), w('c d')), isEmpty);
      expect(VoiceNameVote.matchingBlocks(const [], w('a')), isEmpty);
    });

    test('a label takes the person most of its words carry (≥ 80%), matched by text not time', () {
      final segments = [
        seg('A', 'good morning everyone let us start', 0),
        seg('B', 'i called three hotels yesterday', 5),
        seg('A', 'how much cheaper is it', 9),
      ];
      // Different turn split, invented times, a word missing, labels in any
      // case and with stray spaces.
      final named = [
        turn('person 1', 'Good morning everyone, let us start.'),
        turn('Person 2', 'I called three hotels'),
        turn(' PERSON 1 ', 'How much cheaper is it?'),
      ];
      expect(VoiceNameVote.labelsFor(segments, named, people), {
        'A': VoiceLabels.person('s1'),
        'B': VoiceLabels.person('d1'),
      });
    });

    test('under 80%: unnamed; two real shares: look-alike; "Unknown" words vote for nobody', () {
      // A: 7 Sarah + 3 Dan words = 70% → split between two people.
      // B: 3 Dan + 2 Unknown = 60% Dan, the rest nobody → stays B.
      final segments = [
        seg('A', 'one two three four five six seven eight nine ten'),
        seg('B', 'red blue green pink grey'),
      ];
      final named = [
        turn('Person 1', 'one two three four five six seven'),
        turn('Person 2', 'eight nine ten red blue green'),
        turn('Unknown 1', 'pink grey'),
      ];
      expect(VoiceNameVote.labelsFor(segments, named, people), {
        'A': VoiceLabels.lookAlike(['s1', 'd1']),
      });
    });

    test('a look-alike label is named segment by segment (≥ 80% of the segment, at least 3 words)', () {
      // B holds Sarah (8 words) and Dan (8 words) → look-alike as a label.
      final segments = [
        seg('A', 'good morning everyone let us start'),
        seg('B', 'one two three four five six'), // all Sarah → Sarah
        seg('B', 'red blue green pink grey'), // all Dan → Dan
        seg('B', 'oak elm'), // Sarah, but only 2 words → stays a look-alike
        seg('B', 'cat dog cow hen'), // Dan 2, Sarah 2 → no 80% → look-alike
        seg('B', 'sun moon star'), // all Unknown → look-alike (nobody is no one)
      ];
      final named = [
        turn('Person 2', 'good morning everyone let us start'),
        turn('Person 1', 'one two three four five six'),
        turn('Person 2', 'red blue green pink grey'),
        turn('Person 1', 'oak elm'),
        turn('Person 2', 'cat dog'),
        turn('Person 1', 'cow hen'),
        turn('Unknown 1', 'sun moon star'),
      ];
      final alike = VoiceLabels.lookAlike(['s1', 'd1']);
      expect(VoiceNameVote.labelsFor(segments, named, people), {'A': VoiceLabels.person('d1'), 'B': alike});
      expect(VoiceNameVote.speakersFor(segments, named, people), [
        VoiceLabels.person('d1'),
        VoiceLabels.person('s1'),
        VoiceLabels.person('d1'),
        alike,
        alike,
        alike,
      ]);
    });

    test('a label with an 80% winner is named whole, even a segment the other person holds', () {
      // A: 9 Sarah + 1 Dan words = 90% Sarah; its 1-word Dan stretch stays Sarah.
      // C: 3 Dan + 2 Unknown, no look-alike → stays C, never split.
      final segments = [
        seg('A', 'one two three four five six seven eight'),
        seg('A', 'nine ten'),
        seg('C', 'red blue green pink grey'),
      ];
      final named = [
        turn('Person 1', 'one two three four five six seven eight nine'),
        turn('Person 2', 'ten red blue green'),
        turn('Unknown 1', 'pink grey'),
      ];
      expect(VoiceNameVote.speakersFor(segments, named, people), [
        VoiceLabels.person('s1'),
        VoiceLabels.person('s1'),
        'C',
      ]);
    });

    test('a voice the speech model split in two is joined; Unknown and pinned labels never vote', () {
      final segments = [seg('A', 'alpha beta gamma'), seg('C', 'delta epsilon'), seg('Unknown', 'zeta eta')];
      final named = [turn('Person 2', 'alpha beta gamma delta epsilon zeta eta')];
      expect(VoiceNameVote.labelsFor(segments, named, people), {
        'A': VoiceLabels.person('d1'),
        'C': VoiceLabels.person('d1'),
      });
    });
  });

  group('GeminiVoiceNamesClient', () {
    final raw = TranscriptionResult(
      fullText: 'Good morning everyone. I called three hotels.',
      segments: [seg('A', 'Good morning everyone.', 0), seg('B', 'I called three hotels.', 3)],
    );
    final picked = [
      (profileId: 's1', name: 'Sarah', clipPaths: ['/s.m4a']),
      (profileId: 'd1', name: 'Dan', clipPaths: ['/d.m4a']),
    ];

    test('matched labels come back pinned; text and times are the speech model\'s', () async {
      final asked = <String>[];
      final client = GeminiVoiceNamesClient(
        FakeSpeech(raw),
        picked,
        askNames: (piece) async {
          asked.add(piece);
          return (
            turns: [turn('Person 1', 'good morning everyone'), turn('Unknown 1', 'i called three hotels')],
            inputTokens: 1000,
            outputTokens: 200,
            cacheReadTokens: 3000,
          );
        },
      );
      final r = await client.transcribe('/piece1.m4a');
      expect(asked, ['/piece1.m4a']);
      expect(r.segments.map((s) => s.speaker), [VoiceLabels.person('s1'), 'B']);
      expect(r.segments.map((s) => s.start), [0, 3]);
      expect(r.fullText, raw.fullText);
      expect((client.namesInputTokens, client.namesOutputTokens, client.namesCacheReadTokens, client.namesRequests),
          (1000, 200, 3000, 1));
      // The implicit cache hit is billed at the cache-read rate, not as input.
      expect(client.namesCostUsd,
          ApiPricing.calculateChatCost(AppConstants.geminiFlash, 1000, 200) +
              ApiPricing.calculateCacheCost(AppConstants.geminiFlash, 0, 3000));
      expect(client.namesCostUsd, lessThan(ApiPricing.calculateChatCost(AppConstants.geminiFlash, 4000, 200)));
    });

    test('one speech label holding two people comes back split; linking and lettering treat the parts as people',
        () async {
      // Piece 1: label A holds both Sarah and Dan (look-alike as a label).
      final piece1 = TranscriptionResult(
        fullText: '',
        segments: [
          seg('A', 'we booked the venue for friday', 0),
          seg('A', 'great i will send the invites today', 4),
          seg('A', 'ok', 8),
          seg('B', 'can we keep the budget under two thousand', 10),
        ],
      );
      final client = GeminiVoiceNamesClient(
        FakeSpeech(piece1),
        picked,
        askNames: (_) async => (
          turns: [
            turn('Person 1', 'We booked the venue for Friday.'),
            turn('Person 2', 'Great, I will send the invites today. OK.'),
            turn('Unknown 1', 'Can we keep the budget under two thousand?'),
          ],
          inputTokens: 1,
          outputTokens: 1,
          cacheReadTokens: 0,
        ),
      );
      final r1 = await client.transcribe('/p1.m4a');
      final sarah = VoiceLabels.person('s1'), dan = VoiceLabels.person('d1');
      final alike = VoiceLabels.lookAlike(['s1', 'd1']);
      // "ok" is one word: too few to name, so it keeps the look-alike.
      expect(r1.segments.map((s) => s.speaker), [sarah, dan, alike, 'B']);

      // Piece 2 (as the speech model labels it on its own), then the linker
      // and the finalizer as the pipeline runs them.
      final piece2 = TranscriptionResult(
        fullText: '',
        segments: [
          TranscriptionSegment(speaker: 'A', start: 0, end: 5, text: 'the caterer wants a deposit'),
          TranscriptionSegment(speaker: dan, start: 5, end: 9, text: 'i can pay it this week'),
        ],
      );
      final linked = SpeakerLinker.compose(
        [r1, piece2],
        const [RawBoundary({'A': 'B'}, {}, 0.9, null)],
        chunkStartSec: [0, 1200],
        threshold: 0.8,
        source: 'llm',
      );
      expect(linked.chunks[1].segments.map((s) => s.speaker), ['B', dan]);
      expect(linked.links.speakers, [sarah, dan, alike, 'B']);
      expect(linked.links.boundaries.single.newSpeakers, isEmpty);
      expect(linked.links.unlinked, isEmpty);

      final (out, matches) = VoiceLabelFinalizer.finalize(
        TranscriptionResult(
          fullText: '',
          segments: [...linked.chunks[0].segments, ...linked.chunks[1].segments],
          speakerLinks: linked.links,
        ),
        const {'s1': 'Sarah', 'd1': 'Dan'},
      );
      // Unnamed first (the look-alike, then B), then the people.
      expect(out.segments.map((s) => s.speaker), ['C', 'D', 'A', 'B', 'B', 'D']);
      expect(out.segments.map((s) => s.label), ['Sarah', 'Dan', null, null, null, 'Dan']);
      expect(matches.matched, {
        'C': const VoiceMatch(profileId: 's1', name: 'Sarah'),
        'D': const VoiceMatch(profileId: 'd1', name: 'Dan'),
      });
      expect(matches.lookAlike, {
        'A': ['Dan', 'Sarah'],
      });
      expect(out.speakerLinks!.speakers, ['C', 'D', 'A', 'B']);
    });

    test('the names request failing leaves the piece unnamed, never fails it', () async {
      final client = GeminiVoiceNamesClient(FakeSpeech(raw), picked, askNames: (_) async => throw Exception('500'));
      final r = await client.transcribe('/piece1.m4a');
      expect(r.segments.map((s) => s.speaker), ['A', 'B']);
      expect(client.namesFailures, 1);
      expect(client.namesRequests, 0);
    });

    test('a names request that failed for one of two parts, or can’t be read, is said and its tokens counted once',
        () async {
      GeminiVoiceNamesClient client(Set<String> failing, {Object? error}) => GeminiVoiceNamesClient(
            FakeSpeech(raw),
            picked,
            askNames: (piece) async => failing.contains(piece)
                ? throw error ?? Exception('500')
                : (
                    turns: [turn('Person 1', 'good morning everyone')],
                    inputTokens: 10,
                    outputTokens: 2,
                    cacheReadTokens: 1,
                  ),
          );
      final fine = client({});
      expect((await fine.transcribe('/p1.m4a')).voicesMissed, isFalse);
      expect(fine.voicesMissed, isFalse);

      final partly = client({'/p2.m4a'});
      expect((await partly.transcribe('/p1.m4a')).voicesMissed, isFalse);
      final missed = await partly.transcribe('/p2.m4a');
      expect((missed.voicesMissed, missed.fullText, missed.segments.length), (true, raw.fullText, 2));
      expect(partly.voicesMissed, isTrue);
      expect((partly.namesInputTokens, partly.namesRequests), (10, 1), reason: 'only the answered one is paid');

      final unreadable = client({'/p1.m4a'},
          error: const UnreadableNamesException(
              (text: '[{', inputTokens: 700, outputTokens: 90, cacheReadTokens: 5), FormatException('cut off')));
      expect((await unreadable.transcribe('/p1.m4a')).voicesMissed, isTrue);
      expect((unreadable.namesInputTokens, unreadable.namesOutputTokens, unreadable.namesCacheReadTokens),
          (700, 90, 5));
    });

    test('a silent part whose names request failed has no names to miss', () async {
      final client = GeminiVoiceNamesClient(FakeSpeech(TranscriptionResult(fullText: '', segments: const [])), picked,
          askNames: (_) async => throw Exception('500'));
      await client.transcribe('/p.m4a');
      expect(client.voicesMissed, isFalse);
    });

    test('a retried speech request does not send the names request again', () async {
      var asks = 0;
      final speech = FakeSpeech(raw, failFirst: TranscriptionException('timeout', isRetryable: true));
      final client = GeminiVoiceNamesClient(
        speech,
        picked,
        askNames: (_) async {
          asks++;
          return (turns: [turn('Person 2', 'i called three hotels')], inputTokens: 1, outputTokens: 1, cacheReadTokens: 0);
        },
      );
      await expectLater(client.transcribe('/p.m4a'), throwsA(isA<TranscriptionException>()));
      final r = await client.transcribe('/p.m4a');
      expect(asks, 1);
      expect(speech.sent, ['/p.m4a', '/p.m4a']);
      expect(r.segments.last.speaker, VoiceLabels.person('d1'));
    });

    test('the prompt: each clip labelled Person 1, 2…, then the piece, then the instruction; no names', () {
      final parts = GeminiVoiceNamesClient.buildParts(
        picked,
        [
          [
            {'inline_data': 's'},
          ],
          [
            {'inline_data': 'd'},
          ],
        ],
        {'file_data': 'piece'},
      );
      expect(parts.map((x) => x['text'] ?? x.keys.single).toList().sublist(0, 7), [
        'Voice samples of known people. Each sample is one person speaking alone.',
        'Voice sample 1 of Person 1:',
        'inline_data',
        'Voice sample 1 of Person 2:',
        'inline_data',
        'The recording to transcribe:',
        'file_data',
      ]);
      expect(parts.last['text'], contains('(Person 1, Person 2)'));
      expect(jsonEncode(parts), isNot(anyOf(contains('Sarah'), contains('Dan'))), reason: 'names stay on the phone');
      expect(GeminiVoiceNamesClient.parseTurns('[{"speaker":"Person 1","start":1,"end":2,"text":"hi"}]'), [
        (speaker: 'Person 1', text: 'hi'),
      ]);
    });
  });

  test('cost estimate: audio + clips + prompt in, 1550 answer tokens a minute out (the 20-minute live run)', () {
    // 1500 s in 1200 s pieces = 2 requests, 20 s of clips in each.
    expect(
      GeminiVoiceNamesClient.estimateCostUsd(recordingSec: 1500, clipSeconds: 20, chunkSeconds: 1200),
      ApiPricing.calculateChatCost(AppConstants.geminiFlash, (1500 + 2 * 20) * 25 + 2 * 200, 25 * 1550),
    );
    expect(GeminiVoiceNamesClient.estimateCostUsd(recordingSec: 60, clipSeconds: 5, chunkSeconds: 1200, model: 'x'), isNull);
  });

  test('Gemini uses the general-model names; the others are unchanged', () {
    expect(voiceStrategyFor(ApiProvider.gemini), VoiceStrategy.namesFromGeneralModel);
    expect(voiceStrategyFor(ApiProvider.openai), VoiceStrategy.nativeReferences);
    expect(voiceStrategyFor(ApiProvider.meta), VoiceStrategy.leadIn);
    expect(voiceStrategyFor(ApiProvider.deepgram), VoiceStrategy.leadIn);
  });

  group('BackgroundTranscriptionManager on Gemini with a person picked', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final http = useFakeHttp();
    late Directory tmp;
    late AppDatabase db;
    late ProviderContainer container;
    late String sarahId;
    late FakeReply Function(FakeRequestLog r) onGenerate;

    Map<String, dynamic> word(String text, String spk, double s) => {
      'type': 'word_info',
      'text': text,
      'speaker': spk,
      'start_offset': '${s}s',
      'end_offset': '${s + 0.4}s',
    };

    FakeReply gemini(FakeRequestLog r) {
      final path = r.uri.path;
      if (path == '/upload/v1beta/files' && !r.uri.hasQuery) {
        return FakeReply.json(
          200,
          {},
          headers: {'x-goog-upload-url': 'https://generativelanguage.googleapis.com/upload/v1beta/files?upload_id=u1'},
        );
      }
      if (r.uri.hasQuery) {
        return FakeReply.json(200, {
          'file': {
            'name': 'files/abc',
            'uri': 'https://generativelanguage.googleapis.com/v1beta/files/abc',
            'state': 'ACTIVE',
          },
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
                  'text': 'Good morning everyone. I called three hotels.',
                  'annotations': [
                    for (final (i, w) in ['Good', 'morning', 'everyone.'].indexed) word(w, 'spk:0', i * 0.5),
                    for (final (i, w) in ['I', 'called', 'three', 'hotels.'].indexed) word(w, 'spk:1', 3 + i * 0.5),
                  ],
                },
              ],
            },
          ],
        });
      }
      if (path.endsWith(':generateContent')) return onGenerate(r);
      if (path == '/v1beta/files/abc' && r.method == 'DELETE') return FakeReply.json(200, {});
      return FakeReply.json(404, {'error': 'unexpected ${r.method} ${r.uri}'});
    }

    setUp(() async {
      mockStorage(prefs: {'data_use_consent': true, 'auto_tag': false}, keys: {'gemini_api_key': 'AIzaVOICE${'x' * 30}'});
      http.reset(gemini);
      tmp = await Directory.systemTemp.createTemp('vn_mgr_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tmp.path,
      );
      final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(512, 7));
      db = memoryDb();
      final repo = VoiceProfileRepository(
        db,
        store: VoiceClipStore(root: () async => Directory(p.join(tmp.path, 'voices'))),
      );
      container = dbContainer(db, [voiceRepositoryProvider.overrideWithValue(repo)]);
      await seedRecording(db, 'r1', title: 'Hi', audioPath: audio.path, durationMs: 5000, fileSize: 512);
      final sarah = await repo.createPerson('Sarah');
      sarahId = sarah.id;
      final clip = File(p.join(tmp.path, 'clip.m4a'))..writeAsBytesSync(List.filled(64, 3));
      await repo.addClip(sarahId, audioPath: clip.path, durationMs: 5000, source: VoiceClipSource.recording);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
      await tmp.delete(recursive: true);
    });

    Future<List<String>> run() async {
      final m = container.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('r1', voiceProfileIds: [sarahId]);
      await m.getTask('r1')!.future;
      final t = (await db.getTranscriptForRecording('r1'))!;
      return [for (final s in await db.getSegments(t.id)) s.speakerLabel];
    }

    test('two requests per piece: Transcribe on the plain piece, Flash with the clips names Sarah', () async {
      onGenerate = (_) => FakeReply.json(200, {
        'candidates': [
          {
            'content': {
              'parts': [
                {
                  'text': jsonEncode([
                    {'speaker': 'Person 1', 'start': 40, 'end': 42, 'text': 'Good morning everyone.'},
                    {'speaker': 'Unknown 1', 'start': 43, 'end': 45, 'text': 'I called three hotels.'},
                  ]),
                },
              ],
            },
            'finishReason': 'STOP',
          },
        ],
        'usageMetadata': {'promptTokenCount': 300, 'candidatesTokenCount': 80, 'thoughtsTokenCount': 20},
      });
      final labels = await run();
      final interaction = http.requests.singleWhere((r) => r.uri.path == '/v1beta/interactions');
      expect(jsonDecode(interaction.body)['input'], hasLength(1), reason: 'Transcribe gets the plain piece only');
      final flash = http.requests.singleWhere((r) => r.uri.path.endsWith(':generateContent'));
      expect(flash.uri.path, contains(AppConstants.geminiFlash));
      expect(
        flash.body,
        allOf(contains('Voice sample 1 of Person 1:'), contains('inline_data'), contains('file_data')),
      );
      expect(flash.body, isNot(contains('Sarah')), reason: 'the name stays on the phone');
      expect(labels.first, 'Sarah');
      expect(labels.last, isNot('Sarah'));
      final logs = await db.select(db.usageLogs).get();
      final names = logs.singleWhere((l) => l.model == AppConstants.geminiFlash);
      expect((names.operationType, names.inputTokens, names.outputTokens), ('speaker_link', 300, 100));
      expect(names.costUsd, ApiPricing.calculateChatCost(AppConstants.geminiFlash, 300, 100));
    });

    test('Flash refusing (400) still gives the transcript, unnamed, with no Flash cost logged', () async {
      onGenerate = (_) => FakeReply.json(400, {
        'error': {'code': 400, 'message': 'bad request', 'status': 'FAILED_PRECONDITION'},
      });
      final labels = await run();
      expect(labels, hasLength(2));
      expect(labels, isNot(contains('Sarah')));
      final logs = await db.select(db.usageLogs).get();
      expect(logs.where((l) => l.model == AppConstants.geminiFlash), isEmpty);
      expect(logs.where((l) => l.operationType == 'transcription'), hasLength(1));
    });
  });
}
