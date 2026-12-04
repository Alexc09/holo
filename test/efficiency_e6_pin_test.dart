// Efficiency E6 pin: what Home and the Ask screen show on a seeded library
// (each row's status line, the smart lists and their counts, which
// recordings a question would read, how many characters, the Tag ▾ counts,
// and how many recordings Re-tag all covers). Written on the old full-text
// code; it must stay green after.
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/widgets/recording_list_tile.dart';
import 'package:holo/features/library/providers/library_filter_provider.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';

import 'screens/harness.dart';
import 'support/app_harness.dart' show memoryDb;
import 'support/seed.dart';

Future<void> _tag(AppDatabase db, String rid, String tag) =>
    db.into(db.recordingTags).insert(RecordingTagsCompanion.insert(recordingId: rid, tag: tag));

Future<void> _seed(AppDatabase db) async {
  final now = DateTime.now();
  DateTime ago(int h) => now.subtract(Duration(hours: h));
  await seedRecording(db, 'gist', title: 'Gist row', folder: 'Work', transcribed: true, createdAt: ago(1), durationMs: 60000);
  await seedRecording(db, 'json', title: 'Summary row', folder: 'Work', transcribed: true, createdAt: ago(2), durationMs: 60000);
  await seedRecording(db, 'plain', title: 'Plain summary', transcribed: true, createdAt: ago(3), durationMs: 60000);
  await seedRecording(db, 'running', title: 'Summarizing', transcribed: true, createdAt: ago(4), durationMs: 60000);
  await seedRecording(db, 'sumfail', title: 'Summary failed', transcribed: true, createdAt: ago(5), durationMs: 60000);
  await seedRecording(db, 'silent', title: 'Silent', transcribed: true, createdAt: ago(6), durationMs: 60000);
  await seedRecording(db, 'nosum', title: 'No summary', folder: 'Work', transcribed: true, createdAt: ago(24 * 10), durationMs: 60000);
  await seedRecording(db, 'raw', title: 'Raw audio', createdAt: ago(7), durationMs: 60000);
  await seedRecording(db, 'failed', title: 'Job failed', createdAt: ago(8), durationMs: 60000);
  await db.markJobFailed('failed', 'Network error');

  await seedTranscript(db, 'gist', id: 't-gist', gist: 'A talk on rivers', summary: 'Rivers overview', lines: const [
    ('s1', 'Emma', 0, 1000, 'Rivers are long.'),
    ('s2', 'Ben', 1000, 2000, 'Yes they are.'),
  ]);
  await db.insertTranscript(TranscriptsCompanion.insert(
    id: 't-json',
    recordingId: 'json',
    fullText: 'Budget talk about the quarter, 12 lines long',
    summaryJson: const Value('{"overview":"Q3 budget agreed\\nSecond line","points":["Cut ads"]}'),
  ));
  await seedTranscript(db, 'plain', id: 't-plain', summary: 'Plain text summary line', lines: const [('s1', 'Emma', 0, 1, 'hello there')]);
  await seedTranscript(db, 'running', id: 't-running', lines: const [('s3', 'Cara', 0, 1, 'a running one')]);
  await db.markSummaryRunning('t-running');
  await seedTranscript(db, 'sumfail', id: 't-sumfail', lines: const [('s1', 'Emma', 0, 1, 'this failed')]);
  await db.markSummaryFailed('t-sumfail', error: 'boom');
  await seedTranscript(db, 'silent', id: 't-silent', fullText: '  \n ');
  await seedTranscript(db, 'nosum', id: 't-nosum', lines: const [('s2', 'Ben', 0, 1, 'old words here')]);
  // An orphan transcript (its recording is gone).
  await seedTranscript(db, 'gone', id: 't-gone', fullText: 'orphan text');

  await _tag(db, 'gist', 'nature');
  await _tag(db, 'json', 'budget');
  await _tag(db, 'nosum', 'budget');
  await _tag(db, 'raw', 'budget');
  await _tag(db, 'silent', 'quiet');
}

