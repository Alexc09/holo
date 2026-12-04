// QA (settings) chat bug, on screen: with no key, the first send toasted
// "No API key" and the second and third said nothing (the toast was deduped
// on its text). Every failed send now toasts, naming the provider with an
// "Add key" action, and each failed question shows "Not answered" + Retry;
// Retry re-sends that question in place instead of adding another.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/screens/chat_screen.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';

import 'screens/harness.dart';
import 'support/fake_http.dart';

void main() {
  testWidgets('every failed send toasts, and each failed question offers Retry', (tester) async {
    await loadAppFonts();
    try {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r1', tab: RecordingTab.chat),
      );
      final vm = h.container.read(chatViewModelProvider('r1').notifier);
      // The demo set has no OpenRouter key.
      vm.selectModel(AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openRouterMistralLarge));
      final before = (await tester.runAsync(() => h.db.getChatMessages('r1')))!.length;

      Future<void> waitForToastToGo() async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await h.settle(300);
        // Only the composer's key line stays (2026-11-28): the toast went.
        expect(find.text('No OpenRouter key yet'), findsOneWidget);
      }

      Finder inChat(String text) => find.descendant(of: find.byType(ChatTab), matching: find.text(text));

      for (final q in ['q1', 'q2', 'q3']) {
        unawaited(vm.sendMessage(q));
        await h.settle(900);
        // The toast, and the composer's key line under the box.
        expect(find.text('No OpenRouter key yet'), findsNWidgets(2), reason: 'send "$q" says why it failed');
        expect(find.text('Add key'), findsNWidgets(2));
        await waitForToastToGo();
      }
      expect(inChat('Not answered'), findsNWidgets(3));
      expect(inChat('Retry'), findsNWidgets(3));

      await h.tap(inChat('Retry').last, settleMs: 900);
      expect(find.text('No OpenRouter key yet'), findsNWidgets(2), reason: 'a failed Retry says why too');
      expect((await tester.runAsync(() => h.db.getChatMessages('r1')))!.length, before + 3,
          reason: 'Retry re-sends the question in place, it never adds another');
      expect(inChat('Not answered'), findsNWidgets(3));
    } finally {
      await ScreenHarness.finish(tester);
    }
  }, timeout: const Timeout(Duration(seconds: 120)));

  // QA fix1 re-test: on a flaky network, sends ended "Not answered" with no
  // toast in any frame. "No connection" had no action, so any tap closed it.
  testWidgets('a dropped connection: "No connection" with Retry survives a stray tap; Retry answers', (tester) async {
    final http = FakeHttp();
    HttpOverrides.global = http;
    addTearDown(() => HttpOverrides.global = null);
    http.handler = (_) => throw const SocketException('Connection reset by peer');
    await loadAppFonts();
    try {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r1', tab: RecordingTab.chat),
      );
      final vm = h.container.read(chatViewModelProvider('r1').notifier);
      vm.selectModel(AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.openAiTextModel));
      final before = (await tester.runAsync(() => h.db.getChatMessages('r1')))!.length;
      unawaited(vm.sendMessage('Who sends the numbers?'));
      await h.settle(900);
      expect(find.text('No connection'), findsOneWidget);

      // A stray tap elsewhere (the tab row) leaves it up.
      await tester.tapAt(tester.getTopLeft(find.byType(ChatTab)) + const Offset(40, 40));
      await h.settle(600);
      expect(find.text('No connection'), findsOneWidget, reason: 'an action toast isn’t closed by a stray tap');

      http.handler = (_) => FakeReply.sse(['Ben does.'], promptTokens: 10, completionTokens: 2);
      // The toast's Retry (the other one sits under the question).
      final inChat = find.descendant(of: find.byType(ChatTab), matching: find.text('Retry')).evaluate().toSet();
      final toastRetry = find.byElementPredicate((e) => e.widget is Text && (e.widget as Text).data == 'Retry' && !inChat.contains(e));
      expect(toastRetry, findsOneWidget);
      await h.tap(toastRetry, settleMs: 1200);

      final rows = (await tester.runAsync(() => h.db.getChatMessages('r1')))!;
      expect(rows.length, before + 2, reason: 'the question once, then its answer');
      expect(rows.last.content, 'Ben does.');
      expect(find.descendant(of: find.byType(ChatTab), matching: find.text('Not answered')), findsNothing);
    } finally {
      await ScreenHarness.finish(tester);
    }
  }, timeout: const Timeout(Duration(seconds: 120)));

  // QA live bug 5: a made-up custom model's error was raw and gone in under
  // 2 s (6 s intended).
  testWidgets('a made-up custom model: plain toast with "Custom models", up for its full time', (tester) async {
    final http = FakeHttp();
    HttpOverrides.global = http;
    addTearDown(() => HttpOverrides.global = null);
    http.handler = (_) => FakeReply.json(400, {'message': 'The provided model identifier is invalid.'});
    await loadAppFonts();
    try {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r1', tab: RecordingTab.chat),
      );
      await tester.runAsync(CustomModelStore.load);
      final vm = h.container.read(chatViewModelProvider('r1').notifier);
      // The demo set's Bedrock custom model, and a Bedrock key.
      vm.selectModel(const AIModel(id: 'us.deepseek.r1-v1:0', displayName: 'DeepSeek R1', provider: 'bedrock'));
      unawaited(vm.sendMessage('Hey'));
      await h.settle(900);
      const title = 'Bedrock doesn’t recognise this model';
      expect(find.text(title), findsOneWidget);
      expect(find.text('Check the ID “us.deepseek.r1-v1:0” in Settings › Custom models.'), findsOneWidget);
      expect(find.text('Custom models'), findsOneWidget);
      expect(find.textContaining('Exception'), findsNothing);

      await h.settle(3000);
      expect(find.text(title), findsOneWidget, reason: 'still up 3 s later');
    } finally {
      CustomModelStore.setForTest(const []);
      await ScreenHarness.finish(tester);
    }
  }, timeout: const Timeout(Duration(seconds: 120)));
}
