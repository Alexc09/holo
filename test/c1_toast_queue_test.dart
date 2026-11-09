// G1: while an Undo toast is live, a
// newer toast without Undo waits instead of covering it, and shows 200 ms after
// the last Undo leaves, oldest first. A toast the Undo itself raised
// ("Restored…") stays up 1200 ms before a waiting one replaces it. However the
// Undo leaves (time out, Undo, swipe), the waiting toasts still show; a tap
// elsewhere leaves both in place. Reduce motion only changes the animation.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/glass_toasts.dart';
import 'package:vesper/core/widgets/toast_host.dart';

final _theme = AppTheme.fromMode(HoloThemeId.pastel);

Widget _app(GlassToasts c, {bool disableAnimations = false}) => ProviderScope(
      child: MaterialApp(
        theme: _theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: disableAnimations),
          child: ToastHost(controller: c, child: child!),
        ),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );

List<String> _live(GlassToasts c) => c.toasts.map((t) => t.message).toList();
List<String> _waiting(GlassToasts c) => c.queued.map((t) => t.message).toList();

/// Shows the Undo toast and lets it finish entering.
Future<ToastHandle> _undoToast(WidgetTester tester, GlassToasts c, {VoidCallback? onUndo}) async {
  final h = c.show('Moved to Study', undo: onUndo ?? () {});
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return h;
}

Future<void> _settle(WidgetTester tester, GlassToasts c) async {
  c.hideAll();
  await tester.pumpAndSettle();
}

