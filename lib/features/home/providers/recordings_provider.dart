import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/database/app_database.dart';

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(() => db.close());
  return db;
});

/// "Now" for date-relative providers; override in tests to pin a day.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

final recordingsProvider = StreamProvider<List<Recording>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchAllRecordings();
});

final foldersProvider = FutureProvider<List<String>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.getDistinctFolders();
});

// ---------------------------------------------------------------------------
// Home greeting (N4)
// ---------------------------------------------------------------------------

/// "N recordings this week · 1 h 20 min". "This week" is the rolling last
/// 7 days; `allCount`/`allTotal` feed the
/// "N recordings · N h" line shown once the library has ≥ 40 recordings.
class WeekStats {
  final int count;
  final Duration total;
  final int allCount;
  final Duration allTotal;
  const WeekStats({this.count = 0, this.total = Duration.zero, this.allCount = 0, this.allTotal = Duration.zero});

  static WeekStats from(List<Recording> recordings, {DateTime? now}) {
    final weekStart = (now ?? DateTime.now()).subtract(const Duration(days: 7));
    var count = 0, totalMs = 0, allMs = 0;
    for (final r in recordings) {
      allMs += r.durationMs;
      if (!r.createdAt.isBefore(weekStart)) {
        count++;
        totalMs += r.durationMs;
      }
    }
    return WeekStats(
      count: count,
      total: Duration(milliseconds: totalMs),
      allCount: recordings.length,
      allTotal: Duration(milliseconds: allMs),
    );
  }
}

/// Derived from [recordingsProvider]; `const WeekStats()` while loading.
final weekStatsProvider = Provider<WeekStats>((ref) {
  final recordings = ref.watch(recordingsProvider).valueOrNull;
  return recordings == null ? const WeekStats() : WeekStats.from(recordings, now: ref.watch(clockProvider)());
});

// ---------------------------------------------------------------------------
// Library page: smart lists, folder + tag counts
// ---------------------------------------------------------------------------

/// The smart lists' counts, from Home's rows (no query of their own).
final libraryCountsProvider = Provider<AsyncValue<LibraryCounts>>((ref) {
  return ref.watch(recordingsWithTranscriptProvider).whenData(LibraryCounts.from);
});

/// folder → recording count (folders with ≥ 1 recording only).
final folderCountsProvider = StreamProvider<Map<String, int>>((ref) {
  return ref.watch(databaseProvider).watchFolderCounts();
});

/// tag → number of distinct recordings carrying it.
final tagCountsProvider = StreamProvider<Map<String, int>>((ref) {
  return ref.watch(databaseProvider).watchTagCounts();
});

/// Recording + its transcript's [TranscriptBrief] (null when not
/// transcribed); for rows that need summary state or the "overview" line
/// without a per-row lookup. Never reads the transcript text.
final recordingsWithTranscriptProvider = StreamProvider<List<RecordingRow>>((ref) {
  return ref.watch(databaseProvider).watchRecordingRows();
});

/// "N questions · $x so far" for one recording's chat.
final chatStatsProvider = StreamProvider.autoDispose.family<ChatStats, String>((ref, recordingId) {
  return ref.watch(databaseProvider).watchChatStats(recordingId);
});

// ---------------------------------------------------------------------------
// Storage (N13: bytes only; free space comes from D2's device_storage)
// ---------------------------------------------------------------------------

class StorageStats {
  final int recordingCount;
  /// Σ `recordings.fileSize`.
  final int audioBytes;
  /// `holo.sqlite` + its `-wal` journal, i.e. transcripts, summaries, chat.
  final int databaseBytes;
  const StorageStats({required this.recordingCount, required this.audioBytes, required this.databaseBytes});
  int get totalBytes => audioBytes + databaseBytes;
}

/// Not a stream: invalidate after deletes/imports.
final storageStatsProvider = FutureProvider<StorageStats>((ref) async {
  final db = ref.watch(databaseProvider);
  final totals = await db.getAudioStorageTotals();
  var dbBytes = 0;
  try {
    final path = await AppDatabase.databasePath();
    for (final f in [File(path), File('$path-wal')]) {
      if (await f.exists()) dbBytes += await f.length();
    }
  } catch (_) {
    // Unreadable path (tests, odd platforms): report audio only.
  }
  return StorageStats(recordingCount: totals.recordingCount, audioBytes: totals.audioBytes, databaseBytes: dbBytes);
});

// ---------------------------------------------------------------------------
// Usage dashboard (N29)
// ---------------------------------------------------------------------------

enum UsagePeriod { days7, days30, all }

/// The calendar window one [UsagePeriod] covers. `from` is local midnight at
/// the start of "today minus (days − 1)" (so 7 days = today and the 6 before),
/// `to` is local midnight after today; both are null for all time. Every
/// usage number on screen (recorded-time card, provider / task bars, activity
/// list) must come from this one helper so they can never disagree.
typedef UsageWindow = ({DateTime? from, DateTime? to, DateTime today});

