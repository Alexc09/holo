// Voice profiles (D1): a person = a name + up to 30 s of voice, kept as
// separate clips. The rows are drift's `VoiceProfile` / `ProfileClip`
// (app_database.dart, schema v9); these are the shapes the app works with.

import 'dart:convert';

import '../../../core/database/app_database.dart';
import '../voice_limits.dart';

export '../../../core/database/app_database.dart' show VoiceProfile, ProfileClip, VoiceClipSource;

/// A person with their clips (in `orderIndex` order).
class VoicePerson {
  const VoicePerson({required this.profile, required this.clips});

  final VoiceProfile profile;
  final List<ProfileClip> clips;

  String get id => profile.id;
  String get name => profile.name;

  /// Voice saved, all clips together.
  int get totalMs => clips.fold(0, (n, c) => n + c.durationMs);

  /// Room left in the [kVoiceMaxMs] budget (never below 0).
  int get leftMs => totalMs >= kVoiceMaxMs ? 0 : kVoiceMaxMs - totalMs;

  /// The whole budget is used ("3 clips · Full").
  bool get isFull => totalMs >= kVoiceMaxMs;

  /// A new clip of [clipMs] fits without removing any ([VoiceBudget.fits]).
  bool hasRoomFor(int clipMs) => VoiceBudget.fits(clips.map((c) => c.durationMs), clipMs);
}

/// The smallest step a voice length is shown in: `voiceSec` shows tenths of
/// a second.
const kVoiceShownStepMs = 100;

/// The 30 s budget maths ("Make room").
abstract final class VoiceBudget {
  /// How much of the existing clips ([clipMs]) must go so a new clip of
  /// [newClipMs] fits in [kVoiceMaxMs]; 0 when it fits already. Going over by
  /// less than [kVoiceShownStepMs] fits: the screen shows the clip and the
  /// room left as the same length (QA 1.1.8 Bug 5: "10 s left", a 10.008 s
  /// clip, then "Remove 0.1 s more"). So a person's voice can end up at most
  /// that much over [kVoiceMaxMs], which reads as Full.
  static int mustRemoveMs(Iterable<int> clipMs, int newClipMs) {
    final over = clipMs.fold(0, (n, ms) => n + ms) + newClipMs - kVoiceMaxMs;
    return over >= kVoiceShownStepMs ? over : 0;
  }

  /// True when a new clip of [newClipMs] fits beside [clipMs].
  static bool fits(Iterable<int> clipMs, int newClipMs) => mustRemoveMs(clipMs, newClipMs) == 0;
}

/// `recordings.voicePick`: the ids of the people picked for a recording's
/// last transcription, as a JSON list.
abstract final class VoicePick {
  /// The ids in [json]; empty for null, blank or unreadable JSON.
  static List<String> decode(String? json) {
    if (json == null || json.trim().isEmpty) return const [];
    try {
      final v = jsonDecode(json);
      if (v is! List) return const [];
      return [for (final e in v) if (e is String) e];
    } catch (_) {
      return const [];
    }
  }

  static String encode(List<String> ids) => jsonEncode(ids);
}

/// What a repository change hands back so a toast can offer Undo.
class VoiceUndo {
  const VoiceUndo(this.undo);

  /// Puts things back as they were before the change.
  final Future<void> Function() undo;
}
