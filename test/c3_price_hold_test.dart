import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/settings/widgets/model_select.dart';

import 'support/app_harness.dart';

const _items = [
  RichSelectItem<String>(
    value: 'sol',
    label: 'GPT-6.1 Sol',
    sub: 'Balanced',
    group: 'OpenAI',
    price: RichSelectPrice.tokens(input: 2, output: 10, estimate: 'About \$0.04 for this recording'),
  ),
  RichSelectItem<String>(
    value: 'luna',
    label: 'GPT-6 Luna',
    sub: 'Fastest',
    group: 'OpenAI',
    price: RichSelectPrice.tokens(input: 0.1, output: 0.5),
  ),
  RichSelectItem<String>(value: 'plain', label: 'No price', group: 'Other'),
];

Future<void> _open(WidgetTester tester, {ValueChanged<String>? onChanged, bool reduceMotion = false}) async {
  await tester.pumpWidget(
    testApp(
      RichSelect<String>(items: _items, value: 'luna', onChanged: onChanged ?? (_) {}, title: 'Summary model'),
      reduceMotion: reduceMotion,
    ),
  );
  await tester.tap(find.byType(RichSelect<String>));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

final _bubbleHead = find.text('GPT-6.1 Sol · OpenAI');

void main() {
  group('price formatting', () {
    test('usd', () {
      expect(formatUsdRate(3), '\$3');
      expect(formatUsdRate(15.0), '\$15');
      expect(formatUsdRate(0.1), '\$0.10');
      expect(formatUsdRate(2.5), '\$2.50');
      expect(formatUsdRate(0.006), '\$0.006');
      expect(formatUsdRate(0.0035), '\$0.0035');
      expect(formatUsdRate(1.2345), '\$1.23');
      expect(formatUsdRate(double.nan), '');
    });

    test('lines and screen-reader text', () {
      const tok = RichSelectPrice.tokens(input: 3, output: 15, provider: 'AWS Bedrock', estimate: 'About \$0.04 for this recording');
      final l = richSelectPriceLines('Claude Sonnet', tok)!;
      expect(l.head, 'Claude Sonnet · AWS Bedrock');
      expect(l.rate, ['\$3 per 1M input tokens', '\$15 per 1M output tokens']);
      expect(l.estimate, 'About \$0.04 for this recording');
      expect(
        richSelectPriceText('Claude Sonnet', tok),
        '\$3 per 1M input tokens, \$15 per 1M output tokens. About \$0.04 for this recording',
      );

      const min = RichSelectPrice.perMinute(0.006, provider: 'OpenAI', estimate: 'About \$0.27 for this recording');
      final m = richSelectPriceLines('GPT-4o Transcribe', min)!;
      expect(m.rate, ['\$0.006 per minute of audio', 'About \$0.27 for this recording']);
      expect(m.estimate, '');
      expect(richSelectPriceText('GPT-4o Transcribe', min), '\$0.006 per minute of audio, About \$0.27 for this recording');

      expect(richSelectPriceLines('x', null), isNull);
      expect(richSelectPriceText('x', null), '');
      expect(richSelectPriceLines('Muse', const RichSelectPrice.perMinute(0.003))!.head, 'Muse');
    });

    test('aboutCostSentence', () {
      expect(aboutCostSentence(0.004, 'for this recording'), 'Less than \$0.01 for this recording');
      expect(aboutCostSentence(0.042, 'for this recording'), 'About \$0.04 for this recording');
      expect(aboutCostSentence(1234.5, 'per question'), 'About \$1,234.50 per question');
    });

    test('model prices come from ApiPricing', () {
      final items = modelSelectItems([
        ...AppConstants.availableModels,
        ...AppConstants.transcriptionModels,
      ], estimate: (m) => m.id == 'gpt-6-luna' ? 'About \$0.01 for this recording' : null);
      final luna = items.firstWhere((i) => i.value.id == 'gpt-6-luna').price!;
      expect((luna.input, luna.output, luna.provider, luna.estimate), (0.10, 0.50, 'OpenAI', 'About \$0.01 for this recording'));
      final muse = items.firstWhere((i) => i.value.id == AppConstants.transcriptionModelMuse).price!;
      expect((muse.perMinute, muse.provider, muse.estimate), (0.003, 'Meta', 'About \$0.18 for an hour of audio'));
      expect(richSelectPriceText('Muse', muse), '\$0.003 per minute of audio, About \$0.18 for an hour of audio');
      final sonnet = items.firstWhere((i) => i.value.id == 'global.anthropic.claude-sonnet-5-5');
      expect(richSelectPriceLines(sonnet.label, sonnet.price)!.head, 'Claude Sonnet 5.5 · Bedrock');
      expect(sonnet.price!.estimate, isNull, reason: 'Settings menus show lines 1-2 only');
      const unknown = AIModel(id: 'nobody-knows', displayName: 'Mystery', provider: 'bedrock');
      expect(modelPrice(unknown), isNull);
    });
  });

  group('hold for price', () {
    testWidgets('a 450 ms hold shows the bubble; release hides it and never picks', (tester) async {
      final picked = <String>[];
      await _open(tester, onChanged: picked.add);
      final g = await tester.startGesture(tester.getCenter(find.text('GPT-6.1 Sol')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_bubbleHead, findsNothing);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_bubbleHead, findsOneWidget);
      final fade = tester.widget<FadeTransition>(find.ancestor(of: _bubbleHead, matching: find.byType(FadeTransition)).first);
      expect(fade.opacity.value, 1, reason: 'faded in (160 ms)');
      expect(find.text('\$2 per 1M input tokens'), findsOneWidget);
      expect(find.text('About \$0.04 for this recording'), findsOneWidget);
      // Above the row.
      expect(tester.getBottomLeft(_bubbleHead).dy, lessThan(tester.getTopLeft(find.text('GPT-6.1 Sol')).dy));

      await g.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_bubbleHead, findsNothing);
      await tester.pump(const Duration(milliseconds: 500));
      expect(picked, isEmpty);
      expect(find.text('OPENAI'), findsOneWidget, reason: 'the menu stays open');

      // A plain tap still picks.
      await tester.tap(find.text('GPT-6.1 Sol'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 300));
      expect(picked, ['sol']);
    });

    testWidgets('moving more than 10 dp cancels the hold', (tester) async {
      await _open(tester);
      final g = await tester.startGesture(tester.getCenter(find.text('GPT-6.1 Sol')));
      await tester.pump(const Duration(milliseconds: 100));
      await g.moveBy(const Offset(12, 0));
      await tester.pump(const Duration(milliseconds: 600));
      expect(_bubbleHead, findsNothing);
      await g.cancel();
    });

    testWidgets('a row without a price has no hold', (tester) async {
      final picked = <String>[];
      await _open(tester, onChanged: picked.add);
      final g = await tester.startGesture(tester.getCenter(find.text('No price')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.textContaining(' · '), findsNothing);
      await g.up();
      await tester.pump(const Duration(milliseconds: 500));
      expect(picked, ['plain'], reason: 'a long press on a plain row is still a tap');
    });

    testWidgets('rows carry the price in their semantics hint', (tester) async {
      final handle = tester.ensureSemantics();
      await _open(tester);
      final sol = tester.getSemantics(find.bySemanticsLabel(RegExp(r'^GPT-6\.1 Sol, Balanced, 1 of 3$')));
      expect(sol.hint, '\$2 per 1M input tokens, \$10 per 1M output tokens. About \$0.04 for this recording');
      final plain = tester.getSemantics(find.bySemanticsLabel(RegExp(r'^No price, 3 of 3$')));
      expect(plain.hint, '');
      handle.dispose();
    });

    testWidgets('keyboard: i toggles on the active row, Esc hides it first', (tester) async {
      await _open(tester, reduceMotion: true);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp); // Luna → Sol
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.pump(); // first frame starts the fade's clock
      await tester.pump(const Duration(milliseconds: 200));
      expect(_bubbleHead, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(_bubbleHead, findsOneWidget, reason: 'reduced motion still fades out (120 ms)');
      await tester.pump(const Duration(milliseconds: 100));
      expect(_bubbleHead, findsNothing);
      expect(find.text('OPENAI'), findsOneWidget, reason: 'the first Esc only hides the bubble');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('OPENAI'), findsNothing);
    });

    testWidgets('below the row when there is no room above', (tester) async {
      await tester.pumpWidget(
        testApp(
          Align(
            alignment: Alignment.bottomCenter,
            child: RichSelect<String>(
              items: [
                ..._items,
                for (var i = 0; i < 12; i++)
                  RichSelectItem<String>(value: 'm$i', label: 'Model $i', group: 'More', price: const RichSelectPrice.perMinute(0.006)),
              ],
              value: 'luna',
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.tap(find.byType(RichSelect<String>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // The long menu opens upwards and fills the screen, so Sol (its first row) sits at the top.
      final row = find.text('GPT-6.1 Sol');
      expect(tester.getTopLeft(row).dy, lessThan(80));
      final g = await tester.startGesture(tester.getCenter(row));
      await tester.pump(const Duration(milliseconds: 460));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_bubbleHead, findsOneWidget);
      expect(tester.getTopLeft(_bubbleHead).dy, greaterThan(tester.getBottomLeft(row).dy));
      await g.up();
      await tester.pump(const Duration(milliseconds: 300));
    });
  });

  group('showRichSelectMenu', () {
    testWidgets('opens full width from an anchor and returns the pick after closing', (tester) async {
      String? result;
      var done = false;
      await tester.pumpWidget(
        testApp(
          Align(
            alignment: Alignment.topLeft,
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  final box = context.findRenderObject()! as RenderBox;
                  result = await showRichSelectMenu<String>(
                    context,
                    anchor: box.localToGlobal(Offset.zero) & box.size,
                    items: _items,
                    value: 'luna',
                    title: 'Chat model',
                  );
                  done = true;
                },
                child: const Text('Luna ▾'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Luna ▾'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Chat model'), findsOneWidget);
      final screenW = tester.view.physicalSize.width / tester.view.devicePixelRatio;
      final menu = find.ancestor(of: find.text('Chat model'), matching: find.byType(Material)).first;
      expect(tester.getSize(menu).width, screenW - 24);

      await tester.tap(find.text('GPT-6.1 Sol'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(done, isFalse, reason: 'the ✓ draws and the menu closes first');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 300));
      expect(done, isTrue);
      expect(result, 'sol');
    });

    testWidgets('dismissing returns null', (tester) async {
      String? result = 'unset';
      await tester.pumpWidget(
        testApp(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  result = await showRichSelectMenu<String>(context, anchor: const Rect.fromLTWH(20, 20, 80, 32), items: _items),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tapAt(const Offset(4, 590));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(result, isNull);
    });
  });

  group('HoldForPrice', () {
    const price = RichSelectPrice.tokens(input: 3, output: 15, provider: 'Bedrock', estimate: 'About \$0.04 for this recording');
    final head = find.text('Claude Sonnet 5.5 · Bedrock');

    Future<List<int>> pumpRow(WidgetTester tester) async {
      final taps = <int>[];
      await tester.pumpWidget(
        testApp(
          ListView(
            children: [
              const SizedBox(height: 200),
              HoldForPrice(
                name: 'Claude Sonnet 5.5',
                price: price,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => taps.add(1),
                  child: const SizedBox(height: 56, child: Text('Sonnet row')),
                ),
              ),
              const SizedBox(height: 1000),
            ],
          ),
        ),
      );
      return taps;
    }

    testWidgets('hold shows the bubble above, release hides it and the row tap never fires', (tester) async {
      final taps = await pumpRow(tester);
      final g = await tester.startGesture(tester.getCenter(find.text('Sonnet row')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(head, findsNothing);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 200));
      expect(head, findsOneWidget);
      expect(find.text('About \$0.04 for this recording'), findsOneWidget);
      expect(tester.getBottomLeft(head).dy, lessThan(tester.getTopLeft(find.text('Sonnet row')).dy));
      await g.moveBy(const Offset(0, -60)); // held: the list does not scroll
      await tester.pump();
      await g.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(head, findsNothing);
      expect(taps, isEmpty);

      await tester.tap(find.text('Sonnet row'));
      await tester.pump();
      expect(taps, [1], reason: 'a normal tap still reaches the row');
    });

    testWidgets('moving more than 10 dp cancels', (tester) async {
      await pumpRow(tester);
      final g = await tester.startGesture(tester.getCenter(find.text('Sonnet row')));
      await tester.pump(const Duration(milliseconds: 100));
      await g.moveBy(const Offset(12, 0));
      await tester.pump(const Duration(milliseconds: 600));
      expect(head, findsNothing);
      await g.up();
    });

    testWidgets('semantics hint carries the price', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpRow(tester);
      expect(
        tester.getSemantics(find.text('Sonnet row')).hint,
        '\$3 per 1M input tokens, \$15 per 1M output tokens. About \$0.04 for this recording',
      );
      handle.dispose();
    });

    testWidgets('no price: the child as is', (tester) async {
      await tester.pumpWidget(testApp(const HoldForPrice(name: 'x', price: null, child: Text('plain'))));
      expect(find.descendant(of: find.byType(HoldForPrice), matching: find.byType(RawGestureDetector)), findsNothing);
    });
  });

  group('RichSelectStyle.chip', () {
    const folders = [
      RichSelectItem<String>(value: 'd', label: 'Default', sub: 'never shown on the chip'),
      RichSelectItem<String>(value: 'w', label: 'Work'),
      RichSelectItem<String>(value: 'l', label: 'A folder with a really very extremely long name that cannot fit'),
    ];

    testWidgets('a 36 dp pill in a 44 dp target, sized to content; opens the menu and swaps on pick', (tester) async {
      final handle = tester.ensureSemantics();
      var value = 'd';
      await tester.pumpWidget(
        testApp(
          Align(
            alignment: Alignment.topLeft,
            child: StatefulBuilder(
              builder: (context, setState) => RichSelect<String>(
                items: folders,
                value: value,
                style: RichSelectStyle.chip,
                title: 'Save to folder',
                semanticLabel: 'Save to folder',
                onChanged: (v) => setState(() => value = v),
              ),
            ),
          ),
        ),
      );
      final chip = find.byType(RichSelect<String>);
      expect(tester.getSize(chip).height, 44);
      expect(tester.getSize(chip).width, lessThan(200), reason: 'sizes to its content');
      final pill = find.ancestor(of: find.text('Default'), matching: find.byType(Container)).first;
      expect(tester.getSize(pill).height, 36);
      expect(find.text('never shown on the chip'), findsNothing);
      expect(find.bySemanticsLabel('Save to folder: Default'), findsOneWidget);

      await tester.tap(chip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Save to folder'), findsOneWidget);
      await tester.tap(find.text('Work'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(value, 'w');
      expect(find.text('Work'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a long name ellipsizes inside a narrow slot', (tester) async {
      await tester.pumpWidget(
        testApp(
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 160,
              child: RichSelect<String>(items: folders, value: 'l', style: RichSelectStyle.chip, onChanged: (_) {}),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(RichSelect<String>)).width, lessThanOrEqualTo(160));
    });
  });
}
