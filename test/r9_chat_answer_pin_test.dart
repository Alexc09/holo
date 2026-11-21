// R9 pins: what both chats (a recording's chat and Ask across recordings)
// do with a streamed answer, written before their shared AnswerStreamer
// existed and run unchanged after. A streamed answer as it arrives and as
// saved, its citations, its cost and usage row (with E10's cache write and
// read tokens, the "Save on follow-up questions" switch on and off), Stop
// mid-answer, an error mid-stream, the chat left while busy, and Ask's
// picks step. The network is faked at dart:io level.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/home/providers/recordings_provider.dart' show clockProvider;

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _gpt = AppConstants.openAiTextModel;
const _sonnet = AppConstants.anthropicSonnet;

/// An OpenAI answer fed piece by piece.
class _Held {
  final _ctl = StreamController<List<int>>();
  FakeReply get reply => FakeReply(200, stream: _ctl.stream, contentType: 'text/event-stream');

  void piece(String text) => _ctl.add(utf8.encode('data: ${jsonEncode({
            'choices': [
              {'delta': {'content': text}}
            ]
          })}\n\n'));

  void fail(Object error) => _ctl.addError(error);

  Future<void> end({int? prompt = 900, int completion = 12}) async {
    if (prompt != null) {
      _ctl.add(utf8.encode('data: ${jsonEncode({
            'choices': [],
            'usage': {'prompt_tokens': prompt, 'completion_tokens': completion}
          })}\n\n'));
    }
    _ctl.add(utf8.encode('data: [DONE]\n\n'));
    await _ctl.close();
  }

  Future<void> close() => _ctl.close();
}

String _event(Map<String, dynamic> json) => 'event: ${json['type']}\ndata: ${jsonEncode(json)}\n\n';

/// An Anthropic stream reporting [input] uncached tokens plus [written] / [read] cache tokens.
FakeReply _claude(String text, {int input = 40, int output = 12, int written = 0, int read = 0}) => FakeReply(200,
    contentType: 'text/event-stream',
    body: _event({
          'type': 'message_start',
          'message': {
            'model': _sonnet,
            'usage': {
              'input_tokens': input,
              'cache_creation_input_tokens': written,
              'cache_read_input_tokens': read,
              'output_tokens': 1,
            },
          },
        }) +
        _event({
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'text_delta', 'text': text},
        }) +
        _event({
          'type': 'message_delta',
          'delta': {'stop_reason': 'end_turn'},
          'usage': {'output_tokens': output},
        }) +
        _event({'type': 'message_stop'}));

Object? Function()? _probe;

