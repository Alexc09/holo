// Play Store phone screenshots: the real app through the screen harness
// (test/screens/harness.dart) with its demo fixtures, no personal data.
// Each scene renders twice:
//   - `<name>-plain`  1080×1920 (9:16; Play's promotion size, and ≤ 2:1 as Play requires)
//   - `<name>-tall`   1080×2340 (a 9:19.5 phone, used inside the captioned frames)
// Render-only; skipped unless HOLO_SCREENS is set.
//
// Run (evening time zone, render lock):
//   HOLO_SHOTS_DIR=/abs/dir ./test/screens/run_screens.sh test/store/store_shots_test.dart
@Tags(['screens'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/router/holo_routes.dart';
import 'package:vesper/core/theme/holo_tokens.dart';

import '../screens/harness.dart';

/// Status bar and gesture strip of a current phone, in dp.
const double _top = 30;
const double _bottom = 20;

/// Recording page scroll that leaves the mini player and the tabs on top.
const double _scroll = 300;

/// How far above the end of the chat to stop.
const double _chatBack = 50;

const _sizes = [('plain', Size(1080, 1920)), ('tall', Size(1080, 2340))];

/// Registers [name] once per size. [body] pumps the app (the harness
/// geometry), then calls `fit(h)` to switch to the store size before the
/// interactions, and finally takes the shot with `h.shot(file)`.
void store(String name, Future<void> Function(WidgetTester t, Future<void> Function(ScreenHarness) fit, String file) body) {
  for (final (kind, px) in _sizes) {
    testWidgets('$name ($kind)', skip: !screensEnabled, (tester) async {
      await loadAppFonts();
      Future<void> fit(ScreenHarness h) async {
        tester.view.physicalSize = px;
        tester.view.padding = const FakeViewPadding(top: _top * kDpr, bottom: _bottom * kDpr);
        tester.view.viewPadding = const FakeViewPadding(top: _top * kDpr, bottom: _bottom * kDpr);
        await h.settle(800);
      }

      try {
        await body(tester, fit, '$name-$kind');
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  }
}

/// Home without the fixture's half-finished rows, so the list reads as a
/// normal week: one transcription still running, the rest done.
Future<void> _calmWeek(AppDatabase db) async {
  for (final id in ['r-transcribing', 'r6', 'r8']) {
    await db.deleteRecording(id);
  }
}

void main() {
  store('01-home', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: _calmWeek);
    await fit(h);
    await h.shot(file);
  });

  store('02-summary', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.summary));
    await fit(h);
    // Past the player and tags: the summary itself fills the screen.
    await h.jumpScroll(_scroll);
    await h.shot(file);
  });

  store('03-transcript', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.transcript));
    await fit(h);
    await h.jumpScroll(_scroll);
    await h.shot(file);
  });

  store('04-chat', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.chat));
    await fit(h);
    // The last question and its answer with sources, the question in view.
    final pos = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    await h.jumpScroll(pos.maxScrollExtent - _chatBack);
    await h.shot(file);
  });

  store('05-recorder', (tester, fit, file) async {
    // Animations on: with reduced motion the orb never swells.
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, reducedMotion: false, seedExtra: _calmWeek);
    await fit(h);
    await h.tapLabel('Record', settleMs: 1500);
    await h.tapLabel('Expand recorder to full screen', settleMs: 1200);
    h.recorder.seed(h.recorder.state.copyWith(elapsed: const Duration(minutes: 12, seconds: 48)));
    await h.settle(600);
    await h.shot(file);
    // Leave the recorder before teardown (its dispose writes a provider).
    await h.tapLabel('Discard recording', settleMs: 800);
    await h.tapText('Discard', settleMs: 2500);
  });

  store('06-search', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
    await fit(h);
    await h.tapLabel('Search recordings');
    await tester.enterText(find.byType(TextField).first, 'offline');
    await h.settle(900);
    await h.shot(file);
  });

  store('07-hold-menu', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: _calmWeek);
    await fit(h);
    final row = find.text('Weekly product sync').first;
    await h.holdAt(tester.getCenter(row), hold: const Duration(milliseconds: 700));
    await h.release();
    await h.settle(500);
    await h.shot(file);
  });

  store('08-themes', (tester, fit, file) async {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.midnight, route: HoloRoutes.settingsPage(SettingsPage.appearance));
    await fit(h);
    await h.shot(file);
  });
}
