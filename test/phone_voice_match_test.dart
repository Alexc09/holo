// matchVoices (lib/core/local_ai/voice_match.dart): naming a phone
// transcript's speakers from the picked people's voice clips. Voices here are
// small vectors with known cosines; the real numbers come from the CAM++
// calibration in qa/voice-mech/phone/report.md.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/local_ai/voice_match.dart';
import 'package:holo/features/transcription/services/voice_label_finalizer.dart';
import 'package:holo/features/voices/services/voice_labels.dart';

/// A voice in the plane of axes [a] and [b], [degrees] away from axis [a]
/// (cosine to axis a = cos(degrees)). Five axes, so people can be far apart.
List<double> _voice(int a, {int b = 1, double degrees = 0}) {
  final v = List<double>.filled(5, 0);
  final r = degrees * math.pi / 180;
  v[a] += math.cos(r);
  v[b] += math.sin(r);
  return v;
}

/// The angle whose cosine is [cosine], for a voice that scores exactly that.
double _degreesFor(double cosine) => math.acos(cosine) * 180 / math.pi;

PhoneSpeakerVoice _speaker(List<List<double>> vectors, {double seconds = 30}) =>
    PhoneSpeakerVoice(vectors: vectors, speechSeconds: seconds);

PhonePersonVoice _person(String id, List<List<double>> clips) => PhonePersonVoice(profileId: id, clipVectors: clips);

/// Sarah's clips sit around axis 0, Mike's around axis 2, Emily's around axis 3.
final _sarah = _person('sarah', [_voice(0, degrees: 10), _voice(0, degrees: -10)]);
final _mike = _person('mike', [_voice(2, b: 3, degrees: 8), _voice(2, b: 3, degrees: -8)]);
final _emily = _person('emily', [_voice(3, b: 4, degrees: 5)]);

/// What the features side does with a verdict (V2_PORT_PLAN §3 step 6).
String? _label(PhoneVoiceVerdict v) => switch (v) {
      PhoneVoicePerson(:final profileId) => VoiceLabels.person(profileId),
      PhoneVoiceLookAlike(:final profileIds) => VoiceLabels.lookAlike(profileIds),
      PhoneVoiceUnnamed() => null,
    };

/// The calibrated numbers (app.json `phoneAi.voiceMatch`).
const _calibrated = PhoneVoiceMatchOptions(acceptCosine: 0.62, lookAlikeMargin: 0.10, minSpeakerSeconds: 4);

/// [matchVoices] with the calibrated numbers unless a test changes one.
Map<int, PhoneVoiceVerdict> _match({
  required Map<int, PhoneSpeakerVoice> speakers,
  required List<PhonePersonVoice> people,
  PhoneVoiceMatchOptions options = _calibrated,
}) =>
    matchVoices(speakers: speakers, people: people, options: options);

