// RichSelect opt-in search (recorder folder chip): a filter field above the
// rows once there are more than `searchThreshold` items.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/widgets/rich_select.dart';

import 'support/app_harness.dart';

void main() {
  Future<List<String>> open(WidgetTester tester, {int count = 50, String? picked}) async {
    tester.view.physicalSize = const Size(412 * 3, 915 * 3);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(top: 52 * 3, bottom: 28 * 3);
    addTearDown(tester.view.reset);
    final changes = <String>[];
    await tester.pumpWidget(
      testApp(
        Align(
          alignment: Alignment.topLeft,
          child: RichSelect<String>(
            style: RichSelectStyle.chip,
            title: 'Save to folder',
            items: [for (var i = 0; i < count; i++) RichSelectItem(value: 'Folder $i', label: 'Folder $i')],
            value: picked ?? 'Folder 0',
            onChanged: changes.add,
            searchHint: 'Search folders',
          ),
        ),
      ),
    );
    await tester.tap(find.byType(RichSelect<String>));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return changes;
  }

  Finder menuText(String s) => find.descendant(of: find.byType(SingleChildScrollView), matching: find.text(s));
  Rect cardOf(WidgetTester tester) =>
      tester.getRect(find.ancestor(of: find.text('Save to folder').last, matching: find.byType(ClipRRect)).first);

  testWidgets('50 folders: typing filters labels case-insensitively; no match shows the empty state', (tester) async {
    await open(tester);
    expect(find.widgetWithText(TextField, 'Search folders'), findsOneWidget);
    final before = cardOf(tester);

    await tester.enterText(find.byType(TextField), 'FOLDER 4');
    await tester.pump();
    expect(menuText('Folder 4'), findsOneWidget);
    expect(menuText('Folder 41'), findsOneWidget);
    expect(menuText('Folder 3'), findsNothing);
    final rows = find.descendant(of: find.byType(SingleChildScrollView), matching: find.textContaining('Folder'));
    expect(rows, findsNWidgets(11), reason: '4 and 40–49');
    expect(cardOf(tester).height, closeTo(before.height, 0.5), reason: 'the card keeps its height while filtering');

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.text('No folders match'), findsOneWidget);
    expect(cardOf(tester).top, closeTo(before.top, 0.5), reason: 'no jump');
  });

  testWidgets('Enter / the keyboard search key picks the first match; arrows move within matches', (tester) async {
    final changes = await open(tester);
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'older 2');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(changes, ['Folder 20'], reason: 'matches are 2, 20–29; arrow-down from 2 goes to 20');
  });

  testWidgets('keyboard open: the menu stays on screen above it, under its chip', (tester) async {
    await open(tester);
    await tester.tap(find.byType(TextField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320 * 3);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final card = cardOf(tester);
    final chip = tester.getRect(find.byType(RichSelect<String>));
    expect(card.bottom, lessThanOrEqualTo(915 - 320 - 16 + 0.5), reason: 'clear of the keyboard');
    expect(card.top, greaterThanOrEqualTo(chip.bottom), reason: 'still under the chip, not over it');
    expect(tester.getRect(find.byType(TextField)).bottom, lessThan(915 - 320), reason: 'the field stays visible');
  });

  testWidgets('8 items or fewer: no search field', (tester) async {
    await open(tester, count: 8);
    expect(find.byType(TextField), findsNothing);
  });
}
