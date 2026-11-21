// A recording's chat reset while an answer is still streaming. An
// invalidate runs `build` again on the SAME notifier (Riverpod 2) and its
// onDispose let the stream go without ending the send, which then hung:
// its keepAlive never closed and Clear chat waited forever. The network is
// faked at dart:io level (as in r9_chat_answer_pin_test.dart).
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

/// An OpenAI answer fed piece by piece.
class _Held {
  final _ctl = StreamController<List<int>>();
  FakeReply get reply => FakeReply(200, stream: _ctl.stream, contentType: 'text/event-stream');

  void piece(String text) => _ctl.add(utf8.encode('data: ${jsonEncode({
            'choices': [
              {'delta': {'content': text}}
            ]
          })}\n\n'));

  Future<void> close() => _ctl.close();

  Future<void> end() async {
    _ctl.add(utf8.encode('data: ${jsonEncode({
          'choices': [],
          'usage': {'prompt_tokens': 900, 'completion_tokens': 12}
        })}\n\n'));
    _ctl.add(utf8.encode('data: [DONE]\n\n'));
    await _ctl.close();
  }
}

/// Lets async work run until [done] holds (fails after ~2 s).
Future<void> _until(bool Function() done, String what) async {
  for (var i = 0; i < 200; i++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('$what not reached');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();

  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    mockStorage(
      prefs: {PrefKeys.dataUseConsent: true, PrefKeys.defaultChatModel: AppConstants.openAiTextModel},
      keys: {ApiProvider.openai.secureStorageKey: 'sk-reset'},
    );
    KeyHealth.resetForTest();
    http.reset();
    db = memoryDb();
    container = dbContainer(db);
    await seedRecording(db, 'r1', title: 'Budget sync', audioPath: '/r.m4a');
    await seedTranscript(db, 'r1', id: 't1', lines: [('A', 'Ann', 0, 4000, 'We need a budget.')]);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  ChatState state() => container.read(chatViewModelProvider('r1')).requireValue;

  Future<ChatViewModel> open() async {
    container.listen(chatViewModelProvider('r1'), (_, _) {});
    await container.read(chatViewModelProvider('r1').future);
    return container.read(chatViewModelProvider('r1').notifier);
  }

  Future<List<UsageLog>> logs() => (db.select(db.usageLogs)..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

  test('the chat invalidated mid-answer: cut like a Stop, the send ends, Clear chat and a new question work', () async {
    final held = _Held();
    http.reset((_) => held.reply);
    final vm = await open();

    final sending = vm.sendMessage('What was decided?');
    held.piece('The budget ');
    await _until(() => state().streamingText == 'The budget', 'the first piece');

    container.invalidate(chatViewModelProvider('r1'));
    await container.read(chatViewModelProvider('r1').future);
    expect(container.read(chatViewModelProvider('r1').notifier), same(vm), reason: 'invalidate rebuilds the same notifier');
    await sending.timeout(const Duration(seconds: 2), onTimeout: () => fail('the send never finished'));

    // What arrived is kept, marked stopped, and its usage logged, as a Stop does.
    final rows = await db.getChatMessages('r1');
    expect(rows.map((m) => (m.role, m.content, m.stopped)), [
      ('user', 'What was decided?', false),
      ('assistant', 'The budget', true),
    ]);
    expect((await logs()).map((l) => (l.operationType, l.recordingId)), [('chat', 'r1')]);
    expect(state().isSending, isFalse);

    await vm.clearHistory().timeout(const Duration(seconds: 2), onTimeout: () => fail('Clear chat never finished'));
    http.reset((_) => FakeReply.sse(['A budget.'], promptTokens: 50, completionTokens: 3));
    await vm.sendMessage('What is needed?').timeout(const Duration(seconds: 2));
    final s = state();
    expect((s.isSending, s.streamingText, s.error), (false, null, null));
    expect(s.messages.map((m) => (m.role, m.content)), [('user', 'What is needed?'), ('assistant', 'A budget.')]);
    await held.close();
  });
}
