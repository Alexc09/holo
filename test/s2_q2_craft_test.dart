// Q2 craft findings on the recording page and chat (S2): #2 Chat tab
// entrance, #3 a finished answer stays above the composer, #7 filled play
// icon, #16 old transcripts (leading spaces, "Speaker A" chips, chip row to
// the screen edge), plus a transcript with no lines on the Chat tab and tags.
import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/router/holo_routes.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_theme_ext.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/holo_icon.dart';
import 'package:vesper/core/widgets/quiet_tabs.dart';
import 'package:vesper/features/chat/view_models/chat_view_model.dart';
import 'package:vesper/features/chat/widgets/chat_bubbles.dart';
import 'package:vesper/features/chat/widgets/chat_composer.dart';
import 'package:vesper/features/chat/widgets/chat_empty_state.dart';
import 'package:vesper/features/transcription/widgets/audio_player_bar.dart';
import 'package:vesper/features/transcription/widgets/editable_segment_tile.dart';

import 'screens/harness.dart';

/// A chat whose state the test sets by hand (a stream in progress, then the
/// finished answer), on top of the real one loaded from the database.
class _FakeChat extends ChatViewModel {
  static _FakeChat? last;

  @override
  Future<ChatState> build(String recordingId) {
    last = this;
    return super.build(recordingId);
  }

  void put(ChatState s) => state = AsyncData(s);
}

Future<void> _seedEmpty(AppDatabase db) async {
  final t = await db.getTranscriptForRecording('r1');
  await (db.delete(db.transcriptSegments)..where((s) => s.transcriptId.equals(t!.id))).go();
  await (db.update(db.transcripts)..where((x) => x.id.equals(t!.id)))
      .write(const TranscriptsCompanion(summary: Value(null), summaryJson: Value(null)));
}

/// r1 as an old transcript: Emma unnamed (id and label "A", as the
/// diarizer stores it) and one line starting with spaces.
Future<void> _seedOld(AppDatabase db) async {
  final t = await db.getTranscriptForRecording('r1');
  await (db.update(db.transcriptSegments)..where((s) => s.transcriptId.equals(t!.id) & s.speakerId.equals('s1')))
      .write(const TranscriptSegmentsCompanion(speakerId: Value('A'), speakerLabel: Value('A')));
  final first = (await db.getSegments(t!.id)).first;
  await (db.update(db.transcriptSegments)..where((s) => s.id.equals(first.id)))
      .write(TranscriptSegmentsCompanion(segmentText: Value('   ${first.segmentText}')));
}

