// Q1 end-to-end bugs on the recording page and chat (S2): regression tests
// on the real app (router + screens) through the screens harness.
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/router/holo_routes.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/utils/duration_formatter.dart';
import 'package:vesper/core/widgets/quiet_tabs.dart';
import 'package:vesper/features/chat/screens/chat_screen.dart';
import 'package:vesper/features/home/widgets/home_formatting.dart';
import 'package:vesper/features/transcription/widgets/audio_player_bar.dart';
import 'package:vesper/features/transcription/widgets/editable_segment_tile.dart';
import 'package:vesper/features/transcription/widgets/summary_tab.dart';
import 'package:vesper/features/transcription/widgets/transcript_tab.dart';

import 'screens/harness.dart';

Finder get _summaryList => find.ancestor(of: find.byType(SummaryTab), matching: find.byType(Scrollable)).first;

Finder _list(Type tab) => find.descendant(of: find.byType(tab), matching: find.byType(Scrollable)).first;

Finder _row(int orderIndex) =>
    find.byWidgetPredicate((w) => w is EditableSegmentTile && w.segment.orderIndex == orderIndex);

/// The row's top must sit below the sticky tabs and their 16 dp fade, and
/// its bottom above the screen's bottom edge.
void _expectFullyVisible(WidgetTester tester, int orderIndex) {
  expect(_row(orderIndex), findsOneWidget, reason: 'row $orderIndex should be built');
  final row = tester.getRect(_row(orderIndex));
  final tabs = tester.getRect(find.byType(QuietTabs));
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
  expect(row.top, greaterThanOrEqualTo(tabs.bottom + 16), reason: 'row $orderIndex top $row is under the tabs $tabs');
  expect(row.bottom, lessThanOrEqualTo(screen.height), reason: 'row $orderIndex is below the screen');
  // Nothing of the header peeks out between the mini-player and the tabs:
  // either the mini-player is hidden or the tabs are pinned right under it.
  final mini = find.ancestor(of: find.byType(MiniPlayer), matching: find.byType(AnimatedOpacity)).first;
  if (tester.widget<AnimatedOpacity>(mini).opacity > 0) {
    expect(tabs.top, closeTo(tester.getRect(find.byType(MiniPlayer)).bottom, 1), reason: 'header peeks under the mini-player');
  }
}

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
  }
}

