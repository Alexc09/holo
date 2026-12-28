// Android freezes holo within seconds of leaving the screen unless its
// foreground service runs, and the answer being written dies with the
// connection ("Not answered · Retry"). Every request to a cloud text model
// holds the service from before it is sent until it ends; a question, a
// recording's tags and Re-tag all are jobs named in the notification, and a
// request inside a job leaves that job's words and Stop alone.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/api/providers/phone_text.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/cloud_work.dart';
import 'package:holo/core/services/local_llm_channel.dart' show LocalLlmCancelled;
import 'package:holo/core/services/recording_host.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/providers/gist_backfill_provider.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/transcription/services/tagging_action.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

class _Service implements ForegroundServiceBackend {
  bool running = false;
  bool refuses = false;
  Completer<void>? startGate;
  final calls = <String>[];
  String? text;
  String? route;

  @override
  Future<bool> get isRunning async => running;

  @override
  Future<bool> start({required String title, required String text, required String route}) async {
    calls.add('start');
    await startGate?.future;
    if (refuses) return false;
    this.text = text;
    this.route = route;
    return running = true;
  }

  @override
  Future<void> update({required String title, required String text, required String route}) async {
    calls.add('update');
    this.text = text;
    this.route = route;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    running = false;
  }
}

/// An answer the test writes piece by piece.
class _OpenAnswer {
  final _bytes = StreamController<List<int>>();
  FakeReply get reply => FakeReply(200, stream: _bytes.stream, contentType: 'text/event-stream');
  void says(String text) => _bytes.add(utf8.encode('data: ${jsonEncode({
        'choices': [
          {'delta': {'content': text}}
        ]
      })}\n\n'));
  void ends() {
    _bytes.add(utf8.encode('data: [DONE]\n\n'));
    unawaited(_bytes.close());
  }

  void drops() => _bytes.addError(const SocketException('Software caused connection abort'));
}

FakeReply _json(String content) => FakeReply.json(200, {
      'choices': [
        {'message': {'content': content}}
      ],
      'usage': {'prompt_tokens': 50, 'completion_tokens': 5},
    });

