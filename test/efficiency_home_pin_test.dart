// Efficiency E3/E6 pin: what Home shows on a seeded library (which rows,
// in which order, with a tag filter on). Written on the old code; it must
// stay green after.
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/home/widgets/recording_list_tile.dart';
import 'package:holo/features/library/providers/library_filter_provider.dart';

import 'screens/harness.dart';
import 'support/seed.dart';

Future<void> _tag(AppDatabase db, String rid, String tag) =>
    db.into(db.recordingTags).insert(RecordingTagsCompanion.insert(recordingId: rid, tag: tag));

Future<void> _seed(AppDatabase db) async {
  final t0 = DateTime.now().subtract(const Duration(days: 3));
  await seedRecording(db, 'r1', title: 'Weekly sync', transcribed: true, createdAt: t0, durationMs: 60000);
  await seedRecording(db, 'r2', title: 'Budget review', transcribed: true, createdAt: t0.add(const Duration(hours: 1)), durationMs: 60000);
  await seedRecording(db, 'r3', title: 'Coffee chat', createdAt: t0.add(const Duration(hours: 2)), durationMs: 60000);
  await seedRecording(db, 'r4', title: 'Lecture four', transcribed: true, createdAt: t0.add(const Duration(hours: 3)), durationMs: 60000);
  await seedTranscript(db, 'r1', id: 't1', lines: const [('s1', 'Emma', 0, 1000, 'The budget is tight')]);
  await seedTranscript(db, 'r2', id: 't2', summary: 'We agreed on a plan.', lines: const [('s1', 'Emma', 0, 1000, 'numbers')]);
  await seedTranscript(db, 'r4', id: 't4', gist: 'A talk on rivers', lines: const [('s3', 'Cara', 0, 1000, 'welcome')]);
  await _tag(db, 'r1', 'planning');
  await _tag(db, 'r1', 'budget');
  await _tag(db, 'r2', 'finance');
  await _tag(db, 'r2', 'budget');
  await _tag(db, 'r3', 'budget');
}

List<String> _rows(WidgetTester tester) =>
    [for (final t in tester.widgetList<RecordingListTile>(find.byType(RecordingListTile))) t.recording.id];

void main() {
  testWidgets('Home rows with and without a tag filter', (tester) async {
    await loadAppFonts();
    try {
      final h = await ScreenHarness.pump(tester, scenario: 'empty', theme: HoloThemeId.light, seedExtra: _seed);
      expect(_rows(tester), ['r4', 'r3', 'r2', 'r1']);

      final filter = h.container.read(libraryFilterProvider.notifier);
      filter.setTags({'budget'});
      await h.settle(600);
      expect(_rows(tester), ['r3', 'r2', 'r1']);

      filter.setTags({'budget', 'finance'});
      await h.settle(600);
      expect(_rows(tester), ['r2']);

      filter.setTags({'nothing'});
      await h.settle(600);
      expect(_rows(tester), isEmpty);

      // A tag added while the filter is on shows its row.
      filter.setTags({'finance'});
      await h.settle(300);
      await tester.runAsync(() => _tag(h.db, 'r4', 'finance'));
      await h.settle(600);
      expect(_rows(tester), ['r4', 'r2']);

      filter.clearTags();
      await h.settle(600);
      expect(_rows(tester), ['r4', 'r3', 'r2', 'r1']);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });
}
