// Chat suggestion chips: the label is centred in the pill (it sat at the
// pill's top: a bare Text in a min-height box). Hold for price: a held row
// never scrolls the menu, even when the finger drifts after the bubble shows.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/holo_theme_ext.dart' show HoloSpace;
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/chat/widgets/chat_empty_state.dart';
import 'package:holo/features/settings/widgets/model_select.dart';

import 'support/app_harness.dart';

const double _dpr = 3;

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(412 * _dpr, 915 * _dpr);
  tester.view.devicePixelRatio = _dpr;
  addTearDown(tester.view.reset);
}

Widget _scaled(double scale, Widget child) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child,
  ),
);

/// The top of the ink in [area] (dp, global like [area]), to a fraction of
/// a pixel: per column, the anti-aliased coverage of the rows above the first
/// solid pixel is added up, so a half-covered edge row counts half. Null when
/// [area] holds no ink.
double? _inkTop(ByteData px, int width, Rect area, Color ink, Color paper) {
  double coverage(int x, int y) {
    final o = (y * width + x) * 4;
    var c = 0.0;
    for (final (i, a, b) in [(0, ink.r, paper.r), (1, ink.g, paper.g), (2, ink.b, paper.b)]) {
      if ((a - b).abs() < 0.2) continue;
      c = c > 0 ? (c + (px.getUint8(o + i) / 255 - b) / (a - b)) / 2 : (px.getUint8(o + i) / 255 - b) / (a - b);
    }
    return c.clamp(0.0, 1.0);
  }

  final x0 = (area.left * _dpr).floor(), x1 = (area.right * _dpr).ceil();
  final y0 = (area.top * _dpr).floor(), y1 = (area.bottom * _dpr).ceil();
  double? best;
  for (var x = x0; x < x1; x++) {
    var edge = y0.toDouble();
    var solid = false;
    for (var y = y0; y < y1; y++) {
      final c = coverage(x, y);
      if (c >= 0.9) {
        edge += 1 - c;
        solid = true;
        break;
      }
      edge += 1 - c;
    }
    if (solid && (best == null || edge < best)) best = edge;
  }
  return best == null ? null : best / _dpr;
}

