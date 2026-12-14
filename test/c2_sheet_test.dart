import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_theme_ext.dart' show HoloRadius;
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/full_screen_overlay.dart' show BackdropSnapshot, HoloPanelSurface;
import 'package:holo/core/widgets/holo_screen_background.dart';
import 'package:holo/core/widgets/spring_sheet.dart';

const _screen = Size(400, 800);

Future<SpringSheetController> _pump(
  WidgetTester tester, {
  bool dismissible = false,
  VoidCallback? onDismissed,
  VoidCallback? onBackAtLowest,
  VoidCallback? onPulledDown,
  BackdropSnapshot? backdrop,
}) async {
  tester.view.physicalSize = _screen;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final c = SpringSheetController();
  addTearDown(c.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.pastel),
      home: Scaffold(
        body: SpringSheet(
          controller: c,
          dismissible: dismissible,
          onDismissed: onDismissed,
          onBackAtLowest: onBackAtLowest,
          onPulledDown: onPulledDown,
          backdrop: backdrop,
          dragFromBody: false,
          header: const SizedBox(height: 48, child: Center(child: Text('Recording'))),
          child: const Center(child: Text('Body')),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

/// The sheet's own screen ground (the page transition paints one too).
final _sheetGround = find.descendant(of: find.byType(SpringSheet), matching: find.byType(HoloScreenBackground));

void main() {
  testWidgets('opens at half; a flick up projects to full; a flick down returns to half', (tester) async {
    final c = await _pump(tester);
    expect(c.detent.value, 0);
    expect(c.offset, moreOrLessEquals(400, epsilon: 0.5)); // half of 800 (no status bar in tests)
    expect(c.expansion.value, 0);

    // A short, fast flick: the projection carries it to full.
    await tester.fling(find.text('Recording'), const Offset(0, -60), 2000);
    await tester.pumpAndSettle();
    expect(c.detent.value, 1);
    expect(c.offset, moreOrLessEquals(0, epsilon: 0.5));
    expect(c.expansion.value, 1);

    await tester.fling(find.text('Recording'), const Offset(0, 60), 2000);
    await tester.pumpAndSettle();
    expect(c.detent.value, 0);
    expect(c.offset, moreOrLessEquals(400, epsilon: 0.5));
  });

  testWidgets('a slow short drag snaps back to the nearest detent', (tester) async {
    final c = await _pump(tester);
    await tester.drag(find.text('Recording'), const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(c.detent.value, 0);
    expect(c.offset, moreOrLessEquals(400, epsilon: 0.5));
  });

  testWidgets('tracks the finger 1:1, rubber-bands past the ends, and dragging never discards', (tester) async {
    var dismissed = false;
    final c = await _pump(tester, onDismissed: () => dismissed = true);
    final g = await tester.startGesture(tester.getCenter(find.text('Recording')));
    await g.moveBy(const Offset(0, -20)); // past the drag slop
    await g.moveBy(const Offset(0, -100));
    await tester.pump();
    final tracked = c.offset;
    await g.moveBy(const Offset(0, -50));
    await tester.pump();
    expect(tracked - c.offset, moreOrLessEquals(50, epsilon: 0.5)); // 1:1 between the detents

    // Way below half: resisted (rubber band), and released it comes back.
    await g.moveBy(const Offset(0, 600));
    await tester.pump();
    expect(c.offset, lessThan(400 + 430));
    expect(c.offset, greaterThan(400));
    await g.up();
    await tester.pumpAndSettle();
    expect(dismissed, isFalse);
    expect(c.offset, moreOrLessEquals(400, epsilon: 0.5));
  });

  testWidgets('back at full collapses to half; back at half calls onBackAtLowest', (tester) async {
    var backs = 0;
    final c = await _pump(tester, onBackAtLowest: () => backs++);
    c.animateTo(1);
    await tester.pumpAndSettle();
    expect(c.detent.value, 1);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(c.detent.value, 0);
    expect(backs, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(backs, 1);
    expect(c.detent.value, 0);
  });

  // B4: the recorder (not dismissible) can be pulled down past half its
  // visible height to tuck it away, like Back; a smaller pull snaps back.
  testWidgets('onPulledDown: tracks 1:1 below the lowest detent and fires past half its height', (tester) async {
    var pulled = 0;
    var dismissed = false;
    final c = await _pump(tester, onPulledDown: () => pulled++, onDismissed: () => dismissed = true);
    final g = await tester.startGesture(tester.getCenter(find.text('Recording')));
    await g.moveBy(const Offset(0, 20)); // past the drag slop
    await tester.pump();
    final start = c.offset;
    await g.moveBy(const Offset(0, 150));
    await tester.pump();
    expect(c.offset - start, moreOrLessEquals(150, epsilon: 0.5), reason: '1:1, no rubber band');
    await g.moveBy(const Offset(0, 80)); // 400 + 250 > 400 + 400 / 2
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(pulled, 1);
    expect(dismissed, isFalse, reason: 'the owner decides how it leaves');
  });

  testWidgets('onPulledDown: a pull under half its height snaps back', (tester) async {
    var pulled = 0;
    final c = await _pump(tester, onPulledDown: () => pulled++);
    await tester.timedDrag(find.text('Recording'), const Offset(0, 170), const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(pulled, 0);
    expect(c.detent.value, 0);
    expect(c.offset, moreOrLessEquals(400, epsilon: 0.5));
  });

  testWidgets('a dismissible sheet closes on a downward flick and reports it', (tester) async {
    var dismissed = false;
    await _pump(tester, dismissible: true, onDismissed: () => dismissed = true);
    await tester.fling(find.text('Recording'), const Offset(0, 120), 1800);
    await tester.pumpAndSettle();
    expect(dismissed, isTrue);
  });

  testWidgets('close(sinkBy:, fade:) sinks and fades out', (tester) async {
    var dismissed = false;
    final c = await _pump(tester, onDismissed: () => dismissed = true);
    final f = c.close(sinkBy: 72, fade: true);
    await tester.pumpAndSettle();
    await f;
    expect(dismissed, isTrue);
    expect(c.offset, moreOrLessEquals(472, epsilon: 0.5));
  });

  testWidgets('showSpringSheet pushes a route the sheet can close from inside', (tester) async {
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.midnight),
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => showSpringSheet(
                c,
                builder: (ctx) => Align(
                  alignment: Alignment.topCenter,
                  child: TextButton(onPressed: () => SpringSheet.of(ctx).close(), child: const Text('Done')),
                ),
              ).then((_) => closed = true),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
  });

  testWidgets('full screen: square corners and the screen ground (.recorder.is-full)', (tester) async {
    final c = await _pump(tester);
    BorderRadius radius() => tester.widget<HoloPanelSurface>(find.byType(HoloPanelSurface)).borderRadius;
    expect(radius().topLeft.x, HoloRadius.sheet);
    expect(_sheetGround, findsNothing);

    c.animateTo(1);
    await tester.pumpAndSettle();
    expect(radius().topLeft.x, 0);
    expect(_sheetGround, findsOneWidget);

    c.animateTo(0);
    await tester.pumpAndSettle();
    expect(radius().topLeft.x, HoloRadius.sheet);
    expect(_sheetGround, findsNothing);
  });

  testWidgets('turning the phone with the sheet open: the glass still covers the whole width', (tester) async {
    final image = (await tester.runAsync(() => createTestImage(width: 40, height: 80)))!;
    addTearDown(image.dispose);
    final snap = BackdropSnapshot.forTest(image, Offset.zero & _screen);
    await _pump(tester, backdrop: snap);

    final inSheet = find.descendant(of: find.byType(SpringSheet), matching: find.byType(RawImage));
    final surface = find.byType(HoloPanelSurface);

    // Behind every part of the sheet's glass (inset to the content column on
    // a wide screen): the snapshot, or a live blur.
    void expectCovered(Size screen) {
      final box = tester.getRect(surface);
      expect(box.width, greaterThan(screen.width / 2));
      final live = tester.widget<HoloPanelSurface>(surface).blurSigma > 0;
      if (live) return;
      expect(inSheet, findsOneWidget);
      final picture = tester.getRect(inSheet);
      expect(picture.left, lessThanOrEqualTo(box.left + 0.5));
      expect(picture.right, greaterThanOrEqualTo(box.right - 0.5));
    }

    expect(inSheet, findsOneWidget);
    expect(tester.widget<HoloPanelSurface>(surface).blurSigma, 0);
    expectCovered(_screen);

    // Sideways: the portrait snapshot would stop at 400 of 800.
    const sideways = Size(800, 400);
    tester.view.physicalSize = sideways;
    await tester.pumpAndSettle();
    expectCovered(sideways);
    expect(inSheet, findsNothing);

    // Back upright: the snapshot fits again.
    tester.view.physicalSize = _screen;
    await tester.pumpAndSettle();
    expect(inSheet, findsOneWidget);
    expect(tester.widget<HoloPanelSurface>(surface).blurSigma, 0);
    expectCovered(_screen);
  });
}
