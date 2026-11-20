import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/features/voices/services/voice_audio.dart';
import 'package:holo/features/voices/services/voice_lead_in.dart';

void main() {
  const sr = 24000;

  // Sarah: 2 clips (2.0 s, 3.5 s); Mike: 1 clip (2.25 s).
  final people = [
    (profileId: 'sarah', clipSamples: [2 * sr, (3.5 * sr).round()]),
    (profileId: 'mike', clipSamples: [(2.25 * sr).round()]),
  ];

  test('spans: 1 s between one person\'s clips, 3 s between people, 3 s before the recording', () {
    final plan = LeadInPlan.compute(people);
    expect(plan.spans.map((s) => (s.profileId, s.clipIndex, s.start, s.end)).toList(), [
      ('sarah', 0, 0.0, 2.0),
      ('sarah', 1, 3.0, 6.5), // + 1 s gap
      ('mike', 0, 9.5, 11.75), // + 3 s gap
    ]);
    expect(plan.seconds, 14.75); // + trailing 3 s
    expect(plan.totalSamples, 14.75 * sr);

    final noTail = LeadInPlan.compute(people, trailingGap: false);
    expect(noTail.seconds, 11.75);
    expect(noTail.spans.last.end, 11.75);
  });

  test('empty clips and people with none are skipped, clip indexes kept', () {
    final plan = LeadInPlan.compute([
      (profileId: 'nobody', clipSamples: <int>[]),
      (profileId: 'sarah', clipSamples: [0, sr]),
    ]);
    expect(plan.spans.single.clipIndex, 1);
    expect(plan.spans.single.start, 0.0);
    expect(plan.seconds, 4.0);
    expect(LeadInPlan.compute([]).seconds, 0.0);
  });

  test('WAV: header + every sample; clips at their span, silence is zeros', () {
    final plan = LeadInPlan.compute(people);
    Uint8List clip(int samples, int value) {
      final d = ByteData(samples * 2);
      for (var i = 0; i < samples; i++) {
        d.setInt16(i * 2, value, Endian.little);
      }
      return d.buffer.asUint8List();
    }

    final pcm = {
      'sarah': [clip(2 * sr, 1000), clip((3.5 * sr).round(), 2000)],
      'mike': [clip((2.25 * sr).round(), -3000)],
    };
    final wav = VoiceLeadIn.wavBytes(plan, pcm);
    expect(wav.length, 44 + plan.totalSamples * 2);

    final header = ByteData.sublistView(wav, 0, 44);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(header.getUint32(4, Endian.little), 36 + plan.totalSamples * 2);
    expect(header.getUint32(24, Endian.little), sr);
    expect(header.getUint32(40, Endian.little), plan.totalSamples * 2);

    final samples = ByteData.sublistView(wav, 44);
    int at(double sec) => samples.getInt16((sec * sr).round() * 2, Endian.little);
    expect(at(0), 1000);
    expect(at(1.99), 1000);
    expect(at(2.0), 0); // first gap starts on the exact sample
    expect(at(2.5), 0);
    expect(at(3.0), 2000);
    expect(at(6.0), 2000);
    expect(at(8.0), 0);
    expect(at(9.5), -3000);
    expect(at(11.7), -3000);
    expect(at(11.75), 0);
    expect(at(14.7), 0);

    // Every sample outside a span is zero.
    final spanSamples = plan.spans.fold<int>(0, (n, s) => n + ((s.end - s.start) * sr).round());
    var nonZero = 0;
    for (var i = 0; i < plan.totalSamples; i++) {
      if (samples.getInt16(i * 2, Endian.little) != 0) nonZero++;
    }
    expect(nonZero, spanSamples);
  });

  test('peaksFromPcm: loudest bar is 1, silence is 0', () {
    final pcm = Int16List(400);
    for (var i = 100; i < 200; i++) {
      pcm[i] = 8000;
    }
    pcm[350] = -16000;
    final bars = VoiceAudio.peaksFromPcm(pcm, 4);
    expect(bars, [0.0, 0.5, 0.0, 1.0]);
    expect(VoiceAudio.peaksFromPcm(Int16List(0), 3), [0.0, 0.0, 0.0]);
    expect(VoiceAudio.peaksFromPcm(Int16List(2), 5).length, 5);
  });
}
