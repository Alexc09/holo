// Home search with "Said by" (user decision 2026-11-23): with a speaker
// picked and a word typed, only recordings that speaker speaks in show.
// Title, tag and summary matches still count, but only there.
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/widgets/home_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/seed.dart';

Future<void> _seed(AppDatabase db) async {
  final t0 = DateTime(2026, 11, 1, 9);
  // Mike never speaks here; only the summary says budget.
  await seedRecording(db, 'q3', title: 'Q3 planning', transcribed: true, createdAt: t0);
  // Mike speaks here; the title says budget, his lines don't.
  await seedRecording(db, 'bt', title: 'Budget talk', transcribed: true, createdAt: t0.add(const Duration(days: 1)));
  // Mike says budget himself.
  await seedRecording(db, 'cl', title: 'Client call', transcribed: true, createdAt: t0.add(const Duration(days: 2)));
  await seedTranscript(db, 'q3', id: 't1', summary: 'We set the budget for Q3.', lines: const [
    ('s1', 'Sarah', 0, 1000, 'Let us plan the quarter'),
    ('s2', 'Emily', 1000, 2000, 'Sounds good'),
  ]);
  await seedTranscript(db, 'bt', id: 't2', lines: const [
    ('s1', 'Mike', 0, 1000, 'Hello everyone'),
    ('s2', 'Sarah', 1000, 2000, 'Hi Mike'),
  ]);
  await seedTranscript(db, 'cl', id: 't3', summary: 'Talked about the budget.', lines: const [
    ('s1', 'Mike', 0, 1000, 'The budget is fine'),
    ('s2', 'Sarah', 1000, 2000, 'The budget is tight'),
  ]);
}

void main() {
  late AppDatabase db;
  late List<Recording> recordings;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RecentSearches.debugResetSession();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  Widget body(String q) => testApp(
        HomeSearchBody(
          query: q,
          recordings: recordings,
          onPickRecent: (_) {},
          onOpenRecording: (_) {},
          onOpenLine: (_, _, _) {},
          onAsk: (_, _) {},
          onAskAcross: (_, _) {},
        ),
        overrides: [databaseProvider.overrideWithValue(db)],
      );

  Future<void> search(WidgetTester tester, String q) async {
    await tester.pumpWidget(body(q));
    await tester.pump(const Duration(milliseconds: 300)); // past the 250 ms debounce
    await settleAsync(tester);
  }

  Future<void> pickSpeaker(WidgetTester tester, String name) async {
    await tester.tap(find.text('Speaker'));
    await settleAsync(tester);
    await tester.tap(find.text(name).last);
    await settleAsync(tester);
  }

  List<String> hits(WidgetTester tester) => [
        for (final h in tester.widget<HomeSearchResults>(find.byType(HomeSearchResults)).hits)
          '${h.recording.id} title=${h.inTitle} '
              'lines=${[for (final s in h.lines) '${s.speakerLabel}: ${s.segmentText}']} bullets=${h.bullets}',
      ];

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1)); // drift's stream-cancel timers
    await tester.runAsync(db.close);
  }

  Future<void> start(WidgetTester tester) => tester.runAsync(() async {
        await _seed(db);
        recordings = await db.getAllRecordings();
      });

  testWidgets('no speaker picked: title, line and summary matches all show', (tester) async {
    await start(tester);
    await search(tester, 'budget');
    expect(hits(tester), [
      'bt title=true lines=[] bullets=[]',
      "cl title=false lines=[Mike: The budget is fine, Sarah: The budget is tight] bullets=[Talked about the budget.]",
      'q3 title=false lines=[] bullets=[We set the budget for Q3.]',
    ]);
    await finish(tester);
  });

  testWidgets('Said by Mike + "budget": only recordings Mike speaks in', (tester) async {
    await start(tester);
    await search(tester, '');
    await pickSpeaker(tester, 'Mike');
    // Nothing typed: the recordings Mike speaks in.
    expect(hits(tester), [
      'cl title=false lines=[] bullets=[]',
      'bt title=false lines=[] bullets=[]',
    ]);
    await search(tester, 'budget');
    expect(hits(tester), [
      // A title hit where Mike speaks stays.
      'bt title=true lines=[] bullets=[]',
      // Mike's line stays (Sarah's line is left out), and so does the summary.
      "cl title=false lines=[Mike: The budget is fine] bullets=[Talked about the budget.]",
      // "Q3 planning" (summary only, no Mike) is gone.
    ]);
    await finish(tester);
  });

  testWidgets('Said by Mike: a title hit where he does not speak never flashes up', (tester) async {
    await start(tester);
    await search(tester, '');
    await pickSpeaker(tester, 'Mike');
    // Before the 250 ms line search runs, titles filter at once.
    await tester.pumpWidget(body('q3'));
    await tester.pump();
    expect(hits(tester), isEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    await settleAsync(tester);
    expect(hits(tester), isEmpty);
    await finish(tester);
  });
}
