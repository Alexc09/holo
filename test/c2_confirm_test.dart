import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/confirm_dialog.dart';
import 'package:vesper/core/widgets/full_screen_overlay.dart' show HoloPanelSurface, HoloPressable;
import 'package:vesper/core/widgets/holo_icon.dart';
import 'package:vesper/core/widgets/morphing_tray.dart';

Future<void Function()> _setUp(
  WidgetTester tester, {
  required bool destructive,
  required void Function(bool) onResult,
}) async {
  late BuildContext ctx;
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.light),
      home: Builder(
        builder: (c) {
          ctx = c;
          return const Scaffold(body: SizedBox.expand());
        },
      ),
    ),
  );
  return () => showConfirmDialog(
    ctx,
    title: destructive ? 'Delete this recording?' : 'Reset the prompt?',
    message: 'Long message that explains exactly what will happen to the recording and its transcript.',
    confirmLabel: destructive ? 'Delete' : 'Reset',
    destructive: destructive,
  ).then(onResult);
}

bool _focusedHas(String text) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  return find
      .descendant(of: find.byElementPredicate((e) => e == focused), matching: find.text(text))
      .evaluate()
      .isNotEmpty;
}

void main() {
  testWidgets('destructive: Cancel has focus; Cancel resolves false', (tester) async {
    bool? r;
    final open = await _setUp(tester, destructive: true, onResult: (v) => r = v);
    open();
    await tester.pumpAndSettle();
    expect(_focusedHas('Cancel'), isTrue);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(r, isFalse);
  });

  testWidgets('non-destructive: the confirm button has focus and resolves true', (tester) async {
    bool? r;
    final open = await _setUp(tester, destructive: false, onResult: (v) => r = v);
    open();
    await tester.pumpAndSettle();
    expect(_focusedHas('Reset'), isTrue);
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(r, isTrue);
  });

  testWidgets('Back and a scrim tap both resolve false', (tester) async {
    final results = <bool>[];
    final open = await _setUp(tester, destructive: true, onResult: results.add);
    open();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    open();
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(results, [false, false]);
  });

  testWidgets('narrow phone + large text: buttons wrap instead of overflowing', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    bool? r;
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.loom),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Builder(
          builder: (c) {
            ctx = c;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );
    showConfirmDialog(
      ctx,
      title: 'Delete “Quarterly planning with the whole design team”?',
      message: 'It will be deleted for good.',
      confirmLabel: 'Delete forever',
      cancelLabel: 'Keep it',
      destructive: true,
    ).then((v) => r = v);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Delete forever'));
    await tester.pumpAndSettle();
    expect(r, isTrue);
  });

  testWidgets('actions hug their labels and sit in one right-aligned row (.dialog-actions)', (tester) async {
    final open = await _setUp(tester, destructive: true, onResult: (_) {});
    open();
    await tester.pumpAndSettle();
    Rect button(String label) =>
        tester.getRect(find.ancestor(of: find.text(label), matching: find.byType(HoloPressable)).first);
    final cancel = button('Cancel');
    final delete = button('Delete');
    final panel = tester.getRect(find.byType(HoloPanelSurface));
    expect(panel.width, 340);
    expect(cancel.top, delete.top); // one row
    expect(cancel.height, 48);
    expect(delete.width, lessThan(140)); // not stretched to the row
    expect(cancel.right, lessThanOrEqualTo(delete.left - 8 + 0.5)); // gap 8, Cancel first
    expect(delete.right, moreOrLessEquals(panel.right - 24, epsilon: 0.5)); // right-aligned in the 24 padding
  });

  group('choice dialog (folder delete)', () {
    Future<Future<_FolderDelete?>> open(WidgetTester tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Builder(
            builder: (c) {
              ctx = c;
              return const Scaffold(body: SizedBox.expand());
            },
          ),
        ),
      );
      final f = showChoiceDialog<_FolderDelete>(
        ctx,
        icon: HoloIcons.folder,
        title: 'Delete “Work”?',
        message: 'This folder has 8 recordings. What should happen to them?',
        choices: const [
          DialogChoice(label: 'Move recordings to Default', value: _FolderDelete.move),
          DialogChoice(label: 'Delete folder and recordings', value: _FolderDelete.all, style: DialogButtonStyle.danger),
        ],
      );
      await tester.pumpAndSettle();
      return f;
    }

    Rect button(WidgetTester tester, String label) =>
        tester.getRect(find.ancestor(of: find.text(label), matching: find.byType(HoloPressable)).first);

    testWidgets('stacked full width in order; the tonal choice has focus (.is-stacked)', (tester) async {
      await open(tester);
      final panel = tester.getRect(find.byType(HoloPanelSurface));
      final move = button(tester, 'Move recordings to Default');
      final all = button(tester, 'Delete folder and recordings');
      final cancel = button(tester, 'Cancel');
      for (final b in [move, all, cancel]) {
        expect(b.left, moreOrLessEquals(panel.left + 24, epsilon: .5));
        expect(b.width, moreOrLessEquals(panel.width - 48, epsilon: .5));
        expect(b.height, 48);
      }
      expect(all.top, moreOrLessEquals(move.bottom + 8, epsilon: .5));
      expect(cancel.top, moreOrLessEquals(all.bottom + 8, epsilon: .5));
      expect(_focusedHas('Move recordings to Default'), isTrue);
    });

    testWidgets('returns the picked value; Cancel and Back return null', (tester) async {
      var f = await open(tester);
      await tester.tap(find.text('Delete folder and recordings'));
      await tester.pumpAndSettle();
      expect(await f, _FolderDelete.all);

      f = await open(tester);
      await tester.tap(find.text('Move recordings to Default'));
      await tester.pumpAndSettle();
      expect(await f, _FolderDelete.move);

      f = await open(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await f, isNull);

      f = await open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(await f, isNull);
    });

    testWidgets('TalkBack: an alert dialog named by its title, every action a button', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      expect(find.bySemanticsLabel('Delete “Work”?'), findsWidgets);
      for (final l in ['Move recordings to Default', 'Delete folder and recordings', 'Cancel']) {
        expect(tester.getSemantics(find.text(l)), isNotNull);
      }
      handle.dispose();
    });
  });

  group('confirm tray (delete recordings)', () {
    test('copy handles a count and names a single recording, with no undo', () {
      expect(deleteRecordingsTitle(1), 'Delete 1 recording?');
      expect(deleteRecordingsTitle(3), 'Delete 3 recordings?');
      expect(deleteRecordingsMessage(1, recordingTitle: 'Pricing page review'),
          'The audio, transcript, summary and chat of “Pricing page review” are removed from this phone. This can’t be undone.');
      expect(deleteRecordingsMessage(3, recordingTitle: 'x'),
          'The audio, transcript, summary and chat are removed from this phone. This can’t be undone.');
    });

    Future<BuildContext> host(WidgetTester tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Builder(
            builder: (c) {
              ctx = c;
              return const Scaffold(body: SizedBox.expand());
            },
          ),
        ),
      );
      return ctx;
    }

    testWidgets('a floating tray: title, ✕, Cancel (focused) and Delete side by side; Delete → true', (tester) async {
      final ctx = await host(tester);
      final f = showConfirmTray(ctx, title: deleteRecordingsTitle(1), message: deleteRecordingsMessage(1, recordingTitle: 'Team sync'));
      await tester.pumpAndSettle();
      expect(find.text('Delete 1 recording?'), findsOneWidget);
      expect(find.bySemanticsLabel('Close'), findsOneWidget);
      final cancel = tester.getRect(find.ancestor(of: find.text('Cancel'), matching: find.byType(HoloPressable)).first);
      final del = tester.getRect(find.ancestor(of: find.text('Delete'), matching: find.byType(HoloPressable)).first);
      expect(cancel.top, del.top);
      expect(cancel.width, moreOrLessEquals(del.width, epsilon: .5)); // flex 1 1 0
      expect(del.left, moreOrLessEquals(cancel.right + 8, epsilon: .5));
      expect(_focusedHas('Cancel'), isTrue);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(await f, isTrue);
    });

    testWidgets('Cancel, ✕ and Back give false', (tester) async {
      final ctx = await host(tester);
      for (final close in <Future<void> Function()>[
        () => tester.tap(find.text('Cancel')),
        () => tester.tap(find.bySemanticsLabel('Close')),
        () async => tester.binding.handlePopRoute(),
      ]) {
        final f = showConfirmTray(ctx, title: deleteRecordingsTitle(3), message: deleteRecordingsMessage(3));
        await tester.pumpAndSettle();
        await close();
        await tester.pumpAndSettle();
        expect(await f, isFalse);
      }
    });

    testWidgets('as a step inside another tray: Cancel steps back, Delete closes and runs onConfirm', (tester) async {
      final ctx = await host(tester);
      var deleted = false;
      TrayStep menu() => TrayStep(
        title: 'Recording',
        builder: (c) => TextButton(
          onPressed: () => MorphingTray.of(c).go(
            confirmTrayStep(
              title: 'Delete this recording?',
              message: deleteRecordingsMessage(1, recordingTitle: 'Team sync'),
              cancelLabel: 'Keep it',
              iconInCircle: true,
              onConfirm: () => deleted = true,
            ),
          ),
          child: const Text('Delete recording'),
        ),
      );
      final f = MorphingTray.show<void>(ctx, step: menu());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete recording'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      expect(find.text('Delete recording'), findsOneWidget); // back on the menu step
      await tester.tap(find.text('Delete recording'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(deleted, isTrue);
      await f;
      expect(find.text('Delete this recording?'), findsNothing);
    });
  });

  testWidgets('centred in the full viewport (.dialog inset 0, margin auto), clear of the bars and the keyboard', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 52, bottom: 24);
    addTearDown(tester.view.reset);
    final open = await _setUp(tester, destructive: true, onResult: (_) {});
    open();
    await tester.pumpAndSettle();
    final r = tester.getRect(find.byType(HoloPanelSurface));
    expect(r.center.dy, moreOrLessEquals(915 / 2, epsilon: .5)); // not 14 px lower (safe-area centre)
    expect(r.center.dx, moreOrLessEquals(412 / 2, epsilon: .5));

    // A keyboard pushes it up just enough to clear it.
    tester.view.viewInsets = const FakeViewPadding(bottom: 500);
    await tester.pumpAndSettle();
    final k = tester.getRect(find.byType(HoloPanelSurface));
    expect(k.bottom, lessThanOrEqualTo(915 - 500 + .5));
    expect(k.top, greaterThanOrEqualTo(52 - .5));
    expect(tester.takeException(), isNull);
  });
}

enum _FolderDelete { move, all }