void main() {
  for (final reduce in [false, true]) {
    final tag = reduce ? ' (reduce motion)' : '';

    testWidgets('a toast raised under a live Undo waits, then shows 200 ms after the Undo leaves$tag', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c, disableAnimations: reduce));
      final undo = await _undoToast(tester, c);

      final later = c.show('Summary ready', onTap: () {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(_live(c), ['Moved to Study'], reason: 'the Undo stays in front, alone');
      expect(_waiting(c), ['Summary ready']);
      expect(find.text('Summary ready'), findsNothing);
      expect(later.isShowing, isFalse);

      undo.dismiss();
      await tester.pump();
      expect(_live(c), isEmpty);
      await tester.pump(GlassToasts.queueDelay - const Duration(milliseconds: 1));
      expect(_waiting(c), ['Summary ready'], reason: 'still waiting at 199 ms');
      expect(find.text('Summary ready'), findsNothing);

      await tester.pump(const Duration(milliseconds: 1));
      expect(_live(c), ['Summary ready']);
      expect(_waiting(c), isEmpty);
      expect(later.isShowing, isTrue, reason: 'the handle follows the toast once it shows');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Summary ready'), findsOneWidget);
      expect(find.text('Moved to Study'), findsNothing);
      await _settle(tester, c);
    });

    testWidgets('several waiting toasts keep their order$tag', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c, disableAnimations: reduce));
      final undo = await _undoToast(tester, c);
      c.show('Couldn’t reach OpenAI', action: ToastAction('Retry', () {}));
      c.show('Exported 3 files', action: ToastAction('Open', () {}));
      expect(_waiting(c), ['Couldn’t reach OpenAI', 'Exported 3 files']);

      undo.dismiss();
      await tester.pump(GlassToasts.queueDelay);
      // Oldest first, so the newest ends up in front; action toasts stack.
      expect(_live(c), ['Exported 3 files', 'Couldn’t reach OpenAI']);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Exported 3 files'), findsOneWidget);
      await _settle(tester, c);
    });
  }

  testWidgets('waiting passive toasts follow the usual rule: the newer replaces the older in place', (tester) async {
    final c = GlassToasts();
    await tester.pumpWidget(_app(c));
    final undo = await _undoToast(tester, c);
    c.show('Copied');
    c.show('Saved');
    undo.dismiss();
    await tester.pump(GlassToasts.queueDelay);
    expect(_live(c), ['Saved']);
    expect(_waiting(c), isEmpty);
    await _settle(tester, c);
  });

  testWidgets('the waiting toast still shows when the Undo runs out by itself', (tester) async {
    final c = GlassToasts();
    await tester.pumpWidget(_app(c));
    await _undoToast(tester, c);
    c.show('Summary ready');
    for (var i = 0; i < 200 && c.toasts.isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(_live(c), isEmpty, reason: 'the Undo timed out');
    expect(_waiting(c), ['Summary ready']);
    await tester.pump(GlassToasts.queueDelay);
    expect(_live(c), ['Summary ready']);
    await _settle(tester, c);
  });

  testWidgets('a tap elsewhere keeps the Undo and the queue; swiping the Undo away lets the waiting toast in',
      (tester) async {
    final c = GlassToasts();
    await tester.pumpWidget(_app(c));
    await _undoToast(tester, c);
    c.show('Summary ready');
    await tester.pump();

    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    expect(_live(c), ['Moved to Study']);
    expect(_waiting(c), ['Summary ready']);

    await tester.drag(find.text('Moved to Study'), const Offset(260, 0));
    await tester.pump();
    expect(_live(c), isEmpty);
    await tester.pump(GlassToasts.queueDelay);
    expect(_live(c), ['Summary ready']);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Summary ready'), findsOneWidget);
    await _settle(tester, c);
  });

  testWidgets('after Undo, its "Restored" toast is readable for 1200 ms before the waiting one replaces it',
      (tester) async {
    final c = GlassToasts();
    await tester.pumpWidget(_app(c));
    await _undoToast(tester, c, onUndo: () => c.show('Restored to Inbox'));
    c.show('Summary ready');

    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(_live(c), ['Restored to Inbox'], reason: 'nothing waits once the Undo is gone');
    await tester.pump(GlassToasts.queueDelay);
    expect(_live(c), ['Restored to Inbox'], reason: 'too young to be replaced');
    await tester.pump(GlassToasts.readableFor - GlassToasts.queueDelay - const Duration(milliseconds: 1));
    expect(_live(c), ['Restored to Inbox']);
    expect(_waiting(c), ['Summary ready']);
    await tester.pump(const Duration(milliseconds: 1));
    expect(_live(c), ['Summary ready']);
    expect(_waiting(c), isEmpty);
    await _settle(tester, c);
  });

  testWidgets('a newer Undo never waits, and the queue waits for every Undo to leave', (tester) async {
    final c = GlassToasts();
    await tester.pumpWidget(_app(c));
    final first = await _undoToast(tester, c);
    c.show('Summary ready');
    final second = c.show('Moved to Work', undo: () {});
    expect(_live(c), ['Moved to Work', 'Moved to Study']);
    expect(_waiting(c), ['Summary ready']);

    first.dismiss();
    await tester.pump(GlassToasts.queueDelay * 2);
    expect(_waiting(c), ['Summary ready'], reason: '"Moved to Work" still has its Undo');

    second.dismiss();
    await tester.pump(GlassToasts.queueDelay);
    expect(_live(c), ['Summary ready']);
    await _settle(tester, c);
  });

  testWidgets('closing a waiting toast by its handle drops only it; hideAll empties the queue', (tester) async {
    final c = GlassToasts();
    await tester.pumpWidget(_app(c));
    final undo = await _undoToast(tester, c);
    final exporting = c.show('Exporting…', kind: ToastKind.info);
    c.show('Summary ready');
    exporting.dismiss();
    expect(_waiting(c), ['Summary ready']);
    undo.dismiss();
    await tester.pump(GlassToasts.queueDelay);
    expect(_live(c), ['Summary ready']);

    await _undoToast(tester, c);
    c.show('Copied');
    c.hideAll();
    expect(_waiting(c), isEmpty);
    await tester.pump(GlassToasts.queueDelay * 2);
    expect(_live(c), isEmpty, reason: 'nothing comes back after hideAll');
    await tester.pumpAndSettle();
  });
}
