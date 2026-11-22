// S3 — Recording page (Summary / Transcript tabs, player, ⋮ overlay,
// Summarize tray) render shots.
@Tags(['screens'])
library;

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/speaker_linker.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';

import 'fixtures.dart' show demoAudioDir;
import 'harness.dart';

String _route(String id, RecordingTab tab) => HoloRoutes.transcript(id, tab: tab);

void main() {
  for (final (id, tab, shot) in const [
    ('r1', RecordingTab.summary, 'recording-summary'),
    ('r1', RecordingTab.transcript, 'recording-transcript'),
    ('r-lecture', RecordingTab.transcript, 'recording-lecture'),
    ('r-nosummary', RecordingTab.summary, 'recording-nosummary'),
    ('r-sumfailed', RecordingTab.summary, 'recording-sumfailed'),
  ]) {
    forBothThemes(shot, (tester, theme, s) async {
      final h = await ScreenHarness.pump(tester, theme: theme, route: _route(id, tab));
      await h.settle(800);
      await h.shot('$shot-$s');
    });
  }

  // A live chunked job: started through the real manager and held at the
  // chunked path's first platform call (path_provider never answers), then
  // given the design's progress (uploading, 2 of 8 chunks, 31 %) and the two
  // finished-chunk segments the design shows under "COMING IN".
  forBothThemes('recording-transcribing', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _route('r-transcribing', RecordingTab.transcript));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) => Completer<Object?>().future,
    );
    await tester.runAsync(() async {
      final f = File('$demoAudioDir/r-transcribing.m4a');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(List.filled(64, 0));
    });
    final manager = h.container.read(backgroundTranscriptionProvider.notifier);
    unawaited(manager.startTranscription('r-transcribing'));
    await h.settle(1500);
    final task = manager.getTask('r-transcribing')!;
    expect(task.isRunning, isTrue, reason: 'the job should be held running');
    task
      ..progress = const TranscriptionProgress(
        phase: TranscriptionPhase.uploading,
        progress: 0.3,
        currentChunk: 3,
        totalChunks: 8,
        completedChunks: 2,
      )
      ..fraction = 0.31
      ..addPartial([
        TranscriptionSegment(
          speaker: 'Emma',
          start: 0,
          end: 12,
          text: 'Let us walk through v3 screen by screen and only flag what would stop someone finishing.',
        ),
        TranscriptionSegment(speaker: 'Lucy', start: 28, end: 40, text: 'The progress bar helps a lot. People know there'),
      ], 2, 8);
    // The manager only publishes on its own events; a connectivity blip
    // makes it re-publish the (edited) task map.
    h.connectivity.online = false;
    await h.settle(100);
    h.connectivity.online = true;
    await h.settle(800);
    await h.shot('recording-transcribing-$s');
  });

  forBothThemes('recording-transcript-search', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _route('r1', RecordingTab.transcript));
    await h.tapLabel('Search transcript');
    await h.shot('recording-transcript-search-$s');
  });

  forBothThemes('recording-player-playing', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _route('r1', RecordingTab.transcript));
    await h.tapLabel('Play', settleMs: 2000);
    await h.shot('recording-player-playing-$s');
  });

  forBothThemes('recording-miniplayer', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _route('r1', RecordingTab.transcript));
    await h.jumpScroll(600);
    await h.shot('recording-miniplayer-$s');
  });

  // Transcribe again › Transcribe only kept r1's summary: the line on top.
  forBothThemes('recording-summary-earlier', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _route('r1', RecordingTab.summary), seedExtra: (db) async {
      final t = (await db.getTranscriptForRecording('r1'))!;
      await db.updateTranscript(TranscriptsCompanion(id: Value(t.id), summaryTranscriptId: const Value('older')));
    });
    await h.settle(800);
    await h.shot('recording-summary-earlier-$s');
  });

  // ⋮ › Transcribe again over a summary: Transcribe only / Transcribe and summarize.
  forBothThemes('recording-transcribe-again', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _route('r1', RecordingTab.summary));
    await h.tapLabel('More');
    await h.tapText('Transcribe again', settleMs: 1200);
    await h.shot('recording-transcribe-again-$s');
  });

  forBothThemes('recording-more-overlay', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _route('r1', RecordingTab.summary));
    await h.tapLabel('More');
    await h.shot('recording-more-overlay-$s');
  });

  forBothThemes('recording-summarize', (tester, theme, s) async {
    final h = await ScreenHarness.pump(tester, theme: theme, route: _route('r-nosummary', RecordingTab.summary));
    await h.tapText('Generate summary', settleMs: 1200);
    await h.shot('recording-summarize-step1-$s');
    // Hold the 2nd model row (GPT-6.1 Sol) → price bubble.
    final row = find.text('GPT-6.1 Sol').first;
    await h.holdAt(tester.getCenter(row), hold: const Duration(milliseconds: 800));
    await h.shot('recording-hold-price-$s');
    await h.release();
    // Next is disabled until a model is picked, and sits below the list.
    await h.tapText('GPT-6.1 Sol');
    await tester.ensureVisible(find.text('Next').first);
    await h.settle(300);
    await h.tapText('Next', settleMs: 1200);
    await h.shot('recording-summarize-step2-$s');
    await tester.ensureVisible(find.text('Next').first);
    await h.settle(300);
    await h.tapText('Next', settleMs: 1200);
    await h.shot('recording-summarize-step3-$s');
    expect(find.byType(RichSelect), findsNothing);
  });

  // The "Match speakers" tray and the legend hint
  // "Speakers in later parts may not match · Check". r1 with stored links that
  // hold one uncertain join (part 4, from 15:00, Emma/Daniel).
  forBothThemes('recording-match-speakers', (tester, theme, s) async {
    final h = await ScreenHarness.pump(
      tester,
      theme: theme,
      route: _route('r1', RecordingTab.transcript),
      seedExtra: (db) async {
        final t = await db.getTranscriptForRecording('r1');
        const links = SpeakerLinks(
          source: 'llm',
          speakers: ['s1', 's2', 's3', 's4'],
          boundaries: [
            BoundaryLink(
              chunkIndex: 3,
              startSec: 900,
              mapping: {'A': 's1', 'B': 's2'},
              confidence: 0.42,
              uncertain: true,
              source: 'llm',
            ),
          ],
        );
        await db.saveSpeakerLinks(t!.id, links.encode());
      },
    );
    await h.settle(800);
    await h.shot('recording-match-hint-$s');
    await h.tap(find.bySemanticsLabel(RegExp(r'^Speakers in later parts may not match')), settleMs: 1200);
    await h.shot('recording-match-tray-$s');
  });
}
