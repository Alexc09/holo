// The gist (1.1.3): the one-line "what this recording is about" that Ask
// across recordings reads first. It shows read-only under a recording's
// title, meta and tags (wrapping, at most 3 lines, even at large text), and
// it is a Home row's line: "Writing the summary…" first, then the gist,
// then the summary's first line, then the old no-summary texts.
// Names: common American first names only (user rule).
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/home/widgets/recording_list_tile.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

import 'screens/harness.dart';
import 'support/app_harness.dart';
import 'support/seed.dart';

const _gist = 'Daniel and Sarah move the beta launch to March.';
final _long = List.filled(12, 'Mike walks Emily through the budget, the hiring plan and the launch dates.').join(' ');

void main() {
  group('recording page', () {
    Future<ScreenHarness> open(WidgetTester tester, String id, {String? gist}) async {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        seedExtra: gist == null ? null : (db) => db.saveGist('t-r1', gist),
      );
      h.router.push(HoloRoutes.transcript(id));
      await h.settle(1200);
      return h;
    }

    final line = find.byKey(const ValueKey('recording-gist'));

    testWidgets('the gist shows under the tags, in the secondary style', (tester) async {
      await loadAppFonts();
      try {
        await open(tester, 'r1', gist: _gist);
        expect(line, findsOneWidget);
        final text = tester.widget<Text>(line);
        expect(text.data, _gist);
        expect((text.maxLines, text.overflow), (3, TextOverflow.ellipsis));
        expect(tester.getTopLeft(line).dy, greaterThan(tester.getTopLeft(find.text('Weekly product sync').first).dy));
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('no gist: no line (a summary alone doesn’t add one)', (tester) async {
      await loadAppFonts();
      try {
        await open(tester, 'r1');
        expect(line, findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('large text: a long gist wraps to 3 lines and ends in an ellipsis, nothing overflows', (tester) async {
      await loadAppFonts();
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      try {
        await open(tester, 'r1', gist: _long);
        final p = tester.renderObject<RenderParagraph>(find.descendant(of: line, matching: find.byType(RichText)));
        expect(p.didExceedMaxLines, isTrue);
        final boxes = p.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: p.text.toPlainText().length));
        expect({for (final b in boxes) b.top.round()}.length, 3, reason: 'three painted lines');
        expect(tester.takeException(), isNull);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  });

  group('Home row line', () {

    Recording rec() => Recording(
          id: 'r',
          title: 'Weekly sync',
          folder: 'Default',
          audioFilePath: '/nowhere/r.m4a',
          durationMs: 60000,
          fileSize: 1,
          isTranscribed: true,
          createdAt: DateTime(2026, 11, 7, 12),
          jobStatus: JobStatus.idle,
        );

    Future<Transcript> transcript(WidgetTester tester,
        {String? gist, String? summary, SummaryStatus? status, String fullText = 'Hello.'}) async {
      final db = memoryDb();
      late Transcript t;
      await tester.runAsync(() async {
        await seedRecording(db, 'r', title: 'Weekly sync');
        await db.insertTranscript(TranscriptsCompanion.insert(
          id: 't',
          recordingId: 'r',
          fullText: fullText,
          gist: Value(gist),
          summary: Value(summary),
          summaryStatus: Value(status ?? SummaryStatus.idle),
        ));
        t = (await db.getTranscriptForRecording('r'))!;
        await db.close();
      });
      return t;
    }

    Future<void> pump(WidgetTester tester, Transcript t) async {
      KeyHealth.resetForTest();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          transcriptionStatusProvider('r').overrideWithValue(const TranscriptionStatus(state: TranscriptionState.transcribed)),
          hasAnyKeyProvider.overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Scaffold(body: SizedBox(width: 360, child: RecordingListTile(recording: rec(), transcript: t))),
        ),
      ));
      await tester.pump();
    }

    testWidgets('the gist wins over the summary’s first line', (tester) async {
      await pump(tester, await transcript(tester, gist: _gist, summary: 'Overview of the sync.\nMore.'));
      expect(find.text(_gist), findsOneWidget);
      expect(find.text('Overview of the sync.'), findsNothing);
    });

    testWidgets('no gist: the summary’s first line, as before', (tester) async {
      await pump(tester, await transcript(tester, summary: 'Overview of the sync.\nMore.'));
      expect(find.text('Overview of the sync.'), findsOneWidget);
    });

    testWidgets('a summary being written still says so, gist or not', (tester) async {
      await pump(tester, await transcript(tester, gist: _gist, status: SummaryStatus.running));
      expect(find.text('Writing the summary…'), findsOneWidget);
      expect(find.text(_gist), findsNothing);
    });

    testWidgets('neither: "Transcribed · no summary yet"', (tester) async {
      await pump(tester, await transcript(tester));
      expect(find.text('Transcribed · no summary yet'), findsOneWidget);
    });

    testWidgets('a transcript with no words: "No speech found" (QA 1.1.8 Bug 7)', (tester) async {
      await pump(tester, await transcript(tester, fullText: ' \n '));
      expect(find.text('No speech found'), findsOneWidget);
      expect(find.text('Transcribed · no summary yet'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('No speech found')), findsOneWidget);
    });
  });
}
