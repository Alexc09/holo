import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/core/widgets/quiet_tabs.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/core/widgets/segmented_control.dart';

import 'support/app_harness.dart';

/// Fix round 1.
void main() {
  group('RichSelect', () {
    const sorts = [
      RichSelectItem<String>(value: 'new', label: 'Newest first', icon: HoloIcons.sort),
      RichSelectItem<String>(value: 'old', label: 'Oldest first', icon: HoloIcons.sort),
    ];

    Future<void> pumpChip(WidgetTester tester, RichSelectStyle style) => tester.pumpWidget(
      testApp(
        Align(
          alignment: Alignment.topLeft,
          child: RichSelect<String>(items: sorts, value: 'new', style: style, title: 'Sort recordings', onChanged: (_) {}),
        ),
      ),
    );

    BoxDecoration pillOf(WidgetTester tester) {
      final c = tester.widget<AnimatedContainer>(
        find.descendant(of: find.byType(RichSelect<String>), matching: find.byType(AnimatedContainer)).first,
      );
      return c.decoration! as BoxDecoration;
    }

    BoxDecoration ringOf(WidgetTester tester) {
      final c = tester.widget<AnimatedContainer>(
        find.descendant(of: find.byType(RichSelect<String>), matching: find.byType(AnimatedContainer)).first,
      );
      return c.foregroundDecoration! as BoxDecoration;
    }

    testWidgets('textChip: 44 dp, no fill, 12/500 textSubtle, ring only while open', (tester) async {
      await pumpChip(tester, RichSelectStyle.textChip);
      final ctx = tester.element(find.byType(RichSelect<String>));
      final h = ctx.holo;
      expect(tester.getSize(find.byType(RichSelect<String>)).height, 44);
      expect(pillOf(tester).color!.a, 0);
      final label = tester.widget<Text>(find.text('Newest first'));
      expect(label.style!.fontSize, 12);
      expect(label.style!.fontWeight, FontWeight.w500);
      expect(label.style!.color, h.textSubtle);
      expect((ringOf(tester).border! as Border).top.color.a, 0);

      await tester.tap(find.byType(RichSelect<String>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final ring = (ringOf(tester).border! as Border).top;
      expect(ring.color, h.accentText);
      expect(ring.width, 1.5);
    });

    testWidgets('chip keeps its surface pill; icon items: bare glyph on the chip, 36×36 tile in the menu', (tester) async {
      await pumpChip(tester, RichSelectStyle.chip);
      final ctx = tester.element(find.byType(RichSelect<String>));
      final h = ctx.holo;
      expect(pillOf(tester).color, h.surface);
      // Chip: a bare glyph, no tile.
      expect(find.descendant(of: find.byType(RichSelect<String>), matching: find.byType(HoloIcon)), findsNWidgets(2)); // glyph + chevron
      await tester.tap(find.byType(RichSelect<String>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final tiles = find.byWidgetPredicate(
        (w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).color == h.accentSoft,
      );
      expect(tiles, findsNWidgets(2));
      expect(tester.getSize(tiles.first), const Size(36, 36));
      // Menu header / row label weights.
      expect(tester.widget<Text>(find.text('Oldest first')).style!.fontWeight, FontWeight.w500);
    });

    testWidgets('input: the .select form look (48 dp, background, lineStrong, r12, 16/400 label); focus border while open', (tester) async {
      await tester.pumpWidget(
        testApp(
          RichSelect<String>(
            items: const [
              RichSelectItem(value: 'us-east-1', label: 'us-east-1'),
              RichSelectItem(value: 'eu-west-1', label: 'eu-west-1'),
            ],
            value: 'us-east-1',
            style: RichSelectStyle.input,
            title: 'AWS Bedrock region',
            onChanged: (_) {},
          ),
        ),
      );
      final h = tester.element(find.byType(RichSelect<String>)).holo;
      expect(tester.getSize(find.byType(RichSelect<String>)).height, 48);
      final deco = pillOf(tester);
      expect(deco.color, h.background);
      expect(deco.borderRadius, BorderRadius.circular(12));
      expect((deco.border! as Border).top, BorderSide(color: h.lineStrong));
      final label = tester.widget<Text>(find.text('us-east-1'));
      expect(label.style!.fontSize, 16);
      expect(label.style!.fontWeight, FontWeight.w400);
      expect(tester.getTopLeft(find.text('us-east-1')).dx - tester.getTopLeft(find.byType(RichSelect<String>)).dx, 17, reason: '1 dp border + 16 dp padding (CSS too)');
      await tester.tap(find.byType(RichSelect<String>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect((pillOf(tester).border! as Border).top, BorderSide(color: h.focus, width: 2));
    });

    testWidgets('a held row is tinted while its price bubble shows', (tester) async {
      await tester.pumpWidget(
        testApp(
          RichSelect<String>(
            items: const [
              RichSelectItem(value: 'a', label: 'Alpha', price: RichSelectPrice.tokens(input: 1, output: 2)),
              RichSelectItem(value: 'b', label: 'Beta'),
            ],
            value: 'b',
            onChanged: (_) {},
          ),
        ),
      );
      await tester.tap(find.byType(RichSelect<String>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      Color rowBg() =>
          (tester
                      .widget<AnimatedContainer>(find.ancestor(of: find.text('Alpha'), matching: find.byType(AnimatedContainer)).first)
                      .decoration!
                  as BoxDecoration)
              .color!;
      expect(rowBg().a, 0);
      final g = await tester.startGesture(tester.getCenter(find.text('Alpha')));
      await tester.pump(const Duration(milliseconds: 460));
      await tester.pump(const Duration(milliseconds: 200));
      expect(rowBg().a, closeTo(0.07, 0.01));
      await g.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(rowBg().a, 0);
    });
  });

  testWidgets('HoldForPrice.builder: held is true only while the bubble shows; tint helper matches menu rows', (tester) async {
    final states = <bool>[];
    late BuildContext ctx;
    await tester.pumpWidget(
      testApp(
        HoldForPrice.builder(
          name: 'Llama 5 Maverick',
          price: const RichSelectPrice.tokens(input: 0.2, output: 0.6, provider: 'OpenRouter'),
          builder: (context, held) {
            ctx = context;
            states.add(held);
            return ColoredBox(
              color: holdForPriceTint(context, held),
              child: const SizedBox(height: 56, child: Text('Maverick row')),
            );
          },
        ),
      ),
    );
    Color tint() => tester.widget<ColoredBox>(find.ancestor(of: find.text('Maverick row'), matching: find.byType(ColoredBox)).first).color;
    expect(states.last, isFalse);
    expect(tint().a, 0);
    final g = await tester.startGesture(tester.getCenter(find.text('Maverick row')));
    await tester.pump(const Duration(milliseconds: 460));
    await tester.pump(const Duration(milliseconds: 200));
    expect(states.last, isTrue);
    expect(tint(), ctx.holo.text.withValues(alpha: 0.07));
    expect(find.text('Llama 5 Maverick · OpenRouter'), findsOneWidget);
    await g.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(states.last, isFalse);
    expect(tint().a, 0);
  });

  group('SegmentedControl', () {
    const segs = [Segment(value: 'p', label: 'By provider'), Segment(value: 't', label: 'By task')];

    testWidgets('default: 52 dp, content width, surface track without border', (tester) async {
      await tester.pumpWidget(
        testApp(
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SegmentedControl<String>(segments: segs, value: 'p', onChanged: (_) {}),
          ),
        ),
      );
      final box = tester.getRect(find.byType(SegmentedControl<String>));
      expect(box.height, 52);
      expect(box.width, lessThan(400), reason: 'sizes to its labels (Ahem: 326)');
      expect(box.left, 16, reason: 'Align(centerStart) now places it at the start');
      final track =
          tester
                  .widget<DecoratedBox>(
                    find.descendant(of: find.byType(SegmentedControl<String>), matching: find.byType(DecoratedBox)).first,
                  )
                  .decoration
              as BoxDecoration;
      final h = tester.element(find.byType(SegmentedControl<String>)).holo;
      expect(track.color, h.surface);
      expect(track.border, isNull);
    });

    testWidgets('expand + accentRing: full width, equal options, accent ring and text on the selected one', (tester) async {
      String v = 'p';
      await tester.pumpWidget(
        testApp(
          StatefulBuilder(
            builder: (context, setState) => SegmentedControl<String>(
              segments: segs,
              value: v,
              expand: true,
              style: SegmentedStyle.accentRing,
              onChanged: (x) => setState(() => v = x),
            ),
          ),
        ),
      );
      final h = tester.element(find.byType(SegmentedControl<String>)).holo;
      final screenW = tester.view.physicalSize.width / tester.view.devicePixelRatio;
      expect(tester.getSize(find.byType(SegmentedControl<String>)).width, screenW - 32);
      final a = tester.getSize(find.ancestor(of: find.text('By provider'), matching: find.byType(AnimatedContainer)).first);
      final b = tester.getSize(find.ancestor(of: find.text('By task'), matching: find.byType(AnimatedContainer)).first);
      expect(a.width, b.width);
      final sel = tester.widget<AnimatedContainer>(
        find.ancestor(of: find.text('By provider'), matching: find.byType(AnimatedContainer)).first,
      );
      expect(((sel.foregroundDecoration! as BoxDecoration).border! as Border).top.color, h.accentText);
      await tester.tap(find.text('By task'));
      await tester.pumpAndSettle();
      expect(v, 't');
      final text = tester.widget<AnimatedDefaultTextStyle>(
        find.ancestor(of: find.text('By task'), matching: find.byType(AnimatedDefaultTextStyle)).first,
      );
      expect(text.style.color, h.accentText);
      expect(text.style.fontWeight, FontWeight.w600);
    });
  });

  testWidgets('QuietTabs: left-aligned, content-width tabs', (tester) async {
    final tabs = TabController(length: 3, vsync: const TestVSync());
    await tester.pumpWidget(testApp(QuietTabs(controller: tabs, labels: const ['Summary', 'Transcript', 'Chat'])));
    final s = tester.getRect(find.text('Summary'));
    final c = tester.getRect(find.text('Chat'));
    // testApp pads 16; the bar 12; the tab 12 → label at 40.
    expect(s.left, 40);
    expect(c.right, lessThan(500), reason: 'not spread across the 800 dp test screen (Ahem: 425)');
    final t = tester.getRect(find.text('Transcript'));
    expect(t.left - s.right, 12 + 2 + 12, reason: 'tab padding + 2 dp gap + tab padding');
    tabs.dispose();
  });

  group('menu placement (round 2)', () {
    Future<void> openMenu(WidgetTester tester, int count, {int selected = 0, bool groups = false, double above = 380}) async {
      tester.view.physicalSize = const Size(412 * 3, 915 * 3);
      tester.view.devicePixelRatio = 3;
      tester.view.padding = const FakeViewPadding(top: 52 * 3, bottom: 28 * 3);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        testApp(
          Column(
            children: [
              SizedBox(height: above),
              RichSelect<int>(
                title: 'Summaries model',
                items: [
                  for (var i = 0; i < count; i++)
                    RichSelectItem(value: i, label: 'Model $i', sub: 'Balanced', group: groups ? (i < count ~/ 2 ? 'OpenRouter' : 'Bedrock') : null),
                ],
                value: selected,
                onChanged: (_) {},
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.byType(RichSelect<int>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Rect cardOf(WidgetTester tester) =>
        tester.getRect(find.ancestor(of: find.text('Summaries model').last, matching: find.byType(ClipRRect)).first);
    ScrollPosition posOf(WidgetTester tester) =>
        tester.state<ScrollableState>(find.descendant(of: find.byType(SingleChildScrollView), matching: find.byType(Scrollable)).first).position;

    testWidgets('fits below: opens under the field', (tester) async {
      await openMenu(tester, 3);
      final field = tester.getRect(find.byType(RichSelect<int>));
      expect(cardOf(tester).top, closeTo(field.bottom + 8, 0.5));
    });

    testWidgets('fits neither side: pinned 8 dp under the safe top at full height, no pre-scroll', (tester) async {
      await openMenu(tester, 9, selected: 7, groups: true);
      final card = cardOf(tester);
      expect(card.top, closeTo(52 + 8, 0.5));
      expect(posOf(tester).maxScrollExtent, 0, reason: 'full height, not squeezed');
      expect(posOf(tester).pixels, 0);
      expect(find.text('OPENROUTER'), findsOneWidget);
      // `.vi-rs-group` 11 px all-small-caps → 7.5 px caps, 0.88 tracking, 16.5 line box.
      final hdr = tester.widget<Text>(find.text('OPENROUTER')).style!;
      expect([hdr.fontSize, hdr.letterSpacing, hdr.fontWeight], [7.5, 0.88, FontWeight.w600]);
      expect(tester.getSize(find.text('OPENROUTER')).height, closeTo(16.5, 0.6));
    });

    testWidgets('trigger near the bottom (chat chip): opens above it, ends 8 dp above it and scrolls', (tester) async {
      await openMenu(tester, 30, selected: 18, above: 700);
      final field = tester.getRect(find.byType(RichSelect<int>));
      final card = cardOf(tester);
      expect(card.bottom, closeTo(field.top - 8, 0.5), reason: 'never covers its trigger');
      expect(card.top, closeTo(52 + 8, 0.5));
      expect(posOf(tester).maxScrollExtent, greaterThan(0));
    });

    testWidgets('taller than the screen: scrolls to the selected row with no row cut under the title', (tester) async {
      await openMenu(tester, 30, selected: 18);
      final pos = posOf(tester);
      expect(pos.maxScrollExtent, greaterThan(0));
      expect(pos.pixels, greaterThan(0));
      final viewport = tester.getRect(find.byType(SingleChildScrollView).first);
      Finder inMenu(String t) => find.descendant(of: find.byType(SingleChildScrollView), matching: find.text(t));
      expect(viewport.contains(tester.getCenter(inMenu('Model 18'))), isTrue);
      for (var i = 0; i < 30; i++) {
        final f = find.ancestor(of: inMenu('Model $i'), matching: find.byType(AnimatedContainer));
        if (f.evaluate().isEmpty) continue;
        final r = tester.getRect(f.first);
        expect(r.top < viewport.top - 0.5 && r.bottom > viewport.top + 0.5, isFalse, reason: 'Model $i is cut by the list top');
      }
    });
  });
}