void main() {
  setUpAll(loadAppFonts);

  group('chat suggestion chips', () {
    for (final scale in [1.0, 2.0]) {
      testWidgets('the label is centred in the pill at ${scale}x', (tester) async {
        _phone(tester);
        final suggestions = chatSuggestions(firstSpeaker: 'Speaker A');
        final shot = GlobalKey();
        await tester.pumpWidget(
          testApp(
            _scaled(
              scale,
              SingleChildScrollView(
                child: RepaintBoundary(
                  key: shot,
                  child: ColoredBox(
                    color: Colors.white,
                    child: ChatEmptyState(title: 'Standup', hasSummary: true, suggestions: suggestions, onPick: (_) {}),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(shot));
        final image = (await tester.runAsync(() => boundary.toImage(pixelRatio: _dpr)))!;
        final px = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
        final origin = boundary.localToGlobal(Offset.zero);

        for (final q in suggestions) {
          final text = find.text(q);
          final pill = find.ancestor(of: text, matching: find.byType(Container)).first;
          final pillRect = tester.getRect(pill).shift(-origin);
          // Same height as the design: 44 dp at 1x (the touch target).
          if (scale == 1) expect(pillRect.height, HoloSpace.touchTargetMin, reason: q);

          final para = tester.renderObject<RenderParagraph>(text);
          final paraRect = tester.getRect(text).shift(-origin);
          final style = (para.text as TextSpan).style!;
          final tp = TextPainter(text: para.text, textScaler: para.textScaler, textDirection: TextDirection.ltr)
            ..layout(maxWidth: para.size.width);
          final lines = tp.computeLineMetrics();
          final baseline = paraRect.top + lines.last.baseline;
          tp.dispose();

          final ink = style.color!;
          double inkTop(double left, double right) =>
              _inkTop(px, image.width, Rect.fromLTRB(left, paraRect.top, right, baseline), ink, Colors.white)!;
          final bottom = pillRect.bottom - baseline;

          // The painted glyph box, from the ink: the top of the label's first
          // capital (cap height) to the last line's baseline (descenders hang
          // below it). Its gaps to the pill match within 1 dp.
          final cap = para.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 1)).first;
          final capTop = inkTop(paraRect.left + cap.left, paraRect.left + cap.right) - pillRect.top;
          expect((capTop - bottom).abs(), lessThanOrEqualTo(1), reason: '"$q" at ${scale}x: cap top gap $capTop, baseline gap $bottom');

          // The whole label's ink: Inter's ascenders (l, f, h) rise ~0.03 em
          // above the capitals, so it may sit up to 0.75 dp per 1x high.
          final top = inkTop(paraRect.left, paraRect.right) - pillRect.top;
          expect((top - bottom).abs(), lessThanOrEqualTo(0.75 * scale), reason: '"$q" at ${scale}x: ink top gap $top, baseline gap $bottom');
        }
        image.dispose();
      });
    }
  });

  group('hold for price never scrolls the menu', () {
    final items = modelSelectItems(AppConstants.availableModels, estimate: (_) => 'About \$0.01 per question on this recording');
    final haiku = items.firstWhere((i) => i.label == 'Claude Haiku 5.5');
    final firstRow = items.first;

    // The chat composer's model chip: the menu opens above a chip at the
    // bottom of the screen and scrolls inside.
    Future<ScrollPosition> openChatMenu(WidgetTester tester, {required List<Object?> result}) async {
      _phone(tester);
      await tester.pumpWidget(
        testApp(
          Align(
            alignment: Alignment.bottomLeft,
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  final box = context.findRenderObject()! as RenderBox;
                  result.add(
                    await showRichSelectMenu(
                      context,
                      anchor: box.localToGlobal(Offset.zero) & box.size,
                      items: items,
                      value: firstRow.value,
                      title: 'Chat model',
                    ),
                  );
                },
                child: const Text('model chip'),
              ),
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
      return pos;
    }

    Finder bubbleOf(RichSelectItem<dynamic> it) => find.textContaining('${it.label} · ');

    /// Holds [row] until the bubble shows, then lets the finger drift up
    /// 30 dp in small steps (past any touch slop), as a real hold does.
    Future<TestGesture> holdAndDrift(WidgetTester tester, Finder row) async {
      final g = await tester.startGesture(tester.getCenter(row));
      await tester.pump(const Duration(milliseconds: 460));
      await tester.pump(const Duration(milliseconds: 200));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(0, -3));
        await tester.pump(const Duration(milliseconds: 16));
      }
      return g;
    }

    testWidgets('a lower row of a scrolled menu: the list stays put while held and after release', (tester) async {
      final result = <Object?>[];
      final pos = await openChatMenu(tester, result: result);
      pos.jumpTo(80);
      await tester.pump();
      final row = find.text(haiku.label).first;
      final before = pos.pixels;
      final rowTop = tester.getTopLeft(row).dy;

      final g = await holdAndDrift(tester, row);
      expect(bubbleOf(haiku), findsOneWidget, reason: 'the bubble shows and stays');
      expect(tester.getBottomLeft(bubbleOf(haiku)).dy, lessThan(rowTop), reason: 'above the held row');
      expect(pos.pixels, before, reason: 'held: no scroll');
      expect(tester.getTopLeft(row).dy, moreOrLessEquals(rowTop, epsilon: 0.5), reason: 'only the press dip');

      await g.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(pos.pixels, before, reason: 'released: no scroll, no fling');
      expect(bubbleOf(haiku), findsNothing);
      expect(find.text('Chat model'), findsOneWidget, reason: 'a hold never picks');
      expect(result, isEmpty);

      // Still a normal menu: a drag scrolls it and a tap picks.
      await tester.drag(find.text(haiku.label).first, const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 400));
      expect(pos.pixels, greaterThan(before));
      await tester.tap(find.text(haiku.label).first);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 400));
      expect(result, [haiku.value]);
    });

    testWidgets('the top row with no room above: the bubble flips below and the list does not scroll', (tester) async {
      final pos = await openChatMenu(tester, result: []);
      expect(pos.pixels, 0);
      final row = find.text(firstRow.label).first;
      final rowBottom = tester.getBottomLeft(row).dy;

      final g = await holdAndDrift(tester, row);
      expect(bubbleOf(firstRow), findsOneWidget);
      expect(tester.getTopLeft(bubbleOf(firstRow)).dy, greaterThan(rowBottom), reason: 'below the held row');
      expect(pos.pixels, 0, reason: 'held: no scroll');
      await g.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(pos.pixels, 0);
      expect(find.text('Chat model'), findsOneWidget);
    });

    testWidgets('HoldForPrice rows (Summarize tray) keep their list still too', (tester) async {
      _phone(tester);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        testApp(
          ListView(
            controller: scroll,
            children: [
              const SizedBox(height: 200),
              HoldForPrice(
                name: haiku.label,
                price: haiku.price,
                child: const SizedBox(height: 56, child: Text('Haiku row')),
              ),
              const SizedBox(height: 1500),
            ],
          ),
        ),
      );
      scroll.jumpTo(40);
      await tester.pump();
      final g = await holdAndDrift(tester, find.text('Haiku row'));
      expect(find.textContaining('Claude Haiku 5.5 · '), findsOneWidget);
      expect(scroll.offset, 40);
      await g.up();
      await tester.pump(const Duration(milliseconds: 400));
      expect(scroll.offset, 40);
    });
  });
}
