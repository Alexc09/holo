// D22: the Chat tab's "New chat" button. A chat
// with messages shows "This chat · N messages" with "+ New chat" at the end;
// an empty chat never does. New chat asks first, clears the chat (the
// suggestions come back), and the "Chat cleared" toast's Undo puts the same
// messages back. Usage logs and the recording's cost totals keep the spend.
// A reply that is streaming is stopped and saved (cost logged) before the
// clear, and nothing lands after it. RTL mirrors; 2.0x text never overflows.
// The row is sticky (under the tabs):
// it scrolls in with the panel, then stays pinned under the tabs, on top of
// the thread, and still works there. "New chat" is `.btn-text` size: 14/20.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/router/holo_routes.dart';
import 'package:vesper/core/services/key_health.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/full_screen_overlay.dart';
import 'package:vesper/core/widgets/holo_icon.dart';
import 'package:vesper/features/chat/screens/chat_screen.dart';
import 'package:vesper/features/chat/view_models/chat_view_model.dart';
import 'package:vesper/features/home/providers/recordings_provider.dart';

import 'screens/fixtures.dart';
import 'screens/harness.dart';
import 't1_fake_http.dart';

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
  }
}

/// Seeds [n] messages (question, answer, question, ...) into r-emptychat.
Future<void> Function(AppDatabase) _seed(int n) => (db) async {
      final when = at(0, 16, 40);
      for (var i = 0; i < n; i++) {
        await db.into(db.chatMessages).insert(ChatMessagesCompanion.insert(
              id: 'ec-$i',
              recordingId: 'r-emptychat',
              role: i.isEven ? 'user' : 'assistant',
              content: i.isEven ? 'What were the action items?' : 'Ben sends the lunch times today.',
              model: modelId('Claude Sonnet 5.5'),
              createdAt: Value(when.add(Duration(seconds: i))),
              costUsd: Value(i.isEven ? null : 0.012),
            ));
      }
    };

Future<ScreenHarness> _open(WidgetTester tester, String id, {int seed = 0, TextDirection? dir}) => ScreenHarness.pump(
      tester,
      theme: HoloThemeId.light,
      route: HoloRoutes.transcript(id, tab: RecordingTab.chat),
      seedExtra: seed > 0 ? _seed(seed) : null,
      textDirection: dir,
    );

Finder get _newChat => find.descendant(of: find.byType(ChatTab), matching: find.text('New chat'));
Finder get _suggestion => find.descendant(of: find.byType(ChatTab), matching: find.text('What were the action items?'));
Finder get _list => find.descendant(of: find.byType(ChatTab), matching: find.byType(Scrollable)).first;
Finder _bar(int n) => find.descendant(of: find.byType(ChatTab), matching: find.text('This chat · $n message${n == 1 ? '' : 's'}'));

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 200; i++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition not reached');
}

