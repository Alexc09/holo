import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/features/chat/widgets/citation_layout.dart';
import 'package:vesper/features/transcription/widgets/transcript_tab.dart';
import 'package:vesper/features/transcription/widgets/waveform_scrubber.dart';

TranscriptSegment seg(int id, int order, int startMs, int endMs, String speaker, String text) => TranscriptSegment(
      id: id,
      transcriptId: 't1',
      speakerId: speaker.toLowerCase(),
      speakerLabel: speaker,
      startMs: startMs,
      endMs: endMs,
      segmentText: text,
      orderIndex: order,
    );

CitedLine cite(int n, TranscriptSegment s) => CitedLine(
      number: n,
      segmentId: s.id,
      orderIndex: s.orderIndex,
      startMs: s.startMs,
      speakerId: s.speakerId,
      speaker: s.speakerLabel,
      text: s.segmentText,
    );

void main() {
  group('CitationLayout', () {
    final a = seg(1, 0, 74000, 80000, 'Daniel', 'We should ship the budget review before Friday');
    final b = seg(2, 1, 239000, 245000, 'Ben', 'Marketing wants the launch moved to October');

    test('a line quoting the source time wins', () {
      const text = '• Daniel asked for the review by Friday (1:14)\n• The launch moves to October';
      final layout = CitationLayout.build(text, [cite(1, a), cite(2, b)]);
      expect(layout.markersByLine[0], [1]);
      expect(layout.markersByLine[1], [2]);
    });

    test('otherwise the line sharing the most words', () {
      const text = 'Two things came up.\nThe budget review is due before Friday.\nMarketing wants October for the launch.';
      final layout = CitationLayout.build(text, [cite(1, a), cite(2, b)]);
      expect(layout.markersByLine[1], [1]);
      expect(layout.markersByLine[2], [2]);
    });

    test('no match → the last non-empty line, no duplicates', () {
      const text = 'Nothing relevant here.\n\n';
      final layout = CitationLayout.build(text, [cite(1, a), cite(1, a)]);
      expect(layout.markersByLine, {0: [1]});
    });

    test('no sources → no markers', () {
      expect(CitationLayout.build('Hello\nWorld', const []).markersByLine, isEmpty);
    });

    test('time formats as m:ss', () {
      expect(cite(1, a).time, '1:14');
      expect(cite(2, b).time, '3:59');
    });
  });

  group('waveformBars', () {
    test('is stable per id, 60 bars in range', () {
      final x = waveformBars('rec-1');
      final y = waveformBars('rec-1');
      final z = waveformBars('rec-2');
      expect(x.length, 60);
      expect(x, y);
      expect(x, isNot(z));
      expect(x.every((v) => v >= .08 && v <= 1), isTrue);
      expect(x.toSet().length, greaterThan(10));
    });
  });

  group('segmentIndexAt', () {
    final segs = [seg(1, 0, 0, 5000, 'A', 'a'), seg(2, 1, 5000, 9000, 'B', 'b'), seg(3, 2, 12000, 15000, 'A', 'c')];
    test('finds the line playback is in', () {
      expect(segmentIndexAt(segs, 0), 0);
      expect(segmentIndexAt(segs, 4999), 0);
      expect(segmentIndexAt(segs, 5000), 1);
      expect(segmentIndexAt(segs, 10000), 1); // gap: last started line
      expect(segmentIndexAt(segs, 99000), 2);
      expect(segmentIndexAt(const [], 10), -1);
    });
  });

  group('TranscriptModes', () {
    test('back order is select → edit → search', () {
      final m = TranscriptModes();
      m.enterSearch();
      m.enterEdit();
      m.enterSelect(1);
      expect(m.back(), isTrue);
      expect(m.select, isFalse);
      expect(m.edit, isTrue);
      expect(m.back(), isTrue);
      expect(m.edit, isFalse);
      expect(m.search, isTrue);
      expect(m.back(), isTrue);
      expect(m.any, isFalse);
      expect(m.back(), isFalse);
    });

    test('select all toggles', () {
      final m = TranscriptModes();
      m.enterSelect(1);
      m.selectAll([1, 2, 3]);
      expect(m.selectedIds, {1, 2, 3});
      m.selectAll([1, 2, 3]);
      expect(m.selectedIds, isEmpty);
    });
  });

  test('copied lines use "Name (m:ss): text"', () {
    final s = seg(1, 0, 0, 3000, 'Emma', 'Okay, let’s start.');
    expect(formatTranscriptLines([s]), 'Emma (00:00): Okay, let’s start.');
  });
}
