// D3.1 logic (no UI yet): after a speaker's voice is saved to a person,
// holo offers to rename that speaker only when it isn't already shown with
// the person's name.
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/transcription/services/rename_after_voice_save.dart';

TranscriptSegment _seg(int id, String speakerId, String label) => TranscriptSegment(
      id: id,
      transcriptId: 't1',
      speakerId: speakerId,
      speakerLabel: label,
      startMs: id * 5000,
      endMs: id * 5000 + 5000,
      segmentText: 'line $id',
      orderIndex: id,
    );

void main() {
  final segments = [_seg(0, 'A', 'A'), _seg(1, 'B', 'B'), _seg(2, 'C', 'Emily'), _seg(3, 'B', 'B')];

  test('an unnamed speaker gets an offer: "Speaker B" to Sarah', () {
    final offer = renameOfferAfterVoiceSave(segments, speakerId: 'B', personName: ' Sarah ');
    expect(offer, isNotNull);
    expect(offer!.speakerId, 'B');
    expect(offer.fromLabel, 'B');
    expect(offer.shownAs, 'Speaker B');
    expect(offer.to, 'Sarah');
  });

  test('a speaker already shown as the person gets no offer (any case)', () {
    expect(renameOfferAfterVoiceSave(segments, speakerId: 'C', personName: 'emily'), isNull);
  });

  test('a speaker with another name gets an offer', () {
    final offer = renameOfferAfterVoiceSave(segments, speakerId: 'C', personName: 'Rachel');
    expect(offer?.shownAs, 'Emily');
    expect(offer?.to, 'Rachel');
  });

  test('no lines for that speaker, or an empty name: no offer', () {
    expect(renameOfferAfterVoiceSave(segments, speakerId: 'Z', personName: 'Sarah'), isNull);
    expect(renameOfferAfterVoiceSave(segments, speakerId: 'B', personName: '  '), isNull);
  });
}
