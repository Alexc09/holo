// Emulator QA rows T8 and T13 (2026-11-21), on the real app (router +
// screens) through the screens harness.
// T8: on the Summary tab, hold a word (toolbar "Copy / Share / Select all /
//     Read aloud"), then Back closed the whole recording page, and a tap
//     elsewhere left the word highlighted. Cause: the summary's plain
//     SelectionArea never told the page about its selection, so Back went
//     straight to the page's PopScope, and a SelectableRegion only drops its
//     selection on an outside tap on the web. Now Back or a tap outside only
//     clears it (FEATURES.md); a second Back leaves.
// T13: the transcript's line select bar said "Select all" with every line
//     picked (a tap then deselects). Home's bar already said "Deselect all";
//     both now read the label from one place (selectAllLabel).
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/transcription/screens/recording_select_bar.dart';
import 'package:holo/features/transcription/screens/transcript_viewer_screen.dart';
import 'package:holo/features/transcription/widgets/editable_segment_tile.dart';
import 'package:holo/features/transcription/widgets/summary_tab.dart';

import 'screens/harness.dart';

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
  }
}

/// Home, then the recording page pushed on top (so Back has somewhere to go).
Future<ScreenHarness> _open(WidgetTester tester, RecordingTab tab) async {
  final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
  h.router.push(HoloRoutes.transcript('r1', tab: tab));
  await h.settle(1200);
  return h;
}

bool get _onPage => find.byType(TranscriptViewerScreen).evaluate().isNotEmpty;

Finder get _summaryRegion => find.descendant(of: find.byType(SummaryTab), matching: find.byType(SelectableRegion)).first;

/// Some summary text is highlighted.
bool _hasSelection(WidgetTester tester) => find
    .descendant(of: _summaryRegion, matching: find.byType(RichText))
    .evaluate()
    .any((e) => (e.renderObject! as RenderParagraph).selections.any((s) => !s.isCollapsed));

bool get _toolbarUp => find.byType(AdaptiveTextSelectionToolbar).evaluate().isNotEmpty;

/// Holds a word of the summary's overview until the toolbar shows.
Future<void> _holdWord(ScreenHarness h, WidgetTester tester) async {
  final words = find.descendant(of: _summaryRegion, matching: find.byType(RichText)).first;
  await tester.longPressAt(tester.getRect(words).topLeft + const Offset(24, 10));
  await h.settle(600);
  expect(_hasSelection(tester), isTrue, reason: 'the hold should pick a word (the trigger)');
  expect(_toolbarUp, isTrue, reason: 'the hold should show the text toolbar');
}

void main() {
  group('T8 · a summary word selection', () {
    testWidgets('Back clears it and stays; a second Back leaves', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, RecordingTab.summary);
        await _holdWord(h, tester);

        await tester.binding.handlePopRoute();
        await h.settle(800);
        expect(_onPage, isTrue, reason: 'Back closed the recording page instead of clearing the selection');
        expect(_hasSelection(tester), isFalse);
        expect(_toolbarUp, isFalse);

        await tester.binding.handlePopRoute();
        await h.settle(1000);
        expect(_onPage, isFalse, reason: 'with nothing selected, Back leaves the page');
      });
    });

    testWidgets('a tap outside the text clears it and the toolbar', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, RecordingTab.summary);
        await _holdWord(h, tester);

        // The "Key points" heading under the overview: outside the text,
        // not a button, and clear of the toolbar above the word.
        await tester.tapAt(tester.getCenter(find.text('Key points')));
        await h.settle(600);
        expect(_hasSelection(tester), isFalse, reason: 'the word stayed highlighted after a tap elsewhere');
        expect(_toolbarUp, isFalse);
        expect(_onPage, isTrue);
      });
    });
  });

  testWidgets('T13 · the line select bar says "Deselect all" once every line is picked', (tester) async {
    await _run(tester, () async {
      final h = await _open(tester, RecordingTab.transcript);
      // On the row's padding: the text's own hold uses the wall clock.
      await tester.longPressAt(tester.getRect(find.byType(EditableSegmentTile).first).topRight + const Offset(-4, 4));
      await h.settle(600);
      final bar = find.byType(RecordingSelectBar);
      expect(find.descendant(of: bar, matching: find.text('Select all')), findsOneWidget);

      await h.tap(find.descendant(of: bar, matching: find.text('Select all')));
      expect(find.descendant(of: bar, matching: find.text('Deselect all')), findsOneWidget,
          reason: 'every line is picked, so the button now deselects');

      await h.tap(find.descendant(of: bar, matching: find.text('Deselect all')));
      expect(find.textContaining('0 lines selected'), findsOneWidget);
      expect(find.descendant(of: bar, matching: find.text('Select all')), findsOneWidget);
    });
  });
}
