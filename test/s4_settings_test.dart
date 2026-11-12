// S4 (Settings, Usage, Help): helper logic plus worst-case renders —
// 30 long custom models, no keys, 0 usage, $10,000 usage, text scale 2.0.

import 'dart:async';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/creature.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/settings/providers/custom_models_provider.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/screens/api_keys_page.dart';
import 'package:holo/features/settings/screens/appearance_page.dart';
import 'package:holo/features/settings/screens/custom_models_page.dart';
import 'package:holo/features/settings/screens/settings_screen.dart';
import 'package:holo/features/settings/screens/tags_page.dart';
import 'package:holo/features/settings/screens/usage_stats_screen.dart';
import 'package:holo/features/settings/widgets/custom_model_tray.dart';
import 'package:holo/features/settings/widgets/settings_kit.dart';
import 'package:holo/features/settings/widgets/theme_card.dart';
import 'package:holo/features/settings/widgets/usage_charts.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/transcription/widgets/tag_chips.dart';
import 'package:holo/features/tutorial/screens/tutorial_screen.dart';

// One ThemeData for every test (rebuilding it per pump trips C1's caches).
final _theme = AppTheme.fromMode(HoloThemeId.pastel);

class _FakeCustomModels extends CustomModelsNotifier {
  _FakeCustomModels(this.models);
  final List<CustomModel> models;
  @override
  List<CustomModel> build() => models;
}

/// Records every tagging call instead of calling a model.
class _FakeTagService extends TagService {
  final calls = <({List<String>? allowedTags, bool allowNew})>[];

  @override
  Future<TagSuggestion> suggestTags(
    String transcriptText, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    List<String>? allowedTags,
    String? customPrompt,
    bool allowAiSuggestedTags = false,
    String? summary,
  }) async {
    calls.add((allowedTags: allowedTags, allowNew: allowAiSuggestedTags));
    return TagSuggestion(tags: allowedTags?.take(1).toList() ?? const [], inputTokens: 10, outputTokens: 2, billedModel: model);
  }
}

Widget _app(Widget child, {required AppDatabase db, double textScale = 1, List<Override> overrides = const []}) {
  return ProviderScope(
    overrides: [databaseProvider.overrideWithValue(db), ...overrides],
    child: MaterialApp(
      theme: _theme,
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child,
        ),
      ),
    ),
  );
}

/// Lets the in-memory database and the settings load finish.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _phone(WidgetTester tester, {double width = 360, double height = 780}) async {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = Size(width * 3, height * 3);
  addTearDown(tester.view.reset);
}

/// The Help page's title on screen.
String? _helpTitle(WidgetTester tester) => tester.widget<Text>(find.byKey(TutorialScreen.titleKey)).data;

