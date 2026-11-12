// Bug #14: a long transcription sat at 14 % for minutes, then the label went
// back from "Transcribing" to "Uploading" when the next part started.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';
import 'package:holo/features/transcription/widgets/transcription_progress_indicator.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';

/// A 60 s-per-part provider that reports a half-way and a finished upload,
/// then answers a moment later.
class _PartsClient implements TranscriptionClient {

  @override
  Future<TranscriptionResult> transcribe(String filePath,
      {void Function(double progress)? onUploadProgress}) async {
    onUploadProgress?.call(0.5);
    onUploadProgress?.call(1.0);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return TranscriptionResult(fullText: 'hi', segments: [
      TranscriptionSegment(speaker: 'A', start: 0, end: 1, text: 'hi'),
    ]);
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);

  @override
  int get maxChunkSeconds => 60;

  @override
  int get maxConcurrentRequests => 2;

  @override
  int get maxUploadBytes => 1 << 30;
}

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('d2_progress'));
  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<List<TranscriptionProgress>> run({int maxConcurrent = 2}) async {
    final audio = File('${tmp.path}/long.m4a')..writeAsBytesSync(List.filled(4096, 1));
    final events = <TranscriptionProgress>[];
    final service = TranscriptionService(splitAudioForTest: (path, durationSec, chunkSec) async {
      final n = (durationSec / chunkSec).ceil();
      return [
        for (var i = 0; i < n; i++) (File('${tmp.path}/part$i.m4a')..writeAsBytesSync([i])).path,
      ];
    });
    await service.transcribe(audio.path, _PartsClient(),
        durationMs: 240000, maxConcurrent: maxConcurrent, onProgress: events.add);
    return events;
  }

  group('chunked progress events', () {
    test('after splitting, the phase only moves forward: never back to "Uploading"', () async {
      final events = await run();
      final phases = events.map((e) => e.phase).toList();
      expect(phases.first, TranscriptionPhase.splitting);
      expect(phases.last, TranscriptionPhase.merging);
      expect(phases, isNot(contains(TranscriptionPhase.uploading)));
      for (var i = 1; i < phases.length; i++) {
        expect(phases[i].index, greaterThanOrEqualTo(phases[i - 1].index),
            reason: 'event $i went from ${phases[i - 1]} to ${phases[i]}');
      }
    });

    test('parts done never go down, and parts in flight are counted', () async {
      final events = await run();
      final work = events.where((e) => e.phase == TranscriptionPhase.processing).toList();
      for (var i = 1; i < work.length; i++) {
        expect(work[i].completedChunks, greaterThanOrEqualTo(work[i - 1].completedChunks));
      }
      expect(work.map((e) => e.activeChunks).reduce((a, b) => a > b ? a : b), 2);
      expect(work.every((e) => e.activeChunks >= 0 && e.activeChunks <= 2), isTrue);
      expect(work.last.completedChunks, 4);
      // An upload is a tenth of its part: no jump to the middle of a part
      // before the server has answered.
      final beforeFirst = work.where((e) => e.completedChunks == 0);
      expect(beforeFirst.every((e) => e.progress <= 0.1 / 4 + 1e-9), isTrue);
      expect(work.last.activeChunks, 0);
    });

    test('the in-app label reads "Transcribing (x/4 done)" for every part event', () async {
      final events = await run(maxConcurrent: 1);
      final labels = events
          .where((e) => e.phase == TranscriptionPhase.processing)
          .map((e) => e.label)
          .toSet();
      expect(labels, {for (var d = 0; d <= 4; d++) 'Transcribing ($d/4 done)...'});
    });
  });

  group('ease ceiling', () {
    TranscriptionProgress part({int done = 0, int active = 1, double p = 0}) => TranscriptionProgress(
        phase: TranscriptionPhase.processing,
        progress: p,
        totalChunks: 4,
        completedChunks: done,
        activeChunks: active);

    test('one file waiting for the server eases up to 95 %', () {
      const p = TranscriptionProgress(phase: TranscriptionPhase.processing, progress: 0);
      expect(p.easeCeiling, 0.95);
    });

    test('one part of four in flight stops just short of that part being done', () {
      // 0.03 + 0.94 × 0.95/4
      expect(part().easeCeiling, closeTo(0.25325, 1e-9));
      // The done point for that part is 0.265: the ease never reaches it.
      expect(part().easeCeiling!, lessThan(part(done: 1, active: 0, p: 0.25).overallFraction));
    });

    test('two parts in flight allow twice the room', () {
      expect(part(active: 2).easeCeiling, closeTo(0.03 + 0.94 * 1.9 / 4, 1e-9));
    });

    test('no ease while splitting, merging, or when every part is done', () {
      const split = TranscriptionProgress(phase: TranscriptionPhase.splitting, progress: 1, totalChunks: 4);
      const merge = TranscriptionProgress(phase: TranscriptionPhase.merging, progress: 0.5, totalChunks: 4);
      expect(split.easeCeiling, isNull);
      expect(merge.easeCeiling, isNull);
      expect(part(done: 4, active: 0, p: 1).easeCeiling, isNull);
    });
  });

  group('ProgressEase', () {
    final t0 = DateTime(2026, 11, 8, 12);
    DateTime at(int s) => t0.add(Duration(seconds: s));
    TranscriptionProgress part({int done = 0, int active = 1, double p = 0}) => TranscriptionProgress(
        phase: TranscriptionPhase.processing,
        progress: p,
        totalChunks: 4,
        completedChunks: done,
        activeChunks: active);

    test('the reported case: 15 min audio, part 1 of 4 alone, keeps moving for minutes', () {
      // 908 s in 4 parts → 227 s each → time constant 136 s.
      final ease = ProgressEase(audioSeconds: 908);
      final upload = part(p: 0.025); // upload done: a tenth of the part, 5.35 %
      ease.onProgress(upload, upload.overallFraction, at(0));
      expect(ease.isActive, isTrue);
      expect(ease.tauSeconds, closeTo(136.2, 0.1));
      var last = upload.overallFraction;
      for (var s = 10; s <= 150; s += 10) {
        final v = ease.valueAt(at(s))!;
        expect(v, greaterThan(last), reason: 'stalled at ${s}s');
        expect(v, lessThan(part().easeCeiling!));
        last = v;
      }
      // After 2.5 min it reads about 18 %, and is still climbing.
      expect((last * 100).floor(), inInclusiveRange(17, 19));
    });

    test('a finished part restarts the ease from the new, higher point', () {
      final ease = ProgressEase(audioSeconds: 908);
      ease.onProgress(part(), 0.03, at(0));
      final done = part(done: 1, active: 1, p: 0.25);
      ease.onProgress(done, done.overallFraction, at(100));
      expect(ease.valueAt(at(100)), closeTo(done.overallFraction, 1e-9));
      expect(ease.valueAt(at(160))!, greaterThan(done.overallFraction));
      expect(ease.valueAt(at(10000))!, lessThanOrEqualTo(done.easeCeiling!));
    });

    test('a real event that gets ahead of the ease moves its start up', () {
      final ease = ProgressEase(audioSeconds: 908);
      ease.onProgress(part(), 0.03, at(0));
      // Same pending work, but the upload jumped to 14.75 % at 1 s.
      ease.onProgress(part(p: 0.125), 0.1475, at(1));
      expect(ease.valueAt(at(1)), closeTo(0.1475, 1e-9));
      expect(ease.valueAt(at(30))!, greaterThan(0.1475));
    });

    test('one file keeps the old 40 → 95 % wait curve', () {
      final ease = ProgressEase(audioSeconds: 100);
      const waiting = TranscriptionProgress(phase: TranscriptionPhase.processing, progress: 0);
      ease.onProgress(waiting, 0.40, at(0));
      expect(ease.tauSeconds, 60);
      expect(ease.valueAt(at(60)), closeTo(0.40 + 0.55 * (1 - 0.36787944), 1e-6));
    });

    test('stops once the work is merging', () {
      final ease = ProgressEase(audioSeconds: 908);
      ease.onProgress(part(), 0.03, at(0));
      const merge = TranscriptionProgress(phase: TranscriptionPhase.merging, progress: 0.5, totalChunks: 4);
      ease.onProgress(merge, 0.985, at(300));
      expect(ease.isActive, isFalse);
      expect(ease.valueAt(at(301)), isNull);
    });
  });

  test('the notification shows the same moving percentage as the app', () {
    final p = TranscriptionProgress(
        phase: TranscriptionPhase.processing, progress: 0, totalChunks: 4, completedChunks: 0, activeChunks: 1);
    expect(transcriptionNotificationText('Weekly sync', p, percent: 21),
        'Transcribing “Weekly sync” · 21% · 0/4 parts');
    const one = TranscriptionProgress(phase: TranscriptionPhase.processing, progress: 0);
    expect(transcriptionNotificationText('Weekly sync', one, percent: 63), 'Transcribing “Weekly sync” · 63%');
  });

  // Lead 2026-11-12: while a part waits out Gemini's 429, say so instead of
  // looking stuck (the existing label, notification and progress card).
  group('waiting for Gemini’s rate limit', () {
    const parts = TranscriptionProgress(
        phase: TranscriptionPhase.processing, progress: 0.25, totalChunks: 4, completedChunks: 1, activeChunks: 3);

    test('label and notification say "Waiting for Gemini (rate limit)…"; the percentage is unchanged', () {
      final waiting = parts.withRateLimited(true);
      expect(waiting.label, 'Waiting for Gemini (rate limit)…');
      expect(waiting.overallFraction, parts.overallFraction);
      expect(transcriptionNotificationText('Weekly sync', waiting, percent: 31),
          'Waiting for Gemini (rate limit)… “Weekly sync” · 31% · 1/4 parts');
      const one = TranscriptionProgress(phase: TranscriptionPhase.processing, progress: 0);
      expect(transcriptionNotificationText('Weekly sync', one.withRateLimited(true), percent: 63),
          'Waiting for Gemini (rate limit)… “Weekly sync”');
      // Cleared: back to the normal text.
      expect(waiting.withRateLimited(false).label, 'Transcribing (1/4 done)...');
      expect(transcriptionNotificationText('Weekly sync', waiting.withRateLimited(false), percent: 31),
          'Transcribing “Weekly sync” · 31% · 1/4 parts');
      expect(identical(parts.withRateLimited(false), parts), isTrue);
    });

    testWidgets('the recording page’s progress card shows it, on two lines at 320 dp', (tester) async {
      tester.view.physicalSize = const Size(960, 2000);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: TranscriptionProgressIndicator(progress: parts.withRateLimited(true), percent: 31),
          ),
        ),
      ));
      await tester.pump();
      expect(find.text('Waiting for Gemini (rate limit)…'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
