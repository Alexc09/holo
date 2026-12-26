// R9 + E5 part 3: AnswerStreamer, the one streamed-answer loop both chats
// use. Chunks that arrive within one frame are shown in one update; the
// end of the stream, an error and Stop show what arrived at once (never a
// lost or late last chunk); the saved text, citations, billed model,
// tokens (with E10's cache tokens) and cost come out exactly.
import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/ai_http.dart' show CancelToken;
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/chat/services/answer_streamer.dart';
import 'package:holo/features/chat/services/chat_service.dart';

import 'support/app_harness.dart';

const _sonnet = AppConstants.anthropicSonnet;

/// Hands back [stream] and reports the given counts when it is opened.
class _Chat extends ChatService {
  _Chat(this.stream, {this.usage, this.billed, this.cacheTokens});
  final Stream<String> stream;
  final (int, int)? usage;
  final String? billed;
  final (int, int)? cacheTokens;
  final calls = <Map<String, Object?>>[];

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
    calls.add({
      'message': message,
      'context': transcriptContext,
      'history': history,
      'model': model,
      'summary': summary,
      'citations': citations,
      'system': system,
      'cache': cache,
      'systemStable': systemStable,
    });
    if (billed != null) onBilledModel?.call(billed!);
    if (cacheTokens != null) onCacheUsage?.call(cacheTokens!.$1, cacheTokens!.$2);
    if (usage != null) onUsage?.call(usage!.$1, usage!.$2);
    return stream;
  }
}

