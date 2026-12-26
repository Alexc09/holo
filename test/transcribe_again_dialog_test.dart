// Transcribe again's confirm and the Summary tab's earlier-transcript line
// Over a summary a cloud AI can remake, ⋮ ›
// Transcribe again offers Transcribe only and Transcribe and summarize; with
// no summary, or with AI on this phone only, one button. Before, it always had
// one button and said "This replaces the transcript and summary", while a new
// summary came only with Auto-summarize on. A summary Transcribe only kept
// says "Made from the earlier transcript." with Summarize again; a new summary
// takes the line away.
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart' show AiPlaceNotifier, cloudKeyReadyProvider, summaryOnPhoneProvider;
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/transcription/providers/phone_ai_view.dart';
import 'package:holo/features/transcription/widgets/summary_tab.dart';

import 'screens/harness.dart';

class _FrozenModels extends StateNotifier<LocalModelsState> implements LocalModelsNotifier {
  _FrozenModels(super.state);

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

/// Where AI runs = [place], every phone model downloaded, a cloud key saved.
List<Override> _place(AiPlace place) => [
      aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(place)),
      cloudKeyReadyProvider.overrideWithValue(true),
      localModelsProvider.overrideWith((ref) => _FrozenModels(LocalModelsState(
            catalog: phoneModelFacts.packs,
            loaded: true,
            readyPacks: {for (final p in phoneModelFacts.packs) p.id},
          ))),
    ];

/// r1's summary, kept by Transcribe only from an earlier transcript.
Future<void> _r1FromEarlier(AppDatabase db) async {
  final t = (await db.getTranscriptForRecording('r1'))!;
  await db.updateTranscript(TranscriptsCompanion(id: Value(t.id), summaryTranscriptId: const Value('older')));
}

/// r1 without its summary.
Future<void> _r1NoSummary(AppDatabase db) async {
  final t = (await db.getTranscriptForRecording('r1'))!;
  await db.clearSummary(t.id);
}

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
  }
}

Future<ScreenHarness> _open(WidgetTester tester,
        {RecordingTab tab = RecordingTab.summary,
        Future<void> Function(AppDatabase)? seed,
        List<Override> overrides = const []}) =>
    ScreenHarness.pump(tester,
        theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: tab), seedExtra: seed, overrides: overrides);

/// ⋮ › Transcribe again.
Future<void> _transcribeAgain(ScreenHarness h) async {
  await h.settle(800);
  await h.tapLabel('More');
  await h.tapText('Transcribe again', settleMs: 1200);
}

const _message = 'This makes a new transcript for “Weekly product sync”. Your chat and your own tags stay. '
    'Speaker names don’t carry over.';

