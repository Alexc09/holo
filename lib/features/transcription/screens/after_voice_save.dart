// After a speaker's voice is saved from this transcript (the Rename speaker
// tray's "Save voice to a profile", or select mode's "Save as voice clip"):
// holo asks before renaming the speaker to the person (D3 notes 1–6,
// HANDOFF §6.16, prototype v2-detail.js dvAfterVoiceSaved). The clip is
// saved, the tray has closed and select mode has ended by the time [run]
// starts.
//
// - Rename → "Speaker B is now Sarah" · "Clip saved to Sarah"; its Undo takes
//   back only the rename (and the voice-profile mark), the clip stays.
// - Another speaker here is already Sarah → "Same person?": Merge →
//   "Speaker B merged into Sarah" · "Clip saved to Sarah" (Undo: the merge
//   only); Keep separate renames as above; closed unanswered → as Keep.
// - Keep Speaker B, or closed unanswered → "Clip saved to Sarah" ("Sarah
//   saved" for a new person); its Undo takes the clip back.
// - Already called Sarah (any case) → no question, just the saved toast.

import 'package:flutter/widgets.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../voices/widgets/add_clip_flow.dart' show AddClipResult;
import '../services/rename_after_voice_save.dart';
import 'recording_actions.dart';

/// An answer to "Same person?".
enum SamePersonAnswer { merge, keepSeparate }

/// "Rename Speaker B to Sarah?" · Keep Speaker B / Rename. True only for
/// Rename; Keep and closing the dialog give false.
Future<bool> askRenameAfterVoiceSave(BuildContext context, SpeakerRenameOffer offer) => showConfirmDialog(
      context,
      title: 'Rename ${offer.shownAs} to ${offer.to}?',
      message: 'Every ${offer.shownAs} line in this transcript will show as ${offer.to}.',
      confirmLabel: 'Rename',
      cancelLabel: 'Keep ${offer.shownAs}',
      icon: HoloIcons.edit,
    );

/// D23 "Same person?" for a name another speaker here ([into]) already has;
/// null when closed without an answer.
Future<SamePersonAnswer?> askSamePerson(BuildContext context, {required String was, required String into}) async {
  final merge = await showConfirmDialogAnswer(
    context,
    title: 'Same person?',
    message: '“$into” is already a speaker here. Merge $was into $into so the transcript shows one person?',
    confirmLabel: 'Merge',
    cancelLabel: 'Keep separate',
    icon: HoloIcons.merge,
  );
  return merge == null ? null : (merge ? SamePersonAnswer.merge : SamePersonAnswer.keepSeparate);
}

/// The toast after a voice save: its [undo] is the one the toast's Undo runs.
typedef VoiceSaveToast = void Function(String message, {String? sub, Future<void> Function()? undo});

/// The question and what each answer does. The dialogs and the toast come
/// in as functions, so a unit test can answer them on an in-memory database.
class AfterVoiceSave {
  AfterVoiceSave({
    required this.actions,
    required this.transcript,
    required this.askRename,
    required this.askSamePerson,
    required this.toast,
    required this.stillOpen,
  });

  final RecordingActions actions;
  final Transcript transcript;
  final Future<bool> Function(SpeakerRenameOffer offer) askRename;
  final Future<SamePersonAnswer?> Function({required String was, required String into}) askSamePerson;
  final VoiceSaveToast toast;

  /// The recording page is still showing (its `mounted`).
  final bool Function() stillOpen;

  /// "Clip saved to Sarah", or "Sarah saved" for a new person (as the
  /// add-a-clip flow's own toast).
  static String savedMessage(AddClipResult saved) =>
      saved.newPerson ? '${saved.profileName.trim()} saved' : 'Clip saved to ${saved.profileName.trim()}';

  Future<void> run(String speakerId, AddClipResult saved) async {
    final segments = await actions.segments(transcript.id);
    if (!stillOpen()) return;
    final clipSaved = savedMessage(saved);
    void savedToast() => toast(clipSaved, sub: saved.sub.isEmpty ? null : saved.sub, undo: saved.undo);

    final offer = renameOfferAfterVoiceSave(segments, speakerId: speakerId, personName: saved.profileName);
    if (offer == null) return savedToast();
    final rename = await askRename(offer);
    if (!stillOpen()) return;
    if (!rename) return savedToast();

    final key = offer.to.toLowerCase();
    final twin =
        segments.where((s) => s.speakerId != speakerId && TranscriptContext.displayName(s).toLowerCase() == key).firstOrNull;
    if (twin != null) {
      final into = TranscriptContext.displayName(twin);
      final answer = await askSamePerson(was: offer.shownAs, into: into);
      if (!stillOpen()) return;
      switch (answer) {
        case null:
          return savedToast();
        case SamePersonAnswer.merge:
          // Also drops this speaker's voice-profile match; Undo puts it back.
          final undo = await actions.mergeSpeakerInto(transcript, from: speakerId, to: twin.speakerId, stillOpen: stillOpen);
          if (stillOpen()) toast('${offer.shownAs} merged into $into', sub: clipSaved, undo: undo);
          return;
        case SamePersonAnswer.keepSeparate:
          break; // two speakers may share a name: rename as typed
      }
    }
    // A rename means a voice-profile match (or "sounded alike") was wrong.
    final undo = await actions.renameSpeaker(transcript.id, speakerId, from: offer.fromLabel, to: offer.to);
    if (stillOpen()) toast('${offer.shownAs} is now ${offer.to}', sub: clipSaved, undo: undo);
  }
}
