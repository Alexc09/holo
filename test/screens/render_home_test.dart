// S1 — Home and search render shots (see harness.dart for how to run).
@Tags(['screens'])
library;

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/widgets/glass_toasts.dart';
import 'package:vesper/features/home/screens/home_screen.dart';
import 'package:vesper/features/library/providers/library_filter_provider.dart';
import 'package:vesper/features/transcription/services/background_transcription_manager.dart';

import 'fixtures.dart' show at, demoAudioDir;
import 'harness.dart';

void main() {
  for (final (scenario, shot) in const [
    ('empty', 'home-empty'),
    ('first', 'home-first'),
    ('week', 'home-normal'),
    ('many', 'home-many-top'),
    ('nokey', 'home-nokey'),
    ('storage', 'home-storage'),
    ('folders', 'home-folders'),
  ]) {
    forBothThemes(shot, (tester, theme, s) async {
      final h = await ScreenHarness.pump(tester, scenario: scenario, theme: theme);
      expect(find.byType(HomeScreen), findsOneWidget);
      await h.settle(600);
      await h.shot('$shot-$s');
    });
  }

  // Busy: the three transcription jobs go through the real manager so the
  // third one is a real queued job ("Next in line"). The two running ones
  // are held at the first platform call of the chunked path
  // (path_provider's getTemporaryDirectory never answers); their percentages
  // are the design's demo values, written on the live task.
  forBothThemes('home-busy', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, scenario: 'busy', theme: theme);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) => Completer<Object?>().future,
    );
    await tester.runAsync(() async {
      for (final id in ['b-trans1', 'b-trans2']) {
        final f = File('$demoAudioDir/$id.m4a');
        await f.parent.create(recursive: true);
        await f.writeAsBytes(List.filled(64, 0));
      }
    });
    final manager = h.container.read(backgroundTranscriptionProvider.notifier);
    unawaited(manager.startTranscription('b-trans1'));
    unawaited(manager.startTranscription('b-trans2'));
    await h.settle(1500);
    for (final (id, fraction) in [('b-trans1', 0.72), ('b-trans2', 0.09)]) {
      final task = manager.getTask(id)!;
      expect(task.isRunning, isTrue, reason: '$id should be held running');
      task
        ..progress = null
        ..fraction = fraction;
    }
    unawaited(manager.startTranscription('b-queue'));
    await h.settle(1200);
    expect(manager.getTask('b-queue')!.isQueued, isTrue);
    await h.shot('home-busy-$s');
  });

  // Offline: the two untranscribed memos are queued while there is no
  // network, so the manager parks them as "Waiting for a connection" and the
  // design's "Offline · 2 recordings waiting to upload" card has real data.
  forBothThemes('home-errors', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, scenario: 'errors', theme: theme, online: false);
    final manager = h.container.read(backgroundTranscriptionProvider.notifier);
    // Not awaited inside runAsync: the call shares drift's lock with Home's
    // watch queries, whose continuations only run on fake-clock pumps, so
    // settle() (real wait + pump) is what lets it finish.
    unawaited(manager.startTranscription('e-pending1'));
    unawaited(manager.startTranscription('e-pending2'));
    await h.settle(1200);
    expect(manager.waitingForConnectionCount, 2);
    await h.shot('home-errors-$s');
  });

  forBothThemes('home-many-scroll400', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, scenario: 'many', theme: theme);
    await h.settle(600);
    await h.jumpScroll(400);
    await h.shot('home-many-scroll400-$s');
  });

  forBothThemes('home-scrolled', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme);
    await h.jumpScroll(420);
    await h.shot('home-scrolled-$s');
  });

  forBothThemes('home-more-sheet', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme);
    await h.tapLabel('More list options');
    await h.shot('home-more-sheet-$s');
  });

  forBothThemes('home-tags-menu', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme);
    await h.tapLabel('Filter by tag');
    await h.shot('home-tags-menu-$s');
    await h.tap(find.bySemanticsLabel(RegExp(r'^meeting, ')));
    await h.shot('home-tags-filtered-$s');
  });

  forBothThemes('home-sort-menu', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme);
    await h.tap(find.bySemanticsLabel(RegExp(r'^Sort: ')));
    await h.shot('home-sort-menu-$s');
  });

  forBothThemes('home-search', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme);
    await h.tapLabel('Search recordings');
    await h.shot('home-search-open-$s');
    await tester.enterText(find.byType(TextField).first, 'offline');
    await h.settle(900);
    await h.shot('home-search-results-$s');
    await tester.enterText(find.byType(TextField).first, 'budget');
    await h.settle(900);
    await h.shot('home-search-nomatch-$s');
  });

  forBothThemes('home-search-empty', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme);
    await h.tapLabel('Search recordings');
    await h.tapLabel('Clear recent searches');
    await h.shot('home-search-empty-$s');
  });

  // The filter is set on the provider, the same way the Library page and
  // tags menu do.
  forBothThemes('home-empty-folder', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, scenario: 'folders', theme: theme);
    h.container.read(libraryFilterProvider.notifier).setFolder('Personal');
    await h.settle(700);
    await h.shot('home-empty-folder-$s');
  });

  forBothThemes('home-empty-filter', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme);
    h.container.read(libraryFilterProvider.notifier).setTags({'lecture', 'customer'});
    await h.settle(700);
    await h.shot('home-empty-filter-$s');
  });

  // D33: holding a row pops the slide-to-pick menu at the row; releasing
  // without sliding keeps it open to tap.
  forBothThemes('home-quick-menu', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme);
    final row = find.text('Weekly product sync').first;
    await h.holdAt(tester.getCenter(row), hold: const Duration(milliseconds: 700));
    await h.release();
    await h.settle(500);
    expect(find.bySemanticsLabel('Actions for “Weekly product sync”'), findsOneWidget);
    await h.shot('home-quick-menu-$s');
    await h.tapLabel('Move to folder', settleMs: 900);
    await h.shot('home-quick-menu-move-$s');
  });

  forBothThemes('home-select-mode', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme);
    await h.tapLabel('More list options');
    await h.tapText('Select recordings', settleMs: 2500);
    await h.tap(find.text('Pricing page review').first);
    await h.shot('home-select-mode-$s');
    await h.tapText('Delete');
    await h.shot('home-delete-tray-$s');
  });

  // This toast follows ⋮ → Import audio; the app's import
  // goes through the system file picker, so the toast is shown directly.
  forBothThemes('home-toast-import', (tester, theme, s) async {
    // The imported file is in the list too (14 recordings, 10 h 36 min).
    final h = await ScreenHarness.pump(
      tester,
      theme: theme,
      seedExtra: (db) => db.insertRecording(RecordingsCompanion.insert(
        id: 'r-import',
        title: 'team-retro.m4a',
        folder: const Value('Default'),
        audioFilePath: '$demoAudioDir/r-import.m4a',
        durationMs: const Value((21 * 60 + 52) * 1000),
        fileSize: const Value((21 * 60 + 52) * 16000),
        createdAt: Value(at(0, 12)),
      )),
    );
    showHoloToast(
      tester.element(find.byType(HomeScreen)),
      'Imported “team-retro.m4a”',
      kind: ToastKind.success,
      action: ToastAction('Open', () {}),
    );
    // Fake-clock pumps only: a runAsync settle here gives the toast ticker
    // a timestamp that goes backwards ('elapsedInSeconds >= 0.0').
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await h.shot('home-toast-import-$s');
  });
}
