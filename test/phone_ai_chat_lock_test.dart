// 1.1.8 (HANDOFF 6.13): while Where AI runs = On this phone, nothing goes
// to a cloud AI from a recording's Chat or from Ask across recordings, even
// if a screen let a send through: the view models' backstop (cloudAiOff).
// A question that failed before stays, unasked, on Retry. In the cloud
// (every 1.1.7 user) sending is as before.
import 'dart:ffi' show Abi;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _rid = 'r1';

/// An arm64 Android phone on API 34: one that can run phone AI.
final _phoneAiPhone = PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();

  late AppDatabase db;
  late ProviderContainer container;

  Future<void> setUpWith({required String place}) async {
    mockStorage(
      prefs: {PrefKeys.dataUseConsent: true, PrefKeys.aiPlace: place},
      keys: {'openai_api_key': 'sk-test-openai', 'gemini_api_key': 'AIza-test-gemini-0003'},
    );
    KeyHealth.resetForTest();
    http.reset((_) => FakeReply.sse(const ['Fine.'], promptTokens: 10, completionTokens: 2));
    db = memoryDb();
    container = dbContainer(db);
    await seedRecording(db, _rid, title: 'Budget sync', audioPath: '/r.m4a');
    await seedTranscript(db, _rid, id: 't1', lines: [('A', 'Ann', 0, 4000, 'We need a budget.')]);
  }

  setUp(() => PhoneAiSupport.instance = _phoneAiPhone);
  tearDown(() async {
    PhoneAiSupport.instance = const PhoneAiSupport();
    container.dispose();
    await db.close();
  });

  Future<ChatViewModel> openChat() async {
    container.listen(chatViewModelProvider(_rid), (_, _) {});
    await container.read(chatViewModelProvider(_rid).future);
    return container.read(chatViewModelProvider(_rid).notifier);
  }

  Future<LibraryChatViewModel> openAsk() async {
    container.listen(libraryChatViewModelProvider, (_, _) {});
    await container.read(libraryChatViewModelProvider.future);
    return container.read(libraryChatViewModelProvider.notifier);
  }

  group('recording Chat', () {
    test('On this phone: a send writes nothing and calls no AI', () async {
      await setUpWith(place: 'phone');
      final vm = await openChat();
      await vm.sendMessage('What did we decide?');
      expect(container.read(chatViewModelProvider(_rid)).requireValue.messages, isEmpty);
      expect(await db.select(db.chatMessages).get(), isEmpty);
      expect(http.requests, isEmpty);
    });

    test('On this phone: Retry keeps the unanswered question as it is', () async {
      await setUpWith(place: 'phone');
      await db.into(db.chatMessages).insert(
            ChatMessagesCompanion.insert(id: 'q1', recordingId: _rid, role: 'user', content: 'Asked before', model: 'm'),
          );
      final vm = await openChat();
      final question = container.read(chatViewModelProvider(_rid)).requireValue.messages.single;
      await vm.retry(question);
      expect((await db.select(db.chatMessages).get()).map((m) => m.id), ['q1']);
      expect(http.requests, isEmpty);
    });

    test('In the cloud: the question is sent as before', () async {
      await setUpWith(place: 'cloud');
      final vm = await openChat();
      await vm.sendMessage('What did we decide?');
      expect(container.read(chatViewModelProvider(_rid)).requireValue.messages.first.content, 'What did we decide?');
    });
  });

  group('Ask across recordings', () {
    test('On this phone: a question writes nothing and calls no AI', () async {
      await setUpWith(place: 'phone');
      final vm = await openAsk();
      await vm.sendMessage('What did we decide?');
      expect(container.read(libraryChatViewModelProvider).requireValue.messages, isEmpty);
      expect(http.requests, isEmpty);
    });

    test('In the cloud: the question is asked as before', () async {
      await setUpWith(place: 'cloud');
      final vm = await openAsk();
      await vm.sendMessage('What did we decide?');
      expect(container.read(libraryChatViewModelProvider).requireValue.messages.first.content, 'What did we decide?');
    });
  });
}
