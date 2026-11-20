// QA2 B8 (2026-11-21): holding a line far down a transcript entered select
// mode with that line ticked, but the list jumped back to the top, so the
// ticked line was off screen. Leave selection jumped to the top too.
// Cause: QuietTabView wraps its tabs in a swipe GestureDetector only while
// swiping is allowed (off in select / edit / search), so the switch rebuilt
// the tabs' lists and their scroll positions started again at 0.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/transcription/widgets/editable_segment_tile.dart';
import 'package:holo/features/transcription/widgets/transcript_tab.dart';

import 'screens/harness.dart';

void main() {
  testWidgets('entering and leaving select mode keeps the transcript where it was', (tester) async {
    await loadAppFonts();
    try {
      final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
      h.router.push(HoloRoutes.transcript('r1', tab: RecordingTab.transcript));
      await h.settle(1200);
      final list = find.descendant(of: find.byType(TranscriptTab), matching: find.byType(Scrollable)).first;
      ScrollPosition pos() => tester.state<ScrollableState>(list).position;
      expect(pos().maxScrollExtent, greaterThan(400), reason: 'needs a transcript taller than the screen');
      await h.jumpScroll(400, scrollable: list);
      final before = pos().pixels;
      expect(before, greaterThan(300));

      // Hold a line that is on screen now.
      final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
      final held = find.byType(EditableSegmentTile).evaluate().map((e) => e.widget as EditableSegmentTile).firstWhere((w) {
        final r = tester.getRect(find.byWidget(w));
        return r.top > screen.height * .4 && r.bottom < screen.height * .7;
      });
      // On the row's padding: the text's own hold uses the wall clock.
      await tester.longPressAt(tester.getRect(find.byWidget(held)).topRight + const Offset(-4, 4));
      await h.settle(600);
      expect(find.textContaining('1 line selected'), findsOneWidget);
      expect(pos().pixels, closeTo(before, 1), reason: 'select mode jumped the transcript');
      final rowTop = tester.getRect(find.byKey(held.key!)).top;
      expect(rowTop, inInclusiveRange(0, screen.height), reason: 'the held line is on screen');

      await tester.tap(find.bySemanticsLabel('Leave selection'));
      await h.settle(600);
      expect(find.textContaining('lines selected'), findsNothing);
      expect(find.textContaining('line selected'), findsNothing);
      expect(pos().pixels, closeTo(before, 1), reason: 'leaving select mode jumped the transcript');
    } finally {
      await ScreenHarness.finish(tester);
    }
  });
}
