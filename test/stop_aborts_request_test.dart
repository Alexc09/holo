// Stop ends the HTTP request itself, at once, for every provider: a model
// that thinks in silence sends nothing for minutes, and a request left open
// that long is billed. A real local server stands in for the services, so
// these tests see the connection close, not only holo stop listening.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/openai_compatible_client.dart';
import 'package:holo/core/api/providers/openai_compatible_text.dart';
import 'package:holo/core/api/providers/openai_text.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/cloud_work.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/recording_host.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';

import 'support/app_harness.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _keys = ProviderKeys(
  openai: 'sk-stop-openai-000000000',
  anthropic: 'sk-ant-stop-0000000000',
  gemini: 'AIza-stop-00000000000000000000000000',
  openrouter: 'sk-or-v1-stop-000000000',
  bedrock: 'stop-bedrock-000000',
  meta: 'stop-meta-00000000',
);

/// What the server does with a request.
enum _Reply {
  /// Nothing at all: not even the headers.
  silence,

  /// The headers of a stream, then nothing: a model thinking in silence.
  headersThenSilence,

  /// 503, so the client waits and tries again.
  busy,
}

/// One request as the server saw it.
class _Seen {
  _Seen(this.path);
  final String path;
  final closed = Completer<void>();
}

class _Server {
  _Server(this._socket) {
    _socket.listen((s) {
      // A client that hangs up mid-write is what these tests are about.
      s.done.ignore();
      _Seen? seen;
      void over() {
        if (seen != null && !seen!.closed.isCompleted) seen!.closed.complete();
      }

      s.listen((bytes) {
        if (seen != null) return; // the rest of the body
        seen = _Seen(ascii.decode(bytes, allowInvalid: true).split(' ')[1]);
        requests.add(seen!);
        switch (reply) {
          case _Reply.silence:
            break;
          case _Reply.headersThenSilence:
            s.write('HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\ntransfer-encoding: chunked\r\n\r\n');
          case _Reply.busy:
            s.write('HTTP/1.1 503 Busy\r\ncontent-type: application/json\r\ncontent-length: 2\r\n\r\n{}');
        }
      }, onDone: () {
        over();
        s.destroy();
      }, onError: (Object _) => over());
    });
  }

  static Future<_Server> start() async => _Server(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0));

  final ServerSocket _socket;
  _Reply reply = _Reply.silence;
  final requests = <_Seen>[];
  int get port => _socket.port;
  Future<void> stop() => _socket.close();
}

/// Sends every request, whatever its address, to the local server through a
/// real HttpClient.
class _ToServer extends HttpOverrides {
  _ToServer(this.port);
  final int port;
  @override
  HttpClient createHttpClient(SecurityContext? context) => _Redirected(super.createHttpClient(context), port);
}

class _Redirected implements HttpClient {
  _Redirected(this._real, this._port);
  final HttpClient _real;
  final int _port;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _real.openUrl(method, url.replace(scheme: 'http', host: '127.0.0.1', port: _port));

  @override
  void close({bool force = false}) => _real.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => null; // timeouts, proxies, …
}

class _Service implements ForegroundServiceBackend {
  bool _running = false;
  @override
  Future<bool> get isRunning async => _running;
  @override
  Future<bool> start({required String title, required String text, required String route}) async => _running = true;
  @override
  Future<void> update({required String title, required String text, required String route}) async {}
  @override
  Future<void> stop() async => _running = false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Server server;

  setUpAll(() async {
    server = await _Server.start();
    HttpOverrides.global = _ToServer(server.port);
  });
  tearDownAll(() async {
    HttpOverrides.global = null;
    await server.stop();
  });

  setUp(() async {
    server.requests.clear();
    OpenAiText.resetForTest();
    OpenAICompatibleClient.resetForTest();
    KeyHealth.issues.value = const {};
    // As on Android, where every request is held in the background.
    CloudWork.isHeld = true;
    RecordingHost.send = (_) async {};
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = _Service();
    BackgroundWorkKeeper.stopGrace = Duration.zero;
    mockStorage(
      prefs: {PrefKeys.dataUseConsent: true, PrefKeys.defaultChatModel: AppConstants.openAiTextModel},
      keys: {'openai_api_key': 'sk-stop-openai-000000000'},
    );
  });
  tearDown(() async {
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
    CloudWork.isHeld = false;
    RecordingHost.resetForTest();
  });

