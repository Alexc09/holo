// Tablet / wide-screen layout (1.1.4): pages, sheets, trays, dialogs and
// toasts at a 10" tablet in portrait (810×1440 dp), a 10" tablet in landscape
// (1280×800) and a phone held sideways (915×412), so the content column
// (HoloLayout.maxContentWidth) can be checked by eye. Render-only; skipped
// unless HOLO_SCREENS is set (see dart_test.yaml).
//
//   HOLO_SHOTS_DIR=/abs/dir ./test/screens/run_screens.sh test/screens/render_tablet_test.dart
@Tags(['screens'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/onboarding/providers/onboarding_provider.dart';

import 'harness.dart';

/// name, size in dp, device pixel ratio, status bar / gesture inset in dp.
const _sizes = [
  ('tab10', Size(810, 1440), 2.0, 24.0, 20.0),
  ('land10', Size(1280, 800), 2.0, 24.0, 20.0),
  ('phoneland', Size(915, 412), 2.625, 24.0, 20.0),
];

void _wide(String name, Future<void> Function(WidgetTester t, ScreenHarness Function() h, Future<void> Function(String) shot) body,
    {HoloThemeId theme = HoloThemeId.light, String route = '/', bool onboardingComplete = true}) {
  for (final (kind, size, dpr, top, bottom) in _sizes) {
    testWidgets('$name ($kind)', skip: !screensEnabled, (tester) async {
      await loadAppFonts();
      late ScreenHarness h;
      try {
        h = await ScreenHarness.pump(tester, theme: theme, route: route, onboardingComplete: onboardingComplete);
        tester.view.devicePixelRatio = dpr;
        tester.view.physicalSize = size * dpr;
        tester.view.padding = FakeViewPadding(top: top * dpr, bottom: bottom * dpr);
        tester.view.viewPadding = FakeViewPadding(top: top * dpr, bottom: bottom * dpr);
        await h.settle(800);
        Future<void> shot(String suffix) async {
          await tester.pump();
          final boundary = h.shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 1);
            final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final file = File('$shotsDir/tablet/$name${suffix.isEmpty ? '' : '-$suffix'}-$kind.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
          });
        }

        await body(tester, () => h, shot);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  }
}

void main() {
  for (final theme in HoloThemeId.values) {
    _wide('home-${theme.name}', (t, h, shot) => shot(''), theme: theme);
  }
  _wide('settings', (t, h, shot) => shot(''), route: HoloRoutes.settings);
  _wide('settings-appearance', (t, h, shot) async {
    await t.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await h().settle(500);
    await shot('');
  }, route: HoloRoutes.settingsPage(SettingsPage.appearance), theme: HoloThemeId.midnight);
  _wide('help', (t, h, shot) => shot(''), route: HoloRoutes.help);
  _wide('library', (t, h, shot) => shot(''), route: HoloRoutes.library);
  _wide('ask', (t, h, shot) => shot(''), route: HoloRoutes.askAcross());
  _wide('chat', (t, h, shot) => shot(''), route: HoloRoutes.transcript('r1', tab: RecordingTab.chat), theme: HoloThemeId.darkGlass);
  _wide('sheet-list-options', (t, h, shot) async {
    await h().tapLabel('More list options');
    await shot('');
  });
  _wide('tray-new-folder', (t, h, shot) async {
    await h().tapLabel('More list options');
    // The sheet's row (Home's "+ New folder" chip has the same text).
    await h().tap(find.text('New folder').last);
    await shot('');
  }, theme: HoloThemeId.opal);
  _wide('toast', (t, h, shot) async {
    showHoloToast(h().context, 'Moved to Work', undo: () {});
    await h().settle(600);
    await shot('');
  });
  _wide('recorder', (t, h, shot) async {
    await h().tapLabel('Record', settleMs: 1500);
    await shot('half');
    await h().tapLabel('Expand recorder to full screen', settleMs: 1200);
    await shot('full');
    await h().tapLabel('Discard recording');
    await shot('dialog');
    await h().tapText('Discard', settleMs: 2500);
  }, theme: HoloThemeId.loom);
  _wide('onboarding', (t, h, shot) async {
    await shot('intro');
    final n = h().container.read(onboardingProvider.notifier);
    n.next();
    await h().settle(900);
    await shot('data-use');
    n.next();
    await h().settle(900);
    await shot('ai');
  }, route: HoloRoutes.onboarding, onboardingComplete: false, theme: HoloThemeId.pastel);
}
