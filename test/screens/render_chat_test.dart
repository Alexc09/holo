// S3 — Chat tab render shots. Answers are seeded into the database (canned
// replies); no network.
@Tags(['screens'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/api/ai_http.dart' show CancelToken;
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';

import 'fixtures.dart';
import 'harness.dart';

String _chat(String id) => HoloRoutes.transcript(id, tab: RecordingTab.chat);

/// Seeds one question + answer for r-emptychat; [citeFirstN] cites that many
/// transcript lines (0 = no sources), or [cite] lists the line indexes to cite.
Future<void> Function(AppDatabase) _seedAnswer(String q, String a, {int citeFirstN = 0, List<int>? cite}) => (db) async {
      final t = await db.getTranscriptForRecording('r-emptychat');
      final segs = await db.getSegments(t!.id);
      final ids = cite != null ? [for (final i in cite) segs[i].id] : segs.take(citeFirstN).map((s) => s.id).toList();
      final sources = ids.isEmpty ? null : jsonEncode(ids);
      final when = at(0, 16, 40);
      await db.into(db.chatMessages).insert(ChatMessagesCompanion.insert(
        id: 'ec-q', recordingId: 'r-emptychat', role: 'user', content: q, model: modelId('Claude Sonnet 5.6'), createdAt: Value(when),
      ));
      await db.into(db.chatMessages).insert(ChatMessagesCompanion.insert(
        id: 'ec-a',
        recordingId: 'r-emptychat',
        role: 'assistant',
        content: a,
        model: modelId('Claude Sonnet 5.6'),
        createdAt: Value(when.add(const Duration(seconds: 12))),
        costUsd: const Value(0.012),
        sources: Value(sources),
      ));
    };

const _email =
    'Subject: Product designer — next steps\n\nHi all,\n\nThanks for taking part in today’s debrief. Both of us liked the portfolio, and the booking-flow case study stood out as the strongest piece. The whiteboard exercise ran a little slow, but the reasoning was clear throughout.\n\nWe’ve agreed to move the candidate to the final round. Ben will send team-lunch times today so we can lock in a date.\n\nBest,\nEmma';

const _actions =
    'Two action items came out of the debrief:\n\n1. Move the candidate to the final round — both interviewers agreed after the portfolio review.\n2. Ben sets up the team lunch and sends times today.';

/// Asks nobody: the shot feeds [answer] and [think]; picking never ends.
class _WaitingChat extends ChatService {
  final answer = StreamController<String>();
  late void Function(String delta) think;

  @override
  Future<ChatReply> sendPickRequest(String prompt,
          {required String model, ProviderKeys? keys, required CancelToken cancel}) =>
      Completer<ChatReply>().future;

  @override
  Stream<String> sendMessageStream(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? summary,
    bool citations = false,
    String? system,
    void Function(int inputTokens, int outputTokens)? onUsage,
    void Function(String model)? onBilledModel,
    bool cache = false,
    int systemStable = 0,
    void Function(int written, int read)? onCacheUsage,
    void Function(String delta)? onThinking,
    CancelToken? cancel,
  }) {
    think = onThinking!;
    return answer.stream;
  }
}

const _thinkingText = '**Finding the action items**\n\nThe debrief ends with next steps, so I start there. Emma and Ben '
    'both liked the portfolio, and they agree on the final round.\n\n**Checking who does what**\n\nBen offers to set up the '
    'team lunch and to send times today. Nobody else takes a task on. I should name both items, with Ben on the second one';

void main() {
  forBothThemes('chat-empty', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _chat('r-emptychat'));
    await h.settle(800);
    await h.shot('chat-empty-$s');
  });

  forBothThemes('chat-answer', (tester, theme, s) async {
    final h = await ScreenHarness.pump(
      tester,
      theme: theme,
      route: _chat('r-emptychat'),
      seedExtra: _seedAnswer('Draft a follow-up email', _email),
    );
    await h.settle(800);
    await h.shot('chat-answer-$s');
  });

  forBothThemes('chat-citations', (tester, theme, s) async {
    final h = await ScreenHarness.pump(
      tester,
      theme: theme,
      route: _chat('r-emptychat'),
      // Source 1 is Ben at 1:48 (line 4), so the jump has to scroll and seek.
      seedExtra: _seedAnswer('What were the action items?', _actions, cite: [3, 1]),
    );
    await h.settle(800);
    await h.jumpScroll(100000);
    await h.shot('chat-citations-$s');
    await h.tap(find.bySemanticsLabel(RegExp(r'^Source 1:')), settleMs: 1200);
    await h.shot('chat-cite-jump-$s');
  });

  forBothThemes('chat-long', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _chat('r-longchat'));
    await h.settle(1200);
    await h.shot('chat-long-$s');
  });

  forBothThemes('chat-model-menu', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _chat('r-emptychat'));
    await h.settle(600);
    await h.tap(find.bySemanticsLabel(RegExp(r'^Chat model: ')), settleMs: 1000);
    await h.shot('chat-model-menu-$s');
    // Hold the 3rd row (GPT-6.1 Terra) → "per question" price bubble.
    final terra = find.text('GPT-6.1 Terra');
    if (terra.evaluate().isNotEmpty) {
      // The menu opens scrolled to the selected row (Claude Sonnet 5.6). This shot wants it scrolled to the top
      // (OpenAI group, Terra 3rd row, bubble above it), so jump the menu's list to 0 first.
      final menuScroll = find.descendant(of: find.byType(Overlay), matching: find.byType(Scrollable));
      if (menuScroll.evaluate().isNotEmpty) await h.jumpScroll(0, scrollable: menuScroll.last);
      await h.settle(300);
      await h.reveal(terra.first);
      await h.holdAt(tester.getCenter(terra.first), hold: const Duration(milliseconds: 800));
      await h.shot('chat-hold-price-$s');
      await h.release();
      await h.settle(600);
      // Diagnostic only: a released hold must never pick the row.
      final trigger = find.bySemanticsLabel(RegExp(r'^Chat model: '));
      final label = trigger.evaluate().isEmpty ? '?' : tester.getSemantics(trigger.first).label;
      // ignore: avoid_print
      print('chat-hold-release-$s: menu still open=${find.text('GPT-6.1 Terra').evaluate().isNotEmpty} trigger="$label"');
    }
    // Releasing a hold picks that row and closes the menu: open it again.
    if (find.textContaining('Muse Ember').evaluate().isEmpty) {
      await h.tap(find.bySemanticsLabel(RegExp(r'^Chat model: ')), settleMs: 1000);
    }
    final llama = find.textContaining('Muse Ember');
    if (llama.evaluate().isNotEmpty) {
      await tester.ensureVisible(llama.first);
      await h.settle(300);
      await h.holdAt(tester.getCenter(llama.first), hold: const Duration(milliseconds: 800));
      await h.shot('chat-hold-price-openrouter-$s');
      await h.release();
    }
  });

  // Transcribe again keeps the chat: the old question and answer (no
  // sources) above a "Transcribed again" line, then a question on the new
  // transcript with its sources.
  forBothThemes('chat-transcribed-again', (tester, theme, s) async {
    final h = await ScreenHarness.pump(
      tester,
      theme: theme,
      route: _chat('r-emptychat'),
      seedExtra: (db) async {
        final t = (await db.getTranscriptForRecording('r-emptychat'))!;
        final segs = await db.getSegments(t.id);
        final sonnet = modelId('Claude Sonnet 5.6');
        Future<void> row(String id, String role, String content, String transcriptId, DateTime when,
                {List<int> cite = const []}) =>
            db.into(db.chatMessages).insert(ChatMessagesCompanion.insert(
                  id: id,
                  recordingId: 'r-emptychat',
                  role: role,
                  content: content,
                  model: sonnet,
                  createdAt: Value(when),
                  costUsd: Value(role == 'assistant' ? 0.012 : null),
                  sources: Value(cite.isEmpty ? null : jsonEncode([for (final i in cite) segs[i].id])),
                  transcriptId: Value(transcriptId),
                ));
        await row('o-q', 'user', 'Who runs the team lunch?', 'old-transcript', at(1, 16, 40));
        await row('o-a', 'assistant', 'Ben sets up the team lunch and sends times today.', 'old-transcript',
            at(1, 16, 41), cite: [3]);
        await row('n-q', 'user', 'What were the action items?', t.id, at(0, 16, 40));
        await row('n-a', 'assistant', _actions, t.id, at(0, 16, 41), cite: [3, 1]);
      },
    );
    await h.settle(800);
    await h.jumpScroll(430); // the chat opens at its end; show the line
    await h.shot('chat-transcribed-again-$s');
  });

  // An answer on its way: the time alone, then with the model's thinking,
  // then the answer in its place; also on a narrow phone at 170 % text.
  forBothThemes('chat-thinking', (tester, theme, s) async {
    var now = DateTime.now();
    final chat = _WaitingChat();
    final h = await ScreenHarness.pump(tester, theme: theme, route: _chat('r-emptychat'), overrides: [
      chatServiceProvider.overrideWithValue(chat),
      clockProvider.overrideWithValue(() => now),
    ]);
    final vm = h.container.read(chatViewModelProvider('r-emptychat').notifier);
    vm.selectModel(AppConstants.availableModels.firstWhere((m) => m.id == 'muse-spark-1.3'));
    unawaited(vm.sendMessage('What were the action items?'));
    await h.settle(600);
    now = now.add(const Duration(seconds: 6));
    await h.settle(1100);
    await h.shot('chat-thinking-time-$s');
    chat.think(_thinkingText);
    now = now.add(const Duration(seconds: 18));
    await h.settle(1100);
    await h.shot('chat-thinking-$s');
    tester.platformDispatcher.textScaleFactorTestValue = 1.7;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.physicalSize = const Size(320 * kDpr, 720 * kDpr);
    now = now.add(const Duration(minutes: 1));
    await h.settle(1200);
    await h.jumpScroll(100000);
    await h.shot('chat-thinking-320-170-$s');
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.view.physicalSize = kPhysical;
    chat.answer.add('Two action items came out of the debrief:\n\n1. Move the candidate to the');
    await h.settle(1200);
    await h.shot('chat-thinking-answer-starts-$s');
    vm.stop();
    await h.settle(600);
  });

  forBothThemes('ask-thinking', (tester, theme, s) async {
    var now = DateTime.now();
    for (final picking in [true, false]) {
      final chat = _WaitingChat();
      final h = await ScreenHarness.pump(tester, theme: theme, route: HoloRoutes.askAcrossPath, overrides: [
        libraryChatServiceProvider.overrideWithValue(chat),
        clockProvider.overrideWithValue(() => now),
      ], seedExtra: (db) async {
        if (!picking) return;
        // Too long to read whole: holo first picks.
        final t = (await db.getTranscriptForRecording('r-emptychat'))!;
        await db.customUpdate('UPDATE transcripts SET full_text = ? WHERE id = ?',
            variables: [Variable.withString('word ' * 80000), Variable.withString(t.id)]);
      });
      final vm = h.container.read(libraryChatViewModelProvider.notifier);
      await h.settle(400);
      vm.selectModel(AppConstants.availableModels.firstWhere((m) => m.id == 'muse-spark-1.3'));
      unawaited(vm.sendMessage('What did we agree on this week?'));
      await h.settle(800);
      now = now.add(Duration(seconds: picking ? 4 : 31));
      if (!picking) chat.think(_thinkingText);
      await h.settle(1200);
      await h.shot('ask-thinking-${picking ? 'picking' : 'answer'}-$s');
      vm.stop();
      await h.settle(600);
      if (picking) await ScreenHarness.finish(tester);
    }
  });
}
