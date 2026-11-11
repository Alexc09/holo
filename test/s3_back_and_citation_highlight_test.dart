// Issues C and D on the recording page:
// C: the top-left back arrow, tapped at its real position, leaves the
//    page (it used to only unfocus a tapped transcript line, with nothing
//    to see, so the first tap "did nothing").
// D: a chat citation marks the cited line: one 300 ms pulse once the line
//    has glided into place (it used to run out during the tab fade and the
//    glide), then the design's faint `.is-deep` wash stays on that line.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/quiet_tabs.dart';
import 'package:holo/features/chat/screens/chat_screen.dart';
import 'package:holo/features/chat/widgets/chat_composer.dart';
import 'package:holo/features/home/screens/home_screen.dart';
import 'package:holo/features/transcription/screens/transcript_viewer_screen.dart';
import 'package:holo/features/transcription/widgets/editable_segment_tile.dart';

import 'screens/harness.dart';

/// The back arrow's position: (84, 212) px on a 1080-wide screen.
const _backAt = Offset(84 / kDpr, 212 / kDpr);

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
  }
}

/// Home, then the recording page pushed on top (so Back has somewhere to go).
Future<ScreenHarness> _open(WidgetTester tester, String id, RecordingTab tab, {bool reduced = false}) async {
  final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, reducedMotion: reduced);
  h.router.push(HoloRoutes.transcript(id, tab: tab));
  await h.settle(1200);
  return h;
}

bool get _onPage => find.byType(TranscriptViewerScreen).evaluate().isNotEmpty;

EditableText? get _focusedField =>
    FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>();

Finder _row(int orderIndex) =>
    find.byWidgetPredicate((w) => w is EditableSegmentTile && w.segment.orderIndex == orderIndex);

/// The row's background (its `AnimatedContainer`), or null when it has none.
Color? _wash(WidgetTester tester, int orderIndex) {
  final box = tester.widget<AnimatedContainer>(
    find.descendant(of: _row(orderIndex), matching: find.byType(AnimatedContainer)).first,
  );
  return (box.decoration as BoxDecoration?)?.color;
}

/// Opacity of the pulse layer over the row (0 when it isn't pulsing).
double _pulse(WidgetTester tester, int orderIndex) {
  final boxes = find.descendant(of: _row(orderIndex), matching: find.byType(DecoratedBox));
  for (final e in boxes.evaluate()) {
    final w = e.widget as DecoratedBox;
    if (w.position == DecorationPosition.foreground) return (w.decoration as BoxDecoration).color?.a ?? 0;
  }
  return 0;
}

/// One 50 ms frame, letting async work run (as the harness's settle does).
Future<void> _frame(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
  await tester.pump(const Duration(milliseconds: 50));
}

/// Taps the chat source whose semantics label matches [label].
Future<void> _openSource(ScreenHarness h, WidgetTester tester, String label) async {
  final chat = find.descendant(of: find.byType(ChatTab), matching: find.byType(Scrollable)).first;
  await h.jumpScroll(100000, scrollable: chat);
  var source = find.bySemanticsLabel(RegExp(label));
  for (var i = 0; i < 20 && source.evaluate().isEmpty; i++) {
    final p = tester.state<ScrollableState>(chat).position;
    await h.jumpScroll(p.pixels - 300, scrollable: chat);
    source = find.bySemanticsLabel(RegExp(label));
  }
  expect(source, findsWidgets);
  await Scrollable.ensureVisible(source.last.evaluate().first, alignment: .5);
  await h.settle(400);
  await tester.tap(source.last, warnIfMissed: false);
}