Future<void> _teardown(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
  await tester.runAsync(db.close);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('tag prompt token', () {
    test('the default tag prompts use {{allowed_tags}}', () {
      for (final p in [SettingsState.defaultTagPrompt, SettingsState.defaultTagPromptWithSuggestions]) {
        expect(p, contains('{{allowed_tags}}'));
        expect(p, isNot(contains('{{tags}}')));
      }
    });

    test('a stored old default tag prompt is upgraded to the summary wording; edits are kept', () async {
      for (final MapEntry(key: old, value: now) in SettingsState.legacyDefaultTagPrompts.entries) {
        SharedPreferences.setMockInitialValues({'tag_prompt': old});
        final c = ProviderContainer();
        addTearDown(c.dispose);
        expect((await c.read(settingsProvider.future)).tagPrompt, now);
        expect(now, contains('summary of a recording'));
        expect((await SharedPreferences.getInstance()).getString('tag_prompt'), now);
      }
      SharedPreferences.setMockInitialValues({'tag_prompt': 'My own {{transcript}}'});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect((await c.read(settingsProvider.future)).tagPrompt, 'My own {{transcript}}');
    });

    test('a stored {{tags}} prompt is rewritten to {{allowed_tags}} once, on load', () async {
      const old = 'Pick from [{{tags}}], again [{{tags}}], for: {{transcript}}';
      SharedPreferences.setMockInitialValues({'tag_prompt': old});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final s = await c.read(settingsProvider.future);
      const migrated = 'Pick from [{{allowed_tags}}], again [{{allowed_tags}}], for: {{transcript}}';
      expect(s.tagPrompt, migrated);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('tag_prompt'), migrated, reason: 'saved, so it only happens once');
      // A prompt that already uses the new token (or neither) is left alone.
      expect(SettingsState.migrateTagPrompt(migrated), migrated);
      expect(SettingsState.migrateTagPrompt('Just {{transcript}}'), 'Just {{transcript}}');
    });
  });

  group('formatting', () {
    test('holoMoney', () {
      expect(holoMoney(0), r'$0.00');
      expect(holoMoney(-3), r'$0.00');
      expect(holoMoney(0.004), r'<$0.01');
      expect(holoMoney(1234.567), r'$1,234.57');
      expect(holoMoney(10000), r'$10,000.00');
    });

    test('plural and bytes', () {
      expect(plural(1, 'request'), '1 request');
      expect(plural(0, 'request'), '0 requests');
      expect(plural(1284, 'recording'), '1,284 recordings');
      expect(holoBytes(0), '0 MB');
      expect(holoBytes(300), '1 MB');
      expect(holoBytes(640 * 1024 * 1024), '640 MB');
      expect(holoBytes((1.3 * 1024 * 1024 * 1024).round()), '1.3 GB');
    });

    test('holoDay', () {
      final now = DateTime(2026, 11, 7, 10);
      expect(holoDay(DateTime(2026, 11, 7, 1), now: now), 'Today');
      expect(holoDay(DateTime(2026, 11, 6, 23), now: now), 'Yesterday');
      expect(holoDay(DateTime(2026, 11, 3), now: now), 'Nov 3');
      expect(holoWhen(DateTime(2026, 11, 7, 9, 5), now: now), 'Today, 9:05 AM');
    });

    test('keyTail', () {
      expect(keyTail('  sk-abcdef3f9a '), '3f9a');
      expect(keyTail('ab'), 'ab');
    });
  });

  group('custom model input', () {
    test('parsePrice: blank is \$0, money formats accepted, bad input rejected', () {
      expect(parsePrice(''), 0);
      expect(parsePrice('  '), 0);
      expect(parsePrice(r'$3'), 3);
      expect(parsePrice('1,250.5'), 1250.5);
      expect(parsePrice('0.25'), 0.25);
      expect(parsePrice('-1'), isNull);
      expect(parsePrice('abc'), isNull);
      expect(parsePrice('NaN'), isNull);
    });

    test('formatPrice trims zeros', () {
      expect(formatPrice(3), '3');
      expect(formatPrice(0.25), '0.25');
      expect(formatPrice(15.5), '15.5');
    });

    test('validateModelId', () {
      const custom = {'global.mine.v1'};
      const builtIn = {'global.anthropic.claude-sonnet-5-5'};
      String? v(String id, [String? original]) =>
          validateModelId(id, originalId: original, customIds: custom, builtInIds: builtIn);
      expect(v(''), 'Enter the Bedrock model ID.');
      expect(v('global.my model'), contains('can’t contain spaces'));
      expect(v('global.anthropic.claude-sonnet-5-5'), contains('holo already has this model'));
      expect(v('global.mine.v1'), contains('already added'));
      expect(v('global.mine.v1', 'global.mine.v1'), isNull, reason: 'editing keeps its own id');
      expect(v(' global.new.v2 '), isNull);
    });

    test('validateModelId for OpenRouter', () {
      String? v(String id) =>
          validateModelId(id, provider: CustomModel.providerOpenRouter, customIds: const {}, builtInIds: const {});
      expect(v(''), 'Enter the OpenRouter model ID.');
      expect(v('deepseek deepseek-v4'), contains('openrouter.ai/models'));
      expect(v('llama-5-70b'), startsWith('OpenRouter IDs look like maker/model'));
      expect(v('meta-llama/llama-5-70b'), isNull);
    });
  });

  group('tags', () {
    test('tagAddError', () {
      expect(tagAddError('   ', ['work']), 'Type a tag name first.');
      expect(tagAddError(' Work ', ['work']), '“work” is already in the list.');
      expect(tagAddError('Ideas', ['work']), isNull);
      expect(normaliseTag('  Project Update '), 'project update');
    });
  });

  group('usage helpers', () {
    test('labels', () {
      expect(operationLabel('tagging'), 'Tagging');
      expect(operationLabel('retag'), 'Retag');
      expect(operationLabel('speaker_link'), 'Speaker matching');
      expect(operationLabel(''), 'Request');
      expect(providerLabel('bedrock'), 'AWS Bedrock');
      expect(providerLabel('gemini'), 'Google Gemini');
      expect(providerLabel('openrouter'), 'OpenRouter');
      expect(providerLabel('anthropic'), 'Anthropic');
      expect(providerLabel('other'), 'other');
    });

    test('requests caption', () {
      final sep30 = DateTime(2026, 9, 30, 14);
      expect(requestsCaption(UsagePeriod.all, 51, sep30), 'All time, since ${holoDay(sep30)} · 51 requests');
      expect(requestsCaption(UsagePeriod.days7, 1, sep30), 'Last 7 days · 1 request');
      expect(requestsCaption(UsagePeriod.days30, 12, null), 'Last 30 days · 12 requests');
      expect(requestsCaption(UsagePeriod.all, 0, null), '', reason: 'the empty panel says it');
    });

    test('formatRecorded and weekRange', () {
      expect(formatRecorded(Duration.zero), '0 min');
      expect(formatRecorded(const Duration(seconds: 20)), '<1 min');
      expect(formatRecorded(const Duration(minutes: 42)), '42 min');
      expect(formatRecorded(const Duration(hours: 4, minutes: 12)), '4 h 12 min');
      expect(formatRecorded(const Duration(hours: 3)), '3 h');
      expect(formatRecorded(const Duration(hours: 1500, minutes: 5)), '1,500 h 5 min');
      expect(weekRange(DateTime(2026, 11, 1), DateTime(2026, 11, 7)), 'Nov 1 – 7');
      expect(weekRange(DateTime(2026, 10, 30), DateTime(2026, 11, 5)), 'Oct 30 – Nov 5');
    });

    test('bucketRecorded: 7 and 30 days give one bar per calendar day', () {
      final today = DateTime(2026, 11, 7);
      final recs = [
        (DateTime(2026, 11, 7, 9), const Duration(minutes: 30)),
        (DateTime(2026, 11, 7, 23, 59), const Duration(minutes: 15)),
        (DateTime(2026, 11, 1, 0, 1), const Duration(minutes: 10)),
        (DateTime(2026, 10, 31, 23), const Duration(minutes: 99)), // outside 7 days
      ];
      final week = bucketRecorded(recs, days: 7, today: today);
      expect(week.size, TimeBucketSize.day);
      expect(week.buckets.length, 7);
      expect(week.buckets.first.start, DateTime(2026, 11, 1));
      expect(week.buckets.last.start, today);
      expect([for (final b in week.buckets) b.minutes], [10, 0, 0, 0, 0, 0, 45]);
      final month = bucketRecorded(recs, days: 30, today: today);
      expect(month.buckets.length, 30);
      expect(month.buckets.first.start, DateTime(2026, 10, 9));
      expect(month.buckets.fold<int>(0, (s, b) => s + b.minutes), 154);
    });

    test('bucketRecorded: all time grows from days to weeks to months', () {
      final today = DateTime(2026, 11, 7); // a Saturday
      final none = bucketRecorded(const [], days: null, today: today);
      expect(none.size, TimeBucketSize.day);
      expect(none.buckets.length, 7, reason: 'a fresh install still shows a week of empty days');
      final short = bucketRecorded([(DateTime(2026, 10, 20, 8), const Duration(minutes: 5))], days: null, today: today);
      expect(short.size, TimeBucketSize.day);
      expect(short.buckets.length, 19);
      final weeks = bucketRecorded(
        [
          (DateTime(2026, 8, 5, 8), const Duration(hours: 2)), // a Wednesday
          (DateTime(2026, 11, 2, 8), const Duration(minutes: 30)), // Monday this week
        ],
        days: null,
        today: today,
      );
      expect(weeks.size, TimeBucketSize.week);
      expect(weeks.buckets.first.start, DateTime(2026, 8, 3), reason: 'weeks start on Monday');
      expect(weeks.buckets.first.minutes, 120);
      expect(weeks.buckets.last.start, DateTime(2026, 11, 2));
      expect(weeks.buckets.last.minutes, 30);
      final months = bucketRecorded(
        [
          (DateTime(2025, 12, 31, 22), const Duration(minutes: 60)),
          (DateTime(2026, 11, 1, 1), const Duration(minutes: 1)),
        ],
        days: null,
        today: today,
      );
      expect(months.size, TimeBucketSize.month);
      expect(months.buckets.length, 12);
      expect(months.buckets.first, (start: DateTime(2025, 12), minutes: 60));
      expect(months.buckets.last, (start: DateTime(2026, 11), minutes: 1));
    });

    test('bars stay inside the chart; empty days have no bar; the peak fills it', () {
      const size = Size(300, 80);
      for (final values in [
        [0, 0, 0, 0, 0, 0, 0],
        [0, 5, 0, 120, 3, 0, 480],
        [9999, 0, 0, 0, 0, 0, 1],
        [7],
        List<int>.generate(60, (i) => i * 3),
      ]) {
        final bars = RecordedBarsPainter.barsFor(values, size);
        expect(bars.length, values.length);
        for (var i = 0; i < bars.length; i++) {
          final r = bars[i];
          if (values[i] <= 0) {
            expect(r, isNull);
            continue;
          }
          expect(r!.left, greaterThanOrEqualTo(0));
          expect(r.right, lessThanOrEqualTo(300));
          expect(r.top, greaterThanOrEqualTo(0));
          expect(r.bottom, 80);
          expect(r.height, greaterThanOrEqualTo(3), reason: 'a tiny day is still visible');
        }
      }
      final bars = RecordedBarsPainter.barsFor([10, 40, 20], size);
      expect(bars[1]!.height, 80);
      expect(RecordedBarsPainter.barsFor([10, 40], size, progress: 0)[1]!.height, 0);
    });
  });

  group('worst-case renders', () {
    testWidgets('index with no keys at text scale 2.0', (tester) async {
      await _phone(tester);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(const SettingsScreen(), db: db, textScale: 2));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('0 of 6 providers connected'), findsOneWidget);
      await _teardown(tester, db);
    });

    testWidgets('theme previews never overflow (320 / 412 wide, text scale 1 and 2)', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      for (final (width, scale) in const [(320.0, 1.0), (320.0, 2.0), (412.0, 1.0), (412.0, 2.0)]) {
        await _phone(tester, width: width);
        await tester.pumpWidget(_app(const AppearancePage(), db: db, textScale: scale));
        await _settle(tester);
        expect(tester.takeException(), isNull, reason: '$width wide at ${scale}x');
        // Names come from the palette (Loom is shown as "Iris").
        expect(find.text(HoloThemeId.loom.label, skipOffstage: false), findsOneWidget);
        // Q2 #17: the two cards of a row are the same height.
        const ids = HoloThemeId.values;
        for (var i = 0; i + 1 < ids.length; i += 2) {
          final a = tester.getSize(find.widgetWithText(ThemeCard, ids[i].label, skipOffstage: false));
          final b = tester.getSize(find.widgetWithText(ThemeCard, ids[i + 1].label, skipOffstage: false));
          expect(a.height, b.height, reason: '${ids[i].label} / ${ids[i + 1].label}, $width wide at ${scale}x');
        }
      }
      expect(
        find.text('Changes this phone only. It’s saved with your settings backup.', skipOffstage: false),
        findsOneWidget,
      );
      await _teardown(tester, db);
    });

    testWidgets('API keys with no keys shows the banner and Add key on every row', (tester) async {
      await _phone(tester);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(const ApiKeysPage(), db: db, textScale: 2));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Add a key to start'), findsOneWidget);
      await tester.pumpWidget(_app(const ApiKeysPage(), db: db));
      await _settle(tester);
      expect(find.text('Add key'), findsNWidgets(6));
      for (final name in ['OpenAI', 'Anthropic', 'Google Gemini', 'OpenRouter', 'AWS Bedrock', 'Meta']) {
        expect(find.text(name), findsOneWidget);
      }
      expect(find.text('Not added · hundreds of models with one key'), findsOneWidget);
      await _teardown(tester, db);
    });

    testWidgets('30 long custom models, narrow phone, text scale 2.0', (tester) async {
      await _phone(tester, width: 320);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final models = [
        for (var i = 0; i < 30; i++)
          CustomModel(
            id: 'global.anthropic.claude-sonnet-5-5-20261101-v$i:0-provisioned-throughput-arn-very-long-$i',
            displayName: i.isEven
                ? 'Company-wide fine-tuned summarisation model for the legal & compliance team #$i'
                : '',
            inputPricePerMillion: i * 1250.5,
            outputPricePerMillion: 0,
            provider: i % 3 == 0 ? CustomModel.providerOpenRouter : CustomModel.providerBedrock,
          ),
      ];
      await tester.pumpWidget(
        _app(
          const CustomModelsPage(),
          db: db,
          textScale: 2,
          overrides: [customModelsProvider.overrideWith(() => _FakeCustomModels(models))],
        ),
      );
      await _settle(tester);
      expect(tester.takeException(), isNull);
      // Scroll to the bottom; nothing may overflow on the way.
      await tester.fling(find.byType(Scrollable).first, const Offset(0, -20000), 3000);
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      await _teardown(tester, db);
    });

    testWidgets('usage with nothing logged', (tester) async {
      await _phone(tester);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(const UsageStatsScreen(), db: db, textScale: 2));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.text('No API usage yet'), 200, scrollable: find.byType(Scrollable).first);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Nothing recorded this week'), findsOneWidget);
      await _teardown(tester, db);
    });

    testWidgets('usage leads with time; every period renders at 320 px, text scale 2.0', (tester) async {
      await _phone(tester, width: 320);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final now = DateTime.now();
      await tester.runAsync(() async {
        var i = 0;
        for (final (daysAgo, minutes) in [(0, 42), (1, 210), (3, 5), (12, 75), (120, 600)]) {
          final at = DateTime(now.year, now.month, now.day - daysAgo, 9);
          await db.insertRecording(
            RecordingsCompanion.insert(
              id: 'r${i++}',
              title: 'Recording $daysAgo',
              audioFilePath: '/r$daysAgo.m4a',
              durationMs: Value(minutes * 60000),
              createdAt: Value(at),
            ),
          );
        }
        await db.insertUsageLog(
          UsageLogsCompanion.insert(
            operationType: 'transcription',
            model: 'gpt-4o-transcribe',
            provider: 'openai',
            costUsd: 3.2,
            recordingId: const Value('r0'),
          ),
        );
        await db.insertTagsForRecording('r0', ['work', 'ideas']);
        await db.insertTagsForRecording('r1', ['work']);
        await db.insertTagsForRecording('r4', ['old-project']);
      });
      await tester.pumpWidget(_app(const UsageStatsScreen(), db: db, textScale: 2));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      // 7 days: 42 + 210 + 5 min, three recordings, the cost and the label.
      expect(find.text('4 h 17 min'), findsOneWidget);
      expect(find.text(r'$3.20 API cost · 3 recordings'), findsOneWidget);
      expect(find.text('Minutes recorded'), findsOneWidget);
      expect(find.text('3 h 30 min'), findsOneWidget, reason: 'the peak day is labelled');
      expect(find.text('Top tags'), findsOneWidget);
      expect(find.bySemanticsLabel('work, 2 recordings'), findsOneWidget);
      // Q2 #18: chips sit right of the label; a wrapped chip lines up under the first one.
      final label = tester.getRect(find.text('Top tags'));
      final chipLefts = [
        for (final e in find.textContaining(RegExp(r'^(work|ideas)')).evaluate()) tester.getRect(find.byWidget(e.widget)).left,
      ];
      expect(chipLefts, everyElement(greaterThan(label.right)));
      expect(find.bySemanticsLabel(RegExp('old-project')), findsNothing, reason: 'outside the 7 days');
      // The request line sits under the card, just above the tabs.
      await tester.scrollUntilVisible(find.text('30 days'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('Last 7 days · 1 request', skipOffstage: false), findsOneWidget);
      for (final (tab, total, label) in [
        ('30 days', '5 h 32 min', 'Minutes recorded'),
        ('All time', '15 h 32 min', 'Hours recorded per week'),
      ]) {
        await tester.scrollUntilVisible(find.text(tab), 200, scrollable: find.byType(Scrollable).first);
        await tester.tap(find.text(tab));
        await _settle(tester);
        await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
        await _settle(tester);
        expect(tester.takeException(), isNull, reason: tab);
        expect(find.text(total), findsOneWidget, reason: tab);
        expect(find.text(label), findsOneWidget, reason: tab);
      }
      expect(find.bySemanticsLabel('old-project, 1 recording'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('30 days'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('All time, since ', skipOffstage: false), findsOneWidget);
      await _teardown(tester, db);
    });

    testWidgets('speaker_link requests read "Speaker matching" in By task and in activity', (tester) async {
      await _phone(tester);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.runAsync(() async {
        await db.insertUsageLog(
          UsageLogsCompanion.insert(
            operationType: 'speaker_link',
            model: 'gpt-5-mini',
            provider: 'openai',
            costUsd: 0.02,
          ),
        );
      });
      await tester.pumpWidget(_app(const UsageStatsScreen(), db: db));
      await _settle(tester);
      await tester.scrollUntilVisible(find.text('By task'), 200, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('By task'));
      await _settle(tester);
      expect(find.text('Speaker matching', skipOffstage: false), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining('Speaker matching · '),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Speaker matching · gpt-5-mini'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _teardown(tester, db);
    });

    testWidgets('usage at \$10,000 with a deleted recording, text scale 2.0', (tester) async {
      await _phone(tester, width: 320);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.runAsync(() async {
        for (final (op, provider, cost) in [
          ('transcription', 'openai', 6200.0),
          ('summary', 'bedrock', 2799.99),
          ('chat', 'meta', 1000.0),
          ('tagging', 'openai', 0.01),
        ]) {
          await db.insertUsageLog(
            UsageLogsCompanion.insert(
              operationType: op,
              model: 'global.anthropic.claude-sonnet-5-5-very-long-model-identifier',
              provider: provider,
              costUsd: cost,
              recordingId: const Value('deleted-recording-id'),
            ),
          );
        }
      });
      await tester.pumpWidget(_app(const UsageStatsScreen(), db: db, textScale: 2));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text(r'$10,000.00 API cost · 0 recordings'), findsOneWidget);
      expect(find.text('0 min'), findsOneWidget);
      for (var i = 0; i < 30 && find.text('Deleted recording').evaluate().isEmpty; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
        await tester.pump();
      }
      expect(find.text('Deleted recording'), findsWidgets);
      expect(tester.takeException(), isNull);
      await _teardown(tester, db);
    });
  });

  group('auto-tag with nothing it may return (Q1 #2)', () {
    test('tagRunScope: allowed tags only, new tags only with the switch on', () {
      expect(tagRunScope(const SettingsState(configuredTags: [], allowAiSuggestedTags: false)), isNull);
      final allowedOnly = tagRunScope(const SettingsState(configuredTags: ['work'], allowAiSuggestedTags: false))!;
      expect(allowedOnly.allowedTags, ['work']);
      expect(allowedOnly.allowNew, isFalse);
      expect(tagRunScope(const SettingsState(configuredTags: [], allowAiSuggestedTags: true)), (
        allowedTags: null,
        allowNew: true,
      ));
    });

    for (final (name, prefs, shown) in [
      ('auto-tag on, no tags, switch off', <String, Object>{'auto_tag': true, 'allow_ai_suggested_tags': false}, true),
      ('auto-tag on, no tags, switch never set (on by default)', <String, Object>{'auto_tag': true}, false),
      ('an allowed tag', <String, Object>{'auto_tag': true, 'configured_tags': ['work']}, false),
      ('new tags allowed', <String, Object>{'auto_tag': true, 'allow_ai_suggested_tags': true}, false),
      ('auto-tag off', <String, Object>{'auto_tag': false}, false),
    ]) {
      testWidgets('Tags page hint: $name → ${shown ? 'shown' : 'hidden'}', (tester) async {
        SharedPreferences.setMockInitialValues(prefs);
        await _phone(tester);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        await tester.pumpWidget(_app(const TagsPage(), db: db));
        await _settle(tester);
        expect(find.text(autoTagNeedsTagsHint, skipOffstage: false), shown ? findsOneWidget : findsNothing);
        await _teardown(tester, db);
      });
    }

    Future<(_FakeTagService, GlassToasts)> pumpChips(WidgetTester tester, AppDatabase db) async {
      await tester.runAsync(() async {
        await db.insertRecording(RecordingsCompanion.insert(id: 'r1', title: 'Standup', audioFilePath: '/r1.m4a'));
        await db.insertTranscript(
          TranscriptsCompanion.insert(id: 't1', recordingId: 'r1', fullText: 'We planned the sprint.'),
        );
      });
      final fake = _FakeTagService();
      final toasts = GlassToasts();
      await tester.pumpWidget(
        _app(
          GlassToastsScope(
            controller: toasts,
            child: const Scaffold(body: TagChips(recordingId: 'r1', hasTranscript: true)),
          ),
          db: db,
          overrides: [tagServiceProvider.overrideWithValue(fake)],
        ),
      );
      await _settle(tester);
      return (fake, toasts);
    }

    testWidgets('recording page Retag with nothing allowed and the switch off: no call, the Tags page toast', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'auto_tag': true, 'allow_ai_suggested_tags': false, 'data_use_consent': true});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final (fake, toasts) = await pumpChips(tester, db);
      unawaited(tester.state<TagChipsState>(find.byType(TagChips)).runAutoTag());
      await _settle(tester);
      expect(fake.calls, isEmpty);
      expect(toasts.toasts.map((t) => (t.message, t.sub)), [noTagsAllowedMessage]);
      await _teardown(tester, db);
    });

    testWidgets('recording page Retag with allowed tags only: the AI gets them and no new tags', (tester) async {
      SharedPreferences.setMockInitialValues({
        'configured_tags': ['work', 'ideas'],
        'allow_ai_suggested_tags': false,
        'data_use_consent': true,
      });
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final (fake, _) = await pumpChips(tester, db);
      // In the test zone, with _settle letting the database answer (runAsync
      // would wait on the stream queries TagChips opened in this zone).
      unawaited(tester.state<TagChipsState>(find.byType(TagChips)).runAutoTag());
      await _settle(tester);
      expect(fake.calls, hasLength(1));
      expect(fake.calls.single.allowedTags, ['work', 'ideas']);
      expect(fake.calls.single.allowNew, isFalse);
      await _teardown(tester, db);
    });
  });

  group('Q3 worst cases', () {
    testWidgets('#7 the Recommended badge grows with the text and never covers "Connected" (320 dp, 2×)', (tester) async {
      // 1.1.2: the badge is on Google Gemini.
      FlutterSecureStorage.setMockInitialValues({'gemini_api_key': 'AIzaSyTest1234567890abcdefghijklmnop'});
      await _phone(tester, width: 320);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(const ApiKeysPage(), db: db, textScale: 2));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      final badge = tester.getRect(find.text('Recommended'));
      final connected = tester.getRect(find.textContaining('Connected').first);
      expect(badge.height, greaterThan(22), reason: '11 px at 2× needs more than 22');
      expect(badge.bottom, lessThanOrEqualTo(connected.top));
      await _teardown(tester, db);
    });

    testWidgets('1.1.2 QA: Google Gemini, the recommended key, is listed first', (tester) async {
      await _phone(tester);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(const ApiKeysPage(), db: db));
      await _settle(tester);
      final names = ['Google Gemini', 'OpenAI', 'Anthropic', 'OpenRouter', 'AWS Bedrock', 'Meta'];
      final tops = [for (final n in names) tester.getTopLeft(find.text(n)).dy];
      expect(tops, [...tops]..sort(), reason: 'rows top to bottom: $names');
      await _teardown(tester, db);
    });

    testWidgets('1.1.2 QA: Remove takes the key off with an Undo toast; Undo puts it back', (tester) async {
      FlutterSecureStorage.setMockInitialValues({'meta_api_key': 'LLM|meta-test-key-0006'});
      KeyHealth.resetForTest(); // not a load left over from an earlier test
      addTearDown(KeyHealth.resetForTest);
      await _phone(tester, height: 1400); // every row on screen
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final toasts = GlassToasts();
      // The tray sits above the page, so its toasts go to the app's controller.
      await tester.pumpWidget(
        _app(const ApiKeysPage(), db: db, overrides: [glassToastsProvider.overrideWithValue(toasts)]),
      );
      await _settle(tester);
      Finder metaButton(String label) => find.descendant(of: find.widgetWithText(KeyRow, 'Meta'), matching: find.text(label));
      expect(metaButton('Change'), findsOneWidget);

      await tester.tap(metaButton('Change'));
      await _settle(tester);
      expect(find.text('Verify key'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await _settle(tester);
      final removed = toasts.toasts.single;
      expect(removed.message, 'Removed the Meta key');
      expect(removed.undo, isNotNull);
      expect(metaButton('Add key'), findsOneWidget);

      removed.undo!();
      await _settle(tester);
      expect(metaButton('Change'), findsOneWidget);
      expect(await const FlutterSecureStorage().read(key: 'meta_api_key'), 'LLM|meta-test-key-0006');
      await _teardown(tester, db);
    });

    testWidgets('#14 custom model actions move under the text at 2×, so the name keeps the width', (tester) async {
      await _phone(tester, width: 320);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      const m = CustomModel(
        id: 'anthropic/claude-sonnet-5-5-provisioned-throughput',
        displayName: 'Claude Sonnet house model',
        inputPricePerMillion: 3,
        outputPricePerMillion: 15,
      );
      await tester.pumpWidget(
        _app(
          const CustomModelsPage(),
          db: db,
          textScale: 2,
          overrides: [customModelsProvider.overrideWith(() => _FakeCustomModels(const [m]))],
        ),
      );
      await _settle(tester);
      expect(tester.takeException(), isNull);
      final name = tester.getRect(find.text(m.displayName));
      final edit = tester.getRect(find.bySemanticsLabel('Edit ${m.displayName}'));
      expect(edit.top, greaterThanOrEqualTo(name.bottom), reason: 'actions sit below the text');
      await tester.pumpWidget(
        _app(
          const CustomModelsPage(),
          db: db,
          overrides: [customModelsProvider.overrideWith(() => _FakeCustomModels(const [m]))],
        ),
      );
      await _settle(tester);
      final name1 = tester.getRect(find.text(m.displayName));
      final edit1 = tester.getRect(find.bySemanticsLabel('Edit ${m.displayName}'));
      expect(edit1.left, greaterThan(name1.right), reason: 'at 1× they stay inline, as the design');
      await _teardown(tester, db);
    });

    testWidgets('#15 a row title never breaks inside a word (Appearance, 320 dp, 2×)', (tester) async {
      await _phone(tester, width: 320);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(const SettingsScreen(), db: db, textScale: 2));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      final title = find.text('Appearance');
      final style = tester.widget<Text>(title).style!;
      final lineHeight = style.fontSize! * style.height!;
      // One line at 2× (or a little smaller), never two halves of the word.
      expect(tester.getSize(title).height, lessThan(lineHeight * 2 * 1.5));
      expect(tester.getSize(title).height, greaterThan(lineHeight));
      // Multi-word titles still wrap between words at full size.
      await _teardown(tester, db);
    });

    test('a custom model gets the neutral chip badge, never a creature guessed from its id', () {
      final container = ProviderContainer(
        overrides: [
          customModelsProvider.overrideWith(
            () => _FakeCustomModels(const [
              // Q3's worst-case model.
              CustomModel(
                id: 'us.meta.llama5-maverick-400b-instruct-v1:0',
                displayName: 'us.meta.llama5-maverick-400b-instruct-v1:0',
                inputPricePerMillion: 0.0001,
                outputPricePerMillion: 12345.67,
              ),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);
      final custom = container.read(allModelsProvider).firstWhere((m) => m.id == 'us.meta.llama5-maverick-400b-instruct-v1:0');
      expect(ModelCreature.forName('${custom.id} ${custom.displayName}'), ModelCreature.fox, reason: 'the old guess');
      expect(creatureFor(custom), ModelCreature.blob);
      // Built-ins keep their own creatures.
      expect(
        container.read(allModelsProvider).where((m) => m.creature != null && m.creature != ModelCreature.blob),
        isNotEmpty,
      );
    });
  });

  group('help pager', () {
    testWidgets('every page renders at text scale 2.0; Next/Back walk the pages', (tester) async {
      await _phone(tester, width: 320);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(const TutorialScreen(), db: db, textScale: 2));
      await tester.pump();
      expect(_helpTitle(tester), helpPages.first.title);
      expect(find.text('Back'), findsNothing);
      for (var i = 1; i < helpPages.length; i++) {
        await tester.tap(find.text('Next'));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        expect(_helpTitle(tester), helpPages[i].title, reason: 'page $i');
      }
      expect(find.text('Done'), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(seconds: 1));
      expect(_helpTitle(tester), helpPages[helpPages.length - 2].title);
      await _teardown(tester, db);
    });

    testWidgets('a swipe turns the page; a short drag springs back', (tester) async {
      await _phone(tester);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(_app(const TutorialScreen(), db: db));
      await tester.pump();
      final title = find.byKey(TutorialScreen.titleKey);
      await tester.drag(title, const Offset(-40, 0));
      await tester.pump(const Duration(seconds: 1));
      expect(_helpTitle(tester), helpPages[0].title);
      await tester.fling(title, const Offset(-250, 0), 1500);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(seconds: 1));
      expect(_helpTitle(tester), helpPages[1].title);
      // First page rubber-bands: dragging right on page 1 never turns back past it.
      await tester.fling(title, const Offset(300, 0), 1500);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(seconds: 1));
      await tester.fling(title, const Offset(300, 0), 1500);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(seconds: 1));
      expect(_helpTitle(tester), helpPages[0].title);
      await _teardown(tester, db);
    });

    testWidgets('reduced motion: Next cross-fades without sliding', (tester) async {
      await _phone(tester);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: _theme,
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: const TutorialScreen(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Next'));
      await tester.pump();
      expect(_helpTitle(tester), helpPages[1].title);
      await tester.pump(const Duration(seconds: 1));
      await _teardown(tester, db);
    });
  });
}
