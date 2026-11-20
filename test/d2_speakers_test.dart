import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/features/transcription/services/reference_extractor.dart';
import 'package:holo/features/transcription/services/speaker_linker.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';

/// Real `diarized_json` replies, parsed like OpenAIClient.
TranscriptionResult fixture(String name) {
  final data = jsonDecode(File('test/fixtures/speakers/$name.json').readAsStringSync())
      as Map<String, dynamic>;
  return TranscriptionResult(
    fullText: data['text'] as String,
    segments: [
      for (final s in data['segments'] as List)
        TranscriptionSegment(
          speaker: s['speaker'] as String,
          start: (s['start'] as num).toDouble(),
          end: (s['end'] as num).toDouble(),
          text: s['text'] as String,
        ),
    ],
  );
}

TranscriptionResult synthetic(List<(String, double, double)> segs) => TranscriptionResult(
      fullText: '',
      segments: [
        for (final s in segs) TranscriptionSegment(speaker: s.$1, start: s.$2, end: s.$3, text: '${s.$1} talks'),
      ],
    );

List<String> labels(TranscriptionResult r) => [for (final s in r.segments) s.speaker];

List<String> swapped(List<String> l) => [for (final s in l) s == 'A' ? 'B' : (s == 'B' ? 'A' : s)];

/// Three cues backing the A↔B flip between fixtures c1 and c2 (each quote
/// is on one side only), so the linker may be confident.
const flipCues = '"cues":['
    '{"type":"named","part2":"B","part1":"A","quote":"thanks, Daniel"},'
    '{"type":"named","part2":"A","part1":"B","quote":"Sure, Samantha"},'
    '{"type":"answer","part2":"A","part1":"B","quote":"pricing sheet"}]';

/// A linker whose "model" always gives [answer].
SpeakerLinker fakeLinker(String answer, {List<String>? prompts}) => SpeakerLinker(
      model: 'test-model',
      send: (prompt) async {
        prompts?.add(prompt);
        return (text: answer, inputTokens: 100, outputTokens: 20);
      },
    );

/// Records every chunk request.
class Calls {
  final list = <({int index, List<String>? refs, int startedWhileRunning})>[];
  int running = 0;

  Future<TranscriptionResult> call(
    int index,
    List<SpeakerReference>? refs,
    TranscriptionResult Function(int index, List<SpeakerReference>? refs) reply,
  ) async {
    list.add((index: index, refs: refs?.map((r) => r.name).toList(), startedWhileRunning: running));
    running++;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    running--;
    return reply(index, refs);
  }

  List<String>? refsFor(int index) => list.lastWhere((c) => c.index == index).refs;
}

Future<Map<String, SpeakerReference>> planRefs(int i, TranscriptionResult chunk) async => {
      for (final s in ReferenceExtractor.plan(chunk).keys) s: SpeakerReference(name: s, filePath: '/x/$i$s.m4a'),
    };

