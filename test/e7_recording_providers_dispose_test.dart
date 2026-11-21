// E7: a recording's providers (its lines, live transcript row, tags, chat)
// are freed once its page is closed and nothing else watches them, so a long
// session doesn't keep every opened recording and its live queries around.
// What the user sees must not change: an answer that is streaming when they
// leave is still saved (and still streaming if they come back in time), the
// chat's history and picked model are there on return, and tags, the gist
// and the lines update live while the page is open.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/screens/chat_screen.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/widgets/chat_composer.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/transcription/providers/recording_page_providers.dart';
import 'package:holo/features/transcription/providers/tag_provider.dart';
import 'package:holo/features/transcription/providers/transcription_provider.dart';
import 'package:holo/features/transcription/screens/transcript_viewer_screen.dart';

import 'screens/harness.dart';
import 'support/fake_http.dart';

late final FakeHttp _http;

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
  }
}

/// Home, then [id]'s page pushed on top (so it can be popped).
Future<ScreenHarness> _open(WidgetTester tester, {String id = 'r1', RecordingTab tab = RecordingTab.chat}) async {
  final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
  await _push(h, id: id, tab: tab);
  return h;
}

Future<void> _push(ScreenHarness h, {String id = 'r1', RecordingTab tab = RecordingTab.chat}) async {
  h.router.push(HoloRoutes.transcript(id, tab: tab));
  await h.settle(1200);
  expect(find.byType(TranscriptViewerScreen), findsOneWidget);
}

Future<void> _pop(ScreenHarness h) async {
  h.router.pop();
  await h.settle(1200);
  expect(find.byType(TranscriptViewerScreen), findsNothing);
}

Finder _inChat(String text) =>
    find.descendant(of: find.byType(ChatTab), matching: find.textContaining(text, findRichText: true));

/// An OpenAI answer the test feeds piece by piece.
class _HeldAnswer {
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

/// Starts asking [question] on r1's open chat with the OpenAI model (the
/// demo set has its key), answered by [answer].
Future<void> _ask(ScreenHarness h, _HeldAnswer answer, String question) async {
  _http.reset((_) => answer.reply);
  final vm = h.container.read(chatViewModelProvider('r1').notifier);
  vm.selectModel(AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openAiTextModel));
  unawaited(vm.sendMessage(question));
  await h.settle(600);
}

bool _alive(ProviderContainer c, String id) =>
    c.exists(transcriptProvider(id)) ||
    c.exists(liveTranscriptProvider(id)) ||
    c.exists(recordingProvider(id)) ||
    c.exists(tagsForRecordingProvider(id)) ||
    c.exists(chatStatsProvider(id)) ||
    c.exists(chatViewModelProvider(id));

Map<String, bool> _which(ProviderContainer c, String id) => {
      'transcript': c.exists(transcriptProvider(id)),
      'liveTranscript': c.exists(liveTranscriptProvider(id)),
      'recording': c.exists(recordingProvider(id)),
      'tags': c.exists(tagsForRecordingProvider(id)),
      'chatStats': c.exists(chatStatsProvider(id)),
      'chat': c.exists(chatViewModelProvider(id)),
    };

