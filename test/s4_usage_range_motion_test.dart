// API usage: switching 7 days / 30 days / All time is a smooth morph, not a
// re-render (user, 2026-11-10: "very abrupt... like the whole page is
// rerendering"). The old numbers stay until the new period has loaded (no
// skeleton/spinner, dimmed only after 300 ms), then count to the new values;
// rapid taps end on the last period; reduced motion swaps instantly; nothing
// overflows mid-morph at 320 dp / text 2.0.

import 'dart:async';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/quiet_tabs.dart';
import 'package:holo/core/widgets/skeleton.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/settings/screens/usage_stats_screen.dart';
import 'package:holo/features/settings/widgets/usage_charts.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _theme = AppTheme.fromMode(HoloThemeId.pastel);
final _today = DateTime(2026, 11, 10);

/// (days ago, minutes) recorded; the 30-day and all-time sets add older ones.
const _recordings = {
  UsagePeriod.days7: [(0, 42), (1, 210), (3, 5)],
  UsagePeriod.days30: [(0, 42), (1, 210), (3, 5), (12, 75)],
  UsagePeriod.all: [(0, 42), (1, 210), (3, 5), (12, 75), (120, 600)],
};
const _cost = {UsagePeriod.days7: 3.2, UsagePeriod.days30: 7.5, UsagePeriod.all: 12.0};
const _hero = {UsagePeriod.days7: '4 h 17 min', UsagePeriod.days30: '5 h 32 min', UsagePeriod.all: '15 h 32 min'};

RecordedTime _recorded(UsagePeriod p) {
  final list = _recordings[p]!;
  final days = switch (p) {
    UsagePeriod.days7 => 7,
    UsagePeriod.days30 => 30,
    UsagePeriod.all => null,
  };
  final pairs = [
    for (final (ago, min) in list) (DateTime(_today.year, _today.month, _today.day - ago, 9), Duration(minutes: min)),
  ];
  final b = bucketRecorded(pairs, days: days, today: _today);
  return (
    period: p,
    total: pairs.fold(Duration.zero, (s, e) => s + e.$2),
    recordings: list.length,
    cost: _cost[p]!,
    from: b.buckets.first.start,
    today: _today,
    size: b.size,
    buckets: b.buckets,
    topTags: const [],
  );
}

UsageDashboard _dashboard(UsagePeriod p) => UsageDashboard(
  period: p,
  from: null,
  totalCost: _cost[p]!,
  allTimeCost: 12,
  byProvider: {'openai': _cost[p]!},
  byOperation: {'transcription': _cost[p]!},
  recent: const [],
  week: WeekRecap(
    from: _today,
    to: _today,
    recordings: 0,
    recorded: Duration.zero,
    cost: 0,
    minutesPerDay: List.filled(7, 0),
    topTags: const {},
  ),
);

String _costLine(UsagePeriod p) =>
    '\$${_cost[p]!.toStringAsFixed(2)} API cost · ${_recordings[p]!.length} recordings';

/// The page with every period's numbers behind a gate the test opens.
class _Harness {
  final dash = {for (final p in UsagePeriod.values) p: Completer<UsageDashboard>()};
  final rec = {for (final p in UsagePeriod.values) p: Completer<RecordedTime>()};
  late final AppDatabase db = AppDatabase.forTesting(NativeDatabase.memory());

  void open(UsagePeriod p) {
    if (!dash[p]!.isCompleted) dash[p]!.complete(_dashboard(p));
    if (!rec[p]!.isCompleted) rec[p]!.complete(_recorded(p));
  }

  Widget app({double textScale = 1, bool reduceMotion = false}) => ProviderScope(
    overrides: [
      databaseProvider.overrideWithValue(db),
      usageDashboardProvider.overrideWith((ref, p) => dash[p]!.future),
      recordedTimeProvider.overrideWith((ref, p) => rec[p]!.future),
      // The fixtures are dated _today; the screen's window comes from the clock.
      clockProvider.overrideWithValue(() => _today),
    ],
    child: MaterialApp(
      theme: _theme,
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale), disableAnimations: reduceMotion),
          child: const UsageStatsScreen(),
        ),
      ),
    ),
  );
}

