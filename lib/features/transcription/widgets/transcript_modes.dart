import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';

/// Search / Select / Edit state of the Transcript tab, owned by the page so
/// the top bar, the bottom bars and Back can read it. Back order:
/// select → edit → search (superset of v1).
class TranscriptModes extends ChangeNotifier {
  bool search = false;
  bool select = false;
  bool edit = false;
  String query = '';
  Set<int> selectedIds = {};

  bool get any => search || select || edit;

  void enterSearch() {
    search = true;
    notifyListeners();
  }

  void setQuery(String q) {
    query = q.trim().toLowerCase();
    notifyListeners();
  }

  void exitSearch() {
    search = false;
    query = '';
    notifyListeners();
  }

  void enterSelect([int? id]) {
    select = true;
    selectedIds = id == null ? {} : {id};
    notifyListeners();
  }

  void toggle(int id) {
    selectedIds.contains(id) ? selectedIds.remove(id) : selectedIds.add(id);
    notifyListeners();
  }

  /// Select all toggles.
  void selectAll(Iterable<int> ids) {
    final all = ids.toSet();
    selectedIds = selectedIds.length == all.length ? {} : all;
    notifyListeners();
  }

  void exitSelect() {
    select = false;
    selectedIds = {};
    notifyListeners();
  }

  void enterEdit() {
    edit = true;
    notifyListeners();
  }

  void exitEdit() {
    edit = false;
    notifyListeners();
  }

  /// Handles Back; true when it consumed the press.
  bool back() {
    if (select) {
      exitSelect();
      return true;
    }
    if (edit) {
      exitEdit();
      return true;
    }
    if (search) {
      exitSearch();
      return true;
    }
    return false;
  }
}

/// Glide to a line (search hit, chat citation, now-playing follow).
class DeepLinkRequest {
  const DeepLinkRequest({required this.orderIndex, this.query, this.pulse = true, required this.token});
  final int orderIndex;
  final String? query;
  final bool pulse;

  /// Changes on every request so the same line can be revealed twice.
  final int token;
}

/// Binary search: the index of the last segment that started at or before
/// [ms] (the line playback is in), or -1 before the first line.
int segmentIndexAt(List<TranscriptSegment> segs, int ms) {
  if (segs.isEmpty) return -1;
  var lo = 0, hi = segs.length - 1, best = -1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (segs[mid].startMs <= ms) {
      best = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return best;
}

/// "Save as voice clip" (D1) takes lines of one speaker only: that speaker's
/// id when every picked line ([selectedIds]) is theirs, else null (nothing
/// picked, or lines from two or more speakers).
String? voiceClipSpeaker(Iterable<TranscriptSegment> segments, Set<int> selectedIds) {
  String? speaker;
  var picked = 0;
  for (final s in segments) {
    if (!selectedIds.contains(s.id)) continue;
    picked++;
    if (speaker != null && speaker != s.speakerId) return null;
    speaker = s.speakerId;
  }
  return picked == 0 ? null : speaker;
}

/// "Sarah and Mike", "Sarah, Mike and Emily" for the look-alike note (D1).
String lookAlikeWho(List<String> names) {
  if (names.length < 2) return 'Two people you picked';
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// The look-alike note (D1) for a speaker that sounded like [names], without
/// the people already named on another speaker of this transcript
/// ([namedElsewhere], QA2 B9): "Laura and Rachel sounded alike, so one
/// speaker isn’t named"; with one person left "One speaker sounded like
/// Rachel, but holo isn’t sure"; null when nobody is left. [speaker] is who
/// the note is about ("Speaker A" for screen readers).
String? lookAlikeNote(List<String> names, Iterable<String> namedElsewhere, {String speaker = 'one speaker'}) {
  final taken = {for (final n in namedElsewhere) n.trim().toLowerCase()};
  final left = [
    for (final n in names)
      if (!taken.contains(n.trim().toLowerCase())) n,
  ];
  if (left.isEmpty) return null;
  if (left.length == 1) return '${speaker[0].toUpperCase()}${speaker.substring(1)} sounded like ${left.single}, but holo isn’t sure';
  return '${lookAlikeWho(left)} sounded alike, so $speaker isn’t named';
}