void main() {
  _http = useFakeHttp();

  testWidgets('leave mid-answer and come back while it streams: the answer is still coming, then saved', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester);
      final answer = _HeldAnswer();
      await _ask(h, answer, 'Who sends the quotes?');
      answer.piece('Tom sends ');
      await h.settle(400);
      expect(_inChat('Tom sends'), findsOneWidget);

      await _pop(h);
      answer.piece('Sarah the quotes.');
      await h.settle(400);

      await _push(h);
      expect(_inChat('Tom sends Sarah the quotes.'), findsOneWidget, reason: 'the same answer, still streaming');
      expect(h.container.read(chatViewModelProvider('r1')).value!.isSending, isTrue);

      await answer.end();
      await h.settle(900);
      final rows = (await tester.runAsync(() => h.db.getChatMessages('r1')))!;
      expect(rows.last.role, 'assistant');
      expect(rows.last.content, 'Tom sends Sarah the quotes.');
      expect(rows[rows.length - 2].content, 'Who sends the quotes?');
      expect(_inChat('Tom sends Sarah the quotes.'), findsOneWidget);
      expect(h.container.read(chatViewModelProvider('r1')).value!.isSending, isFalse);
    });
  }, timeout: const Timeout(Duration(seconds: 120)));

  testWidgets('leave mid-answer and stay away: the answer finishes, is saved and logged, and shows on return', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester);
      final usageBefore = (await tester.runAsync(() => h.db.getCostTotalsByOperation(recordingId: 'r1')))!['chat'] ?? 0;
      final answer = _HeldAnswer();
      await _ask(h, answer, 'Who sends the quotes?');
      answer.piece('Tom ');
      await h.settle(400);

      await _pop(h);
      answer.piece('does.');
      await answer.end();
      await h.settle(900);

      final rows = (await tester.runAsync(() => h.db.getChatMessages('r1')))!;
      expect(rows.last.role, 'assistant');
      expect(rows.last.content, 'Tom does.');
      expect(rows.last.stopped, isFalse);
      final usageAfter = (await tester.runAsync(() => h.db.getCostTotalsByOperation(recordingId: 'r1')))!['chat'] ?? 0;
      expect(usageAfter, greaterThan(usageBefore), reason: 'its cost is logged');

      await _push(h);
      expect(_inChat('Tom does.'), findsOneWidget);
      expect(_inChat('Who sends the quotes?'), findsOneWidget);
    });
  }, timeout: const Timeout(Duration(seconds: 120)));

  testWidgets('history, the picked model and the unsent draft are there after leaving and coming back', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester);
      final before = h.container.read(chatViewModelProvider('r1')).value!;
      expect(before.messages, hasLength(4));
      expect(_inChat('Who is fixing the permissions screen?'), findsOneWidget);
      expect(before.selectedModel.id, isNot(AppConstants.openAiTextModel), reason: 'precondition: the pick differs from the default');
      h.container
          .read(chatViewModelProvider('r1').notifier)
          .selectModel(AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openAiTextModel));
      await h.settle(200);
      final field = find.descendant(of: find.byType(ChatComposer), matching: find.byType(EditableText));
      await tester.enterText(field, 'And the export');
      await h.settle(200);

      await _pop(h);
      await _push(h);

      final after = h.container.read(chatViewModelProvider('r1')).value!;
      expect(after.messages.map((m) => m.id), before.messages.map((m) => m.id));
      expect(_inChat('Who is fixing the permissions screen?'), findsOneWidget);
      expect(after.selectedModel.id, AppConstants.openAiTextModel, reason: 'a model picked in this chat stays picked');
      expect(tester.widget<EditableText>(field).controller.text, 'And the export',
          reason: 'the unsent draft is kept per recording (QA 1b-B3, ChatDrafts)');
    });
  }, timeout: const Timeout(Duration(seconds: 120)));

  testWidgets('Undo on "Chat cleared" after leaving puts the chat back, also in a chat reopened since', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester);
      final vm = h.container.read(chatViewModelProvider('r1').notifier);
      final removed = (await tester.runAsync(vm.clearHistory))!;
      expect(removed, hasLength(4));
      await h.settle(300);

      await _pop(h);
      await _push(h);
      expect(_inChat('Who is fixing the permissions screen?'), findsNothing);

      // The toast outlives the page; its Undo holds the chat it came from.
      await tester.runAsync(() => vm.restoreHistory(removed));
      await h.settle(600);
      expect(_inChat('Who is fixing the permissions screen?'), findsOneWidget);
      expect((await tester.runAsync(() => h.db.getChatMessages('r1')))!, hasLength(4));
    });
  }, timeout: const Timeout(Duration(seconds: 120)));

  testWidgets('tags, the summary and the lines update live while the page is open', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, tab: RecordingTab.transcript);
      expect(find.text('budget'), findsNothing);

      await tester.runAsync(() => h.db.insertTagsForRecording('r1', ['budget'], isAutoGenerated: false));
      await h.settle(600);
      expect(find.text('budget'), findsOneWidget, reason: 'a new tag shows at once');

      // A background job edits lines, then invalidates the transcript.
      final t = (await tester.runAsync(() => h.db.getTranscriptForRecording('r1')))!;
      final segs = (await tester.runAsync(() => h.db.getSegments(t.id)))!;
      await tester.runAsync(() => h.db.updateSegment(segs.first.id, segmentText: 'Okay, three things today.'));
      h.container.invalidate(transcriptProvider('r1'));
      await h.settle(600);
      expect(find.textContaining('Okay, three things today.', findRichText: true), findsWidgets);

      // A summary saved by a job shows without anyone invalidating.
      await h.tapText('Summary', settleMs: 900);
      await tester.runAsync(() => h.db.saveSummary(t.id, summary: 'Offline mode slips a week.', model: 'gpt-6-luna'));
      await h.settle(900);
      expect(find.textContaining('Offline mode slips a week.', findRichText: true), findsWidgets);
    });
  }, timeout: const Timeout(Duration(seconds: 120)));

  testWidgets("a recording's providers are freed once its page is popped and nothing watches them", (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, tab: RecordingTab.chat);
      // The transcript tab too, so every per-recording provider has run.
      await h.tapText('Transcript', settleMs: 900);
      expect(_alive(h.container, 'r1'), isTrue, reason: 'precondition: the page uses them');

      await _pop(h);
      expect(_which(h.container, 'r1').values.where((v) => v), isEmpty, reason: '${_which(h.container, 'r1')}');
    });
  }, timeout: const Timeout(Duration(seconds: 120)));

  testWidgets('a chat answer that finished while away is freed with the rest', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester);
      final answer = _HeldAnswer();
      await _ask(h, answer, 'Who sends the quotes?');
      answer.piece('Tom ');
      await h.settle(400);

      await _pop(h);
      expect(h.container.exists(chatViewModelProvider('r1')), isTrue, reason: 'kept while the answer streams');
      answer.piece('does.');
      await answer.end();
      await h.settle(900);
      expect(_which(h.container, 'r1').values.where((v) => v), isEmpty, reason: '${_which(h.container, 'r1')}');
    });
  }, timeout: const Timeout(Duration(seconds: 120)));
}
