// OpenAI's own refusals: text in a `refusal` field or event instead of an
// answer. holo says the model declined, and keeps the tokens it was billed.
// And an empty summary, which is billed too.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/ai_errors.dart';
import 'package:holo/core/api/ai_http.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _model = 'gpt-6-luna';
const _question = [
  {'role': 'user', 'content': 'Hi'}
];

FakeReply _events(List<Map<String, Object?>> events) => FakeReply(200,
    contentType: 'text/event-stream', body: '${events.map((e) => 'data: ${jsonEncode(e)}\n\n').join()}data: [DONE]\n\n');

FakeReply _responses() => _events([
      {'type': 'response.refusal.delta', 'output_index': 0, 'content_index': 0, 'delta': 'I can’t'},
      {'type': 'response.refusal.done', 'output_index': 0, 'content_index': 0, 'refusal': 'I can’t help.'},
      {
        'type': 'response.completed',
        'response': {
          'usage': {'input_tokens': 90, 'output_tokens': 4}
        }
      },
    ]);

FakeReply _chat() => _events([
      {
        'choices': [
          {'delta': {'role': 'assistant', 'content': null, 'refusal': 'I can’t help.'}}
        ]
      },
      {
        'choices': [],
        'usage': {'prompt_tokens': 90, 'completion_tokens': 4}
      },
    ]);

final _declined = throwsA(isA<AiProviderException>()
    .having((e) => e.isRefusal, 'isRefusal', isTrue)
    .having(describeAiError, 'shown as', 'Model declined to answer'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp()..hasResponsesApi = true;
  setUp(() {
    http.reset();
    mockStorage();
  });

  OpenAIClient client([ApiProvider provider = ApiProvider.openai]) =>
      OpenAIClient(apiKey: 'sk-refusal-test-000000', provider: provider);

  test('a refused streamed answer: declined, with its tokens told first', () async {
    (int, int)? usage;
    http.handler = (_) => _responses();
    final answer = await client().openResponses(_question,
        path: '/v1/responses', model: _model, onThinking: (_) {}, onUsage: (i, o) => usage = (i, o));
    await expectLater(answer.toList(), _declined);
    expect(usage, (90, 4));

    usage = null;
    http.handler = (_) => _chat();
    await expectLater(
        client().chatCompletionStream(_question, model: _model, onUsage: (i, o) => usage = (i, o)).toList(), _declined);
    expect(usage, (90, 4));
  });

  test('a refused answer in one piece: declined; an answer with a null refusal is an answer', () async {
    FakeReply reply(String? content, String? refusal) => FakeReply.json(200, {
          'choices': [
            {'message': {'role': 'assistant', 'content': content, 'refusal': refusal}}
          ]
        });
    http.handler = (_) => reply(null, 'I can’t help.');
    await expectLater(client().chatCompletion(_question, model: _model), _declined);
    http.handler = (_) => reply('Hello', null);
    expect((await client().chatCompletion(_question, model: _model)).text, 'Hello');
  });

  test('another provider’s refusal field is not read', () async {
    http.handler = (_) => _responses();
    final answer = await client(ApiProvider.meta)
        .openResponses(_question, path: '/v1/responses', model: 'muse-ember-1.1', onThinking: (_) {});
    expect(await answer.toList(), isEmpty);
    http.handler = (_) => _chat();
    expect(await client(ApiProvider.openrouter).chatCompletionStream(_question, model: 'a/b').toList(), isEmpty);
  });

  for (final (name, usage, logged) in [
    ('with token counts is logged once', {'prompt_tokens': 700, 'completion_tokens': 3}, [('summary', _model, 700, 3)]),
    ('without token counts logs nothing', null, <Object>[]),
  ]) {
    test('an empty summary $name', () async {
      mockStorage(
        prefs: {PrefKeys.dataUseConsent: true, PrefKeys.defaultSummaryModel: _model},
        keys: {'openai_api_key': 'sk-refusal-test-000000'},
      );
      http.handler = (_) => FakeReply.json(200, {
            'choices': [
              {'message': {'role': 'assistant', 'content': ''}}
            ],
            'usage': usage,
          });
      final db = memoryDb();
      final c = dbContainer(db);
      await seedRecording(db, 'r1', title: 'Budget sync');
      await seedTranscript(db, 'r1', id: 't1', lines: [('A', 'Emma', 0, 4000, 'We need a budget.')]);
      final m = c.read(backgroundSummaryProvider.notifier);
      await m.startSummary('r1', modelId: _model);
      for (var i = 0; i < 200 && !(c.read(backgroundSummaryProvider)['r1']?.isComplete ?? false); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(c.read(backgroundSummaryProvider)['r1']?.error, 'The model returned an empty summary');
      expect([
        for (final l in await db.getAllUsageLogs()) (l.operationType, l.model, l.inputTokens, l.outputTokens)
      ], logged);
      c.dispose();
      await db.close();
    });
  }
}
