// D33-D35:
// - Row swipes: left → Delete (dangerStrong, right edge; a full swipe = dust
//   mirrored leftward + Undo, no confirm), right → Rename (accent, left edge;
//   a full swipe opens the rename tray with the title selected). The reveal
//   is a FLAT full-bleed rectangle at full row height; icon only until the
//   label fits; past 40 % it deepens one step + one haptic; a partial swipe
//   rests open on an 88 dp block. One row open at a time, none in select
//   mode, a vertical scroll never becomes a swipe, the row lets go of its
//   press scale, RTL mirrors, TalkBack "Rename" / "Delete", reduced motion
//   snaps.
// - Long-press = style 2 "Slide to pick": at 400 ms (light haptic) a glass
//   menu Select · Rename · Move to folder · Tags · Share | Delete opens at the
//   row; slide + release picks (selection tick per item), release elsewhere
//   keeps it open, every item works, Select enters select mode with the row
//   ticked; no drag-to-folder outside select mode (D35), a selection drag in
//   select mode still moves.
// - "+ New folder" chip: create → selected chip before "+", toast with Undo.
import 'dart:ui' show Tristate;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/motion/motion.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/dust_dissolve.dart';
import 'package:holo/core/widgets/glass_surface.dart';
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/features/home/widgets/folder_chip_rail.dart';
import 'package:holo/features/home/widgets/home_greeting.dart';
import 'package:holo/features/home/widgets/record_dock.dart';
import 'package:holo/features/home/widgets/recording_list_tile.dart';
import 'package:holo/features/home/widgets/row_quick_menu.dart';
import 'package:holo/features/home/widgets/row_swipe.dart';
import 'package:holo/features/library/providers/library_filter_provider.dart';
import 'package:holo/features/library/services/folder_service.dart';

import 'screens/harness.dart';

const _light = 'HapticFeedbackType.lightImpact';
const _medium = 'HapticFeedbackType.mediumImpact';
const _tick = 'HapticFeedbackType.selectionClick';

