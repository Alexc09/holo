// After a speaker's voice is saved to a person (Rename speaker tray › Save
// voice to a profile, or select mode › Save as voice clip): whether holo
// should offer to rename that speaker to the person's name (D3.1).

import '../../../core/database/app_database.dart';
import '../../../core/utils/transcript_context.dart';

/// Renaming [speakerId], shown today as [shownAs] (its stored label is
/// [fromLabel]), to the person's name [to].
class SpeakerRenameOffer {
  const SpeakerRenameOffer({required this.speakerId, required this.fromLabel, required this.shownAs, required this.to});
  final String speakerId;
  final String fromLabel;
  final String shownAs;
  final String to;
}

/// The offer, or null when there's nothing to ask: the speaker has no lines
/// in [segments], or is already shown as [personName] (trimmed, any case).
SpeakerRenameOffer? renameOfferAfterVoiceSave(
  Iterable<TranscriptSegment> segments, {
  required String speakerId,
  required String personName,
}) {
  final self = segments.where((s) => s.speakerId == speakerId).firstOrNull;
  final to = personName.trim();
  if (self == null || to.isEmpty) return null;
  final shownAs = TranscriptContext.displayName(self);
  if (shownAs.trim().toLowerCase() == to.toLowerCase()) return null;
  return SpeakerRenameOffer(speakerId: speakerId, fromLabel: self.speakerLabel, shownAs: shownAs, to: to);
}
