// While an answer is on its way, a recording's chat and Ask across recordings
// say how long it has been ("Thinking · 24 s") and show the newest lines of
// what the model is thinking. It goes when the answer starts, and nothing of
// it is kept.
import 'dart:async';
import 'dart:ui' show SemanticsFlag;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:holo/core/api/ai_http.dart' show CancelToken;
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_theme_ext.dart' show HoloSpace;
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/chat/screens/chat_screen.dart';
import 'package:holo/features/chat/screens/library_chat_screen.dart';
import 'package:holo/features/chat/services/answer_wait.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/chat/widgets/answer_wait_view.dart';
import 'package:holo/features/chat/widgets/chat_bubbles.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';

import 'support/app_harness.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

/// Answers each question from a stream the test feeds.
class _Chat extends ChatService {
  final histories = <List<Map<String, String>>>[];
  late StreamController<String> answer;
  late void Function(String delta) think;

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
    histories.add(history);
    think = onThinking!;
    return (answer = StreamController<String>()).stream;
  }
}

const _long = 'FIRST words of a long stretch. Then the budget: ten for the room, twenty for the food, and what is left '
    'goes to travel. Emma said the room is fixed, so the food has to give. Jake asked about the train, which is '
    'cheaper than the flight but takes longer. Nobody named a date for the decision, so I look at the last part '
    'of the meeting again. There it is: Emma wants it done before the holidays, and Jake agrees with her. LAST words.';

