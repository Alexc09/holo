import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderBackdropFilter;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_host.dart';

Widget _app(
  GlassToasts c, {
  bool reduceTransparency = false,
  bool disableAnimations = false,
  bool accessibleNavigation = false,
  Widget? home,
}) =>
    ProviderScope(
      child: MaterialApp(
        theme: _theme(reduceTransparency),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: disableAnimations,
            accessibleNavigation: accessibleNavigation,
          ),
          child: ToastHost(controller: c, child: child!),
        ),
        home: home ?? const Scaffold(body: SizedBox.expand()),
      ),
    );

final _themes = <bool, ThemeData>{};
// One instance per variant: a fresh ThemeData on every pump would start
// MaterialApp's theme lerp and keep animations running.
ThemeData _theme(bool reduceTransparency) =>
    _themes[reduceTransparency] ??= AppTheme.fromMode(HoloThemeId.pastel, reduceTransparency: reduceTransparency);

void main() {
  group('controller', () {
    test('kind is inferred from the wording', () {
      expect(inferToastKind('Summary ready'), ToastKind.ai);
      expect(inferToastKind('“Team kickoff” is transcribed'), ToastKind.ai);
      expect(inferToastKind('Couldn’t reach OpenAI'), ToastKind.error);
      expect(inferToastKind("Can't play this file"), ToastKind.error);
      expect(inferToastKind('Failed to export'), ToastKind.error);
      expect(inferToastKind('Deleted 3 recordings'), ToastKind.delete);
      expect(inferToastKind('Recording discarded'), ToastKind.delete);
      expect(inferToastKind('Opening Settings…'), ToastKind.info);
      expect(inferToastKind('Import cancelled'), ToastKind.info);
      expect(inferToastKind('Settings saved'), ToastKind.success);
    });

    test('visible times follow T_DUR, actions ≥ 4.5 s, Undo 5 s', () {
      expect(toastDurationFor(ToastKind.success), const Duration(milliseconds: 3200));
      expect(toastDurationFor(ToastKind.error), const Duration(milliseconds: 6000));
      expect(toastDurationFor(ToastKind.success, hasAction: true), const Duration(milliseconds: 4500));
      expect(toastDurationFor(ToastKind.error, hasAction: true), const Duration(milliseconds: 6000));
      expect(toastDurationFor(ToastKind.success, hasUndo: true), const Duration(milliseconds: 5000));
    });

    test('a passive front toast is replaced in place, action toasts stack', () {
      final c = GlassToasts();
      final a = c.show('Saved');
      final b = c.show('Copied');
      expect(c.toasts, hasLength(1));
      expect(b.id, a.id, reason: 'same capsule');
      expect(c.toasts.single.message, 'Copied');

      c.show('Moved to Study', undo: () {});
      expect(c.toasts, hasLength(1), reason: '"Copied" had nothing to act on: replaced, even by an Undo toast');
      expect(c.toasts.single.undo, isNotNull);
      c.show('Moved to Work', undo: () {});
      expect(c.toasts, hasLength(2), reason: 'front has Undo → stack, not replace');
    });

    test('at most 3; the oldest toast WITHOUT Undo is evicted first', () {
      final c = GlassToasts();
      c.show('A moved', undo: () {});
      c.show('B moved', undo: () {});
      c.show('C plain');
      c.show('D plain'); // replaces C (front, passive)
      c.show('E moved', undo: () {});
      expect(c.toasts.map((t) => t.message), ['E moved', 'B moved', 'A moved']);
    });

    test('undo / action run once and close the toast', () {
      final c = GlassToasts();
      var undone = 0, acted = 0;
      // Action toast first: one raised while the Undo is live would wait.
      final a = c.show('Key saved', action: ToastAction('Test', () => acted++));
      final u = c.show('Moved to Study', undo: () => undone++);
      c.runUndo(u.id);
      c.runAction(a.id);
      c.runUndo(u.id);
      expect(undone, 1);
      expect(acted, 1);
      expect(c.toasts, isEmpty);
    });

    test('a tap elsewhere dismisses only passive toasts', () {
      final c = GlassToasts();
      c.show('Moved to Study', undo: () {});
      c.show('Summary ready', onTap: () {});
      c.dismissPassive();
      expect(c.toasts.map((t) => t.message), ['Moved to Study']);
    });
  });

  group('host', () {
    testWidgets('shows, auto-dismisses after its visible time, then leaves', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c));
      c.show('Settings saved');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Settings saved'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 3300));
      expect(c.toasts, isEmpty);
      await tester.pumpAndSettle();
      expect(find.text('Settings saved'), findsNothing);
    });

    testWidgets('showHoloToast(context) reaches the host', (tester) async {
      final c = GlassToasts();
      late BuildContext ctx;
      await tester.pumpWidget(_app(c, home: Builder(builder: (context) {
        ctx = context;
        return const SizedBox.expand();
      })));
      showHoloToast(ctx, 'Copied 4 segments');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Copied 4 segments'), findsOneWidget);
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('stacks up to 3 and renders only the front content', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c));
      c.show('Moved to Study', undo: () {});
      await tester.pump(const Duration(milliseconds: 50));
      c.show('Moved to Work', undo: () {});
      await tester.pump(const Duration(milliseconds: 50));
      c.show('Moved to Home', undo: () {});
      await tester.pump(const Duration(milliseconds: 50));
      c.show('Moved to Gym', undo: () {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.toasts, hasLength(3));
      expect(find.text('Moved to Gym'), findsOneWidget);
      expect(find.text('Moved to Home'), findsNothing, reason: 'behind cards hide their content');
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('Undo button runs the callback and dismisses', (tester) async {
      final c = GlassToasts();
      var undone = false;
      await tester.pumpWidget(_app(c));
      c.show('Moved to Study', undo: () => undone = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(undone, isTrue);
      expect(c.toasts, isEmpty);
      await tester.pumpAndSettle();
      expect(find.text('Moved to Study'), findsNothing);
    });

    testWidgets('action button runs and closes', (tester) async {
      final c = GlassToasts();
      var fixed = false;
      await tester.pumpWidget(_app(c));
      c.show('Couldn’t transcribe', sub: 'Key was rejected', action: ToastAction('Fix', () => fixed = true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Key was rejected'), findsOneWidget);
      await tester.tap(find.text('Fix'));
      await tester.pump();
      expect(fixed, isTrue);
      expect(c.toasts, isEmpty);
      await tester.pumpAndSettle();
    });

    testWidgets('swipe sideways throws it off', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c));
      c.show('Moved to Study', undo: () {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.drag(find.text('Moved to Study'), const Offset(260, 0));
      await tester.pump();
      expect(c.toasts, isEmpty);
      await tester.pumpAndSettle();
      expect(find.text('Moved to Study'), findsNothing);
    });

    testWidgets('a short drag springs back and keeps the toast', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c));
      c.show('Moved to Study', undo: () {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final gesture = await tester.startGesture(tester.getCenter(find.text('Moved to Study')));
      await gesture.moveBy(const Offset(14, 0));
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.moveBy(const Offset(6, 0));
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 600));
      expect(c.toasts, hasLength(1));
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('tap elsewhere: passive toast goes, Undo toast stays', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c));
      c.show('Moved to Study', undo: () {});
      await tester.pump(const Duration(milliseconds: 50));
      c.show('Exported');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      expect(c.toasts.map((t) => t.message), ['Moved to Study']);
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('tapping a stack spreads it; tapping elsewhere collapses', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c));
      c.show('Moved to Study', undo: () {});
      await tester.pump(const Duration(milliseconds: 50));
      c.show('Moved to Work', undo: () {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Moved to Work'));
      await tester.pump();
      expect(c.expanded, isTrue);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Moved to Study'), findsOneWidget, reason: 'spread cards show their content');
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      expect(c.expanded, isFalse);
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('timers pause while the stack is spread (under its 5 s idle fold)', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c));
      c.show('Moved to Study', undo: () {});
      await tester.pump(const Duration(milliseconds: 50));
      c.show('Moved to Work', undo: () {});
      await tester.pump();
      c.setExpanded(true);
      await tester.pump();
      for (var i = 0; i < 9; i++) {
        await tester.pump(const Duration(milliseconds: 500)); // 4.5 s
      }
      expect(c.toasts, hasLength(2));
      expect(c.expanded, isTrue);
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('a tap elsewhere folds the spread stack; each timer goes on from where it paused', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c));
      c.show('Moved to Study', undo: () {}); // Undo toasts last 5 s
      await tester.pump(const Duration(milliseconds: 50));
      c.show('Moved to Work', undo: () {});
      for (var i = 0; i < 35; i++) {
        await tester.pump(const Duration(milliseconds: 100)); // 3.5 s of the 5 s
      }
      await tester.tap(find.text('Moved to Work'));
      await tester.pump();
      expect(c.expanded, isTrue);
      await tester.pump(const Duration(seconds: 4));
      expect(c.toasts, hasLength(2), reason: 'spread: nothing times out');
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      expect(c.expanded, isFalse);
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(c.toasts, isEmpty, reason: 'about 1.5 s was left, not a fresh 5 s');
    });

    testWidgets('glass capsule blurs; reduce transparency → solid, no blur', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c));
      c.show('Settings saved');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(BackdropFilter), findsOneWidget);
      c.hideAll();
      await tester.pumpAndSettle();

      final s = GlassToasts();
      await tester.pumpWidget(_app(s, reduceTransparency: true));
      s.show('Settings saved');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Settings saved'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      s.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('stacked toasts overlap, so each card does its own backdrop read', (tester) async {
      // Flutter: filters that overlap must not share a backdrop key (one
      // shared read means the front card would not blur the cards behind it).
      // Even under an ancestor BackdropGroup, no card joins a shared read.
      final c = GlassToasts();
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          theme: _theme(false),
          builder: (context, child) => BackdropGroup(child: ToastHost(controller: c, child: child!)),
          home: const Scaffold(body: SizedBox.expand()),
        ),
      ));
      c.show('Moved to Study', undo: () {});
      await tester.pump(const Duration(milliseconds: 50));
      c.show('Moved to Work', undo: () {});
      await tester.pump(const Duration(milliseconds: 50));
      c.show('Moved to Home', undo: () {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.toasts, hasLength(3));
      final filters = tester.renderObjectList<RenderBackdropFilter>(find.byType(BackdropFilter)).toList();
      expect(filters.length, greaterThanOrEqualTo(2), reason: 'the stacked cards are glass too');
      for (final f in filters) {
        expect(f.backdropKey, isNull);
      }
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('a solid ToastAnchor (open sheet) lifts the toast and makes it solid', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(
        c,
        home: const Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ToastAnchor(solid: true, child: SizedBox(height: 200, width: double.infinity)),
          ),
        ),
      ));
      c.show('Settings saved');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(BackdropFilter), findsNothing);
      final screenH = tester.getSize(find.byType(ToastHost)).height;
      final toastBottom = tester.getRect(find.text('Settings saved')).bottom;
      expect(toastBottom, lessThan(screenH - 200), reason: 'sits above the sheet top edge');
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('reduced motion: fades only, timer and Undo still work', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c, disableAnimations: true));
      c.show('Settings saved');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Settings saved'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 3300));
      expect(c.toasts, isEmpty);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(find.text('Settings saved'), findsNothing);
    });

    testWidgets('TalkBack: an Undo toast never auto-dismisses', (tester) async {
      final c = GlassToasts();
      await tester.pumpWidget(_app(c, accessibleNavigation: true));
      c.show('Moved to Study', undo: () {});
      await tester.pump();
      await tester.pump(const Duration(seconds: 10));
      expect(c.toasts, hasLength(1));
      c.hideAll();
      await tester.pumpAndSettle();
    });

    testWidgets('TalkBack hears every toast; errors assertively', (tester) async {
      final events = <Map<Object?, Object?>>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility,
        (message) async {
          events.add(message as Map<Object?, Object?>);
          return null;
        },
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, null));
      final c = GlassToasts();
      await tester.pumpWidget(_app(c));
      final undo = c.show('Moved to Study', undo: () {});
      c.show('Couldn’t reach OpenAI'); // waits behind the Undo
      await tester.pump();
      undo.dismiss();
      await tester.pump(GlassToasts.queueDelay);
      await tester.pump();
      final announces = events.where((e) => e['type'] == 'announce').toList();
      expect(announces, hasLength(2));
      final data0 = announces[0]['data']! as Map;
      final data1 = announces[1]['data']! as Map;
      expect(data0['message'], 'Moved to Study. Undo available');
      expect(data1['message'], 'Couldn’t reach OpenAI');
      expect(data1['assertiveness'], 1);
      c.hideAll();
      await tester.pumpAndSettle();
    });
  });
}