void main() {
  group('C · the back arrow', () {
    testWidgets('a tap at its visual position leaves the page', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r1', RecordingTab.transcript);
        // The 48 dp target is under the glyph.
        expect(tester.getRect(find.bySemanticsLabel('Back')).contains(_backAt), isTrue);
        await tester.tapAt(_backAt);
        await h.settle(1000);
        expect(_onPage, isFalse);
        expect(find.byType(HomeScreen), findsOneWidget);
      });
    });

    // A tap on a line (to seek) focuses its
    // read-only SelectableText, and Back then only dropped that focus.
    for (final system in [false, true]) {
      testWidgets('after tapping a transcript line, one ${system ? 'system Back' : 'tap'} leaves the page', (tester) async {
        await _run(tester, () async {
          final h = await _open(tester, 'r1', RecordingTab.transcript);
          final text = find.descendant(of: find.byType(EditableSegmentTile).at(1), matching: find.byType(SelectableText));
          await tester.tapAt(tester.getCenter(text));
          await h.settle(600);
          expect(_focusedField?.readOnly, isTrue, reason: 'the tap should focus the read-only line (the trigger)');
          if (system) {
            await tester.binding.handlePopRoute();
          } else {
            await tester.tapAt(_backAt);
          }
          await h.settle(1000);
          expect(_onPage, isFalse, reason: 'Back was swallowed by the line focus');
          expect(find.byType(HomeScreen), findsOneWidget);
        });
      });
    }

    // A1: Back closes the keyboard first; once it is hidden (Android's own
    // Back hides it and leaves the cursor in the box), the next Back or ←
    // leaves at once instead of only dropping the cursor.
    for (final system in [false, true]) {
      final how = system ? 'system Back' : 'tap on ←';
      testWidgets('composer focused with the keyboard up: the first $how closes it, the second leaves', (tester) async {
        await _run(tester, () async {
          final h = await _open(tester, 'r1', RecordingTab.chat);
          await tester.tap(find.descendant(of: find.byType(ChatComposer), matching: find.byType(TextField)));
          await h.settle(400);
          expect(_focusedField?.readOnly, isFalse);
          tester.view.viewInsets = FakeViewPadding(bottom: 300 * kDpr);
          addTearDown(tester.view.resetViewInsets);
          await h.settle(200);
          system ? await tester.binding.handlePopRoute() : await tester.tapAt(_backAt);
          await h.settle(600);
          expect(_onPage, isTrue);
          expect(_focusedField, isNull);
          tester.view.resetViewInsets(); // the keyboard goes with the focus
          await h.settle(200);
          system ? await tester.binding.handlePopRoute() : await tester.tapAt(_backAt);
          await h.settle(1000);
          expect(_onPage, isFalse);
        });
      });

      testWidgets('composer focused, keyboard already hidden: one $how leaves', (tester) async {
        await _run(tester, () async {
          final h = await _open(tester, 'r1', RecordingTab.chat);
          await tester.tap(find.descendant(of: find.byType(ChatComposer), matching: find.byType(TextField)));
          await h.settle(400);
          expect(_focusedField?.readOnly, isFalse, reason: 'the cursor stays in the box (the trigger)');
          system ? await tester.binding.handlePopRoute() : await tester.tapAt(_backAt);
          await h.settle(1000);
          expect(_onPage, isFalse, reason: 'Back only dropped the cursor');
          expect(find.byType(HomeScreen), findsOneWidget);
        });
      });
    }
  });

  group('D · a chat citation highlights its line', () {
    testWidgets('it pulses once the line is in place, then keeps the faint wash; Back returns to Chat', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r-longchat', RecordingTab.chat);
        final wash = tester.element(find.byType(ChatTab)).holo.accent.withValues(alpha: .06);
        const line = 6;
        await _openSource(h, tester, r'^Source 1: 3:59');

        // Frame by frame for 1.5 s: the pulse must show, and only once the
        // line has landed (not during the tab fade or while the list moves).
        var peak = 0.0;
        double? pulsedAt;
        for (var i = 0; i < 30; i++) {
          await _frame(tester);
          if (_row(line).evaluate().isEmpty) continue;
          final p = _pulse(tester, line);
          if (p > 0) pulsedAt ??= tester.getRect(_row(line)).top;
          if (p > peak) peak = p;
        }
        expect(peak, greaterThan(.1), reason: 'no visible pulse on the cited line');
        final rest = tester.getRect(_row(line)).top;
        expect(rest, greaterThanOrEqualTo(tester.getRect(find.byType(QuietTabs)).bottom));
        expect(pulsedAt, closeTo(rest, 1), reason: 'pulsed at $pulsedAt, before the line landed at $rest');

        // The pulse is over; the line keeps the design's accent 6 % wash.
        expect(_pulse(tester, line), 0);
        expect(_wash(tester, line), wash);
        expect(_wash(tester, line + 1), isNot(wash));

        // Back after a citation returns to Chat.
        await tester.tapAt(_backAt);
        await h.settle(800);
        expect(_onPage, isTrue);
        expect(find.byType(ChatComposer), findsOneWidget);

        // Another citation moves the mark to its own line.
        await _openSource(h, tester, r'^Source 1: 0:31');
        await h.settle(1500);
        expect(_wash(tester, 1), wash);
        expect(_row(line).evaluate().isEmpty || _wash(tester, line) != wash, isTrue);
      });
    });

    testWidgets('reduced motion: the wash shows, nothing pulses', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, 'r-longchat', RecordingTab.chat, reduced: true);
        final wash = tester.element(find.byType(ChatTab)).holo.accent.withValues(alpha: .06);
        await _openSource(h, tester, r'^Source 1: 3:59');
        for (var i = 0; i < 30; i++) {
          await _frame(tester);
          if (_row(6).evaluate().isNotEmpty) expect(_pulse(tester, 6), 0);
        }
        expect(_wash(tester, 6), wash);
      });
    });
  });
}
