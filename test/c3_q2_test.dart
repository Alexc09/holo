// Q2 craft-review items owned by C3: #9 recent searches keep only what the
// user meant; #19 the Tags popover ends above the Record pill; F2 the prompt
// editor's full screen is a Material route.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesper/core/config/pref_keys.dart';
import 'package:vesper/core/widgets/glass_surface.dart';
import 'package:vesper/core/widgets/prompt_editor.dart';
import 'package:vesper/features/home/widgets/home_search.dart';
import 'package:vesper/features/home/widgets/list_header.dart';

import 'c3_helpers.dart';

Future<List<String>> _saved() async => (await SharedPreferences.getInstance()).getStringList(PrefKeys.recentSearches) ?? const [];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RecentSearches.debugResetSession();
  });

  group('#9 recent searches', () {
    test('backspacing then leaving search keeps the full query, not the fragment', () async {
      await RecentSearches.remember('risk'); // opened a result
      await RecentSearches.remember('ri', used: false); // backspaced, left search
      expect(await _saved(), ['risk']);
    });

    test('leaving search with a single letter saves nothing; opening a result for it does', () async {
      await RecentSearches.remember('y', used: false);
      expect(await _saved(), isEmpty);
      await RecentSearches.remember('y');
      expect(await _saved(), ['y'], reason: 'the user opened a result for it, so they meant it');
    });

    test('within a session the rule works both ways: a shorter or longer query replaces the other', () async {
      await RecentSearches.remember('ye');
      await RecentSearches.remember('year');
      expect(await _saved(), ['year']);
      await RecentSearches.remember('yea');
      expect(await _saved(), ['yea'], reason: '"yea" is a prefix of "year", saved this session');
    });

    test('entries from an earlier session are not replaced', () async {
      SharedPreferences.setMockInitialValues({PrefKeys.recentSearches: ['risk']});
      await RecentSearches.remember('ri');
      expect(await _saved(), ['ri', 'risk']);
    });

    test('a query must sit unchanged before leaving search counts', () {
      expect(RecentSearches.settled, const Duration(milliseconds: 1500));
    });
  });

  testWidgets('#19 the Tags popover ends 8 dp above the Record dock', (tester) async {
    tester.view.physicalSize = const Size(412 * 3, 915 * 3);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(bottom: 28 * 3);
    addTearDown(tester.view.reset);
    final anchor = GlobalKey();
    const dock = 104.0; // pill + its padding + the 28 dp inset
    await tester.pumpWidget(
      c3App(
        Builder(
          builder: (context) => Column(
            children: [
              const SizedBox(height: 300),
              TextButton(
                key: anchor,
                onPressed: () => showTagsPopover(
                  context,
                  anchor: anchor,
                  tagCounts: {for (var i = 0; i < 60; i++) 'tag $i': 60 - i},
                  selected: const {},
                  onToggle: (_) {},
                  onClear: () {},
                  dockHeight: dock,
                ),
                child: const Text('Tags'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(anchor));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final card = tester.getRect(find.ancestor(of: find.text('Filter by tag').last, matching: find.byType(GlassSurface)).first);
    expect(card.top, greaterThan(tester.getRect(find.byKey(anchor)).bottom), reason: 'still under the button');
    expect(card.bottom, lessThanOrEqualTo(915 - dock - 8 + 0.5), reason: 'clear of the Record pill');
  });

  testWidgets('F2 the full prompt editor opens as a Material route (covers the page under it)', (tester) async {
    await tester.pumpWidget(c3App(PromptEditor(value: 'Summarise.', onSaved: (_) {}, title: 'Summary prompt')));
    await tester.tap(find.bySemanticsLabel('Expand Summary prompt editor'));
    await tester.pump();
    final route = ModalRoute.of(tester.element(find.byType(TextField).last));
    expect(route, isA<MaterialPageRoute<void>>());
    await tester.pump(const Duration(seconds: 1));
  });
}