enum _Page { chat, ask }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);

  late AppDatabase db;
  late _Chat service;
  late ProviderContainer c;
  late GoRouter router;
  // A clock the test moves, apart from the frames.
  late DateTime now;
  setUp(() {
    mockStorage(
      prefs: {PrefKeys.dataUseConsent: true, PrefKeys.defaultChatModel: 'gpt-6-luna'},
      keys: {'openai_api_key': 'sk-test-openai'},
    );
    now = DateTime(2026, 12, 25, 10);
    service = _Chat();
  });

  Future<void> open(WidgetTester tester, _Page page,
      {double width = 384, double textScale = 1, TextDirection dir = TextDirection.ltr, bool reduceMotion = false}) async {
    phoneWidth(tester, width);
    db = memoryDb();
    late List<TranscriptSegment> segments;
    await tester.runAsync(() async {
      await seedRecording(db, 'r1', title: 'Budget sync', transcribed: true);
      await seedTranscript(db, 'r1', id: 't1', lines: [('A', 'Emma', 0, 4000, 'We need a budget.')]);
      segments = await db.getSegments('t1');
    });
    c = dbContainer(db, [
      chatServiceProvider.overrideWithValue(service),
      libraryChatServiceProvider.overrideWithValue(service),
      clockProvider.overrideWithValue(() => now),
    ]);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    router = GoRouter(initialLocation: '/page', routes: [
      GoRoute(
        path: '/page',
        builder: (_, _) => GlassToastsScope(
          controller: GlassToasts(),
          child: page == _Page.ask
              ? const LibraryChatScreen()
              : Scaffold(
                  body: ChatTab(
                    recordingId: 'r1',
                    recordingTitle: 'Budget sync',
                    controller: scroll,
                    padding: EdgeInsets.zero,
                    pinnedTop: 0,
                    segments: segments,
                    hasTranscript: true,
                    isTranscribing: false,
                    hasSummary: false,
                    onCite: (_) {},
                  ),
                ),
        ),
      ),
      GoRoute(path: '/away', builder: (_, _) => const SizedBox()),
    ]);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp.router(
        theme: AppTheme.fromMode(HoloThemeId.light),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale), disableAnimations: reduceMotion),
          child: Directionality(textDirection: dir, child: child!),
        ),
      ),
    ));
    await settleAsync(tester);
  }

  /// Unmounted: the binding then fails the test if a timer is left.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(db.close);
    c.dispose();
  }

  Future<void> ask(WidgetTester tester, _Page page, [String question = 'How much?']) async {
    unawaited(page == _Page.ask
        ? c.read(libraryChatViewModelProvider.notifier).sendMessage(question)
        : c.read(chatViewModelProvider('r1').notifier).sendMessage(question));
    await settleAsync(tester);
  }

  void stop(_Page page) =>
      page == _Page.ask ? c.read(libraryChatViewModelProvider.notifier).stop() : c.read(chatViewModelProvider('r1').notifier).stop();

  Future<void> think(WidgetTester tester, String delta) async {
    service.think(delta);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// [seconds] pass on the clock and on the screen's timers.
  Future<void> pass(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Finder says(String text) => find.textContaining(text, findRichText: true);
  ScrollPosition list(WidgetTester tester) => tester
      .stateList<ScrollableState>(find.byType(Scrollable))
      .map((s) => s.position)
      .firstWhere((p) => p.axis == Axis.vertical && p.physics is! NeverScrollableScrollPhysics);

  for (final page in _Page.values) {
    group(page.name, () {
      testWidgets('the time runs without any thinking text, and is right after another app', (tester) async {
        await open(tester, page);
        await ask(tester, page);
        expect(says('Thinking · 0 s'), findsOneWidget);
        await pass(tester, 3);
        expect(says('Thinking · 3 s'), findsOneWidget);
        // Away for 81 s: no frames, no timers, only the clock.
        now = now.add(const Duration(seconds: 81));
        await tester.pump(const Duration(seconds: 1));
        expect(says('Thinking · 1 min 24 s'), findsOneWidget);
        expect(tester.getSize(find.byType(ThinkingText)).height, 0);
        stop(page);
        await settleAsync(tester);
        await close(tester);
      });

      testWidgets('thinking shows, the answer replaces it, more thinking does not bring it back; none of it is kept',
          (tester) async {
        await open(tester, page);
        await ask(tester, page);
        await think(tester, '**Reading the ');
        expect(says('Reading the'), findsOneWidget);
        expect(says('*'), findsNothing);
        await think(tester, 'notes**\n\nEmma names a sum.');
        expect(says('Emma names a sum.'), findsOneWidget);
        expect(says('Thinking · '), findsOneWidget);

        service.answer.add('Ten');
        await tester.pump(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 400));
        expect(says('Ten'), findsOneWidget);
        expect(says('Thinking'), findsNothing);
        expect(says('Emma names a sum.'), findsNothing);
        expect(tester.getSize(find.byType(ThinkingText)).height, 0);
        await think(tester, 'SECRET second thoughts');
        expect(says('SECRET'), findsNothing);
        expect(says('Ten'), findsOneWidget);

        service.answer.add(' euros.');
        unawaited(service.answer.close());
        await settleAsync(tester);
        expect(says('Ten euros.'), findsOneWidget);
        expect(find.byType(ThinkingText), findsNothing);

        // Nowhere in the database, nor in what the next question sends.
        await tester.runAsync(() async {
          final tables = await db.customSelect("SELECT name FROM sqlite_master WHERE type = 'table'").get();
          for (final t in tables) {
            final rows = await db.customSelect('SELECT * FROM "${t.read<String>('name')}"').get();
            for (final r in rows) {
              expect('${r.data}', isNot(anyOf(contains('Emma names a sum'), contains('SECRET'))));
            }
          }
        });
        await ask(tester, page, 'And then?');
        expect([for (final m in service.histories.last) m['content']], ['How much?', 'Ten euros.']);
        expect(says('SECRET'), findsNothing);
        stop(page);
        await settleAsync(tester);
        await close(tester);
      });

      testWidgets('long thinking shows its last lines, in at most four', (tester) async {
        await open(tester, page);
        await ask(tester, page);
        await think(tester, _long);
        final text = find.descendant(of: find.byType(ThinkingText), matching: find.byType(Text));
        expect(tester.widget<Text>(text).data, endsWith('LAST words.'));
        final box = tester.getRect(find.byType(ThinkingText));
        final style = tester.widget<Text>(text).style!;
        final fourLines = style.fontSize! * style.height! * 4;
        expect(box.height, moreOrLessEquals(fourLines + HoloSpace.s1, epsilon: 1));
        expect(tester.getSize(text).height, greaterThan(fourLines), reason: 'the text is longer than its box');
        expect(tester.getRect(text).bottom, moreOrLessEquals(box.bottom, epsilon: 1));
        // The next piece stays in view too.
        await think(tester, ' And one more line of thinking to follow, long enough to wrap onto it.');
        expect(tester.getRect(says('onto it.')).bottom, moreOrLessEquals(tester.getRect(find.byType(ThinkingText)).bottom, epsilon: 1));
        stop(page);
        await settleAsync(tester);
        await close(tester);
      });

      for (final fails in [false, true]) {
        testWidgets('${fails ? 'a failure' : 'Stop'} clears it', (tester) async {
          await open(tester, page);
          await ask(tester, page);
          await think(tester, 'Emma names a sum.');
          fails ? service.answer.addError(Exception('gone')) : stop(page);
          await settleAsync(tester);
          expect(says('Thinking'), findsNothing);
          expect(says('Emma names'), findsNothing);
          expect(says(fails ? 'Not answered' : 'Stopped'), findsOneWidget);
          final wait = page == _Page.ask
              ? c.read(libraryChatViewModelProvider).requireValue.wait
              : c.read(chatViewModelProvider('r1')).requireValue.wait;
          expect(wait, isNull);
          await tester.pump(const Duration(seconds: 10)); // the failure's toast
          await close(tester);
        });
      }

      testWidgets('left and opened again mid-answer: the current time and text', (tester) async {
        await open(tester, page);
        await ask(tester, page);
        await think(tester, 'Emma names');
        router.go('/away');
        await settleAsync(tester);
        expect(find.byType(ThinkingTime), findsNothing);
        service.think(' a sum.');
        now = now.add(const Duration(seconds: 40));
        router.go('/page');
        await settleAsync(tester);
        expect(says('Emma names a sum.'), findsOneWidget);
        expect(says('Thinking · 40 s'), findsOneWidget);
        stop(page);
        await settleAsync(tester);
        await close(tester);
      });

      testWidgets('a screen reader is told “Thinking” once', (tester) async {
        final semantics = tester.ensureSemantics();
        await open(tester, page);
        await ask(tester, page);
        List<String> live() {
          final out = <String>[];
          void visit(SemanticsNode n) {
            // ignore: deprecated_member_use
            if (n.hasFlag(SemanticsFlag.isLiveRegion) && n.label.isNotEmpty) out.add(n.label);
            n.visitChildren((child) {
              visit(child);
              return true;
            });
          }

          visit(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
          return out;
        }

        expect(live().where((l) => l.contains('Thinking')), ['Thinking']);
        final before = live();
        await pass(tester, 2);
        await think(tester, 'Emma names a sum.');
        await think(tester, ' It is ten.');
        await pass(tester, 1);
        expect(live(), before, reason: 'nothing new to announce');
        stop(page);
        await settleAsync(tester);
        semantics.dispose();
        await close(tester);
      });

      testWidgets('pieces and seconds rebuild the bubble only', (tester) async {
        await open(tester, page);
        await ask(tester, page);
        final bubble = tester.widget(find.byType(AiAnswer));
        await think(tester, 'Emma names a sum.');
        await pass(tester, 2);
        expect(says('Thinking · 2 s'), findsOneWidget);
        expect(identical(tester.widget(find.byType(AiAnswer)), bubble), isTrue, reason: 'the page was not built again');
        stop(page);
        await settleAsync(tester);
        await close(tester);
      });

      testWidgets('the list follows the thinking at its end, and stays put when scrolled up', (tester) async {
        await open(tester, page);
        for (var i = 0; i < 4; i++) {
          await ask(tester, page, 'Question $i ${'with many words ' * 12}');
          service.answer.add('Answer $i ${'with many words ' * 25}');
          unawaited(service.answer.close());
          await settleAsync(tester);
        }
        await ask(tester, page, 'The last one?');
        await tester.pump(const Duration(seconds: 1)); // the list has come to rest
        await tester.pump(const Duration(seconds: 1));
        final position = list(tester);
        expect(position.maxScrollExtent, greaterThan(300));
        expect(position.pixels, moreOrLessEquals(position.maxScrollExtent, epsilon: 1));
        await think(tester, _long);
        await tester.pump();
        expect(position.pixels, moreOrLessEquals(position.maxScrollExtent, epsilon: 1));

        await tester.dragFrom(const Offset(190, 300), const Offset(0, 250));
        await tester.pump(const Duration(seconds: 1));
        final up = position.pixels;
        expect(up, lessThan(position.maxScrollExtent - 100));
        await think(tester, _long);
        await pass(tester, 2);
        expect(position.pixels, up);
        stop(page);
        await settleAsync(tester);
        await close(tester);
      });

      testWidgets('the answer starting moves the list smoothly, never in one jump', (tester) async {
        await open(tester, page);
        await ask(tester, page, 'A question ${'with many words ' * 90}');
        await think(tester, _long);
        await tester.pump(const Duration(seconds: 1));
        final position = list(tester);
        expect(position.pixels, greaterThan(200));
        service.answer.add('Ten');
        var last = position.pixels;
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect((position.pixels - last).abs(), lessThan(20), reason: 'frame $i');
          expect(position.pixels, moreOrLessEquals(position.maxScrollExtent, epsilon: 20));
          last = position.pixels;
        }
        expect(position.pixels, moreOrLessEquals(position.maxScrollExtent, epsilon: 1));
        stop(page);
        await settleAsync(tester);
        await close(tester);
      });

      for (final (name, thinking, dir) in [
        ('English', '**Reading** the notes. $_long', TextDirection.ltr),
        ('Chinese', '**先看预算** ${'会议里提到了预算和差旅费用，需要再核对一次。' * 12}', TextDirection.ltr),
        ('Arabic, right to left', 'أقرأ الملاحظات أولا ثم أراجع الميزانية مرة أخرى. ' * 8, TextDirection.rtl),
      ]) {
        testWidgets('320 dp at 170 % text, $name, reduced motion: nothing overflows', (tester) async {
          await open(tester, page, width: 320, textScale: 1.7, dir: dir, reduceMotion: true);
          await ask(tester, page);
          now = now.add(const Duration(minutes: 11, seconds: 24));
          await think(tester, thinking);
          await pass(tester, 1);
          expect(tester.takeException(), isNull);
          expect(says('Thinking · 11 min 25 s'), findsOneWidget);
          final box = tester.getRect(find.byType(ThinkingText));
          expect(box.left, greaterThanOrEqualTo(0));
          expect(box.right, lessThanOrEqualTo(320));
          final shown = tester.widget<Text>(find.descendant(of: find.byType(ThinkingText), matching: find.byType(Text)));
          expect(shown.textDirection, dir);
          expect(shown.data, isNot(contains('*')));
          service.answer.add('Ten.');
          await settleAsync(tester);
          expect(tester.getSize(find.byType(ThinkingText)).height, 0);
          expect(tester.takeException(), isNull);
          stop(page);
          await settleAsync(tester);
          await close(tester);
        });
      }
    });
  }

  group('Markdown marks', () {
    for (final (thinking, shown) in [
      ('**Reading the notes**\n\nEmma *really* said `ten`.', 'Reading the notes\nEmma really said ten.'),
      ('**Half a head', 'Half a head'),
      ('Half a pair *', 'Half a pair'),
      ('## Plan\n- one\n* two\n1. three', 'Plan\n• one\n• two\n1. three'),
      ('2 * 3 is a*b, in snake_case, in C#', '2 * 3 is a*b, in snake_case, in C#'),
      ('这是**重点**和*次要*的', '这是重点和次要的'),
      ('First.\n\n##', 'First.'),
      (' \n\n', ''),
    ]) {
      test('“${thinking.replaceAll('\n', '⏎')}”', () => expect(ThinkingText.plain(thinking), shown));
    }
  });

  group('AnswerWait', () {
    AnswerWait wait() => AnswerWait(() => DateTime(2026));

    test('keeps the end only, from a whole word', () {
      final w = wait();
      for (var i = 0; i < 3000; i++) {
        w.add('word$i ');
      }
      expect(w.thinking.value.length, lessThanOrEqualTo(2 * AnswerWait.keptChars));
      expect(w.thinking.value, endsWith('word2999 '));
      expect(w.thinking.value, startsWith('word'));
    });

    test('its start stays put between cuts, so the shown lines do not wrap anew', () {
      final w = wait()..add('a b ' * 1100);
      final start = w.thinking.value;
      w.add('c d ' * 200);
      expect(w.thinking.value, startsWith(start));
    });

    test('never cuts a character in two', () {
      for (final lead in ['', 'x']) {
        final w = wait()..add('$lead${'😀' * 2100}');
        expect(w.thinking.value.runes, everyElement(0x1F600));
      }
    });

    test('the clock set back reads 0 s', () {
      var now = DateTime(2026);
      final w = AnswerWait(() => now);
      now = now.subtract(const Duration(hours: 1));
      expect(AppText.thinkingFor(w.elapsed), 'Thinking · 0 s');
    });
  });
}
