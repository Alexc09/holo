/// Pure helpers behind the Home screen: greeting, week line, row meta, date
/// sections, sort, search scoring and folder helpers. No Flutter imports so
/// `test/s1_home_test.dart` can run them directly.
library;

import '../../../core/database/app_database.dart';
import '../../../core/utils/duration_formatter.dart';

enum SortOrder { newest, oldest, nameAsc, nameDesc, longest, shortest }

extension SortOrderLabel on SortOrder {
  String get label => switch (this) {
        SortOrder.newest => 'Newest first',
        SortOrder.oldest => 'Oldest first',
        SortOrder.nameAsc => 'Name A–Z',
        SortOrder.nameDesc => 'Name Z–A',
        SortOrder.longest => 'Longest first',
        SortOrder.shortest => 'Shortest first',
      };

  static SortOrder parse(String? saved) =>
      SortOrder.values.firstWhere((e) => e.name == saved, orElse: () => SortOrder.newest);
}

List<Recording> sortRecordings(List<Recording> recordings, SortOrder order) {
  final sorted = List<Recording>.from(recordings);
  switch (order) {
    case SortOrder.newest:
      sorted.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    case SortOrder.oldest:
      sorted.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    case SortOrder.nameAsc:
      sorted.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    case SortOrder.nameDesc:
      sorted.sort((a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()));
    case SortOrder.longest:
      sorted.sort((a, b) => b.durationMs.compareTo(a.durationMs));
    case SortOrder.shortest:
      sorted.sort((a, b) => a.durationMs.compareTo(b.durationMs));
  }
  return sorted;
}

// ---------------------------------------------------------------------------
// Greeting
// ---------------------------------------------------------------------------

enum DayPart { morning, afternoon, evening, night }

DayPart timeOfDay(DateTime now) {
  final h = now.hour;
  if (h < 5) return DayPart.night;
  if (h < 12) return DayPart.morning;
  if (h < 17) return DayPart.afternoon;
  if (h < 21) return DayPart.evening;
  return DayPart.night;
}

/// "morning" / "afternoon" / "evening" (21:00-23:59 greets as evening);
/// 00:00-04:59 is "late" ("Up late", D12).
String greetingWord(DateTime now) => switch (timeOfDay(now)) {
      DayPart.morning => 'morning',
      DayPart.afternoon => 'afternoon',
      _ => now.hour < 5 ? 'late' : 'evening',
    };

/// "Good" before the time word, "Up" for the 00:00-04:59 "Up late" greeting (D12).
String greetingPrefix(DateTime now) => now.hour < 5 ? 'Up' : 'Good';

String plural(int n, String one, [String? many]) => '$n ${n == 1 ? one : (many ?? '${one}s')}';

/// "7 recordings this week · 4 h 14 min" · "1 recording this week · <1 min" ·
/// "240 recordings · 96 h" (≥ 40) ·
/// "Nothing recorded this week yet" · "Your recordings will show up here" (empty).
String weekLine({
  required int weekCount,
  required Duration weekTotal,
  required int allCount,
  required Duration allTotal,
}) {
  if (allCount == 0) return 'Your recordings will show up here';
  if (allCount >= 40) return '${plural(allCount, 'recording')} · ${(allTotal.inSeconds / 3600).round()} h';
  if (weekCount == 0) return 'Nothing recorded this week yet';
  final h = weekTotal.inHours;
  final m = ((weekTotal.inSeconds % 3600) / 60).round();
  // A few seconds in total rounds to "0 min"; say "<1 min" instead.
  final dur = h > 0 ? '$h h $m min' : (m == 0 && weekTotal > Duration.zero ? '<1 min' : '$m min');
  return '${plural(weekCount, 'recording')} this week · $dur';
}

// ---------------------------------------------------------------------------
// Row meta
// ---------------------------------------------------------------------------

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

String _pad2(int n) => n.toString().padLeft(2, '0');

int _dayDiff(DateTime now, DateTime d) {
  final a = DateTime(now.year, now.month, now.day);
  final b = DateTime(d.year, d.month, d.day);
  return a.difference(b).inDays;
}

/// "Today" · "Yesterday" · "Nov 3" · "Nov 3, 2025" (other years).
String formatDay(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final diff = _dayDiff(n, d);
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  final s = '${_months[d.month - 1]} ${d.day}';
  return d.year == n.year ? s : '$s, ${d.year}';
}

/// "9:05 AM"
String formatTime(DateTime d) {
  var h = d.hour % 12;
  if (h == 0) h = 12;
  return '$h:${_pad2(d.minute)} ${d.hour >= 12 ? 'PM' : 'AM'}';
}

/// "18:05" · "1:02:07" (hours once past an hour) · "--:--" for unknown.
String formatDuration(int ms) {
  if (ms <= 0) return '--:--';
  return DurationFormat.length(Duration(milliseconds: ms));
}

/// "Today, 9:05 AM · 18:05"
String rowMeta(Recording r, {DateTime? now}) =>
    '${formatDay(r.createdAt, now: now)}, ${formatTime(r.createdAt)} · ${formatDuration(r.durationMs)}';

// ---------------------------------------------------------------------------
// Date sections
// ---------------------------------------------------------------------------

const sectionMinRecordings = 24;

class DateSection {
  final String key;
  final String title;
  /// Fast-scroll bubble label ("Oct 2025").
  final String bubble;
  final List<Recording> items;
  DateSection({required this.key, required this.title, required this.bubble, required this.items});
}