void main() {
  group('the row', () {
    testWidgets('is hidden on an empty chat, which shows the suggestions', (tester) async {
      await _run(tester, () async {
        await _open(tester, 'r-emptychat');
        expect(_suggestion, findsOneWidget);
        expect(_newChat, findsNothing);
        expect(find.textContaining('This chat ·'), findsNothing);
      });
    });

    testWidgets('says "1 message" for one message', (tester) async {
      await _run(tester, () async {
        await _open(tester, 'r-emptychat', seed: 1);
        expect(_bar(1), findsOneWidget);
        expect(_newChat, findsOneWidget);
      });
    });

    testWidgets('says "2 messages" for two, above the meta line; New chat is a button', (tester) async {
      await _run(tester, () async {
        final handle = tester.ensureSemantics();
        await _open(tester, 'r-emptychat', seed: 2);
        expect(_bar(2), findsOneWidget);
        final meta = find.descendant(of: find.byType(ChatTab), matching: find.textContaining('1 question'));
        expect(tester.getRect(_bar(2)).bottom, lessThanOrEqualTo(tester.getRect(meta).top));
        expect(tester.getSemantics(find.bySemanticsLabel('New chat')), matchesSemantics(
          label: 'New chat',
          isButton: true,
          isEnabled: true,
          hasEnabledState: true,
          hasTapAction: true,
        ));
        // Text start and the button's label end line up with the messages.
        final tab = tester.getRect(find.byType(ChatTab));
        expect(tester.getRect(_bar(2)).left, closeTo(tab.left + 20, .5));
        expect(tester.getRect(_newChat).right, closeTo(tab.right - 20, .5));
        handle.dispose();
      });
    });
  });

  testWidgets('stays pinned under the tabs while the thread scrolls, and still works there', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r-emptychat', seed: 30);
      // The tabs bar widget includes its 16 dp fade below the 48 dp tabs.
      final tabs = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'RecordingTabsBar');
      double tabsBottom() => tester.getRect(tabs).bottom - 16;
      final row = find.ancestor(of: _bar(30), matching: find.byType(ColoredBox)).first;
      final pos = tester.state<ScrollableState>(_list).position;
      // The chat opens at its latest message, far past the row: it is still
      // there, right under the tabs.
      expect(pos.pixels, greaterThan(1500));
      expect(_bar(30), findsOneWidget);
      expect(tester.getRect(row).top, closeTo(tabsBottom(), .5));
      expect(tester.getRect(row).width, tester.getRect(find.byType(ChatTab)).width, reason: 'full width, page colour');
      final pinned = tester.getRect(row);

      await h.jumpScroll(pos.pixels - 600, scrollable: _list);
      expect(tester.getRect(row), pinned, reason: 'scrolling the thread does not move it');
      // A message scrolled under it is covered: a tap there reaches the row.
      final hit = tester.hitTestOnBinding(tester.getRect(_bar(30)).center);
      expect(hit.path.any((e) => e.target == tester.renderObject(_bar(30))), isTrue);

      // At the top it scrolls with the panel, 16 dp under the tabs.
      await h.jumpScroll(0, scrollable: _list);
      expect(tester.getRect(row).top, closeTo(tabsBottom() + 16, .5));

      await h.jumpScroll(pos.maxScrollExtent, scrollable: _list);
      expect(tester.getRect(row), pinned);
      await h.tap(_newChat);
      expect(find.text('Clear this chat?'), findsOneWidget);
      await h.tapText('Cancel');
      expect(_bar(30), findsOneWidget);
    });
  });

  testWidgets('New chat is the design\'s text button size: 14 label, 20 dp icon, 44 dp tall', (tester) async {
    await _run(tester, () async {
      await _open(tester, 'r-emptychat', seed: 2);
      final label = tester.widget<Text>(_newChat);
      expect(label.style!.fontSize, 14);
      expect(label.style!.fontWeight, FontWeight.w600);
      final icon = find.descendant(of: find.byType(ChatTab), matching: find.byType(HoloIcon));
      expect(tester.getSize(icon.first), const Size(20, 20));
      expect(tester.getSize(find.ancestor(of: _newChat, matching: find.byType(HoloPressable)).first).height, 44);
    });
  });

  testWidgets('New chat asks first, clears to the suggestions, keeps the spend, and Undo brings it back', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r1');
      await h.jumpScroll(0, scrollable: _list); // the chat opens at its latest message
      final usageBefore = (await tester.runAsync(h.db.getAllUsageLogs))!.length;
      final costBefore = (await tester.runAsync(() => h.db.getCostTotalsByOperation(recordingId: 'r1')))!;
      expect(costBefore['chat'], greaterThan(0));
      expect(_bar(4), findsOneWidget);

      await h.tap(_newChat);
      expect(find.text('Clear this chat?'), findsOneWidget);
      expect(
        find.text('This removes every question and answer here. The transcript and summary stay. Past costs stay in API usage.'),
        findsOneWidget,
      );
      // Cancel leaves everything as it was.
      await h.tapText('Cancel');
      expect(_bar(4), findsOneWidget);
      expect((await tester.runAsync(() => h.db.getChatMessages('r1')))!, hasLength(4));

      await h.tap(_newChat);
      await h.tap(find.text('Clear chat'), settleMs: 900);
      expect((await tester.runAsync(() => h.db.getChatMessages('r1')))!, isEmpty);
      expect(_suggestion, findsOneWidget);
      expect(_newChat, findsNothing);
      expect(find.text('Chat cleared'), findsOneWidget);
      expect((await tester.runAsync(h.db.getAllUsageLogs))!.length, usageBefore, reason: 'usage logs are never deleted');
      final costAfter = (await tester.runAsync(() => h.db.getCostTotalsByOperation(recordingId: 'r1')))!;
      expect(costAfter['chat'], closeTo(costBefore['chat']!, 1e-9), reason: 'the cost link still counts past chat spend');

      await h.tapText('Undo', settleMs: 900);
      expect((await tester.runAsync(() => h.db.getChatMessages('r1')))!, hasLength(4));
      expect(_suggestion, findsNothing);
      await h.jumpScroll(0, scrollable: _list); // the restored chat opens at its latest message again
      expect(_bar(4), findsOneWidget);
    });
  });

  testWidgets('RTL mirrors: the text on the right, New chat on the left', (tester) async {
    await _run(tester, () async {
      await _open(tester, 'r-emptychat', seed: 2, dir: TextDirection.rtl);
      final tab = tester.getRect(find.byType(ChatTab));
      final text = tester.getRect(_bar(2));
      final button = tester.getRect(_newChat);
      expect(button.right, lessThan(text.left));
      expect(text.right, closeTo(tab.right - 20, .5));
      expect(button.left, closeTo(tab.left + 20, .5));
    });
  });

  testWidgets('no overflow at 2.0x text, both ends stay on screen', (tester) async {
    await _run(tester, () async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = await _open(tester, 'r1');
      await h.jumpScroll(0, scrollable: _list);
      expect(tester.takeException(), isNull);
      final tab = tester.getRect(find.byType(ChatTab));
      for (final f in [_bar(4), _newChat]) {
        final r = tester.getRect(f);
        expect(r.left, greaterThanOrEqualTo(tab.left));
        expect(r.right, lessThanOrEqualTo(tab.right));
      }
      expect(tester.getRect(_bar(4)).right, lessThan(tester.getRect(_newChat).left));
    });
  });

  group('the chat itself', () {
    final http = FakeHttp();
    late AppDatabase db;
    late ProviderContainer container;
    const rid = 'r1';

    setUpAll(() {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      HttpOverrides.global = http;
    });
    tearDownAll(() => HttpOverrides.global = null);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-s3'});
      KeyHealth.resetForTest();
      http.requests.clear();
      db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
      await db.insertRecording(RecordingsCompanion.insert(id: rid, title: 'Budget sync', audioFilePath: '/r.m4a'));
      await db.insertTranscript(TranscriptsCompanion.insert(id: 't1', recordingId: rid, fullText: 'We need a budget.'));
      await db.insertSegments([
        TranscriptSegmentsCompanion.insert(
            transcriptId: 't1', speakerId: 'A', speakerLabel: 'Ann', startMs: 0, endMs: 4000, segmentText: 'We need a budget.', orderIndex: 0),
      ]);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    Future<ChatViewModel> open() async {
      container.listen(chatViewModelProvider(rid), (_, _) {});
      await container.read(chatViewModelProvider(rid).future);
      return container.read(chatViewModelProvider(rid).notifier);
    }

    ChatState state() => container.read(chatViewModelProvider(rid)).requireValue;

    test('clearing while a reply streams stops it, logs its cost, and nothing lands after the clear', () async {
      final live = StreamController<List<int>>();
      http.handler = (_) => FakeReply(200, stream: live.stream, contentType: 'text/event-stream');
      final vm = await open();
      final sending = vm.sendMessage('long answer please');
      live.add(utf8.encode('data: ${jsonEncode({'choices': [{'delta': {'content': 'Partial answer'}}]})}\n\n'));
      await _until(() => (state().streamingText ?? '').isNotEmpty);
      expect(state().isSending, isTrue);

      final removed = await vm.clearHistory().timeout(const Duration(seconds: 2));
      await sending.timeout(const Duration(seconds: 2));
      expect(removed.map((m) => m.role), ['user', 'assistant'], reason: 'the stopped answer was saved before the clear');
      expect(removed.last.stopped, isTrue);
      expect(state().messages, isEmpty);
      expect((state().isSending, state().streamingText), (false, null));
      final logs = await db.getAllUsageLogs();
      expect(logs, hasLength(1), reason: 'the stopped answer was billed and stays in API usage');
      expect(logs.single.costUsd, greaterThan(0));

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await db.getChatMessages(rid), isEmpty, reason: 'no answer row arrives after the clear');
      await live.close();

      // Undo puts the same two rows back, with their cost.
      await vm.restoreHistory(removed);
      expect(state().messages.map((m) => m.id), removed.map((m) => m.id));
      expect(state().totalCost, closeTo(removed.last.costUsd!, 1e-9));
      expect(await db.getAllUsageLogs(), hasLength(1), reason: 'Undo adds no usage');
    });

    test('a new question works right after the clear', () async {
      http.handler = (_) => FakeReply.sse(['First.'], promptTokens: 10, completionTokens: 2);
      final vm = await open();
      await vm.sendMessage('first?');
      await vm.clearHistory();
      http.handler = (_) => FakeReply.sse(['Second.'], promptTokens: 10, completionTokens: 2);
      await vm.sendMessage('second?');
      expect(state().messages.map((m) => m.content), ['second?', 'Second.']);
      final sent = (http.requests.last.json['messages'] as List).cast<Map>().skip(1).toList();
      expect(sent, [
        {'role': 'user', 'content': 'second?'}
      ], reason: 'the cleared chat is not sent as history');
      expect(await db.getAllUsageLogs(), hasLength(2));
    });
  });
}
