// QA 1.1.8 bug 3: a "Clip saved to Nicole" toast stayed on screen for 16+
// minutes with an empty Undo ring, and its Undo still worked.
//
// The toast's timer (and its Undo ring) is one AnimationController running
// 1 → 0. Flutter sets its value to 0 in the frame whose time lands exactly on
// the end, but only reports "dismissed" (which closes the toast) one frame
// later. A pause in between (a finger on a toast, the stack spread) stopped it
// at 0 without "dismissed", and the card never restarted a timer at 0, so the
// toast stayed forever. On a phone with an even 60 Hz clock every toast time
// (3.2, 4, 5, 6 s) ends exactly on a frame; fake time here does the same.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_host.dart';

final _theme = AppTheme.fromMode(HoloThemeId.pastel);

Widget _app(GlassToasts c) => ProviderScope(
      child: MaterialApp(
        theme: _theme,
        builder: (context, child) => ToastHost(controller: c, child: child!),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );

final _undoTime = toastDurationFor(ToastKind.success, hasUndo: true);
const _frame = Duration(milliseconds: 16);

/// Shows an Undo toast and pumps until its timer's clock has started (the
/// card starts it after its first frame; the clock starts on the next tick).
Future<void> _showUndo(WidgetTester tester, GlassToasts c, String message, {VoidCallback? onUndo}) async {
  c.show(message, sub: '2 clips · 18 s of 30 s', undo: onUndo ?? () {});
  await tester.pump();
  await tester.pump();
}

/// Ten minutes in one-second frames: far past any toast's time.
Future<void> _waitMinutes(WidgetTester tester) async {
  for (var i = 0; i < 600; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  testWidgets('a finger on an Undo toast in the frame its time runs out: the toast still leaves', (tester) async {
    final c = GlassToasts();
    var undone = false;
    await tester.pumpWidget(_app(c));
    await _showUndo(tester, c, 'Clip saved to Nicole', onUndo: () => undone = true);

    // The frame that lands exactly on the end: the ring is empty, but the
    // timer hasn't reported its end yet.
    await tester.pump(_undoTime);
    expect(c.toasts, hasLength(1));

    // A tap on the toast before the next frame pauses it.
    await tester.tap(find.text('Clip saved to Nicole'));
    await _waitMinutes(tester);

    expect(c.toasts.map((t) => t.message), isEmpty, reason: 'every toast leaves after its time, even one paused at its very end');
    expect(undone, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('Clip saved to Nicole'), findsNothing);
    expect(find.text('Undo'), findsNothing, reason: 'no Undo is offered long after the clip was saved');
  });

  testWidgets('a pause that lands in the frame an Undo toast runs out: the toast still leaves', (tester) async {
    final c = GlassToasts();
    await tester.pumpWidget(_app(c));
    await _showUndo(tester, c, 'Clip saved to Nicole');
    await tester.pump(const Duration(seconds: 1));
    await _showUndo(tester, c, 'Clip saved to Laura');

    // One frame before Nicole's time ends, a finger lands on Laura's toast
    // (in front): every timer pauses at the next build, which comes right
    // after the tick that empties Nicole's ring.
    await tester.pump(_undoTime - const Duration(seconds: 1) - _frame);
    expect(c.toasts.map((t) => t.message), ['Clip saved to Laura', 'Clip saved to Nicole']);
    final finger = await tester.startGesture(tester.getCenter(find.text('Clip saved to Laura')));
    await tester.pump(_frame);
    await tester.pump(const Duration(seconds: 2));
    await finger.cancel();

    await _waitMinutes(tester);
    expect(c.toasts.map((t) => t.message), isEmpty, reason: 'Laura’s toast leaves after its time, and so does Nicole’s');
    await tester.pumpAndSettle();
    expect(find.text('Clip saved to Nicole'), findsNothing);
  });
}
