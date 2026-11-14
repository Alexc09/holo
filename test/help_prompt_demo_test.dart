// Help › Prompts demo (prompt_demo.dart): hold "+ {speakers}" for its
// preview (Hannah, Marcus), let go, tap to insert, then hold
// "+ {transcript}". Loops without errors, stops when not on screen, rests on
// its key frame under reduced motion, fits at 2.0× text, and never scrolls
// the Help page around it.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/prompt_editor.dart';
import 'package:holo/features/tutorial/demos/demo_kit.dart';
import 'package:holo/features/tutorial/demos/prompt_demo.dart';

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

/// The Summary prompt field's text (the first TextField; the Tagging card's is second).
String _prompt(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField).first).controller!.text;

/// Pumps until the loop is at [ms] (within one 50 ms step).
Future<void> _to(WidgetTester tester, double ms) async {
  while (_loop(tester).ms < ms) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

const _speakersExample = 'Hannah, Marcus';
const _transcriptLine = "Hannah: Morning! Let's start with the beta numbers.";

void main() {
  testWidgets('the loop: hold shows the preview, letting go closes it, a tap inserts, then {transcript}', (tester) async {
    _phone(tester, 384);
    await tester.pumpWidget(_app(const PromptDemo()));
    await tester.pump();
    expect(_loop(tester).running, isTrue);
    expect(_prompt(tester), PromptDemo.typed);
    expect(find.text('31 characters'), findsOneWidget);
    expect(find.byType(PlaceholderExampleBubble), findsNothing);

    await _to(tester, 2200); // held past 450 ms
    expect(find.text(_speakersExample), findsOneWidget);
    expect(find.text('{speakers}'), findsWidgets);
    expect(_prompt(tester), PromptDemo.typed, reason: 'a hold never inserts');

    await _to(tester, 3600); // let go
    expect(find.byType(PlaceholderExampleBubble), findsNothing);
    expect(_prompt(tester), PromptDemo.typed);

    await _to(tester, 4300); // tapped
    expect(_prompt(tester), '${PromptDemo.typed}{speakers}');
    expect(find.text('41 characters'), findsOneWidget);

    await _to(tester, 7000); // holding {transcript}
    expect(find.text(_transcriptLine), findsOneWidget);
    expect(find.text(_speakersExample), findsNothing);

    await _to(tester, 8700);
    expect(find.byType(PlaceholderExampleBubble), findsNothing);

    // Round again: it starts over from the typed text, twice without errors.
    for (var i = 0; i < 2 * 10400 ~/ 100; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull, reason: 'at ${_loop(tester).ms.round()} ms');
      if (_loop(tester).ms < 900) expect(_prompt(tester), PromptDemo.typed);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('active: false keeps the clock still', (tester) async {
    _phone(tester, 384);
    await tester.pumpWidget(_app(const PromptDemo(active: false)));
    await tester.pump();
    final at = _loop(tester).ms;
    await tester.pump(const Duration(seconds: 3));
    expect(_loop(tester).running, isFalse);
    expect(_loop(tester).ms, at);
    // Switching it on runs it; off again stops it where it is.
    await tester.pumpWidget(_app(const PromptDemo()));
    await tester.pump(const Duration(milliseconds: 500));
    expect(_loop(tester).running, isTrue);
    await tester.pumpWidget(_app(const PromptDemo(active: false)));
    final stopped = _loop(tester).ms;
    await tester.pump(const Duration(seconds: 2));
    expect(_loop(tester).running, isFalse);
    expect(_loop(tester).ms, stopped);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion: the still key frame, {speakers} held with its preview and the touch mark', (tester) async {
    _phone(tester, 384);
    await tester.pumpWidget(_app(const PromptDemo(), reduceMotion: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final loop = _loop(tester);
    expect(loop.running, isFalse);
    expect(loop.ms, closeTo(loop.widget.keyFrame, .5));
    expect(find.text(_speakersExample), findsOneWidget);
    expect(tester.widget<DemoFinger>(find.byType(DemoFinger)).mark, isTrue);
    await tester.pump(const Duration(seconds: 2));
    expect(loop.ms, closeTo(loop.widget.keyFrame, .5));
    await tester.pumpWidget(const SizedBox());
  });

  group('no overflow', () {
    for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
      for (final scale in [1.0, 2.0]) {
        for (final width in [320.0, 411.0]) {
          for (final dir in TextDirection.values) {
            testWidgets('${theme.name} · $scale× · $width dp · ${dir.name}', (tester) async {
              _phone(tester, width);
              await tester.pumpWidget(_app(
                const PromptDemo(),
                theme: theme,
                textScale: scale,
                dir: dir,
              ));
              await tester.pump();
              for (var s = 0; s < 10400 ~/ 200 + 1; s++) {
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
              SizedBox(width: 344, child: PromptDemo()),
              SizedBox(height: 900, child: Text('Help text below the demo')),
            ],
          ),
        ),
      ),
    ));
    await tester.pump();
    page.jumpTo(420);
    await tester.pump();
    for (var t = 0; t < 2 * 10400 ~/ 100; t++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(page.offset, 420, reason: 'page moved at ${t * 100} ms');
    }
    await tester.pumpWidget(const SizedBox());
  });
}
