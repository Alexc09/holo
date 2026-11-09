import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderClipPath;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/confirm_dialog.dart';
import 'package:vesper/core/widgets/glass_toasts.dart';
import 'package:vesper/core/widgets/toast_host.dart';
import 'package:vesper/features/home/widgets/holo_context_sheet.dart';
import 'package:vesper/features/settings/widgets/holo_dialog.dart';

// Q2 #13: a sheet or dialog and its scrim finish closing together; a confirm
// hands over to what it triggers as the dialog is all but gone.
// Q2 #14: a toast grows out of the Record pill's top edge without covering it.

final _theme = AppTheme.fromMode(HoloThemeId.pastel);

Widget _app(Widget home, {GlassToasts? toasts}) => ProviderScope(
      child: MaterialApp(
        theme: _theme,
        builder: toasts == null ? null : (context, child) => ToastHost(controller: toasts, child: child!),
        home: home,
      ),
    );

Widget _opener(void Function(BuildContext) open) => Builder(
      builder: (context) => Scaffold(
        body: Center(child: TextButton(onPressed: () => open(context), child: const Text('Open'))),
      ),
    );

/// The scrim's current alpha (0–1) of the top-most animated barrier.
double _scrimAlpha(WidgetTester tester) {
  final barriers = tester.widgetList<AnimatedModalBarrier>(find.byType(AnimatedModalBarrier));
  return barriers.isEmpty ? 0 : (barriers.last.color.value?.a ?? 0);
}

void main() {
  testWidgets('the ⋮ sheet and its scrim finish closing together', (tester) async {
    await tester.pumpWidget(_app(_opener((c) => showHoloContextSheet(
          c,
          title: 'Recordings',
          items: [ContextSheetItem(label: 'New folder', onTap: () {})],
        ))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final full = _scrimAlpha(tester);
    expect(full, greaterThan(0));

    Navigator.of(tester.element(find.text('New folder'))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70)); // a third of the 200 ms exit
    // The sheet is ~gone by now (ease-out exit); the scrim must be too, not
    // still at ~90 % as with the stock barrier curve.
    expect(_scrimAlpha(tester), lessThan(full * 0.2));
    await tester.pumpAndSettle();
    expect(find.text('New folder'), findsNothing);
  });

  testWidgets('a confirm dialog answers once it has faded, with its scrim', (tester) async {
    bool? answer;
    await tester.pumpWidget(_app(_opener((c) async {
      answer = await showConfirmDialog(c, title: 'Discard this recording?', confirmLabel: 'Discard', destructive: true);
    })));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final full = _scrimAlpha(tester);

    await tester.tap(find.text('Discard'));
    await tester.pump();
    expect(answer, isNull); // not under a fully visible dialog
    await tester.pump(const Duration(milliseconds: 16));
    expect(answer, isNull);
    await tester.pump(const Duration(milliseconds: 50));
    expect(answer, isTrue); // ~45 ms in: the dialog is at ≤ 10 %
    expect(_scrimAlpha(tester), lessThan(full * 0.2));
    await tester.pumpAndSettle();
  });

  testWidgets('a settings dialog (showHoloDialog) and its scrim finish closing together', (tester) async {
    await tester.pumpWidget(_app(_opener((c) => showHoloDialog<void>(
          c,
          builder: (ctx) => TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close')),
        ))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final full = _scrimAlpha(tester);
    expect(full, greaterThan(0));

    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 55)); // a third of the 160 ms exit
    expect(_scrimAlpha(tester), lessThan(full * 0.2));
    await tester.pumpAndSettle();
    expect(find.text('Close'), findsNothing);
  });

  testWidgets('a toast grows from above the Record pill and never covers it', (tester) async {
    final toasts = GlassToasts();
    const pillKey = Key('pill');
    await tester.pumpWidget(_app(
      const Scaffold(
        body: Align(
          alignment: Alignment(0, 0.85),
          child: ToastAnchor(
            origin: true,
            child: SizedBox(key: pillKey, width: 140, height: 56, child: Center(child: Text('Record'))),
          ),
        ),
      ),
      toasts: toasts,
    ));
    final pill = tester.getRect(find.byKey(pillKey));

    toasts.show('Recording discarded', kind: ToastKind.delete, duration: const Duration(seconds: 30));
    var sawGrow = false;
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final clips = find.descendant(
        of: find.ancestor(of: find.text('Recording discarded'), matching: find.byType(ClipPath)),
        matching: find.text('Recording discarded'),
      );
      if (clips.evaluate().isEmpty) continue;
      final ro = tester.renderObject<RenderClipPath>(
        find.ancestor(of: find.text('Recording discarded'), matching: find.byType(ClipPath)).first,
      );
      if (!ro.hasSize) continue;
      sawGrow = true;
      final local = ro.clipper!.getClip(ro.size).getBounds();
      final global = MatrixUtils.transformRect(ro.getTransformTo(null), local);
      expect(global.bottom, lessThanOrEqualTo(pill.top + 0.5), reason: 'frame $i: $global over pill $pill');
    }
    expect(sawGrow, isTrue);
    toasts.hideAll();
    await tester.pumpAndSettle();
  });
}