void main() {
  // #4: Chat › tap a source while the header is collapsed (chat scrolled to
  // the bottom) → the cited line shows fully below the tabs.
  for (final (reduced, visitTranscript, label, line) in [
    (true, false, r'^Source 1: 3:59', 6),
    (false, false, r'^Source 1: 3:59', 6),
    (false, true, r'^Source 1: 3:59', 6),
    (false, true, r'^Source 1: 0:31', 1),
    (true, true, r'^Source 1: 0:31', 1),
  ]) {
    testWidgets('#4 a chat source opens line $line fully below the tabs '
        '(reduced motion: $reduced, transcript seen first: $visitTranscript)', (tester) async {
      await _run(tester, () async {
        final h = await ScreenHarness.pump(
          tester,
          theme: HoloThemeId.light,
          reducedMotion: reduced,
          route: HoloRoutes.transcript('r-longchat', tab: RecordingTab.chat),
        );
        await h.settle(1200);
        if (visitTranscript) {
          // Read the transcript to its end first: the jump back then glides up.
          await h.tapText('Transcript', settleMs: 800);
          await h.jumpScroll(100000, scrollable: _list(TranscriptTab));
          await h.tapText('Chat', settleMs: 800);
        }
        await h.jumpScroll(100000, scrollable: _list(ChatTab));
        var source = find.bySemanticsLabel(RegExp(label));
        for (var i = 0; i < 20 && source.evaluate().isEmpty; i++) {
          final p = tester.state<ScrollableState>(_list(ChatTab)).position;
          await h.jumpScroll(p.pixels - 300, scrollable: _list(ChatTab));
          source = find.bySemanticsLabel(RegExp(label));
        }
        expect(source, findsWidgets);
        // Mid-screen, clear of the composer.
        await Scrollable.ensureVisible(source.last.evaluate().first, alignment: .5);
        await h.settle(400);
        await h.tap(source.last, settleMs: 1500);
        _expectFullyVisible(tester, line);
      });
    });
  }

  // #5: Home search hit deep link, in a long and a short transcript (the
  // short one can't scroll the header fully away). Not its last line: there
  // the only offset that shows it whole is the end, with the tags peeking.
  for (final (id, idx) in [('r-lecture', 1), ('r-lecture', 40), ('r-lecture', 150), ('r-emptychat', 1), ('r-emptychat', 2), ('r1', 5)]) {
    testWidgets('#5 a search hit opens line $idx of $id fully below the tabs', (tester) async {
      await _run(tester, () async {
        final h = await ScreenHarness.pump(
          tester,
          theme: HoloThemeId.light,
          route: HoloRoutes.transcript(id, segment: idx, query: 'the'),
        );
        await h.settle(1500);
        _expectFullyVisible(tester, idx);
      });
    });
  }

  // #11: Regenerate while scrolled down the summary: the page shrinks to
  // the "Rewriting" card, and the header must follow the list (no blank
  // gap above the card).
  testWidgets('#11 the summary card follows the header after Regenerate', (tester) async {
    await _run(tester, () async {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r1', tab: RecordingTab.summary),
      );
      await h.settle(800);
      await h.jumpScroll(100000, scrollable: _summaryList);
      final t = await tester.runAsync(() => h.db.getTranscriptForRecording('r1'));
      await tester.runAsync(() => h.db.markSummaryRunning(t!.id));
      await h.settle(1200);
      final card = find.text('Rewriting your summary');
      expect(card, findsOneWidget);
      // The card sits right under the tabs' 16 dp fade plus the panel's
      // 16 dp top padding (and the card's own inset), not a screen lower.
      final tabs = tester.getRect(find.byType(QuietTabs));
      final top = tester.getRect(card).top;
      expect(top - tabs.bottom, lessThan(140), reason: 'blank gap above the card: ${top - tabs.bottom}');
    });
  });

  // #15: one length, rounded the same way, on Home, in the page's meta line
  // and at the player's end (15:07.6 used to show 15:08 on Home, 15:07 here).
  test('#15 a recording length reads the same everywhere', () {
    for (final (ms, want) in [(907600, '15:08'), (907400, '15:07'), (37600, '0:38'), (3727000, '1:02:07')]) {
      expect(formatDuration(ms), want);
      expect(DurationFormat.length(Duration(milliseconds: ms)), want);
    }
  });

  testWidgets('#15 the page meta and the player end show the Home length', (tester) async {
    await _run(tester, () async {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r1', tab: RecordingTab.summary),
        seedExtra: (db) => db.updateRecording(const RecordingsCompanion(id: Value('r1'), durationMs: Value(907600))),
      );
      await h.settle(800);
      expect(find.text('15:08'), findsOneWidget, reason: 'player card end time');
      expect(find.textContaining('\u2002·\u200215:08\u2002·\u2002'), findsOneWidget, reason: 'meta line');
      expect(find.text('0:00 / 15:08'), findsOneWidget, reason: 'mini-player');
      expect(find.textContaining('15:07'), findsNothing);
    });
  });

  // #21 (part): once the mini-player shows, the full player card (scrolled
  // under the top bar) leaves the accessibility tree; the mini one is there.
  testWidgets('#21 only one player in the accessibility tree once collapsed', (tester) async {
    final semantics = tester.ensureSemantics();
    await _run(tester, () async {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r1', tab: RecordingTab.transcript),
      );
      await h.settle(800);
      expect(find.semantics.byLabel('Forward 10 seconds'), findsOneWidget, reason: 'full card in view');
      // Just past the point the mini-player shows: the card is still partly
      // on screen, behind the top bar and the mini-player.
      await h.jumpScroll(150, scrollable: _list(TranscriptTab));
      expect(find.semantics.byLabel('Forward 10 seconds'), findsNothing);
      expect(find.semantics.byLabel(RegExp(r'^(Play|Pause)$')), findsOneWidget, reason: 'the mini-player');
      await h.jumpScroll(0, scrollable: _list(TranscriptTab));
      expect(find.semantics.byLabel('Forward 10 seconds'), findsOneWidget);
    });
    semantics.dispose();
  });

  // #4 on a transcript too short to scroll the header fully away.
  testWidgets('#4 a source in a short transcript: the line shows, the header does not peek', (tester) async {
    await _run(tester, () async {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        route: HoloRoutes.transcript('r-emptychat', tab: RecordingTab.chat),
        seedExtra: (db) async {
          final t = await db.getTranscriptForRecording('r-emptychat');
          final segs = await db.getSegments(t!.id);
          await db.into(db.chatMessages).insert(ChatMessagesCompanion.insert(
                id: 'q', recordingId: 'r-emptychat', role: 'user', content: 'Action items?', model: 'm'));
          await db.into(db.chatMessages).insert(ChatMessagesCompanion.insert(
                id: 'a',
                recordingId: 'r-emptychat',
                role: 'assistant',
                content: 'Two action items:\n\n1. Move the candidate to the final round.\n2. Ben sends lunch times today.',
                model: 'm',
                sources: Value('[${segs[0].id}, ${segs[1].id}]'),
              ));
        },
      );
      await h.settle(800);
      await h.jumpScroll(100000, scrollable: _list(ChatTab));
      await h.tap(find.bySemanticsLabel(RegExp(r'^Source 1:')).last, settleMs: 1500);
      _expectFullyVisible(tester, 0);
    });
  });
}
