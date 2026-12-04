import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/utils/transcript_context.dart';
import 'package:holo/features/chat/services/chat_service.dart';

TranscriptSegment seg(int id, int order, String speakerId, String label, int startMs, String text) =>
    TranscriptSegment(
      id: id,
      transcriptId: 't1',
      speakerId: speakerId,
      speakerLabel: label,
      startMs: startMs,
      endMs: startMs + 5000,
      segmentText: text,
      orderIndex: order,
    );

void main() {
  group('CitationParser', () {
    test('finds handles in every accepted form, in order, de-duplicated', () {
      const text = 'Sarah owns it [#7]. Tom sends quotes [#8, #9][#7]. Later (#12) and [3] and [#4 3:59].';
      expect(CitationParser.handles(text, max: 10), [7, 8, 9, 12, 3, 4]);
    });

    test('reads full-width 【#n】 markers (gpt-oss on Groq writes them) but leaves 【notes】 alone', () {
      const text = 'Sarah owns it 【#2】. Tom sends quotes 【#3, #4】. 【注意】 see 【5】.';
      expect(CitationParser.handles(text, max: 10), [2, 3, 4]);
      expect(CitationParser.strip(text), 'Sarah owns it. Tom sends quotes. 【注意】 see 【5】.');
    });

    test('caps at three by default', () {
      expect(CitationParser.handles('[#1] [#2] [#3] [#4]'), [1, 2, 3]);
    });

    test('strip removes markers and tidies spacing', () {
      const text = 'Sarah owns it [#7]. Tom sends the quotes [#8, #9] today .';
      expect(CitationParser.strip(text), 'Sarah owns it. Tom sends the quotes today.');
    });

    test('leaves ordinary brackets and years alone', () {
      const text = 'The budget (2024) was [approved] by all (3) teams.';
      expect(CitationParser.strip(text), text);
      expect(CitationParser.handles(text), isEmpty);
    });

    test('parse returns both', () {
      final r = CitationParser.parse('Yes [#2].');
      expect(r.text, 'Yes.');
      expect(r.handles, [2]);
    });
  });

  group('CitationParser with markdown marks', () {
    test('bold or italic handles are citations and leave no marks behind', () {
      final r = CitationParser.parse('Budget was cut [__#2__, __#4__]. Ben agreed [**#7**].');
      expect(r.handles, [2, 4, 7]);
      expect(r.text, 'Budget was cut. Ben agreed.');
      expect(CitationParser.handles('See (*#3*) and 【__#5__】'), [3, 5]);
    });

    test('ordinary bold text and numbers are left alone', () {
      const text = 'It costs **12** dollars (__2024__) and [__note__].';
      expect(CitationParser.handles(text), isEmpty);
      expect(CitationParser.strip(text), text);
    });
  });

  group('TranscriptContext', () {
    final segments = [
      seg(10, 0, 'A', 'Emma', 0, 'Okay, let us start.'),
      seg(11, 1, 'A', 'Emma', 21000, 'Three things today.'),
      seg(12, 2, 'B', '', 34000, 'Releases went well.'),
      seg(13, 3, 'C', 'Sarah', 3725000, '   '),
      seg(14, 4, 'C', 'Sarah', 3730000, 'I will take the permissions screen.'),
    ];

    test('speakers are distinct, in order, an unnamed one as "Speaker B"', () {
      expect(TranscriptContext.speakers(segments), ['Emma', 'Speaker B', 'Sarah']);
    });

    test('speakerLabeledText merges consecutive turns and skips blanks', () {
      expect(
        TranscriptContext.speakerLabeledText(segments),
        'Emma: Okay, let us start. Three things today.\nSpeaker B: Releases went well.\nSarah: I will take the permissions screen.',
      );
      expect(TranscriptContext.speakerLabeledText(const []), isNull);
    });

    test('citable gives one handle per non-empty line and maps back to ids', () {
      final c = TranscriptContext.citable(segments);
      expect(c.lineCount, 4);
      expect(
        c.text,
        '[#1 0:00] Emma: Okay, let us start.\n'
        '[#2 0:21] Emma: Three things today.\n'
        '[#3 0:34] Speaker B: Releases went well.\n'
        '[#4 1:02:10] Sarah: I will take the permissions screen.',
      );
      expect(c.segmentIdFor(1), 10);
      expect(c.segmentIdFor(4), 14);
      expect(c.segmentIdFor(3), 12);
      expect(c.segmentIdFor(99), isNull);
      expect(c.segmentIdFor(0), isNull);
    });

    test('timestamp formats minutes and hours', () {
      expect(TranscriptContext.timestamp(0), '0:00');
      expect(TranscriptContext.timestamp(239000), '3:59');
      expect(TranscriptContext.timestamp(3725000), '1:02:05');
    });

    test('system prompt carries citation rules and the summary only when asked', () {
      final plain = ChatService.systemPrompt('T');
      expect(plain, contains('Transcript:\nT'));
      expect(plain, isNot(contains('[#12]')));
      final rich = ChatService.systemPrompt('T', summary: 'S', citations: true);
      expect(rich, contains('cite that line as [#12]'));
      expect(rich, contains('Summary:\nS'));
      expect(ChatService.systemPrompt(''), isNot(contains('Transcript')));
    });
  });
}
