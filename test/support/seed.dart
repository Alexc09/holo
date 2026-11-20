// Test kit: rows for the database under test. Only the fields given are
// written; the rest keep the table's defaults.
import 'package:drift/drift.dart' show Value;
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/voices/services/voice_repository.dart';

/// A recording row; its audio path defaults to `/<id>.m4a` (no file).
Future<void> seedRecording(
  AppDatabase db,
  String id, {
  required String title,
  String? audioPath,
  int? durationMs,
  int? fileSize,
  String? folder,
  bool? transcribed,
  DateTime? createdAt,
}) =>
    db.insertRecording(RecordingsCompanion.insert(
      id: id,
      title: title,
      audioFilePath: audioPath ?? '/$id.m4a',
      durationMs: Value.absentIfNull(durationMs),
      fileSize: Value.absentIfNull(fileSize),
      folder: Value.absentIfNull(folder),
      isTranscribed: Value.absentIfNull(transcribed),
      createdAt: Value.absentIfNull(createdAt),
    ));

/// One transcript line: speaker id, speaker label, start and end (ms), text.
typedef SeedLine = (String speaker, String label, int startMs, int endMs, String text);

/// Transcript [id] of [recordingId] with [lines] in order. Its full text is
/// the lines joined by spaces unless [fullText] is given.
Future<void> seedTranscript(
  AppDatabase db,
  String recordingId, {
  required String id,
  List<SeedLine> lines = const [],
  String? fullText,
  String? summary,
  String? gist,
}) async {
  await db.insertTranscript(TranscriptsCompanion.insert(
    id: id,
    recordingId: recordingId,
    fullText: fullText ?? lines.map((l) => l.$5).join(' '),
    summary: Value.absentIfNull(summary),
    gist: Value.absentIfNull(gist),
  ));
  if (lines.isEmpty) return;
  await db.insertSegments([
    for (final (i, (speaker, label, start, end, text)) in lines.indexed)
      TranscriptSegmentsCompanion.insert(
        transcriptId: id,
        speakerId: speaker,
        speakerLabel: label,
        startMs: start,
        endMs: end,
        segmentText: text,
        orderIndex: i,
      ),
  ]);
}

/// Saved voice profiles named [names], in order; returns their ids.
Future<List<String>> seedPeople(AppDatabase db, Iterable<String> names) async {
  final repo = VoiceProfileRepository(db);
  return [for (final n in names) (await repo.createPerson(n)).id];
}