const _model = AppConstants.openAiTextModel;
const _keys = ProviderKeys(openai: 'sk-test-openai');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  late _Service service;
  late AppDatabase db;
  late ProviderContainer c;

  /// What the notification said as each request went out ('off': no service).
  late List<String> atRequest;

  void answer(FutureOr<FakeReply> Function(FakeRequestLog r) reply) => http.handler = (r) {
        atRequest.add(service.running ? service.text! : 'off');
        return reply(r);
      };

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue, reason: 'waited 2 s');
  }

  /// The service ran once, without a gap, and is gone.
  Future<void> expectOver() async {
    await until(() => !service.running);
    expect(service.calls.where((c) => c != 'update'), ['start', 'stop']);
    expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
  }

  void tapStop(String jobId) => BackgroundWorkKeeper.handleTaskData(BackgroundWorkKeeper.stopButtonId(jobId));
  List<String> buttons() => [for (final b in BackgroundWorkKeeper.composeButtons()) b.text];

  setUp(() async {
    CloudWork.isHeld = true;
    RecordingHost.send = (_) async {};
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = service = _Service();
    BackgroundWorkKeeper.minUpdateInterval = Duration.zero;
    BackgroundWorkKeeper.stopGrace = Duration.zero;
    mockStorage(
      prefs: {PrefKeys.dataUseConsent: true, PrefKeys.defaultChatModel: _model, PrefKeys.defaultTagModel: _model},
      keys: {'openai_api_key': 'sk-test-openai'},
    );
    http.reset();
    atRequest = [];
    db = memoryDb();
    c = dbContainer(db);
    await seedRecording(db, 'r1', title: 'Budget sync', audioPath: '/r.m4a');
    await seedTranscript(db, 'r1', id: 't1', lines: [('A', 'Emma', 0, 4000, 'We need a budget.')]);
  });

  tearDown(() async {
    c.dispose();
    await db.close();
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
    CloudWork.isHeld = false;
    RecordingHost.resetForTest();
  });

  group('a recording’s chat', () {
    late ProviderSubscription<AsyncValue<ChatState>> page;
    Future<ChatViewModel> open() async {
      page = c.listen(chatViewModelProvider('r1'), (_, _) {});
      await c.read(chatViewModelProvider('r1').future);
      return c.read(chatViewModelProvider('r1').notifier);
    }

    test('held from before the question goes out until the answer is saved; a tap opens the recording', () async {
      final reply = _OpenAnswer();
      answer((_) => reply.reply);
      final sent = (await open()).sendMessage('How much?');
      await until(() => http.requests.isNotEmpty);
      expect(atRequest, ['Answering your question…']);
      expect(service.route, '/transcript/r1');
      expect(buttons(), ['Stop']);
      reply.says('Ten.');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(service.running, isTrue);
      expect(service.text, 'Answering your question…');
      reply.ends();
      await sent;
      expect((await db.getChatMessages('r1')).last.content, 'Ten.');
      await expectOver();
    });

    test('a connection that really drops: Not answered with Retry, and the service goes', () async {
      final reply = _OpenAnswer();
      answer((_) => reply.reply);
      final sent = (await open()).sendMessage('How much?');
      await until(() => http.requests.isNotEmpty);
      reply.drops();
      await sent;
      final state = c.read(chatViewModelProvider('r1')).requireValue;
      expect(state.unansweredIds, hasLength(1));
      expect(state.errorFix, ChatErrorFix.retry);
      await expectOver();
    });

    test('the notification’s Stop is the screen’s: the partial answer is kept', () async {
      final reply = _OpenAnswer();
      answer((_) => reply.reply);
      final sent = (await open()).sendMessage('How much?');
      await until(() => http.requests.isNotEmpty);
      reply.says('About ten');
      await until(() => c.read(chatViewModelProvider('r1')).requireValue.streamingText == 'About ten');
      tapStop('chat:r1');
      await sent;
      final saved = (await db.getChatMessages('r1')).last;
      expect((saved.role, saved.content, saved.stopped), ('assistant', 'About ten', true));
      await expectOver();
    });

    test('Stop while Android still starts the service: nothing was sent, so nothing is charged', () async {
      service.startGate = Completer();
      final vm = await open();
      final sent = vm.sendMessage('How much?');
      await until(() => service.calls.isNotEmpty);
      await pumpEventQueue();
      vm.stop();
      service.startGate!.complete();
      await sent;
      await pumpEventQueue();
      expect(http.requests, isEmpty);
      final saved = (await db.getChatMessages('r1')).last;
      expect((saved.stopped, saved.costUsd), (true, 0));
      expect(await db.select(db.usageLogs).get(), isEmpty);
    });

    test('the page closed mid-answer: it still finishes and is saved', () async {
      final reply = _OpenAnswer();
      answer((_) => reply.reply);
      final sent = (await open()).sendMessage('How much?');
      await until(() => http.requests.isNotEmpty);
      page.close();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(service.running, isTrue);
      reply
        ..says('Ten.')
        ..ends();
      await sent;
      expect((await db.getChatMessages('r1')).last.content, 'Ten.');
      await expectOver();
    });

    test('no key: nothing is sent, so nothing is held', () async {
      mockStorage(prefs: {PrefKeys.dataUseConsent: true, PrefKeys.defaultChatModel: _model}, keys: {});
      await (await open()).sendMessage('How much?');
      expect(service.calls, isEmpty);
    });

    test('off on iPhone, whose background tasks are system banners', () async {
      CloudWork.isHeld = false;
      answer((_) => FakeReply.sse(['Ten.']));
      await (await open()).sendMessage('How much?');
      expect(atRequest, ['off']);
      expect(service.calls, isEmpty);
    });
  });

  group('Ask across recordings', () {
    bool isAnswer(FakeRequestLog r) => r.json['stream'] == true;

    Future<LibraryChatViewModel> open() async {
      // Too long to read whole: holo first asks which recordings to read.
      await seedRecording(db, 'long', title: 'Offsite', audioPath: '/l.m4a');
      await seedTranscript(db, 'long',
          id: 't2', lines: [('A', 'Emma', 0, 4000, List.filled(72000, 'blah ').join())]);
      c.listen(libraryChatViewModelProvider, (_, _) {});
      await c.read(libraryChatViewModelProvider.future);
      return c.read(libraryChatViewModelProvider.notifier);
    }

    test('one hold over both requests: the service never stops in between; a tap opens Ask', () async {
      answer((r) => isAnswer(r) ? FakeReply.sse(['Fine.']) : _json('{"recordings": [1]}'));
      await (await open()).sendMessage('Any budget?');
      expect(atRequest, ['Answering your question…', 'Answering your question…']);
      expect(service.route, '/ask');
      await expectOver();
      expect((await db.getLibraryMessages()).last.content, 'Fine.');
    });

    test('Stop while Android still starts the service: nothing was sent, so nothing is charged', () async {
      service.startGate = Completer();
      c.listen(libraryChatViewModelProvider, (_, _) {});
      await c.read(libraryChatViewModelProvider.future);
      final vm = c.read(libraryChatViewModelProvider.notifier);
      final sent = vm.sendMessage('Any budget?');
      await until(() => service.calls.isNotEmpty);
      await until(() => !c.read(libraryChatViewModelProvider).requireValue.picking);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      vm.stop();
      service.startGate!.complete();
      await sent;
      await pumpEventQueue();
      expect(http.requests, isEmpty);
      final saved = (await db.getLibraryMessages()).last;
      expect((saved.stopped, saved.costUsd), (true, 0));
      expect(await db.select(db.usageLogs).get(), isEmpty);
    });

    test('the notification’s Stop keeps the partial answer', () async {
      final reply = _OpenAnswer();
      answer((r) => isAnswer(r) ? reply.reply : _json('{"recordings": [1]}'));
      final sent = (await open()).sendMessage('Any budget?');
      await until(() => http.requests.length == 2);
      expect(buttons(), ['Stop']);
      reply.says('So far');
      await until(() => c.read(libraryChatViewModelProvider).requireValue.streamingText == 'So far');
      tapStop('ask');
      await sent;
      final saved = (await db.getLibraryMessages()).last;
      expect((saved.content, saved.stopped), ('So far', true));
      await expectOver();
    });
  });

  group('tags', () {
    Future<void> suggest() async {
      final settings = await c.read(settingsProvider.future);
      await TaggingAction(db, TagService()).runAsJob('r1', settings: settings, keys: _keys);
    }

    test('one recording: “Suggesting tags…” until they are saved, no button', () async {
      answer((_) {
        expect(buttons(), isEmpty);
        expect(service.route, '/transcript/r1');
        return _json('{"tags": ["budget"]}');
      });
      await suggest();
      expect(atRequest, everyElement('Suggesting tags…'));
      expect(atRequest, isNotEmpty);
      await expectOver();
    });

    test('one recording: a failed request lets the service go', () async {
      answer((_) => FakeReply.json(401, {'error': {'message': 'bad key'}}));
      await expectLater(suggest(), throwsA(anything));
      await expectOver();
    });

    test('Re-tag all shows its line and Stop; Stop lets the calls on their way finish', () async {
      final gate = Completer<void>();
      answer((_) async {
        await gate.future;
        return _json('{"tags": ["budget"]}');
      });
      await c.read(settingsProvider.future);
      final run = c.read(retagProvider.notifier).startRetag();
      await until(() => http.requests.isNotEmpty);
      expect(atRequest, ['Re-tagging recordings… 0 of 1']);
      expect(buttons(), ['Stop re-tagging']);
      tapStop('retag');
      await pumpEventQueue();
      expect(buttons(), isEmpty);
      expect(service.running, isTrue);
      gate.complete();
      await run;
      expect([for (final t in await db.getTagsForRecording('r1')) t.tag], ['budget']);
      expect(c.read(retagProvider).completed, 1);
      expect(c.read(retagProvider).stopped, isFalse, reason: 'nothing was left out: no "the rest keep their tags"');
      await expectOver();
    });

    test('Preparing for Ask: a Stop after every recording was sent leaves nothing out', () async {
      final gate = Completer<void>();
      answer((_) async {
        await gate.future;
        return _json('Daniel plans the budget.');
      });
      await c.read(settingsProvider.future);
      final run = c.read(gistBackfillProvider.notifier).start();
      await until(() => http.requests.isNotEmpty);
      await c.read(gistBackfillProvider.notifier).stop();
      gate.complete();
      await run;
      final done = c.read(gistBackfillProvider);
      expect((done.isDone, done.completed, done.total, done.stopped), (true, 1, 1, false));
      await expectOver();
    });
  });

  group('iOS’s stop button', () {
    // iOS has ended the task already when holo hears of the stop.
    void iosStops() {
      service.running = false;
      BackgroundWorkKeeper.handleSystemStop();
    }

    /// Every job is over, and iOS heard so.
    Future<void> expectStopped() async {
      await until(() => service.calls.lastOrNull == 'stop');
      expect(service.calls.where((c) => c == 'start'), hasLength(1), reason: 'no new banner after the stop');
      expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    }

    test('a chat answer: what was written is kept, marked stopped', () async {
      final reply = _OpenAnswer();
      answer((_) => reply.reply);
      final page = c.listen(chatViewModelProvider('r1'), (_, _) {});
      addTearDown(page.close);
      await c.read(chatViewModelProvider('r1').future);
      final sent = c.read(chatViewModelProvider('r1').notifier).sendMessage('How much?');
      await until(() => http.requests.isNotEmpty);
      reply.says('About ten');
      await until(() => c.read(chatViewModelProvider('r1')).requireValue.streamingText == 'About ten');
      iosStops();
      await sent;
      final saved = (await db.getChatMessages('r1')).last;
      expect((saved.content, saved.stopped), ('About ten', true));
      expect(c.read(chatViewModelProvider('r1')).requireValue.isSending, isFalse);
      await expectStopped();
    });

    test('Ask, while it picks the recordings: a stopped answer, nothing hangs', () async {
      final gate = Completer<FakeReply>();
      answer((_) => gate.future);
      for (var i = 2; i < 5; i++) {
        await seedRecording(db, 'r$i', title: 'Call $i', audioPath: '/r$i.m4a');
        await seedTranscript(db, 'r$i', id: 't$i', lines: [('A', 'Emma', 0, 4000, 'budget ' * 60000)]);
      }
      final page = c.listen(libraryChatViewModelProvider, (_, _) {});
      addTearDown(page.close);
      await c.read(libraryChatViewModelProvider.future);
      final sent = c.read(libraryChatViewModelProvider.notifier).sendMessage('Any budget?');
      await until(() => http.requests.isNotEmpty);
      iosStops();
      await sent;
      expect((await db.getLibraryMessages()).last.stopped, isTrue);
      expect(c.read(libraryChatViewModelProvider).requireValue.isSending, isFalse);
      gate.complete(_json('{"recordings": [1]}'));
      await expectStopped();
    });

    test('Suggest tags: ends at once, the old tags stay, a reply that still comes is only billed', () async {
      TaggingAction.hasSystemStop = true;
      addTearDown(() => TaggingAction.hasSystemStop = false);
      final gate = Completer<FakeReply>();
      answer((_) => gate.future);
      final settings = await c.read(settingsProvider.future);
      final tagging = TaggingAction(db, TagService()).runAsJob('r1', settings: settings, keys: _keys);
      final ended = expectLater(tagging, throwsA(isA<LocalLlmCancelled>()));
      await until(() => http.requests.isNotEmpty);
      iosStops();
      await ended;
      gate.complete(_json('{"tags": ["budget"]}'));
      await expectStopped();
      List<UsageLog> costs = const [];
      for (var i = 0; i < 100 && costs.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        costs = await db.select(db.usageLogs).get();
      }
      expect(costs, hasLength(1));
      expect(await db.getTagsForRecording('r1'), isEmpty);
    });

    test('Re-tag all: the calls on their way finish, then it is over', () async {
      final gate = Completer<void>();
      answer((_) async {
        await gate.future;
        return _json('{"tags": ["budget"]}');
      });
      await c.read(settingsProvider.future);
      final run = c.read(retagProvider.notifier).startRetag();
      await until(() => http.requests.isNotEmpty);
      iosStops();
      gate.complete();
      await run;
      expect(c.read(retagProvider).isRunning, isFalse);
      expect([for (final t in await db.getTagsForRecording('r1')) t.tag], ['budget']);
      await expectStopped();
    });
  });

  group('any request', () {
    TextRequest request() => const TextRequest(
        model: _model,
        messages: [
          {'role': 'user', 'content': 'Hi'}
        ],
        oneOff: true);

    test('inside a job (a summary, a transcription’s follow-up) changes nothing on the notification', () async {
      var stopped = false;
      await BackgroundWorkKeeper.begin('transcribe:r1', 'Tagging “Budget sync”…',
          recordingId: 'r1', onStop: () => stopped = true);
      answer((_) {
        expect(BackgroundWorkKeeper.composeText(), 'Tagging “Budget sync”…');
        expect(BackgroundWorkKeeper.composeRoute(), '/transcript/r1');
        expect(buttons(), ['Stop transcribing']);
        return _json('ok');
      });
      await ChatService().sendMessage('Hi', '', const [], model: _model, keys: _keys);
      expect(service.calls, ['start']);
      tapStop('transcribe:r1');
      expect(stopped, isTrue);
      await BackgroundWorkKeeper.end('transcribe:r1');
      await expectOver();
    });

    test('outside any job is held all the same, two at once until the last one ends', () async {
      final gates = [Completer<void>(), Completer<void>()];
      answer((_) async {
        final gate = gates[atRequest.length - 1];
        await gate.future;
        return _json('ok');
      });
      final client = ProviderRegistry.text(_model, _keys);
      final first = client.complete(request());
      final second = client.complete(request());
      await until(() => atRequest.length == 2);
      expect(atRequest, everyElement('Waiting for the AI model’s answer…'));
      gates[0].complete();
      await first;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(service.running, isTrue);
      gates[1].complete();
      await second;
      await expectOver();
    });

    test('a stream cancelled while the service starts is never sent', () async {
      service.startGate = Completer();
      final sub = ProviderRegistry.text(_model, _keys).stream(request()).listen((_) {});
      await pumpEventQueue();
      final cancelled = sub.cancel();
      service.startGate!.complete();
      await cancelled;
      await pumpEventQueue();
      expect(http.requests, isEmpty);
      expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    });

    test('Android refuses the service (holo already in the background): the request still goes out', () async {
      service.refuses = true;
      answer((_) => _json('ok'));
      final reply = await ProviderRegistry.text(_model, _keys).complete(request());
      expect(reply.text, 'ok');
      expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    });

    test('a custom model’s check before it is saved is held too', () async {
      answer((_) => _json('OK'));
      const keys = ProviderKeys(openrouter: 'sk-or-test');
      await ChatService().checkModel('qa/model', ApiProvider.openrouter, keys);
      expect(atRequest, ['Waiting for the AI model’s answer…']);
      await expectOver();
    });

    test('the phone’s own model is left to its own jobs', () {
      expect(ProviderRegistry.text(AppConstants.tagModelQwen, ProviderKeys.none), isA<PhoneText>());
    });
  });
}
