// HoloTextButton is the same everywhere: a 14/600 label
// and a 20 dp icon. At 320 dp and 2.0x text none of its places overflow.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/router/holo_routes.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/holo_icon.dart';
import 'package:vesper/features/transcription/widgets/audio_player_bar.dart' show CostLink;
import 'package:vesper/features/transcription/widgets/transcript_states.dart';
import 'package:vesper/features/transcription/widgets/transcript_tab.dart';

import 'screens/harness.dart';

Finder _list(Type tab) => find.descendant(of: find.byType(tab), matching: find.byType(Scrollable)).first;

Finder _button(String label) => find.ancestor(of: find.text(label), matching: find.byType(HoloTextButton));

/// Every overflow reported since the last call.
List<String> _overflows(WidgetTester tester) {
  final out = <String>[];
  for (Object? e = tester.takeException(); e != null; e = tester.takeException()) {
    out.add('$e');
  }
  return out;
}

void _onScreen(WidgetTester tester, String label) {
  final r = tester.getRect(_button(label).first);
  expect(r.left, greaterThanOrEqualTo(-.5), reason: '$label: inside the screen');
  expect(r.right, lessThanOrEqualTo(320.5), reason: '$label: inside the screen');
}

void main() {
  testWidgets('14/600 label, 20 dp icon, 44 dp tall', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.light),
      home: Scaffold(body: Center(child: UnconstrainedBox(child: HoloTextButton(label: 'Copy', icon: HoloIcons.copy, onTap: () {})))),
    ));
    final label = tester.widget<Text>(find.text('Copy'));
    expect(label.style!.fontSize, 14);
    expect(label.style!.fontWeight, FontWeight.w600);
    expect(tester.getSize(find.byType(HoloIcon)), const Size(20, 20));
    expect(tester.getSize(find.byType(HoloTextButton)).height, 44);
  });

  group('320 dp, 2.0x text: every place fits', () {
    Future<ScreenHarness> page(WidgetTester tester, String id, RecordingTab tab, {String scenario = 'week'}) async {
      await loadAppFonts();
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = await ScreenHarness.pump(tester, scenario: scenario, theme: HoloThemeId.light, route: HoloRoutes.transcript(id, tab: tab));
      tester.view.physicalSize = Size(320 * kDpr, kPhysical.height);
      await h.settle(1500);
      return h;
    }

    testWidgets('summary: Ask a follow-up; cost tray: See all API usage', (tester) async {
      try {
        final h = await page(tester, 'r1', RecordingTab.summary);
        await tester.scrollUntilVisible(find.text('Ask a follow-up'), 300, scrollable: find.byType(Scrollable).first);
        await h.settle(300);
        expect(_overflows(tester), isEmpty, reason: 'summary actions');
        _onScreen(tester, 'Ask a follow-up');

        await h.jumpScroll(0);
        await h.tap(find.byType(CostLink), settleMs: 1200);
        expect(find.text('See all API usage'), findsOneWidget);
        expect(_overflows(tester), isEmpty, reason: 'cost tray');
        _onScreen(tester, 'See all API usage');
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    /// The transcript tab with its toolbar just under the pinned tabs.
    Future<ScreenHarness> toolbar(WidgetTester tester) async {
      final h = await page(tester, 'r1', RecordingTab.transcript);
      final list = _list(TranscriptTab);
      await tester.scrollUntilVisible(find.text('Edit'), 200, scrollable: list);
      await h.settle(300);
      final pos = tester.state<ScrollableState>(list).position;
      final tabsBottom = tester.getRect(find.text('Transcript').first).bottom;
      await h.jumpScroll(pos.pixels - (tabsBottom - tester.getRect(_button('Edit')).top) - 24, scrollable: list);
      return h;
    }

    testWidgets('transcript: Select · Edit, then the select bar', (tester) async {
      try {
        final h = await toolbar(tester);
        expect(_overflows(tester), isEmpty, reason: 'transcript toolbar');
        for (final l in ['Select', 'Edit']) {
          _onScreen(tester, l);
        }

        await h.tap(_button('Select'));
        expect(find.text('Select all'), findsOneWidget);
        expect(_overflows(tester), isEmpty, reason: 'select bar');
        for (final l in ['Select all', 'Copy']) {
          _onScreen(tester, l);
        }
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('transcript edit mode: Done in the top bar', (tester) async {
      try {
        final h = await toolbar(tester);
        await h.tap(_button('Edit'));
        expect(find.text('Done'), findsOneWidget);
        expect(_overflows(tester), isEmpty, reason: 'edit mode top bar');
        _onScreen(tester, 'Done');
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('a failed transcript: Dismiss', (tester) async {
      try {
        await page(tester, 'e-failed', RecordingTab.transcript, scenario: 'errors');
        expect(find.text('Dismiss'), findsOneWidget);
        expect(_overflows(tester), isEmpty, reason: 'failure card');
        _onScreen(tester, 'Dismiss');
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  });
}
