// "Needs a key" (user decision 2026-11-20, design HANDOFF §5.8): in every
// model menu a model whose provider has no saved key is greyed (creature,
// name, line and ✓ at 50 %) and can't be picked. Tapping it picks nothing:
// the Add key pill bounces (not under reduced motion) with a light haptic.
// Add key (or Enter on the row) closes the menu and opens that provider's key
// tray. Keyed models are untouched. A pick saved before its key went away
// keeps its ✓. The Summarize tray's greyed rows aren't buttons: their only
// control is a 44 dp Add key button. For screen readers (QA1 B5) a greyed
// row is a disabled node with no action and its Add key is a SEPARATE,
// enabled button, so TalkBack can reach it. The Summarize tray never moves
// on with a model that has no key (QA1 B4): Next stays off. Its Add key opens
// the key tray as a step of the Summarize tray: ✕ or Done after adding the
// key comes back to "Summarize with", the model now usable (QA2 N3).
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/widgets/full_screen_overlay.dart' show HoloPressable, HoloRoundButton;
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/widgets/model_select.dart';
import 'package:holo/features/transcription/widgets/transcript_states.dart' show HoloPrimaryButton;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'screens/harness.dart';

final _gpt = AppConstants.availableModels.firstWhere((m) => m.provider == 'openai');
final _claude = AppConstants.availableModels.firstWhere((m) => m.provider == 'anthropic');

/// Only OpenAI has a key.
final _keys = [hasKeyProvider.overrideWith((ref, p) => p == ApiProvider.openai)];

Finder _rowOf(AIModel m) =>
    find.ancestor(of: find.text(m.displayName), matching: find.byType(RichMenuRow<AIModel>));

/// The 50 % layers inside [row] (creature, text, ✓ of a greyed row).
int _halfFaded(WidgetTester tester, Finder row) => tester
    .widgetList<Opacity>(find.descendant(of: row, matching: find.byType(Opacity)))
    .where((o) => o.opacity == 0.5)
    .length;

