// S3: the recording page's summary runs against the P1 providers (Google
// Gemini and OpenRouter) end to end, with the network faked at dart:io level
// (see t1_fake_http.dart). Keys come from secure storage per provider.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';
import 'package:holo/features/transcription/services/summary_service.dart';

import 'support/fake_http.dart';
import 'support/app_harness.dart';
import 'support/seed.dart';

const _rid = 'r1';
const _tid = 't1';

const _summaryJson = {
  'overview': 'The team approved the budget.',
  'key_points': ['Budget needed'],
  'decisions': ['Budget approved'],
  'action_items': [
    {'task': 'Send the numbers', 'owner': 'Ben'}
  ],
};

/// Gemini `generateContent` shape: candidates → content.parts[].text.
String geminiReply() => jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': jsonEncode(_summaryJson)}
            ],
            'role': 'model',
          },
          'finishReason': 'STOP',
        }
      ],
      'usageMetadata': {'promptTokenCount': 500, 'candidatesTokenCount': 80},
    });

/// OpenRouter uses OpenAI's chat-completions shape.
String openRouterReply() => jsonEncode({
      'choices': [
        {
          'message': {'content': jsonEncode(_summaryJson)}
        }
      ],
      'usage': {'prompt_tokens': 300, 'completion_tokens': 60},
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();

  late AppDatabase db;
  late ProviderContainer container;

  Future<void> seed() async {
    await seedRecording(db, _rid, title: 'Budget sync', audioPath: '/r.m4a');
    await seedTranscript(db, _rid, id: _tid, lines: [
      ('A', 'Ann', 0, 4000, 'We need a budget.'),
      ('B', 'Ben', 4000, 8000, 'The budget is approved.'),
    ]);
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({'data_use_consent': true});
    KeyHealth.resetForTest();
    http.reset();
    db = memoryDb();
    container = dbContainer(db);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  BackgroundSummaryManager manager() => container.read(backgroundSummaryProvider.notifier);
  Future<Transcript> transcript() async => (await db.getTranscriptForRecording(_rid))!;

  Future<void> runSummary(String modelId) async {
    await manager().startSummary(_rid, modelId: modelId, preset: SummaryPreset.brief);
    await container.read(backgroundSummaryProvider)[_rid]!.future;
  }

  test('summarizes with a Gemini model using the Gemini key and endpoint', () async {
    FlutterSecureStorage.setMockInitialValues({'gemini_api_key': 'AIzaTESTKEY000000000000000000000000000'});
    await seed();
    http.handler = (_) => FakeReply(200, body: geminiReply());

    await runSummary(AppConstants.geminiFlashLite);

    final req = http.requests.single;
    expect(req.uri.host, 'generativelanguage.googleapis.com');
    expect(req.uri.path, endsWith('/models/${AppConstants.geminiFlashLite}:generateContent'));
    expect(req.body, contains('Ann: We need a budget.'), reason: 'speaker-labelled transcript goes to Gemini too');

    final t = await transcript();
    expect(t.summaryStatus, SummaryStatus.idle);
    expect(t.summaryError, isNull);
    expect(t.summaryModel, AppConstants.geminiFlashLite);
    final parsed = SummaryParser.fromStored(summaryJson: t.summaryJson, summaryText: t.summary)!;
    expect(parsed.firstLine, 'The team approved the budget.');

    final log = (await db.getAllUsageLogs()).single;
    expect((log.operationType, log.provider, log.inputTokens, log.outputTokens), ('summary', 'gemini', 500, 80));
  });

  test('summarizes with an OpenRouter model using the OpenRouter key and endpoint', () async {
    FlutterSecureStorage.setMockInitialValues({'openrouter_api_key': 'sk-or-v1-test00000000000000000000'});
    await seed();
    http.handler = (_) => FakeReply(200, body: openRouterReply());

    await runSummary(AppConstants.openRouterDeepSeek);

    final req = http.requests.single;
    expect(req.uri.host, 'openrouter.ai');
    expect(req.uri.path, '/api/v1/chat/completions');
    expect(req.json['model'], AppConstants.openRouterDeepSeek);

    final t = await transcript();
    expect(t.summaryStatus, SummaryStatus.idle);
    expect(t.summaryModel, AppConstants.openRouterDeepSeek);
    expect(t.summary, contains('Send the numbers'));

    final log = (await db.getAllUsageLogs()).single;
    expect((log.operationType, log.provider, log.inputTokens, log.outputTokens), ('summary', 'openrouter', 300, 60));
  });

  test('a Gemini model with only an OpenAI key fails as "No API key" without a request', () async {
    FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-t1'});
    await seed();

    await runSummary(AppConstants.geminiFlashLite);

    expect(http.requests, isEmpty);
    final t = await transcript();
    expect(t.summaryStatus, SummaryStatus.failed);
    expect(t.summaryError, 'No API key');
  });
}
