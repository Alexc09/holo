import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/full_screen_overlay.dart';
import 'package:vesper/core/widgets/glass_toasts.dart';
import 'package:vesper/core/widgets/morphing_tray.dart';
import 'package:vesper/core/widgets/spring_sheet.dart';
import 'package:vesper/core/widgets/toast_host.dart';

// Q1 #19: toasts float over content, but must never leave the last row stuck
// under them, and over an open sheet they sit
// above its top edge.

final _theme = AppTheme.fromMode(HoloThemeId.pastel);

Widget _app(GlassToasts c, Widget home) => ProviderScope(
      child: MaterialApp(
        theme: _theme,
        builder: (context, child) => ToastHost(controller: c, child: child!),
        home: home,
      ),
    );

Widget _list(ScrollController scroll, {int rows = 30}) => Scaffold(
      body: ListView(
        controller: scroll,
        children: [
          for (var i = 0; i < rows; i++) SizedBox(height: 60, child: Text('Row $i')),
          const ToastRoom(),
        ],
      ),
    );

/// The capsule's rect (its AnimatedSize wraps the content).
Rect _capsule(WidgetTester tester, String message) =>
    tester.getRect(find.ancestor(of: find.text(message), matching: find.byType(AnimatedSize)).first);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() {
    // A phone: 412 × 915 dp.
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(412, 915);
    view.devicePixelRatio = 1;
  });
  tearDown(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
  });

  testWidgets('at the end of a list, a toast makes room and the last row glides clear of it', (tester) async {
    final c = GlassToasts();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_app(c, _list(scroll)));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    final before = scroll.position.maxScrollExtent;

    c.show('Light theme on', duration: const Duration(seconds: 30));
    await _settle(tester);

    final toast = _capsule(tester, 'Light theme on');
    final last = tester.getRect(find.text('Row 29'));
    expect(scroll.position.maxScrollExtent, greaterThan(before));
    expect(scroll.offset, scroll.position.maxScrollExtent); // glided to the new end
    expect(last.bottom, lessThanOrEqualTo(toast.top - ToastRoom.gap + 0.5));

    // Gone again once the toast leaves.
    c.hideAll();
    await _settle(tester);
    expect(scroll.position.maxScrollExtent, before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mid-list, nothing moves; scrolling to the end still clears the last row', (tester) async {
    final c = GlassToasts();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_app(c, _list(scroll)));
    scroll.jumpTo(300);
    await tester.pump();

    c.show('Folder deleted', undo: () {}, duration: const Duration(seconds: 30));
    await _settle(tester);
    expect(scroll.offset, 300); // the toast just floats over the middle

    // The reader scrolls down to the end: the list keeps going until the
    // last row is above the toast.
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await _settle(tester);
    expect(scroll.offset, scroll.position.maxScrollExtent);
    final toast = _capsule(tester, 'Folder deleted');
    expect(tester.getRect(find.text('Row 29')).bottom, lessThanOrEqualTo(toast.top - ToastRoom.gap + 0.5));
    c.hideAll();
    await _settle(tester);
  });

  testWidgets('a toast that covers nothing adds no room', (tester) async {
    final c = GlassToasts();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_app(c, _list(scroll, rows: 2)));

    c.show('Settings saved', duration: const Duration(seconds: 30));
    await _settle(tester);
    expect(tester.getSize(find.byType(ToastRoom)).height, 0);
    expect(scroll.position.maxScrollExtent, 0);
    c.hideAll();
    await _settle(tester);
  });

  testWidgets('over an open overlay card, the toast sits above the card instead of over its rows', (tester) async {
    final c = GlassToasts();
    await tester.pumpWidget(_app(
      c,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => FullScreenOverlay.show(
                context,
                title: 'All folders',
                actions: const [OverlayAction(label: 'Default'), OverlayAction(label: 'Study')],
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final cardBefore =
        tester.getRect(find.ancestor(of: find.text('Study'), matching: find.byType(HoloPanelSurface)).first);
    c.show('Folder deleted', undo: () {}, duration: const Duration(seconds: 30));
    await _settle(tester);

    final card = tester.getRect(find.ancestor(of: find.text('Study'), matching: find.byType(HoloPanelSurface)).first);
    final toast = _capsule(tester, 'Folder deleted');
    expect(toast.bottom, lessThanOrEqualTo(card.top));
    // …and the card doesn't make room for a toast that isn't over it.
    expect(card.top, closeTo(cardBefore.top, 0.5));
    c.hideAll();
    await _settle(tester);
  });

  Widget opener(void Function(BuildContext) open) => Builder(
        builder: (context) => Scaffold(
          body: Center(child: TextButton(onPressed: () => open(context), child: const Text('Open'))),
        ),
      );

  testWidgets('a toast raised while a tray is open sits above the tray', (tester) async {
    final c = GlassToasts();
    await tester.pumpWidget(_app(
      c,
      opener((context) => MorphingTray.show<void>(
            context,
            step: TrayStep(title: 'Summarize with', builder: (_) => const SizedBox(height: 200, child: Text('Tray body'))),
          )),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final tray = tester.getRect(find.ancestor(of: find.text('Tray body'), matching: find.byType(HoloPanelSurface)).first);

    c.show('No OpenAI key yet', duration: const Duration(seconds: 30));
    await _settle(tester);
    expect(_capsule(tester, 'No OpenAI key yet').bottom, closeTo(tray.top - 12, 0.5));
    c.hideAll();
    await _settle(tester);
  });

  testWidgets('a toast raised while a half-height sheet is open sits above the sheet', (tester) async {
    final c = GlassToasts();
    await tester.pumpWidget(_app(
      c,
      opener((context) => showSpringSheet(context, builder: (_) => const Text('Sheet body'))),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final sheet = tester.getRect(find.ancestor(of: find.text('Sheet body'), matching: find.byType(HoloPanelSurface)).first);

    c.show('Saved', duration: const Duration(seconds: 30));
    await _settle(tester);
    expect(_capsule(tester, 'Saved').bottom, closeTo(sheet.top - 12, 0.5));
    c.hideAll();
    await _settle(tester);
  });
}
