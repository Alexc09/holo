// `transcripts.voiceMatches`: which speakers of a transcript were named from
// voice profiles, and which ones sound like several people.
//
// {"v":1,"matched":{"C":{"profileId":"…","name":"Sarah"}},"lookAlike":{"B":["Sarah","Mike"]}}

import 'dart:convert';

/// One speaker named from a voice profile. [name] is the person's name when
/// it was matched (kept if the profile is renamed or deleted later).
class VoiceMatch {
  const VoiceMatch({required this.profileId, required this.name});

  final String profileId;
  final String name;

  @override
  bool operator ==(Object other) => other is VoiceMatch && other.profileId == profileId && other.name == name;

  @override
  int get hashCode => Object.hash(profileId, name);

  @override
  String toString() => 'VoiceMatch($profileId, $name)';
}

class VoiceMatches {
  const VoiceMatches({this.matched = const {}, this.lookAlike = const {}});

  static const empty = VoiceMatches();
  static const version = 1;

  /// speakerId → the person it was named from.
  final Map<String, VoiceMatch> matched;

  /// speakerId → the names it sounds like (two or more).
  final Map<String, List<String>> lookAlike;

  bool get isEmpty => matched.isEmpty && lookAlike.isEmpty;

  bool isMatched(String speakerId) => matched.containsKey(speakerId);

  /// Without anything about [speakerId] (renamed or merged by the user).
  VoiceMatches withoutSpeaker(String speakerId) => VoiceMatches(
        matched: {
          for (final e in matched.entries)
            if (e.key != speakerId) e.key: e.value,
        },
        lookAlike: {
          for (final e in lookAlike.entries)
            if (e.key != speakerId) e.key: e.value,
        },
      );

  /// The JSON for the column; null when there is nothing to keep.
  String? encode() {
    if (isEmpty) return null;
    return jsonEncode({
      'v': version,
      if (matched.isNotEmpty)
        'matched': {
          for (final e in matched.entries) e.key: {'profileId': e.value.profileId, 'name': e.value.name},
        },
      if (lookAlike.isNotEmpty) 'lookAlike': lookAlike,
    });
  }

  /// Reads the column; null, blank or unreadable JSON gives [empty].
  static VoiceMatches decode(String? json) {
    if (json == null || json.trim().isEmpty) return empty;
    try {
      final v = jsonDecode(json);
      if (v is! Map) return empty;
      final matched = <String, VoiceMatch>{};
      final m = v['matched'];
      if (m is Map) {
        for (final e in m.entries) {
          final x = e.value;
          if (e.key is! String || x is! Map) continue;
          final id = x['profileId'], name = x['name'];
          if (id is String && name is String) matched[e.key as String] = VoiceMatch(profileId: id, name: name);
        }
      }
      final lookAlike = <String, List<String>>{};
      final l = v['lookAlike'];
      if (l is Map) {
        for (final e in l.entries) {
          if (e.key is! String || e.value is! List) continue;
          final names = [for (final n in e.value as List) if (n is String) n];
          if (names.isNotEmpty) lookAlike[e.key as String] = names;
        }
      }
      return VoiceMatches(matched: matched, lookAlike: lookAlike);
    } catch (_) {
      return empty;
    }
  }
}
