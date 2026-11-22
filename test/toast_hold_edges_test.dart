// Two edges found while fuzzing the toast host for QA 1.1.8 bug 3:
// - a toast leaving while a finger rests on another toast told the host "let
//   go" from inside the build (setState during build), which also cut the
//   leaving card's exit short, and released the other toast's hold;
// - a finger lifted after its toast had already gone read the gone card's
//   size (a crash in the pointer handler).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_card.dart';
import 'package:holo/core/widgets/toast_host.dart';

final _theme = AppTheme.fromMode(HoloThemeId.pastel);

Widget _app(GlassToasts c) => ProviderScope(
      child: MaterialApp(
        theme: _theme,
        builder: (context, child) => ToastHost(controller: c, child: child!),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );

Future<ToastHandle> _showUndo(WidgetTester tester, GlassToasts c, String message) async {
  final h = c.show(message, sub: '2 clips · 18 s of 30 s', undo: () {});
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return h;
}

void main() {
  testWidgets('a toast leaves while a finger rests on another: it still leaves, the held one stays', (tester) async {
    final c = GlassToasts();
    await tester.pumpWidget(_app(c));
    final nicole = await _showUndo(tester, c, 'Clip saved to Nicole');
    await _showUndo(tester, c, 'Clip saved to Laura');

    final finger = await tester.startGesture(tester.getCenter(find.text('Clip saved to Laura')));
    await tester.pump();
    nicole.dismiss();
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'no setState during build');

    // Nicole's card finishes its exit; Laura's stays held well past its 5 s.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 8));
    expect(c.toasts.map((t) => t.message), ['Clip saved to Laura']);
    expect(find.byType(ToastCard), findsOneWidget, reason: 'the leaving card is gone');

    await finger.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(c.toasts, isEmpty, reason: 'let go, Laura’s toast times out');
    await tester.pumpAndSettle();
  });

  testWidgets('a finger lifted after its toast is gone: nothing breaks', (tester) async {
    final c = GlassToasts();
    await tester.pumpWidget(_app(c));
    await _showUndo(tester, c, 'Clip saved to Nicole');

    // Start dragging the toast sideways, but not far enough to throw it.
    final finger = await tester.startGesture(tester.getCenter(find.text('Clip saved to Nicole')));
    await finger.moveBy(const Offset(20, 0));
    await tester.pump();

    // The toast goes (e.g. a new screen clears toasts) and its card leaves.
    c.hideAll();
    await tester.pumpAndSettle();
    expect(find.byType(ToastCard), findsNothing);

    await finger.up();
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'the gone card ignores the lift');
    expect(c.toasts, isEmpty);
  });
}