void main() {
  group('#7 play icon', () {
    testWidgets('filled while paused, stroke pause while playing', (tester) async {
      Future<HoloIcons> iconFor(bool playing) async {
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Scaffold(body: Center(child: PlayButton(playing: playing, onTap: () {}))),
        ));
        return tester.widget<HoloIcon>(find.byType(HoloIcon)).icon;
      }

      expect(await iconFor(false), HoloIcons.playFill);
      expect(await iconFor(true), HoloIcons.pause);
    });
  });

  group('#16 old transcripts', () {
    testWidgets('chip says Speaker A, text is trimmed, chip row reaches the screen edges', (tester) async {
      await loadAppFonts();
      try {
        final h = await ScreenHarness.pump(tester,
            theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.transcript), seedExtra: _seedOld);
        await h.settle(800);
        expect(find.text('Speaker A'), findsWidgets, reason: 'the legend chip names the unnamed speaker');
        // No chip reads a bare "A" next to the "A" avatar.
        final row = find.byWidgetPredicate((w) => w is ListView && w.scrollDirection == Axis.horizontal);
        final chipTexts = tester
            .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
            .map((t) => t.data)
            .toList();
        expect(chipTexts.where((t) => t == 'A'), hasLength(1), reason: 'only the avatar initial: $chipTexts');
        expect(chipTexts, contains('Speaker A'));

        // Select / Edit in accent ink, as in the design.
        for (final label in ['Select', 'Edit']) {
          final accent = tester.element(find.text(label)).holo.accentInk;
          expect(tester.widget<Text>(find.text(label)).style?.color, accent, reason: label);
        }

        // The line's header names the speaker the same way.
        expect(find.descendant(of: find.byType(EditableSegmentTile).first, matching: find.text('Speaker A')), findsOneWidget);
        expect(find.descendant(of: find.byType(EditableSegmentTile).first, matching: find.text('A')), findsOneWidget,
            reason: 'only the avatar initial');

        final tile = tester.widgetList<EditableSegmentTile>(find.byType(EditableSegmentTile)).first;
        expect(tile.segment.segmentText.startsWith('   '), isTrue, reason: 'stored text keeps its spaces');
        // The line renders as selectable text (an EditableText inside).
        final shown = find.descendant(of: find.byType(EditableSegmentTile).first, matching: find.byType(EditableText));
        final texts = tester.widgetList<EditableText>(shown).map((e) => e.controller.text).toList();
        expect(texts.any((s) => s == tile.segment.segmentText.trim()), isTrue, reason: 'shown without the leading spaces: $texts');

        // The horizontal chip list spans the whole screen width.
        expect(row, findsOneWidget);
        final r = tester.getRect(row);
        final screenW = tester.view.physicalSize.width / tester.view.devicePixelRatio;
        expect(r.left, closeTo(0, 0.5));
        expect(r.right, closeTo(screenW, 0.5));
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  });

  group('a transcript with no lines', () {
    testWidgets('Chat tab: no suggestions, composer off with a short hint', (tester) async {
      await loadAppFonts();
      try {
        final h = await ScreenHarness.pump(tester,
            theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.chat), seedExtra: _seedEmpty);
        await h.settle(800);
        expect(find.text('No speech found in this recording'), findsOneWidget);
        expect(find.byType(ChatEmptyState), findsNothing, reason: 'no suggested questions about nothing');
        final composer = tester.widget<ChatComposer>(find.byType(ChatComposer));
        expect(composer.enabled, isFalse);
        expect(find.text('No speech to ask about'), findsOneWidget);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('no Suggest tags / Retag', (tester) async {
      await loadAppFonts();
      try {
        final h = await ScreenHarness.pump(tester,
            theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.summary), seedExtra: _seedEmpty);
        await h.settle(800);
        expect(find.text('Suggest tags'), findsNothing);
        expect(find.text('Retag'), findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  });

  group('#2 Chat tab entrance', () {
    testWidgets('composer from the first frame, header collapses over several frames', (tester) async {
      await loadAppFonts();
      try {
        final h = await ScreenHarness.pump(tester,
            theme: HoloThemeId.light, route: HoloRoutes.transcript('r-longchat', tab: RecordingTab.summary), reducedMotion: false);
        await h.settle(800);
        expect(find.byType(ChatComposer), findsNothing);
        final tabsTop0 = tester.getTopLeft(find.byType(QuietTabs)).dy;

        await tester.tap(find.descendant(of: find.byType(QuietTabs), matching: find.text('Chat')));
        await tester.pump();
        expect(find.byType(ChatComposer), findsOneWidget, reason: 'laid out on the first frame of the change');

        final tops = <double>[];
        for (var i = 0; i < 30; i++) {
          // Real time for the database, as on the phone; 16 ms frames.
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
          await tester.pump(const Duration(milliseconds: 16));
          tops.add(tester.getTopLeft(find.byType(QuietTabs)).dy);
        }
        await h.settle(600);
        final end = tester.getTopLeft(find.byType(QuietTabs)).dy;
        expect(end, lessThan(tabsTop0 - 50), reason: 'the long chat opens collapsed');
        final between = tops.where((y) => y < tabsTop0 - 1 && y > end + 1).toSet();
        expect(between.length, greaterThanOrEqualTo(3), reason: 'glides, not a one-frame cut: $tops');

        // Settled: the last answer's end sits above the composer.
        final composerTop = tester.getTopLeft(find.byType(ChatComposer)).dy;
        final lastAnswer = find.byType(AiAnswer).last;
        expect(tester.getBottomLeft(lastAnswer).dy, lessThanOrEqualTo(composerTop + 1));
        // The page's first guess at the composer's height is its real one,
        // so nothing shifts once it is measured.
        expect(tester.getSize(find.byType(ChatComposer)).height, closeTo(112, 0.5)); // 44 dp text box (R3)
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  });

  group('#3 a finished answer stays above the composer', () {
    testWidgets('sources of the answer you followed end above the composer', (tester) async {
      await loadAppFonts();
      try {
        final h = await ScreenHarness.pump(tester,
            theme: HoloThemeId.light,
            route: HoloRoutes.transcript('r-longchat', tab: RecordingTab.chat),
            overrides: [chatViewModelProvider.overrideWith(_FakeChat.new)]);
        await h.settle(1000);
        final vm = _FakeChat.last!;
        final base = vm.state.value!;
        final t = await tester.runAsync(() => h.db.getTranscriptForRecording('r-longchat'));
        final segs = (await tester.runAsync(() => h.db.getSegments(t!.id)))!;
        final ask = ChatMessage(
          id: 'q-new', recordingId: 'r-longchat', role: 'user', content: 'What did we decide about the launch date?',
          model: base.selectedModel.id, createdAt: DateTime(2026, 11, 8), stopped: false);
        const answer = 'We agreed to hold the launch date and revisit it at Thursday’s review. '
            'Pricing stays as proposed, and support gets the new runbook before the beta opens. '
            'Marketing will prepare two versions of the announcement, one for each outcome.';

        vm.put(base.copyWith(messages: [...base.messages, ask], isSending: true, streamingText: () => answer));
        await h.settle(600);
        vm.put(base.copyWith(
          messages: [
            ...base.messages,
            ask,
            ChatMessage(
              id: 'a-new', recordingId: 'r-longchat', role: 'assistant', content: answer,
              model: base.selectedModel.id, createdAt: DateTime(2026, 11, 8), costUsd: 0.002,
              sources: '[${segs[0].id},${segs[1].id},${segs[2].id}]', stopped: false),
          ],
          isSending: false,
          streamingText: () => null,
        ));
        await h.settle(800);

        final composerTop = tester.getTopLeft(find.byType(ChatComposer)).dy;
        final sources = find.byType(SourcesList).last;
        expect(sources, findsOneWidget);
        expect(tester.getBottomLeft(sources).dy, lessThanOrEqualTo(composerTop + 1),
            reason: 'the new answer\'s sources are in view, not under the composer');
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  });
}
