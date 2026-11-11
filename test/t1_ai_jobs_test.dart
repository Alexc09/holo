// T1: the AI jobs end to end with the network faked at dart:io level —
// chat (kept history, citations → sources, cost, Stop, errors, Clear) and the
// background summary (structured save, presets, failure state, dismiss).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';
import 'package:holo/features/transcription/services/summary_service.dart';

import 't1_fake_http.dart';

const _rid = 'r1';
const _tid = 't1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = FakeHttp();
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    HttpOverrides.global = http;
  });

  late AppDatabase db;
  late ProviderContainer container;
  late List<int> segIds;

  Future<void> seed({bool transcript = true}) async {
    await db.insertRecording(RecordingsCompanion.insert(id: _rid, title: 'Budget sync', audioFilePath: '/r.m4a'));
    if (!transcript) return;
    await db.insertTranscript(TranscriptsCompanion.insert(
      id: _tid,
      recordingId: _rid,
      fullText: 'We need a budget. The budget is approved.',
      summary: const Value('Budget approved.'),
    ));
    await db.insertSegments([
      TranscriptSegmentsCompanion.insert(
          transcriptId: _tid, speakerId: 'A', speakerLabel: 'Ann', startMs: 0, endMs: 4000, segmentText: 'We need a budget.', orderIndex: 0),
      TranscriptSegmentsCompanion.insert(
          transcriptId: _tid, speakerId: 'B', speakerLabel: 'Ben', startMs: 239000, endMs: 243000, segmentText: 'The budget is approved.', orderIndex: 1),
    ]);
    segIds = (await db.getSegments(_tid)).map((s) => s.id).toList();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({'data_use_consent': true});
    FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-t1'});
    KeyHealth.resetForTest();
    http.requests.clear();
    http.handler = (_) => FakeReply.json(500, {'error': 'unexpected request'});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  group('chat', () {
    Future<ChatViewModel> open() async {
      container.listen(chatViewModelProvider(_rid), (_, _) {});
      await container.read(chatViewModelProvider(_rid).future);
      return container.read(chatViewModelProvider(_rid).notifier);
    }

    ChatState state() => container.read(chatViewModelProvider(_rid)).requireValue;

    test('history is kept: reopening the chat shows earlier messages and their total cost', () async {
      await seed();
      for (final (i, role, cost) in [(0, 'user', null), (1, 'assistant', 0.25), (2, 'user', null), (3, 'assistant', 0.5)]) {
        await db.insertChatMessage(ChatMessagesCompanion.insert(
          id: 'm$i',
          recordingId: _rid,
          role: role,
          content: 'c$i',
          model: 'gpt-6-luna',
          costUsd: Value(cost),
          createdAt: Value(DateTime(2026, 11, 7, 10, i)),
        ));
      }
      await open();
      expect(state().messages.map((m) => m.id), ['m0', 'm1', 'm2', 'm3']);
      expect(state().questionCount, 2);
      expect(state().totalCost, closeTo(0.75, 1e-9));
      expect(state().selectedModel.id, AppConstants.defaultChatModel);
    });

    test('an answer is saved with citations mapped to segment ids, exact cost and a usage log', () async {
      await seed();
      http.handler = (_) => FakeReply.sse(['Ben says ', 'it is approved [#2].'], promptTokens: 1000, completionTokens: 200);
      final vm = await open();

      await vm.sendMessage('  Was the budget approved?  ');

      final sent = http.requests.single;
      expect(sent.uri.path, '/v1/chat/completions');
      final body = sent.json;
      expect(body['stream'], isTrue);
      final messages = (body['messages'] as List).cast<Map>();
      final system = messages.first['content'] as String;
      expect(system, contains('[#1 0:00] Ann: We need a budget.'));
      expect(system, contains('[#2 3:59] Ben: The budget is approved.'));
      expect(system, contains('Budget approved.'), reason: 'chat sees the summary');
      expect(messages.last, {'role': 'user', 'content': 'Was the budget approved?'});

      final s = state();
      expect(s.isSending, isFalse);
      expect(s.streamingText, isNull);
      expect(s.error, isNull);
      final answer = s.messages.last;
      expect(answer.role, 'assistant');
      expect(answer.content, 'Ben says it is approved.');
      expect(ChatViewModel.sourcesOf(answer), [segIds[1]]);
      expect(answer.stopped, isFalse);
      final cost = ApiPricing.calculateChatCost(AppConstants.defaultChatModel, 1000, 200);
      expect(answer.costUsd, closeTo(cost, 1e-12));
      expect(s.totalCost, closeTo(cost, 1e-12));

      final log = (await db.getAllUsageLogs()).single;
      expect((log.operationType, log.provider, log.inputTokens, log.outputTokens, log.recordingId),
          ('chat', 'openai', 1000, 200, _rid));
    });

    test('a made-up citation handle is dropped, and no usage numbers means an estimate', () async {
      await seed();
      http.handler = (_) => FakeReply.sse(['Not sure [#9].']);
      final vm = await open();
      await vm.sendMessage('q');
      final answer = state().messages.last;
      expect(answer.content, 'Not sure.');
      expect(answer.sources, isNull);
      final log = (await db.getAllUsageLogs()).single;
      expect(log.inputTokens, greaterThan(0));
      expect(log.outputTokens, greaterThan(0));
    });

    test('the next question carries the earlier turns as history', () async {
      await seed();
      http.handler = (_) => FakeReply.sse(['First answer.']);
      final vm = await open();
      await vm.sendMessage('first?');
      http.handler = (_) => FakeReply.sse(['Second answer.']);
      await vm.sendMessage('second?');

      final msgs = (http.requests.last.json['messages'] as List).cast<Map>().skip(1).toList();
      expect(msgs, [
        {'role': 'user', 'content': 'first?'},
        {'role': 'assistant', 'content': 'First answer.'},
        {'role': 'user', 'content': 'second?'},
      ]);
      expect(state().questionCount, 2);
    });

    test('Stop keeps what arrived, marks it stopped, prices it, and frees the input', () async {
      await seed();
      final live = StreamController<List<int>>();
      http.handler = (_) => FakeReply(200, stream: live.stream, contentType: 'text/event-stream');
      final vm = await open();

      final sending = vm.sendMessage('long answer please');
      live.add(utf8.encode('data: ${jsonEncode({'choices': [{'delta': {'content': 'Partial answer [#1'}}]})}\n\n'));
      await pumpUntil(() => (state().streamingText ?? '').isNotEmpty);
      expect(state().isSending, isTrue);
      expect(state().streamingText, 'Partial answer', reason: 'a half-received citation is hidden while streaming');

      vm.stop();
      await sending.timeout(const Duration(seconds: 2));

      final answer = state().messages.last;
      expect(answer.role, 'assistant');
      expect(answer.stopped, isTrue);
      expect(answer.content, startsWith('Partial answer'));
      expect(answer.costUsd, greaterThan(0));
      expect(state().isSending, isFalse);
      expect((await db.getAllUsageLogs()).length, 1);
      await live.close();
    });

    // Q1 #7: a stop before the first word used to leave the question with
    // no reply at all.
    test('Stop before any text saves an empty "stopped" answer and logs the cost', () async {
      await seed();
      final live = StreamController<List<int>>();
      http.handler = (_) => FakeReply(200, stream: live.stream, contentType: 'text/event-stream');
      final vm = await open();
      final sending = vm.sendMessage('q');
      await pumpUntil(() => http.requests.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      vm.stop();
      await sending.timeout(const Duration(seconds: 2));
      expect(state().messages.map((m) => m.role), ['user', 'assistant']);
      final answer = state().messages.last;
      expect((answer.content, answer.stopped), ('', true));
      expect(answer.costUsd, greaterThan(0), reason: 'the prompt was sent and billed');
      expect((await db.getAllUsageLogs()).length, 1);
      expect(state().isSending, isFalse);
      await live.close();

      // The next question's history never carries an empty turn.
      http.handler = (_) => FakeReply.sse(['Fine.']);
      await vm.sendMessage('again?');
      final msgs = (http.requests.last.json['messages'] as List).cast<Map>().skip(1).toList();
      expect(msgs[1], {'role': 'assistant', 'content': ChatViewModel.stoppedPlaceholder});
    });

    test('Stop as soon as the Stop button shows still ends in a "stopped" answer', () async {
      await seed();
      final live = StreamController<List<int>>();
      http.handler = (_) => FakeReply(200, stream: live.stream, contentType: 'text/event-stream');
      final vm = await open();
      final sending = vm.sendMessage('q');
      await pumpUntil(() => state().isSending);
      vm.stop();
      await sending.timeout(const Duration(seconds: 2));
      expect(state().messages.map((m) => m.role), ['user', 'assistant']);
      expect((state().messages.last.content, state().messages.last.stopped), ('', true));
      expect(state().isSending, isFalse);
      await live.close();
    });

    test('a rejected key shows "Key rejected", keeps the question and flags the key', () async {
      await seed();
      http.handler = (_) => FakeReply.json(401, {'error': {'message': 'Incorrect API key provided'}});
      final vm = await open();
      await vm.sendMessage('q');
      expect(state().error, 'Key rejected');
      expect(state().isSending, isFalse);
      expect(state().messages.map((m) => m.role), ['user']);
      expect(await db.getAllUsageLogs(), isEmpty);
    });

    test('no OpenAI key: plain-English error before any request', () async {
      FlutterSecureStorage.setMockInitialValues({});
      await seed();
      final vm = await open();
      await vm.sendMessage('q');
      expect(state().error, 'No API key');
      expect(http.requests, isEmpty);
    });

    test('no transcript yet: nothing is saved or sent', () async {
      await seed(transcript: false);
      final vm = await open();
      await vm.sendMessage('q');
      expect(state().error, 'No transcript yet');
      expect(await db.getChatMessages(_rid), isEmpty);
      expect(http.requests, isEmpty);
    });

    test('blank questions are ignored', () async {
      await seed();
      final vm = await open();
      await vm.sendMessage('   ');
      expect(await db.getChatMessages(_rid), isEmpty);
    });

    test('Clear chat deletes the messages but past costs stay in usage', () async {
      await seed();
      http.handler = (_) => FakeReply.sse(['A.'], promptTokens: 10, completionTokens: 2);
      final vm = await open();
      await vm.sendMessage('q');
      await vm.clearHistory();
      expect(state().messages, isEmpty);
      expect(state().totalCost, 0);
      expect(await db.getChatMessages(_rid), isEmpty);
      expect((await db.getAllUsageLogs()).length, 1);
    });
  });

  group('background summary', () {
    BackgroundSummaryManager manager() => container.read(backgroundSummaryProvider.notifier);
    Future<Transcript> transcript() async => (await db.getTranscriptForRecording(_rid))!;

    String contractReply() => jsonEncode({
          'choices': [
            {
              'message': {
                'content': jsonEncode({
                  'overview': 'The team approved the budget.',
                  'key_points': ['Budget needed'],
                  'decisions': ['Budget approved'],
                  'action_items': [
                    {'task': 'Send the numbers', 'owner': 'Ben'}
                  ],
                })
              }
            }
          ],
          'usage': {'prompt_tokens': 500, 'completion_tokens': 80},
        });

    test('saves the structured summary with its preset, prompt and cost', () async {
      await seed();
      http.handler = (_) => FakeReply(200, body: contractReply());
      await manager().startSummary(_rid, modelId: AppConstants.defaultSummaryModel, preset: SummaryPreset.brief);
      await container.read(backgroundSummaryProvider)[_rid]!.future;

      final sent = (http.requests.single.json['messages'] as List).cast<Map>().last['content'] as String;
      expect(sent, contains('Ann: We need a budget.'), reason: 'speaker-labelled transcript');
      expect(sent, contains('Ann, Ben'));

      final t = await transcript();
      expect(t.summaryStatus, SummaryStatus.idle);
      expect(t.summaryError, isNull);
      expect(t.summaryPreset, 'brief');
      expect(t.summaryModel, AppConstants.defaultSummaryModel);
      expect(t.summaryPrompt, isNotEmpty);
      expect(t.summaryAt, isNotNull);
      final parsed = SummaryParser.fromStored(summaryJson: t.summaryJson, summaryText: t.summary)!;
      expect(parsed.firstLine, 'The team approved the budget.');
      expect(t.summary, contains('Send the numbers'));

      final log = (await db.getAllUsageLogs()).single;
      expect((log.operationType, log.inputTokens, log.outputTokens), ('summary', 500, 80));
      expect(container.read(backgroundSummaryProvider)[_rid]!.error, isNull);
    });

    test('a failure is stored on the transcript in plain English, and a retry clears it', () async {
      await seed();
      http.handler = (_) => FakeReply.json(401, {'error': {'message': 'Incorrect API key provided'}});
      await manager().startSummary(_rid, modelId: AppConstants.defaultSummaryModel);
      await container.read(backgroundSummaryProvider)[_rid]!.future;

      var t = await transcript();
      expect(t.summaryStatus, SummaryStatus.failed);
      expect(t.summaryError, 'Key rejected');
      expect(t.summaryErrorModel, AppConstants.defaultSummaryModel);
      expect(t.summary, 'Budget approved.', reason: 'the old summary is not wiped by a failed run');
      expect(container.read(backgroundSummaryProvider)[_rid]!.error, 'Key rejected');

      http.handler = (_) => FakeReply(200, body: contractReply());
      await manager().startSummary(_rid, modelId: AppConstants.defaultSummaryModel);
      await container.read(backgroundSummaryProvider)[_rid]!.future;
      t = await transcript();
      expect(t.summaryStatus, SummaryStatus.idle);
      expect(t.summaryError, isNull);
    });

    test('no transcript: the task fails without a request', () async {
      await seed(transcript: false);
      await manager().startSummary(_rid, modelId: AppConstants.defaultSummaryModel);
      await container.read(backgroundSummaryProvider)[_rid]!.future;
      expect(container.read(backgroundSummaryProvider)[_rid]!.error, 'No transcript found');
      expect(http.requests, isEmpty);
    });

    test('a second start while running is ignored; dismiss only removes finished tasks', () async {
      await seed();
      final gate = Completer<FakeReply>();
      http.handler = (_) => gate.future;
      await manager().startSummary(_rid, modelId: AppConstants.defaultSummaryModel);
      final first = container.read(backgroundSummaryProvider)[_rid]!;
      await manager().startSummary(_rid, modelId: AppConstants.defaultSummaryModel, preset: SummaryPreset.detailed);
      expect(container.read(backgroundSummaryProvider)[_rid], same(first));
      manager().dismissTask(_rid);
      expect(container.read(backgroundSummaryProvider)[_rid], same(first));

      gate.complete(FakeReply(200, body: contractReply()));
      await first.future;
      manager().dismissTask(_rid);
      expect(container.read(backgroundSummaryProvider).containsKey(_rid), isFalse);
      expect(http.requests.length, 1);
    });
  });

  group('retag all', () {
    Future<RetagNotifier> ready() async {
      SharedPreferences.setMockInitialValues({
        'configured_tags': ['budget', 'travel'],
        'allow_ai_suggested_tags': false,
        'auto_tag': true,
        'data_use_consent': true,
      });
      await container.read(settingsProvider.future);
      await db.insertTagsForRecording(_rid, ['mine'], isAutoGenerated: false);
      await db.insertTagsForRecording(_rid, ['travel']);
      return container.read(retagProvider.notifier);
    }

    String chatReply(String content) => jsonEncode({
          'choices': [
            {'message': {'content': content}}
          ],
          'usage': {'prompt_tokens': 600, 'completion_tokens': 10},
        });

    test('replaces AI tags with the new ones, keeps manual tags, logs the cost', () async {
      await seed();
      final retag = await ready();
      http.handler = (_) => FakeReply(200, body: chatReply('["budget", "invented"]'));
      await retag.startRetag();

      final tags = {for (final t in await db.getTagsForRecording(_rid)) t.tag: t.isAutoGenerated};
      expect(tags, {'mine': false, 'budget': true}, reason: 'constrained list drops "invented"');
      final s = container.read(retagProvider);
      expect((s.isDone, s.isRunning, s.total, s.completed), (true, false, 1, 1));
      expect(s.totalCost, greaterThan(0));
      expect((await db.getAllUsageLogs()).single.operationType, 'tagging');
      // Tagging reads the recording's summary when it has one.
      final sent = http.requests.single.body;
      expect(sent, contains('Budget approved.'));
      expect(sent, isNot(contains('We need a budget')));
    });

    test('without a summary it reads the whole transcript', () async {
      await seed();
      await db.clearSummary(_tid);
      final retag = await ready();
      http.handler = (_) => FakeReply(200, body: chatReply('["budget"]'));
      await retag.startRetag();
      expect(http.requests.single.body, contains('We need a budget. The budget is approved.'));
    });

    // A failed call (offline, key rejected, provider down) must not cost the
    // recording the AI tags it already had.
    test('a failed call leaves the existing AI tags in place', () async {
      await seed();
      final retag = await ready();
      http.handler = (_) => FakeReply.json(401, {'error': {'message': 'Incorrect API key provided'}});
      await retag.startRetag();

      final tags = {for (final t in await db.getTagsForRecording(_rid)) t.tag: t.isAutoGenerated};
      expect(tags, {'mine': false, 'travel': true});
      expect(container.read(retagProvider).completed, 0);
    });

    test('no tags configured and no AI suggestions: refuses with a reason', () async {
      SharedPreferences.setMockInitialValues({'allow_ai_suggested_tags': false, 'data_use_consent': true});
      await seed();
      await container.read(settingsProvider.future);
      await container.read(retagProvider.notifier).startRetag();
      expect(container.read(retagProvider).error, 'Add an allowed tag or turn on AI-suggested tags first');
      expect(http.requests, isEmpty);
    });
  });
}

/// Lets async work run until [done] holds (fails after ~2 s).
Future<void> pumpUntil(bool Function() done) async {
  for (var i = 0; i < 200; i++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition not reached');
}
