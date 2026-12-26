// Transcribe again's confirm. Over a summary
// the Summaries pick can remake (a cloud model, or the phone's summary
// model) it asks what happens to the summary: Transcribe only keeps it,
// marked as made from the earlier transcript; Transcribe and summarize
// makes a new one with the default summary model, whatever Settings ›
// Auto-summarize says. Without a summary, or while AI runs on this phone
// only with a cloud Summaries pick, it keeps one button; on the phone a
// summary stays, marked the same way. Wording: assets/text/app_en.arb.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../home/providers/recordings_provider.dart' show databaseProvider;
import '../providers/phone_ai_view.dart' show JobPlace, aiRoutingProvider;

/// Asks before Transcribe again on [recordingId]. [title], [message] and
/// [confirmLabel] are the one-button dialog's ([destructive] styles that
/// button); the two-button one keeps [title] and [message]. Null: cancelled
/// (Cancel, a scrim tap, Back).
Future<TranscribeAgainSummary?> askTranscribeAgain(
  BuildContext context,
  WidgetRef ref, {
  required String recordingId,
  required String title,
  required String message,
  required String confirmLabel,
  bool destructive = false,
}) async {
  final db = ref.read(databaseProvider);
  final transcript = await db.getTranscriptForRecording(recordingId);
  final segments = transcript == null ? const <TranscriptSegment>[] : await db.getSegments(transcript.id);
  if (!context.mounted) return null;
  // The new transcript names its speakers afresh.
  final text = segments.any(TranscriptContext.isNamed) ? '$message ${AppText.transcribeAgainNames}' : message;
  final hasSummary = transcript?.hasSummary ?? false;
  // The phone's summary model remakes it too (one job, one flow, whatever
  // runs it).
  final canSummarize = ref.read(aiRoutingProvider).summaries != JobPlace.none;
  if (hasSummary && canSummarize) {
    return showChoiceDialog<TranscribeAgainSummary>(
      context,
      title: title,
      message: text,
      icon: HoloIcons.waveform,
      choices: [
        DialogChoice(label: AppText.transcribeOnly, value: TranscribeAgainSummary.keep),
        DialogChoice(
            label: AppText.transcribeAndSummarize, value: TranscribeAgainSummary.remake, style: DialogButtonStyle.primary),
      ],
    );
  }
  final ok = await showConfirmDialog(
    context,
    title: title,
    message: text,
    confirmLabel: confirmLabel,
    destructive: destructive,
    icon: HoloIcons.waveform,
  );
  if (!ok) return null;
  // On this phone only a cloud summary can't be remade: it stays, marked.
  return hasSummary ? TranscribeAgainSummary.keep : TranscribeAgainSummary.asSettings;
}
