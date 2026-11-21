import 'package:holo/core/local_ai/voice_match.dart';

import 'voice_labels.dart';

/// The speaker label a phone voice match ([matchVoices]) gives, the same
/// labels the cloud's voice naming puts on its speakers, so
/// VoiceLabelFinalizer, Who was speaking, the look-alike chips and Save to
/// person work unchanged:
/// - this person → `vp:<id>` (named);
/// - sounded like several people → `vpx:<id>+<id>` (lettered, "sounded
///   alike");
/// - nobody → null: the speaker keeps the phone's letter.
String? phoneVoiceLabel(PhoneVoiceVerdict verdict) => switch (verdict) {
      PhoneVoicePerson(:final profileId) => VoiceLabels.person(profileId),
      PhoneVoiceLookAlike(:final profileIds) => VoiceLabels.lookAlike(profileIds),
      PhoneVoiceUnnamed() => null,
    };
