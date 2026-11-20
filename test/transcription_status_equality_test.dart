import 'package:flutter_test/flutter_test.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

void main() {
  test('equal fields compare equal; a different percent does not', () {
    const a = TranscriptionStatus(state: TranscriptionState.transcribing, progress: 0.42, phaseLabel: 'x');
    const b = TranscriptionStatus(state: TranscriptionState.transcribing, progress: 0.42, phaseLabel: 'x');
    const c = TranscriptionStatus(state: TranscriptionState.transcribing, progress: 0.43, phaseLabel: 'x');
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(c));
  });
}