/// Lets the stream's queued events arrive (no timer fires: a frame is 16 ms).
Future<void> _deliver() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.microtask(() {});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> shown;
  late AnswerStreamer streamer;
  late StreamController<String> source;

  setUp(() {
    shown = [];
    streamer = AnswerStreamer(onText: shown.add)..begin('gpt-6-luna');
    source = StreamController<String>();
  });

  Future<StreamedAnswer> collect({int estimate = 7, int max = 3}) =>
      streamer.collect(() => source.stream, estimateInputTokens: () => estimate, maxCitations: max);

  group('one update per frame', () {
    test('many chunks inside one frame give one update, with all of them', () async {
      final done = collect();
      for (var i = 0; i < 50; i++) {
        source.add('w$i ');
      }
      await _deliver();
      expect(shown, isEmpty, reason: 'nothing until the frame ends');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(shown, [AnswerStreamer.liveText([for (var i = 0; i < 50; i++) 'w$i '].join())]);
      await source.close();
      await done;
      expect(shown, hasLength(1), reason: 'nothing new at the end: no second update');
    });

    test('chunks a frame apart each get their own update', () async {
      final done = collect();
      for (final w in ['One ', 'two ', 'three.']) {
        source.add(w);
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      expect(shown, ['One', 'One two', 'One two three.']);
      await source.close();
      await done;
      expect(shown, hasLength(3));
    });

    test('the end shows the last chunk at once, before collect returns, and no timer fires after', () async {
      final done = collect();
      source
        ..add('The budget ')
        ..add('is approved [#2');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      source.add('].');
      await source.close();
      final answer = await done;
      expect(shown, ['The budget is approved', 'The budget is approved.']);
      expect(answer.text, 'The budget is approved.');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(shown, hasLength(2));
    });

    test('a half-received citation is hidden while it arrives', () async {
      final done = collect();
      source.add('Tight [#1');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      source.add(', #2], travel (#');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      source.add('3) cut.');
      await source.close();
      final answer = await done;
      expect(shown, ['Tight', 'Tight, travel', 'Tight, travel cut.']);
      expect((answer.text, '${answer.handles}'), ('Tight, travel cut.', '[1, 2, 3]'));
    });

    test('the final text is exact however it is cut up', () async {
      const full = 'Ann [#1] asked for a budget; Ben [#2, #3] approved it (#4).\n\n'
          'Next: travel [#5] — 3万美元 [#6]。 Done [#7]';
      for (final size in [1, 2, 3, 7, 13, full.length]) {
        shown = [];
        streamer = AnswerStreamer(onText: shown.add)..begin('gpt-6-luna');
        source = StreamController<String>();
        final done = collect(max: 5);
        for (var i = 0; i < full.length; i += size) {
          source.add(full.substring(i, (i + size).clamp(0, full.length)));
          if (i % (size * 5) == 0) await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await source.close();
        final answer = await done;
        final parsed = CitationParser.parse(full, max: 5);
        expect((answer.raw, answer.text, '${answer.handles}'), (full, parsed.text, '${parsed.handles}'), reason: 'size $size');
        expect(shown.last, AnswerStreamer.liveText(full), reason: 'size $size: the last update has everything');
      }
    });
  });

  group('stop and errors show what arrived at once', () {
    test('stop mid-frame: the unshown chunks show at once, the answer is kept and marked stopped', () async {
      final done = collect();
      source
        ..add('Tight ')
        ..add('[#1] so far');
      await _deliver();
      expect(shown, isEmpty);
      streamer.stop();
      expect(shown, ['Tight so far'], reason: 'shown in stop itself, not a frame later');
      final answer = await done;
      expect((answer.sent, answer.stopped, answer.raw, answer.text, '${answer.handles}'),
          (true, true, 'Tight [#1] so far', 'Tight so far', '[1]'));
      source.add(' more');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(shown, hasLength(1), reason: 'nothing after a stop');
      expect(streamer.stopRequested, isTrue);
      await source.close();
    });

    test('an error mid-frame: the unshown chunks show at once, then collect throws it', () async {
      final done = collect();
      source
        ..add('The budget ')
        ..addError(StateError('dropped'));
      await expectLater(done, throwsA(isA<StateError>()));
      expect(shown, ['The budget']);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(shown, hasLength(1));
      await source.close();
    });

    test('stopped before it opens: never opened, not sent, costs nothing', () async {
      streamer.stop();
      var opened = false;
      final answer = await streamer.collect(() {
        opened = true;
        return source.stream;
      }, estimateInputTokens: () => 99);
      expect(opened, isFalse);
      expect((answer.sent, answer.stopped, answer.raw, answer.cost, answer.isEmpty), (false, true, '', 0.0, false));
      expect(shown, isEmpty);
    });

    test('begin forgets the last answer: its stop, text and counts', () async {
      streamer.stop();
      await streamer.collect(() => source.stream, estimateInputTokens: () => 1);
      streamer.begin('gpt-6-luna');
      expect(streamer.stopRequested, isFalse);
      final next = StreamController<String>();
      final done = streamer.collect(() => next.stream, estimateInputTokens: () => 5);
      next.add('Fresh.');
      await next.close();
      final answer = await done;
      expect((answer.sent, answer.stopped, answer.raw, answer.inputTokens), (true, false, 'Fresh.', 5));
    });

    test('dispose drops a pending update, lets the stream go and ends collect like a stop', () async {
      final done = collect();
      source.add('Half');
      await _deliver();
      streamer.dispose();
      final answer = await done.timeout(const Duration(seconds: 1), onTimeout: () => fail('collect never returned'));
      expect((answer.sent, answer.stopped, answer.raw), (true, true, 'Half'));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(shown, isEmpty);
      expect(source.hasListener, isFalse);
    });
  });

  group('the answer’s counts and cost', () {
    test('open passes the request through and wires usage, billed model and cache tokens', () async {
      final chat = _Chat(source.stream, usage: (40, 12), billed: _sonnet, cacheTokens: (3000, 0));
      streamer.begin('claude-requested');
      final done = streamer.collect(
        () => streamer.open(chat, 'Q?', 'ctx', const [
          {'role': 'user', 'content': 'a'}
        ], model: 'claude-requested', summary: 'S', citations: true, cache: true, systemStable: 4, system: 'SYS'),
        estimateInputTokens: () => fail('the service reported its input'),
      );
      source.add('Yes [#1].');
      await source.close();
      final a = await done;
      expect(chat.calls.single, {
        'message': 'Q?',
        'context': 'ctx',
        'history': [
          {'role': 'user', 'content': 'a'}
        ],
        'model': 'claude-requested',
        'summary': 'S',
        'citations': true,
        'system': 'SYS',
        'cache': true,
        'systemStable': 4,
      });
      expect((a.billedModel, a.inputTokens, a.outputTokens, a.cacheWriteTokens, a.cacheReadTokens, a.inputReported),
          (_sonnet, 40, 12, 3000, 0, true));
      expect(a.cost, UsageLogger.textCost(_sonnet, 40, 12, cacheWriteTokens: 3000));
      expect(a.cost, ApiPricing.calculateChatCost(_sonnet, 40, 12) + ApiPricing.calculateCacheCost(_sonnet, 3000, 0));
    });

    test('no counts: the estimates; the billed model is the requested one', () async {
      streamer.begin('gpt-6-luna');
      final done = streamer.collect(() => streamer.open(_Chat(source.stream), 'Q', '', const [], model: 'gpt-6-luna'),
          estimateInputTokens: () => 66);
      source.add('The budget is approved [#2]');
      await source.close();
      final a = await done;
      expect((a.billedModel, a.inputTokens, a.outputTokens, a.inputReported), ('gpt-6-luna', 66, 7, false));
      expect(a.cost, ApiPricing.calculateChatCost('gpt-6-luna', 66, 7));
    });

    test('an empty answer is "empty"; a stopped empty one is not', () async {
      final done = collect();
      source.add(' [#1] ');
      await source.close();
      expect((await done).isEmpty, isTrue);

      streamer.begin('gpt-6-luna');
      final again = StreamController<String>();
      final stopped = streamer.collect(() => again.stream, estimateInputTokens: () => 1);
      await _deliver();
      streamer.stop();
      expect((await stopped).isEmpty, isFalse);
      await again.close();
    });

    test('logUsage writes one "chat" row: all input tokens, the cache-priced cost, the recording or none', () async {
      final db = memoryDb();
      addTearDown(db.close);
      final chat = _Chat(source.stream, usage: (40, 12), cacheTokens: (0, 2000));
      streamer.begin(_sonnet);
      final done = streamer.collect(() => streamer.open(chat, 'Q', '', const [], model: _sonnet), estimateInputTokens: () => 0);
      source.add('Fine.');
      await source.close();
      final a = await done;
      expect(await a.logUsage(db, recordingId: 'r1'), a.cost);
      await a.logUsage(db, recordingId: null);
      final rows = await (db.select(db.usageLogs)..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
      expect([for (final r in rows) (r.operationType, r.model, r.provider, r.inputTokens, r.outputTokens, r.costUsd, r.recordingId)], [
        ('chat', _sonnet, 'anthropic', 2040, 12, a.cost, 'r1'),
        ('chat', _sonnet, 'anthropic', 2040, 12, a.cost, null),
      ]);
    });
  });
}
