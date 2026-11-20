// D19: Home's "Add a key to transcribe" notice stays until a key that can
// turn speech into text is saved (a provider with `speech: true`: OpenAI,
// Gemini, Meta). Summaries-only keys (Anthropic, OpenRouter, Bedrock) leave
// it up. A rejected key shows its own "Fix key" notice instead, and "Add key"
// opens Settings › API keys. Wording is unchanged (D18).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/device_storage.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/home/widgets/home_banners.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

class _FakeSettings extends SettingsNotifier {
  _FakeSettings(this.initial);
  final SettingsState initial;

  @override
  Future<SettingsState> build() async => initial;

  void put(SettingsState s) => state = AsyncData(s);
}

const _title = 'Add a key to transcribe';
const _sub = 'No keys yet. Recording works without one. Add a provider to get transcripts.';

SettingsState _withKeys(Set<ApiProvider> keys) => SettingsState(
      openaiApiKey: keys.contains(ApiProvider.openai) ? 'sk-test-openai-0001' : '',
      anthropicApiKey: keys.contains(ApiProvider.anthropic) ? 'sk-ant-test-0002' : '',
      geminiApiKey: keys.contains(ApiProvider.gemini) ? 'AIza-test-gemini-0003' : '',
      openrouterApiKey: keys.contains(ApiProvider.openrouter) ? 'sk-or-v1-test-0004' : '',
      bedrockApiKey: keys.contains(ApiProvider.bedrock) ? 'bedrock-test-0005' : '',
      metaApiKey: keys.contains(ApiProvider.meta) ? 'meta-test-0006' : '',
      deepgramApiKey: keys.contains(ApiProvider.deepgram) ? 'deepgram-test-0007' : '',
    );

Future<_FakeSettings> _pump(WidgetTester tester, Set<ApiProvider> keys, {bool hasRecordings = true}) async {
  final settings = _FakeSettings(_withKeys(keys));
  final router = GoRouter(routes: [
    GoRoute(
      path: '/',
      builder: (_, _) => Scaffold(body: SafeArea(child: HomeBanners(hasRecordings: hasRecordings))),
    ),
    GoRoute(path: '/settings/:page', builder: (_, s) => Text('settings page ${s.pathParameters['page']}')),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      settingsProvider.overrideWith(() => settings),
      deviceStorageProvider.overrideWith((ref) async => null),
      offlineNoticeProvider.overrideWithValue(null),
    ],
    child: MaterialApp.router(theme: AppTheme.fromMode(HoloThemeId.light), routerConfig: router),
  ));
  await tester.pumpAndSettle();
  return settings;
}

bool _bannerShown() => find.text(_title).evaluate().isNotEmpty;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    KeyHealth.resetForTest();
  });
  tearDown(KeyHealth.resetForTest);

  test('speech-capable providers come from the provider metadata', () {
    expect(ApiProvider.speechProviders, [ApiProvider.openai, ApiProvider.gemini, ApiProvider.meta, ApiProvider.deepgram]);
  });

  group('shows', () {
    final cases = <String, Set<ApiProvider>>{
      'with no keys at all': {},
      'with only an Anthropic key': {ApiProvider.anthropic},
      'with only Bedrock and OpenRouter keys': {ApiProvider.bedrock, ApiProvider.openrouter},
      'with every summaries-only key': {ApiProvider.anthropic, ApiProvider.bedrock, ApiProvider.openrouter},
    };
    for (final c in cases.entries) {
      testWidgets(c.key, (tester) async {
        await _pump(tester, c.value);
        expect(find.text(_title), findsOneWidget);
        expect(find.text(_sub), findsOneWidget, reason: 'D18 wording');
        expect(find.bySemanticsLabel('Add key'), findsOneWidget);
      });
    }
  });

  group('hides', () {
    for (final p in ApiProvider.speechProviders) {
      testWidgets('with a ${p.label} key', (tester) async {
        await _pump(tester, {p});
        expect(_bannerShown(), isFalse);
      });
      testWidgets('with a ${p.label} key next to an Anthropic one', (tester) async {
        await _pump(tester, {p, ApiProvider.anthropic});
        expect(_bannerShown(), isFalse);
      });
    }

    testWidgets('with no recordings yet', (tester) async {
      await _pump(tester, {}, hasRecordings: false);
      expect(_bannerShown(), isFalse);
    });
  });

  testWidgets('saving or removing a speech key updates it live', (tester) async {
    final settings = await _pump(tester, {ApiProvider.anthropic});
    expect(_bannerShown(), isTrue);
    settings.put(_withKeys({ApiProvider.anthropic, ApiProvider.gemini}));
    await tester.pumpAndSettle();
    expect(_bannerShown(), isFalse);
    settings.put(_withKeys({ApiProvider.anthropic}));
    await tester.pumpAndSettle();
    expect(_bannerShown(), isTrue);
  });

  testWidgets('Add key opens Settings › API keys', (tester) async {
    await _pump(tester, {ApiProvider.openrouter});
    await tester.tap(find.bySemanticsLabel('Add key'));
    await tester.pumpAndSettle();
    expect(find.text('settings page ${SettingsPage.keys.name}'), findsOneWidget);
    expect(HoloRoutes.settingsPage(SettingsPage.keys), '/settings/keys');
  });

  group('a rejected key', () {
    testWidgets('a rejected Anthropic key with no speech key shows Fix key, not Add key', (tester) async {
      await KeyHealth.reportRejected(ApiProvider.anthropic,
          statusCode: 401, serverMessage: 'invalid x-api-key', apiKey: 'sk-ant-test-0002');
      await _pump(tester, {ApiProvider.anthropic});
      expect(find.text('Anthropic key stopped working'), findsOneWidget);
      expect(find.bySemanticsLabel('Fix key'), findsOneWidget);
      expect(_bannerShown(), isFalse);
    });

    testWidgets('a rejected OpenAI key shows Fix key only', (tester) async {
      await KeyHealth.reportRejected(ApiProvider.openai,
          statusCode: 401, serverMessage: 'Incorrect API key', apiKey: 'sk-test-openai-0001');
      await _pump(tester, {ApiProvider.openai});
      expect(find.text('OpenAI key stopped working'), findsOneWidget);
      expect(_bannerShown(), isFalse);
    });

    testWidgets('a rejection for a key since replaced no longer applies, so Add key returns', (tester) async {
      // The Anthropic key that was rejected is gone; only a new Bedrock key is
      // saved, which still can't transcribe.
      await KeyHealth.reportRejected(ApiProvider.anthropic,
          statusCode: 401, serverMessage: 'invalid x-api-key', apiKey: 'sk-ant-old-9999');
      await _pump(tester, {ApiProvider.bedrock});
      expect(find.text('Anthropic key stopped working'), findsNothing);
      expect(_bannerShown(), isTrue);
    });
  });
}