void main() {
  test('app.json holds the calibrated numbers', () {
    final d = PhoneVoiceMatchOptions.fromTuning(appTuning.phoneAi.voiceMatch);
    expect((d.acceptCosine, d.lookAlikeMargin, d.minSpeakerSeconds), (0.62, 0.10, 4));
  });

  test('two people: each speaker is named after their own voice', () {
    final out = _match(
      speakers: {
        0: _speaker([_voice(0, degrees: 20), _voice(0, degrees: 30)]),
        1: _speaker([_voice(2, b: 3, degrees: 15)]),
      },
      people: [_sarah, _mike],
    );
    expect((out[0] as PhoneVoicePerson).profileId, 'sarah');
    expect((out[1] as PhoneVoicePerson).profileId, 'mike');
    expect(out[0]!.scores['sarah']!.mean, greaterThan(0.85));
    expect(out[0]!.scores['mike']!.mean, lessThan(0.1));
  });

  test('a picked person who is absent names nobody, even a similar voice', () {
    // The closest different person in the calibration scored 0.585.
    final nearSarah = _voice(0, degrees: _degreesFor(0.585));
    final out = _match(
      speakers: {0: _speaker([nearSarah]), 1: _speaker([_voice(2, b: 3)])},
      people: [_person('sarah', [_voice(0)])],
    );
    expect(out[0], isA<PhoneVoiceUnnamed>());
    expect((out[0] as PhoneVoiceUnnamed).reason, PhoneVoiceUnnamedReason.noMatch);
    expect(out[0]!.scores['sarah']!.mean, closeTo(0.585, 1e-9));
    expect((out[1] as PhoneVoiceUnnamed).reason, PhoneVoiceUnnamedReason.noMatch);
  });

  test('the accept line: just over it the speaker is named, just under it they are not', () {
    PhoneVoiceVerdict at(double cosine) => _match(
          speakers: {0: _speaker([_voice(0, degrees: _degreesFor(cosine))])},
          people: [_person('sarah', [_voice(0)])],
          options: _calibrated,
        )[0]!;
    expect(at(0.6201), isA<PhoneVoicePerson>());
    expect(at(0.6199), isA<PhoneVoiceUnnamed>());
  });

  test('look-alikes: two people within the margin leave the speaker unnamed', () {
    // Speaker halfway between Sarah (axis 0) and Laura (axis 1): ~0.71 each.
    final out = _match(
      speakers: {0: _speaker([_voice(0, degrees: 45)]), 1: _speaker([_voice(0, degrees: 5)])},
      people: [_person('sarah', [_voice(0)]), _person('laura', [_voice(1, b: 0)])],
    );
    expect((out[0] as PhoneVoiceLookAlike).profileIds, ['laura', 'sarah']);
    expect(_label(out[0]!), 'vpx:laura+sarah');
    // A clear lead (cos 5° vs cos 85°) still names the other speaker.
    expect((out[1] as PhoneVoicePerson).profileId, 'sarah');

    // Through the finalizer the look-alike gets a letter and the note's names.
    final (named, matches) = VoiceLabelFinalizer.finalize(
      TranscriptionResult(fullText: 'a b', segments: [
        TranscriptionSegment(speaker: _label(out[0]!)!, start: 0, end: 1, text: 'a'),
        TranscriptionSegment(speaker: _label(out[1]!)!, start: 1, end: 2, text: 'b'),
      ]),
      {'sarah': 'Sarah', 'laura': 'Laura'},
    );
    expect(named.segments.map((s) => s.speaker), ['A', 'B']);
    expect(matches.lookAlike, {'A': ['Laura', 'Sarah']});
    expect(matches.matched['B']!.name, 'Sarah');
  });

  test('the margin line: a lead of exactly the margin names the best person', () {
    // Sarah scores cos 0°=1.0 off axis 0; Laura is placed so the gap is 0.1.
    final laura = _voice(0, b: 1, degrees: _degreesFor(0.9));
    final out = _match(
      speakers: {0: _speaker([_voice(0)])},
      people: [_person('sarah', [_voice(0)]), _person('laura', [laura])],
      options: const PhoneVoiceMatchOptions(acceptCosine: 0.62, lookAlikeMargin: 0.1 - 1e-9, minSpeakerSeconds: 4),
    );
    expect((out[0] as PhoneVoicePerson).profileId, 'sarah');
    final closer = _match(
      speakers: {0: _speaker([_voice(0)])},
      people: [_person('sarah', [_voice(0)]), _person('laura', [laura])],
      options: const PhoneVoiceMatchOptions(acceptCosine: 0.62, lookAlikeMargin: 0.1 + 1e-9, minSpeakerSeconds: 4),
    );
    expect(closer[0], isA<PhoneVoiceLookAlike>());
  });

  test('one person over-split into two speakers: both named, one letter after finalizing', () {
    final out = _match(
      speakers: {
        0: _speaker([_voice(0, degrees: 25)], seconds: 40),
        1: _speaker([_voice(2, b: 3)], seconds: 60),
        2: _speaker([_voice(0, degrees: -20)], seconds: 12),
      },
      people: [_sarah, _mike, _emily],
    );
    expect([for (final k in [0, 1, 2]) (out[k] as PhoneVoicePerson).profileId], ['sarah', 'mike', 'sarah']);

    final (named, matches) = VoiceLabelFinalizer.finalize(
      TranscriptionResult(fullText: 'x y z', segments: [
        for (final (i, k) in [0, 1, 2].indexed)
          TranscriptionSegment(speaker: _label(out[k]!)!, start: i.toDouble(), end: i + 1.0, text: 'x'),
      ]),
      {'sarah': 'Sarah', 'mike': 'Mike', 'emily': 'Emily'},
    );
    expect(named.segments.map((s) => s.label), ['Sarah', 'Mike', 'Sarah']);
    expect(named.segments.first.speaker, named.segments.last.speaker);
    expect(matches.matched.length, 2);
  });

  test('a short speaker is not named, however close the voice', () {
    final out = _match(
      speakers: {
        0: _speaker([_voice(0)], seconds: 3.9),
        1: _speaker([_voice(0)], seconds: 4),
      },
      people: [_sarah],
    );
    expect((out[0] as PhoneVoiceUnnamed).reason, PhoneVoiceUnnamedReason.tooShort);
    expect(out[0]!.scores['sarah']!.mean, greaterThan(0.95));
    expect((out[1] as PhoneVoicePerson).profileId, 'sarah');
  });

  test('nobody picked: every speaker stays unnamed', () {
    final out = _match(
      speakers: {0: _speaker([_voice(0)]), 1: _speaker([_voice(2)])},
      people: const [],
    );
    expect(out.keys, [0, 1]);
    for (final v in out.values) {
      expect((v as PhoneVoiceUnnamed).reason, PhoneVoiceUnnamedReason.nobodyPicked);
      expect(v.scores, isEmpty);
      expect(_label(v), isNull);
    }
  });

  test('a speaker with no embedding, or a person with no clips, names nobody', () {
    final out = _match(
      speakers: {0: _speaker(const []), 1: _speaker([_voice(2, b: 3)])},
      people: [_sarah, _person('mike', const [])],
    );
    expect((out[0] as PhoneVoiceUnnamed).reason, PhoneVoiceUnnamedReason.noVoice);
    expect((out[1] as PhoneVoiceUnnamed).reason, PhoneVoiceUnnamedReason.noMatch);
    expect(out[1]!.scores.keys, ['sarah']);
  });

  test('scores keep the best single clip too (for the calibration log)', () {
    final out = _match(
      speakers: {0: _speaker([_voice(0, degrees: 10)])},
      people: [_sarah],
    );
    final s = out[0]!.scores['sarah']!;
    expect(s.bestClip, closeTo(1.0, 1e-9)); // the +10° clip
    expect(s.mean, closeTo(math.cos(10 * math.pi / 180), 1e-9));
  });

  test('embeddings of different lengths are a bug, not a quiet miss', () {
    expect(
      () => _match(speakers: {0: _speaker([_voice(0)])}, people: [_person('x', [List.filled(3, 1.0)])]),
      throwsArgumentError,
    );
  });
}