void main() {
  group('the confirm', () {
    testWidgets('over a summary in the cloud: Transcribe only and Transcribe and summarize', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester);
        await _transcribeAgain(h);
        expect(find.text('Transcribe again?'), findsOneWidget);
        expect(find.text(_message), findsOneWidget);
        expect(find.text('Transcribe only'), findsOneWidget);
        expect(find.text('Transcribe and summarize'), findsOneWidget);
        expect(find.text('Cancel'), findsOneWidget);
        expect(find.textContaining('replaces the transcript and summary'), findsNothing,
            reason: 'it no longer promises a new summary');

        await h.tapText('Cancel', settleMs: 900);
        final t = await tester.runAsync(() => h.db.getTranscriptForRecording('r1'));
        expect(t!.summary, isNotNull, reason: 'Cancel changes nothing');
      });
    });

    testWidgets('no named speakers: nothing about names', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester,
            seed: (db) => db.customStatement('UPDATE transcript_segments SET speaker_id = \'A\', speaker_label = \'A\''));
        await _transcribeAgain(h);
        expect(find.textContaining('This makes a new transcript for'), findsOneWidget);
        expect(find.textContaining('Speaker names'), findsNothing);
      });
    });

    testWidgets('no summary: one Transcribe again button', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, seed: _r1NoSummary);
        await _transcribeAgain(h);
        expect(find.text(_message), findsOneWidget);
        expect(find.text('Transcribe only'), findsNothing);
        expect(find.text('Transcribe and summarize'), findsNothing);
        expect(find.text('Transcribe again').hitTestable(), findsOneWidget, reason: 'the one button');
        expect(find.text('Cancel'), findsOneWidget);
      });
    });

    testWidgets('AI on this phone only, over a summary: one button (no cloud summary can run)', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, tab: RecordingTab.transcript, overrides: _place(AiPlace.phone));
        // Straight to the confirm: no "where it runs" question (2026-11-22).
        await _transcribeAgain(h);
        expect(find.text('Transcribe again?'), findsOneWidget);
        expect(find.text('Transcribe only'), findsNothing);
        expect(find.text('Transcribe and summarize'), findsNothing);
        expect(find.text('Transcribe again').hitTestable(), findsOneWidget, reason: 'the one button');
      });
    });

    testWidgets('On this phone with the phone summary model picked, over a summary: the two buttons, as in the cloud',
        (tester) async {
      await _run(tester, () async {
        final h = await _open(tester,
            tab: RecordingTab.transcript,
            overrides: [..._place(AiPlace.phone), summaryOnPhoneProvider.overrideWithValue(true)]);
        await _transcribeAgain(h);
        // The phone writes summaries now: one job, one flow (LESSONS rule 5).
        expect(find.text('Transcribe only'), findsOneWidget);
        expect(find.text('Transcribe and summarize'), findsOneWidget);
      });
    });

    testWidgets('Both, over a summary: the two buttons (summaries run in the cloud)', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, tab: RecordingTab.transcript, overrides: _place(AiPlace.both));
        await _transcribeAgain(h);
        expect(find.text('Transcribe only'), findsOneWidget);
        expect(find.text('Transcribe and summarize'), findsOneWidget);
      });
    });
  });

  group('the earlier-transcript line', () {
    testWidgets('a kept summary says so; Summarize again opens Summarize; a new summary takes the line away',
        (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, seed: _r1FromEarlier);
        await h.settle(800);
        expect(find.text('Made from the earlier transcript.'), findsOneWidget);
        expect(find.bySemanticsLabel('Summarize again'), findsOneWidget);

        await h.tapLabel('Summarize again', settleMs: 1200);
        expect(find.text('Regenerate summary'), findsWidgets, reason: 'the same tray as Regenerate');

        final t = (await tester.runAsync(() => h.db.getTranscriptForRecording('r1')))!;
        final save = h.db.saveSummary(t.id, summary: 'Launch moved to June.', model: t.summaryModel ?? 'x');
        await h.settle(600);
        await tester.runAsync(() => save);
        await h.settle(600);
        expect(find.text('Made from the earlier transcript.'), findsNothing);
      });
    });

    testWidgets('a summary made from this transcript has no line', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester);
        await h.settle(800);
        expect(find.text('Summary'), findsWidgets);
        expect(find.text('Made from the earlier transcript.'), findsNothing);
      });
    });

    testWidgets('AI on this phone only: the line, without Summarize again', (tester) async {
      await _run(tester, () async {
        final h = await _open(tester, seed: _r1FromEarlier, overrides: _place(AiPlace.phone));
        await h.settle(800);
        expect(find.text('Made from the earlier transcript.'), findsOneWidget);
        expect(find.bySemanticsLabel('Summarize again'), findsNothing);
      });
    });

    for (final (width, scale, dir) in const [
      (320.0, 2.0, TextDirection.ltr),
      (320.0, 1.0, TextDirection.rtl),
      (411.0, 2.0, TextDirection.rtl),
    ]) {
      testWidgets('fits at $width dp, $scale× text, ${dir.name}; the button is a 44 dp target (the design minimum)', (tester) async {
        tester.view.physicalSize = Size(width * 3, 2400);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp.router(
          theme: AppTheme.fromMode(HoloThemeId.light),
          routerConfig: GoRouter(routes: [
            GoRoute(
              path: '/',
              builder: (context, _) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                child: Directionality(
                  textDirection: dir,
                  child: Scaffold(
                    body: Padding(
                      padding: const EdgeInsets.all(16),
                      child: EarlierTranscriptLine(onSummarizeAgain: () {}),
                    ),
                  ),
                ),
              ),
            ),
          ]),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Made from the earlier transcript.'), findsOneWidget);
        final button = find.bySemanticsLabel('Summarize again');
        expect(tester.getSize(button).height, greaterThanOrEqualTo(HoloSpace.touchTargetMin));
      });
    }
  });
}
