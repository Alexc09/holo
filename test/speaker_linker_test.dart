import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/api/transcription_client.dart';
import 'package:vesper/features/transcription/services/speaker_linker.dart';

TranscriptionSegment seg(String spk, double start, String text) =>
    TranscriptionSegment(speaker: spk, start: start, end: start + 2, text: text);

TranscriptionResult chunk(List<TranscriptionSegment> segs) =>
    TranscriptionResult(fullText: segs.map((s) => s.text).join(' '), segments: segs);

/// Loads a real `diarized_json` reply captured in the live experiment, when
/// the fixture exists.
TranscriptionResult? fixture(String name) {
  final f = File('test/fixtures/speakers/$name.json');
  if (!f.existsSync()) return null;
  final d = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  return chunk([
    for (final s in d['segments'] as List)
      TranscriptionSegment(
        speaker: s['speaker'] as String,
        start: (s['start'] as num).toDouble(),
        end: (s['end'] as num).toDouble(),
        text: s['text'] as String,
      ),
  ]);
}

LinkerModelCall answering(String json) =>
    (_) async => (text: json, inputTokens: 100, outputTokens: 20);

/// Three cues backing the A↔B flip between c1 and c2 (quotes appear on one
/// side only, in both the synthetic chunks and the live fixtures).
const flipCues = '"cues":['
    '{"type":"named","part2":"B","part1":"A","quote":"thanks, Daniel"},'
    '{"type":"named","part2":"A","part1":"B","quote":"Sure, Samantha"},'
    '{"type":"answer","part2":"A","part1":"B","quote":"pricing sheet"}]';

/// Three cues for "same letters" (A→A, B→B), quoted from c1.
const sameCues = '"cues":['
    '{"type":"named","part2":"A","part1":"A","quote":"Hi Daniel"},'
    '{"type":"named","part2":"B","part1":"B","quote":"Sure, Samantha"},'
    '{"type":"answer","part2":"A","part1":"A","quote":"what about pricing"}]';

String cues(int n, {String part2 = 'A', String part1 = 'B', String type = 'named'}) {
  final list = [for (var i = 0; i < n; i++) '{"type":"$type","part2":"$part2","part1":"$part1","quote":"cue number $i"}'];
  return '"cues":[${list.join(',')}]';
}

