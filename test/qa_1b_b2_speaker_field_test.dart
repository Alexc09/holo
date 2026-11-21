// QA 1b-B2: tapping "Speaker B" opened "Rename speaker" with a bare "B" in
// the field. An unnamed speaker reads "Speaker B" everywhere (FEATURES
// 1.1.0, TranscriptContext.nameFor), so the field does too, from the legend
// chip and from ⋮ › Rename speakers. Rename on that unchanged text renames
// nothing.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';

import 'screens/harness.dart';
import 'support/seed.dart';

const _rid = 'r-b2';
const _tid = 't-b2';

/// Ann (named) and B (never renamed).
Future<void> _seed(AppDatabase db) async {
  await seedRecording(db, _rid, title: 'Launch chat', durationMs: 8000);
  await db.insertTranscript(TranscriptsCompanion.insert(id: _tid, recordingId: _rid, fullText: 'Hi all. Morning.'));
  await db.insertSegments([
    TranscriptSegmentsCompanion.insert(
        transcriptId: _tid, speakerId: 'A', speakerLabel: 'Ann', startMs: 0, endMs: 4000, segmentText: 'Hi all.', orderIndex: 0),
    TranscriptSegmentsCompanion.insert(
        transcriptId: _tid, speakerId: 'B', speakerLabel: 'B', startMs: 4000, endMs: 8000, segmentText: 'Morning.', orderIndex: 1),
  ]);
}

Future<void> _page(WidgetTester tester, Future<void> Function(ScreenHarness h) body) async {
  await loadAppFonts();
  try {
    final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: _seed);
    h.router.push(HoloRoutes.transcript(_rid, tab: RecordingTab.transcript));
    await h.settle(1200);
    await body(h);
  } finally {
    await ScreenHarness.finish(tester);
  }
}

/// The text in the open tray's name field (the tray is on top).
String _field(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField).last).controller!.text;

Future<List<String>> _labels(WidgetTester tester, ScreenHarness h) async =>
    [for (final s in (await tester.runAsync(() => h.db.getSegments(_tid)))!) s.speakerLabel];

void main() {
  testWidgets('the legend chip: the field holds "Speaker B", not "B"', (tester) async {
    await _page(tester, (h) async {
      await h.tap(find.bySemanticsLabel(RegExp(r'^Speaker B\. Tap to rename')).first);
      expect(find.text('Rename speaker'), findsOneWidget);
      expect(_field(tester), 'Speaker B');
    });
  });

  testWidgets('a named speaker\'s field still holds their name', (tester) async {
    await _page(tester, (h) async {
      await h.tap(find.bySemanticsLabel(RegExp(r'^Speaker Ann\. Tap to rename')).first);
      expect(_field(tester), 'Ann');
    });
  });

  testWidgets('Rename on the unchanged "Speaker B" renames nothing', (tester) async {
    await _page(tester, (h) async {
      await h.tap(find.bySemanticsLabel(RegExp(r'^Speaker B\. Tap to rename')).first);
      await h.tapText('Rename', settleMs: 900);
      expect(await _labels(tester, h), ['Ann', 'B'], reason: '"Speaker B" must not be stored as a name');
      expect(h.container.read(glassToastsProvider).toasts, isEmpty);
    });
  });

  testWidgets('⋮ › Rename speakers › Speaker B: the field holds "Speaker B"', (tester) async {
    await _page(tester, (h) async {
      await h.tap(find.bySemanticsLabel('More'), settleMs: 400);
      await h.tapText('Rename speakers');
      // The tray's row, above the chip that also says "Speaker B".
      await h.tap(find.text('Speaker B').last);
      expect(find.text('Rename speaker'), findsOneWidget);
      expect(_field(tester), 'Speaker B');
      await h.tapText('Rename', settleMs: 900);
      expect(await _labels(tester, h), ['Ann', 'B']);
    });
  });

  testWidgets('renaming Speaker B to Linda: the toast says “Speaker B” is now “Linda”', (tester) async {
    await _page(tester, (h) async {
      await h.tap(find.bySemanticsLabel(RegExp(r'^Speaker B\. Tap to rename')).first);
      await tester.enterText(find.byType(TextField).last, 'Linda');
      await h.settle(200);
      await h.tapText('Rename', settleMs: 900);
      expect(await _labels(tester, h), ['Ann', 'Linda']);
      final toast = h.container.read(glassToastsProvider).toasts.single;
      expect(toast.message, '“Speaker B” is now “Linda”');
      expect(toast.sub, 'Everywhere in this recording');
    });
  });
}
