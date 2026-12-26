// Custom models (2026-11-10):
// - a settings import refreshes the custom-model list and the defaults that
//   point at imported models at once (no restart);
// - a custom model's price bubble says "Price you entered";
// - the Bedrock ID hint is not a built-in and is accepted;
// - Save tests the model first (success / failure + Save anyway / missing key
//   / timeout; editing without an ID or provider change sends nothing);
// - an OpenRouter model's empty price fields are filled from OpenRouter's
//   list (never over typed prices; "not listed"; offline is silent).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/openrouter_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/settings/providers/custom_models_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/widgets/custom_model_tray.dart';
import 'package:holo/features/settings/widgets/model_select.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

const _nova = 'global.amazon.nova-2-lite-v1:0';
const _qwen = 'qwen/qwen3-235b';

String _stored(String id, String name, {String provider = 'bedrock'}) =>
    jsonEncode({'id': id, 'name': name, 'input': 1.0, 'output': 2.0, 'provider': provider});

/// What the tray completed with.
class _Tray {
  bool closed = false;
  CustomModel? saved;
}

Future<void> _frames(WidgetTester tester, [int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<_Tray> _open(
  WidgetTester tester, {
  CustomModel? initial,
  ModelCheck? check,
  Duration checkTimeout = const Duration(seconds: 20),
  PriceLookup? lookup,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final t = _Tray();
  await tester.pumpWidget(ProviderScope(
    child: MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.light),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => openCustomModelTray(
              context,
              initial: initial,
              customIds: {if (initial != null) initial.id},
              builtInIds: {for (final m in AppConstants.availableModels) m.id},
              check: check,
              checkTimeout: checkTimeout,
              lookupPrices: lookup,
            ).then((m) {
              t.closed = true;
              t.saved = m;
            }),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await _frames(tester);
  return t;
}

/// Step 1: provider, ID (when given), Next.
Future<void> _idStep(WidgetTester tester, {String? id, bool openRouter = false}) async {
  if (openRouter) {
    await tester.tap(find.text('OpenRouter'));
    await _frames(tester, 4);
  }
  if (id != null) await tester.enterText(find.byType(TextField).first, id);
  await tester.tap(find.text('Next'));
  await _frames(tester);
  expect(find.byType(TextField), findsNWidgets(2), reason: 'on the Prices step');
}

String _field(WidgetTester tester, int i) => tester.widget<TextField>(find.byType(TextField).at(i)).controller!.text;

Future<void> _tapSave(WidgetTester tester, [String label = 'Save model']) async {
  await tester.tap(find.text(label));
  await _frames(tester, 4);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    CustomModelStore.setForTest(const []);
  });

  group('settings import', () {
    test('imported custom models and a default pointing at one show at once, no restart', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      await CustomModelStore.load();
      expect(c.read(customModelsProvider), isEmpty);
      await c.read(settingsProvider.future);

      await BackupService().applySettingsMap({
        'custom_models': [_stored(_nova, 'Nova 2 Lite'), _stored(_qwen, 'Qwen', provider: 'openrouter')],
        'default_summary_model': _qwen,
      });
      // What Settings › Storage › Import does next.
      c.invalidate(settingsProvider);
      c.invalidate(customModelsProvider);

      expect(c.read(customModelsProvider).map((m) => m.id), [_nova, _qwen]);
      final s = await c.read(settingsProvider.future);
      expect(s.defaultSummaryModel, _qwen);
      final picked = resolveModel(c.read(allModelsProvider), s.defaultSummaryModel, AppConstants.defaultSummaryModel);
      expect(picked.id, _qwen);
      expect(picked.provider, 'openrouter');
    });
  });

  group('copy', () {
    test('a custom model\'s price bubble says "Price you entered"; built-in OpenRouter keeps its note', () {
      CustomModelStore.setForTest(const [
        CustomModel(id: _qwen, displayName: 'Qwen', inputPricePerMillion: 0.2, outputPricePerMillion: 0.8, provider: 'openrouter'),
        CustomModel(id: _nova, displayName: 'Nova', inputPricePerMillion: 0.3, outputPricePerMillion: 2.5),
      ]);
      for (final id in [_qwen, _nova]) {
        final m = AIModel(id: id, displayName: id, provider: CustomModelStore.providerOf(id)!);
        expect(richSelectPriceLines(m.displayName, modelPrice(m))!.note, 'Price you entered');
      }
      final builtIn = AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openRouterMistralLarge);
      expect(richSelectPriceLines(builtIn.displayName, modelPrice(builtIn))!.note, 'Price set by OpenRouter');
    });

    test('a custom model holo has since built in is listed once, at holo\'s price; one at the user\'s address stays', () {
      const id = AppConstants.openRouterDeepSeek;
      CustomModel mine(String id, String provider, {String? baseUrl}) => CustomModel(
          id: id, displayName: 'Mine', inputPricePerMillion: 9, outputPricePerMillion: 9, provider: provider, baseUrl: baseUrl);
      CustomModelStore.setForTest([
        mine(id, 'openrouter'),
        mine(AppConstants.bedrockFable, 'bedrock'),
        mine(_qwen, 'openrouter'),
        mine(AppConstants.openAiTextModel, 'openai_compatible', baseUrl: 'https://models.example.com/v1'),
      ]);
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final all = c.read(allModelsProvider);
      final shown = [for (final m in all) if (m.displayName == 'Mine') m.id];
      expect(shown, [_qwen, AppConstants.openAiTextModel]);
      final builtIn = all.singleWhere((m) => m.id == id);
      expect(modelPrice(builtIn)!.note, 'Price set by OpenRouter');
      expect(c.read(customModelsProvider), hasLength(4), reason: 'the saved models stay');
    });

    test('the Bedrock ID hint is a real, non-built-in ID that passes validation', () {
      final copy = customModelCopy(CustomModel.providerBedrock);
      final hint = copy.idHint.replaceFirst('e.g. ', '');
      expect(hint, _nova);
      final builtIn = {for (final m in AppConstants.availableModels) m.id};
      expect(validateModelId(hint, customIds: const {}, builtInIds: builtIn), isNull);
      expect(copy.idNote, contains('inference profile ID'));
      expect(copy.idNote, isNot(contains('rejects in-region')));
    });
  });

  group('ChatService.checkModel', () {
    test('missing key throws MissingKeyException without a request', () async {
      await expectLater(
        ChatService().checkModel(_qwen, ApiProvider.openrouter, ProviderKeys.none),
        throwsA(isA<MissingKeyException>().having((e) => e.provider, 'provider', ApiProvider.openrouter)),
      );
    });

    test('OpenRouter: one small "Reply with OK" request; an error carries OpenRouter\'s words', () async {
      const key = 'sk-or-v1-check000000000000000000';
      var fail = false;
      final adapter = _FakeAdapter((o) => fail
          ? _json(400, {
              'error': {'message': 'qwen/qwen3-235b is not a valid model ID', 'code': 400}
            })
          : _json(200, {
              'choices': [
                {
                  'message': {'role': 'assistant', 'content': 'OK'}
                }
              ],
              'usage': {'prompt_tokens': 20, 'completion_tokens': 1},
            }));
      // Same key → same shared Dio as the client checkModel builds.
      OpenRouterClient(apiKey: key).dio.httpClientAdapter = adapter;
      const keys = ProviderKeys(openrouter: key);

      await ChatService().checkModel(_qwen, ApiProvider.openrouter, keys);
      final body = adapter.requests.single.data as Map<String, dynamic>;
      expect(body['model'], _qwen);
      expect(body['max_tokens'], ChatService.checkMaxTokens);
      expect(body['messages'], [
        {'role': 'system', 'content': ChatService.systemPrompt('')},
        {'role': 'user', 'content': 'Reply with OK'},
      ]);

      fail = true;
      Object? error;
      try {
        await ChatService().checkModel(_qwen, ApiProvider.openrouter, keys);
      } catch (e) {
        error = e;
      }
      expect(error, isA<OpenAIException>());
      expect(checkFailureText(error!, const Duration(seconds: 20)), contains('is not a valid model ID'));
    });

    test('failure text: Bedrock message (+ hint), timeout', () {
      expect(checkFailureText(BedrockException('The provided model identifier is invalid.', statusCode: 400), const Duration(seconds: 20)),
          'The provided model identifier is invalid.');
      expect(checkFailureText(TimeoutException('x'), const Duration(seconds: 20)), 'No reply within 20 seconds.');
    });
  });

  group('test on Save', () {
    testWidgets('success: "Checking the model…" while it runs, then saved', (tester) async {
      final pending = Completer<void>();
      final checked = <CustomModel>[];
      final t = await _open(tester, check: (m) {
        checked.add(m);
        return pending.future;
      });
      await _idStep(tester, id: _nova);
      await _tapSave(tester);
      expect(checked.single.id, _nova);
      expect(find.text('Checking the model…'), findsOneWidget);
      expect(t.closed, isFalse);
      pending.complete();
      await _frames(tester);
      expect(t.saved?.id, _nova);
      expect(t.saved?.provider, 'bedrock');
    });

    testWidgets('failure: provider message shown, not saved; Save anyway saves', (tester) async {
      final t = await _open(tester,
          check: (m) async => throw BedrockException('The provided model identifier is invalid.', statusCode: 400));
      await _idStep(tester, id: _nova);
      await _tapSave(tester);
      expect(find.text('This model didn’t answer a chat request: The provided model identifier is invalid.'), findsOneWidget);
      expect(find.text('Edit'), findsOneWidget);
      expect(t.closed, isFalse);
      await _tapSave(tester, 'Save anyway');
      await _frames(tester);
      expect(t.saved?.id, _nova);
    });

    testWidgets('failure: Edit goes back to the ID step', (tester) async {
      final t = await _open(tester, check: (m) async => throw OpenAIException('No endpoints found', statusCode: 404));
      await _idStep(tester, id: _qwen, openRouter: true);
      await _tapSave(tester);
      expect(find.textContaining('No endpoints found'), findsOneWidget);
      await tester.tap(find.text('Edit'));
      await _frames(tester);
      expect(find.text('Next'), findsOneWidget);
      expect(t.closed, isFalse);
    });

    testWidgets('missing key: says where to add it; Save without testing saves', (tester) async {
      final t = await _open(tester, check: (m) async => throw MissingKeyException(ApiProvider.openrouter));
      await _idStep(tester, id: _qwen, openRouter: true);
      await _tapSave(tester);
      expect(find.text('Add your OpenRouter key in Settings › API keys to test this model.'), findsOneWidget);
      expect(t.closed, isFalse);
      await _tapSave(tester, 'Save without testing');
      await _frames(tester);
      expect(t.saved?.id, _qwen);
      expect(t.saved?.provider, 'openrouter');
    });

    testWidgets('timeout: no reply in time is a failure', (tester) async {
      final t = await _open(tester, check: (m) => Completer<void>().future, checkTimeout: const Duration(seconds: 2));
      await _idStep(tester, id: _nova);
      await _tapSave(tester);
      await tester.pump(const Duration(seconds: 3));
      await _frames(tester, 4);
      expect(find.text('This model didn’t answer a chat request: No reply within 2 seconds.'), findsOneWidget);
      expect(t.closed, isFalse);
    });

    testWidgets('editing without changing the ID or provider sends no request', (tester) async {
      var calls = 0;
      const initial = CustomModel(id: _nova, displayName: 'Nova', inputPricePerMillion: 1, outputPricePerMillion: 2);
      final t = await _open(tester, initial: initial, check: (m) async => calls++);
      await tester.enterText(find.byType(TextField).at(1), 'Nova Lite');
      await _idStep(tester);
      await _tapSave(tester);
      await _frames(tester);
      expect(calls, 0);
      expect(t.saved?.displayName, 'Nova Lite');
    });

    testWidgets('editing with a new ID tests it again', (tester) async {
      var calls = 0;
      const initial = CustomModel(id: _nova, displayName: 'Nova', inputPricePerMillion: 1, outputPricePerMillion: 2);
      final t = await _open(tester, initial: initial, check: (m) async => calls++);
      await _idStep(tester, id: 'global.amazon.nova-2-pro-v1:0');
      await _tapSave(tester);
      await _frames(tester);
      expect(calls, 1);
      expect(t.saved?.id, 'global.amazon.nova-2-pro-v1:0');
    });
  });

  group('OpenRouter prices', () {
    testWidgets('empty fields are filled from OpenRouter', (tester) async {
      final asked = <String>[];
      await _open(tester, lookup: (id) async {
        asked.add(id);
        return (0.2, 0.8);
      });
      await _idStep(tester, id: _qwen, openRouter: true);
      expect(asked, [_qwen]);
      expect(_field(tester, 0), '0.2');
      expect(_field(tester, 1), '0.8');
      expect(find.text('Prices filled from OpenRouter.'), findsOneWidget);
    });

    testWidgets('typed prices are never overwritten; "Use OpenRouter prices" offers them', (tester) async {
      const initial = CustomModel(
          id: _qwen, displayName: 'Qwen', inputPricePerMillion: 1, outputPricePerMillion: 2, provider: 'openrouter');
      await _open(tester, initial: initial, lookup: (id) async => (0.2, 0.8));
      await _idStep(tester);
      expect(_field(tester, 0), '1');
      expect(_field(tester, 1), '2');
      expect(find.text('Prices filled from OpenRouter.'), findsNothing);
      await tester.tap(find.text('Use OpenRouter prices'));
      await _frames(tester, 4);
      expect(_field(tester, 0), '0.2');
      expect(_field(tester, 1), '0.8');
      expect(find.text('Use OpenRouter prices'), findsNothing);
    });

    testWidgets('typed prices equal to OpenRouter\'s: nothing offered', (tester) async {
      const initial = CustomModel(
          id: _qwen, displayName: 'Qwen', inputPricePerMillion: 0.2, outputPricePerMillion: 0.8, provider: 'openrouter');
      await _open(tester, initial: initial, lookup: (id) async => (0.2, 0.8));
      await _idStep(tester);
      expect(find.text('Use OpenRouter prices'), findsNothing);
    });

    testWidgets('not listed: says so quietly', (tester) async {
      await _open(tester, lookup: (id) async => null);
      await _idStep(tester, id: _qwen, openRouter: true);
      expect(find.text('OpenRouter doesn’t list this model.'), findsOneWidget);
      expect(_field(tester, 0), '');
    });

    testWidgets('offline: nothing shown, fields stay empty', (tester) async {
      await _open(tester, lookup: (id) async => throw const SocketException('Failed host lookup'));
      await _idStep(tester, id: _qwen, openRouter: true);
      expect(find.textContaining('OpenRouter doesn'), findsNothing);
      expect(find.textContaining('Prices filled'), findsNothing);
      expect(_field(tester, 0), '');
    });

    testWidgets('Bedrock models are not looked up; the hint says where Bedrock prices are', (tester) async {
      var calls = 0;
      await _open(tester, lookup: (id) async {
        calls++;
        return (1.0, 2.0);
      });
      await _idStep(tester, id: _nova);
      expect(calls, 0);
      expect(find.text('Find prices at aws.amazon.com/bedrock/pricing'), findsOneWidget);
    });

    testWidgets('OpenRouter models get no Bedrock price hint', (tester) async {
      await _open(tester, lookup: (id) async => (0.2, 0.8));
      await _idStep(tester, id: _qwen, openRouter: true);
      expect(find.textContaining('aws.amazon.com'), findsNothing);
    });

    test('per-token prices become per-1M, and the no-key client sends no Authorization header', () async {
      final adapter = _FakeAdapter((o) => _json(200, {
            'data': [
              {
                'id': _qwen,
                'name': 'Qwen3 235B',
                'pricing': {'prompt': '0.000003', 'completion': '0.000015'},
              },
            ],
          }));
      final client = OpenRouterClient(apiKey: '');
      client.dio.httpClientAdapter = adapter;
      final rates = await client.fetchModelPricing(_qwen);
      expect(adapter.requests.single.uri.toString(), 'https://openrouter.ai/api/v1/models');
      expect(adapter.requests.single.headers.containsKey('Authorization'), isFalse);
      expect(formatPrice(rates!.$1), '3');
      expect(formatPrice(rates.$2), '15');
      expect(await client.fetchModelPricing('nope/none'), isNull);
    });
  });
}
