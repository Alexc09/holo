// Hold for price on a menu scrolled to its bottom: the
// chat model menu opens above the chip and scrolls inside; with the list at
// its end, holding "Claude Haiku 5.5" made the list jump 56 dp the moment
// the bubble showed. The menu placement laid the card out at full height
// first (718 dp, a 56 dp taller list) and then at the room above the chip
// (662 dp); the taller pass shrank the scroll range and the physics clamped
// the offset to it, silently, so the list stayed 56 dp up.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/settings/widgets/model_select.dart';

import 'support/app_harness.dart';

// A real phone: 384 x 823.47 dp, status bar 33.42 dp, nav bar 48 dp.
const double _dpr = 1080 / 384;
const double _top = 33.42, _bottom = 48;
// The chat model chip, global (HOLDDBG place field=...).
const Rect _chip = Rect.fromLTRB(16, 711.47, 188.10, 755.47);

void main() {
  setUpAll(loadAppFonts);

  testWidgets('holding a row with the list at its bottom: no jump when the bubble shows', (tester) async {
    tester.view.physicalSize = const Size(1080, 823.47 * _dpr);
    tester.view.devicePixelRatio = _dpr;
    tester.view.padding = const FakeViewPadding(top: _top * _dpr, bottom: _bottom * _dpr);
    addTearDown(tester.view.reset);

    final items = modelSelectItems(AppConstants.availableModels, estimate: (_) => 'About \$0.01 per question on this recording');
    final haiku = items.firstWhere((i) => i.label == 'Claude Haiku 5.5');
    await tester.pumpWidget(
      testApp(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showRichSelectMenu(context, anchor: _chip, items: items, value: items.first.value, title: 'Chat model'),
            child: const Text('model chip'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('model chip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final scrollable = find.descendant(of: find.byType(SingleChildScrollView), matching: find.byType(Scrollable)).first;
    final pos = tester.state<ScrollableState>(scrollable).position;
    expect(pos.maxScrollExtent, greaterThan(100), reason: 'the menu scrolls inside');
    pos.jumpTo(pos.maxScrollExtent);
    await tester.pump();
    final end = pos.pixels;

    // Haiku is listed under more than one provider: hold the one in view.
    final view = tester.getRect(find.byType(SingleChildScrollView).first);
    final row = find.text(haiku.label).evaluate().map((e) => find.byElementPredicate((x) => x == e)).firstWhere(
      (f) => view.contains(tester.getCenter(f)),
    );
    final rowTop = tester.getTopLeft(row).dy;
    // A still finger (1.6 dp of drift over the whole hold).
    final g = await tester.startGesture(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 460));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('${haiku.label} · '), findsOneWidget, reason: 'the bubble shows');
    expect(pos.pixels, end, reason: 'held: the list stays at its end');
    expect(tester.getTopLeft(row).dy, moreOrLessEquals(rowTop, epsilon: 0.5), reason: 'the held row stays under the finger');

    await g.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(pos.pixels, end, reason: 'released: still at its end');
  });
}
