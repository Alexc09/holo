// Model menu (I3 + I4):
// - a 1 dp `lineStrong` hairline under the title once the list has scrolled
//   (`.vi-rs-menu.is-scrolled .vi-rs-head`), none at rest;
// - no snap after a drag (the design snaps rows only when the menu opens):
//   a drag stops where the finger left it, and a hold for price mid-scroll
//   doesn't move the list;
// - the chat model menu sits 8 dp above the whole composer, not over it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/chat/widgets/chat_composer.dart';
import 'package:holo/features/settings/providers/custom_models_provider.dart';
import 'package:holo/features/settings/widgets/model_select.dart';

import 'support/app_harness.dart';

// A real phone: 384 x 823.47 dp, status bar 33.42 dp, nav bar 48 dp.
const double _dpr = 1080 / 384;

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 823.47 * _dpr);
  tester.view.devicePixelRatio = _dpr;
  tester.view.padding = const FakeViewPadding(top: 33.42 * _dpr, bottom: 48 * _dpr);
  addTearDown(tester.view.reset);
}

final _items = modelSelectItems(AppConstants.availableModels, estimate: (_) => 'About \$0.01 per question on this recording');

Future<void> _open(WidgetTester tester) async {
  _phone(tester);
  await tester.pumpWidget(
    testApp(
      Builder(
        builder: (context) => Align(
          alignment: Alignment.topLeft,
          child: TextButton(
            onPressed: () => showRichSelectMenu(
              context,
              anchor: const Rect.fromLTWH(16, 60, 172, 44),
              items: _items,
              value: _items.first.value,
              title: 'Chat model',
            ),
            child: const Text('model chip'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('model chip'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Finder get _list => find.byType(SingleChildScrollView).last;

ScrollPosition _pos(WidgetTester tester) =>
    tester.state<ScrollableState>(find.descendant(of: _list, matching: find.byType(Scrollable)).first).position;

/// Frames until the list stops (the menu's creatures idle, so no
/// pumpAndSettle), then the 160 ms hairline fade.
Future<void> _settle(WidgetTester tester) async {
  final pos = _pos(tester);
  for (var i = 0; i < 300 && (i < 2 || pos.isScrollingNotifier.value); i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(pos.isScrollingNotifier.value, isFalse, reason: 'the list settles');
  await tester.pump(const Duration(milliseconds: 200));
}

final _hairline = find.byWidgetPredicate((w) => w is AnimatedOpacity && w.child is ColoredBox);

final _rows = find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('RichMenuRow'));

void main() {
  setUpAll(loadAppFonts);

  testWidgets('hairline under the title: absent at rest, 1 dp lineStrong once scrolled', (tester) async {
    await _open(tester);
    final pos = _pos(tester);
    expect(pos.maxScrollExtent, greaterThan(100), reason: 'the menu scrolls inside');
    expect(pos.pixels, 0);
    expect(_hairline, findsOneWidget);
    expect(tester.widget<AnimatedOpacity>(_hairline).opacity, 0, reason: 'at rest: no hairline');

    await tester.drag(_list, const Offset(0, -120));
    await _settle(tester);
    expect(pos.pixels, greaterThan(0));
    final line = tester.widget<AnimatedOpacity>(_hairline);
    expect(line.opacity, 1, reason: 'scrolled: the hairline shows');
    expect(line.duration, const Duration(milliseconds: 160));
    final context = tester.element(_hairline);
    expect((line.child! as ColoredBox).color, context.holo.lineStrong);
    final r = tester.getRect(_hairline);
    expect(r.height, 1);
    expect(r.top, moreOrLessEquals(tester.getRect(_list).top), reason: 'right under the title, over the list');

    await tester.drag(_list, const Offset(0, 2000));
    await _settle(tester);
    expect(pos.pixels, 0);
    expect(tester.widget<AnimatedOpacity>(_hairline).opacity, 0, reason: 'back at the top: gone');
  });

  testWidgets('no snap after a drag; a hold mid-scroll doesn\'t move the list', (tester) async {
    await _open(tester);
    final pos = _pos(tester);

    // A slow drag stops where the finger left it, even with a row cut at
    // the top edge.
    final d = await tester.startGesture(tester.getCenter(_list));
    await d.moveBy(const Offset(0, -30)); // past the touch slop: the drag starts
    await tester.pump(const Duration(milliseconds: 16));
    final from = pos.pixels;
    await d.moveBy(const Offset(0, -37));
    await tester.pump(const Duration(milliseconds: 300)); // finger still: no fling
    await d.up();
    await _settle(tester);
    final dragged = pos.pixels;
    expect(dragged, closeTo(from + 37, .01), reason: 'the list is not pulled to a row edge');

    // Hold a row there for its price: the list stays put while the bubble
    // shows and after release.
    final vp = tester.getRect(_list);
    final row = _rows.evaluate().map((e) => find.byElementPredicate((x) => x == e)).firstWhere((f) {
      final r = tester.getRect(f);
      return r.top > vp.top + 60 && r.bottom < vp.bottom - 60;
    });
    final g = await tester.startGesture(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 460));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining(' · '), findsWidgets, reason: 'the bubble shows');
    expect(pos.pixels, dragged, reason: 'held: the list stays put');
    await g.up();
    await _settle(tester);
    expect(pos.pixels, dragged, reason: 'released: still put');
  });

  testWidgets('chat model menu: its bottom edge sits 8 dp above the composer', (tester) async {
    _phone(tester);
    await tester.pumpWidget(
      testApp(
        Column(
          children: [
            const Spacer(),
            ChatComposer(
              isSending: false,
              enabled: true,
              onSend: (_) {},
              onStop: () {},
              model: AppConstants.availableModels.first,
              onModelChanged: (_) {},
              transcriptChars: 4000,
            ),
          ],
        ),
        overrides: [allModelsProvider.overrideWithValue(AppConstants.availableModels)],
      ),
    );
    final composer = tester.getRect(find.byType(ChatComposer));
    await tester.tap(find.byType(ChatModelChip));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final menu = tester.getRect(find.byWidgetPredicate((w) => w.runtimeType.toString() == '_GrowFrom'));
    expect(menu.bottom, lessThanOrEqualTo(composer.top), reason: 'the menu never covers the composer');
    expect(menu.bottom, moreOrLessEquals(composer.top - 8), reason: '8 dp above it');
    expect(menu.top, greaterThanOrEqualTo(33.42 + 8 - 0.01), reason: 'inside the safe top');
  });
}