void main() {
  late List<String> haptics;
  late List<MethodCall> shares;

  Future<void> run(WidgetTester tester, Future<void> Function() body) async {
    await loadAppFonts();
    try {
      await body();
    } finally {
      await ScreenHarness.finish(tester);
    }
  }

  Future<ScreenHarness> pumpHome(
    WidgetTester tester, {
    bool reducedMotion = false,
    TextDirection? dir,
    HoloThemeId theme = HoloThemeId.light,
  }) async {
    final h = await ScreenHarness.pump(tester, theme: theme, reducedMotion: reducedMotion, textDirection: dir);
    haptics = [];
    shares = [];
    final m = tester.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments as String);
      return null;
    });
    const share = MethodChannel('dev.fluttercommunity.plus/share');
    m.setMockMethodCallHandler(share, (call) async {
      shares.add(call);
      return 'dev.fluttercommunity.plus/share/unavailable';
    });
    addTearDown(() {
      m.setMockMethodCallHandler(SystemChannels.platform, null);
      m.setMockMethodCallHandler(share, null);
    });
    return h;
  }

  Finder row(int i) => find.byType(RowSwipe, skipOffstage: false).at(i);
  RowSwipeState swipe(WidgetTester tester, int i) => tester.state<RowSwipeState>(row(i));
  String titleOf(WidgetTester tester, int i) => tester.widget<RowSwipe>(row(i)).title;
  double rowWidth(WidgetTester tester) => tester.getSize(row(0)).width;
  RecordingListTile tileOf(WidgetTester tester, int i) =>
      tester.widget<RecordingListTile>(find.descendant(of: row(i), matching: find.byType(RecordingListTile)));

  /// The colour block behind a swiped row (the first ColoredBox of the layer).
  Finder block() => find.descendant(of: find.byType(SwipeActionLayer), matching: find.byType(ColoredBox)).first;
  Color blockColor(WidgetTester tester) => tester.widget<ColoredBox>(block()).color;
  List<double> layerOpacities(WidgetTester tester) => tester
      .widgetList<Opacity>(find.descendant(of: find.byType(SwipeActionLayer), matching: find.byType(Opacity)))
      .map((o) => o.opacity)
      .toList();

  /// Puts a finger on row [i], moves it 9 dp sideways (the axis is decided
  /// after 8 dp and the row moves from there, so this part doesn't count),
  /// then [dx] more in 6 dp steps: the row ends up [dx] off.
  Future<TestGesture> drag(WidgetTester tester, int i, double dx, {double dy = 0}) async {
    final g = await tester.startGesture(tester.getCenter(row(i)));
    await g.moveBy(Offset(dx.sign * 9, 0));
    await tester.pump(const Duration(milliseconds: 16));
    final steps = (dx.abs() / 6).ceil().clamp(1, 1000);
    for (var s = 0; s < steps; s++) {
      await g.moveBy(Offset(dx / steps, dy / steps));
      await tester.pump(const Duration(milliseconds: 16));
    }
    return g;
  }

  Future<void> settle(WidgetTester tester, [int ms = 600]) async {
    for (var t = 0; t < ms; t += 50) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Holds row [i] still past the 400 ms threshold (the finger stays down).
  Future<TestGesture> hold(WidgetTester tester, int i) async {
    final g = await tester.startGesture(tester.getCenter(row(i)));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 220));
    return g;
  }

  Finder menuCard() => find.ancestor(of: find.text('Move to folder'), matching: find.byType(GlassSurface));
  Finder menuItem(String label) => find.ancestor(of: find.text(label), matching: find.byType(AnimatedContainer)).first;

  /// Slides a held finger onto the menu item [label] (in steps, like a finger).
  Future<void> slideTo(WidgetTester tester, TestGesture g, Offset from, String label) async {
    final to = tester.getCenter(menuItem(label));
    for (var i = 1; i <= 8; i++) {
      await g.moveTo(Offset.lerp(from, to, i / 8)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  group('row swipes', () {
    testWidgets('below 72 dp the row springs closed', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        final g = await drag(tester, 0, -60);
        expect(swipe(tester, 0).offset, closeTo(-60, 1), reason: 'follows the finger (from the 8 dp decision)');
        await g.up();
        await settle(tester);
        expect(swipe(tester, 0).offset, closeTo(0, .5));
        expect(find.byType(SwipeActionLayer), findsNothing);
      });
    });

    testWidgets('swipe left: rests open on an 88 dp flat Delete block at the right edge', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        final g = await drag(tester, 0, -120);
        await g.up();
        await settle(tester);
        expect(swipe(tester, 0).offset, -RowSwipeSpec.openWidth);
        expect(find.text('Delete'), findsOneWidget);
        final r = tester.getRect(row(0));
        final b = tester.getRect(block());
        // A flat rectangle from the row's edge to the screen edge, full height.
        expect(b.right, closeTo(r.right, .01));
        expect(b.width, closeTo(RowSwipeSpec.openWidth, .01));
        expect(b.height, closeTo(r.height, .01));
        expect(r.right, closeTo(tester.view.physicalSize.width / tester.view.devicePixelRatio, .01), reason: 'full bleed');
        final h = tester.element(row(0)).holo;
        expect(blockColor(tester), h.dangerStrong, reason: 'base colour while not locked');
        for (final t in [ClipRRect, BackdropFilter, DecoratedBox, PhysicalModel]) {
          expect(find.descendant(of: find.byType(SwipeActionLayer), matching: find.byType(t)), findsNothing,
              reason: 'no radius, glass, border or shadow ($t)');
        }
        expect(tester.getRect(find.text('Delete')).center.dx, closeTo(r.right - RowSwipeSpec.openWidth / 2, 1));
        expect(tester.widget<Text>(find.text('Delete')).style?.color, h.onDanger);
        // The row itself is opaque `surface` while off its place.
        final surface = find.descendant(of: row(0), matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color == h.surface));
        expect(surface, findsWidgets);
        expect(haptics, isEmpty, reason: 'no lock, no buzz');
      });
    });

    testWidgets('swipe right: Rename (accent, rename icon) at the left edge', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        final g = await drag(tester, 0, 120);
        await g.up();
        await settle(tester);
        expect(swipe(tester, 0).offset, RowSwipeSpec.openWidth);
        final r = tester.getRect(row(0));
        final h = tester.element(row(0)).holo;
        expect(tester.getRect(block()).left, closeTo(r.left, .01));
        expect(blockColor(tester), h.accent);
        expect(tester.getRect(find.text('Rename')).center.dx, closeTo(r.left + RowSwipeSpec.openWidth / 2, 1));
        final icon = tester.widget<HoloIcon>(find.descendant(of: find.byType(SwipeActionLayer), matching: find.byType(HoloIcon)));
        expect(icon.icon, HoloIcons.rename);
        expect(icon.color, h.onAccent);
      });
    });

    testWidgets('icon only until the label fits; the label fades in with the drag', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        final g = await drag(tester, 0, -40);
        final o = layerOpacities(tester);
        expect(o[0], closeTo(RowSwipeSpec.iconOpacity(40), .001), reason: 'icon fades in from 28 dp');
        expect(o[0], greaterThan(0));
        expect(o[1], 0, reason: 'no room for the label at 40 dp');
        await g.moveBy(const Offset(-48, 0));
        await tester.pump(const Duration(milliseconds: 16));
        expect(layerOpacities(tester), [1, 1], reason: 'both in by 88 dp');
        await g.up();
        await settle(tester);
      });
    });

    testWidgets('lock at 40 %: one haptic per crossing and the block deepens one step (120 ms)', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        final h = tester.element(row(0)).holo;
        final lock = RowSwipeSpec.lockPx(rowWidth(tester));
        expect(lock, closeTo(rowWidth(tester) * .4, .01));
        final g = await drag(tester, 0, -(lock - 10));
        expect(haptics, isEmpty);
        expect(blockColor(tester), h.dangerStrong);
        await g.moveBy(const Offset(-20, 0));
        await tester.pump(const Duration(milliseconds: 16));
        expect(haptics, [_medium]);
        expect(blockColor(tester), isNot(RowSwipeSpec.lockColor(h.dangerStrong)), reason: 'a colour fade, not a snap');
        await tester.pump(const Duration(milliseconds: 160));
        expect(blockColor(tester), RowSwipeSpec.lockColor(h.dangerStrong));
        expect(RowSwipeSpec.lockColor(h.dangerStrong), Color.alphaBlend(Colors.black.withValues(alpha: .1), h.dangerStrong));
        await g.moveBy(const Offset(30, 0));
        await tester.pump(const Duration(milliseconds: 16));
        await g.moveBy(const Offset(-30, 0));
        await tester.pump(const Duration(milliseconds: 16));
        expect(haptics, [_medium, _medium], reason: 'unlocking is silent, locking again buzzes once');
        await g.moveBy(const Offset(200, 0));
        await g.up();
        await settle(tester);
      });
    });

    testWidgets('the row lets go of its press scale once a swipe starts', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        PressScale press() => tester.widget<PressScale>(find.descendant(of: row(0), matching: find.byType(PressScale)).first);
        expect(press().enabled, isTrue);
        final g = await drag(tester, 0, -30);
        expect(press().enabled, isFalse);
        await g.up();
        await settle(tester);
        expect(press().enabled, isTrue, reason: 'back at rest');
      });
    });

    testWidgets('a full swipe right opens the rename tray with the whole title selected', (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester);
        final title = titleOf(tester, 0);
        final g = await drag(tester, 0, rowWidth(tester) * .55);
        await g.up();
        await h.settle(900);
        expect(swipe(tester, 0).offset, closeTo(0, .5), reason: 'the row springs home behind the tray');
        expect(find.text('Rename recording'), findsOneWidget);
        final field = tester.widget<EditableText>(find.byType(EditableText).last);
        expect(field.controller.text, title);
        expect(field.controller.selection, TextSelection(baseOffset: 0, extentOffset: title.length));
        await tester.enterText(find.byType(EditableText).last, 'Renamed by swipe');
        await tester.tap(find.text('Save'));
        await h.settle(900);
        expect(find.text('Renamed by swipe'), findsWidgets);
      });
    });

    testWidgets('one row open at a time; a scroll closes it', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        var g = await drag(tester, 0, -120);
        await g.up();
        await settle(tester);
        g = await drag(tester, 1, 120);
        await g.up();
        await settle(tester);
        expect(swipe(tester, 0).offset, closeTo(0, .5));
        expect(swipe(tester, 1).offset, RowSwipeSpec.openWidth);
        await tester.drag(find.byType(HomeGreeting), const Offset(0, -60));
        await settle(tester);
        expect(swipe(tester, 1).offset, closeTo(0, .5));
      });
    });

    testWidgets('tapping the open row closes it; a tap on another row only closes it', (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester);
        final g = await drag(tester, 0, -120);
        await g.up();
        await settle(tester);
        await tester.tap(row(0));
        await settle(tester);
        expect(swipe(tester, 0).offset, closeTo(0, .5));
        expect(h.router.state.uri.path, '/', reason: 'no navigation');

        final g2 = await drag(tester, 0, -120);
        await g2.up();
        await settle(tester);
        await tester.tap(row(2));
        await settle(tester);
        expect(swipe(tester, 0).offset, closeTo(0, .5));
        expect(h.router.state.uri.path, '/', reason: 'the closing press is swallowed');
      });
    });

    testWidgets('the open blocks run their action: Rename → tray, Delete → dust + Undo', (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester);
        var g = await drag(tester, 0, 120);
        await g.up();
        await settle(tester);
        await tester.tap(find.text('Rename'));
        await h.settle(900);
        expect(find.text('Rename recording'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await h.settle(900);

        final title = titleOf(tester, 1);
        g = await drag(tester, 1, -120);
        await g.up();
        await settle(tester);
        await tester.tap(find.text('Delete'));
        await settle(tester, 1200);
        expect(find.text('Deleted 1 recording'), findsOneWidget);
        expect(find.text(title), findsNothing);
      });
    });

    testWidgets('a vertical drag never becomes a swipe (axis decided after 8 dp, |dx| > 1.2·|dy|)', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        final scroll = tester.state<ScrollableState>(
            find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first);
        final g = await tester.startGesture(tester.getCenter(row(1)));
        await g.moveBy(const Offset(6, -9));
        await tester.pump(const Duration(milliseconds: 16));
        for (var i = 0; i < 10; i++) {
          await g.moveBy(const Offset(-14, -6));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(swipe(tester, 1).offset, closeTo(0, .5));
        expect(scroll.position.pixels, isNot(0), reason: 'the list scrolled');
        await g.up();
        await settle(tester);
        expect(haptics, isEmpty);
      });
    });

    testWidgets('a mostly-sideways start swipes, and cancels the hold', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        final g = await tester.startGesture(tester.getCenter(row(1)));
        await g.moveBy(const Offset(-9, 5));
        await tester.pump(const Duration(milliseconds: 16));
        for (var i = 0; i < 8; i++) {
          await g.moveBy(const Offset(-6, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(swipe(tester, 1).offset, lessThan(-40));
        await tester.pump(const Duration(milliseconds: 600));
        expect(haptics, isEmpty);
        expect(find.text('Move to folder'), findsNothing, reason: 'no quick menu');
        await g.up();
        await settle(tester);
      });
    });

    testWidgets('no swipes in select mode', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        await tester.tap(find.bySemanticsLabel('More list options').first);
        await settle(tester);
        await tester.tap(find.text('Select recordings'));
        await settle(tester);
        expect(find.textContaining('selected'), findsOneWidget);
        final g = await drag(tester, 0, -150);
        expect(swipe(tester, 0).offset, closeTo(0, .5));
        await g.up();
        await settle(tester);
        expect(find.byType(SwipeActionLayer), findsNothing);
      });
    });

    testWidgets('a full swipe left deletes with leftward dust and Undo, no confirm', (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester);
        final title = titleOf(tester, 0);
        final before = await tester.runAsync(() => h.db.getAllRecordings());
        final dustOf = find.ancestor(of: row(0), matching: find.byType(DustDissolve));
        final g = await drag(tester, 0, -rowWidth(tester) * .55);
        await g.up();
        // The row slides off; then the dust runs mirrored (sweeps leftward)
        // while the content inside is flipped back.
        var mirrored = false;
        for (var i = 0; i < 48 && !mirrored; i++) {
          await tester.pump(const Duration(milliseconds: 25));
          if (dustOf.evaluate().isEmpty) break;
          final outer = tester.widget<Transform>(find.ancestor(of: dustOf, matching: find.byType(Transform)).first);
          final inner = tester.widget<Transform>(find.descendant(of: dustOf, matching: find.byType(Transform)).first);
          mirrored = outer.transform.entry(0, 0) == -1 && inner.transform.entry(0, 0) == -1;
        }
        expect(mirrored, isTrue);
        await settle(tester, 1200);
        expect(find.textContaining('can’t be undone'), findsNothing, reason: 'no confirm');
        expect(find.text('Deleted 1 recording'), findsOneWidget);
        expect(find.text(title), findsNothing, reason: 'dissolved and collapsed');
        expect(await tester.runAsync(() => h.db.getAllRecordings()), hasLength(before!.length));

        await tester.tap(find.text('Undo'));
        await h.settle(800);
        expect(find.text(title), findsOneWidget, reason: 'back');
        expect(swipe(tester, 0).offset, closeTo(0, .5), reason: 'closed, fresh');
        final outer = tester.widget<Transform>(find.ancestor(of: dustOf, matching: find.byType(Transform)).first);
        expect(outer.transform.entry(0, 0), 1, reason: 'not mirrored any more');

        final g2 = await drag(tester, 0, -rowWidth(tester) * .55);
        await g2.up();
        await settle(tester, 1200);
        expect(find.text('Deleted 1 recording'), findsOneWidget);
        await h.settle(7000);
        final after = await tester.runAsync(() => h.db.getAllRecordings());
        expect(after, hasLength(before.length - 1));
        expect(after!.any((r) => r.title == title), isFalse);
      });
    });

    testWidgets(
        'pending deletes: a second keeps the first and its Undo; a fourth settles the first (3 Undo toasts at most)',
        (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester);
        final titles = [for (var i = 0; i < 4; i++) titleOf(tester, i)];
        final before = (await tester.runAsync(() => h.db.getAllRecordings()))!;
        Future<List<String>> inDb() async => [for (final r in (await tester.runAsync(() => h.db.getAllRecordings()))!) r.title];
        Future<void> delete(String title) async {
          final n = find.byType(RowSwipe, skipOffstage: false).evaluate().length;
          final i = [for (var i = 0; i < n; i++) i].firstWhere((i) => titleOf(tester, i) == title);
          final g = await drag(tester, i, -rowWidth(tester) * .55);
          await g.up();
          await h.settle(1200);
        }

        await delete(titles[0]);
        await delete(titles[1]);
        expect(await inDb(), containsAll(titles.take(2)), reason: 'both still pending');

        await delete(titles[2]);
        await delete(titles[3]);
        final mid = await inDb();
        expect(mid, isNot(contains(titles[0])), reason: 'its toast was pushed out, so the delete is final');
        expect(mid, containsAll(titles.skip(1)), reason: 'three Undo toasts still showing');

        await tester.tap(find.text('Undo').hitTestable().first);
        await h.settle(800);
        expect(find.text(titles[3]), findsOneWidget, reason: 'the newest toast’s Undo brings back its own row');
        expect(find.text(titles[2]), findsNothing);
        await h.settle(7000);
        expect(await inDb(), [for (final r in before) if (!titles.take(3).contains(r.title)) r.title]);
      });
    });

    testWidgets('RTL mirrors the sides: swipe right → Delete (left edge), left → Rename (right edge)', (tester) async {
      await run(tester, () async {
        await pumpHome(tester, dir: TextDirection.rtl);
        var g = await drag(tester, 0, 120);
        await g.up();
        await settle(tester);
        expect(swipe(tester, 0).offset, RowSwipeSpec.openWidth);
        expect(find.text('Delete'), findsOneWidget);
        final r = tester.getRect(row(0));
        expect(tester.getRect(find.text('Delete')).center.dx, closeTo(r.left + RowSwipeSpec.openWidth / 2, 1));
        g = await drag(tester, 1, -120);
        await g.up();
        await settle(tester);
        expect(find.text('Rename'), findsOneWidget);
        final r1 = tester.getRect(row(1));
        expect(tester.getRect(find.text('Rename')).center.dx, closeTo(r1.right - RowSwipeSpec.openWidth / 2, 1));
      });
    });

    testWidgets('TalkBack: rows carry "Rename" and "Delete"; Rename opens the tray, Delete deletes with Undo', (tester) async {
      await run(tester, () async {
        final handle = tester.ensureSemantics();
        final h = await pumpHome(tester);
        final title = titleOf(tester, 0);
        SemanticsNode node() => tester.getSemantics(find.byType(RecordingListTile).first);
        int action(String label) => (node().getSemanticsData().customSemanticsActionIds ?? const <int>[])
            .firstWhere((id) => CustomSemanticsAction.getAction(id)?.label == label);
        final labels = [
          for (final id in node().getSemanticsData().customSemanticsActionIds ?? const <int>[])
            CustomSemanticsAction.getAction(id)?.label,
        ];
        expect(labels, containsAll(['Rename', 'Delete']));
        expect(labels, isNot(contains('Edit')));

        node().owner!.performAction(node().id, SemanticsAction.customAction, action('Rename'));
        await h.settle(900);
        expect(find.text('Rename recording'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await h.settle(900);

        node().owner!.performAction(node().id, SemanticsAction.customAction, action('Delete'));
        await settle(tester, 1200);
        expect(find.text('Deleted 1 recording'), findsOneWidget);
        expect(find.text(title), findsNothing);
        handle.dispose();
      });
    });

    testWidgets('reduced motion: the row follows the finger, the block has no transitions, release snaps', (tester) async {
      await run(tester, () async {
        await pumpHome(tester, reducedMotion: true);
        final h = tester.element(row(0)).holo;
        final g = await drag(tester, 0, -120);
        expect(swipe(tester, 0).offset, closeTo(-120, 1), reason: 'direct manipulation stays');
        await g.up();
        await tester.pump();
        expect(swipe(tester, 0).offset, -RowSwipeSpec.openWidth, reason: 'no spring');
        await tester.tap(row(0));
        await tester.pump();
        expect(swipe(tester, 0).offset, closeTo(0, .5));
        final g2 = await drag(tester, 0, -(RowSwipeSpec.lockPx(rowWidth(tester)) + 12));
        expect(haptics, [_medium], reason: 'a buzz is not motion');
        await tester.pump();
        expect(blockColor(tester), RowSwipeSpec.lockColor(h.dangerStrong), reason: 'the deeper colour switches at once');
        await g2.moveBy(Offset(RowSwipeSpec.lockPx(rowWidth(tester)), 0));
        await g2.up();
        await tester.pump();
        expect(swipe(tester, 0).offset, 0, reason: 'below 72 dp: closed at once');
      });
    });

    for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
      testWidgets('320 dp, 2.0× text, ${theme.name}: open, locked and the + chip fit', (tester) async {
        await run(tester, () async {
          await pumpHome(tester, theme: theme);
          tester.view.physicalSize = Size(320 * kDpr, 760 * kDpr);
          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await settle(tester);
          await tester.drag(find.byType(HomeGreeting), const Offset(0, -260));
          await settle(tester);
          final g = await drag(tester, 0, -110);
          await g.up();
          await settle(tester);
          expect(find.text('Delete'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(row(0));
          await settle(tester);
          final g2 = await drag(tester, 0, RowSwipeSpec.lockPx(rowWidth(tester)) + 10);
          await tester.pump(const Duration(milliseconds: 200));
          expect(find.text('Rename'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await g2.moveBy(Offset(-RowSwipeSpec.lockPx(rowWidth(tester)), 0));
          await g2.up();
          await settle(tester);
          await tester.dragUntilVisible(find.byType(NewFolderChip), find.byType(FolderChipRail), const Offset(-200, 0));
          await settle(tester);
          expect(tester.takeException(), isNull);
        });
      });
    }
  });

  group('long-press: slide to pick', () {
    testWidgets('opens at 400 ms (light haptic) with Select · Rename · Move to folder · Tags · Share | Delete', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        expect(RecordingListTile.holdDelay, const Duration(milliseconds: 400));
        final g = await tester.startGesture(tester.getCenter(row(1)));
        await tester.pump(const Duration(milliseconds: 360));
        expect(haptics, isEmpty, reason: 'not yet at 360 ms');
        expect(find.text('Move to folder'), findsNothing);
        await tester.pump(const Duration(milliseconds: 60));
        expect(haptics, [_light], reason: 'at 400 ms');
        await settle(tester, 300);
        final labels = ['Select', 'Rename', 'Move to folder', 'Tags', 'Share', 'Delete'];
        final ys = [for (final l in labels) tester.getCenter(find.descendant(of: menuCard(), matching: find.text(l))).dy];
        for (var i = 1; i < ys.length; i++) {
          expect(ys[i], greaterThan(ys[i - 1]), reason: '${labels[i]} after ${labels[i - 1]}');
        }
        final h = tester.element(row(1)).holo;
        expect(tester.widget<Text>(find.descendant(of: menuCard(), matching: find.text('Delete'))).style?.color, h.danger);
        final card = tester.widget<GlassSurface>(menuCard());
        expect(card.strong, isTrue);
        expect(card.borderRadius, BorderRadius.circular(22));
        expect(card.padding, const EdgeInsets.all(6));
        expect(tester.getSize(menuCard()).width, 196);
        for (final l in labels) {
          expect(tester.getSize(menuItem(l)).height, greaterThanOrEqualTo(44));
          final text = tester.widget<Text>(find.descendant(of: menuCard(), matching: find.text(l)));
          expect(text.style?.fontWeight, FontWeight.w500);
          expect(text.style?.fontSize, 16);
        }
        final icon = tester.widget<HoloIcon>(find.descendant(of: menuItem('Tags'), matching: find.byType(HoloIcon)));
        expect(icon.size, 20);
        // The source row turns `surface` while its menu is open.
        final deco = tester.widget<AnimatedContainer>(
            find.ancestor(of: find.byType(RecordingListTile).at(1), matching: find.byType(AnimatedContainer)).first);
        expect((deco.decoration! as BoxDecoration).color, h.surface);
        await g.up();
        await settle(tester);
      });
    });

    testWidgets('placement: below the row when it does not fit above, above when it does; 8 dp from the row', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        final w = tester.view.physicalSize.width / tester.view.devicePixelRatio;
        for (final i in [0, 3]) {
          final r = tester.getRect(row(i));
          final g = await hold(tester, i);
          await settle(tester, 300);
          final m = tester.getRect(menuCard());
          final fitsAbove = r.top - m.height - 8 >= kStatusBar + 8;
          if (fitsAbove) {
            expect(m.bottom, closeTo(r.top - 8, .5), reason: 'row $i: above');
          } else {
            expect(m.top, closeTo(r.bottom + 8, .5), reason: 'row $i: below');
          }
          expect(m.left, greaterThanOrEqualTo(12));
          expect(m.right, lessThanOrEqualTo(w - 12));
          expect(m.center.dx, closeTo(r.center.dx, .5), reason: 'centred on the finger');
          await g.up();
          await settle(tester);
          await tester.tapAt(const Offset(20, 120));
          await settle(tester);
          expect(find.text('Move to folder'), findsNothing);
          if (i == 0) expect(fitsAbove, isFalse);
          if (i == 3) expect(fitsAbove, isTrue);
        }
      });
    });

    testWidgets('open: fade + 6 dp rise from .96 over 180 ms; close: 120 ms fade', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        final g = await hold(tester, 3);
        await tester.pump(const Duration(milliseconds: 40));
        final mid = tester.getRect(menuCard());
        expect(tester.widget<GlassSurface>(menuCard()).opacity, inExclusiveRange(0, 1));
        await tester.pump(const Duration(milliseconds: 200));
        final end = tester.getRect(menuCard());
        expect(tester.widget<GlassSurface>(menuCard()).opacity, 1);
        expect(mid.width, lessThan(end.width), reason: 'scaling up from .96');
        expect(mid.width, greaterThanOrEqualTo(end.width * .96 - .01));
        expect(mid.bottom, greaterThan(end.bottom), reason: 'above the row: rises into place');
        await g.up();
        await tester.pump();
        await tester.tapAt(const Offset(20, 120));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(tester.widget<GlassSurface>(menuCard()).opacity, inExclusiveRange(0, 1));
        await tester.pump(const Duration(milliseconds: 70));
        await tester.pump();
        expect(find.text('Move to folder'), findsNothing, reason: 'gone after 120 ms');
      });
    });

    testWidgets('slide and release on an item picks it (one tick per item)', (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester);
        final from = tester.getCenter(row(3));
        final g = await hold(tester, 3);
        await settle(tester, 250);
        await slideTo(tester, g, from, 'Tags');
        expect(haptics.where((x) => x == _tick), isNotEmpty);
        final ticksAtTags = haptics.where((x) => x == _tick).length;
        await slideTo(tester, g, tester.getCenter(menuItem('Tags')), 'Move to folder');
        expect(haptics.where((x) => x == _tick).length, ticksAtTags + 1, reason: 'one tick for the next item');
        // The hot item is tinted text @ 10 %.
        await tester.pump(const Duration(milliseconds: 200));
        final c = tester.widget<AnimatedContainer>(menuItem('Move to folder'));
        expect((c.decoration! as BoxDecoration).color, tester.element(row(0)).holo.text.withValues(alpha: .1));
        await g.up();
        await h.settle(900);
        expect(find.text('Move 1 recording'), findsOneWidget, reason: 'the Move tray');
        expect(find.text('Select'), findsNothing, reason: 'the menu closed first');
      });
    });

    testWidgets('release elsewhere keeps the menu open; tap an item or outside', (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester);
        final g = await hold(tester, 3);
        await settle(tester, 250);
        await g.up();
        await settle(tester, 300);
        expect(find.text('Move to folder'), findsOneWidget, reason: 'stays open for taps');
        await tester.tap(find.descendant(of: menuCard(), matching: find.text('Tags')));
        await h.settle(900);
        expect(find.text('Tag 1 recording'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await h.settle(900);

        final g2 = await hold(tester, 3);
        await settle(tester, 250);
        await g2.up();
        await tester.tapAt(const Offset(20, 120));
        await settle(tester, 300);
        expect(find.text('Move to folder'), findsNothing, reason: 'a tap outside closes');
        expect(h.router.state.uri.path, '/', reason: 'and does nothing else');
      });
    });

    testWidgets('Back closes the menu first', (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester);
        final g = await hold(tester, 3);
        await g.up();
        await settle(tester, 300);
        await tester.binding.handlePopRoute();
        await settle(tester, 300);
        expect(find.text('Move to folder'), findsNothing);
        expect(h.router.state.uri.path, '/');
      });
    });

    testWidgets('Select enters select mode with that row ticked; the selection bar replaces Record', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        final from = tester.getCenter(row(3));
        final g = await hold(tester, 3);
        await settle(tester, 250);
        await slideTo(tester, g, from, 'Select');
        await g.up();
        await settle(tester, 600);
        expect(find.text('1 selected'), findsOneWidget);
        expect(tileOf(tester, 3).isSelected, isTrue);
        expect(tileOf(tester, 0).isSelected, isFalse);
        expect(find.byType(SelectionBar), findsOneWidget);
        expect(find.byType(RecordPillBody), findsNothing);
      });
    });

    testWidgets('Rename opens the rename tray with the title selected', (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester);
        final title = titleOf(tester, 3);
        final g = await hold(tester, 3);
        await g.up();
        await settle(tester, 300);
        await tester.tap(find.descendant(of: menuCard(), matching: find.text('Rename')));
        await h.settle(900);
        expect(find.text('Rename recording'), findsOneWidget);
        final field = tester.widget<EditableText>(find.byType(EditableText).last);
        expect(field.controller.selection, TextSelection(baseOffset: 0, extentOffset: title.length));
      });
    });

    testWidgets('Share sends the transcript and summary as text', (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester);
        var i = 0;
        while (tileOf(tester, i).brief == null || !tileOf(tester, i).recording.isTranscribed) {
          i++;
        }
        final title = titleOf(tester, i);
        final g = await hold(tester, i);
        await g.up();
        await settle(tester, 300);
        await tester.tap(find.descendant(of: menuCard(), matching: find.text('Share')));
        await h.settle(900);
        expect(shares, hasLength(1));
        final text = (shares.single.arguments as Map)['text'] as String;
        expect(text, startsWith(title));
        expect(text, contains('Transcript'));
      });
    });

    testWidgets('Delete = dust + Undo, no confirm (D35)', (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester);
        final title = titleOf(tester, 3);
        final before = await tester.runAsync(() => h.db.getAllRecordings());
        final g = await hold(tester, 3);
        await g.up();
        await settle(tester, 300);
        await tester.tap(find.descendant(of: menuCard(), matching: find.text('Delete')));
        await settle(tester, 1200);
        expect(find.textContaining('can’t be undone'), findsNothing, reason: 'no confirm');
        expect(find.text('Deleted 1 recording'), findsOneWidget);
        expect(find.text(title), findsNothing);
        expect(await tester.runAsync(() => h.db.getAllRecordings()), hasLength(before!.length));
        await tester.tap(find.text('Undo'));
        await h.settle(800);
        expect(find.text(title), findsOneWidget);
      });
    });

    testWidgets('a vertical scroll before 400 ms never opens it', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        final g = await tester.startGesture(tester.getCenter(row(2)));
        for (var i = 0; i < 6; i++) {
          await g.moveBy(const Offset(0, -10));
          await tester.pump(const Duration(milliseconds: 30));
        }
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text('Move to folder'), findsNothing);
        expect(haptics, isEmpty);
        await g.up();
        await settle(tester);
      });
    });

    testWidgets('outside select mode a hold never drags to a folder (D35)', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        // Row 0's menu opens below it, so the way up to the chips is clear.
        final title = titleOf(tester, 0);
        final g = await hold(tester, 0);
        final chip = find.descendant(of: find.byType(FolderChipRail), matching: find.text('Work'));
        final from = tester.getCenter(row(0));
        final to = tester.getCenter(chip);
        for (var i = 1; i <= 20; i++) {
          await g.moveTo(Offset.lerp(from, to, i / 20)!);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await g.up();
        await settle(tester, 1200);
        expect(find.textContaining('Moved to'), findsNothing);
        expect(find.text(title), findsWidgets);
        expect(find.text('Move to folder'), findsOneWidget, reason: 'released off the menu: it stays open');
      });
    });

    testWidgets('in select mode, dragging the selection onto a folder still moves it', (tester) async {
      await run(tester, () async {
        await pumpHome(tester);
        final from = tester.getCenter(row(1));
        var g = await hold(tester, 1);
        await settle(tester, 250);
        await slideTo(tester, g, from, 'Select');
        await g.up();
        await settle(tester, 600);
        expect(find.text('1 selected'), findsOneWidget);
        haptics.clear();
        g = await hold(tester, 1);
        expect(haptics, [_light], reason: 'the selection lifts');
        final chip = find.descendant(of: find.byType(FolderChipRail), matching: find.text('Work'));
        final to = tester.getCenter(chip);
        final start = tester.getCenter(row(1));
        for (var i = 1; i <= 20; i++) {
          await g.moveTo(Offset.lerp(start, to, i / 20)!);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await g.up();
        await settle(tester, 1200);
        expect(find.textContaining('Moved to Work').evaluate().isNotEmpty || find.textContaining('Already in Work').evaluate().isNotEmpty,
            isTrue);
      });
    });

    testWidgets('reduced motion: a 120 ms fade, no rise or scale', (tester) async {
      await run(tester, () async {
        await pumpHome(tester, reducedMotion: true);
        final g = await hold(tester, 3);
        await tester.pump(const Duration(milliseconds: 40));
        final early = tester.getRect(menuCard());
        expect(tester.widget<GlassSurface>(menuCard()).opacity, inExclusiveRange(0, 1), reason: 'fading in');
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.widget<GlassSurface>(menuCard()).opacity, 1, reason: 'in by 120 ms');
        expect(tester.getRect(menuCard()), early, reason: 'no movement');
        await g.up();
        await settle(tester);
      });
    });

    testWidgets('RTL: icons on the start (right) side; semantics: a named menu of buttons', (tester) async {
      await run(tester, () async {
        final handle = tester.ensureSemantics();
        await pumpHome(tester, dir: TextDirection.rtl);
        final title = titleOf(tester, 3);
        final g = await hold(tester, 3);
        await g.up();
        await settle(tester, 300);
        final icon = tester.getCenter(find.descendant(of: menuItem('Share'), matching: find.byType(HoloIcon)));
        final label = tester.getCenter(find.descendant(of: menuCard(), matching: find.text('Share')));
        expect(icon.dx, greaterThan(label.dx));
        expect(find.bySemanticsLabel('Actions for “$title”'), findsOneWidget);
        for (final l in ['Select', 'Rename', 'Move to folder', 'Tags', 'Share', 'Delete']) {
          final node = tester.getSemantics(find.descendant(of: menuCard(), matching: find.bySemanticsLabel(l)).first);
          expect(node.getSemanticsData().flagsCollection.isButton, isTrue, reason: l);
        }
        expect(find.bySemanticsLabel('Close menu'), findsOneWidget);
        handle.dispose();
      });
    });

    testWidgets('semantics: items keep their parent node while the menu fades, and sit where they are drawn',
        (tester) async {
      // iOS places a node by walking up its parents. When the fade ended, the
      // items used to keep their node ids under brand-new parent nodes; iOS
      // then dropped their parent and put them at the screen's top-left.
      await run(tester, () async {
        final handle = tester.ensureSemantics();
        await pumpHome(tester);
        const labels = ['Select', 'Rename', 'Move to folder', 'Tags', 'Share', 'Delete'];
        SemanticsNode node(String l) =>
            tester.getSemantics(find.descendant(of: menuCard(), matching: find.bySemanticsLabel(l)).first);
        final parents = {for (final l in labels) l: <int>{}};
        void note() {
          if (find.bySemanticsLabel('Rename').evaluate().isEmpty) return;
          for (final l in labels) {
            parents[l]!.add(node(l).parent!.id);
          }
        }

        final g = await tester.startGesture(tester.getCenter(row(3)));
        for (var t = 0; t < 700; t += 16) {
          await tester.pump(const Duration(milliseconds: 16));
          note();
        }
        await g.up();
        await settle(tester, 300);

        // Open: each item's rect, through its parents' transforms, is where
        // the item is drawn (the root's own transform is the pixel ratio).
        for (final l in labels) {
          var r = node(l).rect;
          for (SemanticsNode? n = node(l); n != null; n = n.parent) {
            if (n.transform != null) r = MatrixUtils.transformRect(n.transform!, r);
          }
          final dpr = tester.view.devicePixelRatio;
          r = Rect.fromLTRB(r.left / dpr, r.top / dpr, r.right / dpr, r.bottom / dpr);
          final drawn = tester.getRect(menuItem(l));
          for (final (a, b) in [(r.left, drawn.left), (r.top, drawn.top), (r.right, drawn.right), (r.bottom, drawn.bottom)]) {
            expect(a, closeTo(b, 1), reason: '$l: semantics $r, drawn $drawn');
          }
        }

        await tester.tapAt(const Offset(20, 120));
        for (var t = 0; t < 200; t += 16) {
          await tester.pump(const Duration(milliseconds: 16));
          note();
        }
        expect(find.text('Move to folder'), findsNothing);
        for (final l in labels) {
          expect(parents[l], hasLength(1), reason: '$l changed parent node: ${parents[l]}');
        }
        handle.dispose();
      });
    });

    for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
      testWidgets('320 dp, 2.0× text, ${theme.name}: the menu fits on screen', (tester) async {
        await run(tester, () async {
          await pumpHome(tester, theme: theme);
          tester.view.physicalSize = Size(320 * kDpr, 760 * kDpr);
          tester.platformDispatcher.textScaleFactorTestValue = 2.0;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await settle(tester);
          await tester.drag(find.byType(HomeGreeting), const Offset(0, -260));
          await settle(tester);
          for (final i in [0, 1]) {
            final g = await hold(tester, i);
            await settle(tester, 300);
            expect(tester.takeException(), isNull);
            final m = tester.getRect(menuCard());
            expect(m.left, greaterThanOrEqualTo(12));
            expect(m.right, lessThanOrEqualTo(320 - 12));
            expect(m.top, greaterThanOrEqualTo(kStatusBar + 8 - .5));
            expect(m.bottom, lessThanOrEqualTo(760 - kGestureBar - 12 + .5));
            await g.up();
            await tester.tapAt(const Offset(4, 300));
            await settle(tester);
          }
          expect(tester.takeException(), isNull);
        });
      });
    }
  });

  group('+ New folder chip', () {
    testWidgets('create → selected chip just before +, scrolled into view; Undo removes it and restores the filter',
        (tester) async {
      await run(tester, () async {
        final h = await pumpHome(tester);
        final c = h.container;
        expect(c.read(libraryFilterProvider).folder, isNull);
        await tester.dragUntilVisible(find.byType(NewFolderChip), find.byType(FolderChipRail), const Offset(-200, 0));
        await settle(tester);
        await tester.tap(find.byType(NewFolderChip));
        await h.settle(900);
        await tester.enterText(find.byType(EditableText).last, 'Interviews');
        await tester.pump();
        await tester.tap(find.text('Create'));
        await h.settle(1200);

        expect(c.read(libraryFilterProvider).folder, 'Interviews', reason: 'selected: its filter applies');
        expect(find.text('Created folder “Interviews”'), findsOneWidget);
        final rail = find.byType(FolderChipRail);
        final chip = find.descendant(of: rail, matching: find.text('Interviews'));
        final plus = find.byType(NewFolderChip);
        expect(chip, findsOneWidget);
        final railBox = tester.getRect(rail);
        expect(tester.getRect(chip).right, lessThan(tester.getRect(plus).left));
        expect(tester.getRect(chip).right, lessThanOrEqualTo(railBox.right + .5));
        expect(tester.getRect(chip).left, greaterThanOrEqualTo(railBox.left - .5));
        final chips = tester.widget<FolderChipRail>(rail).folders;
        expect(chips.last, 'Interviews', reason: 'the last folder chip, before "+"');

        final recs = await tester.runAsync(() => h.db.getAllRecordings());
        final moved = recs!.first;
        await tester.runAsync(() => h.db.updateRecording(RecordingsCompanion(id: Value(moved.id), folder: const Value('Interviews'))));
        await h.settle(300);

        await tester.tap(find.text('Undo'));
        await h.settle(900);
        expect(c.read(folderProvider).folders, isNot(contains('Interviews')));
        expect(c.read(libraryFilterProvider).folder, isNull, reason: 'back to All');
        final back = await tester.runAsync(() => h.db.getRecording(moved.id));
        expect(back!.folder, 'Default');
      });
    });

    testWidgets('an action, not a filter: never selected, never a drop target, dims while dragging', (tester) async {
      await loadAppFonts();
      {
        final keys = <String, GlobalKey>{};
        Widget rail(bool dragging) => FolderChipRail(
              folders: const ['Default', 'Work'],
              counts: const {'Default': 2, 'Work': 1},
              selected: null,
              onSelect: (_) {},
              onHold: (_) {},
              chipKeys: keys,
              dragging: dragging,
              onNewFolder: () {},
            );
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Scaffold(body: rail(true)),
        ));
        await tester.pump(const Duration(milliseconds: 300));
        expect(keys.keys.toSet(), {'', 'Default', 'Work'}, reason: 'no drop key for "+ New folder"');
        final o = tester.widget<AnimatedOpacity>(
            find.descendant(of: find.byType(NewFolderChip), matching: find.byType(AnimatedOpacity)));
        expect(o.opacity, .4);
        final sem = tester.getSemantics(find.byType(NewFolderChip));
        expect(sem.label, contains('New folder'));
        expect(sem.getSemanticsData().flagsCollection.isSelected, isNot(Tristate.isTrue));
      }
    });
  });

  test('QuickMenuSpec carries the design values', () {
    expect(QuickMenuSpec.width, 196);
    expect(QuickMenuSpec.padding, 6);
    expect(QuickMenuSpec.gap, 2);
    expect(QuickMenuSpec.radius, 22);
    expect(QuickMenuSpec.itemMinHeight, 44);
    expect(QuickMenuSpec.itemRadius, 16);
    expect(QuickMenuSpec.iconSize, 20);
    expect(QuickMenuSpec.open, const Duration(milliseconds: 180));
    expect(QuickMenuSpec.openReduced, const Duration(milliseconds: 120));
    expect(QuickMenuSpec.close, const Duration(milliseconds: 120));
    expect(QuickMenuSpec.items.map((e) => e.$3), ['Select', 'Rename', 'Move to folder', 'Tags', 'Share', 'Delete']);
  });
}
