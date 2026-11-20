/// Speaker labels that carry a voice-profile match through the pipeline.
/// - `vp:<profileId>`: this speaker is that person.
/// - `vpx:<id>+<id>…`: this speaker sounded like several people (sorted
///   ids), so it can't be named.
/// Both are "pinned": they come from the lead-in, so the same label means the
/// same voice in every piece of the recording.
class VoiceLabels {
  static const _person = 'vp:';
  static const _lookAlike = 'vpx:';

  static String person(String profileId) => '$_person$profileId';

  static String lookAlike(Iterable<String> ids) => '$_lookAlike${(ids.toSet().toList()..sort()).join('+')}';

  /// The profile id of a `vp:` label, else null.
  static String? profileOf(String label) {
    if (!label.startsWith(_person)) return null;
    final id = label.substring(_person.length);
    return id.isEmpty ? null : id;
  }

  /// The profile ids of a `vpx:` label, else null.
  static Set<String>? lookAlikeOf(String label) {
    if (!label.startsWith(_lookAlike)) return null;
    final ids = label.substring(_lookAlike.length).split('+').where((s) => s.isNotEmpty).toSet();
    return ids.isEmpty ? null : ids;
  }

  static bool isPinned(String label) => profileOf(label) != null || lookAlikeOf(label) != null;
}
