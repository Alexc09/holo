import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/deepgram_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/features/voices/services/lead_in_mapper.dart';
import 'package:holo/features/voices/services/voice_labels.dart';
import 'package:holo/features/voices/services/voice_lead_in.dart';

TranscriptionSegment seg(String speaker, double start, double end, String text) =>
    TranscriptionSegment(speaker: speaker, start: start, end: end, text: text);

void main() {
  const sr = 24000;
  // Sarah 0–2, 3–6.5 · Mike 9.5–11.75 · Emily 14.75–16.75 · recording at 19.75.
  final plan = LeadInPlan.compute([
    (profileId: 'sarah', clipSamples: [2 * sr, (3.5 * sr).round()]),
    (profileId: 'mike', clipSamples: [(2.25 * sr).round()]),
    (profileId: 'emily', clipSamples: [2 * sr]),
  ]);

  test('plan used below', () {
    expect(plan.seconds, 19.75);
    expect(plan.spans.last.start, 14.75);
  });

  test('two labels for Sarah fuse into her; lead-in dropped; times shifted', () {
    final raw = TranscriptionResult(fullText: 'ignored', segments: [
      seg('A', 0.1, 1.9, 'sarah clip one'),
      seg('C', 3.1, 6.4, 'sarah clip two'),
      seg('B', 9.6, 11.6, 'mike clip'),
      seg('A', 20.0, 22.0, 'Hi all.'),
      seg('C', 22.5, 24.0, 'Morning.'),
      seg('B', 24.0, 25.0, 'Hey.'),
    ]);
    final out = LeadInMapper.apply(raw, plan);
    expect(out.segments.map((s) => s.speaker).toList(),
        [VoiceLabels.person('sarah'), VoiceLabels.person('sarah'), VoiceLabels.person('mike')]);
    expect(out.segments.first.start, closeTo(0.25, 1e-9));
    expect(out.segments.first.end, closeTo(2.25, 1e-9));
    expect(out.fullText, 'Hi all. Morning. Hey.');
  });

  group('speaker confidence over the clips (Deepgram)', () {
    TranscriptionSegment cseg(String speaker, double start, double end, String text, double? conf) =>
        TranscriptionSegment(speaker: speaker, start: start, end: end, text: text, speakerConfidence: conf);

    test('below 0.7 (overlap-weighted) the label stays unnamed; at 0.7 or without one it is named', () {
      List<String> run(double? c1, double? c2) => [
            for (final s in LeadInMapper.apply(
                TranscriptionResult(fullText: '', segments: [
                  cseg('A', 0.1, 1.9, 'sarah one', c1), // 1.8 s of clip
                  cseg('A', 3.1, 6.4, 'sarah two', c2), // 3.3 s of clip
                  cseg('A', 20.0, 22.0, 'Hi all.', 0.99), // recording: doesn't count
                ]),
                plan).segments)
              s.speaker,
          ];
      expect(run(0.4, 0.4), ['A']);
      expect(run(0.8, 0.6), ['A'], reason: '(0.8×1.8 + 0.6×3.3) / 5.1 = 0.67');
      expect(run(1.0, 0.6), [VoiceLabels.person('sarah')]); // 0.741
      expect(run(0.7, 0.7), [VoiceLabels.person('sarah')]);
      expect(run(null, null), [VoiceLabels.person('sarah')]);
      expect(run(null, 0.2), ['A'], reason: 'only segments with a confidence count');
    });

    test('a look-alike stays a look-alike whatever the confidence', () {
      final out = LeadInMapper.apply(
          TranscriptionResult(fullText: '', segments: [
            cseg('A', 0.5, 1.5, 'x', 0.2),
            cseg('A', 9.6, 11.6, 'y', 0.2),
            cseg('A', 30.0, 31.0, 'Real line.', 0.9),
          ]),
          plan);
      expect(out.segments.single.speaker, VoiceLabels.lookAlike(['sarah', 'mike']));
    });
  });

  test('a label split between two people (1 s Sarah, 2 s Mike: 67%) is a look-alike', () {
    final out = LeadInMapper.apply(
        TranscriptionResult(fullText: '', segments: [
          seg('A', 0.5, 1.5, 'x'),
          seg('A', 9.6, 11.6, 'y'),
          seg('A', 30.0, 31.0, 'Real line.'),
        ]),
        plan);
    final label = out.segments.single.speaker;
    expect(label, VoiceLabels.lookAlike(['sarah', 'mike']));
    expect(VoiceLabels.lookAlikeOf(label), {'sarah', 'mike'});
    expect(VoiceLabels.profileOf(label), isNull);
  });

  test('untouched labels kept; gap and Unknown don\'t vote; Emily unmatched', () {
    final out = LeadInMapper.apply(
        TranscriptionResult(fullText: '', segments: [
          seg('A', 0.2, 1.8, 'sarah'),
          seg('D', 7.0, 9.0, 'noise in the gap'), // mid 8.0: gap
          seg('Unknown', 15.0, 16.0, 'emily mumble'), // mid in Emily's span
          seg('A', 25.0, 26.0, 'One.'),
          seg('D', 26.0, 27.0, 'Two.'),
          seg('E', 27.0, 28.0, 'Three.'),
        ]),
        plan);
    expect(out.segments.map((s) => s.speaker).toList(), [VoiceLabels.person('sarah'), 'D', 'E']);
    final labels = out.segments.map((s) => s.speaker).toSet();
    expect(labels.contains(VoiceLabels.person('emily')), isFalse);
    expect(labels.contains(VoiceLabels.person('mike')), isFalse);
  });

  test('a segment straddling the end of the lead-in: kept by its middle, start clamped to 0', () {
    final out = LeadInMapper.apply(
        TranscriptionResult(fullText: '', segments: [
          seg('B', 18.75, 22.75, 'Starts in the pause.'), // mid 20.75 ≥ 19.75
          seg('B', 17.0, 20.0, 'clip tail'), // mid 18.5 < 19.75 → dropped
        ]),
        plan);
    expect(out.segments.single.text, 'Starts in the pause.');
    expect(out.segments.single.start, 0.0);
    expect(out.segments.single.end, closeTo(3.0, 1e-9));
    expect(out.fullText, 'Starts in the pause.');
  });

  group('overlap voting (live test, qa/voice-mech)', () {
    // Sarah 0–2, 3–5, 6–10 · Mike 13–16 · recording at 19.
    final three = LeadInPlan.compute([
      (profileId: 'sarah', clipSamples: [2 * sr, 2 * sr, 4 * sr]),
      (profileId: 'mike', clipSamples: [3 * sr]),
    ]);

    test('plan used below', () {
      expect([for (final s in three.spans) (s.profileId, s.start, s.end)],
          [('sarah', 0.0, 2.0), ('sarah', 3.0, 5.0), ('sarah', 6.0, 10.0), ('mike', 13.0, 16.0)]);
      expect(three.seconds, 19.0);
    });

    test('one segment over all three of Sarah\'s clips and the gaps between them is Sarah', () {
      final out = LeadInMapper.apply(
          TranscriptionResult(fullText: '', segments: [
            seg('A', 0.5, 10.0, 'sarah clips run together'), // middle 5.25: in a gap
            seg('A', 20.0, 21.0, 'Hello.'),
          ]),
          three);
      expect(out.segments.single.speaker, VoiceLabels.person('sarah'));
    });

    test('a 0.2 s slip into Sarah\'s clip doesn\'t make Mike a look-alike', () {
      final out = LeadInMapper.apply(
          TranscriptionResult(fullText: '', segments: [
            seg('A', 0.1, 9.9, 'sarah'),
            seg('B', 9.8, 10.0, 'end of sarah\'s clip'), // 0.2 s of 3.1 s
            seg('B', 13.0, 15.9, 'mike'),
            seg('A', 20.0, 21.0, 'One.'),
            seg('B', 21.0, 22.0, 'Two.'),
          ]),
          three);
      expect([for (final s in out.segments) s.speaker], [VoiceLabels.person('sarah'), VoiceLabels.person('mike')]);
    });

    test('60/40 split is a look-alike; 80/20 is named', () {
      List<String> labels(double sarahSeconds, double mikeSeconds) => [
            for (final s in LeadInMapper.apply(
                TranscriptionResult(fullText: '', segments: [
                  seg('A', 6.0, 6.0 + sarahSeconds, 'x'),
                  seg('A', 13.0, 13.0 + mikeSeconds, 'y'),
                  seg('A', 20.0, 21.0, 'Real line.'),
                ]),
                three).segments)
              s.speaker,
          ];
      expect(labels(1.8, 1.2), [VoiceLabels.lookAlike(['sarah', 'mike'])]);
      expect(labels(2.4, 0.6), [VoiceLabels.person('sarah')]);
      expect(labels(0.6, 2.4), [VoiceLabels.person('mike')]);
      expect(labels(2.3, 0.7), [VoiceLabels.lookAlike(['sarah', 'mike'])]); // 76.7%
    });

    test('lead-in removal unchanged: a segment that overlaps a clip but whose middle is in the recording is kept', () {
      final out = LeadInMapper.apply(
          TranscriptionResult(fullText: '', segments: [
            seg('B', 13.0, 15.0, 'mike'),
            seg('B', 15.5, 25.0, 'Mike runs on into the recording.'), // middle 20.25
          ]),
          three);
      expect(out.segments.single.speaker, VoiceLabels.person('mike'));
      expect(out.segments.single.start, 0.0);
      expect(out.segments.single.end, closeTo(6.0, 1e-9));
    });
  });

  test('real Deepgram reply for a lead-in (two similar women, qa/voice-mech c3): both named, nothing leaks', () {
    // Deepgram's B (Rachel) has a short slip into Nicole's last clip; the
    // old "any second person" rule left Rachel unnamed (54% of words right),
    // overlap voting names her (99.2% in the live test).
    final data = jsonDecode(File('test/fixtures/deepgram/c3_leadin.json').readAsStringSync()) as Map<String, dynamic>;
    final meta = data['_holo_test'] as Map<String, dynamic>;
    final clips = meta['clips'] as Map<String, dynamic>;
    final spans = [
      for (final e in clips.entries)
        for (final (i, r) in (e.value as List).indexed)
          LeadInSpan(profileId: e.key, clipIndex: i, start: (r[0] as num).toDouble(), end: (r[1] as num).toDouble()),
    ];
    final lead = LeadInPlan(spans: spans, seconds: (meta['lead_in_seconds'] as num).toDouble(), sampleRate: 24000);

    final raw = DeepgramClient.parseResponse(data);
    final out = LeadInMapper.apply(raw, lead);
    // Time of the recording's speech (truth turns) under each outcome.
    var right = 0.0, wrong = 0.0, unnamed = 0.0;
    for (final t in meta['truth'] as List) {
      final who = VoiceLabels.person(t['speaker'] as String);
      final ts = (t['start'] as num).toDouble(), te = (t['end'] as num).toDouble();
      for (final s in out.segments) {
        final o = (s.end < te ? s.end : te) - (s.start > ts ? s.start : ts);
        if (o <= 0) continue;
        if (s.speaker == who) {
          right += o;
        } else if (VoiceLabels.profileOf(s.speaker) == null) {
          unnamed += o;
        } else {
          wrong += o;
        }
      }
    }
    final total = right + wrong + unnamed;
    expect(right / total, greaterThan(0.97)); // live test: 97.7% of time, 99.2% of words
    expect(wrong / total, lessThan(0.03));
    expect(out.segments.map((s) => s.speaker).toSet(),
        containsAll([VoiceLabels.person('Nicole'), VoiceLabels.person('Rachel')]));
    expect(out.segments.every((s) => VoiceLabels.lookAlikeOf(s.speaker) == null), isTrue);
    // Nothing from the lead-in is left: the recording is 155.6 s long.
    expect(out.segments.every((s) => s.start >= 0 && s.end <= 156), isTrue);
  });

  test('VoiceLabels round trip', () {
    expect(VoiceLabels.profileOf(VoiceLabels.person('p1')), 'p1');
    expect(VoiceLabels.lookAlike(['b', 'a']), 'vpx:a+b');
    expect(VoiceLabels.isPinned('vp:p1'), isTrue);
    expect(VoiceLabels.isPinned('vpx:a+b'), isTrue);
    expect(VoiceLabels.isPinned('A'), isFalse);
    expect(VoiceLabels.profileOf('vpx:a+b'), isNull);
  });
}
