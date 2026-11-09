// D16: on a long transcript, a long scroll towards one end offers a small
// round glass button that jumps there ("Jump to top" / "Jump to bottom").
// Short transcripts never show it, programmatic scrolls (a citation glide)
// don't either, it hides itself after scrolling stops or once tapped, it
// jumps without animating under reduce motion, and it sits bottom-left in RTL.
// A tap animates the whole way (300 ms a screen, never over 1 s), lands on a
// lazy list's real end, stops at a touch, and never builds thousands of rows
// in one frame.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/router/holo_routes.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/full_screen_overlay.dart' show HoloPressable;
import 'package:vesper/core/widgets/glass_surface.dart';
import 'package:vesper/features/transcription/widgets/editable_segment_tile.dart';
import 'package:vesper/features/transcription/widgets/jump_to_end.dart';
import 'package:vesper/features/transcription/widgets/transcript_tab.dart';

import 'screens/harness.dart';

const _bottom = 'Jump to bottom';
const _top = 'Jump to top';

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
  }
}

Future<ScreenHarness> _open(WidgetTester tester, String id, {bool reduced = false, int? segment}) =>
    ScreenHarness.pump(
      tester,
      theme: HoloThemeId.light,
      reducedMotion: reduced,
      route: HoloRoutes.transcript(id, tab: RecordingTab.transcript, segment: segment),
    );

Finder get _list => find.descendant(of: find.byType(TranscriptTab), matching: find.byType(Scrollable)).first;

ScrollPosition _pos(WidgetTester tester) => tester.state<ScrollableState>(_list).position;

/// The button's label while it shows (takes taps), else null.
Finder get _glass => find.descendant(of: find.byType(JumpToEnd), matching: find.byType(GlassSurface)).last;

String? _shown() {
  final gate = find.ancestor(of: _glass, matching: find.byType(IgnorePointer)).evaluate().first.widget as IgnorePointer;
  if (gate.ignoring) return null;
  return (find.ancestor(of: _glass, matching: find.byType(HoloPressable)).evaluate().first.widget as HoloPressable).semanticLabel;
}

double _opacity(WidgetTester tester) => tester.widget<GlassSurface>(_glass).opacity;

/// A slow drag of [dy] px (negative: finger up, so the list scrolls down)
/// that stops before lifting, so no fling follows. [during] runs every step.
Future<void> _drag(WidgetTester tester, double dy, {void Function()? during, Finder? on}) async {
  final g = await tester.startGesture(tester.getCenter(on ?? find.byType(TranscriptTab)));
  final steps = (dy.abs() / 20).ceil();
  for (var i = 0; i < steps; i++) {
    await g.moveBy(Offset(0, dy.sign * 20));
    await tester.pump(const Duration(milliseconds: 16));
    during?.call();
  }
  await tester.pump(const Duration(milliseconds: 120));
  await g.up();
  await tester.pump(const Duration(milliseconds: 50));
}

/// Taps [label] and pumps 16 ms frames until the list rests: the offset
/// after each frame and how long the glide ran.
Future<({List<double> offsets, Duration took})> _tapAndWatch(WidgetTester tester, ScrollPosition p, String label) async {
  final offsets = <double>[p.pixels];
  await tester.tap(find.bySemanticsLabel(label));
  var took = Duration.zero;
  for (var i = 0; i < 120; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    offsets.add(p.pixels);
    if (p.isScrollingNotifier.value) took = Duration(milliseconds: 16 * (i + 1));
    if (i > 2 && !p.isScrollingNotifier.value) break;
  }
  return (offsets: offsets, took: took);
}

/// The distinct offsets the list passed through (whole pixels).
int _distinct(List<double> offsets) => offsets.map((o) => o.round()).toSet().length;

