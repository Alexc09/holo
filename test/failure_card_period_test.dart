import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/transcription/widgets/summary_tab.dart';
import 'package:holo/features/transcription/widgets/transcript_states.dart';

// Failure cards: "<reason> · <date>. Your … is safe." with exactly one
// period, whether or not the reason ends in its own.
void main() {
  const keyReason = 'No key for Gemini. Add one in Models & defaults.';
  const keyBase = 'No key for Gemini. Add one in Models & defaults';

  group('failureReasonLine', () {
    test('a reason with its own period, then a date: the period goes', () {
      expect(failureReasonLine(keyReason, 'Today, 3:14 PM'), '$keyBase · Today, 3:14 PM.');
    });
    test('a reason without a period, then a date', () {
      expect(failureReasonLine('Gemini is busy right now', 'Today'), 'Gemini is busy right now · Today.');
    });
    test('no date: exactly one period', () {
      expect(failureReasonLine(keyReason, null), '$keyBase.');
      expect(failureReasonLine('Gemini is busy right now', null), 'Gemini is busy right now.');
      expect(failureReasonLine('Done. ', null), 'Done.');
    });
    test('? or ! with no date: no period added', () {
      expect(failureReasonLine('Is the key right?', null), 'Is the key right?');
      expect(failureReasonLine('Out of credit!', null), 'Out of credit!');
      expect(failureReasonLine('Is the key right?', 'Today'), 'Is the key right? · Today.');
    });
  });

  group('Transcription didn’t finish card', () {
    Future<String> body(WidgetTester tester, String reason, DateTime? at) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: TranscriptionFailedCard(reason: reason, at: at, onRetry: () {}, onDismiss: () {}),
          ),
        ),
      ));
      return tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').firstWhere((s) => s.startsWith('No key') || s.startsWith('Gemini'));
    }

    testWidgets('reason with a period and a date', (tester) async {
      final at = DateTime.now();
      expect(await body(tester, keyReason, at), '$keyBase · ${formatDay(at)}. Your recording is safe.');
    });
    testWidgets('reason with a period, no date', (tester) async {
      expect(await body(tester, keyReason, null), '$keyBase. Your recording is safe.');
    });
    testWidgets('reason without a period, with and without a date', (tester) async {
      final at = DateTime.now();
      expect(await body(tester, 'Gemini is busy right now', at),
          'Gemini is busy right now · ${formatDay(at)}. Your recording is safe.');
      expect(await body(tester, 'Gemini is busy right now', null), 'Gemini is busy right now. Your recording is safe.');
    });
  });

  group('The summary didn’t finish card', () {
    Future<String> body(WidgetTester tester, String reason, DateTime? at) async {
      final t = Transcript(
        id: 't',
        recordingId: 'r',
        fullText: 'Emily: We ship on Friday.',
        createdAt: DateTime(2026, 11, 15),
        summaryStatus: SummaryStatus.failed,
        summaryError: reason,
        summaryErrorAt: at,
      );
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: SummaryTab(
                transcript: t,
                segments: [
                  TranscriptSegment(
                    id: 1,
                    transcriptId: 't',
                    speakerId: 'A',
                    speakerLabel: 'Emily',
                    segmentText: 'We ship on Friday.',
                    startMs: 0,
                    endMs: 4000,
                    orderIndex: 0,
                  ),
                ],
                hasTranscript: true,
                isTranscribing: false,
                task: null,
                models: const [],
                onGenerate: () {},
                onAskFollowUp: () {},
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(find.text('The summary didn’t finish'), findsOneWidget);
      return tester
          .widgetList<RichText>(find.byType(RichText))
          .map((r) => r.text.toPlainText())
          .firstWhere((s) => s.contains('Your transcript is safe'));
    }

    const tail = ' Your transcript is safe. Try again, or pick another model.';

    testWidgets('reason with a period and a date', (tester) async {
      final at = DateTime.now();
      expect(await body(tester, keyReason, at), '$keyBase · Today.$tail');
    });
    testWidgets('reason with a period, no date', (tester) async {
      expect(await body(tester, keyReason, null), '$keyBase.$tail');
    });
    testWidgets('reason without a period, with and without a date', (tester) async {
      expect(await body(tester, 'Gemini is busy right now', DateTime.now()), 'Gemini is busy right now · Today.$tail');
      expect(await body(tester, 'Gemini is busy right now', null), 'Gemini is busy right now.$tail');
    });
  });
}
