// Prepare older recordings can be stopped (every long job can be stopped
// where it shows). On the phone, Stop ends the request running and no next
// recording starts; recordings already prepared keep their gists. The card
// shows Stop preparing, then an honest stopping line until the run ends. No
// model runs (a fake native side that holds the second request).
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/providers/gist_backfill_provider.dart';
import 'package:holo/features/chat/widgets/ask_bars.dart';
import 'package:holo/features/local_ai/services/local_ai_lane.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';

/// Answers [reply] at once, except the second request, which waits for
/// [release]; [started] completes when that one reaches the native side.
class _HeldLlm extends FakeLlmEngine {
  _HeldLlm(super.reply);
  final started = Completer<void>();
  final release = Completer<void>();
  final cancelled = <int>[];

  @override
  Future<Map<String, Object?>> generate(Map<String, Object?> args) async {
    final r = await super.generate(args);
    if (prompts.length == 2) {
      started.complete();
      await release.future;
    }
    return r;
  }

  @override
  Future<void> cancel(int callId) async => cancelled.add(callId);
}

class _Fixed extends GistBackfillNotifier {
  _Fixed(super.ref, GistBackfillState s) {
    state = s;
  }
  int stops = 0;

  @override
  Future<void> stop() async => stops++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  final ai = PhoneAi.use();
  setUp(http.reset);

  /// Seven recordings with no gist: more than one batch of five.
  Future<AppDatabase> seven() async {
    final db = memoryDb();
    for (var i = 1; i <= 7; i++) {
      await db.insertRecording(RecordingsCompanion.insert(id: 'r$i', title: 'Call $i', audioFilePath: '/r$i.m4a'));
      await db.insertTranscript(
          TranscriptsCompanion.insert(id: 't$i', recordingId: 'r$i', fullText: 'Daniel: Budget talk number $i.'));
    }
    return db;
  }

  for (final (name, model, reply) in [
    ('Qwen3.5 0.8B (fine-tuned)', AppConstants.tagModelQwen, '{"tags": ["budget"], "gist": "Daniel plans the budget."}'),
    ('LFM2.5 1.2B', AppConstants.tagModelLocal, 'Daniel plans the budget.'),
  ]) {
    test('$name: Stop ends the run before the next recording and keeps the prepared one', () async {
      mockStorage(prefs: {PrefKeys.aiPlace: 'phone', PrefKeys.defaultTagModel: model});
      ai.ready(tagsPackIds);
      final llm = _HeldLlm(reply);
      LocalLlm.instance = LocalLlm(engine: llm, lane: LocalAiLane.instance.run);
      final db = await seven();
      final c = dbContainer(db);
      addTearDown(() async {
        c.dispose();
        await db.close();
      });

      final run = c.read(gistBackfillProvider.notifier).start();
      await llm.started.future;
      final stopping = c.read(gistBackfillProvider.notifier).stop();
      final s = c.read(gistBackfillProvider);
      expect(s.isRunning && s.stopping, isTrue);
      expect(s.stoppingLine, AppText.preparingStoppingPhone);
      await stopping;
      await pumpEventQueue();
      expect(ai.service.texts.last, AppText.preparingStoppingPhone, reason: 'the notification says it is stopping');
      // The request running was told to end on the native side.
      expect(llm.cancelled, hasLength(1));
      llm.release.complete();
      await run;

      // Only the two requests that had started reached the model.
      expect(llm.prompts, hasLength(2));
      final done = c.read(gistBackfillProvider);
      expect(done.isDone && done.stopped && !done.isRunning, isTrue);
      expect(done.failed, 0, reason: 'a stopped recording is not a failure');
      expect((await db.getTranscriptForRecording('r1'))!.gist, 'Daniel plans the budget.',
          reason: 'Stop never removes a prepared gist');
      for (var i = 3; i <= 7; i++) {
        expect((await db.getTranscriptForRecording('r$i'))!.gist, isNull, reason: 'r$i never started');
      }
      final saved = [
        for (var i = 1; i <= 7; i++)
          if ((await db.getTranscriptForRecording('r$i'))!.gist != null) i,
      ];
      expect(done.completed, saved.length);
      expect(AppText.preparingStopped(done.completed, done.total),
          'Stopped. ${saved.length} of 7 prepared; the rest can be prepared later.');
      expect(http.requests, isEmpty);
    });
  }

  testWidgets('the card shows Stop preparing while it runs, then the stopping line', (tester) async {
    Widget card(GistBackfillState s, void Function(_Fixed) seen) => testApp(
          AskPrepareCard(onPrepare: (_) {}),
          overrides: [
            gistBackfillInfoProvider.overrideWith(
                (ref) async => const GistBackfillInfo(count: 7, cost: 0, model: AppConstants.tagModelQwen, picks: true)),
            gistBackfillProvider.overrideWith((ref) {
              final n = _Fixed(ref, s);
              seen(n);
              return n;
            }),
          ],
        );

    late _Fixed n;
    await tester.pumpWidget(card(const GistBackfillState(isRunning: true, total: 7, completed: 2, onPhone: true), (x) => n = x));
    expect(find.text('2 of 7 done. You can keep asking meanwhile.'), findsOneWidget);
    await tester.tap(find.text(AppText.stopPreparing));
    expect(n.stops, 1);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(card(
        const GistBackfillState(isRunning: true, total: 7, completed: 2, onPhone: true, stopping: true), (x) => n = x));
    expect(find.text(AppText.preparingStoppingPhone), findsOneWidget);
    expect(find.text(AppText.stoppingPreparing), findsOneWidget);
    await tester.tap(find.text(AppText.stoppingPreparing));
    expect(n.stops, 0, reason: 'a second tap does nothing');

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(card(
        const GistBackfillState(isRunning: true, total: 7, completed: 2, stopping: true), (x) => n = x));
    expect(find.text(AppText.preparingStoppingCloud), findsOneWidget);
  });
}
