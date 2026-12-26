// QA (settings) chat bugs: every failed chat send says why, in plain
// words naming the model's provider (never the raw exception), and a failed
// question stays in the chat marked "Not answered" with a Retry that sends
// it again in place (no pile of duplicates, no unanswered turns in the
// history the model sees).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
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
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/app_harness.dart';
import 'support/seed.dart';

const _rid = 'r1';
const _tid = 't1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();

  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    mockStorage(prefs: {PrefKeys.dataUseConsent: true}, keys: {'openai_api_key': 'sk-test-openai'});
    http.reset();
    db = memoryDb();
    container = dbContainer(db);
    await seedRecording(db, _rid, title: 'Budget sync', audioPath: '/r.m4a');
    await seedTranscript(db, _rid, id: _tid, lines: [('A', 'Ann', 0, 4000, 'We need a budget.')]);
  });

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
  AIModel openRouterModel() => AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openRouterMistralLarge);

  // QA fix1 re-test: sends marked "Not answered" with no toast. Every send
  // that ends without an answer gives exactly one new error.
  group('no silent endings', () {
    test('a stream that ends with no text is a failure, not an empty answer', () async {
      http.handler = (_) => FakeReply.sse(const [], promptTokens: 12, completionTokens: 0);
      final vm = await open();
      await vm.sendMessage('q');
      expect(state().messages.map((m) => m.role), ['user'], reason: 'no empty answer row');
      expect(state().unansweredIds, hasLength(1));
      expect(state().errorTitle, 'The model returned no answer');
      expect(state().errorDetail, 'Try again or pick another model.');
      expect(state().errorSeq, greaterThan(0));
      expect(state().errorFix, ChatErrorFix.retry);
    });

    // 1.1.2: a refusal or an empty reply never shows an empty bubble.
    for (final (name, pieces) in [
      ('only spaces and line breaks', const ['  ', '\n\n', ' ']),
      ('only citation markers', const ['[#1]', ' [#2]']),
    ]) {
      test('an answer with $name is "no answer", with Retry, and no empty bubble', () async {
        http.handler = (_) => FakeReply.sse(pieces, promptTokens: 12, completionTokens: 3);
        final vm = await open();
        await vm.sendMessage('q');
        expect(state().messages.map((m) => m.role), ['user'], reason: 'no empty answer row');
        expect(state().unansweredIds, hasLength(1));
        expect(state().errorTitle, 'The model returned no answer');
        expect(state().errorDetail, 'Try again or pick another model.');
        expect(state().errorFix, ChatErrorFix.retry);
      });
    }

    test('an OpenAI refusal (refusal text, no content) says the model declined, not an empty bubble', () async {
      http.handler = (_) => FakeReply(200,
          body: 'data: ${jsonEncode({
                'choices': [
                  {'delta': {'refusal': 'I can’t help with that.'}}
                ]
              })}\n\ndata: [DONE]\n\n',
          contentType: 'text/event-stream');
      final vm = await open();
      await vm.sendMessage('q');
      expect(state().messages.map((m) => m.role), ['user']);
      expect(state().errorTitle, 'The model declined to answer');
      expect(state().errorDetail, 'Try asking another way.');
      expect(state().errorFix, isNull);
    });

    test('an error number never repeats after the chat is rebuilt (Transcribe again)', () async {
      final vm = await open();
      vm.selectModel(openRouterModel());
      await vm.sendMessage('q1');
      final first = state().errorSeq;
      container.invalidate(chatViewModelProvider(_rid));
      final again = await open();
      again.selectModel(openRouterModel());
      await again.sendMessage('q2');
      expect(state().errorSeq, isNot(first), reason: 'the screen toasts when the number changes');
    });

    test('a dropped connection offers Retry (an action toast a stray tap can’t close)', () async {
      http.handler = (_) => throw const SocketException('Connection reset by peer');
      final vm = await open();
      await vm.sendMessage('q');
      expect(state().errorTitle, 'No connection');
      expect(state().errorFix, ChatErrorFix.retry);
    });
  });

  group('every failed send gives feedback', () {
    test('three sends with no key fail three times, each a new error the screen can toast', () async {
      final vm = await open();
      vm.selectModel(openRouterModel());
      final seqs = <int>[];
      for (final q in ['q1', 'q2', 'q3']) {
        await vm.sendMessage(q);
        expect(state().error, 'No API key');
        seqs.add(state().errorSeq);
      }
      expect(seqs.toSet(), hasLength(3), reason: 'the same reason three times is still three failures');
      expect(http.requests, isEmpty);
    });

    test('the missing-key message names the provider', () async {
      final vm = await open();
      vm.selectModel(openRouterModel());
      await vm.sendMessage('q1');
      expect(state().errorTitle, 'No OpenRouter key yet');
      expect(state().errorDetail, 'Add one in Settings › API keys, then tap Retry.');
    });
  });

  group('failed questions are marked, and Retry sends them again in place', () {
    test('a failed question is "not answered"; one in flight is not', () async {
      final vm = await open();
      vm.selectModel(openRouterModel());
      await vm.sendMessage('q1');
      final q1 = state().messages.single;
      expect(state().unansweredIds, {q1.id});
    });

    test('Retry replaces the failed question instead of adding another', () async {
      final vm = await open();
      vm.selectModel(openRouterModel());
      await vm.sendMessage('q1');
      await vm.sendMessage('q2');
      expect(state().unansweredIds, hasLength(2));

      // The key is fixed by switching to a model whose key is saved.
      vm.selectModel(AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openAiTextModel));
      http.handler = (_) => FakeReply.sse(['Answer one.'], promptTokens: 10, completionTokens: 3);
      final q1 = state().messages.firstWhere((m) => m.content == 'q1');
      await vm.retry(q1);

      final rows = await db.getChatMessages(_rid);
      expect(rows.map((m) => (m.role, m.content)), [('user', 'q2'), ('user', 'q1'), ('assistant', 'Answer one.')]);
      expect(state().unansweredIds, {rows.first.id}, reason: 'q2 is still waiting for its Retry');
      expect(state().error, isNull);
    });

    test('unanswered questions are left out of the history the model sees', () async {
      final vm = await open();
      vm.selectModel(openRouterModel());
      await vm.sendMessage('lost question');
      vm.selectModel(AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openAiTextModel));
      http.handler = (_) => FakeReply.sse(['Fine.'], promptTokens: 10, completionTokens: 1);
      await vm.sendMessage('new question');
      final sent = (http.requests.last.json['messages'] as List).cast<Map>();
      expect(sent.where((m) => m['role'] == 'user').map((m) => m['content']), ['new question']);
    });
  });

  group('one question at a time', () {
    test('two sends at the same moment ask once, and the next question goes out', () async {
      final vm = await open();
      vm.selectModel(AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openAiTextModel));
      http.handler = (_) => FakeReply.sse(['Answer.'], promptTokens: 10, completionTokens: 3);
      await Future.wait([vm.sendMessage('q1'), vm.sendMessage('q1')]);
      expect(http.requests, hasLength(1));
      expect((await db.getChatMessages(_rid)).map((m) => m.role), ['user', 'assistant']);
      await vm.sendMessage('q2');
      expect(http.requests, hasLength(2));
    });

    test('a send that failed, or had nothing to send, doesn’t block the next one', () async {
      final vm = await open();
      await vm.sendMessage('  ');
      vm.selectModel(openRouterModel()); // no key
      await vm.sendMessage('q1');
      vm.selectModel(AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openAiTextModel));
      http.handler = (_) => FakeReply.sse(['Answer.'], promptTokens: 10, completionTokens: 3);
      await vm.sendMessage('q2');
      expect(http.requests, hasLength(1));
    });

    test('Retry while a question is being sent keeps the unanswered one', () async {
      final vm = await open();
      vm.selectModel(openRouterModel());
      await vm.sendMessage('q1');
      vm.selectModel(AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openAiTextModel));
      http.handler = (_) => FakeReply.sse(['Answer.'], promptTokens: 10, completionTokens: 3);
      final q1 = state().messages.single;
      await Future.wait([vm.sendMessage('q2'), vm.retry(q1)]);
      expect(http.requests, hasLength(1));
      expect((await db.getChatMessages(_rid)).map((m) => m.content), ['q1', 'q2', 'Answer.']);
    });
  });

  group('a rejected key is worded plainly, for the right provider', () {
    test('an OpenRouter 401 says OpenRouter, with no exception text', () async {
      FlutterSecureStorage.setMockInitialValues({'openrouter_api_key': 'sk-or-v1-fake'});
      http.handler = (_) => FakeReply.json(401, {
            'error': {'message': 'No auth credentials found', 'code': 401}
          });
      final vm = await open();
      vm.selectModel(openRouterModel());
      await vm.sendMessage('q');
      expect(state().error, 'Key rejected');
      expect(state().errorTitle, 'OpenRouter rejected your key');
      expect(state().errorDetail, 'Update it in Settings › API keys, then tap Retry.');
      for (final text in [state().errorTitle!, state().errorDetail!]) {
        expect(text, isNot(contains('Exception')));
        expect(text, isNot(contains('OpenAI')));
        expect(text, isNot(contains('401')));
      }
    });
  });

  group('a made-up custom model is named, with a way to fix it', () {
    tearDown(() => CustomModelStore.setForTest(const []));

    test('OpenRouter 400 "not a valid model ID" (streamed error body) names the model', () async {
      const id = 'qa-fake/made-up-model-1';
      // In prefs: the custom-models provider reloads the store from them.
      const fake = CustomModel(id: id, displayName: 'Fake', inputPricePerMillion: 0, outputPricePerMillion: 0, provider: 'openrouter');
      SharedPreferences.setMockInitialValues({
        PrefKeys.dataUseConsent: true,
        PrefKeys.customModels: [jsonEncode(fake.toJson())],
      });
      await CustomModelStore.load();
      FlutterSecureStorage.setMockInitialValues({'openrouter_api_key': 'sk-or-v1-real'});
      http.handler = (_) => FakeReply.json(400, {
            'error': {'message': '$id is not a valid model ID', 'code': 400}
          });
      final vm = await open();
      vm.selectModel(const AIModel(id: id, displayName: 'Fake', provider: 'openrouter'));
      await vm.sendMessage('Hey');
      expect(state().error, 'Model not found');
      expect(state().errorTitle, 'OpenRouter doesn’t recognise this model');
      expect(state().errorDetail, 'Check the ID “$id” in Settings › Custom models.');
      expect(state().errorFix, ChatErrorFix.customModels);
    });

    test('a built-in model that isn’t found asks for another model, no custom-models action', () {
      final f = ChatViewModel.describeFailure(
        OpenAIException('x is not a valid model ID', statusCode: 400),
        ApiProvider.openrouter,
        modelId: AppConstants.openRouterMistralLarge,
      );
      expect(f.title, 'OpenRouter doesn’t recognise this model');
      expect(f.detail, 'Pick another model and try again.');
      expect(f.fix, isNull);
    });
  });

  group('describeFailure', () {
    String title(Object e, [ApiProvider p = ApiProvider.openrouter]) => ChatViewModel.describeFailure(e, p).title;
    String detail(Object e, [ApiProvider p = ApiProvider.openrouter]) => ChatViewModel.describeFailure(e, p).detail;

    test('covers the common failures in plain words', () {
      expect(title(OpenAIException('bad key', statusCode: 401)), 'OpenRouter rejected your key');
      expect(title(MissingKeyException(ApiProvider.gemini), ApiProvider.gemini), 'No Gemini key yet');
      expect(title(const SocketException('Failed host lookup')), 'No connection');
      expect(detail(const SocketException('Failed host lookup')), 'Check your connection and try again.');
      expect(
        title(DioException(requestOptions: RequestOptions(), type: DioExceptionType.connectionError)),
        'No connection',
      );
      expect(title(OpenAIException('Rate limit reached', statusCode: 429, isRetryable: true)), 'OpenRouter is busy right now');
      expect(detail(OpenAIException('Rate limit reached', statusCode: 429, isRetryable: true)), 'Try again in a minute.');
      expect(title(OpenAIException('upstream', statusCode: 502, isRetryable: true)), 'OpenRouter had a problem on its side');
      expect(detail(OpenAIException('upstream', statusCode: 502, isRetryable: true)), 'Try again in a few minutes.');
      expect(title(TimeoutException('slow')), 'OpenRouter took too long to answer');
    });

    test('never shows raw exception text', () {
      final raw = OpenAIException(
        'This exception was thrown because the response has a status code of 418 and RequestOptions.validateStatus was configured',
        statusCode: 418,
      );
      final f = ChatViewModel.describeFailure(raw, ApiProvider.openrouter);
      expect('${f.title} ${f.detail}', isNot(contains('Exception')));
      expect('${f.title} ${f.detail}', isNot(contains('validateStatus')));
      expect(f.title, 'Couldn’t get an answer');
    });
  });
}
