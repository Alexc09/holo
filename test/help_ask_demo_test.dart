// Help › Ask across recordings demo (ask_demo.dart): search with an empty
// box and its Ask holo card, Tag ▾ → budget in search (the card follows the
// filter), the question typed and its Ask holo row "Across recordings tagged
// #budget, with sources" with budget picked, one tap: the Ask page answers
// at once (no Send) under the pinned read line, New question back to the
// clean page with Past questions (3), then Past questions: hold one, tap
// another, "2 selected", Delete and "Deleted 2 questions" with Undo.
// Loops without errors, stops when not on screen, rests on its key frame
// under reduced motion, fits at 2.0× text in both directions and themes,
// and never scrolls the Help page around it.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/full_screen_overlay.dart' show HoloPressable;
import 'package:holo/features/chat/widgets/chat_bubbles.dart';
import 'package:holo/features/tutorial/demos/ask_demo.dart';
import 'package:holo/features/tutorial/demos/demo_kit.dart';
import 'package:holo/features/transcription/widgets/transcript_states.dart' show HoloTextButton;

const _period = 16500;

Widget _app(
  Widget child, {
  HoloThemeId theme = HoloThemeId.light,
  double textScale = 1,
  TextDirection dir = TextDirection.ltr,
  bool reduceMotion = false,
}) =>
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.fromMode(theme),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale), disableAnimations: reduceMotion),
            child: Directionality(
              textDirection: dir,
              child: Scaffold(body: Align(alignment: Alignment.topCenter, child: SizedBox(width: 344, child: child))),
            ),
          ),
        ),
      ),
    );

void _phone(WidgetTester tester, double width) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, 800 * 2);
  addTearDown(tester.view.reset);
}

DemoLoopState _loop(WidgetTester tester) => tester.state<DemoLoopState>(find.byType(DemoLoop));