/// Lets the in-memory database answer (the request count) and pumps 300 ms.
Future<void> _db(WidgetTester tester, [int rounds = 6]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _phone(WidgetTester tester, {double width = 360}) async {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = Size(width * 3, 780 * 3);
  addTearDown(tester.view.reset);
}

Future<void> _tapTab(WidgetTester tester, String label) async {
  // From the top: the card's height changes between periods, which can carry
  // the tab row out of the built range of the list.
  tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
  await tester.pump();
  final tab = find.descendant(of: find.byType(QuietTabs), matching: find.text(label));
  await tester.scrollUntilVisible(tab, 200, scrollable: find.byType(Scrollable).first);
  await tester.tap(tab);
}

double _opacityAbove(WidgetTester tester, Finder f) =>
    tester.widget<AnimatedOpacity>(find.ancestor(of: f, matching: find.byType(AnimatedOpacity)).first).opacity;

Future<void> _teardown(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
  await tester.runAsync(db.close);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  Future<_Harness> openOn7Days(WidgetTester tester, {double textScale = 1, bool reduceMotion = false}) async {
    final h = _Harness();
    await tester.runAsync(() async {
      await h.db.insertUsageLog(
        UsageLogsCompanion.insert(operationType: 'transcription', model: 'gpt-4o-transcribe', provider: 'openai', costUsd: 3.2, createdAt: Value(DateTime(_today.year, _today.month, _today.day, 9))),
      );
    });
    h.open(UsagePeriod.days7);
    await tester.pumpWidget(h.app(textScale: textScale, reduceMotion: reduceMotion));
    await _db(tester, 10);
    expect(find.text(_hero[UsagePeriod.days7]!), findsOneWidget);
    return h;
  }

  testWidgets('a new period keeps the old numbers up while it loads, then counts to the new ones', (tester) async {
    await _phone(tester);
    final h = await openOn7Days(tester);
    final chart = tester.state(find.byType(RecordedChart));
    final old = find.text(_hero[UsagePeriod.days7]!);

    await _tapTab(tester, '30 days');
    // The tab row sits below the card now that the page has requests; scroll back up to the numbers.
    tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
    await tester.pump(const Duration(milliseconds: 100));
    // Loading: no skeleton, no spinner, old numbers at full strength.
    expect(find.byType(SkeletonGroup), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(old, findsOneWidget);
    expect(find.text(_costLine(UsagePeriod.days7)), findsOneWidget);
    expect(_opacityAbove(tester, old), 1);

    // Still loading after 300 ms: the old numbers dim in place.
    await _db(tester);
    expect(old, findsOneWidget);
    expect(_opacityAbove(tester, old), .5);

    // The numbers land: nothing jumps on the first frame…
    h.open(UsagePeriod.days30);
    await tester.pump();
    await tester.pump();
    expect(old, findsOneWidget, reason: 'the count starts from the old value');
    // …half-way they are between the two…
    await tester.pump(const Duration(milliseconds: 150));
    expect(old, findsNothing);
    expect(find.text(_hero[UsagePeriod.days30]!), findsNothing);
    // …and they settle on the new period, undimmed, in the same chart.
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(_hero[UsagePeriod.days30]!), findsOneWidget);
    expect(find.text(_costLine(UsagePeriod.days30)), findsOneWidget);
    expect(find.text(r'$7.50', skipOffstage: false), findsOneWidget, reason: 'the By provider amount counted too');
    expect(_opacityAbove(tester, find.text(_hero[UsagePeriod.days30]!)), 1);
    expect(tester.state(find.byType(RecordedChart)), same(chart), reason: 'the bars morph, not remount');
    expect(tester.takeException(), isNull);
    await _teardown(tester, h.db);
  });

  testWidgets('rapid 7d -> 30d -> All -> 7d -> 30d ends on 30 days, no overflow at 320 dp / text 2.0', (tester) async {
    await _phone(tester, width: 320);
    final h = await openOn7Days(tester, textScale: 2);
    for (final p in UsagePeriod.values) {
      h.open(p);
    }
    for (final tab in ['30 days', 'All time', '7 days', '30 days']) {
      await _tapTab(tester, tab);
      // A frame or two of data and morph, then the next tap lands mid-way.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 30));
        expect(tester.takeException(), isNull, reason: tab);
      }
    }
    await _db(tester, 12);
    tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text(_hero[UsagePeriod.days30]!), findsOneWidget);
    expect(find.text(_costLine(UsagePeriod.days30)), findsOneWidget);
    expect(find.text('Minutes recorded'), findsOneWidget, reason: 'the old chart labels faded out');
    expect(find.text('Hours recorded per week'), findsNothing);
    expect(find.text('Last 30 days'), findsOneWidget, reason: 'one card title');
    await _teardown(tester, h.db);
  });

  testWidgets('reduced motion: the new numbers replace the old at once', (tester) async {
    await _phone(tester);
    final h = await openOn7Days(tester, reduceMotion: true);
    await _tapTab(tester, '30 days');
    await _db(tester);
    expect(find.text(_hero[UsagePeriod.days7]!), findsOneWidget);
    h.open(UsagePeriod.days30);
    await tester.pump();
    await tester.pump();
    expect(find.text(_hero[UsagePeriod.days7]!), findsNothing);
    expect(find.text(_hero[UsagePeriod.days30]!), findsOneWidget);
    expect(find.text(_costLine(UsagePeriod.days30)), findsOneWidget);
    expect(find.text('This week'), findsNothing, reason: 'no cross-fade either');
    expect(tester.takeException(), isNull);
    await _teardown(tester, h.db);
  });
}
