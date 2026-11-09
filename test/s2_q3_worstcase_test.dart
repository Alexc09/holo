// Q3 worst-case findings on the recording page and chat (S2): #3 segment
// header, #4 model names, #5 summary markdown, #9 empty transcript, #10 many
// tags, #11 right-to-left user content, #17 mini-player time, #18 tabular
// figures only on numbers.
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/router/holo_routes.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_theme_ext.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/utils/constants.dart';
import 'package:vesper/core/utils/content_direction.dart';
import 'package:vesper/core/utils/markdown_text.dart';
import 'package:vesper/core/utils/model_names.dart';
import 'package:vesper/features/chat/widgets/answer_markdown.dart';
import 'package:vesper/features/chat/widgets/chat_bubbles.dart';
import 'package:vesper/features/transcription/providers/tag_provider.dart';
import 'package:vesper/features/transcription/services/summary_service.dart';
import 'package:vesper/features/transcription/widgets/audio_player_bar.dart';
import 'package:vesper/features/transcription/widgets/editable_segment_tile.dart';
import 'package:vesper/features/transcription/widgets/summary_tab.dart';
import 'package:vesper/features/transcription/widgets/tag_chips.dart';

import 'screens/harness.dart';

/// Pumps [child] in the app theme at [width] dp and [scale] text size.
Future<void> _pump(WidgetTester tester, Widget child, {double width = 360, double scale = 1, List<Override> overrides = const []}) async {
  await loadAppFonts();
  tester.view.physicalSize = Size(width * 3, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: SingleChildScrollView(
            // The recording page's 20 dp tab-panel sides.
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s5),
            child: child,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

TranscriptSegment _seg(String speaker, String text, {int startMs = 0, int endMs = 21000, int id = 1}) => TranscriptSegment(
      id: id,
      transcriptId: 't',
      speakerId: 's$id',
      speakerLabel: speaker,
      startMs: startMs,
      endMs: endMs,
      segmentText: text,
      orderIndex: id,
    );

Widget _tile(TranscriptSegment s, {bool nowPlaying = false}) => EditableSegmentTile(
      segment: s,
      speakerColor: const Color(0xFF3B82F6),
      editMode: false,
      selectMode: false,
      isSelected: false,
      searchQuery: '',
      onTapTimestamp: () {},
      onToggleSelect: () {},
      onTextEdited: (_) {},
      onSpeakerTap: () {},
      nowPlaying: nowPlaying,
    );

/// Every painted paragraph's text, joined.
String _painted(WidgetTester tester) =>
    tester.widgetList<RichText>(find.byType(RichText)).map((r) => r.text.toPlainText()).join('\n');

/// The style of the run of text [part] inside any painted paragraph.
TextStyle? _styleOf(WidgetTester tester, String part) {
  TextStyle? found;
  for (final r in tester.widgetList<RichText>(find.byType(RichText))) {
    r.text.visitChildren((span) {
      if (span is TextSpan && span.text == part) found = span.style;
      return found == null;
    });
    if (found != null) break;
  }
  return found;
}

RenderParagraph _paragraph(WidgetTester tester, String text) =>
    tester.renderObject<RenderParagraph>(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == text));

/// The direction [text] is laid out in, as a Text or a SelectableText.
TextDirection _dirOf(WidgetTester tester, String text) {
  final rich = find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == text);
  if (rich.evaluate().isNotEmpty) return tester.renderObject<RenderParagraph>(rich).textDirection;
  final editable = find.byWidgetPredicate((w) => w is EditableText && w.controller.text == text);
  expect(editable, findsOneWidget, reason: '"$text" not found');
  return tester.widget<EditableText>(editable).textDirection!;
}

Transcript _transcript({String? summaryJson}) => Transcript(
      id: 't',
      recordingId: 'r',
      fullText: 'x',
      createdAt: DateTime(2026, 11, 7),
      summaryStatus: SummaryStatus.idle,
      summaryJson: summaryJson,
      summaryModel: 'global.anthropic.claude-sonnet-5-5',
      summaryAt: DateTime(2026, 11, 7),
    );

