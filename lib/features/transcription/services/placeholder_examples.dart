import '../../../core/config/app_tuning.dart';
import '../../../core/config/phone_ai_tuning.dart' show PhoneRoughNotes;
import '../../../core/database/app_database.dart';
import '../../../core/utils/transcript_context.dart';
import '../../local_ai/services/rough_notes.dart'
    show roughNotesLines, roughNotesParts, roughPointsCap, roughPointsForSeconds;
import 'summary_service.dart';
import 'tag_service.dart';

/// What a prompt placeholder turns into, for the editor's press-and-hold
/// preview. [example] comes from the same code that fills the placeholder
/// before an AI call, run on a made-up meeting, so it can't drift.
class PlaceholderExample {
  const PlaceholderExample({required this.name, required this.description, required this.example});

  /// As the editor shows it: "transcript".
  final String name;

  /// One plain line: what the AI gets in its place.
  final String description;
  final String example;
}

/// Examples for the Settings › Prompts chips. Fictional "Weekly product
/// sync" between Hannah and Marcus (the README's demo names); never user data.
abstract final class PlaceholderExamples {
  static TranscriptSegment _seg(int i, String speaker, String name, int startMs, int endMs, String text) =>
      TranscriptSegment(
        id: i + 1,
        transcriptId: 'example',
        speakerId: speaker,
        speakerLabel: name,
        startMs: startMs,
        endMs: endMs,
        segmentText: text,
        orderIndex: i,
      );

  static final List<TranscriptSegment> sampleSegments = [
    _seg(0, 'A', 'Hannah', 0, 4200, "Morning! Let's start with the beta numbers."),
    _seg(1, 'B', 'Marcus', 4200, 11000, 'Sign-ups are up 18% since the new onboarding went live.'),
    _seg(2, 'A', 'Hannah', 11000, 15500, 'Great. Can we ship the export fix by Friday?'),
    _seg(3, 'B', 'Marcus', 15500, 20000, "Yes, I'll have it ready for review on Thursday."),
  ];

  /// Rough notes' points per part (app.json `phoneAi.roughNotes`).
  static PhoneRoughNotes get _points => appTuning.phoneAi.roughNotes;

  /// A 10-minute part, for the `{max_points}` example.
  static const double _tenMinutesSeconds = 600;

  static const List<String> sampleTags = ['meeting', 'product', 'planning'];

  /// The sample's summary, as `transcripts.summary` stores it.
  static const StructuredSummary sampleSummary = StructuredSummary(
    overview: 'Hannah and Marcus reviewed the beta: sign-ups are up 18% since the new onboarding.',
    actions: [SummaryAction(owner: 'Marcus', text: 'Have the export fix ready for review on Thursday.')],
  );

  /// The example for [name]; [tagging] picks the tagging prompt's
  /// `{transcript}` (plain text) over the summary's (one line per turn).
  /// Null for a placeholder without one.
  static PlaceholderExample? of(String name, {required bool tagging}) {
    final segs = sampleSegments;
    return switch (name) {
      'transcript' when tagging => PlaceholderExample(
          name: name,
          description: "The recording's summary if it has one, otherwise the whole transcript",
          example: TagService.input(
            transcriptText: AppDatabase.fullTextOf(segs),
            summary: sampleSummary.toPlainText(),
          ).text,
        ),
      'transcript' => PlaceholderExample(
          name: name,
          description: 'The full transcript, one line per speaker turn (no timestamps)',
          example: TranscriptContext.speakerLabeledText(segs)!,
        ),
      'speakers' => PlaceholderExample(
          name: name,
          description: 'Everyone who speaks, in order (unnamed ones read “Speaker B”)',
          example: SummaryPromptBuilder.speakerLine(TranscriptContext.speakers(segs)),
        ),
      'allowed_tags' || 'tags' => PlaceholderExample(
          name: name,
          description: 'Your tag list from Settings › Tags, comma-separated',
          example: TagService.tagList(sampleTags),
        ),
      'max_points' => PlaceholderExample(
          name: name,
          description: 'The most points kept for each part: about one per ${_points.secondsPerPoint} seconds, '
              'from ${_points.minPoints} to ${_points.maxPoints}',
          example: '${roughPointsCap(roughNotesParts(roughNotesLines(segs)).first)} for this 20-second sample, '
              '${roughPointsForSeconds(_tenMinutesSeconds)} for a 10-minute part',
        ),
      _ => null,
    };
  }
}