double _pillScale(WidgetTester tester) => tester
    .widget<ScaleTransition>(find.descendant(of: find.byType(AddKeyPill), matching: find.byType(ScaleTransition)))
    .scale
    .value;

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byType(ModelSelect));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600)); // creatures idle in the menu: no settle
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('a model with no key is greyed, has Add key, and a tap picks nothing (bounce + light haptic)', (tester) async {
    final haptics = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final picked = <AIModel>[];
    await tester.pumpWidget(testApp(ModelSelect(value: _gpt, models: [_gpt, _claude], onChanged: picked.add), overrides: _keys));
    await tester.pump();
    await _open(tester);

    // Claude: greyed (creature, text, ✓ slot), "Needs a key · …", the pill in place of the price.
    expect(find.text('Needs a key · ${_claude.strengthLabel}'), findsOneWidget);
    expect(_halfFaded(tester, _rowOf(_claude)), 3);
    expect(find.descendant(of: _rowOf(_claude), matching: find.text('Add key')), findsOneWidget);
    // The keyed model is untouched: no fade, no pill.
    expect(_halfFaded(tester, _rowOf(_gpt)), 0);
    expect(find.descendant(of: _rowOf(_gpt), matching: find.text('Add key')), findsNothing);

    haptics.clear();
    await tester.tap(find.text(_claude.displayName));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(_pillScale(tester), greaterThan(1.05), reason: 'the pill bounces');
    expect(haptics, ['HapticFeedbackType.lightImpact']);
    await tester.pump(const Duration(milliseconds: 600));
    expect(_pillScale(tester), 1.0);
    expect(find.byType(RichMenuRow<AIModel>), findsNWidgets(2), reason: 'the menu stays open');
    expect(picked, isEmpty);

    // A keyed model still picks.
    await tester.tap(find.descendant(of: _rowOf(_gpt), matching: find.text(_gpt.displayName)));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(RichMenuRow<AIModel>), findsNothing);
    expect(picked, isEmpty, reason: 'same value: no change');
  });

  testWidgets('reduced motion: a tap on the greyed row gives no bounce', (tester) async {
    // Reduce motion app-wide (above the Navigator, as on the phone), so the
    // menu's popup route sees it too.
    await tester.pumpWidget(ProviderScope(
      overrides: _keys,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
        home: Scaffold(body: Center(child: ModelSelect(value: _gpt, models: [_gpt, _claude], onChanged: (_) {}))),
      ),
    ));
    await tester.pump();
    await _open(tester);
    await tester.tap(find.text(_claude.displayName));
    for (final ms in [0, 30, 130]) {
      await tester.pump(Duration(milliseconds: ms));
      expect(_pillScale(tester), 1.0, reason: '$ms ms');
    }
  });

  testWidgets('Add key closes the menu and opens that provider\'s key tray', (tester) async {
    final picked = <AIModel>[];
    await tester.pumpWidget(testApp(ModelSelect(value: _gpt, models: [_gpt, _claude], onChanged: picked.add), overrides: _keys));
    await tester.pump();
    await _open(tester);
    await tester.tap(find.text('Add key'));
    await tester.pumpAndSettle();
    expect(find.byType(RichMenuRow<AIModel>), findsNothing);
    expect(find.text(ApiProvider.anthropic.keyLabel), findsWidgets, reason: 'the Anthropic key tray opened');
    expect(picked, isEmpty);
  });

  testWidgets('Enter on the greyed row opens Add key', (tester) async {
    await tester.pumpWidget(testApp(ModelSelect(value: _gpt, models: [_gpt, _claude], onChanged: (_) {}), overrides: _keys));
    await tester.pump();
    await _open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // GPT → Claude
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(RichMenuRow<AIModel>), findsNothing);
    expect(find.text(ApiProvider.anthropic.keyLabel), findsWidgets);
  });

  // QA2 N4: only where a keyboard is the norm does the row say Enter adds the key.
  testWidgets('desktop: a greyed row tells screen readers Enter adds the key', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(testApp(ModelSelect(value: _gpt, models: [_gpt, _claude], onChanged: (_) {}), overrides: _keys));
    await tester.pump();
    await _open(tester);
    expect(tester.getSemantics(_rowOf(_claude).first).label, startsWith('Needs a key. Press Enter to add it. ${_claude.displayName}'));
    semantics.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a pick saved before its key went away keeps its ✓ (faded); screen readers get a disabled row and a separate Add key button',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(testApp(ModelSelect(value: _claude, models: [_gpt, _claude], onChanged: (_) {}), overrides: _keys));
    await tester.pump();
    expect(find.text(_claude.displayName), findsOneWidget, reason: 'the field still shows the saved pick');
    await _open(tester);

    final row = _rowOf(_claude).first;
    expect(_halfFaded(tester, row), 3, reason: 'creature, text and the ✓');
    final node = tester.getSemantics(row);
    // QA2 N4: on a phone the row doesn't promise Enter (only Add key works there).
    expect(node.label, startsWith('Needs a key. ${_claude.displayName}'));
    expect(node.label, isNot(contains('Enter')));
    expect(node.label, isNot(contains('Needs a key ·')), reason: '"Needs a key" read once');
    // QA1 B5: the row is disabled with no action of its own (can't be picked)…
    expect(node, isSemantics(isSelected: true, hasEnabledState: true, isEnabled: false, hasTapAction: false, isButton: false));
    expect(node.label, isNot(contains('Add an Anthropic key')), reason: 'the button is not merged into the row');
    // …and its Add key is a separate, enabled button that a screen reader can activate.
    _expectAddKeyButton(tester, 'Add an Anthropic key for ${_claude.displayName}');
    final add = tester.getSemantics(find.bySemanticsLabel('Add an Anthropic key for ${_claude.displayName}'));
    add.owner!.performAction(add.id, SemanticsAction.tap);
    await tester.pumpAndSettle();
    expect(find.byType(RichMenuRow<AIModel>), findsNothing);
    expect(find.text(ApiProvider.anthropic.keyLabel), findsWidgets);
    semantics.dispose();
  });

  testWidgets('chat model menu (showRichSelectMenu): Add key completes with null and calls onAddKey', (tester) async {
    final added = <AIModel>[];
    Object? result = 'pending';
    await tester.pumpWidget(testApp(Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          final box = context.findRenderObject()! as RenderBox;
          result = await showRichSelectMenu<AIModel>(
            context,
            anchor: box.localToGlobal(Offset.zero) & box.size,
            items: modelSelectItems([_gpt, _claude], needsKey: (m) => m == _claude),
            value: _gpt,
            title: 'Chat model',
            onAddKey: added.add,
          );
        },
        child: const Text('chip'),
      ),
    )));
    await tester.tap(find.text('chip'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text(_claude.displayName)); // greyed: nothing
    await tester.pump(const Duration(milliseconds: 300));
    expect(result, 'pending');
    await tester.tap(find.text('Add key'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(result, isNull);
    expect(added, [_claude]);
    expect(find.byType(RichMenuRow<AIModel>), findsNothing);
  });

  test('an OpenAI-compatible model needs its own address\'s key; a keyed provider never greys', () {
    const local = CustomModel(
      id: 'llama-x',
      displayName: 'Llama X',
      inputPricePerMillion: 0,
      outputPricePerMillion: 0,
      provider: 'openai_compatible',
      baseUrl: 'https://api.example.com/v1',
    );
    CustomModelStore.setForTest(const [local]);
    addTearDown(() {
      CustomModelStore.setForTest(const []);
      CustomModelKeys.setForTest(const {});
    });
    CustomModelKeys.setForTest(const {});
    expect(modelNeedsKey(local.toAIModel(), const {}), isTrue);
    CustomModelKeys.setForTest(const {'https://api.example.com/v1': 'k'});
    expect(modelNeedsKey(local.toAIModel(), const {}), isFalse);
    // Every keyless set greys only its own providers (v1 has no free or on-phone models).
    final items = modelSelectItems([_gpt, _claude], needsKey: (m) => modelNeedsKey(m, {ApiProvider.anthropic}));
    expect([for (final i in items) i.needsKey], [false, true]);
  });

  testWidgets('Summarize tray: a greyed row is not a button; its Add key button (44 dp) opens the key tray', (tester) async {
    await loadAppFonts();
    try {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r-nosummary', tab: RecordingTab.summary),
        overrides: _keys,
      );
      await tester.ensureVisible(find.text('Generate summary'));
      await h.settle(300);
      await h.tapText('Generate summary', settleMs: 1200);
      expect(find.text('Summarize with'), findsOneWidget);

      final claudeName = find.text(_claude.displayName).first;
      await tester.ensureVisible(claudeName);
      await h.settle(300);
      expect(find.ancestor(of: claudeName, matching: find.byType(HoloPressable)), findsNothing, reason: 'not a button');
      final add = find.bySemanticsLabel('Add an Anthropic key for ${_claude.displayName}');
      expect(add, findsWidgets);
      // QA1 B5: the row is one disabled node with its words, not a button,
      // and its Add key is a separate enabled button inside it.
      final rowNode = tester.getSemantics(find.bySemanticsLabel(RegExp('^${RegExp.escape(_claude.displayName)}, Needs a key')).first);
      expect(rowNode, isSemantics(hasEnabledState: true, isEnabled: false, hasTapAction: false, isButton: false));
      _expectAddKeyButton(tester, 'Add an Anthropic key for ${_claude.displayName}');
      final pill = find.ancestor(of: find.text('Add key').first, matching: find.byType(AddKeyPill)).first;
      expect(tester.getSize(pill).height, greaterThanOrEqualTo(44));

      // Tapping the row picks nothing: no ✓ moves onto it.
      int checks() => tester
          .widgetList<HoloIcon>(find.descendant(
            of: find.ancestor(of: claudeName, matching: find.byType(Row)).first,
            matching: find.byType(HoloIcon),
          ))
          .where((i) => i.icon == HoloIcons.check)
          .length;
      final before = checks();
      await tester.tap(claudeName);
      await h.settle(300);
      expect(checks(), before);

      await tester.tap(find.descendant(of: pill, matching: find.text('Add key')));
      await h.settle(1200);
      expect(find.text(ApiProvider.anthropic.keyLabel), findsWidgets, reason: 'the tray morphed into the key tray');
      expect(find.text('Summarize with'), findsNothing);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });

  // QA1 B4: the tray used to open on a saved default with no key, let Next →
  // Next → Summarize run and only then toast "No … key yet".
  testWidgets('Summarize tray: opened on a default with no key, Next stays off until a model with a key is picked',
      (tester) async {
    await loadAppFonts();
    try {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r-nosummary', tab: RecordingTab.summary),
        overrides: _keys,
      );
      // The harness saves OpenAI, Bedrock and Meta keys; make the default an Anthropic model.
      await tester.runAsync(() => h.container.read(settingsProvider.notifier).saveModel(PrefKeys.defaultSummaryModel, _claude.id));
      await tester.ensureVisible(find.text('Generate summary'));
      await h.settle(300);
      await h.tapText('Generate summary', settleMs: 1200);
      expect(find.text('Summarize with'), findsOneWidget);

      // The pre-picked row is greyed with its Add key, its ✓ faded.
      final claudeRow = find.ancestor(of: find.text(_claude.displayName).first, matching: find.byType(Row)).first;
      expect(find.descendant(of: claudeRow, matching: find.text('Add key')), findsOneWidget);
      expect(
        tester
            .widgetList<Opacity>(find.ancestor(
              of: find.descendant(of: claudeRow, matching: find.byWidgetPredicate((w) => w is HoloIcon && w.icon == HoloIcons.check)),
              matching: find.byType(Opacity),
            ))
            .any((o) => o.opacity == 0.5),
        isTrue,
        reason: 'faded ✓ on the saved pick',
      );

      HoloPrimaryButton next() => tester.widget<HoloPrimaryButton>(find.widgetWithText(HoloPrimaryButton, 'Next'));
      expect(next().enabled, isFalse, reason: 'no key: Next is off');
      await tester.ensureVisible(find.text('Next').first);
      await h.settle(300);
      await h.tapText('Next', settleMs: 1200);
      expect(find.text('How should it read?'), findsNothing, reason: 'still on step 1');
      expect(find.text('Summarize with'), findsOneWidget);

      // Picking a model with a key turns Next on and moves on.
      await tester.ensureVisible(find.text(_gpt.displayName).first);
      await h.settle(300);
      await h.tapText(_gpt.displayName);
      expect(next().enabled, isTrue);
      await tester.ensureVisible(find.text('Next').first);
      await h.settle(300);
      await h.tapText('Next', settleMs: 1200);
      expect(find.text('How should it read?'), findsOneWidget);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });
  // QA2 N3: closing the key tray opened from Add key dropped the user on the
  // recording instead of back in the Summarize tray.
  testWidgets('Summarize tray: ✕ on the key tray, or Done after adding the key, comes back to Summarize with', (tester) async {
    await loadAppFonts();
    try {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r-nosummary', tab: RecordingTab.summary),
        overrides: _keys,
      );
      await tester.runAsync(() => h.container.read(settingsProvider.notifier).saveModel(PrefKeys.defaultSummaryModel, _claude.id));
      await tester.ensureVisible(find.text('Generate summary'));
      await h.settle(300);
      await h.tapText('Generate summary', settleMs: 1200);
      expect(find.text('Summarize with'), findsOneWidget);

      HoloPrimaryButton next() => tester.widget<HoloPrimaryButton>(find.widgetWithText(HoloPrimaryButton, 'Next'));
      final claudeRow = find.ancestor(of: find.text(_claude.displayName).first, matching: find.byType(Row)).first;
      Future<void> addKey() async {
        await tester.ensureVisible(claudeRow);
        await h.settle(300);
        await tester.tap(find.descendant(of: claudeRow, matching: find.text('Add key')));
        await h.settle(1200);
        expect(find.text(ApiProvider.anthropic.keyLabel), findsWidgets);
        expect(find.text('Summarize with'), findsNothing);
      }

      // ✕ without typing: back on step 1, the same pick, Next still off.
      await addKey();
      final close = find.byWidgetPredicate((w) => w is HoloRoundButton && w.icon == HoloIcons.close).last;
      await tester.tap(close);
      await h.settle(1200);
      expect(find.text('Summarize with'), findsOneWidget, reason: 'came back to the Summarize tray');
      expect(next().enabled, isFalse);

      // Add the key: Done comes back with the model usable.
      await addKey();
      h.verifier.answer = (p) => KeyCheckResult(provider: p, status: KeyCheckStatus.ok, message: 'Key works.');
      await tester.enterText(find.byType(TextField).last, 'sk-ant-test-key');
      await h.settle(200);
      await h.tapText('Verify key', settleMs: 1200);
      expect(find.text('Key works'), findsOneWidget);
      await h.tapText('Done', settleMs: 1200);
      expect(find.text('Summarize with'), findsOneWidget);
      expect(find.descendant(of: claudeRow, matching: find.text('Add key')), findsNothing, reason: 'Claude has a key now');
      expect(next().enabled, isTrue);
      await tester.ensureVisible(find.text('Next').first);
      await h.settle(300);
      await h.tapText('Next', settleMs: 1200);
      expect(find.text('How should it read?'), findsOneWidget);
    } finally {
      await ScreenHarness.finish(tester);
    }
  });
}

/// QA1 B5: [label] is its own semantics node: an enabled button with a tap
/// action (not merged into the disabled row around it).
void _expectAddKeyButton(WidgetTester tester, String label) {
  final f = find.bySemanticsLabel(label);
  expect(f, findsOneWidget);
  expect(
    tester.getSemantics(f),
    isSemantics(label: label, isButton: true, hasEnabledState: true, isEnabled: true, hasTapAction: true),
  );
}