/// Each Home row: id and the text it shows (title, status line, …).
List<String> _rows(WidgetTester tester) => [
      for (final e in find.byType(RecordingListTile).evaluate())
        '${(e.widget as RecordingListTile).recording.id}: '
            '${find.descendant(of: find.byWidget(e.widget), matching: find.byType(Text)).evaluate().map((t) => (t.widget as Text).data ?? (t.widget as Text).textSpan?.toPlainText()).where((s) => s != null && s.isNotEmpty && !_when.hasMatch(s)).join(' | ')}',
    ];

/// The row's date and length line ("Today, 6:36 AM · 1:00"): changes with the clock.
final _when = RegExp(r'\d:\d\d');

const _scopes = <String, LibraryScope>{
  'all': LibraryScope.all(),
  'days7': LibraryScope.days(7),
  'work': LibraryScope.filters(folder: 'Work'),
  'budget': LibraryScope.filters(tag: 'budget'),
  'emma': LibraryScope.filters(speaker: 'Emma'),
  'work+budget': LibraryScope.filters(folder: 'Work', tag: 'budget'),
};

void main() {
  testWidgets('Home: every row\'s line, the smart lists and their counts', (tester) async {
    await loadAppFonts();
    try {
      final h = await ScreenHarness.pump(tester, scenario: 'empty', theme: HoloThemeId.light, seedExtra: _seed);
      // A tall phone: every row is built.
      tester.view.physicalSize = const Size(1082, 2402 * 2);
      await h.settle(400);
      expect(_rows(tester), [
        'gist: Gist row | A talk on rivers',
        'json: Summary row | Q3 budget agreed',
        'plain: Plain summary | Plain text summary line',
        'running: Summarizing | Writing the summary…',
        'sumfail: Summary failed | Transcribed · summary didn’t finish',
        'silent: Silent | No speech found',
        'raw: Raw audio | Not transcribed',
        'failed: Job failed | Couldn’t transcribe · Network error | Retry',
        'nosum: No summary | Transcribed · no summary yet',
      ]);

      final c = h.container;
      // The Library page keeps the counts alive while it is open.
      final sub = c.listen(libraryCountsProvider, (_, _) {});
      addTearDown(sub.close);
      await h.settle(300);
      final counts = c.read(libraryCountsProvider).valueOrNull!;
      expect(
        (counts.needsSummary, counts.inProgress, counts.failed, counts.notTranscribed, counts.thisWeek, counts.summaryFailed),
        (3, 1, 1, 1, 8, 1),
      );

      final filter = c.read(libraryFilterProvider.notifier);
      final lists = <SmartList, List<String>>{};
      for (final l in SmartList.values) {
        filter.setSmartList(l);
        await h.settle(400);
        lists[l] = [for (final r in _rows(tester)) r.split(':').first];
      }
      expect(lists, {
        SmartList.needsSummary: ['sumfail', 'silent', 'nosum'],
        SmartList.inProgress: ['running'],
        SmartList.failed: ['failed'],
        SmartList.notTranscribed: ['raw'],
        SmartList.thisWeek: ['gist', 'json', 'plain', 'running', 'sumfail', 'silent', 'raw', 'failed'],
      });
      expect([for (final l in SmartList.values) counts.countOf(l)], [for (final l in SmartList.values) lists[l]!.length]);

      // A summary written while Home is open reaches its row and the counts.
      filter.clearAll();
      await h.settle(300);
      await tester.runAsync(() => h.db.saveSummary('t-nosum', summary: 'Fresh summary', summaryJson: null, model: 'm'));
      await h.settle(600);
      expect(_rows(tester).last, 'nosum: No summary | Fresh summary');
      expect(c.read(libraryCountsProvider).valueOrNull!.needsSummary, 2);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  test('Ask: which recordings each scope reads, their characters and the Tag ▾ counts', () async {
    final db = memoryDb();
    addTearDown(db.close);
    await _seed(db);
    final got = <String, String>{};
    for (final MapEntry(key: name, value: scope) in _scopes.entries) {
      final scoped = await resolveLibraryScope(db, scope);
      final chars = scoped.fold<int>(0, (s, r) => s + r.transcript.fullText.length);
      final tags = await libraryTagCounts(db, scope);
      got[name] = '${scoped.map((r) => r.recording.id).toList()} chars=$chars tags=$tags';
    }
    expect(got, {
      'all': '[gist, json, plain, running, sumfail, nosum] chars=123 tags={budget: 2, nature: 1, quiet: 0}',
      'days7': '[gist, json, plain, running, sumfail] chars=109 tags={budget: 1, nature: 1, quiet: 0}',
      'work': '[gist, json, nosum] chars=88 tags={budget: 2, nature: 1, quiet: 0}',
      'budget': '[json, nosum] chars=58 tags={budget: 2, nature: 0, quiet: 0}',
      'emma': '[gist, plain, sumfail] chars=52 tags={budget: 0, nature: 1, quiet: 0}',
      'work+budget': '[json, nosum] chars=58 tags={budget: 2, nature: 0, quiet: 0}',
    });
  });

  test('Re-tag all counts the transcripts with any text', () async {
    final db = memoryDb();
    addTearDown(db.close);
    await _seed(db);
    final rows = await db.getRecordingsWithTranscript();
    expect(rows.where((r) => (r.transcript?.fullText ?? '').isNotEmpty).length, 7, reason: 'silent counts: its text is not empty');
    expect((await retagTargets(db, const {})).length, 7, reason: 'the list the dialog counts gives the same');
  });

  test('the text-free reads give what the full reads gave', () async {
    final db = memoryDb();
    addTearDown(db.close);
    await _seed(db);
    // Whitespace Dart trims but SQL's plain TRIM keeps: still "no text".
    await seedRecording(db, 'blank', title: 'Blank', transcribed: true);
    await seedTranscript(db, 'blank', id: 't-blank', fullText: '\t\u3000\u00A0\r\n');
    for (final scope in _scopes.values) {
      final full = [for (final r in await resolveLibraryScope(db, scope)) (id: r.recording.id, chars: r.transcript.fullText.length)];
      expect(await resolveLibraryScopeIds(db, scope), full, reason: '$scope');
    }
    final full = await db.getRecordingsWithTranscript();
    final light = await db.watchRecordingRows().first;
    String brief(TranscriptBrief? t) => t == null ? '-' : '${t.summary}|${t.summaryJson}|${t.summaryStatus}|${t.gist}';
    expect([for (final r in light) '${r.recording.id} ${brief(r.transcript)}'],
        [for (final r in full) '${r.recording.id} ${brief(r.transcript == null ? null : TranscriptBrief.of(r.transcript!))}']);
  });

  test('Home\'s rows read a few hundred bytes, not every transcript', () async {
    final bytes = _Bytes();
    final db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(bytes));
    addTearDown(db.close);
    for (var i = 0; i < 20; i++) {
      await seedRecording(db, 'r$i', title: 'Call $i', transcribed: true);
      await seedTranscript(db, 'r$i', id: 't$i', summary: 'Short summary $i', fullText: 'word ' * 2000); // 10 000 characters
    }
    bytes.n = 0;
    await db.getRecordingsWithTranscript();
    final before = bytes.n;
    bytes.n = 0;
    await db.watchRecordingRows().first;
    final after = bytes.n;
    // ignore: avoid_print
    print('E6 Home rows over 20 recordings: $before characters read before, $after after');
    expect(before, greaterThan(200000));
    expect(after, lessThan(5000));
  });
}

/// Adds up the text the database returns.
class _Bytes extends QueryInterceptor {
  int n = 0;
  @override
  Future<List<Map<String, Object?>>> runSelect(QueryExecutor executor, String statement, List<Object?> args) async {
    final rows = await executor.runSelect(statement, args);
    for (final r in rows) {
      for (final v in r.values) {
        if (v is String) n += v.length;
      }
    }
    return rows;
  }
}
