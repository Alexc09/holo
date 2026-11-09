import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/morphing_tray.dart';

Widget _app(void Function(BuildContext) onOpen) => MaterialApp(
  theme: AppTheme.fromMode(HoloThemeId.pastel),
  home: Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: TextButton(onPressed: () => onOpen(context), child: const Text('Open')),
      ),
    ),
  ),
);

/// A step that owns its text field.
class _NameStep extends StatefulWidget {
  const _NameStep();
  @override
  State<_NameStep> createState() => _NameStepState();
}

class _NameStepState extends State<_NameStep> {
  final _c = TextEditingController(text: 'Team sync');

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      TextField(key: const Key('name'), controller: _c),
      TextButton(onPressed: () => MorphingTray.of(context).close(_c.text), child: const Text('Save')),
    ],
  );
}

TrayStep _first() => TrayStep(
  title: 'Summarize',
  builder: (context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Text('Pick a model'),
      TextButton(onPressed: () => MorphingTray.of(context).go(_second()), child: const Text('Next')),
    ],
  ),
);

TrayStep _second() => TrayStep(
  title: 'Prompt',
  builder: (context) => const SizedBox(height: 260, child: Text('Write a prompt')),
);

void main() {
  testWidgets('steps morph forward, back shows only with history, system back steps back then closes', (tester) async {
    var done = false;
    await tester.pumpWidget(_app((c) => MorphingTray.show<void>(c, step: _first()).then((_) => done = true)));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Summarize'), findsOneWidget);
    expect(find.bySemanticsLabel('Back'), findsNothing); // hidden at step 1
    final h1 = tester.getSize(find.byType(AnimatedSize)).height;

    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 100));
    // Mid-morph both steps are on screen (they overlap, not a strict sequence).
    expect(find.text('Pick a model'), findsOneWidget);
    expect(find.text('Write a prompt'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('Prompt'), findsOneWidget);
    expect(find.text('Pick a model'), findsNothing);
    expect(tester.getSize(find.byType(AnimatedSize)).height, greaterThan(h1));
    expect(find.bySemanticsLabel('Back'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Pick a model'), findsOneWidget);
    expect(done, isFalse);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(done, isTrue);
    expect(find.text('Pick a model'), findsNothing);
  });

  testWidgets('a step closes with a result; its text field survives the keyboard', (tester) async {
    String? result;
    await tester.pumpWidget(
      _app((c) async {
        result = await MorphingTray.show<String>(
          c,
          step: TrayStep(title: 'Rename', builder: (_) => const _NameStep()),
        );
      }),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('name')), 'Weekly sync');
    // Keyboard comes up: the tray sits on top of the insets.
    final before = tester.getBottomLeft(find.text('Rename')).dy;
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    expect(tester.getBottomLeft(find.text('Rename')).dy, lessThan(before));
    expect(find.text('Weekly sync'), findsOneWidget);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result, 'Weekly sync');
  });

  testWidgets('drag down on the header: short springs back, long dismisses', (tester) async {
    var done = false;
    await tester.pumpWidget(_app((c) => MorphingTray.show<void>(c, step: _first()).then((_) => done = true)));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final rest = tester.getTopLeft(find.text('Summarize')).dy;

    await tester.drag(find.text('Summarize'), const Offset(0, 30));
    await tester.pumpAndSettle();
    expect(done, isFalse);
    expect(tester.getTopLeft(find.text('Summarize')).dy, moreOrLessEquals(rest, epsilon: 0.5));

    await tester.drag(find.text('Summarize'), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(done, isTrue);
  });

  testWidgets('pulling the body down at the top drags the tray', (tester) async {
    var done = false;
    await tester.pumpWidget(_app((c) => MorphingTray.show<void>(c, step: _first()).then((_) => done = true)));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.fling(find.text('Pick a model'), const Offset(0, 200), 1500);
    await tester.pumpAndSettle();
    expect(done, isTrue);
  });

  testWidgets('a scrim tap dismisses', (tester) async {
    var done = false;
    await tester.pumpWidget(_app((c) => MorphingTray.show<void>(c, step: _first()).then((_) => done = true)));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(done, isTrue);
  });

  testWidgets('reduced motion: stepping resizes without re-dirtying AnimatedSize in layout (H6)', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view).copyWith(disableAnimations: true),
        child: _app((c) => MorphingTray.show<void>(c, step: _first())),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final h1 = tester.getSize(find.byType(AnimatedSize)).height;
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(AnimatedSize)).height, greaterThan(h1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Pick a model'), findsOneWidget);
  });

  testWidgets('a step footer stays pinned and in view while a long body scrolls (Q1 #3)', (tester) async {
    var nexted = false;
    await tester.pumpWidget(_app((c) => MorphingTray.show<void>(
          c,
          step: TrayStep(
            title: 'Summarize with',
            builder: (_) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [for (var i = 0; i < 19; i++) SizedBox(height: 64, child: Text('Model $i'))],
            ),
            footer: (_) => TextButton(onPressed: () => nexted = true, child: const Text('Next step')),
          ),
        )));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    final before = tester.getRect(find.text('Next step'));
    // The list overflows the tray; the footer is on screen without scrolling.
    expect(before.bottom, lessThanOrEqualTo(screen.height));
    expect(tester.getRect(find.text('Model 18')).top, greaterThan(before.top));

    await tester.drag(find.text('Model 5'), const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Next step')), before); // didn't move
    // The last row scrolls up to sit above the footer, not behind it.
    expect(tester.getRect(find.text('Model 18')).bottom, lessThanOrEqualTo(before.top));

    await tester.tap(find.text('Next step'));
    expect(nexted, isTrue);
  });
}
