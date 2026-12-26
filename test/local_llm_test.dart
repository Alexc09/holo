// The language model on the phone (LFM2.5 1.2B over the "holo/local_llm"
// channel), from holo v2: the excerpt and token estimate, LocalLlm with a
// fake engine, cancel, GPU fallbacks, the channel itself, and the phone's
// text models reaching it through ProviderRegistry.text. Tag and gist
// wiring (TagService, auto-tag) is tested with job routing. No model ever
// runs here.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/provider_registry.dart';
import 'package:holo/core/api/providers/phone_text.dart';
import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/phone_speech_runs.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';

const _local = AppConstants.tagModelLocal;

class _FakeEngine implements LocalLlmEngine {
  _FakeEngine({this.gpu = GpuInfo.none});
  String reply = '{"tags": ["meeting"], "gist": "Sarah moves the launch."}';
  GpuInfo gpu;
  Object? error;

  /// Thrown by the GPU check (the channel not attached).
  Object? gpuError;

  /// The native reply instead of a normal one (a cancelled call).
  Map<String, Object?>? result;
  final calls = <Map<String, Object?>>[];
  final cancelled = <int>[];

  @override
  Future<Map<String, Object?>> generate(Map<String, Object?> args) async {
    calls.add(args);
    if (error != null) throw error!;
    return result ?? {'text': reply, 'backend': args['backend'], 'fellBackToCpu': false};
  }

  @override
  Future<GpuInfo> gpuStatus() async {
    if (gpuError != null) throw gpuError!;
    return gpu;
  }

  @override
  Future<void> cancel(int callId) async => cancelled.add(callId);

  @override
  Future<void> clearCrash() async {}
}

LocalModelStore _store(Directory root, {bool ready = true}) {
  final s = LocalModelStore(Directory('${root.path}/models'));
  if (ready) File('${s.dirOf(phoneModelFacts.textPackForPick(_local)!).path}/.ok').createSync(recursive: true);
  return s;
}