/// Lets async work run until [done] holds (fails after ~2 s).
Future<void> _until(bool Function() done, [String what = 'condition']) async {
  for (var i = 0; i < 200; i++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('$what not reached (${_probe?.call()})');
}

Future<List<UsageLog>> _logs(AppDatabase db) =>
    (db.select(db.usageLogs)..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

typedef _Row = (String op, String model, String provider, int input, int output, double cost, String? recordingId);
_Row _row(UsageLog l) =>
    (l.operationType, l.model, l.provider, l.inputTokens, l.outputTokens, l.costUsd, l.recordingId);

/// A transcript big enough (≈ 90k tokens) that Ask needs its picks step.
final _huge = List.filled(72000, 'blah ').join();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();

  late AppDatabase db;
  late ProviderContainer container;

  void setUpWith({String model = _gpt, Map<String, Object> prefs = const {}}) {
    mockStorage(
      prefs: {PrefKeys.dataUseConsent: true, PrefKeys.defaultChatModel: model, ...prefs},
      keys: {
        ApiProvider.openai.secureStorageKey: 'sk-r9',
        ApiProvider.anthropic.secureStorageKey: 'sk-ant-r9',
      },
    );
    KeyHealth.resetForTest();
    http.reset();
    db = memoryDb();
    container = dbContainer(db, [clockProvider.overrideWithValue(() => DateTime(2026, 11, 21, 10))]);
  }

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  group('recording chat', () {
    late List<int> segIds;

    Future<void> seed() async {
      await seedRecording(db, 'r1', title: 'Budget sync', audioPath: '/r.m4a');
      await seedTranscript(db, 'r1', id: 't1', summary: 'Budget approved.', lines: [
        ('A', 'Ann', 0, 4000, 'We need a budget.'),
        ('B', 'Ben', 239000, 243000, 'The budget is approved.'),
      ]);
      segIds = (await db.getSegments('t1')).map((s) => s.id).toList();
    }

    Future<ChatViewModel> open() async {
      container.listen(chatViewModelProvider('r1'), (_, _) {});
      await container.read(chatViewModelProvider('r1').future);
      return container.read(chatViewModelProvider('r1').notifier);
    }

    ChatState state() => container.read(chatViewModelProvider('r1')).requireValue;
    setUp(() => _probe = () => jsonEncode(container.read(chatViewModelProvider('r1')).value?.streamingText));

    test('a streamed answer shows as it arrives (citations hidden), every piece before the end; saved with its source, cost and row',
        () async {
      setUpWith();
      await seed();
      final held = _Held();
      http.reset((_) => held.reply);
      final vm = await open();

      final sending = vm.sendMessage('  What was decided?  ');
      await _until(() => state().isSending && http.requests.isNotEmpty, 'sending');
      expect(state().streamingText, '');
      expect(state().messages.last.content, 'What was decided?');

      held.piece('The budget ');
      await _until(() => state().streamingText == 'The budget', 'first piece');
      held.piece('is approved [#2');
      await _until(() => state().streamingText == 'The budget is approved', 'a half citation hidden');
      held.piece('].');
      await _until(() => state().streamingText == 'The budget is approved.', 'the last piece, before the end');
      expect(state().isSending, isTrue);

      await held.end();
      await sending;

      final s = state();
      expect((s.isSending, s.streamingText, s.error), (false, null, null));
      final answer = s.messages.last;
      expect(answer.role, 'assistant');
      expect(answer.content, 'The budget is approved.');
      expect(answer.sources, jsonEncode([segIds[1]]));
      expect(answer.stopped, isFalse);
      expect(answer.model, _gpt);
      final cost = ApiPricing.calculateChatCost(_gpt, 900, 12);
      expect(answer.costUsd, cost);
      expect(s.totalCost, cost);
      expect((await _logs(db)).map(_row), [('chat', _gpt, 'openai', 900, 12, cost, 'r1')]);
    });

    test('no usage numbers: the estimate is priced and logged', () async {
      setUpWith();
      await seed();
      http.reset((_) => FakeReply.sse(['Approved [#2].']));
      final vm = await open();
      await vm.sendMessage('What was decided?');
      final row = (await _logs(db)).single;
      expect((row.inputTokens, row.outputTokens), (66, 4));
      expect(state().messages.last.costUsd, ApiPricing.calculateChatCost(_gpt, 66, 4));
      expect(row.costUsd, state().messages.last.costUsd);
    });

    test('Save on follow-up questions on (default), Claude: cache write then read, priced on the answer and its row',
        () async {
      setUpWith(model: _sonnet);
      await seed();
      var n = 0;
      http.reset((_) => n++ == 0 ? _claude('Yes [#2].', written: 3000) : _claude('Ben.', read: 3000));
      final vm = await open();
      await vm.sendMessage('Was it approved?');
      await vm.sendMessage('Who approved it?');
      for (final r in http.requests) {
        expect((r.json['system'] as List).first['cache_control'], {'type': 'ephemeral'});
      }
      final rows = await _logs(db);
      final write = UsageLogger.textCost(_sonnet, 40, 12, cacheWriteTokens: 3000);
      final read = UsageLogger.textCost(_sonnet, 40, 12, cacheReadTokens: 3000);
      expect(rows.map(_row), [
        ('chat', _sonnet, 'anthropic', 3040, 12, write, 'r1'),
        ('chat', _sonnet, 'anthropic', 3040, 12, read, 'r1'),
      ]);
      final answers = state().messages.where((m) => m.role == 'assistant').toList();
      expect([for (final a in answers) a.costUsd], [write, read]);
      expect(answers.first.sources, jsonEncode([segIds[1]]));
      expect(state().totalCost, closeTo(write + read, 1e-15));
    });

    test('Save on follow-up questions off: a plain system prompt, no cache tokens priced', () async {
      setUpWith(model: _sonnet, prefs: {PrefKeys.saveOnFollowUps: false});
      await seed();
      http.reset((_) => _claude('Yes.', written: 3000));
      final vm = await open();
      await vm.sendMessage('Was it approved?');
      expect(http.requests.single.json['system'], isA<String>());
      // Cache counts are only read when caching was asked for.
      final cost = ApiPricing.calculateChatCost(_sonnet, 40, 12);
      expect((await _logs(db)).map(_row), [('chat', _sonnet, 'anthropic', 40, 12, cost, 'r1')]);
      expect(state().messages.last.costUsd, cost);
    });

    test('Stop mid-answer: what arrived is saved, stopped, priced from an estimate and logged', () async {
      setUpWith();
      await seed();
      final held = _Held();
      http.reset((_) => held.reply);
      final vm = await open();
      final sending = vm.sendMessage('What was decided?');
      held.piece('The budget is ');
      held.piece('approved [#2]');
      await _until(() => state().streamingText == 'The budget is approved', 'both pieces');
      vm.stop();
      await sending.timeout(const Duration(seconds: 2));

      final s = state();
      expect((s.isSending, s.streamingText, s.error), (false, null, null));
      final answer = s.messages.last;
      expect((answer.role, answer.content, answer.stopped), ('assistant', 'The budget is approved', true));
      expect(answer.sources, jsonEncode([segIds[1]]));
      final row = (await _logs(db)).single;
      expect(_row(row), ('chat', _gpt, 'openai', 66, 7, ApiPricing.calculateChatCost(_gpt, 66, 7), 'r1'));
      expect(answer.costUsd, row.costUsd);
      await held.close();
    });

    test('an error mid-stream: the question is Not answered, no answer and no row; the next question works', () async {
      setUpWith();
      await seed();
      final held = _Held();
      http.reset((_) => held.reply);
      final vm = await open();
      final sending = vm.sendMessage('What was decided?');
      held.piece('The budget ');
      await _until(() => state().streamingText == 'The budget', 'the piece');
      held.fail(const SocketException('Connection reset by peer'));
      await sending.timeout(const Duration(seconds: 2));

      final s = state();
      expect((s.isSending, s.streamingText), (false, null));
      expect((s.error, s.errorTitle, s.errorFix), ('No connection', 'No connection', ChatErrorFix.retry));
      expect(s.messages.map((m) => m.role), ['user']);
      expect(s.unansweredIds, {s.messages.single.id});
      expect(await _logs(db), isEmpty);

      http.reset((_) => FakeReply.sse(['Fine.'], promptTokens: 50, completionTokens: 2));
      await vm.retry(s.messages.single);
      expect(state().messages.map((m) => (m.role, m.content)), [('user', 'What was decided?'), ('assistant', 'Fine.')]);
    });

    test('left while busy (nothing watching): the answer still finishes, is saved and logged, then the chat is freed',
        () async {
      setUpWith();
      await seed();
      final held = _Held();
      http.reset((_) => held.reply);
      final sub = container.listen(chatViewModelProvider('r1'), (_, _) {});
      await container.read(chatViewModelProvider('r1').future);
      final vm = container.read(chatViewModelProvider('r1').notifier);
      final sending = vm.sendMessage('What was decided?');
      held.piece('Approved ');
      await _until(() => container.read(chatViewModelProvider('r1')).value?.streamingText == 'Approved', 'the piece');

      sub.close();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(container.exists(chatViewModelProvider('r1')), isTrue, reason: 'kept while busy');
      held.piece('[#1].');
      await held.end();
      await sending.timeout(const Duration(seconds: 2));

      final rows = await db.getChatMessages('r1');
      expect(rows.map((m) => (m.role, m.content, m.sources)), [
        ('user', 'What was decided?', null),
        ('assistant', 'Approved.', jsonEncode([segIds[0]])),
      ]);
      expect((await _logs(db)).map(_row), [('chat', _gpt, 'openai', 900, 12, ApiPricing.calculateChatCost(_gpt, 900, 12), 'r1')]);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(container.exists(chatViewModelProvider('r1')), isFalse, reason: 'freed once done');
    });
  });

  group('Ask across recordings', () {
    Future<LibraryChatViewModel> open() async {
      container.listen(libraryChatViewModelProvider, (_, _) {});
      await container.read(libraryChatViewModelProvider.future);
      return container.read(libraryChatViewModelProvider.notifier);
    }

    LibraryChatState state() => container.read(libraryChatViewModelProvider).requireValue;
    setUp(() => _probe = () => jsonEncode(container.read(libraryChatViewModelProvider).value?.streamingText));

    Future<void> small() async {
      await seedRecording(db, 'a', title: 'Weekly sync', durationMs: 600000, transcribed: true, createdAt: DateTime(2026, 11, 7));
      await seedTranscript(db, 'a', id: 't-a', lines: [
        ('A', 'Ann', 0, 10000, 'The budget is tight.'),
        ('B', 'Ben', 15000, 25000, 'We cut travel.'),
      ]);
    }

    Future<void> big() async {
      await seedRecording(db, 'big', title: 'Huge archive', durationMs: 600000, transcribed: true, createdAt: DateTime(2026, 11, 1));
      await seedTranscript(db, 'big', id: 't-big', fullText: _huge, lines: [('A', 'A', 0, 10000, 'Old stuff.')]);
      await small();
    }

    bool isStream(FakeRequestLog r) => r.json['stream'] == true;

    test('a streamed answer shows as it arrives, every piece before the end; saved with its cards, cost and row',
        () async {
      setUpWith();
      await small();
      final held = _Held();
      http.reset((_) => held.reply);
      final vm = await open();
      final sending = vm.sendMessage(' How is the budget? ');
      await _until(() => state().isSending && http.requests.isNotEmpty, 'sending');
      expect((state().streamingText, state().picking), ('', false));

      held.piece('Tight ');
      await _until(() => state().streamingText == 'Tight', 'first piece');
      held.piece('[#1], travel cut [#');
      await _until(() => state().streamingText == 'Tight, travel cut', 'a half citation hidden');
      held.piece('2].');
      await _until(() => state().streamingText == 'Tight, travel cut.', 'the last piece, before the end');
      await held.end();
      await sending;

      final s = state();
      expect((s.isSending, s.picking, s.streamingText, s.error), (false, false, null, null));
      final answer = s.messages.last;
      expect((answer.role, answer.content, answer.stopped, answer.lookedIn), ('assistant', 'Tight, travel cut.', false, 1));
      expect(s.messages.first.content, 'How is the budget?');
      expect(s.sources[answer.id]!.map((c) => (c.number, c.recordingTitle, c.speaker, c.text)), [
        (1, 'Weekly sync', 'Ann', 'The budget is tight.'),
        (2, 'Weekly sync', 'Ben', 'We cut travel.'),
      ]);
      final cost = ApiPricing.calculateChatCost(_gpt, 900, 12);
      expect(answer.costUsd, cost);
      expect(s.totalCost, cost);
      expect((await _logs(db)).map(_row), [('chat', _gpt, 'openai', 900, 12, cost, null)]);
    });

    test('the picks step: "picking" while it runs, then the answer; both calls logged, the answer carries both costs',
        () async {
      setUpWith();
      await big();
      final pickGate = Completer<void>();
      http.reset((r) async {
        if (isStream(r)) return FakeReply.sse(['Tight. [#1]'], promptTokens: 1000, completionTokens: 20);
        await pickGate.future;
        return FakeReply.json(200, {
          'choices': [
            {'message': {'content': '{"recordings": [1]}'}}
          ],
          'usage': {'prompt_tokens': 500, 'completion_tokens': 10},
        });
      });
      final vm = await open();
      final sending = vm.sendMessage('How is the budget?');
      await _until(() => http.requests.isNotEmpty, 'the pick request');
      expect((state().isSending, state().picking, state().streamingText), (true, true, ''));
      pickGate.complete();
      await sending;

      expect(http.requests.map(isStream), [false, true]);
      final s = state();
      expect(AppDatabase.decodeIdList(s.threads.single.recordingIds), ['a']);
      expect((s.threads.single.picked, s.threads.single.scopeCount), (true, 2));
      final pick = ApiPricing.calculateChatCost(_gpt, 500, 10);
      final answer = ApiPricing.calculateChatCost(_gpt, 1000, 20);
      expect((await _logs(db)).map(_row), [
        ('chat', _gpt, 'openai', 500, 10, pick, null),
        ('chat', _gpt, 'openai', 1000, 20, answer, null),
      ]);
      expect(s.messages.last.costUsd, pick + answer);
      expect((s.messages.last.content, s.messages.last.lookedIn, s.picking), ('Tight.', 1, false));
    });

    test('Stop during the picks step: no answer request; a stopped empty answer carrying the pick cost', () async {
      setUpWith();
      await big();
      final pickGate = Completer<void>();
      http.reset((r) async {
        await pickGate.future;
        return FakeReply.json(200, {
          'choices': [
            {'message': {'content': '{"recordings": [1]}'}}
          ],
          'usage': {'prompt_tokens': 500, 'completion_tokens': 10},
        });
      });
      final vm = await open();
      final sending = vm.sendMessage('How is the budget?');
      await _until(() => http.requests.isNotEmpty, 'the pick request');
      vm.stop();
      pickGate.complete();
      await sending.timeout(const Duration(seconds: 2));
      expect(http.requests.map(isStream), [false]);
      final s = state();
      final pick = ApiPricing.calculateChatCost(_gpt, 500, 10);
      expect((s.messages.last.role, s.messages.last.content, s.messages.last.stopped, s.messages.last.costUsd),
          ('assistant', '', true, pick));
      expect((await _logs(db)).map(_row), [('chat', _gpt, 'openai', 500, 10, pick, null)]);
      expect((s.isSending, s.picking, s.streamingText), (false, false, null));
    });

    test('Save on follow-up questions on, Claude: a write then a read, priced on the answers and their rows', () async {
      setUpWith(model: _sonnet);
      await small();
      var n = 0;
      http.reset((_) => n++ == 0 ? _claude('Tight. [#1]', written: 2000) : _claude('Ann.', read: 2000));
      final vm = await open();
      await vm.sendMessage('How is the budget?');
      await vm.sendMessage('Who said so?');
      for (final r in http.requests) {
        expect((r.json['system'] as List).first['cache_control'], {'type': 'ephemeral'});
      }
      final write = UsageLogger.textCost(_sonnet, 40, 12, cacheWriteTokens: 2000);
      final read = UsageLogger.textCost(_sonnet, 40, 12, cacheReadTokens: 2000);
      expect((await _logs(db)).map(_row), [
        ('chat', _sonnet, 'anthropic', 2040, 12, write, null),
        ('chat', _sonnet, 'anthropic', 2040, 12, read, null),
      ]);
      final answers = state().messages.where((m) => m.role == 'assistant').toList();
      expect([for (final a in answers) a.costUsd], [write, read]);
    });

    test('Save on follow-up questions off: a plain system prompt; the row is today’s', () async {
      setUpWith(model: _sonnet, prefs: {PrefKeys.saveOnFollowUps: false});
      await small();
      http.reset((_) => _claude('Tight. [#1]'));
      final vm = await open();
      await vm.sendMessage('How is the budget?');
      final system = http.requests.single.json['system'];
      expect(system, isA<String>());
      expect(system as String, contains('Transcripts:\n'));
      final cost = ApiPricing.calculateChatCost(_sonnet, 40, 12);
      expect((await _logs(db)).map(_row), [('chat', _sonnet, 'anthropic', 40, 12, cost, null)]);
      expect(state().messages.last.costUsd, cost);
    });

    test('Stop mid-answer: what arrived is saved, stopped, with its cards, priced from an estimate and logged', () async {
      setUpWith();
      await small();
      final held = _Held();
      http.reset((_) => held.reply);
      final vm = await open();
      final sending = vm.sendMessage('How is the budget?');
      held.piece('Tight ');
      held.piece('[#1] so far');
      await _until(() => state().streamingText == 'Tight so far', 'both pieces');
      vm.stop();
      await sending.timeout(const Duration(seconds: 2));
      final s = state();
      expect((s.isSending, s.streamingText, s.error), (false, null, null));
      final answer = s.messages.last;
      expect((answer.role, answer.content, answer.stopped), ('assistant', 'Tight so far', true));
      expect(s.sources[answer.id]!.map((c) => c.text), ['The budget is tight.']);
      final row = (await _logs(db)).single;
      final expected = await _estimate(db, container);
      expect(_row(row), ('chat', _gpt, 'openai', expected, 4, ApiPricing.calculateChatCost(_gpt, expected, 4), null));
      expect(answer.costUsd, row.costUsd);
      await held.close();
    });

    test('an error mid-stream: Not answered, no answer and no row; Retry asks again in the same thread', () async {
      setUpWith();
      await small();
      final held = _Held();
      http.reset((_) => held.reply);
      final vm = await open();
      final sending = vm.sendMessage('How is the budget?');
      held.piece('Tight ');
      await _until(() => state().streamingText == 'Tight', 'the piece');
      held.fail(const SocketException('Connection reset by peer'));
      await sending.timeout(const Duration(seconds: 2));
      final s = state();
      expect((s.isSending, s.picking, s.streamingText), (false, false, null));
      expect((s.error, s.errorTitle, s.errorFix), ('No connection', 'No connection', ChatErrorFix.retry));
      expect(s.messages.map((m) => m.role), ['user']);
      expect(s.unansweredIds, {s.messages.single.id});
      expect(await _logs(db), isEmpty);

      http.reset((_) => FakeReply.sse(['Tight. [#1]'], promptTokens: 50, completionTokens: 2));
      await vm.retry(s.messages.single);
      expect(state().messages.map((m) => (m.role, m.content)), [('user', 'How is the budget?'), ('assistant', 'Tight.')]);
      expect(state().threads, hasLength(1));
    });

    test('left while busy (nothing watching): the answer still finishes, is saved and logged', () async {
      setUpWith();
      await small();
      final held = _Held();
      http.reset((_) => held.reply);
      final sub = container.listen(libraryChatViewModelProvider, (_, _) {});
      await container.read(libraryChatViewModelProvider.future);
      final sending = container.read(libraryChatViewModelProvider.notifier).sendMessage('How is the budget?');
      held.piece('Tight ');
      await _until(() => container.read(libraryChatViewModelProvider).value?.streamingText == 'Tight', 'the piece');
      sub.close();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      held.piece('[#1].');
      await held.end();
      await sending.timeout(const Duration(seconds: 2));
      final rows = await db.getLibraryMessages();
      expect(rows.map((m) => (m.role, m.content)), [('user', 'How is the budget?'), ('assistant', 'Tight.')]);
      expect((await _logs(db)).map(_row), [('chat', _gpt, 'openai', 900, 12, ApiPricing.calculateChatCost(_gpt, 900, 12), null)]);
    });
  });
}

/// The Ask answer's input estimate with no usage numbers: its system prompt
/// (the one question asked, on today's single recording) plus the question.
Future<int> _estimate(AppDatabase db, ProviderContainer container) async {
  final thread = (await db.getLibraryThreads()).single;
  final parts = <(Recording, List<TranscriptSegment>)>[];
  for (final id in AppDatabase.decodeIdList(thread.recordingIds)) {
    final tr = (await db.getTranscriptForRecording(id))!;
    parts.add(((await db.getRecording(id))!, await db.getSegments(tr.id)));
  }
  final system = LibraryAsk.systemPromptParts(
    LibraryContext.build(parts).text,
    today: container.read(clockProvider)(),
    scopeLabel: LibraryScope.decode(thread.scope).label,
    lookedIn: null,
    scopeCount: null,
    followUp: false,
    question: 'How is the budget?',
    cacheable: false,
  ).text;
  return ApiPricing.estimateTokens(system) + ApiPricing.estimateTokens('How is the budget?');
}
