// D29: with no folder or smart list the Home header reads ALL RECORDINGS.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/features/home/widgets/home_formatting.dart';
import 'package:holo/features/home/widgets/list_header.dart';

import 'support/app_harness.dart';

Future<void> _pump(WidgetTester tester, String label, SortOrder sort, {double width = 320, double scale = 2.0}) async {
  tester.view.physicalSize = Size(width * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(testApp(Material(
    type: MaterialType.transparency,
    child: ListHeader(
      label: label,
      sort: sort,
      onSortChanged: (_) {},
      onMore: () {},
      tagCount: 3,
      activeTags: const {},
      onTags: () {},
      onRemoveTag: (_) {},
      onClearTags: () {},
      tagsButtonKey: GlobalKey(),
    ),
  )));
  await tester.pump();
}

void main() {
  for (final sort in [SortOrder.newest, SortOrder.oldest]) {
    testWidgets('ALL RECORDINGS shows for ${sort.label}, 320 dp at 2.0x, no overflow', (tester) async {
      await _pump(tester, 'All recordings', sort);
      expect(tester.takeException(), isNull);
      expect(find.text('ALL RECORDINGS'), findsOneWidget);
      expect(find.text('RECENT'), findsNothing);
      expect(find.text(sort.label), findsOneWidget);
      expect(find.text('Tags'), findsOneWidget);
    });
  }

  testWidgets('a folder name is shown as is (uppercased)', (tester) async {
    await _pump(tester, 'Work', SortOrder.newest, width: 400, scale: 1.0);
    expect(find.text('WORK'), findsOneWidget);
    expect(find.text('ALL RECORDINGS'), findsNothing);
  });
}
