// S2 — Recorder sheet render shots. The recording itself is the FakeRecorder
// (no microphone); the sheet, timer and controls are the real widgets.
@Tags(['screens'])
library;

import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

Future<ScreenHarness> _openRecorder(WidgetTester tester, theme) async {
  // Animations on: with reduced motion the orb never swells (orbScale = 1).
  final h = await ScreenHarness.pump(tester, theme: theme, reducedMotion: false);
  await h.tapLabel('Record', settleMs: 1500);
  return h;
}

/// Leaves the recorder the way a user would, so its route is gone before the
/// ProviderScope is torn down (its dispose writes recorderSheetOpenProvider).
Future<void> _closeRecorder(ScreenHarness h) async {
  await h.tapLabel('Discard recording', settleMs: 800);
  await h.tapText('Discard', settleMs: 2500);
}

void main() {
  forBothThemes('recorder-sheet', (tester, theme, s) async {
    final h = await _openRecorder(tester, theme);
    await h.shot('recorder-sheet-$s');
    await h.tapLabel('Pause recording');
    await h.shot('recorder-paused-$s');
    await _closeRecorder(h);
  });

  forBothThemes('recorder-full', (tester, theme, s) async {
    final h = await _openRecorder(tester, theme);
    await h.tapLabel('Expand recorder to full screen', settleMs: 1200);
    await h.shot('recorder-full-$s');
    await h.tapLabel('Pause recording');
    await h.shot('recorder-full-paused-$s');
    await _closeRecorder(h);
  });

  forBothThemes('recorder-folder-sheet', (tester, theme, s) async {
    final h = await _openRecorder(tester, theme);
    await h.tap(find.bySemanticsLabel(RegExp(r'^Save to folder')));
    await h.shot('recorder-folder-sheet-$s');
    await h.tap(find.bySemanticsLabel(RegExp(r'^Save to folder')));
    await _closeRecorder(h);
  });
}
