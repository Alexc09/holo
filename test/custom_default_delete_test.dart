// Custom model edge cases: deleting or renaming a custom model that
// is the current default must not crash any model picker. Every default that
// used it moves (delete: to the same provider's default model; rename: to the
// new id), and
// a default left pointing at a model that no longer exists shows a blank
// picker ("Choose a model"), never an exception.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/settings/providers/custom_models_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/screens/custom_models_page.dart';
import 'package:holo/features/settings/screens/models_page.dart';
import 'package:holo/features/settings/widgets/model_select.dart';

import 'support/app_harness.dart';
import 'support/platform_mocks.dart';

const _deepseek = CustomModel(
  id: 'us.deepseek.r1-v1:0',
  displayName: 'DeepSeek R1',
  inputPricePerMillion: 1.35,
  outputPricePerMillion: 5.4,
  provider: 'bedrock',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;

  Future<void> setUpWith(Map<String, Object> prefs) async {
    mockStorage(prefs: {
      PrefKeys.dataUseConsent: true,
      PrefKeys.customModels: [jsonEncode(_deepseek.toJson())],
      ...prefs,
    }, keys: {'bedrock_api_key': 'ABSK-test'});
    installChannelMocks();
    await CustomModelStore.load();
    db = memoryDb();
    container = dbContainer(db);
  }

  Future<void> pump(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: AppTheme.fromMode(HoloThemeId.light), home: page),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> tearDownAll(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    container.dispose();
    await tester.runAsync(db.close);
  }

  /// The model shown in the picker labelled [label] ("Chat model"), or null
  /// when it is blank.
  AIModel? shown(WidgetTester tester, String label) {
    final select = tester.widget<RichSelect<AIModel>>(find.byWidgetPredicate(
        (w) => w is RichSelect<AIModel> && w.semanticLabel == label));
    return select.value;
  }

  const everyDefault = {
    PrefKeys.defaultChatModel: 'us.deepseek.r1-v1:0',
    PrefKeys.defaultSummaryModel: 'us.deepseek.r1-v1:0',
    PrefKeys.defaultTagModel: 'us.deepseek.r1-v1:0',
  };

  testWidgets('deleting the custom model that is every default moves them to its provider’s default model; no picker crashes',
      (tester) async {
    await loadAppFonts();
    await tester.runAsync(() => setUpWith(everyDefault));
    await tester.runAsync(() => container.read(settingsProvider.future));
    await pump(tester, const ModelsPage());
    expect(tester.takeException(), isNull);
    expect(shown(tester, 'Chat model')?.id, _deepseek.id, reason: 'the custom model is the chat default to begin with');

    await pump(tester, const CustomModelsPage());
    await tester.tap(find.bySemanticsLabel('Delete DeepSeek R1'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.tap(find.text('Delete').last);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
    expect(container.read(customModelsProvider), isEmpty);

    // Q2: the defaults stay on the deleted model's provider (Bedrock, the key
    // this user has): its default model, Claude Haiku 5.5.
    const haiku = 'global.anthropic.claude-haiku-5-5';
    final s = await tester.runAsync(() => container.read(settingsProvider.future));
    expect(s!.defaultChatModel, haiku);
    expect(s.defaultSummaryModel, haiku);
    expect(s.defaultTagModel, haiku);

    await pump(tester, const ModelsPage());
    expect(tester.takeException(), isNull);
    for (final label in ['Summaries model', 'Chat model', 'Tags and gists model']) {
      expect(shown(tester, label)?.id, haiku, reason: label);
    }
    await tearDownAll(tester);
  });

  testWidgets('deleting a custom model holo has since built in leaves the defaults on it', (tester) async {
    const id = AppConstants.bedrockFable;
    await loadAppFonts();
    await tester.runAsync(() => setUpWith(const {PrefKeys.defaultChatModel: id, PrefKeys.defaultTagModel: id}));
    await tester.runAsync(() => container.read(customModelsProvider.notifier).upsert(
        const CustomModel(id: id, displayName: 'My Fable', inputPricePerMillion: 1, outputPricePerMillion: 1)));
    await tester.runAsync(() => container.read(settingsProvider.future));
    await pump(tester, const CustomModelsPage());
    await tester.tap(find.bySemanticsLabel('Delete My Fable'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.textContaining('disappear from every model picker'), findsNothing);
    await tester.tap(find.text('Delete').last);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(container.read(customModelsProvider).map((m) => m.id), isNot(contains(id)));
    final s = await tester.runAsync(() => container.read(settingsProvider.future));
    expect((s!.defaultChatModel, s.defaultTagModel), (id, id));
    await tearDownAll(tester);
  });

  testWidgets('renaming the custom model’s id moves every default onto the new id', (tester) async {
    await loadAppFonts();
    await tester.runAsync(() => setUpWith(everyDefault));
    final n = container.read(settingsProvider.notifier);
    final before = await tester.runAsync(() => container.read(settingsProvider.future));
    const renamed = CustomModel(
      id: 'us.deepseek.r1-v2:0',
      displayName: 'DeepSeek R1 v2',
      inputPricePerMillion: 1.35,
      outputPricePerMillion: 5.4,
      provider: 'bedrock',
    );
    // The same steps as CustomModelsPage._edit when the id changes.
    await tester.runAsync(() async {
      await container.read(customModelsProvider.notifier).upsert(renamed);
      await setSlots(n, slotsUsing(before!, _deepseek.id), renamed.id);
      await container.read(customModelsProvider.notifier).remove(_deepseek.id);
    });
    await pump(tester, const ModelsPage());
    expect(tester.takeException(), isNull);
    for (final label in ['Summaries model', 'Chat model', 'Tags and gists model']) {
      expect(shown(tester, label)?.id, renamed.id, reason: label);
    }
    await tearDownAll(tester);
  });

  testWidgets('a default left pointing at a model that no longer exists never crashes a picker', (tester) async {
    // E.g. settings restored from a backup made when the custom model existed.
    await loadAppFonts();
    await tester.runAsync(() => setUpWith({
          PrefKeys.customModels: <String>[],
          PrefKeys.defaultChatModel: 'us.gone.model-v1:0',
          PrefKeys.defaultSummaryModel: 'us.gone.model-v1:0',
          PrefKeys.defaultTagModel: 'us.gone.model-v1:0',
        }));
    await pump(tester, const ModelsPage());
    expect(tester.takeException(), isNull);
    for (final label in ['Summaries model', 'Chat model', 'Tags and gists model']) {
      final m = shown(tester, label);
      expect(m == null || AppConstants.availableModels.any((b) => b.id == m.id), isTrue,
          reason: '$label: blank or a real model, never the missing id');
    }

    // The chat composer's chip and any other ModelSelect: a missing value is blank.
    await pump(
      tester,
      Scaffold(
        body: ModelSelect(
          value: const AIModel(id: 'us.gone.model-v1:0', displayName: '', provider: ''),
          onChanged: (_) {},
          title: 'Chat model',
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Choose a model'), findsOneWidget);
    await tearDownAll(tester);
  });

  test('a deleted default falls back to its provider’s default model; the global default only without one', () async {
    await setUpWith(everyDefault);
    final n = container.read(settingsProvider.notifier);
    await container.read(settingsProvider.future);
    const all = {DefaultSlot.chat, DefaultSlot.summary, DefaultSlot.tag};
    for (final (provider, expected) in [
      (ApiProvider.openrouter, AppConstants.openRouterDeepSeek),
      (ApiProvider.bedrock, 'global.anthropic.claude-haiku-5-5'),
      (null, AppConstants.defaultChatModel),
    ]) {
      await setSlots(n, all, null, provider: provider);
      final s = container.read(settingsProvider).requireValue;
      expect((s.defaultChatModel, s.defaultSummaryModel, s.defaultTagModel), (expected, expected, expected),
          reason: '$provider');
      expect(AppConstants.availableModels.any((m) => m.id == expected), isTrue);
    }
    container.dispose();
    await db.close();
  });
}
