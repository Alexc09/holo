// P4: the finished transcript's voice labels → saved speakers
// (VoiceLabelFinalizer) and SpeakerLinks.relabel.
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/features/transcription/services/speaker_linker.dart';
import 'package:holo/features/transcription/services/voice_label_finalizer.dart';
import 'package:holo/features/voices/models/voice_matches.dart';
import 'package:holo/features/voices/services/voice_labels.dart';

TranscriptionSegment seg(String speaker, double start, [String text = 'words here']) =>
    TranscriptionSegment(speaker: speaker, start: start, end: start + 2, text: text);

void main() {
  final sarah = VoiceLabels.person('s1');
  final mike = VoiceLabels.person('m1');
  final alike = VoiceLabels.lookAlike(['s1', 'm1']);
  const names = {'s1': 'Sarah', 'm1': 'Mike'};

  group('VoiceLabelFinalizer.finalize', () {
    test('unnamed speakers are lettered A, B, C by first appearance; people get the next letters', () {
      final input = TranscriptionResult(fullText: 'x', segments: [
        seg('C', 0), // a linker letter, not contiguous
        seg(sarah, 2),
        seg(alike, 4),
        seg('Unknown', 6),
        seg('F', 8),
        seg(mike, 10),
        seg('C', 12),
        seg(sarah, 14),
      ]);
      final (out, matches) = VoiceLabelFinalizer.finalize(input, names);

      expect([for (final s in out.segments) s.speaker], ['A', 'D', 'B', 'Unknown', 'C', 'E', 'A', 'D']);
      expect([for (final s in out.segments) s.label], [null, 'Sarah', null, null, null, 'Mike', null, 'Sarah']);
      expect(matches.matched, {
        'D': const VoiceMatch(profileId: 's1', name: 'Sarah'),
        'E': const VoiceMatch(profileId: 'm1', name: 'Mike'),
      });
      expect(matches.lookAlike, {
        'B': ['Mike', 'Sarah'],
      });
      expect(out.fullText, 'x');
    });

    test('matches survive the column round trip', () {
      final (_, matches) = VoiceLabelFinalizer.finalize(
          TranscriptionResult(fullText: '', segments: [seg('A', 0), seg(sarah, 2), seg(alike, 4)]), names);
      final back = VoiceMatches.decode(matches.encode());
      expect(back.matched, matches.matched);
      expect(back.lookAlike, matches.lookAlike);
      expect(back.isMatched('C'), isTrue); // A and the look-alike B come first
    });

    test('nobody matched: plain letters, empty matches (nothing stored)', () {
      final (out, matches) =
          VoiceLabelFinalizer.finalize(TranscriptionResult(fullText: '', segments: [seg('B', 0), seg('A', 2)]), names);
      expect([for (final s in out.segments) s.speaker], ['A', 'B']);
      expect(matches.isEmpty, isTrue);
      expect(matches.encode(), isNull);
    });

    test('the speaker links follow the new letters', () {
      final links = SpeakerLinks(
        source: 'llm',
        speakers: ['C', sarah, 'F'],
        unlinked: ['F'],
        boundaries: [
          BoundaryLink(
            chunkIndex: 1,
            startSec: 600,
            mapping: {'A': 'C', 'B': 'F', sarah: sarah},
            newSpeakers: ['F'],
            confidence: 0.4,
            uncertain: true,
            source: 'llm',
          ),
        ],
      );
      final (out, _) = VoiceLabelFinalizer.finalize(
        TranscriptionResult(fullText: '', segments: [seg('C', 0), seg(sarah, 2), seg('F', 700)], speakerLinks: links),
        names,
      );
      final l = out.speakerLinks!;
      expect(l.speakers, ['A', 'C', 'B']);
      expect(l.unlinked, ['B']);
      expect(l.boundaries.single.mapping, {'A': 'A', 'B': 'B', sarah: 'C'});
      expect(l.boundaries.single.newSpeakers, ['B']);
      expect(l.boundaries.single.uncertain, isTrue);
    });
  });

  group('SpeakerLinks.relabel', () {
    test('renames every label, joins two that land on one, keeps unknown ones', () {
      const links = SpeakerLinks(
        source: 'llm',
        speakers: ['A', 'B', 'C'],
        unlinked: ['B', 'C'],
        userActions: [
          {'type': 'merge', 'from': 'C', 'to': 'A'},
        ],
      );
      final r = links.relabel({'B': 'X', 'C': 'X'});
      expect(r.speakers, ['A', 'X']);
      expect(r.unlinked, ['X']);
      expect(r.userActions.single, {'type': 'merge', 'from': 'X', 'to': 'A'});
      expect(r.source, 'llm');
      expect(identical(links.relabel(const {}), links), isTrue);
    });
  });

  test('showNames: known voices by name in the live text, the rest unchanged', () {
    final shown = VoiceLabelFinalizer.showNames([seg(sarah, 0), seg(alike, 2), seg('A', 4)], names);
    expect([for (final s in shown) s.speaker], ['Sarah', 'Mike or Sarah', 'A']);
  });
}