Widget _summaryTab(Transcript t, List<TranscriptSegment> segs) => SummaryTab(
      transcript: t,
      segments: segs,
      hasTranscript: true,
      isTranscribing: false,
      task: null,
      models: AppConstants.availableModels,
      onGenerate: () {},
      onAskFollowUp: () {},
    );

void main() {
  // The Summary rule's wave (D15) pauses off screen via a VisibilityDetector,
  // whose 500 ms batching timer would otherwise outlive a test.
  setUpAll(() => VisibilityDetectorController.instance.updateInterval = Duration.zero);

  group('#3 segment header never hides the speaker', () {
    const name = 'Dr. Aleksandra Wiśniewska-Kowalczyk';
    for (final (width, scale) in [(320.0, 2.0), (320.0, 1.3), (360.0, 1.0)]) {
      testWidgets('long name, 10:00:00 time, "Paused" at ${width.round()} dp ${scale}x', (tester) async {
        await _pump(tester, _tile(_seg(name, 'Okay, let us start.', startMs: 36000000, endMs: 36021000), nowPlaying: true),
            width: width, scale: scale);
        expect(tester.takeException(), isNull, reason: 'no overflow');
        final nameBox = tester.getRect(find.text(name));
        final paused = tester.getRect(find.text('Paused'));
        final time = tester.getRect(find.text('10:00:00 – 10:00:21'));
        expect(nameBox.width, greaterThan(150), reason: 'the name keeps its room');
        expect(_paragraph(tester, name).didExceedMaxLines, isFalse, reason: 'the whole name shows');
        expect(time.top, greaterThanOrEqualTo(nameBox.bottom - 1), reason: 'time wraps under the name');
        final screen = tester.view.physicalSize.width / tester.view.devicePixelRatio;
        expect(paused.right, lessThanOrEqualTo(screen));
        expect(time.right, lessThanOrEqualTo(screen));
      });
    }

    testWidgets('a short name keeps name · time · state on one line', (tester) async {
      await _pump(tester, _tile(_seg('Jo', 'Yes.'), nowPlaying: true), width: 412);
      final name = tester.getRect(find.text('Jo'));
      final time = tester.getRect(find.text('0:00 – 0:21'));
      final paused = tester.getRect(find.text('Paused'));
      expect(time.left, greaterThan(name.right));
      expect(paused.left, greaterThan(time.right));
      expect((time.bottom - name.bottom).abs(), lessThan(3), reason: 'same line');
      expect((paused.bottom - name.bottom).abs(), lessThan(3), reason: 'same line');
    });
  });

  group('#4 any model id reads as its name', () {
    const custom = AIModel(id: 'arn:aws:bedrock:ap-southeast-1:123:inference-profile/llama5', displayName: 'My Llama', provider: 'bedrock');
    final models = [...AppConstants.availableModels, custom];
    for (final (id, name) in [
      ('global.anthropic.claude-sonnet-5-5', 'Claude Sonnet 5.5'),
      ('us.anthropic.claude-sonnet-5-5-v1:0', 'Claude Sonnet 5.5'),
      ('anthropic.claude-opus-5-5', 'Claude Opus 5.5'),
      ('claude-haiku-5-5', 'Claude Haiku 5.5'),
      ('gpt-6-luna', 'GPT-6 Luna'),
      ('global.anthropic.claude-sonnet-5', 'Claude Sonnet 5'),
      ('eu.anthropic.claude-3-5-haiku-20241022-v1:0', 'Claude 3.5 Haiku'),
      ('arn:aws:bedrock:ap-southeast-1:123:inference-profile/llama5', 'My Llama'),
      ('gpt-5.6-terra', 'gpt-5.6-terra'),
    ]) {
      test('$id → $name', () => expect(modelDisplayName(models, id), name));
    }
  });

  group('#5 summary markdown', () {
    test('stripMarkdown and the Home row line', () {
      expect(stripMarkdown('# Overview'), 'Overview');
      expect(stripMarkdown('- **Ship** the _beta_ by `Friday`'), 'Ship the beta by Friday');
      expect(stripMarkdown('  - nested *point*'), 'nested point');
      expect(stripMarkdown('See [the doc](https://x.example.com/a) now'), 'See the doc now');
      expect(stripMarkdown('snake_case_name stays'), 'snake_case_name stays');
      expect(stripMarkdown('---'), '');
      expect(firstPlainLine('# Overview\n\nThe team agreed on **pricing**.'), 'The team agreed on pricing.');
      expect(firstPlainLine('## Overview'), 'Overview', reason: 'a lone heading is still a line');
      expect(const StructuredSummary(overview: '# Overview\n**Pricing** moves to Q1.').firstLine, 'Pricing moves to Q1.');
      expect(const StructuredSummary.legacy('Plain old summary.\nSecond line').firstLine, 'Plain old summary.');
    });

    testWidgets('the Summary tab renders it like chat', (tester) async {
      final json = const StructuredSummary(
        overview: '# Overview\n\nThe team agreed on **pricing** and `v2`.\n\n## Risks\n- Legal _review_ in Dubai',
        points: ['**Ship** the beta by Friday'],
        decisions: ['Freeze hiring until the *board* meets'],
        actions: [SummaryAction(owner: 'Jo', text: 'Send the **deck**')],
      ).toJsonString();
      await _pump(tester, _summaryTab(_transcript(summaryJson: json), [_seg('Jo', 'hi')]));
      expect(tester.takeException(), isNull);
      final text = _painted(tester);
      for (final symbol in ['#', '**', '`', '_review_', '*board*']) {
        expect(text, isNot(contains(symbol)), reason: 'no literal "$symbol"');
      }
      expect(find.byType(AnswerMarkdown), findsOneWidget);
      expect(_styleOf(tester, 'pricing')?.fontWeight, FontWeight.w700);
      expect(_styleOf(tester, 'Ship')?.fontWeight, FontWeight.w700);
      expect(_styleOf(tester, 'deck')?.fontWeight, FontWeight.w700);
      expect(_styleOf(tester, 'board')?.fontStyle, FontStyle.italic);
      expect(_styleOf(tester, 'Overview')?.fontWeight, FontWeight.w700, reason: 'heading');
      expect(text, contains('Claude Sonnet 5.5'), reason: 'by-line names the model (#4)');
    });
  });

  group('#9 a transcript with no lines', () {
    Future<void> seedEmpty(AppDatabase db) async {
      final t = await db.getTranscriptForRecording('r1');
      await (db.delete(db.transcriptSegments)..where((s) => s.transcriptId.equals(t!.id))).go();
      await (db.update(db.transcripts)..where((x) => x.id.equals(t!.id)))
          .write(const TranscriptsCompanion(summary: Value(null), summaryJson: Value(null)));
    }

    testWidgets('Transcript tab says so and offers Transcribe again', (tester) async {
      await loadAppFonts();
      try {
        final h = await ScreenHarness.pump(tester,
            theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.transcript), seedExtra: seedEmpty);
        await h.settle(800);
        expect(find.text('No speech found in this recording'), findsOneWidget);
        expect(find.text('Transcribe again'), findsOneWidget);
        expect(find.text('Select'), findsNothing, reason: 'no tools over an empty page');
        await h.tapText('Transcribe again', settleMs: 800);
        expect(find.text('Transcribe again?'), findsOneWidget, reason: 'asks first, like ⋮ › Transcribe again');
      } finally {
        await ScreenHarness.finish(tester);
      }
    });

    testWidgets('Summary tab offers no Generate summary', (tester) async {
      await loadAppFonts();
      try {
        final h = await ScreenHarness.pump(tester,
            theme: HoloThemeId.light, route: HoloRoutes.transcript('r1', tab: RecordingTab.summary), seedExtra: seedEmpty);
        await h.settle(800);
        expect(find.text('No speech found in this recording'), findsOneWidget);
        expect(find.text('Generate summary'), findsNothing);
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  });

  group('#10 many tags collapse to two rows', () {
    final many = [
      for (final (i, t) in [
        'meeting', 'product', 'roadmap', 'q4-planning-and-budget-review-2026', 'customer', 'apac', 'pricing', 'hiring',
        'northwind-industries-holdings', 'okrs', 'x', 'ux', 'research', 'interview', 'design', 'eng', 'sales', 'marketing',
        'support', 'finance', 'ops', 'board', 'investor-update', 'retro', 'standup', 'one-on-one', 'personal', 'ideas',
        'todo', 'legal-and-compliance-follow-ups', 'growth', 'brand', 'pilot', 'launch',
      ].indexed)
        RecordingTag(id: i, recordingId: 'r', tag: t, isAutoGenerated: false, createdAt: DateTime(2026)),
    ];

    Future<void> pumpTags(WidgetTester tester, List<RecordingTag> tags, {double width = 360, double scale = 1}) => _pump(
          tester,
          const TagChips(recordingId: 'r', hasTranscript: true),
          width: width,
          scale: scale,
          overrides: [tagsForRecordingProvider('r').overrideWith((ref) => Stream.value(tags))],
        ).then((_) => tester.pump());

    /// Distinct row tops of the tag chips plus the "+N more" chip.
    Set<double> tagRows(WidgetTester tester) => {
          for (final e in find.byWidgetPredicate((w) => w is Text && (many.any((t) => t.tag == w.data) || (w.data ?? '').endsWith(' more'))).evaluate())
            (tester.getRect(find.byWidget(e.widget)).top).roundToDouble(),
        };

    for (final (width, scale) in [(360.0, 1.0), (320.0, 2.0), (412.0, 1.3)]) {
      testWidgets('34 tags at ${width.round()} dp ${scale}x: two rows, then "+N more" shows all', (tester) async {
        await pumpTags(tester, many, width: width, scale: scale);
        expect(tester.takeException(), isNull);
        final more = find.textContaining(RegExp(r'^\+\d+ more$'));
        expect(more, findsOneWidget);
        final hidden = int.parse(RegExp(r'\d+').firstMatch(tester.widget<Text>(more).data!)![0]!);
        final shown = many.where((t) => find.text(t.tag).evaluate().isNotEmpty).length;
        expect(shown + hidden, many.length);
        expect(shown, greaterThan(0));
        expect(tagRows(tester).length, lessThanOrEqualTo(2), reason: 'tags and "+N more" in two rows');
        expect(find.text('Add tag'), findsOneWidget, reason: 'actions stay');

        await tester.tap(more);
        await tester.pump();
        for (final t in many) {
          expect(find.text(t.tag), findsOneWidget, reason: '${t.tag} shown after "+N more"');
        }
        expect(find.text('Show fewer'), findsOneWidget);
        await tester.ensureVisible(find.text('Show fewer'));
        await tester.pump();
        await tester.tap(find.text('Show fewer'));
        await tester.pump();
        expect(more, findsOneWidget);
      });
    }

    testWidgets('a few tags show without "+N more"', (tester) async {
      final few = [many[0], many[1], many[10]];
      await pumpTags(tester, few);
      expect(find.textContaining(' more'), findsNothing);
      expect(find.text('Show fewer'), findsNothing);
      for (final t in few) {
        expect(find.text(t.tag), findsOneWidget);
      }
    });
  });

  group('#11 right-to-left user content', () {
    test('direction per string', () {
      expect(contentDirection('اجتماع مراجعة المنتج الأسبوعي'), TextDirection.rtl);
      expect(contentDirection('פגישת צוות'), TextDirection.rtl);
      expect(contentDirection('Weekly product sync'), TextDirection.ltr);
      expect(contentDirection('产品周会'), TextDirection.ltr);
      expect(contentDirection('12:04'), TextDirection.ltr);
    });

    testWidgets('an Arabic transcript line and speaker read right-to-left, an English one left-to-right', (tester) async {
      const ar = 'نحن بحاجة إلى موافقة الفريق القانوني قبل الإطلاق في دبي';
      const name = 'محمد عبد الرحمن';
      await _pump(tester, Column(children: [_tile(_seg(name, ar)), _tile(_seg('Jo', 'Yes.', id: 2, startMs: 30000, endMs: 31000))]));
      expect(_dirOf(tester, ar), TextDirection.rtl);
      expect(_dirOf(tester, name), TextDirection.rtl);
      expect(_dirOf(tester, 'Yes.'), TextDirection.ltr);
      expect(_dirOf(tester, '0:00 – 0:21'), TextDirection.ltr, reason: 'chrome stays LTR');
      // The short Arabic line sits against the right edge of its column.
      final line = tester.getRect(find.byWidgetPredicate((w) => w is EditableText && w.controller.text == ar));
      final yes = tester.getRect(find.byWidgetPredicate((w) => w is EditableText && w.controller.text == 'Yes.'));
      expect(line.right, greaterThan(yes.right));
    });

    testWidgets('chat: per-line direction in answers and the question bubble', (tester) async {
      const q = 'ما هي بنود العمل؟';
      await _pump(
        tester,
        Column(children: [
          const UserBubble(text: q),
          AiAnswer(text: 'نعم، هناك بندان.\nAnd one in English.', sources: const [], onCite: (_) {}),
        ]),
      );
      expect(_dirOf(tester, q), TextDirection.rtl);
      expect(_dirOf(tester, 'نعم، هناك بندان.'), TextDirection.rtl);
      expect(_dirOf(tester, 'And one in English.'), TextDirection.ltr);
    });
  });

  group('#18 tabular figures on numbers only', () {
    test('tabularDigits splits numbers from words', () {
      const base = TextStyle(fontSize: 12);
      final span = HoloType.tabularDigits('Llama 4 Maverick · \$1,234.56 · 12:04 · Ramaswamy-Ven', base);
      final parts = [for (final c in span.children!.cast<TextSpan>()) (c.text, c.style?.fontFeatures?.isNotEmpty ?? false)];
      expect(parts.where((p) => p.$2).map((p) => p.$1), ['4', '1,234.56', '12:04']);
      expect(span.toPlainText(), 'Llama 4 Maverick · \$1,234.56 · 12:04 · Ramaswamy-Ven');
      expect(parts.firstWhere((p) => p.$1!.contains('Ramaswamy')).$2, isFalse, reason: 'the hyphen keeps its width');
    });

    testWidgets('the chat answer meta line uses it', (tester) async {
      await _pump(tester, AiAnswer(text: 'Hi', sources: const [], onCite: (_) {}, model: 'Llama 4 Maverick', costUsd: 0.0123));
      final meta = tester.widgetList<RichText>(find.byType(RichText)).map((r) => r.text).firstWhere((s) => s.toPlainText().contains('Llama'));
      var hyphenTabular = false;
      var digitsTabular = false;
      meta.visitChildren((s) {
        if (s is TextSpan && s.text != null) {
          final tab = s.style?.fontFeatures?.isNotEmpty ?? false;
          if (s.text!.contains('Llama')) hyphenTabular |= tab;
          if (RegExp(r'^\d').hasMatch(s.text!)) digitsTabular |= tab;
        }
        return true;
      });
      expect(hyphenTabular, isFalse);
      expect(digitsTabular, isTrue);
    });
  });

  group('#17 the mini-player never cuts off a time', () {
    testWidgets('10:24:37 at 320 dp 2.0x', (tester) async {
      await loadAppFonts();
      try {
        final h = await ScreenHarness.pump(tester,
            theme: HoloThemeId.light,
            route: HoloRoutes.transcript('r1', tab: RecordingTab.transcript),
            seedExtra: (db) => db.updateRecording(const RecordingsCompanion(id: Value('r1'), durationMs: Value(37477000))));
        tester.view.physicalSize = Size(320 * kDpr, kPhysical.height);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await h.settle(600);
        final text = find.descendant(of: find.byType(MiniPlayer), matching: find.text('0:00 / 10:24:37'));
        expect(text, findsOneWidget);
        final p = tester.renderObject<RenderParagraph>(find.descendant(of: text, matching: find.byType(RichText)));
        expect(p.didExceedMaxLines, isFalse, reason: 'no ellipsis');
        final box = tester.getRect(text);
        final bar = tester.getRect(find.byType(MiniPlayer));
        expect(box.right, lessThanOrEqualTo(bar.right));
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  });
}
