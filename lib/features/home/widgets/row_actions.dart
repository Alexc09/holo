import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/app_database.dart';
import '../../../core/services/share_sheet.dart';
import '../../../core/utils/transcript_context.dart';
import '../../transcription/services/audio_share.dart';
import '../../transcription/services/summary_service.dart';
import '../providers/recordings_provider.dart';

/// Builds the plain-text transcript ("Emma (3:59): …") for copy / share.
Future<String?> transcriptText(WidgetRef ref, String recordingId) async {
  final db = ref.read(databaseProvider);
  final t = await db.getTranscriptForRecording(recordingId);
  if (t == null) return null;
  final segments = await db.getSegments(t.id);
  if (segments.isEmpty) return t.fullText.isEmpty ? null : t.fullText;
  return segments
      .map((s) => '${TranscriptContext.displayName(s)} (${TranscriptContext.timestamp(s.startMs)}): ${s.segmentText}')
      .join('\n\n');
}

String? summaryText(TranscriptBrief? t) {
  if (t == null) return null;
  final s = SummaryParser.fromStored(summaryJson: t.summaryJson, summaryText: t.summary);
  if (s == null || s.isEmpty) return null;
  return s.toPlainText();
}

/// Quick-menu Share: the transcript
/// and summary as text through the system share sheet. Not transcribed yet:
/// the audio file instead (QA B1).
Future<void> shareRecordingAsText(BuildContext context, WidgetRef ref, Recording recording, TranscriptBrief? transcript) async {
  final text = await transcriptText(ref, recording.id);
  if (!context.mounted) return;
  if (text == null) {
    await shareRecordingAudio(context, recording);
    return;
  }
  final summary = summaryText(transcript);
  final body = StringBuffer(recording.title)..writeln()..writeln();
  if (summary != null) body..writeln('Summary')..writeln(summary)..writeln();
  body..writeln('Transcript')..write(text);
  await openShareSheet(context, (origin) => Share.share(body.toString(), subject: recording.title, sharePositionOrigin: origin));
}
