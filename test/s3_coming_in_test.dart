import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/api/transcription_client.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/transcription/services/background_transcription_manager.dart';
import 'package:vesper/features/transcription/widgets/coming_in_list.dart';

TranscriptionSegment seg(String speaker, double start, double end, String text) =>
    TranscriptionSegment(speaker: speaker, start: start, end: end, text: text);

final s1 = seg('A', 0, 12.4, 'Let us walk through v3 screen by screen.');
final s2 = seg('B', 28, 40, 'The progress bar helps a lot.');
final s3 = seg('A', 75, 90, 'Agreed, keep it.');

Future<void> pump(WidgetTester tester, PartialTranscript p, {bool reduceMotion = false}) => tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: Scaffold(body: SingleChildScrollView(child: ComingInList(partial: p))),
        ),
      ),
    );

double opacityOf(WidgetTester tester, int row) => tester
    .widget<FadeTransition>(find.descendant(of: find.byKey(ComingInList.rowKey(row)), matching: find.byType(FadeTransition)))
    .opacity
    .value;

void main() {
  group('COMING IN (partial transcript)', () {
    testWidgets('shows only the finished chunks, in order, with speaker, time and text', (tester) async {
      await pump(tester, PartialTranscript(segments: [s1, s2, s3], chunksDone: 2, totalChunks: 8));
      await tester.pumpAndSettle();
      expect(find.text('COMING IN'), findsOneWidget);
      expect(find.text('Let us walk through v3 screen by screen.'), findsOneWidget);
      expect(find.text('The progress bar helps a lot.'), findsOneWidget);
      expect(find.text('0:00'), findsOneWidget);
      expect(find.text('0:28'), findsOneWidget);
      expect(find.text('1:15'), findsOneWidget);
      expect(find.text('A'), findsNWidgets(2));
      expect(find.text('B'), findsOneWidget);
      // Rows keep the chunk order top to bottom.
      final y1 = tester.getTopLeft(find.text('Let us walk through v3 screen by screen.')).dy;
      final y3 = tester.getTopLeft(find.text('Agreed, keep it.')).dy;
      expect(y1, lessThan(y3));
      expect(find.bySemanticsLabel(RegExp(r'Transcript so far, 2 of 8 parts')), findsOneWidget);
    });

    testWidgets('nothing is shown without segments (no fake lines)', (tester) async {
      await pump(tester, const PartialTranscript(segments: [], chunksDone: 0, totalChunks: 8));
      expect(find.text('COMING IN'), findsNothing);
    });

    testWidgets('a new chunk rises in once (260 ms); rows already on screen keep their state and do not re-animate',
        (tester) async {
      await pump(tester, PartialTranscript(segments: [s1, s2], chunksDone: 1, totalChunks: 8));
      expect(opacityOf(tester, 0), 0); // entrance starts at 0
      await tester.pumpAndSettle();
      expect(opacityOf(tester, 0), 1);
      final row0 = tester.state(find.byKey(ComingInList.rowKey(0)));
      final row1 = tester.state(find.byKey(ComingInList.rowKey(1)));

      // Chunk 2 lands: one more row.
      await pump(tester, PartialTranscript(segments: [s1, s2, s3], chunksDone: 2, totalChunks: 8));
      await tester.pump(const Duration(milliseconds: 100));
      expect(identical(tester.state(find.byKey(ComingInList.rowKey(0))), row0), isTrue);
      expect(identical(tester.state(find.byKey(ComingInList.rowKey(1))), row1), isTrue);
      expect(opacityOf(tester, 0), 1);
      expect(opacityOf(tester, 1), 1);
      final mid = opacityOf(tester, 2);
      expect(mid, greaterThan(0));
      expect(mid, lessThan(1));
      await tester.pump(const Duration(milliseconds: 200)); // > 260 ms in all
      expect(opacityOf(tester, 2), 1);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('provisional speakers: the caption says names may change', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ComingInList(
              partial: PartialTranscript(segments: [s1], chunksDone: 1, totalChunks: 8),
              provisionalSpeakers: true,
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Speaker names may change when all parts are in.'), findsOneWidget);
    });

    testWidgets('reduced motion: rows appear instantly', (tester) async {
      await pump(tester, PartialTranscript(segments: [s1, s2], chunksDone: 1, totalChunks: 8), reduceMotion: true);
      expect(opacityOf(tester, 0), 1);
      expect(opacityOf(tester, 1), 1);
      expect(tester.hasRunningAnimations, isFalse);
    });
  });
}
