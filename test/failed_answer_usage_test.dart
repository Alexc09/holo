// An answer that fails after it started was still billed: when the provider
// told the token counts, they are logged, once, for a recording's chat and
// for Ask. When it told none, nothing is logged (never an estimate).
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _model = 'gpt-6.2-sol';

FakeReply _failed({Map<String, Object?>? usage}) => FakeReply(200,
    contentType: 'text/event-stream',
    body: [
      {'type': 'response.output_text.delta', 'output_index': 0, 'delta': 'About'},
      {
        'type': 'response.failed',
        'response': {
          'status': 'failed',
          'error': {'code': 'server_error', 'message': 'Broken'},
          'usage': usage,
        },
      },
    ].map((e) => 'data: ${jsonEncode(e)}\n\n').join());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp()..hasResponsesApi = true;
  late AppDatabase db;
  late ProviderContainer c;

  setUp(() async {
    http.reset();
    mockStorage(
      prefs: {PrefKeys.dataUseConsent: true, PrefKeys.defaultChatModel: _model},
      keys: {'openai_api_key': 'sk-failed-openai-0000000'},
    );
    db = memoryDb();
    c = dbContainer(db);
    await seedRecording(db, 'r1', title: 'Budget sync');
    await seedTranscript(db, 'r1', id: 't1', lines: [('A', 'Emma', 0, 4000, 'We need a budget.')]);
  });
  tearDown(() async {
    c.dispose();
    await db.close();
  });

  Future<void> chat() async {
    c.listen(chatViewModelProvider('r1'), (_, _) {});
    await c.read(chatViewModelProvider('r1').future);
    await c.read(chatViewModelProvider('r1').notifier).sendMessage('How much?');
    expect(c.read(chatViewModelProvider('r1')).requireValue.unansweredIds, hasLength(1));
  }

  Future<void> ask() async {
    c.listen(libraryChatViewModelProvider, (_, _) {});
    await c.read(libraryChatViewModelProvider.future);
    await c.read(libraryChatViewModelProvider.notifier).sendMessage('How much?');
    expect(c.read(libraryChatViewModelProvider).requireValue.unansweredIds, hasLength(1));
  }

  for (final (name, send, recordingId) in [('a recording’s chat', chat, 'r1'), ('Ask', ask, null)]) {
    test('$name: a failed answer’s reported tokens are logged once', () async {
      http.handler = (_) => _failed(usage: {'input_tokens': 900, 'output_tokens': 40});
      await send();
      final row = (await db.select(db.usageLogs).get()).single;
      expect((row.operationType, row.model, row.recordingId), ('chat', _model, recordingId));
      expect((row.inputTokens, row.outputTokens), (900, 40));
      expect(row.costUsd, UsageLogger.textCost(_model, 900, 40));
    });

    test('$name: a failed answer without counts logs nothing', () async {
      http.handler = (_) => _failed();
      await send();
      expect(await db.select(db.usageLogs).get(), isEmpty);
    });
  }
}
