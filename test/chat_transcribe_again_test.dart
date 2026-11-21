// Transcribe again keeps the chat (2026-11-21). Each message names the
// transcript it used; messages from an older transcript stay, sit above a
// "Transcribed again" line, show no sources and are not sent with new
// questions. An answer still coming in finishes from the old transcript and
// is kept as one of them. The picked model and a stale failure reset with
// the transcript. Backups carry the mark. The network is faked at dart:io
// level (as in r9_chat_answer_pin_test.dart).
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/backup/services/transcript_json.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/transcription/providers/transcription_provider.dart';
import 'package:holo/features/transcription/screens/recording_actions.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _gpt = AppConstants.openAiTextModel;

/// An OpenAI answer fed piece by piece.
class _Held {
  final _ctl = StreamController<List<int>>();
  FakeReply get reply => FakeReply(200, stream: _ctl.stream, contentType: 'text/event-stream');

  void piece(String text) => _ctl.add(utf8.encode('data: ${jsonEncode({
            'choices': [
              {'delta': {'content': text}}
            ]
          })}\n\n'));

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

ChatMessage _msg(String id, String role, String? transcriptId, int minute) => ChatMessage(
      id: id,
      recordingId: 'r1',
      role: role,
      content: id,
      model: _gpt,
      createdAt: DateTime(2026, 11, 21, 9, minute),
      stopped: false,
      transcriptId: transcriptId,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();

  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    mockStorage(
      prefs: {PrefKeys.dataUseConsent: true, PrefKeys.defaultChatModel: _gpt},
      keys: {ApiProvider.openai.secureStorageKey: 'sk-again', ApiProvider.anthropic.secureStorageKey: 'sk-ant-again'},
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

  Future<void> transcribeAgain() => RecordingActions(db, 'r1', invalidate: container.invalidate).resetTranscription();

  /// The new transcription finishes: its rows, then the refresh jobs do.
  Future<Transcript> newTranscript(String id) async {
    await seedTranscript(db, 'r1', id: id, lines: [('A', 'Ann', 0, 4000, 'We need a new budget.')]);
    container.invalidate(transcriptProvider('r1'));
    return (await db.getTranscriptForRecording('r1'))!;
  }

  Future<List<UsageLog>> logs() => (db.select(db.usageLogs)..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

  test('an answer coming in during Transcribe again finishes from the old transcript and is kept above the line',
      () async {
    final held = _Held();
    http.reset((_) => held.reply);
    final vm = await open();

    final sending = vm.sendMessage('What was decided?');
    held.piece('The budget ');
    await _until(() => state().streamingText == 'The budget', 'the first piece');

    await transcribeAgain();
    await _until(() => state().transcriptId == null, 'the chat follows the reset');
    expect(state().messages.map((m) => m.content), ['What was decided?'], reason: 'the question is still shown');
    expect((state().isSending, state().streamingText), (true, 'The budget'));
    held.piece('is approved.');
    await _until(() => state().streamingText == 'The budget is approved.', 'the rest streams in');
    await held.end();
    await sending.timeout(const Duration(seconds: 2), onTimeout: () => fail('the send never finished'));

    final cost = ApiPricing.calculateChatCost(_gpt, 900, 12);
    final rows = await db.getChatMessages('r1');
    expect([for (final m in rows) (m.role, m.content, m.transcriptId, m.model, m.costUsd, m.stopped)], [
      ('user', 'What was decided?', 't1', _gpt, null, false),
      ('assistant', 'The budget is approved.', 't1', _gpt, cost, false),
    ]);
    expect((await logs()).map((l) => (l.operationType, l.model, l.inputTokens, l.outputTokens, l.costUsd, l.recordingId)),
        [('chat', _gpt, 900, 12, cost, 'r1')]);
    var s = state();
    expect((s.isSending, s.streamingText, s.error), (false, null, null));
    expect(s.messages.map((m) => m.content), ['What was decided?', 'The budget is approved.']);
    expect(s.totalCost, cost);

    final t2 = await newTranscript('t2');
    await _until(() => state().transcriptId == 't2', 'the chat follows the new transcript');
    s = state();
    expect(s.messages.every(s.isOld), isTrue);
    expect(s.transcriptBreaks, {2: t2.createdAt}, reason: 'the line sits below the kept answer');

    // A new question: only the new transcript, none of the old chat.
    http.reset((_) => FakeReply.sse(['A new budget.'], promptTokens: 50, completionTokens: 3));
    await vm.sendMessage('What is needed?').timeout(const Duration(seconds: 2));
    final sent = http.requests.single.json['messages'] as List;
    expect([for (final m in sent) m['role']], ['system', 'user']);
    expect(sent.last['content'], 'What is needed?');
    expect(jsonEncode(sent), isNot(contains('What was decided?')));
    expect(jsonEncode(sent), isNot(contains('The budget is approved.')));
    expect(sent.first['content'], contains('We need a new budget.'));
    s = state();
    expect(s.messages.map((m) => (m.content, m.transcriptId)), [
      ('What was decided?', 't1'),
      ('The budget is approved.', 't1'),
      ('What is needed?', 't2'),
      ('A new budget.', 't2'),
    ]);
    expect(s.transcriptBreaks, {2: t2.createdAt});

    // A follow-up sends the new transcript's turns only.
    http.reset((_) => FakeReply.sse(['Soon.'], promptTokens: 60, completionTokens: 1));
    await vm.sendMessage('When?');
    expect([for (final m in http.requests.single.json['messages'] as List) m['content']].skip(1),
        ['What is needed?', 'A new budget.', 'When?']);

    await vm.clearHistory().timeout(const Duration(seconds: 2), onTimeout: () => fail('Clear chat never finished'));
    expect(await db.getChatMessages('r1'), isEmpty, reason: 'Clear chat removes the old messages too');
    expect(state().transcriptBreaks, isEmpty);
  });

  test('left the page after Transcribe again: the answer still finishes and is kept, then the chat is freed', () async {
    final held = _Held();
    http.reset((_) => held.reply);
    final sub = container.listen(chatViewModelProvider('r1'), (_, _) {});
    await container.read(chatViewModelProvider('r1').future);
    final sending = container.read(chatViewModelProvider('r1').notifier).sendMessage('What was decided?');
    held.piece('Approved.');
    await _until(() => state().streamingText == 'Approved.', 'the piece');

    await transcribeAgain();
    sub.close();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(container.exists(chatViewModelProvider('r1')), isTrue, reason: 'kept while busy');
    await held.end();
    await sending.timeout(const Duration(seconds: 2));
    expect([for (final m in await db.getChatMessages('r1')) (m.content, m.transcriptId)],
        [('What was decided?', 't1'), ('Approved.', 't1')]);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(container.exists(chatViewModelProvider('r1')), isFalse, reason: 'freed once done');
  });

  test('Transcribe again resets a picked model to the Chat default and drops a stale failure', () async {
    final vm = await open();
    final sonnet = AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.anthropicSonnet);
    vm.selectModel(sonnet);
    http.reset((_) => FakeReply.json(401, {'error': {'message': 'bad key'}}));
    await vm.sendMessage('Who spoke?');
    expect(state().error, isNotNull);
    expect(state().selectedModel.id, sonnet.id);

    await transcribeAgain();
    await _until(() => state().transcriptId == null, 'the reset');
    expect((state().selectedModel.id, state().error, state().errorTitle, state().errorFix), (_gpt, null, null, null));

    // A pick on the new transcript holds.
    await newTranscript('t2');
    await _until(() => state().transcriptId == 't2', 'the new transcript');
    vm.selectModel(sonnet);
    expect(state().selectedModel.id, sonnet.id);
  });

  test('a pick made before Transcribe again is not restored when the chat opens on the new transcript', () async {
    final sub = container.listen(chatViewModelProvider('r1'), (_, _) {});
    await container.read(chatViewModelProvider('r1').future);
    final sonnet = AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.anthropicSonnet);
    container.read(chatViewModelProvider('r1').notifier).selectModel(sonnet);
    sub.close();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(container.exists(chatViewModelProvider('r1')), isFalse);

    // Freed (the page shows no chat with no transcript), then Transcribe again.
    await transcribeAgain();
    await seedTranscript(db, 'r1', id: 't2', lines: [('A', 'Ann', 0, 4000, 'Hi.')]);
    await open();
    expect(state().selectedModel.id, _gpt);
  });

  group('the "Transcribed again" lines', () {
    final at = DateTime(2026, 11, 21, 12);
    ChatState chat(List<ChatMessage> messages, {String? current = 't3'}) => ChatState(
        messages: messages,
        selectedModel: AppConstants.availableModels.first,
        transcriptId: current,
        transcriptAt: current == null ? null : at);

    test('none when every message is the current transcript\'s (or names none)', () {
      final c = chat([_msg('q', 'user', 't3', 1), _msg('a', 'assistant', null, 2)]);
      expect(c.transcriptBreaks, isEmpty);
      expect(c.messages.any(c.isOld), isFalse);
    });

    test('every message old: one line at the bottom, dated with the current transcript', () {
      final c = chat([_msg('q', 'user', 't1', 1), _msg('a', 'assistant', 't1', 2)]);
      expect(c.transcriptBreaks, {2: at});
    });

    test('old then new: one line between them', () {
      final c = chat([_msg('q1', 'user', 't1', 1), _msg('a1', 'assistant', 't1', 2), _msg('q2', 'user', 't3', 30)]);
      expect(c.transcriptBreaks, {2: at});
      expect([for (final m in c.messages) c.isOld(m)], [true, true, false]);
    });

    test('several Transcribe agains: a line at each change, the earlier ones dated by the first later message', () {
      final c = chat([
        _msg('q1', 'user', 't1', 1),
        _msg('a1', 'assistant', 't1', 2),
        _msg('q2', 'user', 't2', 10),
        _msg('a2', 'assistant', 't2', 11),
        _msg('q3', 'user', 't3', 30),
      ]);
      expect(c.transcriptBreaks, {2: DateTime(2026, 11, 21, 9, 10), 4: at});
    });

    test('several Transcribe agains, no new question yet: lines between and at the bottom', () {
      final c = chat([_msg('q1', 'user', 't1', 1), _msg('q2', 'user', 't2', 10)]);
      expect(c.transcriptBreaks, {1: DateTime(2026, 11, 21, 9, 10), 2: at});
    });

    test('no transcript yet (transcribing): the bottom line has no date', () {
      final c = chat([_msg('q1', 'user', 't1', 1)], current: null);
      expect(c.transcriptBreaks, {1: null});
    });
  });

  group('backups', () {
    Future<Map<String, dynamic>> export() async => TranscriptJson.build(
          recording: (await db.getRecording('r1'))!,
          transcript: (await db.getTranscriptForRecording('r1'))!,
          segmentList: await db.getSegments((await db.getTranscriptForRecording('r1'))!.id),
          tagList: const [],
          chatList: await db.getChatMessages('r1'),
        );

    Future<AppDatabase> restore(Map<String, dynamic> json) async {
      final fresh = memoryDb();
      addTearDown(fresh.close);
      await seedRecording(fresh, 'r1', title: 'Budget sync', audioPath: '/n.m4a');
      expect(await BackupService().restoreTranscriptJson(fresh, (await fresh.getRecording('r1'))!, json), isTrue);
      return fresh;
    }

    Future<void> chatRow(String id, String role, String? transcriptId, int minute) =>
        db.insertChatMessage(_msg(id, role, transcriptId, minute).toCompanion(true));

    test('old messages are exported marked and restored old; current ones restored current', () async {
      await chatRow('old-q', 'user', 't1', 1);
      await chatRow('old-a', 'assistant', 't1', 2);
      await transcribeAgain();
      await seedTranscript(db, 'r1', id: 't2', lines: [('A', 'Ann', 0, 4000, 'Hi.')]);
      await chatRow('new-q', 'user', 't2', 30);
      final json = await export();
      expect([for (final m in json[TranscriptJson.chat] as List) m[TranscriptJson.chatOldTranscript]], [true, true, null]);

      final fresh = await restore(jsonDecode(jsonEncode(json)) as Map<String, dynamic>);
      final restored = (await fresh.getTranscriptForRecording('r1'))!;
      final rows = await fresh.getChatMessages('r1');
      final c = ChatState(messages: rows, selectedModel: AppConstants.availableModels.first, transcriptId: restored.id);
      expect([for (final m in rows) (m.content, c.isOld(m))], [('old-q', true), ('old-a', true), ('new-q', false)]);
      expect(rows.last.transcriptId, restored.id);
    });

    test('a backup from before the mark (no oldTranscript key) restores every message as current', () async {
      await chatRow('q', 'user', null, 1);
      await chatRow('a', 'assistant', null, 2);
      final json = await export();
      final chat = json[TranscriptJson.chat] as List;
      expect(chat.every((m) => !(m as Map).containsKey(TranscriptJson.chatOldTranscript)), isTrue);
      final fresh = await restore(jsonDecode(jsonEncode(json)) as Map<String, dynamic>);
      final restored = (await fresh.getTranscriptForRecording('r1'))!;
      expect([for (final m in await fresh.getChatMessages('r1')) (m.content, m.transcriptId)],
          [('q', restored.id), ('a', restored.id)]);
    });
  });
}
