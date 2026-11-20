// Efficiency E3/E4 pin: what search shows on a seeded library (hits, their
// lines and summary lines, the tags under each, speaker colour order), with
// and without filters, and how many database reads one search costs.
// Written on the old per-recording code; it must stay green after.
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/widgets/home_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/seed.dart';

/// Counts the SELECTs and the rows they return.
class _Counter extends QueryInterceptor {
  int selects = 0;
  int rows = 0;
  void reset() => selects = rows = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(QueryExecutor executor, String statement, List<Object?> args) async {
    final r = await executor.runSelect(statement, args);
    selects++;
    rows += r.length;
    return r;
  }
}

Future<void> _tag(AppDatabase db, String rid, String tag) =>
    db.into(db.recordingTags).insert(RecordingTagsCompanion.insert(recordingId: rid, tag: tag));

Future<void> _seed(AppDatabase db) async {
  final t0 = DateTime(2026, 11, 1, 9);
  await seedRecording(db, 'r1', title: 'Weekly sync', folder: 'Work', transcribed: true, createdAt: t0);
  await seedRecording(db, 'r2', title: 'Budget review', folder: 'Default', transcribed: true, createdAt: t0.add(const Duration(days: 1)));
  await seedRecording(db, 'r3', title: 'Coffee chat', folder: 'Default', createdAt: t0.add(const Duration(days: 2)));
  await seedRecording(db, 'r4', title: 'Lecture four', folder: 'Lectures', transcribed: true, createdAt: t0.add(const Duration(days: 3)));
  await seedRecording(db, 'r5', title: 'Standup', folder: 'Work', transcribed: true, createdAt: t0.add(const Duration(days: 4)));
  await seedTranscript(db, 'r1', id: 't1', summary: 'Overview: the roadmap and the budget.', lines: const [
    ('s2', 'Ben', 0, 1000, 'Hi all'),
    ('s1', 'Emma', 1000, 2000, 'The budget is tight'),
    ('s2', 'Ben', 2000, 3000, 'the plan works'),
    ('s3', 'Cara', 3000, 4000, 'ok'),
  ]);
  await seedTranscript(db, 'r2', id: 't2', summary: 'We agreed on a zebra plan.', lines: const [
    ('s1', 'Emma', 0, 1000, 'numbers first'),
    ('s1', 'Emma', 1000, 2000, 'then the quarter'),
  ]);
  await seedTranscript(db, 'r4', id: 't4', lines: const [
    ('s3', 'Cara', 0, 1000, 'welcome'),
    ('s4', 'Dan', 1000, 2000, 'and that is the end'),
    ('s3', 'Cara', 2000, 3000, 'questions?'),
  ]);
  await seedTranscript(db, 'r5', id: 't5', lines: const [
    ('s9', 'Speaker 9', 0, 1000, 'nothing here'),
  ]);
  // An orphan (its recording is gone): never shown.
  await seedTranscript(db, 'gone', id: 't9', summary: 'the zebra', lines: const [('s1', 'Emma', 0, 1, 'the orphan line')]);
  await _tag(db, 'r1', 'planning');
  await _tag(db, 'r1', 'budget');
  await _tag(db, 'r2', 'finance');
  await _tag(db, 'r3', 'budget');
  await _tag(db, 'r5', 'daily');
}

/// One line per hit: id, title match, lines (order index: text), summary
/// lines, tags; then the speaker colour order per recording.
List<String> _snapshot(WidgetTester tester) {
  final r = tester.widget<HomeSearchResults>(find.byType(HomeSearchResults));
  return [
    for (final h in r.hits)
      '${h.recording.id} title=${h.inTitle} '
          'lines=${[for (final s in h.lines) '${s.orderIndex}:${s.segmentText}']} '
          'bullets=${h.bullets} tags=${r.tagsFor[h.recording.id]}',
    'tagsFor=${(r.tagsFor.keys.toList()..sort()).map((k) => '$k:${r.tagsFor[k]}').toList()}',
    'order=${(r.speakerOrder.keys.toList()..sort()).map((k) => '$k:${r.speakerOrder[k]}').toList()}',
  ];
}