void main() {
  group('ReferenceExtractor.plan', () {
    test('longest single-speaker segment per speaker (real chunks)', () {
      final c1 = ReferenceExtractor.plan(fixture('c1'));
      expect(c1.keys, ['A', 'B']);
      expect(c1['A']!.spans.single.start, closeTo(0.95, 1e-9));
      expect(c1['A']!.spans.single.end, closeTo(3.95, 1e-9));
      expect(c1['B']!.spans.single.start, closeTo(6.15, 1e-9));
      expect(c1['B']!.spans.single.end, closeTo(10.7, 1e-9));

      final c2 = ReferenceExtractor.plan(fixture('c2'));
      expect(c2['A']!.spans.single.start, closeTo(8.8, 1e-9));
      expect(c2['B']!.spans.single.start, closeTo(4.9, 1e-9));
    });

    test('clips to 9.5 s, concatenates short turns, skips < 2 s and Unknown', () {
      expect(ReferenceExtractor.maxSeconds, 9.5, reason: 'OpenAI refuses an m4a of exactly 10.0 s');
      final plans = ReferenceExtractor.plan(synthetic([
        ('A', 0, 14), // long → 0–9.5
        ('C', 20, 21), ('C', 22, 22.8), ('C', 30, 30.5), // 2.3 s in pieces
        ('D', 40, 41.5), // 1.5 s total → skipped
        ('Unknown', 50, 60),
      ]));
      expect(plans['A']!.spans, [const ClipSpan(0, 9.5)]);
      expect(plans['C']!.spans.length, 3);
      expect(plans['C']!.totalSeconds, closeTo(2.3, 1e-9));
      expect(plans.containsKey('D'), isFalse);
      expect(plans.containsKey('Unknown'), isFalse);
    });

    test('concatenation stops at 9.5 s', () {
      final plans = ReferenceExtractor.plan(synthetic([
        for (var i = 0; i < 12; i++) ('A', i * 3.0, i * 3.0 + 1.5),
      ]));
      expect(plans['A']!.totalSeconds, closeTo(9.5, 1e-9));
      expect(plans['A']!.spans.length, 7); // 6 × 1.5 + 0.5
    });
  });

  group('SpeakerAwareChunkRunner — references', () {
    test('chunk 0 alone, then every later chunk with a clip for every speaker', () async {
      final calls = Calls();
      final ready = <(int, bool)>[];
      final runner = SpeakerAwareChunkRunner(
        totalChunks: 3,
        chunkSeconds: 300,
        maxConcurrent: 4,
        useReferences: true,
        extractReferences: planRefs,
        linker: fakeLinker('{}'),
        onChunkReady: (i, _, provisional) => ready.add((i, provisional)),
        transcribeChunk: (i, refs) => calls.call(i, refs,
            (i, refs) => i == 0 ? fixture('c1') : (refs == null ? fixture('c2') : fixture('c2_refAB'))),
      );
      final out = await runner.run();

      expect(calls.list.first.index, 0);
      expect(calls.list.first.refs, isNull);
      expect(calls.list.first.startedWhileRunning, 0, reason: 'wave 1 runs alone');
      expect(calls.refsFor(1), ['A', 'B']);
      expect(calls.refsFor(2), ['A', 'B']);
      expect(out.links.source, 'refs');
      expect(out.links.speakers, ['A', 'B']);
      expect(out.links.boundaries.every((b) => b.confidence == 1 && !b.uncertain), isTrue);
      expect(labels(out.chunks[1]), labels(fixture('c2_refAB')));
      expect(out.linkInputTokens, 0);
      expect(ready.every((r) => r.$2 == false), isTrue, reason: 'labels are global from the start');
    });

    test('a monologue opening warms up on chunk 1 with the linker, never a partial set', () async {
      final calls = Calls();
      final monologue = synthetic([('A', 0, 6), ('A', 7, 12)]);
      final ready = <(int, bool)>[];
      final runner = SpeakerAwareChunkRunner(
        totalChunks: 3,
        chunkSeconds: 300,
        useReferences: true,
        extractReferences: planRefs,
        linker: fakeLinker('{"mapping":{"A":"A"},"new":["B"],"confidence":0.9}'),
        onChunkReady: (i, _, provisional) => ready.add((i, provisional)),
        transcribeChunk: (i, refs) => calls.call(i, refs,
            (i, refs) => i == 0 ? monologue : (refs == null ? fixture('c2') : fixture('c2_refAB'))),
      );
      final out = await runner.run();
      // Warm-up chunk 1 is provisional (a fallback would relabel it); once
      // references cover everyone, later chunks are final.
      expect(ready, [(0, false), (1, true), (2, false)]);

      expect(calls.refsFor(1), isNull, reason: 'warm-up chunk goes without references');
      expect(calls.refsFor(2), ['A', 'B']);
      for (final c in calls.list) {
        expect(c.refs == null || c.refs!.length == 2, isTrue, reason: 'never a single reference');
      }
      expect(out.links.boundaries.first.source, 'llm');
      expect(out.links.boundaries.first.newSpeakers, ['B']);
      expect(out.links.speakers, ['A', 'B']);
      expect(out.linkInputTokens, 100);
    });

    test('a voice too short to clip turns references off for the recording', () async {
      final calls = Calls();
      // B speaks 1 s in every chunk: never clippable.
      final chunk = synthetic([('A', 0, 8), ('B', 9, 10)]);
      final prompts = <String>[];
      final ready = <(int, bool)>[];
      final runner = SpeakerAwareChunkRunner(
        totalChunks: 5,
        chunkSeconds: 300,
        useReferences: true,
        extractReferences: planRefs,
        linker: fakeLinker('{"mapping":{"A":"A","B":"B"},"confidence":0.95}', prompts: prompts),
        onChunkReady: (i, _, provisional) => ready.add((i, provisional)),
        transcribeChunk: (i, refs) => calls.call(i, refs, (_, _) => chunk),
      );
      final out = await runner.run();
      expect(ready.where((r) => r.$1 > 0).every((r) => r.$2), isTrue,
          reason: 'warm-up and fallback chunks are relinked at the end');
      expect(calls.list.every((c) => c.refs == null), isTrue);
      expect(calls.list.length, 5);
      expect(out.links.source, 'llm');
      expect(out.links.speakers, ['A', 'B']);
    });

    test('more than 4 speakers: no references', () async {
      final calls = Calls();
      final crowd = synthetic([for (final s in ['A', 'B', 'C', 'D', 'E']) (s, 'ABCDE'.indexOf(s) * 5.0, 'ABCDE'.indexOf(s) * 5.0 + 4)]);
      final runner = SpeakerAwareChunkRunner(
        totalChunks: 3,
        chunkSeconds: 300,
        useReferences: true,
        maxReferences: 4,
        extractReferences: planRefs,
        transcribeChunk: (i, refs) => calls.call(i, refs, (_, _) => crowd),
      );
      final out = await runner.run();
      expect(calls.list.every((c) => c.refs == null), isTrue);
      expect(out.links.source, 'none', reason: 'no linker given');
      expect(out.links.hasUncertain, isTrue);
    });

    test('a 400 on references retries that chunk plainly and links it', () async {
      final calls = Calls();
      final runner = SpeakerAwareChunkRunner(
        totalChunks: 3,
        chunkSeconds: 300,
        useReferences: true,
        extractReferences: planRefs,
        linker: fakeLinker('{"mapping":{"A":"B","B":"A"},"confidence":0.98,$flipCues}'),
        transcribeChunk: (i, refs) => calls.call(i, refs, (i, refs) {
          if (i == 2 && refs != null) {
            throw TranscriptionException('Invalid known_speaker_references', statusCode: 400);
          }
          // Chunk 1 (with references) comes back in chunk 0's letters; the
          // plain retry of chunk 2 comes back flipped.
          return i < 2 ? fixture('c1') : fixture('c2');
        }),
      );
      final out = await runner.run();
      expect(calls.list.where((c) => c.index == 2).map((c) => c.refs), [
        ['A', 'B'],
        null
      ]);
      final b2 = out.links.boundaries.firstWhere((b) => b.chunkIndex == 2);
      expect(b2.source, 'llm');
      expect(b2.uncertain, isFalse);
      expect(out.links.boundaries.firstWhere((b) => b.chunkIndex == 1).source, 'refs');
      // c2 with A↔B swapped by the linker: the same people as the reference
      // reply (c2_refAB starts with B too; its segmentation differs).
      expect(labels(out.chunks[2]), swapped(labels(fixture('c2'))));
      expect(labels(out.chunks[2]).first, labels(fixture('c2_refAB')).first);
    });

    test('the real "@" label in a references reply is Unknown, not a new person', () async {
      // OpenAI's reply for chunk 3 of the live 12-min check: A/B/C as named,
      // plus one 0.15 s fragment labelled "@".
      final live = fixture('live_refs_c2_at_label');
      expect(live.segments.where((s) => s.speaker == '@').length, 1);
      final opening = synthetic([('A', 0, 6), ('B', 7, 12), ('C', 13, 19)]);
      final runner = SpeakerAwareChunkRunner(
        totalChunks: 2,
        chunkSeconds: 300,
        useReferences: true,
        extractReferences: planRefs,
        transcribeChunk: (i, refs) async => i == 0 ? opening : live,
      );
      final out = await runner.run();
      expect(out.links.speakers, ['A', 'B', 'C']);
      expect(out.links.boundaries.single.newSpeakers, isEmpty);
      expect(labels(out.chunks[1]).toSet(), {'A', 'B', 'C', 'Unknown'});
      final stray = out.chunks[1].segments.firstWhere((s) => s.start > 36.1 && s.start < 36.2);
      expect(stray.speaker, 'Unknown');
      expect(stray.text, contains('let us give that to Hannah'));
    });

    test('an unnamed voice under 2 s is Unknown; a longer one is a new person', () async {
      final opening = synthetic([('A', 0, 6), ('B', 7, 12)]);
      final later = synthetic([('A', 0, 6), ('B', 7, 12), ('D', 13, 14.5), ('E', 20, 26)]);
      final runner = SpeakerAwareChunkRunner(
        totalChunks: 2,
        chunkSeconds: 300,
        useReferences: true,
        extractReferences: planRefs,
        transcribeChunk: (i, refs) async => i == 0 ? opening : later,
      );
      final out = await runner.run();
      expect(labels(out.chunks[1]), ['A', 'B', 'Unknown', 'C']);
      expect(out.links.speakers, ['A', 'B', 'C']);
      expect(out.links.boundaries.single.newSpeakers, ['C']);
      expect(out.links.boundaries.single.mapping, {'A': 'A', 'B': 'B', 'E': 'C'});
    });

    test('a failing first chunk fails the job with its chunk number', () async {
      final runner = SpeakerAwareChunkRunner(
        totalChunks: 3,
        chunkSeconds: 300,
        useReferences: true,
        extractReferences: planRefs,
        transcribeChunk: (i, refs) async => throw TranscriptionException('reset', isRetryable: true),
      );
      await expectLater(
        runner.run(),
        throwsA(isA<ChunkedTranscriptionException>().having((e) => e.failedChunks, 'chunks', [1])),
      );
    });
  });

  group('SpeakerAwareChunkRunner — no references', () {
    test('Meta/Gemini: all chunks in parallel, one linker pass relabels', () async {
      final calls = Calls();
      final ready = <bool>[];
      final runner = SpeakerAwareChunkRunner(
        totalChunks: 2,
        chunkSeconds: 300,
        maxConcurrent: 4,
        linker: fakeLinker('{"mapping":{"A":"B","B":"A"},"confidence":0.98,$flipCues}'),
        onChunkReady: (_, _, provisional) => ready.add(provisional),
        transcribeChunk: (i, refs) => calls.call(i, refs, (i, _) => i == 0 ? fixture('c1') : fixture('c2')),
      );
      final out = await runner.run();
      expect(calls.list.map((c) => c.startedWhileRunning), contains(1), reason: 'parallel');
      expect(out.links.source, 'llm');
      expect(labels(out.chunks[1]), swapped(labels(fixture('c2'))));
      expect(out.linkInputTokens, 100);
      expect(out.links.hasUncertain, isFalse);
      expect(ready, everyElement(isTrue), reason: 'labels may change at the end');
    });

    test('without a linker the labels stay as they came, every boundary flagged', () async {
      final runner = SpeakerAwareChunkRunner(
        totalChunks: 2,
        chunkSeconds: 300,
        transcribeChunk: (i, _) async => i == 0 ? fixture('c1') : fixture('c2'),
      );
      final out = await runner.run();
      expect(out.links.source, 'none');
      expect(out.links.boundaries.single.uncertain, isTrue);
      expect(labels(out.chunks[1]), labels(fixture('c2')));
    });
  });

  test('reference clips become data URLs by file type', () async {
    final dir = await Directory.systemTemp.createTemp('d2refs');
    addTearDown(() => dir.delete(recursive: true));
    final m4a = File('${dir.path}/a.m4a')..writeAsBytesSync([1, 2, 3]);
    final wav = File('${dir.path}/b.wav')..writeAsBytesSync([4, 5]);
    expect(await OpenAIClient.speakerReferenceDataUrl(m4a.path), 'data:audio/mp4;base64,AQID');
    expect(await OpenAIClient.speakerReferenceDataUrl(wav.path), 'data:audio/wav;base64,BAU=');
    expect(OpenAIClient(apiKey: 'k').supportsSpeakerReferences, isTrue);
  });
}