TextRequest _oneOff(String model, {String prompt = 'the prompt', int? maxTokens}) => TextRequest(
      model: model,
      system: 'the system',
      messages: [
        {'role': 'user', 'content': prompt},
      ],
      maxTokens: maxTokens,
      oneOff: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('llm'));
  tearDown(() => root.deleteSync(recursive: true));

  LocalLlm llmWith(LocalLlmEngine engine, {LocalAiSettings settings = const LocalAiSettings(threads: 1), bool ready = true}) =>
      LocalLlm(engine: engine, store: () async => _store(root, ready: ready), settings: () async => settings);

  group('excerpt', () {
    final inputTokens = appTuning.phoneAi.llm.inputTokens;

    test('Chinese counts a token per character, others one per four', () {
      expect(localTokenEstimate('abcd' * 10), 10);
      expect(localTokenEstimate('我们下周'), 4);
    });

    test('a short text is kept whole; a long one keeps its first whole lines', () {
      expect(localExcerpt('Sarah: hi\nMike: hello'), 'Sarah: hi\nMike: hello');
      final lines = [for (var i = 0; i < 2000; i++) 'Sarah: line $i about the launch plan']; // ~10 tokens each
      final cut = localExcerpt(lines.join('\n'));
      expect(localTokenEstimate(cut), lessThanOrEqualTo(inputTokens));
      expect(localTokenEstimate(cut), greaterThan(inputTokens - 20));
      expect(cut.split('\n').first, lines.first);
      expect(lines, containsAllInOrder(cut.split('\n')));
    });

    test('one line longer than the budget is cut', () {
      final cut = localExcerpt('字' * 5000);
      expect(localTokenEstimate(cut), lessThanOrEqualTo(inputTokens));
      expect(cut, isNotEmpty);
    });
  });

  group('LocalLlm', () {
    test('each local pick loads its own model file; readiness is per pick (1.1.9)', () async {
      final engine = _FakeEngine();
      // Only LFM2.5 is on the phone (_store marks it).
      final llm = llmWith(engine);
      expect(await llm.isReady(model: AppConstants.tagModelLocal), isTrue);
      expect(await llm.isReady(model: AppConstants.roughNotesModelLocal), isTrue);
      expect(await llm.isReady(model: AppConstants.tagModelQwen), isFalse);
      expect(await llm.isReady(model: AppConstants.roughNotesModelQwen), isFalse);
      // No pick: the default local text model (Qwen), not on the phone.
      expect(await llm.isReady(), isFalse);
      await expectLater(
        llm.complete('p', system: 's', model: AppConstants.tagModelQwen),
        throwsA(isA<LocalLlmException>().having((e) => e.notDownloaded, 'notDownloaded', isTrue)),
      );
      expect(engine.calls, isEmpty);

      final store = LocalModelStore(Directory('${root.path}/models'));
      File('${store.dirOf(phoneModelFacts.pack('qwen35_08b_ft')!).path}/.ok').createSync(recursive: true);
      for (final id in [AppConstants.tagModelQwen, AppConstants.roughNotesModelQwen]) {
        await llm.complete('p', system: 's', model: id);
        expect(engine.calls.last['modelPath'] as String,
            endsWith('/qwen35_08b_ft/Qwen3.5-0.8B-Tags-Gist-Summary-int8.litertlm'));
      }
      for (final id in [AppConstants.tagModelLocal, AppConstants.roughNotesModelLocal]) {
        await llm.complete('p', system: 's', model: id);
        expect(engine.calls.last['modelPath'] as String, endsWith('/lfm25_12b/LFM2.5-1.2B-Instruct_int4_gpu.litertlm'));
      }
    });

    test('not downloaded: says so, runs nothing', () async {
      final engine = _FakeEngine();
      await expectLater(
        llmWith(engine, ready: false).complete('p', system: 's', model: _local),
        throwsA(isA<LocalLlmException>().having((e) => e.notDownloaded, 'notDownloaded', isTrue)),
      );
      expect(engine.calls, isEmpty);
    });

    test('CPU by default with the settings threads; context and answer from app.json', () async {
      final engine = _FakeEngine(gpu: const GpuInfo(available: true));
      final r = await llmWith(engine).complete('the prompt', system: 'the system', model: _local);
      final a = engine.calls.single;
      expect(a['backend'], 'cpu');
      expect(a['threads'], 1);
      expect(a['maxTokens'], appTuning.phoneAi.llm.contextTokens);
      expect(a['maxOutput'], appTuning.phoneAi.llm.outputTokens);
      expect(a['prompt'], 'the prompt');
      expect(a['system'], 'the system');
      expect(a['modelPath'] as String, endsWith('/lfm25_12b/LFM2.5-1.2B-Instruct_int4_gpu.litertlm'));
      expect(r.text, contains('meeting'));
      expect(r.billedModel, _local);
      expect(r.inputTokens, greaterThan(0));
    });

    test('GPU only when picked and this phone can run it', () async {
      final engine = _FakeEngine();
      Future<String?> run(bool picked, GpuInfo gpu) async {
        engine
          ..gpu = gpu
          ..calls.clear();
        await llmWith(engine, settings: LocalAiSettings(threads: 1, tagsOnGpu: picked))
            .complete('p', system: 's', model: _local);
        return engine.calls.single['backend'] as String?;
      }

      expect(await run(true, const GpuInfo(available: true)), 'gpu');
      expect(await run(true, const GpuInfo(available: false, reason: GpuInfo.oldGpu)), 'cpu');
      expect(await run(true, const GpuInfo(available: false, reason: 'failed')), 'cpu');
      expect(await run(false, const GpuInfo(available: true)), 'cpu');
      // iPhone: GPU not offered yet, so a saved GPU pick runs on the CPU.
      expect(await run(true, const GpuInfo(available: false, reason: GpuInfo.iphoneNotTested)), 'cpu');
    });

    test('a native error becomes a plain sentence', () async {
      final engine = _FakeEngine()..error = PlatformException(code: 'local_llm', message: 'LiteRtLmJniException: boom');
      await expectLater(
        llmWith(engine).complete('p', system: 's', model: _local),
        throwsA(isA<LocalLlmException>().having((e) => e.message, 'message', LocalLlmException.failedMessage)),
      );
    });

    test('greedy decoding refused: names the model and the real cause, not "Try again"', () async {
      for (final model in [AppConstants.tagModelQwen, AppConstants.roughNotesModelLocal]) {
        final engine = _FakeEngine()
          ..error = PlatformException(code: 'greedy_refused', message: 'GreedyRefused: Greedy decoding refused: x');
        final pack = phoneModelFacts.textPackForPick(model)!;
        final name = pack.name;
        final store = _store(root);
        File('${store.dirOf(pack).path}/.ok').createSync(recursive: true);
        final llm = LocalLlm(engine: engine, store: () async => store, settings: () async => const LocalAiSettings(threads: 1));
        await expectLater(
          llm.complete('p', system: 's', model: model),
          throwsA(isA<LocalLlmException>()
              .having((e) => e.message, 'message', AppText.localModelGreedyRefused(name))
              .having((e) => e.message, 'names the model', startsWith(name))
              .having((e) => e.message, 'no retry advice', isNot(contains('Try again')))),
        );
      }
    });

    test('iPhone low memory: names the model, the cause and a fix that works', () async {
      final engine = _FakeEngine()
        ..error = PlatformException(code: 'low_memory', message: 'Only 300 MB of memory free for holo; the model needs 1200 MB');
      final name = phoneModelFacts.textPackForPickOrDefault(_local)!.name;
      await expectLater(
        llmWith(engine).complete('p', system: 's', model: _local),
        throwsA(isA<LocalLlmException>()
            .having((e) => e.message, 'message', AppText.localModelLowMemory(name))
            .having((e) => e.message, 'names the model', contains(name))
            .having((e) => e.message, 'names the cause', contains('memory'))
            .having((e) => e.detail, 'keeps the native detail', contains('300 MB'))),
      );
    });

    test('iPhone stopped job: the model file becomes its name, once; nothing or no channel says nothing', () async {
      final pack = phoneModelFacts.textPackForPickOrDefault(_local)!;
      expect(await takeStoppedLocalJob(take: () async => pack.files.single.name), pack.name);
      expect(await takeStoppedLocalJob(take: () async => 'unknown.litertlm'), 'the local model');
      expect(await takeStoppedLocalJob(take: () async => null), isNull);
      expect(await takeStoppedLocalJob(take: () async => '  '), isNull);
      expect(await takeStoppedLocalJob(take: () async => throw MissingPluginException()), isNull);
      expect(await takeStoppedLocalJob(take: () async => throw PlatformException(code: 'x')), isNull);
    });

    test('the channel not attached: a plain sentence too', () async {
      final engine = _FakeEngine()..error = MissingPluginException('No implementation found for method generate');
      await expectLater(
        llmWith(engine).complete('p', system: 's', model: _local),
        throwsA(isA<LocalLlmException>()
            .having((e) => e is LocalLlmCancelled, 'cancelled', isFalse)
            .having((e) => e.message, 'message', LocalLlmException.failedMessage)),
      );
    });

    test('a GPU check that can\'t answer means the CPU', () async {
      final engine = _FakeEngine()..gpuError = MissingPluginException();
      await llmWith(engine, settings: const LocalAiSettings(threads: 1, tagsOnGpu: true))
          .complete('p', system: 's', model: _local);
      expect(engine.calls.single['backend'], 'cpu');
    });

    test('GPU fell back to the CPU: told once per job; a cancelled job after a real failure is told as not finished',
        () async {
      final engine = _FakeEngine(gpu: const GpuInfo(available: true))
        ..result = {'text': 'ok', 'backend': 'cpu', 'fellBackToCpu': true, 'gpuError': 'boom'};
      final llm = llmWith(engine, settings: const LocalAiSettings(threads: 1, tagsOnGpu: true));
      final events = <LocalGpuFallback>[];
      final sub = llm.gpuFallbacks.listen(events.add);
      addTearDown(sub.cancel);

      expect((await llm.complete('p', system: 's', model: _local)).text, 'ok');
      engine.result = {'text': '', 'cancelled': true, 'backend': null, 'fellBackToCpu': false};
      await expectLater(llm.complete('p', system: 's', model: _local), throwsA(isA<LocalLlmCancelled>()));
      engine.result = {'text': '', 'cancelled': true, 'backend': null, 'fellBackToCpu': true, 'gpuError': 'boom'};
      await expectLater(llm.complete('p', system: 's', model: _local), throwsA(isA<LocalLlmCancelled>()));
      await pumpEventQueue();
      final lfm = phoneModelFacts.textPackForPick(_local)!;
      final file = lfm.files.single.name;
      expect(events, [
        (jobFinished: true, error: 'boom', model: lfm.name, file: file),
        (jobFinished: false, error: 'boom', model: lfm.name, file: file),
      ]);
    });

    test('a GPU failure of one model keeps the GPU for the other (per model file)', () async {
      final qwenFile = phoneModelFacts.textPackForPick(AppConstants.tagModelQwen)!.files.single.name;
      final engine = _FakeEngine(gpu: GpuInfo(available: true, failedModels: {qwenFile: 'failed'}));
      final llm = llmWith(engine, settings: const LocalAiSettings(threads: 1, tagsOnGpu: true));
      await llm.complete('p', system: 's', model: _local);
      expect(engine.calls.single['backend'], 'gpu', reason: 'LFM2.5 keeps the GPU');
      expect(engine.gpu.canRun(qwenFile), isFalse);
      expect(engine.gpu.canRun(phoneModelFacts.textPackForPick(_local)!.files.single.name), isTrue);
    });

    test('the native failedModels map is read and saved', () {
      final info = GpuInfo.fromJson({
        'available': true,
        'failedModels': {'Qwen.litertlm': 'crashed', 'odd': ''},
      });
      expect(info.failedModels, {'Qwen.litertlm': 'crashed', 'odd': 'failed'});
      expect(GpuInfo.fromJson(info.toJson()), info);
      expect(const GpuInfo(available: true).toJson().containsKey('failedModels'), isFalse,
          reason: 'saved checks without failures stay as they were');
    });

    test('runs in the lane it is given; onStart fires when its turn comes', () async {
      final order = <String>[];
      final gate = Completer<void>();
      Future<T> lane<T>(Future<T> Function() job) async {
        order.add('waiting');
        await gate.future;
        return job();
      }

      final engine = _FakeEngine();
      final llm = LocalLlm(
        engine: engine,
        store: () async => _store(root),
        settings: () async => const LocalAiSettings(threads: 1),
        lane: lane,
      );
      final reply = llm.complete('p', system: 's', model: _local, onStart: () => order.add('start'));
      await pumpEventQueue();
      expect(order, ['waiting']);
      expect(engine.calls, isEmpty);
      gate.complete();
      await reply;
      expect(order, ['waiting', 'start']);
    });

    test('Cancel ends a wait at once: for a stopped transcription, or for its turn', () async {
      final before = PhoneSpeechRuns.instance;
      addTearDown(() => PhoneSpeechRuns.instance = before);
      for (final isTurn in [false, true]) {
        final runs = PhoneSpeechRuns.instance = PhoneSpeechRuns();
        final engine = _FakeEngine();
        final gate = Completer<void>();
        if (!isTurn) runs.windDown(gate.future);
        final llm = LocalLlm(
          engine: engine,
          store: () async => _store(root),
          settings: () async => const LocalAiSettings(threads: 1),
          lane: <T>(job) async {
            if (isTurn) await gate.future;
            return job();
          },
        );
        final cancel = LocalLlmCancel();
        final reply = expectLater(llm.complete('p', system: 's', model: _local, cancel: cancel), throwsA(isA<LocalLlmCancelled>()));
        await pumpEventQueue();
        await cancel.cancel();
        await reply.timeout(const Duration(seconds: 1), onTimeout: () => fail('still waiting (turn: $isTurn)'));
        gate.complete();
        await pumpEventQueue();
        expect(engine.calls, isEmpty, reason: 'its turn comes to nothing');
      }
    });

    test('Cancel: the call running is cancelled by its id; later calls refuse at once', () async {
      final engine = _FakeEngine();
      final llm = llmWith(engine);
      final cancel = LocalLlmCancel();
      engine.result = {'text': '', 'cancelled': true, 'backend': null, 'fellBackToCpu': false};
      await expectLater(
        llm.complete('p', system: 's', model: _local, cancel: cancel, onStart: () => unawaited(cancel.cancel())),
        throwsA(isA<LocalLlmCancelled>()),
      );
      await pumpEventQueue();
      expect(engine.cancelled, [engine.calls.single['callId']]);
      await expectLater(llm.complete('p', system: 's', model: _local, cancel: cancel), throwsA(isA<LocalLlmCancelled>()));
      expect(engine.calls, hasLength(1), reason: 'a cancelled token sends nothing more');
    });

    test('call ids go up', () async {
      final engine = _FakeEngine();
      final llm = llmWith(engine);
      await llm.complete('p', system: 's', model: _local);
      await llm.complete('p', system: 's', model: _local);
      expect(engine.calls[1]['callId'] as int, greaterThan(engine.calls[0]['callId'] as int));
    });

    test('GpuInfo: an earlier failure is told apart from no GPU; chip names from phone_models.json', () {
      expect(const GpuInfo(available: false, reason: 'failed').failedBefore, isTrue);
      expect(const GpuInfo(available: false, reason: 'crashed').failedBefore, isTrue);
      expect(const GpuInfo(available: false, reason: GpuInfo.oldGpu).failedBefore, isFalse);
      expect(GpuInfo.none.failedBefore, isFalse);
      expect(GpuInfo.none.noGpu, isTrue);
      final info = GpuInfo.fromJson({'available': true, 'renderer': 'Adreno (TM) 740', 'socModel': 'sm8550'});
      expect(info.renderer, 'Adreno 740');
      expect(info.socName, phoneModelFacts.socName('SM8550'));
      expect(GpuInfo.fromJson(info.toJson()), info);
    });

    test('LocalAiSettings keeps tagsOnGpu', () {
      expect(const LocalAiSettings().tagsOnGpu, isFalse);
      final j = const LocalAiSettings(tagsOnGpu: true).toJson();
      expect(LocalAiSettings.fromJson(j).tagsOnGpu, isTrue);
      expect(LocalAiSettings.fromJson({}).tagsOnGpu, isFalse);
    });
  });

  group('the "holo/local_llm" channel', () {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<MethodCall> calls;

    setUp(() {
      calls = [];
      messenger.setMockMethodCallHandler(ChannelLocalLlmEngine.channel, (c) async {
        calls.add(c);
        return switch (c.method) {
          'gpuStatus' => {'available': false, 'reason': GpuInfo.noOpenCl, 'cpuCores': 8},
          'generate' => {'text': '{"tags": ["budget"]}', 'backend': 'cpu', 'fellBackToCpu': false},
          _ => null,
        };
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(ChannelLocalLlmEngine.channel, null));

    const android = ChannelLocalLlmEngine(isAndroid: _yes);

    test('generate, gpuStatus, cancel and clearCrash go over it as is', () async {
      expect((await android.generate({'prompt': 'p'}))['text'], '{"tags": ["budget"]}');
      expect((await android.gpuStatus()).cpuCores, 8);
      await android.cancel(7);
      await android.clearCrash();
      expect(calls.map((c) => c.method), ['generate', 'gpuStatus', 'cancel', 'clearCrash']);
      expect(calls[2].arguments, {'callId': 7});
    });

    test('off Android: not available, nothing is sent', () async {
      const desktop = ChannelLocalLlmEngine(isAndroid: _no);
      await expectLater(desktop.generate({}), throwsA(isA<LocalLlmException>()));
      await expectLater(desktop.gpuStatus(), throwsStateError);
      await desktop.cancel(1);
      await desktop.clearCrash();
      expect(calls, isEmpty);
    });

    test('ProviderRegistry.text(this-phone-lfm) reaches the channel: no key, no HTTP, free', () async {
      final before = LocalLlm.instance;
      LocalLlm.instance = LocalLlm(
        engine: android,
        store: () async => _store(root),
        settings: () async => const LocalAiSettings(threads: 2),
      );
      addTearDown(() => LocalLlm.instance = before);

      final client = ProviderRegistry.text(_local, ProviderKeys.none);
      expect(client, isA<PhoneText>());
      expect(client.provider, ApiProvider.local);
      final reply = await client.complete(_oneOff(_local, maxTokens: 120));
      expect(reply.text, '{"tags": ["budget"]}');
      expect((reply.billedModel, reply.cacheWriteTokens, reply.cacheReadTokens), (_local, 0, 0));
      final generate = calls.singleWhere((c) => c.method == 'generate').arguments as Map;
      expect(generate['prompt'], 'the prompt');
      expect(generate['system'], 'the system');
      expect(generate['maxOutput'], 120);
      expect(generate['threads'], 2);
      expect(ApiPricing.isFree(_local), isTrue);
    });
  });

  group('PhoneText', () {
    late _FakeEngine engine;
    setUp(() => engine = _FakeEngine());

    test('rough notes route here too; the phone\'s speech id never runs as text', () {
      expect(ProviderRegistry.text(AppConstants.roughNotesModelLocal, ProviderKeys.none), isA<PhoneText>());
      expect(() => ProviderRegistry.text(AppConstants.transcriptionModelLocal, ProviderKeys.none),
          throwsA(isA<ModelNotAvailableException>()));
    });

    test('no chat on the phone: a request that isn\'t one-off is refused, nothing runs', () async {
      final phone = PhoneText(model: _local, llm: llmWith(engine));
      const chat = TextRequest(model: _local, messages: [
        {'role': 'user', 'content': 'hi'},
      ]);
      await expectLater(phone.complete(chat), throwsA(isA<ModelNotAvailableException>()));
      await expectLater(phone.stream(chat).toList(), throwsA(isA<ModelNotAvailableException>()));
      expect(engine.calls, isEmpty);
    });

    test('stream: the whole answer in one piece, with its usage', () async {
      final phone = PhoneText(model: _local, llm: llmWith(engine));
      TextReply? usage;
      final pieces = await phone.stream(_oneOff(_local), onUsage: (u) => usage = u).toList();
      expect(pieces, [engine.reply]);
      expect(usage!.outputTokens, localTokenEstimate(engine.reply));
    });

    test('cancel() ends its call and refuses the next ones; onStart fires per call', () async {
      var starts = 0;
      final phone = PhoneText(model: AppConstants.roughNotesModelLocal, llm: llmWith(engine), onStart: () => starts++);
      await phone.complete(_oneOff(AppConstants.roughNotesModelLocal));
      expect(starts, 1);
      await phone.cancel();
      await expectLater(phone.complete(_oneOff(AppConstants.roughNotesModelLocal)), throwsA(isA<LocalLlmCancelled>()));
      expect(engine.calls, hasLength(1));
    });
  });
}

bool _yes() => true;
bool _no() => false;