void main() {
  final c1 = chunk([
    seg('A', 0, 'Hi Daniel, let us go over the launch.'),
    seg('B', 4, 'Sure, Samantha. The date is still March fourteenth.'),
    seg('A', 11, 'Great. What about pricing?'),
    seg('B', 16, 'Yes, we agreed on one forty nine.'),
  ]);
  // Chunk 2 as the provider labelled it: Daniel spoke first, so he is "A".
  final c2 = chunk([
    seg('A', 0, 'I will send the pricing sheet by Friday.'),
    seg('B', 4, 'Perfect. I will book the venue in Seattle.'),
    seg('A', 9, 'One risk is the battery supply.'),
    seg('B', 13, 'Okay, keep a backup supplier on standby. Thanks, Daniel.'),
  ]);

  group('pure helpers', () {
    test('localSpeakers skips Unknown and keeps order', () {
      final c = chunk([seg('B', 0, 'x'), seg('Unknown', 1, 'y'), seg('A', 2, 'z'), seg('B', 3, 'w')]);
      expect(SpeakerLinker.localSpeakers(c), ['B', 'A']);
    });

    test('turns merge consecutive segments', () {
      final c = chunk([seg('A', 0, 'one'), seg('A', 1, 'two'), seg('B', 2, 'three')]);
      expect(SpeakerLinker.turns(c), ['A: one two', 'B: three']);
    });

    test('relabel maps labels and leaves others alone', () {
      final c = chunk([seg('A', 0, 'x'), seg('Unknown', 1, 'y')]);
      final r = SpeakerLinker.relabel(c, {'A': 'C'});
      expect(r.segments.map((s) => s.speaker), ['C', 'Unknown']);
      expect(r.fullText, c.fullText);
    });

    test('prompt carries both sides, truncated to turnsPerSide, and the JSON shape', () {
      final p = SpeakerLinker.buildPrompt(c1, c2, turnsPerSide: 2);
      expect(p, contains('PART 1 (speakers: A, B) — last 2 turns:'));
      expect(p, contains('PART 2 (speakers: A, B) — first 2 turns:'));
      expect(p, isNot(contains('Hi Daniel')));
      expect(p, contains('"mapping"'));
      expect(p, contains('"confidence"'));
    });
  });

  group('parseResponse', () {
    const prev = ['A', 'B'];
    const next = ['A', 'B', 'C'];

    test('reads mapping, new and evidence; 3 cues allow at most 0.8', () {
      final r = SpeakerLinker.parseResponse(
        '{"mapping":{"A":"B","B":"A"},"new":["C"],"confidence":0.93,"evidence":"names",'
        '"cues":[{"type":"named","part2":"A","part1":"B","quote":"thanks Daniel"},'
        '{"type":"handoff","part2":"B","part1":"A","quote":"over to you Samantha"},'
        '{"type":"answer","part2":"A","part1":"B","quote":"yes one forty nine"}]}',
        prevSpeakers: prev,
        nextSpeakers: next,
      );
      expect(r.mapping, {'A': 'B', 'B': 'A'});
      expect(r.newSpeakers, {'C'});
      expect(r.confidence, 0.8);
      expect(r.evidence, 'names');
    });

    test('more cues raise the ceiling, never above the model\'s own figure or 0.95', () {
      final five = SpeakerLinker.parseResponse('{"mapping":{"A":"B"},"confidence":0.93,${cues(5)}}',
          prevSpeakers: prev, nextSpeakers: ['A']);
      expect(five.confidence, closeTo(0.9, 1e-9));
      final many = SpeakerLinker.parseResponse('{"mapping":{"A":"B"},"confidence":1,${cues(12)}}',
          prevSpeakers: prev, nextSpeakers: ['A']);
      expect(many.confidence, 0.95);
      final modest = SpeakerLinker.parseResponse('{"mapping":{"A":"B"},"confidence":0.6,${cues(5)}}',
          prevSpeakers: prev, nextSpeakers: ['A']);
      expect(modest.confidence, 0.6);
    });

    test('no cues: labels kept as they are and flagged, whatever the model claims', () {
      // The live failure: a confident 1.0 with no cue behind it.
      final r = SpeakerLinker.parseResponse('{"mapping":{"A":"B","B":"A"},"confidence":1,"evidence":"same topics"}',
          prevSpeakers: prev, nextSpeakers: next);
      expect(r.mapping, {'A': 'A', 'B': 'B'});
      expect(r.newSpeakers, {'C'});
      expect(r.confidence, lessThan(0.6));
    });

    test('fewer than 3 cues: the guess is used but stays under 0.6', () {
      final r = SpeakerLinker.parseResponse('{"mapping":{"A":"B","B":"A"},"confidence":0.99,'
          '"cues":[{"type":"named","part2":"A","part1":"B","quote":"thanks Daniel"},'
          '{"type":"named","part2":"B","part1":"A","quote":"over to you Samantha"}]}',
          prevSpeakers: prev, nextSpeakers: ['A', 'B']);
      expect(r.mapping, {'A': 'B', 'B': 'A'});
      expect(r.confidence, lessThan(0.6));
    });

    test('cues for only one of three mapped speakers stay under 0.6', () {
      final r = SpeakerLinker.parseResponse(
          '{"mapping":{"A":"A","B":"B","C":"C"},"confidence":0.99,${cues(4, part2: 'A', part1: 'A')}}',
          prevSpeakers: ['A', 'B', 'C'], nextSpeakers: ['A', 'B', 'C']);
      expect(r.confidence, lessThan(0.6));
    });

    test('matching words or topics are not cues', () {
      for (final type in ['topic', 'repeated line', 'same words', 'responsibility']) {
        final r = SpeakerLinker.parseResponse('{"mapping":{"A":"B","B":"A"},"confidence":1,${cues(5, type: type)}}',
            prevSpeakers: prev, nextSpeakers: ['A', 'B']);
        expect(r.confidence, lessThan(0.6), reason: type);
        expect(r.mapping, {'A': 'A', 'B': 'B'}, reason: type);
      }
    });

    test('a cue that contradicts the mapping caps it at 0.4', () {
      final r = SpeakerLinker.parseResponse(
          '{"mapping":{"A":"B","B":"A"},"confidence":1,"cues":['
          '{"type":"named","part2":"A","part1":"B","quote":"one two"},'
          '{"type":"named","part2":"B","part1":"A","quote":"three four"},'
          '{"type":"named","part2":"A","part1":"B","quote":"five six"},'
          '{"type":"named","part2":"A","part1":"A","quote":"seven eight"}]}',
          prevSpeakers: prev, nextSpeakers: ['A', 'B']);
      expect(r.confidence, 0.4);
    });

    test('quotes must appear in the excerpt, and on one side only', () {
      const prevText = 'A: Over to you, Elena.\nB: The cost is mostly in the review time.';
      const nextText = 'A: Thanks. The cost is mostly in the review time.\nB: Marcus, can you own the follow-up?';
      RawBoundary parse(List<String> quotes) => SpeakerLinker.parseResponse(
            '{"mapping":{"A":"B","B":"A"},"confidence":1,"cues":['
            '${[for (final q in quotes) '{"type":"named","part2":"A","part1":"B","quote":"$q"}'].join(',')}]}',
            prevSpeakers: prev,
            nextSpeakers: ['A', 'B'],
            prevText: prevText,
            nextText: nextText,
          );
      // Repeated on both sides → not evidence; invented → not evidence.
      expect(parse(['the cost is mostly in the review time', 'a line nobody said', 'nor this one']).confidence,
          lessThan(0.6));
      // Found on one side each → counted (punctuation and case ignored).
      expect(parse(['over to you, ELENA', 'Marcus, can you', 'own the follow-up']).confidence, 0.8);
      // A quote stitched from both parts counts when every piece checks out.
      expect(parse(['P1: “Over to you, Elena.”; P2: “Marcus, can you”', 'own the follow-up', 'Thanks. The cost']).confidence,
          0.8);
      expect(parse(['P1: “Over to you, Elena.”; P2: “the cost is mostly in the review time”', 'own the follow-up', 'Thanks. The cost'])
          .confidence, lessThan(0.6), reason: 'one piece is a repeated line');
    });

    test('tolerates a code fence and prose; one voice each side needs no cue', () {
      final r = SpeakerLinker.parseResponse(
        'Sure:\n```json\n{"mapping":{"A":"A"},"confidence":0.7}\n```',
        prevSpeakers: ['A'],
        nextSpeakers: ['A'],
      );
      expect(r.mapping, {'A': 'A'});
      expect(r.confidence, 0.7);
    });

    test('drops unknown keys, turns unknown targets into new, caps duplicates at 0.5', () {
      final r = SpeakerLinker.parseResponse(
        '{"mapping":{"A":"B","B":"B","Z":"A","C":"Q"},"confidence":0.95,${cues(3)}}',
        prevSpeakers: prev,
        nextSpeakers: next,
      );
      expect(r.mapping, {'A': 'B'});
      expect(r.newSpeakers, {'B', 'C'});
      expect(r.confidence, 0.5);
    });

    test('unreadable answer → labels kept as they are, confidence 0', () {
      final r = SpeakerLinker.parseResponse('no idea', prevSpeakers: prev, nextSpeakers: ['A', 'C']);
      expect(r.mapping, {'A': 'A'});
      expect(r.newSpeakers, {'C'});
      expect(r.confidence, 0);
    });

    test('confidence is clamped to 0–1 (and one voice each side to 0.9)', () {
      final r = SpeakerLinker.parseResponse('{"mapping":{"A":"A"},"confidence":7}', prevSpeakers: ['A'], nextSpeakers: ['A']);
      expect(r.confidence, 0.9);
      final low = SpeakerLinker.parseResponse('{"mapping":{"A":"A"},"confidence":-3}', prevSpeakers: ['A'], nextSpeakers: ['A']);
      expect(low.confidence, 0);
    });
  });

  group('stray labels', () {
    test('a label with no letter or digit is not a speaker', () {
      expect(SpeakerLinker.isSpeakerLabel('@'), isFalse);
      expect(SpeakerLinker.isSpeakerLabel(' '), isFalse);
      expect(SpeakerLinker.isSpeakerLabel('Unknown'), isFalse);
      expect(SpeakerLinker.isSpeakerLabel('A'), isTrue);
      expect(SpeakerLinker.isSpeakerLabel('speaker_2'), isTrue);
      final c = chunk([seg('A', 0, 'x'), seg('@', 2, 'y'), seg('B', 4, 'z')]);
      expect(SpeakerLinker.localSpeakers(c), ['A', 'B']);
      expect(SpeakerLinker.tidyLabels(c).segments.map((s) => s.speaker), ['A', 'Unknown', 'B']);
    });

    test('a new voice under 2 s after a cut becomes Unknown, not a new person', () async {
      final c2c = chunk([
        ...c2.segments,
        TranscriptionSegment(speaker: 'C', start: 20, end: 21.2, text: 'Mm-hm.'),
      ]);
      final linker = SpeakerLinker(
          model: 'm', send: answering('{"mapping":{"A":"B","B":"A"},"new":["C"],"confidence":0.98,$flipCues}'));
      final r = await linker.link([c1, c2c], chunkSeconds: 19);
      expect(r.chunks[1].segments.last.speaker, 'Unknown');
      expect(r.links.speakers, ['A', 'B']);
      expect(r.links.boundaries.single.newSpeakers, isEmpty);
      expect(r.links.boundaries.single.mapping, {'A': 'B', 'B': 'A'});
    });
  });

  group('link + compose', () {
    test('a confident flip relabels chunk 2 with chunk 1 letters', () async {
      final linker = SpeakerLinker(
        model: 'gpt-6-luna',
        send: answering('{"mapping":{"A":"B","B":"A"},"confidence":0.98,"evidence":"B addresses Daniel",$flipCues}'),
      );
      final r = await linker.link([c1, c2], chunkSeconds: 19);
      expect(r.chunks[1].segments.map((s) => s.speaker), ['B', 'A', 'B', 'A']);
      expect(r.chunks[0].segments.map((s) => s.speaker), ['A', 'B', 'A', 'B']);
      expect(r.links.source, 'llm');
      expect(r.links.speakers, ['A', 'B']);
      expect(r.links.unlinked, isEmpty);
      expect(r.links.hasUncertain, isFalse);
      final b = r.links.boundaries.single;
      expect(b.chunkIndex, 1);
      expect(b.startSec, 19);
      expect(b.mapping, {'A': 'B', 'B': 'A'});
      expect(b.confidence, 0.8, reason: '3 cues → at most 0.8');
      expect(b.uncertain, isFalse);
      expect(r.inputTokens, 100);
      expect(r.outputTokens, 20);
    });

    test('below threshold the guess is applied but flagged; new speakers become unlinked', () async {
      final c2b = chunk([seg('A', 0, 'a'), seg('B', 3, 'b'), seg('C', 6, 'c')]);
      final linker = SpeakerLinker(
        model: 'm',
        send: answering('{"mapping":{"A":"A","B":"B"},"new":["C"],"confidence":0.4}'),
      );
      final r = await linker.link([c1, c2b], chunkSeconds: 19);
      expect(r.chunks[1].segments.map((s) => s.speaker), ['A', 'B', 'C']);
      final b = r.links.boundaries.single;
      expect(b.uncertain, isTrue);
      expect(b.newSpeakers, ['C']);
      expect(r.links.unlinked, ['C']);
      expect(r.links.hasUncertain, isTrue);
      expect(r.links.speakers, ['A', 'B', 'C']);
    });

    test('a confident new speaker is not listed as unlinked', () async {
      final c2b = chunk([seg('A', 0, 'a'), seg('B', 3, 'b'), seg('C', 6, 'c')]);
      final linker =
          SpeakerLinker(model: 'm', send: answering('{"mapping":{"A":"A","B":"B"},"new":["C"],"confidence":0.9,$sameCues}'));
      final r = await linker.link([c1, c2b], chunkSeconds: 19);
      expect(r.links.boundaries.single.uncertain, isFalse);
      expect(r.links.unlinked, isEmpty);
      expect(r.links.boundaries.single.newSpeakers, ['C']);
    });

    test('new letters skip letters already in use', () async {
      final a = chunk([seg('A', 0, 'a'), seg('C', 1, 'c')]);
      final b = chunk([seg('A', 0, 'x'), seg('B', 1, 'y')]);
      final linker = SpeakerLinker(model: 'm', send: answering('{"mapping":{"A":"A"},"new":["B"],"confidence":0.9}'));
      final r = await linker.link([a, b], chunkSeconds: 10);
      expect(r.chunks[1].segments.map((s) => s.speaker), ['A', 'B']);
      expect(r.links.speakers, ['A', 'C', 'B']);
    });

    test('chains across three chunks and composes local mappings', () async {
      // chunk 3 labels: "A" is really chunk-2's "B" (= global A), "B" is chunk-2's "A" (= global B)
      final c3 = chunk([seg('A', 0, 'p'), seg('B', 2, 'q')]);
      var calls = 0;
      final linker = SpeakerLinker(
        model: 'm',
        maxConcurrent: 1,
        send: (prompt) async {
          calls++;
          // boundary 1: flip; boundary 2: flip again
          return (text: '{"mapping":{"A":"B","B":"A"},"confidence":0.9,$flipCues}', inputTokens: 1, outputTokens: 1);
        },
      );
      final r = await linker.link([c1, c2, c3], chunkStartSec: [0, 19, 38]);
      expect(calls, 2);
      expect(r.chunks[1].segments.first.speaker, 'B');
      expect(r.chunks[2].segments.map((s) => s.speaker), ['A', 'B']);
      expect(r.links.boundaries.map((b) => b.startSec), [19, 38]);
      expect(r.inputTokens, 2);
    });

    test('a failing model call gives an identity guess flagged at confidence 0', () async {
      final linker = SpeakerLinker(model: 'm', send: (_) async => throw Exception('boom'));
      final r = await linker.link([c1, c2], chunkSeconds: 19);
      expect(r.chunks[1].segments.map((s) => s.speaker), ['A', 'B', 'A', 'B']);
      final b = r.links.boundaries.single;
      expect(b.confidence, 0);
      expect(b.uncertain, isTrue);
      expect(r.links.unlinked, isEmpty);
    });

    test('an empty side needs no model call', () async {
      final silent = chunk([]);
      var calls = 0;
      final linker = SpeakerLinker(model: 'm', send: (_) async { calls++; return (text: '{}', inputTokens: 0, outputTokens: 0); });
      final r = await linker.link([silent, c2], chunkSeconds: 19);
      expect(calls, 0);
      expect(r.links.boundaries.single.uncertain, isFalse);
      expect(r.chunks[1].segments.map((s) => s.speaker), ['A', 'B', 'A', 'B']);
    });

    test('one chunk → single, no calls', () async {
      var calls = 0;
      final linker = SpeakerLinker(model: 'm', send: (_) async { calls++; return (text: '{}', inputTokens: 0, outputTokens: 0); });
      final r = await linker.link([c1]);
      expect(calls, 0);
      expect(r.links.source, 'single');
      expect(r.links.speakers, ['A', 'B']);
    });

    test('linkPair relabels the next chunk and reports the boundary', () async {
      final linker = SpeakerLinker(model: 'm', send: answering('{"mapping":{"A":"B","B":"A"},"confidence":0.9,$flipCues}'));
      final r = await linker.linkPair(c1, c2, chunkIndex: 1, startSec: 300);
      expect(r.next.segments.first.speaker, 'B');
      expect(r.link.chunkIndex, 1);
      expect(r.link.startSec, 300);
      expect(r.link.mapping, {'A': 'B', 'B': 'A'});
    });

    test('live fixtures: the experiment\'s flipped chunk 2 is corrected', () async {
      final f1 = fixture('c1');
      final f2 = fixture('c2');
      if (f1 == null || f2 == null) {
        markTestSkipped('fixtures not present');
        return;
      }
      final linker = SpeakerLinker(model: 'm', send: answering('{"mapping":{"A":"B","B":"A"},"confidence":0.98,$flipCues}'));
      final r = await linker.link([f1, f2], chunkSeconds: 19);
      expect(r.links.boundaries.single.uncertain, isFalse, reason: 'all three quotes are in the real chunks');
      // "I'll send the final pricing sheet" is Daniel = B in chunk 1.
      expect(r.chunks[1].segments.first.speaker, 'B');
      // "Thanks, Daniel." is Samantha = A.
      expect(r.chunks[1].segments.last.speaker, 'A');
      // The reference run already carries chunk-1 letters; it must agree at
      // every moment (its segmentation differs slightly, so compare by time).
      final ref = fixture('c2_refAB')!;
      String labelAt(TranscriptionResult r, double t) =>
          r.segments.firstWhere((s) => s.start <= t && t <= s.end, orElse: () => r.segments.last).speaker;
      for (final s in ref.segments) {
        final mid = (s.start + s.end) / 2;
        expect(labelAt(r.chunks[1], mid), s.speaker, reason: 'at ${mid.toStringAsFixed(1)}s');
      }
    });
  });

  group('SpeakerLinks JSON + user actions', () {
    test('round-trips through encode/decode', () async {
      final linker = SpeakerLinker(
          model: 'm',
          send: answering('{"mapping":{"A":"B","B":"A"},"new":["C"],"confidence":0.6,"evidence":"e","cues":['
              '{"type":"named","part2":"A","part1":"B","quote":"Sure, Samantha"},'
              '{"type":"named","part2":"B","part1":"A","quote":"what about pricing"},'
              '{"type":"answer","part2":"A","part1":"B","quote":"one forty nine"}]}'));
      final c2b = chunk([seg('A', 0, 'a'), seg('B', 3, 'b'), seg('C', 6, 'c')]);
      final r = await linker.link([c1, c2b], chunkSeconds: 19);
      final back = SpeakerLinks.decode(r.links.encode())!;
      expect(back.source, 'llm');
      expect(back.speakers, ['A', 'B', 'C']);
      expect(back.unlinked, ['C']);
      final b = back.boundaries.single;
      expect(b.mapping, {'A': 'B', 'B': 'A', 'C': 'C'});
      expect(b.newSpeakers, ['C']);
      expect(b.confidence, 0.6);
      expect(b.uncertain, isTrue);
      expect(b.evidence, 'e');
      expect(b.startSec, 19);
    });

    test('decode tolerates garbage and empties', () {
      expect(SpeakerLinks.decode(null), isNull);
      expect(SpeakerLinks.decode(''), isNull);
      expect(SpeakerLinks.decode('nope'), isNull);
      expect(SpeakerLinks.decode('[]'), isNull);
      expect(SpeakerLinks.decode('{}')!.source, 'none');
    });

    test('references and none factories', () {
      final refs = SpeakerLinks.references(speakers: ['A', 'B'], chunkStartSec: [0, 300, 600]);
      expect(refs.source, 'refs');
      expect(refs.boundaries.map((b) => b.chunkIndex), [1, 2]);
      expect(refs.hasUncertain, isFalse);
      final none = SpeakerLinks.none(speakers: ['A', 'B'], chunkStartSec: [0, 300]);
      expect(none.hasUncertain, isTrue);
      expect(none.boundaries.single.confidence, 0);
    });

    test('afterMerge drops the merged label everywhere and records the action', () {
      final links = SpeakerLinks(
        source: 'llm',
        speakers: ['A', 'B', 'C'],
        unlinked: ['C'],
        boundaries: [
          BoundaryLink(chunkIndex: 1, startSec: 19, mapping: {'A': 'C', 'B': 'B'}, newSpeakers: ['C'], confidence: 0.4, uncertain: true, source: 'llm'),
        ],
      );
      final after = links.afterMerge(from: 'C', to: 'A');
      expect(after.speakers, ['A', 'B']);
      expect(after.unlinked, isEmpty);
      expect(after.boundaries.single.mapping, {'A': 'A', 'B': 'B'});
      expect(after.boundaries.single.newSpeakers, isEmpty);
      expect(after.userActions, [{'type': 'merge', 'from': 'C', 'to': 'A'}]);
      expect(SpeakerLinks.decode(after.encode())!.userActions.single['from'], 'C');
    });

    test('afterConfirm / afterKeep clear the flags', () {
      final links = SpeakerLinks(
        source: 'llm',
        speakers: ['A', 'B', 'C'],
        unlinked: ['C'],
        boundaries: [
          BoundaryLink(chunkIndex: 1, startSec: 19, mapping: {'A': 'B', 'B': 'A'}, confidence: 0.5, uncertain: true, source: 'llm'),
        ],
      );
      final confirmed = links.afterConfirm(1, swapped: true, a: 'A', b: 'B');
      expect(confirmed.boundaries.single.uncertain, isFalse);
      expect(confirmed.boundaries.single.source, 'user');
      expect(confirmed.userActions.single, {'type': 'swap', 'chunk': 1, 'a': 'A', 'b': 'B'});
      expect(confirmed.hasUncertain, isTrue); // C still unlinked
      final kept = confirmed.afterKeep('C');
      expect(kept.hasUncertain, isFalse);
      expect(kept.userActions.last, {'type': 'keep', 'label': 'C'});
    });
  });
}