void main() {
  late AppDatabase db;
  late _Counter counter;
  late List<Recording> recordings;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RecentSearches.debugResetSession();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    counter = _Counter();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(counter));
  });

  Future<void> start(WidgetTester tester) async {
    await tester.runAsync(() async {
      await _seed(db);
      recordings = await db.getAllRecordings();
    });
  }

  Widget body(String q) => testApp(
        // Home keeps the tag counts alive while search is open (the Tag sheet
        // reads them).
        Consumer(builder: (context, ref, _) {
          ref.watch(tagCountsProvider);
          return HomeSearchBody(
            query: q,
            recordings: recordings,
            onPickRecent: (_) {},
            onOpenRecording: (_) {},
            onOpenLine: (_, _, _) {},
            onAsk: (_, _) {},
            onAskAcross: (_, _) {},
          );
        }),
        overrides: [databaseProvider.overrideWithValue(db)],
      );

  Future<void> search(WidgetTester tester, String q) async {
    await tester.pumpWidget(body(q));
    await tester.pump(const Duration(milliseconds: 300)); // past the 250 ms debounce
    await settleAsync(tester);
  }

  Future<void> pick(WidgetTester tester, String chip, String item) async {
    await tester.tap(find.text(chip));
    await settleAsync(tester);
    await tester.tap(find.text(item).last);
    await settleAsync(tester);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1)); // drift's stream-cancel timers
    await tester.runAsync(db.close);
  }

  testWidgets('a common word: lines, summary lines, tags and speaker order', (tester) async {
    await start(tester);
    await search(tester, 'the');
    expect(_snapshot(tester), [
      "r1 title=false lines=[1:The budget is tight, 2:the plan works] bullets=[Overview: the roadmap and the budget.] tags=[planning, budget]",
      'r4 title=false lines=[1:and that is the end] bullets=[] tags=[]',
      'r2 title=false lines=[1:then the quarter] bullets=[] tags=[finance]',
      'tagsFor=[r1:[planning, budget], r2:[finance], r3:[budget], r4:[], r5:[daily]]',
      'order=[r1:{s2: 0, s1: 1, s3: 2}, r2:{s1: 0}, r4:{s3: 0, s4: 1}]',
    ]);
    await finish(tester);
  });

  testWidgets('title, tag, line and summary matches rank together', (tester) async {
    await start(tester);
    await search(tester, 'budget');
    expect(_snapshot(tester), [
      'r1 title=true lines=[1:The budget is tight] bullets=[Overview: the roadmap and the budget.] tags=[planning, budget]',
      'r3 title=true lines=[] bullets=[] tags=[budget]',
      'r2 title=true lines=[] bullets=[] tags=[finance]',
      'tagsFor=[r1:[planning, budget], r2:[finance], r3:[budget], r4:[], r5:[daily]]',
      'order=[r1:{s2: 0, s1: 1, s3: 2}]',
    ]);
    await search(tester, 'zebra');
    expect(_snapshot(tester), [
      'r2 title=false lines=[] bullets=[We agreed on a zebra plan.] tags=[finance]',
      'tagsFor=[r1:[planning, budget], r2:[finance], r3:[budget], r4:[], r5:[daily]]',
      'order=[]',
    ]);
    await search(tester, 'planning');
    expect(_snapshot(tester), [
      'r1 title=true lines=[] bullets=[] tags=[planning, budget]',
      'tagsFor=[r1:[planning, budget], r2:[finance], r3:[budget], r4:[], r5:[daily]]',
      'order=[]',
    ]);
    await finish(tester);
  });

  testWidgets('the Tag filter, alone and with a query', (tester) async {
    await start(tester);
    await search(tester, '');
    await pick(tester, 'Tag', 'budget');
    expect(_snapshot(tester), [
      'r3 title=false lines=[] bullets=[] tags=[budget]',
      'r1 title=false lines=[] bullets=[] tags=[planning, budget]',
      'tagsFor=[r1:[planning, budget], r3:[budget]]',
      'order=[]',
    ]);
    await search(tester, 'the');
    expect(_snapshot(tester), [
      "r1 title=false lines=[1:The budget is tight, 2:the plan works] bullets=[Overview: the roadmap and the budget.] tags=[planning, budget]",
      'tagsFor=[r1:[planning, budget], r3:[budget]]',
      'order=[r1:{s2: 0, s1: 1, s3: 2}, r2:{s1: 0}, r4:{s3: 0, s4: 1}]',
    ]);
    // A tag added while search is open shows up.
    await tester.runAsync(() => _tag(db, 'r2', 'budget'));
    await settleAsync(tester);
    expect(_snapshot(tester).first, startsWith('r1 '));
    expect(_snapshot(tester)[1], 'r2 title=false lines=[1:then the quarter] bullets=[] tags=[finance, budget]');
    await finish(tester);
  });

  testWidgets('the Said by filter, alone and with a query', (tester) async {
    await start(tester);
    await search(tester, '');
    await pick(tester, 'Speaker', 'Cara');
    expect(_snapshot(tester), [
      'r4 title=false lines=[] bullets=[] tags=[]',
      'r1 title=false lines=[] bullets=[] tags=[planning, budget]',
      'tagsFor=[r1:[planning, budget], r2:[finance], r3:[budget], r4:[], r5:[daily]]',
      'order=[]',
    ]);
    await search(tester, 'o');
    expect(_snapshot(tester), [
      'r4 title=true lines=[0:welcome, 2:questions?] bullets=[] tags=[]',
      'r3 title=true lines=[] bullets=[] tags=[budget]',
      'r1 title=false lines=[3:ok] bullets=[Overview: the roadmap and the budget.] tags=[planning, budget]',
      'r2 title=false lines=[] bullets=[We agreed on a zebra plan.] tags=[finance]',
      'tagsFor=[r1:[planning, budget], r2:[finance], r3:[budget], r4:[], r5:[daily]]',
      'order=[r1:{s2: 0, s1: 1, s3: 2}, r4:{s3: 0, s4: 1}]',
    ]);
    await finish(tester);
  });

  testWidgets('database reads for one search of a common word', (tester) async {
    await start(tester);
    await search(tester, '');
    counter.reset();
    await search(tester, 'the');
    // ignore: avoid_print
    print('E-pin reads for "the": ${counter.selects} selects, ${counter.rows} rows');
    // Before E4: 12 selects (2 per matching transcript, 1 per summary hit).
    expect(counter.selects, lessThanOrEqualTo(5));
    await finish(tester);
  });

  testWidgets('a search costs the same few reads in a library of 40 recordings', (tester) async {
    await tester.runAsync(() async {
      for (var i = 0; i < 40; i++) {
        await seedRecording(db, 'b$i', title: 'Call $i', transcribed: true, createdAt: DateTime(2026, 10, 1).add(Duration(hours: i)));
        await seedTranscript(db, 'b$i', id: 'tb$i', summary: 'the plan $i', lines: [
          for (var j = 0; j < 20; j++) ('s${j % 3}', 'P${j % 3}', j * 1000, j * 1000 + 900, j.isEven ? 'the line $j' : 'more $j'),
        ]);
      }
      recordings = await db.getAllRecordings();
    });
    await search(tester, '');
    counter.reset();
    await search(tester, 'the');
    // ignore: avoid_print
    print('E-pin reads for "the" over 40 recordings: ${counter.selects} selects, ${counter.rows} rows');
    // Before E4: 2 per matching transcript + 1 per summary hit: 124 selects,
    // 1360 rows (every line of every matching transcript, full transcripts).
    expect(counter.selects, lessThanOrEqualTo(5));
    expect(counter.rows, lessThanOrEqualTo(600), reason: '400 matching lines + 40 summaries + 160 small rows');
    final r = tester.widget<HomeSearchResults>(find.byType(HomeSearchResults));
    expect(r.hits.length, 40);
    expect(r.hits.every((h) => h.lines.length == 10 && h.bullets.length == 1), isTrue);
    expect(r.speakerOrder['b7'], {'s0': 0, 's1': 1, 's2': 2});
    await finish(tester);
  });
}
