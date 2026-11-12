// Q2 #10: speaker letters leaked into AI prose ("Samantha and B reviewed…",
// chat sources "0:04 · B"). Unnamed speakers reach the model as "Speaker B",
// and the model is told not to name them.
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/utils/transcript_context.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/summary_service.dart';

TranscriptSegment seg(int id, String speakerId, String label, String text, {int startMs = 0}) => TranscriptSegment(
      id: id,
      transcriptId: 't1',
      speakerId: speakerId,
      speakerLabel: label,
      startMs: startMs,
      endMs: startMs + 4000,
      segmentText: text,
      orderIndex: id,
    );

void main() {
  // As the meeting recording was stored: A named Samantha, B never renamed.
  final meeting = [
    seg(1, 'A', 'Samantha', 'Launch is March 14.'),
    seg(2, 'B', 'B', 'Price stays at 149.', startMs: 4000),
    seg(3, 'Unknown', 'Unknown', 'Okay.', startMs: 8000),
  ];

  group('display names', () {
    test('a renamed speaker shows their name', () {
      expect(TranscriptContext.displayName(seg(1, 'A', 'Samantha', 'x')), 'Samantha');
      expect(TranscriptContext.isNamed(seg(1, 'A', 'Samantha', 'x')), isTrue);
    });

    test('an unnamed speaker is "Speaker B", never a bare letter', () {
      expect(TranscriptContext.displayName(seg(2, 'B', 'B', 'x')), 'Speaker B');
      expect(TranscriptContext.displayName(seg(2, 'B', '', 'x')), 'Speaker B');
      expect(TranscriptContext.displayName(seg(2, 'B', '  B ', 'x')), 'Speaker B');
      expect(TranscriptContext.displayName(seg(2, '2', '2', 'x')), 'Speaker 2');
    });

    test('unattributed lines are "Unknown speaker"', () {
      expect(TranscriptContext.displayName(seg(3, 'Unknown', 'Unknown', 'x')), 'Unknown speaker');
      expect(TranscriptContext.displayName(seg(3, '@', '@', 'x')), 'Unknown speaker');
    });

    test('raw Gemini ids ("spk:0" as stored by 1.1.1, "spk_1") are ids, not names', () {
      expect(TranscriptContext.isNamed(seg(5, 'spk:0', 'spk:0', 'x')), isFalse);
      expect(TranscriptContext.displayName(seg(5, 'spk:0', 'spk:0', 'x')), 'Speaker spk:0');
      expect(TranscriptContext.isNamed(seg(5, 'spk_1', 'spk_1', 'x')), isFalse);
      expect(TranscriptContext.displayName(seg(5, 'spk:0', 'Priya', 'x')), 'Priya');
    });

    test('a provider id that is already a name stays that name', () {
      expect(TranscriptContext.displayName(seg(4, 'Daniel', 'Daniel', 'x')), 'Daniel');
    });

    test('renaming later changes what is shown (rendered from the current label)', () {
      final before = seg(2, 'B', 'B', 'x');
      final after = seg(2, 'B', 'Daniel', 'x');
      expect(TranscriptContext.displayName(before), 'Speaker B');
      expect(TranscriptContext.displayName(after), 'Daniel');
    });
  });

  group('text sent to the model', () {
    test('summary transcript and speaker list use display names', () {
      expect(TranscriptContext.speakerLabeledText(meeting),
          'Samantha: Launch is March 14.\nSpeaker B: Price stays at 149.\nUnknown speaker: Okay.');
      expect(TranscriptContext.speakers(meeting), ['Samantha', 'Speaker B', 'Unknown speaker']);
      expect(TranscriptContext.unnamedSpeakers(meeting), ['Speaker B', 'Unknown speaker']);
    });

    test('chat transcript uses display names', () {
      expect(TranscriptContext.citable(meeting).text,
          '[#1 0:00] Samantha: Launch is March 14.\n'
          '[#2 0:04] Speaker B: Price stays at 149.\n'
          '[#3 0:08] Unknown speaker: Okay.');
    });

    test('no bare letter is left as a speaker anywhere', () {
      final lines = TranscriptContext.speakerLabeledText(meeting)!.split('\n');
      expect(lines.where((l) => RegExp(r'^[A-Z]: ').hasMatch(l)), isEmpty);
    });

    test('the note names the unnamed speakers', () {
      expect(TranscriptContext.unnamedSpeakerNote(const []), '');
      expect(
          TranscriptContext.unnamedSpeakerNote(['Speaker B']),
          'Speaker B has not been named. Write that exactly as shown, never as a bare letter, '
          'and do not give them a name, even one mentioned in the conversation.');
      expect(TranscriptContext.unnamedSpeakerNote(['Speaker B', 'Speaker C', 'Unknown speaker']),
          startsWith('Speaker B, Speaker C and Unknown speaker have not been named. Write each exactly as shown'));
    });
  });

  group('summary prompt', () {
    String build({List<String> unnamed = const []}) => SummaryPromptBuilder.build(
          template: SettingsState.defaultSummaryPrompt,
          transcript: TranscriptContext.speakerLabeledText(meeting)!,
          speakers: TranscriptContext.speakers(meeting),
          unnamedSpeakers: unnamed,
        );

    test('with every speaker named the message is unchanged (no note)', () {
      final named = [seg(1, 'A', 'Emma', 'hi'), seg(2, 'B', 'Ben', 'hello')];
      final sent = SummaryPromptBuilder.build(
        template: 'Three lines.',
        transcript: TranscriptContext.speakerLabeledText(named)!,
        speakers: TranscriptContext.speakers(named),
        unnamedSpeakers: TranscriptContext.unnamedSpeakers(named),
      );
      expect(sent,
          'Three lines.\n\nSpeakers: Emma, Ben\n\nTranscript:\nEmma: hi\nBen: hello\n\n${SummaryPromptBuilder.outputContract}');
    });

    test('unnamed speakers get the note just before the output contract', () {
      final sent = build(unnamed: TranscriptContext.unnamedSpeakers(meeting));
      final note = TranscriptContext.unnamedSpeakerNote(['Speaker B', 'Unknown speaker']);
      expect(sent, contains('Speakers: Samantha, Speaker B, Unknown speaker'));
      expect(sent, endsWith('\n\n$note\n\n${SummaryPromptBuilder.outputContract}'));
      // The rest is exactly the message without the note.
      expect(sent.replaceFirst('\n\n$note', ''), build());
    });
  });

  test('chat instructions say not to name unnamed speakers', () {
    final prompt = ChatService.systemPrompt('[#1 0:00] Speaker B: hi');
    expect(prompt, contains('Refer to speakers by the names used in the transcript. '));
    expect(prompt, contains('A speaker written as "Speaker B" or "Unknown speaker" has not been named'));
    expect(prompt, contains('do not give them a name, even one mentioned in the conversation.'));
  });
}
