import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_surface.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_card.dart' show ToastCard;
import 'package:holo/core/widgets/toast_host.dart';

// A spread toast stack folds itself after 5 s with no touch on it (a
// toast's normal life); folding goes on with each toast's own countdown.
// Any touch on the stack starts the 5 s again.

final _theme = AppTheme.fromMode(HoloThemeId.pastel);

Widget _app(GlassToasts c, {bool accessibleNavigation = false, Widget? home}) => ProviderScope(
      child: MaterialApp(
        theme: _theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(accessibleNavigation: accessibleNavigation),
          child: ToastHost(controller: c, child: child!),
        ),
        home: home ?? const Scaffold(body: SizedBox.expand()),
      ),
    );

Future<void> _wait(WidgetTester tester, int ms) async {
  for (var t = 0; t < ms; t += 100) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Two Undo toasts (5 s each), [before] ms into their life, then spread by a tap.
Future<GlassToasts> _spread(
  WidgetTester tester, {
  int before = 400,
  bool accessibleNavigation = false,
  Widget? home,
  VoidCallback? undoStudy,
}) async {
  final c = GlassToasts();
  await tester.pumpWidget(_app(c, accessibleNavigation: accessibleNavigation, home: home));
  c.show('Moved to Study', undo: undoStudy ?? () {});
  await tester.pump(const Duration(milliseconds: 50));
  c.show('Moved to Work', undo: () {});
  await _wait(tester, before);
  await tester.tap(find.text('Moved to Work'));
  await tester.pump();
  expect(c.expanded, isTrue);
  return c;
}

void main() {
  testWidgets('no touch for 5 s: the stack folds, then each toast goes on from where it paused', (tester) async {
    final c = await _spread(tester, before: 3500); // about 1.5 s of 5 s left
    await _wait(tester, 4800);
    expect(c.expanded, isTrue, reason: 'not yet 5 s');
    await _wait(tester, 300);
    expect(c.expanded, isFalse, reason: 'folded after 5 s with no touch');
    expect(c.toasts, hasLength(2), reason: 'folding doesn’t end them');
    await _wait(tester, 2500);
    expect(c.toasts, isEmpty, reason: 'about 1.5 s was left, not a fresh 5 s');
  });

  testWidgets('a tap on the spread stack starts the 5 s again', (tester) async {
    final c = await _spread(tester);
    await _wait(tester, 4000);
    await tester.tap(find.text('Moved to Work'));
    await tester.pump();
    await _wait(tester, 4000); // 8 s since spreading, 4 s since the tap
    expect(c.expanded, isTrue);
    await _wait(tester, 1200);
    expect(c.expanded, isFalse);
    c.hideAll();
    await tester.pumpAndSettle();
  });

  testWidgets('a scroll on the spread stack starts the 5 s again', (tester) async {
    final c = await _spread(tester);
    await _wait(tester, 4000);
    tester.binding.handlePointerEvent(PointerScrollEvent(
      position: tester.getCenter(find.text('Moved to Work')),
      scrollDelta: const Offset(0, 20),
    ));
    await tester.pump();
    await _wait(tester, 4000);
    expect(c.expanded, isTrue);
    await _wait(tester, 1200);
    expect(c.expanded, isFalse);
    c.hideAll();
    await tester.pumpAndSettle();
  });

  testWidgets('a finger held on the stack keeps it spread; 5 s after lifting it folds', (tester) async {
    final c = await _spread(tester);
    final g = await tester.startGesture(tester.getCenter(find.text('Moved to Work')));
    await _wait(tester, 7000);
    expect(c.expanded, isTrue);
    await g.up();
    await tester.pump();
    await _wait(tester, 4500);
    expect(c.expanded, isTrue);
    await _wait(tester, 700);
    expect(c.expanded, isFalse);
    c.hideAll();
    await tester.pumpAndSettle();
  });

  testWidgets('screen reader on: the spread stack stays up, as before', (tester) async {
    final c = await _spread(tester, accessibleNavigation: true);
    await _wait(tester, 12000);
    expect(c.expanded, isTrue);
    expect(c.toasts, hasLength(2));
    c.hideAll();
    await tester.pumpAndSettle();
  });

  group('the upper spread cards take their own touches (QA 1.1.8: their Undo reached the page)', () {
    // A page that counts every tap that reaches it.
    Widget page(void Function() onPageTap) => Scaffold(
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onPageTap,
            child: const SizedBox.expand(),
          ),
        );

    Finder card(String message) => find.ancestor(of: find.text(message), matching: find.byType(ToastCard));
    Finder capsule(String message) => find.descendant(of: card(message), matching: find.byType(GlassSurface)).first;
    Finder undoOf(String message) => find.descendant(of: card(message), matching: find.text('Undo'));

    testWidgets('the upper card’s Undo undoes that toast; the page gets no tap', (tester) async {
      var pageTaps = 0;
      var undone = false;
      final c = await _spread(tester, home: page(() => pageTaps++), undoStudy: () => undone = true);
      await tester.pumpAndSettle();
      expect(tester.getRect(capsule('Moved to Study')).bottom, lessThan(tester.getRect(capsule('Moved to Work')).top),
          reason: 'the older card sits above the front one');
      await tester.tap(undoOf('Moved to Study'));
      await tester.pump();
      expect(undone, isTrue);
      expect(c.toasts.map((t) => t.message), ['Moved to Work']);
      expect(pageTaps, 0);
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('a tap on the upper card’s text reaches it, not the page, and the stack stays spread', (tester) async {
      var pageTaps = 0;
      final c = await _spread(tester, home: page(() => pageTaps++));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Moved to Study'));
      await tester.pump();
      expect(c.expanded, isTrue);
      expect(pageTaps, 0);
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('the upper card swipes away', (tester) async {
      final c = await _spread(tester);
      await tester.pumpAndSettle();
      await tester.drag(find.text('Moved to Study'), const Offset(260, 0));
      await tester.pump();
      expect(c.toasts.map((t) => t.message), ['Moved to Work']);
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('a touch on the upper card starts the 5 s idle time again', (tester) async {
      final c = await _spread(tester);
      await _wait(tester, 4000);
      await tester.tap(find.text('Moved to Study'));
      await tester.pump();
      await _wait(tester, 4000);
      expect(c.expanded, isTrue);
      await _wait(tester, 1200);
      expect(c.expanded, isFalse);
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('a tap in the gap between spread cards, or far from them, folds the stack and reaches the page',
        (tester) async {
      var pageTaps = 0;
      final c = await _spread(tester, home: page(() => pageTaps++));
      await tester.pumpAndSettle();
      final upper = tester.getRect(capsule('Moved to Study'));
      final front = tester.getRect(capsule('Moved to Work'));
      await tester.tapAt(Offset(front.center.dx, (upper.bottom + front.top) / 2));
      await tester.pump();
      expect(c.expanded, isFalse);
      expect(pageTaps, 1);

      await tester.tap(find.text('Moved to Work'));
      await tester.pumpAndSettle();
      expect(c.expanded, isTrue);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      expect(c.expanded, isFalse);
      expect(pageTaps, 2);
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('folded: the page right above the stack still gets its taps', (tester) async {
      var pageTaps = 0;
      final c = GlassToasts();
      await tester.pumpWidget(_app(c, home: page(() => pageTaps++)));
      c.show('Moved to Study', undo: () {});
      await tester.pump(const Duration(milliseconds: 50));
      c.show('Moved to Work', undo: () {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final front = tester.getRect(capsule('Moved to Work'));
      // Where the older card sits once spread.
      await tester.tapAt(Offset(front.center.dx, front.top - front.height / 2 - 8));
      await tester.pump();
      expect(pageTaps, 1);
      expect(c.expanded, isFalse);
      expect(c.toasts, hasLength(2), reason: 'a tap elsewhere keeps Undo toasts');
      c.hideAll();
      await tester.pumpAndSettle();
    });
  });
}
