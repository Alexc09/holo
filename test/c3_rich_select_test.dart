import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/core/widgets/creature.dart';
import 'package:holo/features/settings/providers/custom_models_provider.dart';
import 'package:holo/features/settings/widgets/model_select.dart';

import 'support/app_harness.dart';

const _custom = AIModel(id: 'arn:aws:bedrock:custom-claude-3-5-sonnet', displayName: 'Claude 3.5 Sonnet (mine)', provider: 'bedrock');
const _blobby = AIModel(id: 'my-llama-70b', displayName: 'Llama 70B', provider: 'bedrock');

void main() {
  group('model metadata', () {
    test('creatureFor delegates to D3 (built-ins explicit, custom by name)', () {
      expect(creatureFor(AppConstants.availableModels.firstWhere((m) => m.id == 'gpt-6-luna')), ModelCreature.hummingbird);
      expect(creatureFor(AppConstants.availableModels.firstWhere((m) => m.id == 'gpt-6.3-astra')), ModelCreature.dragon);
      expect(creatureFor(_custom), ModelCreature.fox, reason: 'D-S14: custom models by name pattern');
      expect(creatureFor(_blobby), ModelCreature.blob);
      expect(creatureFor(AppConstants.transcriptionModels.first), ModelCreature.parrot);
    });

    test('items: grouped in kModelGroups order (OpenAI · Anthropic · Gemini · …), cost on the right', () {
      final items = modelSelectItems([_custom, ...AppConstants.transcriptionModels, ...AppConstants.availableModels]);
      final groups = <String>[];
      for (final i in items) {
        if (groups.isEmpty || groups.last != i.group) groups.add(i.group!);
      }
      expect(groups, kModelGroups, reason: 'built-ins + a custom model fill every group, in order');
      final custom = items.last;
      expect(custom.value, _custom);
      expect(custom.sub, 'Your Bedrock model');
      final luna = items.firstWhere((i) => i.value.id == 'gpt-6-luna');
      expect(luna.sub, 'Fastest · great for tags');
      expect(luna.meta, isNotNull);
      expect(luna.meta, endsWith('/hr'));
    });

    test('matchModel compares by id and blanks a missing model', () {
      final list = [...AppConstants.availableModels];
      const sameId = AIModel(id: 'gpt-6-luna', displayName: 'stale name', provider: 'openai');
      expect(matchModel(list, sameId)!.displayName, 'GPT-6 Luna');
      expect(matchModel(list, _custom), isNull);
      expect(matchModel(list, null), isNull);
    });
  });

  group('ModelSelect', () {
    testWidgets('reads allModelsProvider; a deleted custom model shows blank', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(testApp(
        const ModelSelect(value: _custom, onChanged: null, semanticLabel: 'Summary model'),
        overrides: [allModelsProvider.overrideWithValue(AppConstants.availableModels)],
      ));
      expect(find.text('Choose a model'), findsOneWidget);
      expect(find.text('Claude 3.5 Sonnet (mine)'), findsNothing);
      expect(find.bySemanticsLabel('Summary model: Choose a model'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('open → rows announce n of N → pick → onChanged after close', (tester) async {
      final handle = tester.ensureSemantics();
      AIModel? picked;
      var value = AppConstants.availableModels.firstWhere((m) => m.id == 'gpt-6-luna');
      await tester.pumpWidget(testApp(
        StatefulBuilder(
          builder: (context, setState) => ModelSelect(
            value: value,
            title: 'Summary model',
            onChanged: (m) => setState(() {
              picked = m;
              value = m;
            }),
          ),
        ),
        overrides: [allModelsProvider.overrideWithValue([...AppConstants.availableModels, _custom])],
      ));
      expect(find.text('GPT-6 Luna'), findsOneWidget);

      await tester.tap(find.byType(ModelSelect));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // open (220 ms); creatures idle, so no pumpAndSettle
      expect(find.text('OPENAI'), findsOneWidget);
      expect(find.text('CUSTOM MODELS'), findsOneWidget);

      final n = AppConstants.availableModels.length + 1; // + the custom model
      final luna = tester.getSemantics(find.bySemanticsLabel(RegExp(r'^GPT-6 Luna, Fastest')));
      final lunaAt = AppConstants.availableModels.indexWhere((m) => m.id == 'gpt-6-luna') + 1;
      expect(luna.label, endsWith('$lunaAt of $n'));
      expect(luna.getSemanticsData().flagsCollection.isSelected.toBoolOrNull(), isTrue);
      expect(find.bySemanticsLabel(RegExp('^Claude 3\\.5 Sonnet \\(mine\\), Your Bedrock model.*$n of $n\$')), findsOneWidget);

      await tester.tap(find.text('GPT-6.2 Sol'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(picked, isNull, reason: 'the ✓ draws, then the menu closes, then onChanged');
      await tester.pump(const Duration(milliseconds: 200)); // 190 ms pick delay
      await tester.pump(const Duration(milliseconds: 300)); // close (160 ms)
      expect(picked?.id, 'gpt-6.2-sol');
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('OPENAI'), findsNothing);
      expect(find.text('GPT-6.2 Sol'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('tapping outside closes without a change', (tester) async {
      AIModel? picked;
      await tester.pumpWidget(testApp(
        ModelSelect(value: AppConstants.availableModels.first, onChanged: (m) => picked = m),
        overrides: [allModelsProvider.overrideWithValue(AppConstants.availableModels)],
        reduceMotion: true,
      ));
      await tester.tap(find.byType(ModelSelect));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('OPENAI'), findsOneWidget);
      await tester.tapAt(const Offset(4, 4));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('OPENAI'), findsNothing);
      expect(picked, isNull);
    });
  });

  group('Creature', () {
    test('layered.svg splits into stacked layers; dark recolour maps every colour', () {
      String read(String p) => File(p).readAsStringSync();
      for (final kind in ModelCreature.values.where((k) => k != ModelCreature.blob)) {
        final dir = 'assets/creatures/${kind.assetName}';
        final layered = read('$dir/layered.svg');
        expect(debugCreatureLayerCount(kind, layered), greaterThan(0), reason: kind.name);
        final dark = debugRecolorCreature(layered, read('$dir/full.svg'), read('$dir/full-dark.svg'));
        final darkColours = RegExp(r'#[0-9A-Fa-f]{6,8}').allMatches(read('$dir/full-dark.svg')).map((m) => m[0]!.toUpperCase()).toSet();
        for (final m in RegExp(r'#[0-9A-Fa-f]{6,8}').allMatches(dark)) {
          expect(darkColours, contains(m[0]!.toUpperCase()), reason: '${kind.name} colour ${m[0]}');
        }
      }
      // The hummingbird: background, tail run, back wing, body run, front wing, cheek, eyes.
      expect(debugCreatureLayerCount(ModelCreature.hummingbird, read('assets/creatures/hummingbird/layered.svg')), 7);
    });

    testWidgets('still / idle / hop render; static art by theme brightness', (tester) async {
      for (final motion in CreatureMotion.values) {
        await tester.pumpWidget(testApp(Row(children: [
          for (final k in ModelCreature.values) Creature(kind: k, size: 36, motion: motion),
        ])));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull);
        // Idle = the layered art (the custom-model badge never idles, so 6 of 7 animate).
        expect(find.byType(Flow), motion == CreatureMotion.idle ? findsNWidgets(6) : findsNothing);
      }
      expect(Creature.assetFor(ModelCreature.fox, dark: true), 'assets/creatures/fox/full-dark.svg');
      expect(Creature.assetFor(ModelCreature.fox, dark: false), 'assets/creatures/fox/full.svg');
    });

    testWidgets('custom / unknown models: a neutral chip badge, same size, never idles', (tester) async {
      expect(Directory('assets/creatures/blob').existsSync(), isFalse, reason: 'blob art deleted');
      for (final theme in [HoloThemeId.pastel, HoloThemeId.midnight]) {
        await tester.pumpWidget(testApp(theme: theme, Row(children: [
          Creature(kind: ModelCreature.blob, size: 36, motion: CreatureMotion.idle),
          Creature.model(_blobby, size: 18),
        ])));
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull);
        final h = tester.element(find.byType(Row)).holo;
        expect(find.byWidgetPredicate((w) => w is SvgPicture && '${w.bytesLoader}'.contains('creatures')), findsNothing, reason: 'no creature art');
        expect(find.byType(Flow), findsNothing, reason: 'no idle loop');
        final icons = tester.widgetList<HoloIcon>(find.byType(HoloIcon)).toList();
        expect(icons.map((i) => i.icon), everyElement(HoloIcons.cpu));
        expect(icons.map((i) => i.color), everyElement(h.textMuted));
        expect(tester.getSize(find.byType(Creature).first), const Size(36, 36));
        expect(tester.getSize(find.byType(Creature).last), const Size(18, 18));
        final deco = tester.widget<DecoratedBox>(find.descendant(of: find.byType(Creature).first, matching: find.byType(DecoratedBox)).first).decoration as BoxDecoration;
        expect(deco.shape, BoxShape.circle);
        expect(deco.color, h.isDark ? h.raised : h.surface);
      }
    });

    testWidgets('decorative unless labelled', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(testApp(const Column(children: [
        Creature(kind: ModelCreature.owl),
        Creature(kind: ModelCreature.wolf, semanticLabel: 'Wolf — powerful model'),
      ])));
      expect(find.bySemanticsLabel('Wolf — powerful model'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Owl')), findsNothing);
      handle.dispose();
    });
  });
}
