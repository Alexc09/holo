// D1: the recorded-time card (S4's recordedTimeProvider) and the dashboard's
// provider / task breakdown (usageDashboardProvider) must use ONE calendar
// window per period, so the card's "$x API cost" equals the bars underneath.
//
// Run this file twice: plain, and `TZ=America/New_York flutter test
// test/d1_usage_window_test.dart` (the window
// edges only move in a DST zone).
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/features/home/providers/recordings_provider.dart';
import 'package:vesper/features/settings/screens/usage_stats_screen.dart';

double sum(Map<String, double> m) => m.values.fold(0.0, (a, b) => a + b);

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  ProviderContainer containerAt(DateTime now) {
    final c = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  Future<void> log(String op, String provider, double cost, DateTime at) => db.insertUsageLog(UsageLogsCompanion.insert(
      operationType: op, model: 'm', provider: provider, costUsd: cost, createdAt: Value(at)));

  /// Costs placed exactly on the edges a rolling "now − N days" window and a
  /// calendar window disagree about: just after midnight N−1 days ago (inside
  /// the calendar window, outside a rolling one taken in the evening), and
  /// late on day N (outside the calendar window, inside a rolling one).
  Future<void> seedEdges(DateTime today) async {
    DateTime day(int back, int hour, [int minute = 0]) => DateTime(today.year, today.month, today.day - back, hour, minute);
    await log('chat', 'openai', 1.0, day(0, 23, 59)); // tonight, inside every window
    // 7-day edges
    await log('summary', 'bedrock', 0.1, day(6, 0, 5)); // inside days7 (calendar), outside a rolling 7 d taken at 18:30
    await log('transcription', 'meta', 10.0, day(7, 23, 55)); // outside days7, inside a rolling 7 d
    // 30-day edges
    await log('tagging', 'openai', 0.01, day(29, 0, 5)); // inside days30
    await log('chat', 'bedrock', 100.0, day(30, 23, 55)); // outside days30
    await log('summary', 'meta', 1000.0, day(400, 12)); // all time only
  }

  // Evenings around the US DST changes (spring forward 2027-03-14, fall back
  // 2026-11-01) plus an ordinary day; the window maths must not care.
  final days = <String, DateTime>{
    'ordinary': DateTime(2026, 6, 10, 18, 30),
    'after spring forward': DateTime(2027, 3, 18, 18, 30),
    'after fall back': DateTime(2026, 11, 5, 18, 30),
    'DST day itself': DateTime(2027, 3, 14, 18, 30),
  };

  for (final MapEntry(key: name, value: now) in days.entries) {
    group(name, () {
      final today = DateTime(now.year, now.month, now.day);

      test('usageWindow: calendar days, local midnight edges', () {
        final w7 = usageWindow(UsagePeriod.days7, now);
        expect(w7.from, DateTime(today.year, today.month, today.day - 6));
        expect(w7.to, DateTime(today.year, today.month, today.day + 1));
        expect(w7.today, today);
        expect(w7.from!.hour, 0, reason: 'midnight even across DST');
        expect(w7.to!.hour, 0);
        final w30 = usageWindow(UsagePeriod.days30, now);
        expect(w30.from, DateTime(today.year, today.month, today.day - 29));
        expect(w30.to, w7.to);
        final all = usageWindow(UsagePeriod.all, now);
        expect((all.from, all.to), (null, null));
        expect(all.today, today);
      });

      test('card cost == dashboard total == Σ by provider == Σ by task, for every period', () async {
        await seedEdges(today);
        final c = containerAt(now);
        final expected = {
          UsagePeriod.days7: 1.1,
          UsagePeriod.days30: 11.11,
          UsagePeriod.all: 1111.11,
        };
        for (final period in UsagePeriod.values) {
          final card = await c.read(recordedTimeProvider(period).future);
          final dash = await c.read(usageDashboardProvider(period).future);
          expect(card.cost, closeTo(expected[period]!, 1e-9), reason: '$period card');
          expect(dash.totalCost, closeTo(card.cost, 1e-9), reason: '$period dashboard total vs card');
          expect(sum(dash.byProvider), closeTo(card.cost, 1e-9), reason: '$period Σ providers vs card');
          expect(sum(dash.byOperation), closeTo(card.cost, 1e-9), reason: '$period Σ tasks vs card');
          expect(dash.recent.fold(0.0, (s, a) => s + a.log.costUsd), closeTo(card.cost, 1e-9),
              reason: '$period activity list vs card');
          // The two providers compute the same window.
          final w = usageWindow(period, now);
          expect(dash.from, w.from, reason: '$period dashboard.from');
          if (w.from != null) expect(card.from, w.from, reason: '$period card.from');
          expect(card.today, w.today);
        }
      });
    });
  }

  test('a log on the far side of midnight moves between periods at the day change, not an hour later', () async {
    // 00:30 today: a log from 23:30 "7 days ago" is now outside days7 for both.
    final now = DateTime(2027, 3, 18, 0, 30);
    await log('chat', 'openai', 5.0, DateTime(2027, 3, 11, 23, 30));
    await log('chat', 'openai', 1.0, DateTime(2027, 3, 12, 0, 10));
    final c = containerAt(now);
    final card = await c.read(recordedTimeProvider(UsagePeriod.days7).future);
    final dash = await c.read(usageDashboardProvider(UsagePeriod.days7).future);
    expect(card.cost, closeTo(1.0, 1e-9));
    expect(dash.totalCost, closeTo(1.0, 1e-9));
    expect(sum(dash.byProvider), closeTo(1.0, 1e-9));
  });
}