void main() {
  test('the glide runs 300 ms for a screen or less, longer for longer, never over 1 s', () {
    expect(JumpToEnd.glideFor(.2), const Duration(milliseconds: 300));
    expect(JumpToEnd.glideFor(1), const Duration(milliseconds: 300));
    expect(JumpToEnd.glideFor(4), const Duration(milliseconds: 600));
    expect(JumpToEnd.glideFor(11), const Duration(milliseconds: 995));
    expect(JumpToEnd.glideFor(150), JumpToEnd.maxGlide);
    expect(JumpToEnd.maxGlide, const Duration(milliseconds: 1000));
  });

  testWidgets('a short transcript never shows the button', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r1');
      final seen = <String?>{};
      await _drag(tester, -1600, during: () => seen.add(_shown()));
      await h.settle(400);
      await _drag(tester, 1600, during: () => seen.add(_shown()));
      seen.add(_shown());
      expect(seen, {null});
      expect(_opacity(tester), 0);
    });
  });

  testWidgets('a long drag down shows Jump to bottom; a tap glides to the end and hides it', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r-lecture');
      expect(_shown(), isNull, reason: 'hidden at rest');
      expect(_opacity(tester), 0);
      // Half the run is not enough.
      await _drag(tester, -600);
      expect(_shown(), isNull);
      await _drag(tester, -1000);
      expect(_shown(), _bottom);
      await h.settle(300);
      expect(_opacity(tester), 1);

      final p = _pos(tester);
      final start = p.pixels;
      final screen = p.viewportDimension;
      final (:offsets, :took) = await _tapAndWatch(tester, p, _bottom);
      await h.settle(300);

      // The whole way animates: many frames in between, the first a small
      // step (no jump to near the end), always forwards.
      expect(p.maxScrollExtent - start, greaterThan(50 * screen), reason: 'a long way: the 900-line lecture');
      expect(_distinct(offsets), greaterThan(40), reason: 'passes through many offsets');
      expect(offsets[1] - start, lessThan(screen), reason: 'starts slowly: ${offsets.take(4)}');
      for (var i = 1; i < offsets.length; i++) {
        expect(offsets[i], greaterThanOrEqualTo(offsets[i - 1] - .5), reason: 'frame $i went backwards');
      }
      expect(took, lessThanOrEqualTo(JumpToEnd.maxGlide + const Duration(milliseconds: 50)));
      expect(took, greaterThanOrEqualTo(const Duration(milliseconds: 900)), reason: 'a long way takes the full second');
      expect(p.pixels, closeTo(p.maxScrollExtent, 1));
      expect(_shown(), isNull);
      expect(_opacity(tester), 0);
    });
  });

  testWidgets('a long drag up shows Jump to top, and a reversal swaps it', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r-lecture');
      // A programmatic jump to the middle shows nothing.
      await h.jumpScroll(_pos(tester).maxScrollExtent / 2, scrollable: _list);
      expect(_shown(), isNull);
      await _drag(tester, 1600);
      expect(_shown(), _top);
      // Scroll back down a little: it now points down.
      await _drag(tester, -120);
      expect(_shown(), _bottom);
      await tester.tap(find.bySemanticsLabel(_bottom));
      await h.settle(1300);
      final p = _pos(tester);
      expect(p.pixels, closeTo(p.maxScrollExtent, 1));
    });
  });

  testWidgets('it hides by itself about 1.6 s after scrolling stops', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r-lecture');
      await _drag(tester, -1600);
      expect(_shown(), _bottom);
      await h.settle(1000);
      expect(_shown(), _bottom, reason: 'still there 1 s after');
      await h.settle(1200);
      expect(_shown(), isNull);
      expect(_opacity(tester), 0);
    });
  });

  testWidgets('a citation jump to a far line does not show it', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r-lecture', segment: 300);
      final seen = <String?>{_shown()};
      for (var i = 0; i < 40; i++) {
        await h.settle(50);
        seen.add(_shown());
      }
      expect(_pos(tester).pixels, greaterThan(5000), reason: 'the glide reached the cited line');
      expect(seen, {null});
    });
  });

  testWidgets('with reduce motion on, a tap jumps instead of animating', (tester) async {
    await _run(tester, () async {
      await _open(tester, 'r-lecture', reduced: true);
      await _drag(tester, -1600);
      expect(_shown(), _bottom);
      final p = _pos(tester);
      // Frame by frame, an animation passes through many offsets; a jump
      // lands in one (plus a correction or two as the lazy list measures
      // its last rows).
      final offsets = <double>{};
      await tester.tap(find.bySemanticsLabel(_bottom));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        offsets.add(p.pixels.roundToDouble());
      }
      expect(offsets.length, lessThanOrEqualTo(3), reason: '$offsets');
      expect(p.pixels, closeTo(p.maxScrollExtent, 1));
      expect(_shown(), isNull);
    });
  });

  testWidgets('a touch during the glide stops it where it is', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, 'r-lecture');
      await _drag(tester, -1600);
      expect(_shown(), _bottom);
      final p = _pos(tester);
      await tester.tap(find.bySemanticsLabel(_bottom));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(p.isScrollingNotifier.value, isTrue, reason: 'still gliding');
      final g = await tester.startGesture(tester.getCenter(find.byType(TranscriptTab)));
      await tester.pump(const Duration(milliseconds: 16));
      final held = p.pixels;
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(p.pixels, held, reason: 'the finger holds the list');
      await g.up();
      await h.settle(1200);
      expect(p.pixels, closeTo(held, 1), reason: 'no glide or follow resumes after the touch');
      expect(p.maxScrollExtent - p.pixels, greaterThan(10 * p.viewportDimension));
    });
  });

  testWidgets('no overflow at 2.0x text', (tester) async {
    await _run(tester, () async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = await _open(tester, 'r-lecture');
      await _drag(tester, -1600);
      await h.settle(300);
      expect(_shown(), _bottom);
      expect(tester.takeException(), isNull);
      final button = tester.getRect(find.bySemanticsLabel(_bottom));
      final screen = tester.getRect(find.byType(TranscriptTab));
      expect(screen.contains(button.topLeft) && screen.contains(button.bottomRight), isTrue);
    });
  });

  group('glide on a plain lazy list', () {
    var built = 0;

    Future<ScrollPosition> pumpList(WidgetTester tester, {required int count, Widget Function(int)? row}) async {
      final c = ScrollController();
      addTearDown(c.dispose);
      built = 0;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: JumpToEnd(
          controller: c,
          bottom: 16,
          // No itemExtent: the list only estimates its length.
          child: ListView.builder(
            controller: c,
            itemCount: count,
            itemBuilder: (_, i) {
              built++;
              return row?.call(i) ?? SizedBox(height: 40.0 + (i * 37) % 90, child: Text('Line $i'));
            },
          ),
        ),
      ));
      return c.position;
    }

    testWidgets('a short way still takes 300 ms', (tester) async {
      final p = await pumpList(tester, count: 40, row: (i) => SizedBox(height: 60, child: Text('Line $i')));
      await _drag(tester, -1500, on: find.byType(ListView));
      expect(_shown(), _bottom);
      final left = p.maxScrollExtent - p.pixels;
      expect(left, lessThan(p.viewportDimension), reason: 'under a screen to go');
      final (:offsets, :took) = await _tapAndWatch(tester, p, _bottom);
      expect(took, greaterThanOrEqualTo(const Duration(milliseconds: 250)));
      expect(took, lessThanOrEqualTo(const Duration(milliseconds: 350)));
      expect(_distinct(offsets), greaterThan(10));
      expect(p.pixels, closeTo(p.maxScrollExtent, 1));
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('2,000 transcript lines: under 1 s, lands on the real end, no frame builds thousands of rows',
        (tester) async {
      // Real transcript rows of 1 to 5 lines, so the estimate is off until
      // the last rows are built.
      const words = 'so slow-wave sleep is where memory replay really starts to matter for the exam ';
      final p = await pumpList(tester, count: 2000, row: (i) {
        // The first 300 are one line: the estimate at the top is far short.
        final text = words * (i < 300 ? 1 : 1 + (i * 7) % 5);
        return EditableSegmentTile(
          segment: TranscriptSegment(
            id: i, transcriptId: 't', speakerId: 's${i % 3}', speakerLabel: 'S${i % 3}',
            startMs: i * 9000, endMs: i * 9000 + 8000, segmentText: text, orderIndex: i,
          ),
          speakerColor: const Color(0xFF6A5AE0),
          editMode: false,
          selectMode: false,
          isSelected: false,
          searchQuery: '',
          onTapTimestamp: () {},
          onToggleSelect: () {},
          onTextEdited: (_) {},
          onSpeakerTap: () {},
        );
      });
      await _drag(tester, -1600, on: find.byType(ListView));
      expect(_shown(), _bottom);
      final estimate = p.maxScrollExtent;

      final offsets = <double>[p.pixels];
      final rows = <int>[];
      final frameMs = <int>[];
      await tester.tap(find.bySemanticsLabel(_bottom));
      var took = Duration.zero;
      for (var i = 0; i < 120; i++) {
        built = 0;
        final sw = Stopwatch()..start();
        await tester.pump(const Duration(milliseconds: 16));
        frameMs.add(sw.elapsedMilliseconds);
        rows.add(built);
        offsets.add(p.pixels);
        if (p.isScrollingNotifier.value) took = Duration(milliseconds: 16 * (i + 1));
        if (i > 2 && !p.isScrollingNotifier.value) break;
      }
      // Rest a few frames: it stays exactly at the end.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final sorted = [...frameMs]..sort();
      // ignore: avoid_print
      print('2,000 rows: ${offsets.length - 1} frames, took ${took.inMilliseconds} ms, '
          'rows built per frame max ${rows.reduce((a, b) => a > b ? a : b)} (total ${rows.fold(0, (a, b) => a + b)}), '
          'frame wall ms max ${sorted.last} median ${sorted[sorted.length ~/ 2]}, '
          'estimated end ${estimate.round()} → real ${p.maxScrollExtent.round()}');

      expect(took, lessThanOrEqualTo(JumpToEnd.maxGlide + const Duration(milliseconds: 50)));
      expect(_distinct(offsets), greaterThan(40));
      expect(p.pixels, closeTo(p.maxScrollExtent, .5), reason: 'exactly at the real end');
      // No snap at the landing: the last moves keep slowing down (a changing
      // estimate only bends the rest of the way) and the final one is small.
      final steps = [for (var i = 1; i < offsets.length; i++) offsets[i] - offsets[i - 1]];
      final last = steps.where((d) => d > 0).toList().reversed.take(10).toList().reversed.toList();
      for (var i = 1; i < last.length; i++) {
        expect(last[i], lessThanOrEqualTo(last[i - 1] * 1.25 + 2), reason: 'a spike near the end: $last');
      }
      expect(last.last, lessThan(50), reason: '$last');
      // Rows build as they pass, spread over the frames: never most of the
      // list in one frame (jumping close first used to build them all at once).
      expect(rows.reduce((a, b) => a > b ? a : b), lessThan(200), reason: '$rows');
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('placement', () {
    Future<Rect> place(WidgetTester tester, TextDirection dir) async {
      final c = ScrollController();
      addTearDown(c.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Directionality(
          textDirection: dir,
          child: JumpToEnd(
            controller: c,
            bottom: 16,
            child: ListView.builder(controller: c, itemCount: 300, itemExtent: 60, itemBuilder: (_, i) => Text('Line $i')),
          ),
        ),
      ));
      await _drag(tester, -1600, on: find.byType(ListView));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_shown(), _bottom);
      final rect = tester.getRect(find.bySemanticsLabel(_bottom));
      await tester.pump(const Duration(seconds: 3));
      return rect;
    }

    testWidgets('bottom-right in LTR, bottom-left in RTL', (tester) async {
      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      final ltr = await place(tester, TextDirection.ltr);
      expect(ltr.right, closeTo(size.width - 16, .5));
      expect(ltr.bottom, closeTo(size.height - 16, .5));
      final rtl = await place(tester, TextDirection.rtl);
      expect(rtl.left, closeTo(16, .5));
      expect(rtl.bottom, closeTo(size.height - 16, .5));
    });
  });
}
