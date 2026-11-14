// Q1 end-to-end bugs owned by C3 (S1 paused): #9 recent searches saved
// typing prefixes; #21 the sort trigger read its value twice.
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/widgets/home_formatting.dart' show SortOrder;
import 'package:holo/features/home/widgets/home_search.dart';
import 'package:holo/features/home/widgets/list_header.dart';

import 'c3_helpers.dart';

Future<List<String>> _saved() async => (await SharedPreferences.getInstance()).getStringList(PrefKeys.recentSearches) ?? const [];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RecentSearches.debugResetSession();
  });

  group('#9 recent searches', () {
    test('an entry that extends one saved this session replaces it; older sessions are kept', () async {
      SharedPreferences.setMockInitialValues({PrefKeys.recentSearches: ['ri', 'budget']}); // from an earlier session
      await RecentSearches.remember('risk');
      expect(await _saved(), ['risk', 'ri', 'budget'], reason: '"ri" was not saved this session');

      await RecentSearches.remember('ma');
      await RecentSearches.remember('march');
      expect(await _saved(), ['march', 'risk', 'ri', 'budget']);

      await RecentSearches.remember('  Budget ');
      expect(await _saved(), ['Budget', 'march', 'risk', 'ri'], reason: 'trimmed, same text (any case) moves to the top');
      await RecentSearches.remember('   ');
      expect((await _saved()).length, 4, reason: 'blank is never saved');
    });

    testWidgets('typing with pauses saves nothing; opening a result saves the query', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => tester.runAsync(db.close));
      Widget body(String q) => c3App(
        HomeSearchBody(
          query: q,
          recordings: const [],
          onPickRecent: (_) {},
          onOpenRecording: (_) {},
          onOpenLine: (_, _, _) {},
          onAsk: (_, _) {},
          onAskAcross: (_, _) {},
        ),
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      for (final q in ['r', 'ri', 'ris', 'risk']) {
        await tester.pumpWidget(body(q));
        await tester.pump(const Duration(milliseconds: 300)); // past the 250 ms search debounce
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(seconds: 2)); // the pause that used to save "ri"
      }
      expect(await tester.runAsync(_saved), isEmpty, reason: 'nothing is saved while typing');

      // Submitting / leaving search / opening a result all go through remember().
      await tester.runAsync(() => RecentSearches.remember('risk'));
      await tester.pumpWidget(body(''));
      await tester.pump();
      expect(find.text('risk'), findsOneWidget, reason: 'the list shows the saved search');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1)); // drift's stream-cancel timers
    });
  });

  testWidgets('#21 the sort trigger reads its value once: "Sort: Newest first"', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(c3App(
      Material(
        type: MaterialType.transparency,
        child: ListHeader(
          label: 'All recordings',
          sort: SortOrder.newest,
          onSortChanged: (_) {},
          onMore: () {},
          tagCount: 0,
          activeTags: const {},
          onTags: () {},
          onRemoveTag: (_) {},
          onClearTags: () {},
          tagsButtonKey: GlobalKey(),
        ),
      ),
    ));
    expect(find.bySemanticsLabel('Sort: Newest first'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Newest first.*Newest first')), findsNothing);
    handle.dispose();
  });
}
