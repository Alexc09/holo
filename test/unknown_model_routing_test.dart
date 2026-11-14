// Emulator QA (1.1.2): a custom model deleted while a chat had it picked was
// sent to OpenAI with its id ("the transcript and question go to a provider
// the user never chose"), the chat chip ignored a new Chat default until a
// force-stop, Report guessed "OpenAI" for a deleted Bedrock model, and a
// failed Suggest tags showed the raw "OpenAIException(400): …" for an
// OpenRouter model. An id holo doesn't know is never sent anywhere.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/widgets/report_ai_tray.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/settings/providers/custom_models_provider.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/providers/transcription_provider.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/widgets/summarize_tray.dart';

import 'screens/harness.dart' show installChannelMocks, loadAppFonts;
import 't1_fake_http.dart';

const _rid = 'r1';
const _tid = 't1';

/// The QA case: a Bedrock custom model the user later deleted.
const _nova = CustomModel(
  id: 'amazon.nova-2-lite',
  displayName: 'Nova 2 Lite',
  inputPricePerMillion: 0.3,
  outputPricePerMillion: 2.5,
  provider: 'bedrock',
);

/// The QA case for Suggest tags: an OpenRouter custom model with a bad id.
const _qa = CustomModel(
  id: 'qa/does-not-exist-123',
  displayName: 'QA model',
  inputPricePerMillion: 1,
  outputPricePerMillion: 1,
  provider: 'openrouter',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = FakeHttp();
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    HttpOverrides.global = http;
  });
  tearDownAll(() => HttpOverrides.global = null);

  late AppDatabase db;
  late ProviderContainer container;

  Future<void> setUpWith({List<CustomModel> custom = const [], Map<String, Object> prefs = const {}}) async {
    SharedPreferences.setMockInitialValues({
      PrefKeys.dataUseConsent: true,
      PrefKeys.customModels: [for (final m in custom) jsonEncode(m.toJson())],
      ...prefs,
    });
    // Every provider has a key: a stray request would go out, not fail early.
    FlutterSecureStorage.setMockInitialValues({
      'openai_api_key': 'sk-test-openai',
      'gemini_api_key': 'AIza${'x' * 35}',
      'bedrock_api_key': 'ABSK-test',
      'openrouter_api_key': 'sk-or-test',
      'anthropic_api_key': 'sk-ant-test',
    });
    KeyHealth.resetForTest();
    installChannelMocks();
    await CustomModelStore.load();
    http.requests.clear();
    http.handler = (_) => FakeReply.json(500, {'error': 'unexpected request'});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    await db.insertRecording(RecordingsCompanion.insert(id: _rid, title: 'Budget sync', audioFilePath: '/r.m4a'));
    await db.insertTranscript(TranscriptsCompanion.insert(id: _tid, recordingId: _rid, fullText: 'We need a budget.'));
    await db.insertSegments([
      TranscriptSegmentsCompanion.insert(
          transcriptId: _tid, speakerId: 'A', speakerLabel: 'Ann', startMs: 0, endMs: 4000, segmentText: 'We need a budget.', orderIndex: 0),
    ]);
  }

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<ChatViewModel> open() async {
    container.listen(chatViewModelProvider(_rid), (_, _) {});
    await container.read(chatViewModelProvider(_rid).future);
    return container.read(chatViewModelProvider(_rid).notifier);
  }

  ChatState state() => container.read(chatViewModelProvider(_rid)).requireValue;
  AIModel model(String id) => AppConstants.availableModels.firstWhere((m) => m.id == id);
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

  group('routing: only models holo knows have a provider', () {
    setUp(() => setUpWith(custom: [_nova]));

    test('built-in and custom models route to their provider; an unknown id routes nowhere', () {
      expect(ChatService.providerOf(AppConstants.defaultChatModel), ApiProvider.gemini);
      expect(ChatService.providerOf(AppConstants.openRouterMuseEmber), ApiProvider.openrouter);
      expect(ChatService.providerOf(_nova.id), ApiProvider.bedrock);
      expect(ChatService.providerOf('qa/does-not-exist-123'), isNull);
      expect(ApiPricing.knownProvider('qa/does-not-exist-123'), isNull);
      for (final m in [...AppConstants.availableModels, ...AppConstants.transcriptionModels]) {
        expect(ApiPricing.knownProvider(m.id), isNotNull, reason: m.id);
      }
    });

    test('a deleted custom model has no provider any more', () async {
      expect(ChatService.providerOf(_nova.id), ApiProvider.bedrock);
      await container.read(customModelsProvider.notifier).remove(_nova.id);
      expect(ChatService.providerOf(_nova.id), isNull);
      // Labels and usage logs may still guess; routing never does.
      expect(ApiPricing.getProvider(_nova.id), 'openai');
    });

    test('ChatService never sends an unknown id: no request, a "Model not found" error', () async {
      final keys = await loadProviderKeys();
      await expectLater(
        ChatService().sendMessage('q', 'ctx', const [], model: 'qa/does-not-exist-123', keys: keys),
        throwsA(isA<ModelNotAvailableException>()),
      );
      expect(() => ChatService().sendMessageStream('q', 'ctx', const [], model: 'gone.model', keys: keys),
          throwsA(isA<ModelNotAvailableException>()));
      expect(http.requests, isEmpty);
      expect(describeAiError(ModelNotAvailableException('x')), 'Model not found');
      expect(summaryFailureText(describeAiError(ModelNotAvailableException('x'))), 'This model isn’t available any more');
    });
  });

  group('chat model chip', () {
    test('a chat with a deleted custom model picked sends nothing and says to pick another model', () async {
      await setUpWith(custom: [_nova]);
      final vm = await open();
      vm.selectModel(const AIModel(id: 'amazon.nova-2-lite-gone', displayName: 'Gone', provider: 'bedrock'));
      await vm.sendMessage('What was the budget?');
      expect(http.requests, isEmpty, reason: 'never sent to OpenAI or anywhere');
      expect(state().errorTitle, 'This model isn’t available any more');
      expect(state().errorDetail, 'Pick another model and try again.');
      expect(state().unansweredIds, hasLength(1), reason: 'the question stays, Not answered');
    });

    test('deleting the picked custom model moves the chat to the Chat default', () async {
      await setUpWith(custom: [_nova]);
      final vm = await open();
      vm.selectModel(container.read(allModelsProvider).firstWhere((m) => m.id == _nova.id));
      expect(state().selectedModel.id, _nova.id);
      await container.read(customModelsProvider.notifier).remove(_nova.id);
      await settle();
      expect(state().selectedModel.id, AppConstants.defaultChatModel);
    });

    test('a new Chat default applies to an open chat until the user picks a model there', () async {
      await setUpWith();
      await container.read(settingsProvider.future);
      await open();
      expect(state().selectedModel.id, AppConstants.defaultChatModel);
      final settings = container.read(settingsProvider.notifier);
      await settings.saveModel(PrefKeys.defaultChatModel, AppConstants.openRouterMuseEmber);
      await settle();
      expect(state().selectedModel.id, AppConstants.openRouterMuseEmber, reason: 'no force-stop needed');

      final vm = container.read(chatViewModelProvider(_rid).notifier);
      final picked = AppConstants.availableModels.firstWhere((m) => m.id != AppConstants.openRouterMuseEmber && m.id != AppConstants.defaultChatModel);
      vm.selectModel(picked);
      await settings.saveModel(PrefKeys.defaultChatModel, AppConstants.defaultChatModel);
      await settle();
      expect(state().selectedModel.id, picked.id, reason: 'a model picked in the chat stays');
    });

    test('a known model still sends to its own provider', () async {
      await setUpWith();
      final vm = await open();
      vm.selectModel(model(AppConstants.openRouterMuseEmber));
      http.handler = (_) => FakeReply.sse(const ['Forty.'], promptTokens: 10, completionTokens: 2);
      await vm.sendMessage('q');
      expect(http.requests.single.uri.host, 'openrouter.ai');
    });
  });

  group('Report', () {
    setUp(() => setUpWith(custom: [_nova]));

    test('names the real provider, or "Unknown provider" for a deleted model; never a guessed OpenAI', () async {
      expect(reportProviderLabel(_nova.id), 'AWS Bedrock');
      expect(reportProviderLabel(AppConstants.defaultChatModel), 'Google Gemini');
      await container.read(customModelsProvider.notifier).remove(_nova.id);
      expect(reportProviderLabel(_nova.id), 'Unknown provider');
      expect(reportProviderLabel(''), 'Unknown provider');
    });
  });

  group('Suggest tags / Retag failures', () {
    setUp(() => setUpWith(custom: [_qa]));

    test('an OpenRouter 400 for a bad id names OpenRouter, in plain words, never the exception', () {
      final text = tagFailureText(
        OpenAIException('qa/does-not-exist-123 is not a valid model ID', statusCode: 400),
        _qa.id,
      );
      expect(text, 'OpenRouter doesn’t recognise this model. Check the ID “qa/does-not-exist-123” in Settings › Custom models.');
      expect(text, isNot(contains('Exception')));
      expect(text, isNot(contains('OpenAI')));
    });

    test('a tag model holo no longer knows says so; other failures use the chat wording without "Retry"', () {
      expect(tagFailureText(ModelNotAvailableException('gone'), 'gone'),
          'This model isn’t available any more. Pick another model and try again.');
      expect(tagFailureText(MissingKeyException(ApiProvider.gemini), AppConstants.defaultTagModel),
          'No Gemini key yet. Add one in Settings › API keys.');
    });

    test('Retag with a tag model holo no longer knows stops before any request', () async {
      await container.read(settingsProvider.notifier).saveTagModel('gone/model');
      await container.read(retagProvider.notifier).startRetag();
      expect(container.read(retagProvider).error, 'This model isn’t available any more. Pick another tag model first');
      expect(http.requests, isEmpty);
    });
  });

  group('Summarize tray', () {
    testWidgets('the model step has the provider headings of the model menus', (tester) async {
      await tester.runAsync(() => setUpWith());
      await loadAppFonts();
      final data = TranscriptData(
        transcript: Transcript(id: _tid, recordingId: _rid, fullText: 'We need a budget.', createdAt: DateTime(2026, 11, 12), summaryStatus: SummaryStatus.idle),
        segments: const [],
      );
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showSummarizeTray(context, ref, recordingId: _rid, data: data),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.runAsync(() => container.read(settingsProvider.future));
      await tester.tap(find.text('open'));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(settle);
        await tester.pump(const Duration(milliseconds: 50));
      }
      final headings = tester.widgetList<RichSelectGroupHeading>(find.byType(RichSelectGroupHeading)).map((h) => h.label).toList();
      final menuGroups = [
        for (final it in modelSelectItems(container.read(allModelsProvider)))
          if (it.group != null) it.group!,
      ].fold<List<String>>([], (out, g) => out.isEmpty || out.last != g ? (out..add(g)) : out);
      expect(headings, menuGroups, reason: 'same groups, same order as the chat and Settings menus');
      expect(headings, containsAll(['Anthropic', 'Bedrock']));
    });

    // Old-Android QA note C: the tray opened at the top of the list, so a
    // default model far down it was off-screen.
    testWidgets('opens with the selected model scrolled into view', (tester) async {
      await tester.runAsync(() => setUpWith());
      await loadAppFonts();
      tester.view.physicalSize = const Size(412 * 3, 760 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final last = modelSelectItems(container.read(allModelsProvider)).last.value;
      await tester.runAsync(() => container.read(settingsProvider.notifier).saveModel(PrefKeys.defaultSummaryModel, last.id));
      final data = TranscriptData(
        transcript: Transcript(id: _tid, recordingId: _rid, fullText: 'We need a budget.', createdAt: DateTime(2026, 11, 12), summaryStatus: SummaryStatus.idle),
        segments: const [],
      );
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showSummarizeTray(context, ref, recordingId: _rid, data: data),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.runAsync(() => container.read(settingsProvider.future));
      await tester.tap(find.text('open'));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(settle);
        await tester.pump(const Duration(milliseconds: 50));
      }
      final row = find.text(last.displayName).last;
      final list = find.ancestor(of: row, matching: find.byType(Scrollable)).first;
      final viewport = tester.getRect(list);
      final r = tester.getRect(row);
      expect(tester.state<ScrollableState>(list).position.maxScrollExtent, greaterThan(0), reason: 'the list overflows');
      expect(r.top >= viewport.top && r.bottom <= viewport.bottom, isTrue, reason: '$r inside $viewport');
    });
  });
}