UsageWindow usageWindow(UsagePeriod period, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final days = switch (period) {
    UsagePeriod.days7 => 7,
    UsagePeriod.days30 => 30,
    UsagePeriod.all => null,
  };
  if (days == null) return (from: null, to: null, today: today);
  // Calendar arithmetic, never Duration(days:): across a DST change a 24-hour
  // step lands at 23:00 or 01:00.
  return (
    from: DateTime(today.year, today.month, today.day - (days - 1)),
    to: DateTime(today.year, today.month, today.day + 1),
    today: today,
  );
}

/// The "This week" recap card (always the rolling last 7 days).
class WeekRecap {
  final DateTime from;
  final DateTime to;
  final int recordings;
  final Duration recorded;
  final double cost;
  /// 7 entries, oldest day first, today last.
  final List<int> minutesPerDay;
  /// tag → count, highest first (already sorted; take the first 3 for chips).
  final Map<String, int> topTags;
  const WeekRecap({
    required this.from,
    required this.to,
    required this.recordings,
    required this.recorded,
    required this.cost,
    required this.minutesPerDay,
    required this.topTags,
  });
  bool get isEmpty => recordings == 0;
}

class UsageDashboard {
  final UsagePeriod period;
  /// Start of the calendar window (local midnight); null for [UsagePeriod.all].
  final DateTime? from;
  final double totalCost;
  /// All-time total, independent of [period].
  final double allTimeCost;
  final Map<String, double> byProvider; // openai / bedrock / meta
  final Map<String, double> byOperation; // transcription / summary / chat / tagging
  final List<UsageActivity> recent;
  final WeekRecap week;

  /// Tasks in [period] with requests whose cost is unknown (an
  /// OpenAI-compatible model saved without prices); their totals read
  /// "+ unknown" instead of passing as complete.
  final Set<String> unknownCostOperations;
  const UsageDashboard({
    required this.period,
    required this.from,
    required this.totalCost,
    required this.allTimeCost,
    required this.byProvider,
    required this.byOperation,
    required this.recent,
    required this.week,
    this.unknownCostOperations = const {},
  });

  /// Some request in [period] has an unknown cost.
  bool get hasUnknownCost => unknownCostOperations.isNotEmpty;
}

/// Not a stream: invalidate after a job finishes or a recording is deleted.
final usageDashboardProvider = FutureProvider.family<UsageDashboard, UsagePeriod>((ref, period) async {
  final db = ref.watch(databaseProvider);
  final now = ref.watch(clockProvider)();
  // Same calendar window as the recorded-time card (usage_stats_screen.dart),
  // so "$x API cost" always equals the provider / task bars underneath.
  final window = usageWindow(period, now);
  final from = window.from;
  final to = window.to;

  final results = await Future.wait([
    db.getTotalCost(from: from, to: to),
    db.getTotalCost(),
    db.getCostTotalsByProvider(from: from, to: to),
    db.getCostTotalsByOperation(from: from, to: to),
    db.getRecentActivity(limit: 50, from: from, to: to),
    db.getUnknownCostOperations(from: from, to: to),
  ]);

  // Week recap: per-day minutes are bucketed by local calendar day, so the
  // 7 buckets are "6 days ago … today" — the days7 window.
  final weekWindow = usageWindow(UsagePeriod.days7, now);
  final weekStart = weekWindow.from!;
  final weekEnd = weekWindow.to!;
  final weekRecordings = await db.getRecordingsBetween(weekStart, weekEnd);
  final minutes = List<int>.filled(7, 0);
  // Calendar days are counted in UTC: a local difference spans 23 h across a
  // DST spring-forward and `inDays` would then put that day in the bucket
  // before it.
  final weekStartUtc = DateTime.utc(weekStart.year, weekStart.month, weekStart.day);
  for (final r in weekRecordings) {
    final day = DateTime.utc(r.createdAt.year, r.createdAt.month, r.createdAt.day);
    final i = day.difference(weekStartUtc).inDays;
    if (i >= 0 && i < 7) minutes[i] += (r.durationMs / 60000).round();
  }
  final tagCounts = await db.getTagCountsForRecordings(weekRecordings.map((r) => r.id).toSet());
  final sortedTags = tagCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  final week = WeekRecap(
    from: weekStart,
    to: weekEnd,
    recordings: weekRecordings.length,
    recorded: Duration(milliseconds: weekRecordings.fold(0, (s, r) => s + r.durationMs)),
    cost: await db.getTotalCost(from: weekStart, to: weekEnd),
    minutesPerDay: minutes,
    topTags: {for (final e in sortedTags) e.key: e.value},
  );

  return UsageDashboard(
    period: period,
    from: from,
    totalCost: results[0] as double,
    allTimeCost: results[1] as double,
    byProvider: results[2] as Map<String, double>,
    byOperation: results[3] as Map<String, double>,
    recent: results[4] as List<UsageActivity>,
    week: week,
    unknownCostOperations: results[5] as Set<String>,
  );
});

/// Ids of recordings deleted on Home whose Undo toast is still up: their
/// rows are still in the database, but nothing new starts on them. Home
/// fills it; it is only read, never watched.
final deletesWaitingForUndoProvider = Provider<Set<String>>((_) => {});