({String key, String title, String bubble}) sectionOf(DateTime d, DateTime now) {
  final diff = _dayDiff(now, d);
  final ym = '${_months[d.month - 1]} ${d.year}';
  if (diff <= 0) return (key: 'today', title: 'Today', bubble: ym);
  if (diff == 1) return (key: 'yday', title: 'Yesterday', bubble: ym);
  if (diff < 7) return (key: 'week', title: 'This week', bubble: ym);
  if (d.year == now.year && d.month == now.month) return (key: 'month', title: 'Earlier this month', bubble: ym);
  if (d.year == now.year) return (key: 'm${d.month}', title: monthNames[d.month - 1], bubble: ym);
  return (key: 'y${d.year}', title: '${d.year}', bubble: '${d.year}');
}

bool isSectioned(int count, SortOrder sort) =>
    count >= sectionMinRecordings && (sort == SortOrder.newest || sort == SortOrder.oldest);

/// Groups an already sorted list into consecutive date sections.
List<DateSection> groupIntoSections(List<Recording> sorted, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final out = <DateSection>[];
  for (final r in sorted) {
    final s = sectionOf(r.createdAt, n);
    if (out.isNotEmpty && out.last.key == s.key) {
      out.last.items.add(r);
    } else {
      out.add(DateSection(key: s.key, title: s.title, bubble: s.bubble, items: [r]));
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// Folders
// ---------------------------------------------------------------------------

const homeFolderCap = 6;
const defaultFolder = 'Default';

/// The one folder order every list uses (Home rail, Library, All folders):
/// `Default` pinned first, then the most recently used (`folder_last_used`);
/// ties keep the given (creation) order. A view order only: colours still
/// come from the folder's place in `FolderState.folders`.
List<String> foldersByUse(List<String> folders, {required Map<String, DateTime> lastUsed}) {
  final rest = [for (final f in folders) if (f != defaultFolder) f];
  final at = {for (var i = 0; i < rest.length; i++) rest[i]: i};
  rest.sort((a, b) {
    final ta = lastUsed[a]?.millisecondsSinceEpoch ?? 0;
    final tb = lastUsed[b]?.millisecondsSinceEpoch ?? 0;
    return ta != tb ? tb.compareTo(ta) : at[a]!.compareTo(at[b]!);
  });
  return [if (folders.contains(defaultFolder)) defaultFolder, ...rest];
}

/// The first [cap] folders of [foldersByUse]; the open folder always makes
/// the cut (it takes the last place).
List<String> topFolders(
  List<String> folders, {
  required Map<String, DateTime> lastUsed,
  String? openFolder,
  int cap = homeFolderCap,
}) {
  final sorted = foldersByUse(folders, lastUsed: lastUsed);
  if (sorted.length <= cap) return sorted;
  var top = sorted.take(cap).toList();
  if (openFolder != null && folders.contains(openFolder) && !top.contains(openFolder)) {
    top = [...top.take(cap - 1), openFolder];
  }
  return top;
}

/// "New folder", "New folder 2", … (case-insensitive against [existing]).
String uniqueFolderName(Iterable<String> existing, {String base = 'New folder'}) {
  final lower = existing.map((e) => e.toLowerCase()).toSet();
  var name = base;
  var n = 1;
  while (lower.contains(name.toLowerCase())) {
    name = '$base ${++n}';
  }
  return name;
}

// ---------------------------------------------------------------------------
// Search
// ---------------------------------------------------------------------------

class SearchHit {
  final Recording recording;
  final bool inTitle;
  final List<TranscriptSegment> lines;
  final List<String> bullets;
  int get score => (inTitle ? 100 : 0) + lines.length * 3 + bullets.length * 2;
  int get more => (lines.length - 3).clamp(0, 1 << 30) + (bullets.length - 2).clamp(0, 1 << 30);
  SearchHit({required this.recording, required this.inTitle, required this.lines, required this.bullets});
}

/// Groups transcript lines and summary hits per recording, scores and sorts.
List<SearchHit> rankSearchHits({
  required List<Recording> recordings,
  required String query,
  required Map<String, List<TranscriptSegment>> linesByRecording,
  /// Matching summary lines (overview, points, decisions, action items) per recording.
  required Map<String, List<String>> summaryLinesByRecording,
  Map<String, List<String>> tagsByRecording = const {},
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  final hits = <SearchHit>[];
  for (final r in recordings) {
    final tags = tagsByRecording[r.id] ?? const [];
    final inTitle = r.title.toLowerCase().contains(q) || tags.any((t) => t.toLowerCase().contains(q));
    final lines = linesByRecording[r.id] ?? const [];
    final bullets = summaryLinesByRecording[r.id] ?? const <String>[];
    if (!inTitle && lines.isEmpty && bullets.isEmpty) continue;
    hits.add(SearchHit(recording: r, inTitle: inTitle, lines: lines, bullets: bullets));
  }
  hits.sort((a, b) => b.score.compareTo(a.score));
  return hits;
}

/// A snippet around the first match: ≤ 30 chars before, ≤ 50 after.
String snippetAround(String text, String query) {
  final lower = text.toLowerCase();
  final idx = lower.indexOf(query.toLowerCase());
  if (idx == -1) return text;
  final start = (idx - 30).clamp(0, text.length);
  final end = (idx + query.length + 50).clamp(0, text.length);
  return '${start > 0 ? '…' : ''}${text.substring(start, end)}${end < text.length ? '…' : ''}';
}
