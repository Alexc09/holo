// After the recorder's Stop has saved a recording: the "Saved to …" toast
// and, with voice profiles to ask about, "Any known speakers?". Kept out of
// recording_screen.dart (over 600 lines) so a test can drive it.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/glass_toasts.dart';
import '../../transcription/services/background_transcription_manager.dart';
import '../../voices/widgets/who_is_in.dart' show showWhoWasSpeakingSheet;

/// How long after "Any known speakers?" starts rising the "Saved to …" toast
/// shows (D3 note 24, prototype v2-home.js): the sheet is up by then, so the
/// toast appears above it rather than at the bottom first and then jumping
/// up when the sheet opens.
const savedToastAfterSheet = Duration(milliseconds: 450);

/// Shows the "Saved to …" toast ([message], with [action]). With [askPeople]
/// it first opens "Any known speakers?" on [nav], which starts the
/// transcription itself; with no navigator to ask on, it transcribes
/// [recordingId] with nobody picked, so Auto-transcribe still runs.
Future<void> showSavedAfterStop({
  required ProviderContainer container,
  required GlassToasts toasts,
  required String message,
  required ToastAction action,
  required String recordingId,
  required bool askPeople,
  BuildContext? nav,
}) async {
  void toast() => toasts.show(message, kind: ToastKind.success, action: action);
  if (!askPeople) return toast();
  if (nav == null || !nav.mounted) {
    toast();
    unawaited(container.read(backgroundTranscriptionProvider.notifier).startTranscription(recordingId));
    return;
  }
  unawaited(showWhoWasSpeakingSheet(nav, recordingId: recordingId));
  await Future<void>.delayed(savedToastAfterSheet);
  toast();
}