/// Pumps until the loop is at [ms] (within one 50 ms step).
Future<void> _to(WidgetTester tester, double ms) async {
  while (_loop(tester).ms < ms) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The pinned bar's two lines as one: "Read … · Follow-ups use …"
/// (without the chevron and the no-break spaces).
String _readLine(WidgetTester tester) {
  String plain(String key) =>
      tester.widget<Text>(find.byKey(ValueKey(key))).textSpan!.toPlainText().replaceAll('\uFFFC', '').replaceAll('\u00A0', ' ').trim();
  return '${plain('ask-read-line')} · ${plain('ask-read-follow')}';
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('the loop: search’s Tag filter carries to Ask holo, sent at once, New question, select and delete', (tester) async {
    _phone(tester, 384);
    await tester.pumpWidget(_app(const AskDemo()));
    await tester.pump();
    expect(_loop(tester).running, isTrue);
    // Search with an empty box: the card above Your questions and recent searches.
    expect(find.text('Search titles, tags and transcripts'), findsOneWidget);
    expect(find.text('Ask holo'), findsOneWidget);
    expect(find.text('Across all recordings, with sources'), findsOneWidget);
    expect(find.text('Your questions across recordings'), findsOneWidget);
    expect(find.text('3 questions'), findsOneWidget);
    expect(find.text('RECENT SEARCHES'), findsOneWidget);
    expect(tester.getRect(find.text('Ask holo')).bottom, lessThan(tester.getRect(find.text('Your questions across recordings')).top));

    await _to(tester, 2500); // search's Tag list is up
    expect(find.text('Any tag'), findsOneWidget);
    expect(find.text('3 recordings'), findsOneWidget);
    expect(find.text('Ask across recordings'), findsNothing, reason: 'still in search');

    await _to(tester, 3300); // budget picked: the card follows the filter
    expect(find.text('Any tag'), findsNothing);
    expect(find.text('Across recordings tagged #budget, with sources'), findsOneWidget);
    expect(find.text('Across all recordings, with sources'), findsNothing);
    expect(find.text('budget'), findsOneWidget, reason: 'the Tag chip shows the picked tag');
    expect(find.text('Clear', skipOffstage: false), findsOneWidget, reason: 'Clear joins the chips (past the edge here)');
    expect(find.text('3 recordings'), findsOneWidget);
    for (final title in ['Budget review', 'Q4 planning', 'Vendor call']) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('Your questions across recordings'), findsNothing);

    await _to(tester, 4200); // typing: each keystroke searches again
    expect(find.text('Searching…'), findsOneWidget);
    expect(find.text('Ask holo: '), findsOneWidget);

    await _to(tester, 5200); // typed: the Ask row asks in #budget
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, AskDemo.question);
    expect(find.text('Ask holo: '), findsOneWidget);
    expect(find.text('“${AskDemo.question}'), findsOneWidget);
    expect(find.text('Across recordings tagged #budget, with sources'), findsOneWidget);
    expect(
      tester.widgetList<HoloPressable>(find.byType(HoloPressable)).where((p) => p.selected == true).map((p) => p.semanticLabel),
      ['Look in: budget'],
      reason: 'the scope chips under the row have budget picked',
    );
    for (final chip in ['All', 'Last 7 days', 'Last 30 days']) {
      expect(find.text(chip), findsOneWidget);
    }
    expect(find.text('Just “Budget review'), findsOneWidget);
    expect(find.text('No matches for “${AskDemo.question}”'), findsOneWidget);

    await _to(tester, 6000); // one tap: the Ask page, already asking (no Send)
    expect(find.text('Ask holo: '), findsNothing);
    expect(find.byType(UserBubble), findsOneWidget);
    expect(find.text('Searches 3 recordings tagged #budget'), findsOneWidget, reason: 'what it searches, before the read line');
    expect(find.text('Ask a follow-up'), findsOneWidget);
    expect(find.text('Tag'), findsNothing, reason: 'no chips in a conversation');

    await _to(tester, 6300); // the three chosen: the read line
    expect(_readLine(tester), 'Read all 3 recordings tagged #budget · Follow-ups use these 3');
    expect(find.text('New question'), findsOneWidget);

    await _to(tester, 8000); // answered
    expect(find.text('Budget review · 12:40 · Jake'), findsOneWidget);
    expect(find.text('Q4 planning · 21:05 · Megan'), findsOneWidget);

    await _to(tester, 9900); // New question: the clean page
    expect(find.text('Past questions (3)'), findsOneWidget);
    expect(find.text('Searches 3 recordings tagged #budget'), findsOneWidget);
    expect(find.text('Ask across budget'), findsOneWidget, reason: 'the composer hint');
    expect(find.byType(UserBubble), findsNothing);

    await _to(tester, 10800); // Past questions
    expect(find.text('Past questions'), findsOneWidget);
    expect(find.textContaining('4 questions · '), findsOneWidget);
    for (final q in [AskDemo.question, 'Who is joining the design team?', 'What did clients ask for this month?']) {
      expect(find.text(q), findsOneWidget);
    }
    expect(find.textContaining('selected'), findsNothing);

    await _to(tester, 11900); // held: selecting
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    expect(find.text('Past questions'), findsNothing, reason: 'the select bar replaces the title');

    await _to(tester, 12600); // a second tapped
    expect(find.text('2 selected'), findsOneWidget);

    await _to(tester, 13600); // deleted: the toast
    expect(find.text('Deleted 2 questions'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    expect(find.text('Past questions'), findsOneWidget);
    expect(find.textContaining('1 question · '), findsOneWidget);
    expect(find.text(AskDemo.question), findsOneWidget);
    expect(find.text('Who is joining the design team?'), findsNothing);
    expect(find.text('What did clients ask for this month?'), findsNothing);

    // Twice round from here without errors; each round starts on search.
    var sawStart = false;
    for (var i = 0; i < 2 * _period ~/ 100; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull, reason: 'at ${_loop(tester).ms.round()} ms');
      if (_loop(tester).ms < 800) {
        expect(find.text('Ask holo'), findsOneWidget);
        expect(find.text('Across all recordings, with sources'), findsOneWidget);
        expect(find.text('Deleted 2 questions'), findsNothing);
        sawStart = true;
      }
    }
    expect(sawStart, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('active: false keeps the clock still', (tester) async {
    _phone(tester, 384);
    await tester.pumpWidget(_app(const AskDemo(active: false)));
    await tester.pump();
    final at = _loop(tester).ms;
    await tester.pump(const Duration(seconds: 3));
    expect(_loop(tester).running, isFalse);
    expect(_loop(tester).ms, at);
    await tester.pumpWidget(_app(const AskDemo()));
    await tester.pump(const Duration(milliseconds: 500));
    expect(_loop(tester).running, isTrue);
    await tester.pumpWidget(_app(const AskDemo(active: false)));
    final stopped = _loop(tester).ms;
    await tester.pump(const Duration(seconds: 2));
    expect(_loop(tester).running, isFalse);
    expect(_loop(tester).ms, stopped);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion: the still key frame, search narrowed to #budget, the finger mark on Ask holo: “…”', (tester) async {
    _phone(tester, 384);
    await tester.pumpWidget(_app(const AskDemo(), reduceMotion: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final loop = _loop(tester);
    expect(loop.running, isFalse);
    expect(loop.ms, closeTo(loop.widget.keyFrame, .5));
    expect(find.text('Ask holo: '), findsOneWidget);
    expect(find.text('Across recordings tagged #budget, with sources'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, AskDemo.question);
    final marks = tester.widgetList<DemoFinger>(find.byType(DemoFinger)).where((f) => f.mark);
    expect(marks, isNotEmpty);
    final row = tester.getRect(find.ancestor(of: find.text('Ask holo: '), matching: find.byType(HoloPressable)).first);
    expect(row.contains(tester.getCenter(find.byType(DemoFinger))), isTrue, reason: 'the mark is on the Ask row');
    await tester.pump(const Duration(seconds: 2));
    expect(loop.ms, closeTo(loop.widget.keyFrame, .5));
    await tester.pumpWidget(const SizedBox());
  });

  group('the finger lands on Tag, Ask holo: “…”, New question, Past questions, both rows and Delete', () {
    Rect pressable(WidgetTester tester, Finder of) => tester.getRect(find.ancestor(of: of, matching: find.byType(HoloPressable)).first);
    Rect keyed(WidgetTester tester, String key) => tester.getRect(find.byKey(ValueKey(key)));
    final targets = <(double, String, Rect Function(WidgetTester))>[
      (1960, 'Tag', (t) => pressable(t, find.text('Tag'))),
      (5560, 'Ask holo: “…”', (t) => pressable(t, find.text('Ask holo: '))),
      (9360, 'New question', (t) => t.getRect(find.ancestor(of: find.text('New question'), matching: find.byType(HoloTextButton)))),
      (10360, 'Past questions (3)', (t) => keyed(t, 'ask-past-entry')),
      (11300, 'the held row', (t) => keyed(t, 'ask-past-row-1')),
      (12260, 'the tapped row', (t) => keyed(t, 'ask-past-row-2')),
      (13060, 'Delete', (t) => keyed(t, 'ask-delete')),
    ];
    for (final scale in [1.0, 2.0]) {
      for (final width in [320.0, 411.0]) {
        for (final dir in TextDirection.values) {
          testWidgets('$scale× · $width dp · ${dir.name}', (tester) async {
            _phone(tester, width);
            await tester.pumpWidget(_app(const AskDemo(), textScale: scale, dir: dir));
            await tester.pump();
            final finger = find.byType(DemoFinger);
            for (final (ms, name, rect) in targets) {
              await _to(tester, ms);
              await tester.pump();
              final r = rect(tester);
              expect(r.contains(tester.getCenter(finger)), isTrue, reason: '$name at $ms: finger ${tester.getCenter(finger)}, target $r');
              if (name == 'New question') {
                final line = tester.getRect(find.byKey(const ValueKey('ask-read-line')));
                expect(tester.getRect(find.byKey(const ValueKey('ask-read-follow'))).top, greaterThan(line.bottom - 1),
                    reason: 'Follow-ups is the second line');
              }
            }
            await tester.pumpWidget(const SizedBox());
          });
        }
      }
    }
  });

  group('no overflow', () {
    for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
      for (final scale in [1.0, 2.0]) {
        for (final width in [320.0, 411.0]) {
          for (final dir in TextDirection.values) {
            testWidgets('${theme.name} · $scale× · $width dp · ${dir.name}', (tester) async {
              _phone(tester, width);
              await tester.pumpWidget(_app(const AskDemo(), theme: theme, textScale: scale, dir: dir));
              await tester.pump();
              for (var s = 0; s < _period ~/ 200 + 1; s++) {
                await tester.pump(const Duration(milliseconds: 200));
                expect(tester.takeException(), isNull, reason: 'at ${_loop(tester).ms.round()} ms');
              }
              await tester.pumpWidget(const SizedBox());
            });
          }
        }
      }
    }
  });

  testWidgets('the Help page stays where the reader scrolled it across a whole loop', (tester) async {
    tester.view.physicalSize = const Size(384 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final page = ScrollController();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: ListView(
            controller: page,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            children: const [
              SizedBox(height: 600, child: Text('Help text above the demo')),
              SizedBox(width: 344, child: AskDemo()),
              SizedBox(height: 900, child: Text('Help text below the demo')),
            ],
          ),
        ),
      ),
    ));
    await tester.pump();
    page.jumpTo(420);
    await tester.pump();
    for (var t = 0; t < 2 * _period ~/ 100; t++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(page.offset, 420, reason: 'page moved at ${t * 100} ms');
    }
    await tester.pumpWidget(const SizedBox());
  });
}
