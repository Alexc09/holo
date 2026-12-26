// Every rename window looks and works the same: a labelled field, then
// Cancel · Save, an error under an empty field, and a field whose caption a
// screen reader says once. A recording (from its page), a speaker (which
// keeps its note) and a saved voice; Home's own is in
// s1_library_edit_trays_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/home/widgets/tray_pieces.dart';

import 'screens/harness.dart';

Future<void> _run(WidgetTester tester, Future<void> Function(ScreenHarness h) body) async {
  await loadAppFonts();
  try {
    await body(await ScreenHarness.pump(tester,
        theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.transcript)));
  } finally {
    await ScreenHarness.finish(tester);
  }
}

/// The open tray: [label] over the field, Cancel · Save, [error] on an empty
/// Save, and the field named [label] for a screen reader.
Future<void> _check(WidgetTester tester, ScreenHarness h, {required String label, required String error}) async {
  final step = find.byType(TrayRenameStep);
  Finder inStep(Finder f) => find.descendant(of: step, matching: f);
  expect(step, findsOneWidget);
  expect(inStep(find.text(label)), findsOneWidget);
  expect(inStep(find.byType(TrayButton)), findsNWidgets(2));
  expect(tester.getRect(inStep(find.text('Cancel'))).right, lessThan(tester.getRect(inStep(find.text('Save'))).left));

  final semantics = tester.ensureSemantics();
  await h.settle(100);
  final field = tester.getSemantics(inStep(find.byType(EditableText)));
  expect(field.getSemanticsData().flagsCollection.isTextField, isTrue);
  expect(field.label, label, reason: 'the caption names the field');
  expect(find.semantics.byLabel(label).evaluate(), hasLength(1), reason: 'and is read once');
  semantics.dispose();

  await tester.enterText(inStep(find.byType(TextField)), ' ');
  await h.settle(200);
  await h.tap(inStep(find.text('Save')), settleMs: 400);
  expect(inStep(find.text(error)), findsOneWidget);
  expect(tester.takeException(), isNull);
  await h.tap(inStep(find.text('Cancel')), settleMs: 900);
  expect(step, findsNothing);
}

void main() {
  Future<void> openSpeaker(WidgetTester tester, ScreenHarness h) =>
      h.tap(find.bySemanticsLabel(RegExp(r'^Speaker .*\. Tap to rename')).first, settleMs: 900);

  testWidgets('a recording, from its page', (tester) async {
    await _run(tester, (h) async {
      await h.tap(find.bySemanticsLabel('More'), settleMs: 400);
      await h.tapText('Rename', settleMs: 900);
      await _check(tester, h, label: 'Title', error: 'Enter a title.');
    });
  });

  testWidgets('a speaker, with its note', (tester) async {
    await _run(tester, (h) async {
      await openSpeaker(tester, h);
      expect(find.text('Used everywhere in this recording.'), findsOneWidget);
      await _check(tester, h, label: 'Name', error: 'Enter a name.');
    });
  });

  testWidgets('a speaker at 320 dp with 200 % text: nothing cut off', (tester) async {
    await _run(tester, (h) async {
      await openSpeaker(tester, h);
      tester.view.physicalSize = Size(320 * tester.view.devicePixelRatio, 700 * tester.view.devicePixelRatio);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await h.settle(900);
      expect(tester.takeException(), isNull);
      for (final t in ['Cancel', 'Save']) {
        final r = tester.getRect(find.descendant(of: find.byType(TrayRenameStep), matching: find.text(t)));
        expect(r.left >= 0 && r.right <= 320, isTrue, reason: t);
      }
    });
  });
}
