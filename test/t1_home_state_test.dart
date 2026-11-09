// T1: Home state that lives outside widgets — the persisted sort order, the
// shared Library/Home filter and the greeting's week numbers.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesper/core/config/pref_keys.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/features/home/providers/recordings_provider.dart';
import 'package:vesper/features/home/providers/sort_order_provider.dart';
import 'package:vesper/features/home/widgets/home_formatting.dart' show SortOrder;
import 'package:vesper/features/library/providers/library_filter_provider.dart';

Recording rec(String id, {required DateTime at, int ms = 60000}) => Recording(
      id: id,
      title: id,
      folder: 'Default',
      audioFilePath: '/$id.m4a',
      durationMs: ms,
      fileSize: 0,
      isTranscribed: false,
      createdAt: at,
      jobStatus: JobStatus.idle,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('homeSortOrderProvider', () {
    Future<ProviderContainer> start(Map<String, Object> prefs) async {
      SharedPreferences.setMockInitialValues(prefs);
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.listen(homeSortOrderProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      return c;
    }

    test('starts at Newest and loads the saved order (v1 values are the same names)', () async {
      for (final o in SortOrder.values) {
        final c = await start({PrefKeys.sortOrder: o.name});
        expect(c.read(homeSortOrderProvider), o);
      }
    });

    test('unknown or missing saved value falls back to Newest', () async {
      expect((await start({PrefKeys.sortOrder: 'dateDesc'})).read(homeSortOrderProvider), SortOrder.newest);
      expect((await start({})).read(homeSortOrderProvider), SortOrder.newest);
    });

    test('set updates at once and persists by enum name', () async {
      final c = await start({});
      await c.read(homeSortOrderProvider.notifier).set(SortOrder.longest);
      expect(c.read(homeSortOrderProvider), SortOrder.longest);
      expect((await SharedPreferences.getInstance()).getString(PrefKeys.sortOrder), 'longest');
    });

    test('an import that rewrites the pref is picked up by invalidate', () async {
      final c = await start({});
      await (await SharedPreferences.getInstance()).setString(PrefKeys.sortOrder, 'nameAsc');
      c.invalidate(homeSortOrderProvider);
      c.read(homeSortOrderProvider);
      await Future<void>.delayed(Duration.zero);
      expect(c.read(homeSortOrderProvider), SortOrder.nameAsc);
    });
  });

  group('libraryFilterProvider', () {
    late ProviderContainer c;
    setUp(() => c = ProviderContainer());
    tearDown(() => c.dispose());
    LibraryFilter f() => c.read(libraryFilterProvider);
    LibraryFilterNotifier n() => c.read(libraryFilterProvider.notifier);

    test('starts as All', () => expect(f().isAll, isTrue));

    test('folder keeps tags but clears the smart list', () {
      n().toggleTag('work');
      n().setSmartList(SmartList.failed);
      n().toggleTag('work');
      n().setFolder('Study');
      expect(f().folder, 'Study');
      expect(f().smartList, isNull);
      expect(f().tags, {'work'});
    });

    test('a smart list shows all folders and clears tags', () {
      n().setFolder('Study');
      n().toggleTag('a');
      n().setSmartList(SmartList.needsSummary);
      expect(f().folder, isNull);
      expect(f().tags, isEmpty);
      expect(f().smartList, SmartList.needsSummary);
    });

    test('tags toggle (AND filter set) and setTags copies the set', () {
      n().toggleTag('a');
      n().toggleTag('b');
      n().toggleTag('a');
      expect(f().tags, {'b'});
      final mine = {'x'};
      n().setTags(mine);
      mine.add('y');
      expect(f().tags, {'x'});
      n().clearTags();
      expect(f().tags, isEmpty);
    });

    test('rename / remove only affect the folder that is open', () {
      n().setFolder('Study');
      n().folderRenamed('Work', 'Office');
      n().folderRemoved('Work');
      expect(f().folder, 'Study');
      n().folderRenamed('Study', 'School');
      expect(f().folder, 'School');
      n().folderRemoved('School');
      expect(f().folder, isNull);
    });

    test('clearAll resets everything', () {
      n().setFolder('A');
      n().toggleTag('t');
      n().clearAll();
      expect(f().isAll, isTrue);
    });

    test('smart list labels', () {
      expect(SmartList.values.map((s) => s.label), everyElement(isNotEmpty));
      expect(SmartList.needsSummary.label, 'Needs a summary');
    });
  });

  group('WeekStats', () {
    final now = DateTime(2026, 11, 7, 12);

    test('counts the rolling last 7 days, inclusive at the edge; totals cover everything', () {
      final s = WeekStats.from([
        rec('today', at: now, ms: 60000),
        rec('edge', at: now.subtract(const Duration(days: 7)), ms: 30000),
        rec('old', at: now.subtract(const Duration(days: 7, seconds: 1)), ms: 600000),
      ], now: now);
      expect(s.count, 2);
      expect(s.total, const Duration(seconds: 90));
      expect(s.allCount, 3);
      expect(s.allTotal, const Duration(seconds: 690));
    });

    test('empty library is all zero', () {
      final s = WeekStats.from(const [], now: now);
      expect((s.count, s.total, s.allCount, s.allTotal), (0, Duration.zero, 0, Duration.zero));
    });
  });
}