  Future<void> until(bool Function() done, String what) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue, reason: 'waited 2 s for $what');
  }

  /// The one request is closed within a second, and nothing is sent after it.
  Future<void> expectAborted() async {
    await server.requests.first.closed.future
        .timeout(const Duration(seconds: 1), onTimeout: () => fail('the request is still open'));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect([for (final r in server.requests) r.path], hasLength(1), reason: 'a cancel is never retried');
    expect(KeyHealth.issues.value, isEmpty);
  }

  Stream<String> ask(String model, {bool think = true}) => ChatService().sendMessageStream(
      'Who said yes?', '[#1] Emily: Yes.', const [],
      model: model, keys: _keys, onThinking: think ? (_) {} : null);
  Stream<String> custom() => OpenAiCompatibleText(baseUrl: 'https://models.example.com/v1', apiKey: 'k')
      .stream(const TextRequest(model: 'm', messages: [{'role': 'user', 'content': 'Hi'}]), onThinking: (_) {});

  final streams = <String, Stream<String> Function()>{
    'OpenAI, telling its thinking': () => ask('gpt-6.2-sol'),
    'OpenAI chat completions': () => ask('gpt-6.2-sol', think: false),
    'Meta': () => ask('muse-spark-1.3'),
    'Anthropic': () => ask('claude-opus-5-6'),
    'Bedrock': () => ask('global.anthropic.claude-haiku-5-5'),
    'Gemini': () => ask('gemini-helium'),
    'OpenRouter': () => ask('deepseek/deepseek-v4.1-flash-1017'),
    'an OpenAI-compatible address': custom,
  };
  for (final MapEntry(key: name, value: open) in streams.entries) {
    for (final reply in [_Reply.silence, _Reply.headersThenSilence]) {
      test('$name, ${reply.name}: cancelling ends the request, with no error and no second one', () async {
        server.reply = reply;
        final events = <Object>[];
        final sub = open().listen(events.add, onError: events.add, onDone: () => events.add('done'));
        await until(() => server.requests.isNotEmpty, 'the request');
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await sub.cancel().timeout(const Duration(seconds: 1), onTimeout: () => fail('cancel hangs'));
        await expectAborted();
        expect(events, isEmpty);
      });
    }
  }

  group('on the screens', () {
    late AppDatabase db;
    late ProviderContainer c;
    setUp(() async {
      db = memoryDb();
      c = dbContainer(db);
      await seedRecording(db, 'r1', title: 'Budget sync');
      await seedTranscript(db, 'r1', id: 't1', lines: [('A', 'Emma', 0, 4000, 'We need a budget.')]);
    });
    tearDown(() async {
      c.dispose();
      await db.close();
    });

    for (final notification in [false, true]) {
      test('a recording’s chat, ${notification ? 'the notification’s' : 'the screen’s'} Stop', () async {
        server.reply = _Reply.headersThenSilence;
        c.listen(chatViewModelProvider('r1'), (_, _) {});
        await c.read(chatViewModelProvider('r1').future);
        final vm = c.read(chatViewModelProvider('r1').notifier);
        final sent = vm.sendMessage('How much?');
        await until(() => server.requests.isNotEmpty, 'the request');
        notification ? BackgroundWorkKeeper.handleTaskData(BackgroundWorkKeeper.stopButtonId('chat:r1')) : vm.stop();
        await sent.timeout(const Duration(seconds: 1));
        await expectAborted();

        final saved = (await db.getChatMessages('r1')).last;
        expect((saved.role, saved.content, saved.stopped), ('assistant', '', true));
        expect(saved.costUsd, greaterThan(0), reason: 'its prompt was sent, as before');
        final state = c.read(chatViewModelProvider('r1')).requireValue;
        expect((state.isSending, state.error), (false, null));
      });
    }

    test('the chat closed for good', () async {
      server.reply = _Reply.headersThenSilence;
      final page = c.listen(chatViewModelProvider('r1'), (_, _) {});
      await c.read(chatViewModelProvider('r1').future);
      final sent = c.read(chatViewModelProvider('r1').notifier).sendMessage('How much?');
      await until(() => server.requests.isNotEmpty, 'the request');
      c.invalidate(chatViewModelProvider('r1'));
      page.close();
      await sent.timeout(const Duration(seconds: 1));
      await expectAborted();
    });

    group('Ask, while it picks recordings', () {
      Future<LibraryChatViewModel> open() async {
        // Too long to read whole: holo first asks which recordings to read.
        await seedRecording(db, 'long', title: 'Offsite');
        await seedTranscript(db, 'long',
            id: 't2', lines: [('A', 'Emma', 0, 4000, List.filled(72000, 'blah ').join())]);
        c.listen(libraryChatViewModelProvider, (_, _) {});
        await c.read(libraryChatViewModelProvider.future);
        return c.read(libraryChatViewModelProvider.notifier);
      }

      // busy: Stop lands in the wait before the next try.
      for (final reply in [_Reply.silence, _Reply.busy]) {
        test('${reply.name}: Stop ends it at once; the next question picks again', () async {
          server.reply = reply;
          final vm = await open();
          final sent = vm.sendMessage('Any budget?');
          await until(() => server.requests.isNotEmpty, 'the request');
          await Future<void>.delayed(const Duration(milliseconds: 50));
          vm.stop();
          await sent.timeout(const Duration(seconds: 1), onTimeout: () => fail('Stop hangs'));
          if (reply == _Reply.silence) await expectAborted();
          expect(server.requests, hasLength(1));
          await until(() => !BackgroundWorkKeeper.hasActiveJobs, 'the background hold to go');

          final saved = (await db.getLibraryMessages()).last;
          expect((saved.role, saved.content, saved.stopped, saved.lookedIn), ('assistant', '', true, null));
          final usage = await db.select(db.usageLogs).get();
          if (reply == _Reply.busy) {
            expect(usage, isEmpty, reason: 'the provider refused it');
            expect(saved.costUsd, 0);
          } else {
            expect(usage, hasLength(1), reason: 'its prompt was sent');
            expect(usage.single.inputTokens, greaterThan(0));
            expect(usage.single.outputTokens, 0);
            expect(saved.costUsd, usage.single.costUsd);
          }
          final state = c.read(libraryChatViewModelProvider).requireValue;
          expect((state.isSending, state.picking, state.streamingText, state.error), (false, false, null, null));
          expect(state.threads.single.recordingIds, isNull, reason: 'nothing was picked');
          expect(state.unansweredIds, isEmpty);
        });
      }
    });
  });
}
