// T1: usageDashboardProvider (N29) — period totals, provider / operation
// splits, recent activity incl. deleted recordings, and the week recap card.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/features/home/providers/recordings_provider.dart';

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late AppDatabase db;
  late ProviderContainer c;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  DateTime daysAgo(int d, {int hour = 12}) => DateTime(today.year, today.month, today.day - d, hour);

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    c = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
  });
  tearDown(() async {
    c.dispose();
    await db.close();
  });

  Future<void> log(String op, String provider, double cost, DateTime at, {String? rec}) =>
      db.insertUsageLog(UsageLogsCompanion.insert(
          operationType: op, model: 'm', provider: provider, costUsd: cost, recordingId: Value(rec), createdAt: Value(at)));

  Future<void> rec(String id, DateTime at, {int minutes = 1}) => db.insertRecording(RecordingsCompanion.insert(
      id: id, title: 'Title $id', audioFilePath: '/$id.m4a', durationMs: Value(minutes * 60000), createdAt: Value(at)));

  Future<void> seedLogs() async {
    await rec('live', now.subtract(const Duration(minutes: 1)));
    await log('chat', 'openai', 0.1, now.subtract(const Duration(minutes: 1)), rec: 'live');
    await log('summary', 'bedrock', 0.2, now.subtract(const Duration(days: 3)), rec: 'gone');
    await log('transcription', 'meta', 0.3, now.subtract(const Duration(days: 10)));
    await log('tagging', 'openai', 0.4, now.subtract(const Duration(days: 40)));
  }

  test('7 days: totals, splits and recent activity cover only the period; all-time stays whole', () async {
    await seedLogs();
    final d = await c.read(usageDashboardProvider(UsagePeriod.days7).future);
    expect(d.totalCost, closeTo(0.3, 1e-9));
    expect(d.allTimeCost, closeTo(1.0, 1e-9));
    expect(d.byProvider.map((k, v) => MapEntry(k, double.parse(v.toStringAsFixed(6)))), {'openai': 0.1, 'bedrock': 0.2});
    expect(d.byOperation.keys.toSet(), {'chat', 'summary'});
    expect(d.recent.map((a) => a.log.operationType), ['chat', 'summary'], reason: 'newest first');
    expect(d.from, isNotNull);
  });

  test('30 days and all time widen the window', () async {
    await seedLogs();
    expect((await c.read(usageDashboardProvider(UsagePeriod.days30).future)).totalCost, closeTo(0.6, 1e-9));
    final all = await c.read(usageDashboardProvider(UsagePeriod.all).future);
    expect(all.totalCost, closeTo(1.0, 1e-9));
    expect(all.from, isNull);
    expect(all.byOperation.keys.toSet(), {'chat', 'summary', 'transcription', 'tagging'});
    expect(all.byProvider.keys.toSet(), {'openai', 'bedrock', 'meta'});
  });

  test('a log for a deleted recording shows as "deleted"; one with no recording does not', () async {
    await seedLogs();
    final all = await c.read(usageDashboardProvider(UsagePeriod.all).future);
    final byOp = {for (final a in all.recent) a.log.operationType: a};
    expect(byOp['chat']!.recordingTitle, 'Title live');
    expect(byOp['chat']!.recordingDeleted, isFalse);
    expect(byOp['summary']!.recordingTitle, isNull);
    expect(byOp['summary']!.recordingDeleted, isTrue);
    expect(byOp['transcription']!.recordingDeleted, isFalse);
  });

  test('deleting a recording keeps its cost in the dashboard (D-S6)', () async {
    await rec('r', now);
    await log('chat', 'openai', 0.5, now, rec: 'r');
    await db.deleteRecording('r');
    final d = await c.read(usageDashboardProvider(UsagePeriod.days7).future);
    expect(d.totalCost, closeTo(0.5, 1e-9));
    expect(d.recent.single.recordingDeleted, isTrue);
  });

  test('week recap: 7 calendar-day buckets ending today, recordings, cost and top tags', () async {
    await rec('today', now.subtract(const Duration(minutes: 1)), minutes: 5);
    await rec('sixAgo', daysAgo(6), minutes: 3);
    await rec('sixAgoEarly', daysAgo(6, hour: 0), minutes: 2);
    await rec('sevenAgo', daysAgo(7, hour: 23), minutes: 50);
    await db.insertTagsForRecording('today', ['work', 'family']);
    await db.insertTagsForRecording('sixAgo', ['work']);
    await db.insertTagsForRecording('sevenAgo', ['old']);
    await log('chat', 'openai', 0.25, daysAgo(2));
    await log('chat', 'openai', 9.0, daysAgo(8));

    final w = (await c.read(usageDashboardProvider(UsagePeriod.all).future)).week;
    expect(w.minutesPerDay, [5, 0, 0, 0, 0, 0, 5]);
    expect(w.recordings, 3);
    expect(w.recorded, const Duration(minutes: 10));
    expect(w.cost, closeTo(0.25, 1e-9));
    expect(w.topTags.keys.first, 'work');
    expect(w.topTags, {'work': 2, 'family': 1});
    expect(w.from, daysAgo(6, hour: 0));
    expect(w.isEmpty, isFalse);
  });

  test('an empty install gives zeros and an empty recap', () async {
    final d = await c.read(usageDashboardProvider(UsagePeriod.days30).future);
    expect((d.totalCost, d.allTimeCost), (0, 0));
    expect(d.byProvider, isEmpty);
    expect(d.recent, isEmpty);
    expect(d.week.isEmpty, isTrue);
    expect(d.week.minutesPerDay, List.filled(7, 0));
  });

  // DST: the 7 buckets are calendar days whatever the clocks did. These dates
  // only exercise the bug in a DST zone, so also run this file with
  // `TZ=America/New_York flutter test test/t1_usage_dashboard_test.dart`
  // (US clocks spring forward on 2027-03-14 and fall back on 2026-11-01).
  group('week recap across a DST change (clockProvider)', () {
    Future<WeekRecap> recapAt(DateTime now) async {
      final c2 = ProviderContainer(overrides: [
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
      ]);
      addTearDown(c2.dispose);
      return (await c2.read(usageDashboardProvider(UsagePeriod.all).future)).week;
    }

    /// One recording of (day index + 1) minutes at noon on each of the 7 days
    /// ending on [last], plus one the day before the window.
    Future<void> seedWeek(DateTime last) async {
      for (var i = 0; i < 7; i++) {
        await rec('d$i', DateTime(last.year, last.month, last.day - 6 + i, 12), minutes: i + 1);
      }
      await rec('before', DateTime(last.year, last.month, last.day - 7, 12), minutes: 30);
    }

    for (final (name, last) in [
      ('spring forward', DateTime(2027, 3, 18)),
      ('fall back', DateTime(2026, 11, 5)),
    ]) {
      test('$name: one bucket per calendar day, today last, nothing from before the window', () async {
        await seedWeek(last);
        final w = await recapAt(DateTime(last.year, last.month, last.day, 18, 30));
        expect(w.minutesPerDay, [1, 2, 3, 4, 5, 6, 7]);
        expect(w.recordings, 7);
        expect(w.from, DateTime(last.year, last.month, last.day - 6),
            reason: 'the window starts at local midnight 6 days ago');
        expect(w.to, DateTime(last.year, last.month, last.day + 1), reason: 'and ends at local midnight tonight');
      });
    }

    test('weekStatsProvider uses the injected clock too', () async {
      await rec('in', DateTime(2027, 3, 12, 12));
      final c2 = ProviderContainer(overrides: [
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => DateTime(2027, 3, 18, 12)),
      ]);
      addTearDown(c2.dispose);
      c2.listen(weekStatsProvider, (_, _) {});
      await c2.read(recordingsProvider.future);
      expect(c2.read(weekStatsProvider).count, 1);
    });
  });
}
