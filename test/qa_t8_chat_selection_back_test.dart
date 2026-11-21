// QA T8 in chat (2026-11-21): hold a word of a chat answer, press Back, and
// the whole recording page closed. Cause: the answer's plain SelectionArea
// never told the page about its selection, so Back went straight to the
// page's PopScope (the Summary tab had the same bug, fixed by
// ClearableSelectionArea). Now Back only clears the word; a second Back
// leaves. Ask across recordings shows its answers with the same AiAnswer.
// The privacy policy page's text is selectable too: same rule there.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/chat/widgets/chat_bubbles.dart';
import 'package:holo/features/home/screens/home_screen.dart';
import 'package:holo/features/settings/screens/privacy_policy_page.dart';
import 'package:holo/features/settings/widgets/privacy_policy.dart';
import 'package:holo/features/transcription/screens/transcript_viewer_screen.dart';

import 'screens/harness.dart';

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
  }
}

bool _hasSelection(WidgetTester tester, Finder region) => find
    .descendant(of: region, matching: find.byType(RichText))
    .evaluate()
    .any((e) => (e.renderObject! as RenderParagraph).selections.any((s) => !s.isCollapsed));

bool get _toolbarUp => find.byType(AdaptiveTextSelectionToolbar).evaluate().isNotEmpty;

/// Holds a word inside [region] until the toolbar shows.
Future<void> _holdWord(ScreenHarness h, WidgetTester tester, Finder region) async {
  final words = find.descendant(of: region, matching: find.byType(RichText)).first;
  await tester.longPressAt(tester.getRect(words).topLeft + const Offset(24, 10));
  await h.settle(600);
  expect(_hasSelection(tester, region), isTrue, reason: 'the hold should pick a word (the trigger)');
  expect(_toolbarUp, isTrue, reason: 'the hold should show the text toolbar');
}

void main() {
  testWidgets('a chat answer: Back clears the word and stays; a second Back leaves', (tester) async {
    await _run(tester, () async {
      final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
      h.router.push(HoloRoutes.transcript('r1', tab: RecordingTab.chat));
      await h.settle(1200);
      bool onPage() => find.byType(TranscriptViewerScreen).evaluate().isNotEmpty;
      final region = find.descendant(of: find.byType(AiAnswer), matching: find.byType(SelectableRegion)).last;
      await _holdWord(h, tester, region);

      await tester.binding.handlePopRoute();
      await h.settle(800);
      expect(onPage(), isTrue, reason: 'Back closed the recording page instead of clearing the selection');
      expect(_hasSelection(tester, region), isFalse);
      expect(_toolbarUp, isFalse);

      await tester.binding.handlePopRoute();
      await h.settle(1000);
      expect(onPage(), isFalse, reason: 'with nothing selected, Back leaves the page');
    });
  });

  testWidgets('the privacy policy: Back clears the word and stays; a second Back leaves', (tester) async {
    await _run(tester, () async {
      final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
      openPrivacyPolicy(tester.element(find.byType(HomeScreen)));
      await h.settle(900);
      bool onPage() => find.byType(PrivacyPolicyPage).evaluate().isNotEmpty;
      expect(onPage(), isTrue);
      final region = find.descendant(of: find.byType(PrivacyPolicyPage), matching: find.byType(SelectableRegion)).first;
      await _holdWord(h, tester, region);

      await tester.binding.handlePopRoute();
      await h.settle(800);
      expect(onPage(), isTrue, reason: 'Back closed the policy instead of clearing the selection');
      expect(_hasSelection(tester, region), isFalse);
      expect(_toolbarUp, isFalse);

      await tester.binding.handlePopRoute();
      await h.settle(1000);
      expect(onPage(), isFalse, reason: 'with nothing selected, Back leaves the page');
    });
  });
}
