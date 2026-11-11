// Settings › Prompts: press and hold a placeholder chip for an example of
// what the AI gets in its place. The examples come from the real formatters.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/utils/transcript_context.dart';
import 'package:holo/core/widgets/prompt_editor.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/transcription/services/placeholder_examples.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/services/tag_service.dart';

import 'c3_helpers.dart';

class _FakeChat extends ChatService {
  String? prompt;
  String? context;

  @override
  Future<ChatReply> sendMessage(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    String? summary,
    bool citations = false,
  }) async {
    prompt = message;
    context = transcriptContext;
    return (text: '[]', inputTokens: 1, outputTokens: 1, billedModel: model);
  }
}

TranscriptSegment _seg(int i, String id, String label, String text) => TranscriptSegment(
      id: i,
      transcriptId: 't',
      speakerId: id,
      speakerLabel: label,
      startMs: i * 1000,
      endMs: i * 1000 + 900,
      segmentText: text,
      orderIndex: i,
    );

PlaceholderExample _ex(String name, {bool tagging = false}) => PlaceholderExamples.of(name, tagging: tagging)!;

void main() {
  final segs = PlaceholderExamples.sampleSegments;

  group('examples are what the AI receives', () {
    test('exact example text', () {
      expect(
        _ex('transcript').example,
        "Hannah: Morning! Let's start with the beta numbers.\n"
        'Marcus: Sign-ups are up 18% since the new onboarding went live.\n'
        'Hannah: Great. Can we ship the export fix by Friday?\n'
        "Marcus: Yes, I'll have it ready for review on Thursday.",
      );
      expect(_ex('speakers').example, 'Hannah, Marcus');
      expect(
        _ex('transcript', tagging: true).example,
        'Hannah and Marcus reviewed the beta: sign-ups are up 18% since the new onboarding.\n'
        '\n'
        'Action items\n'
        '• Marcus: Have the export fix ready for review on Thursday.',
      );
      expect(_ex('allowed_tags', tagging: true).example, 'meeting, product, planning');
      expect(PlaceholderExamples.of('nope', tagging: false), isNull);
    });

    test('summary {transcript} and {speakers} match SummaryPromptBuilder.build on the sample', () {
      // As BackgroundSummaryManager prepares them.
      final msg = SummaryPromptBuilder.build(
        template: 'S<{{speakers}}> T<{{transcript}}>',
        transcript: TranscriptContext.speakerLabeledText(segs)!,
        speakers: TranscriptContext.speakers(segs),
      );
      expect(msg, startsWith('S<${_ex('speakers').example}> T<${_ex('transcript').example}>'));
    });

    test('tagging {transcript} and {allowed_tags} match TagService.generateTags on the sample', () async {
      final chat = _FakeChat();
      await TagService(chatService: chat).generateTags(
        AppDatabase.fullTextOf(segs),
        model: 'm',
        allowedTags: PlaceholderExamples.sampleTags,
        customPrompt: 'A<{{allowed_tags}}> T<{{transcript}}>',
        summary: PlaceholderExamples.sampleSummary.toPlainText(),
      );
      expect(chat.prompt, 'A<${_ex('allowed_tags', tagging: true).example}> T<${_ex('transcript', tagging: true).example}>');
      expect(chat.context, '');
    });
  });

  group('extracted helpers leave the services unchanged', () {
    test('SummaryPromptBuilder.build: speaker line, "unknown", appended transcript', () {
      expect(
        SummaryPromptBuilder.build(template: 'Hi {{speakers}}\n{{transcript}}', transcript: 'X', speakers: const ['Ann', 'Bo']),
        'Hi Ann, Bo\nX\n\n${SummaryPromptBuilder.outputContract}',
      );
      expect(
        SummaryPromptBuilder.build(template: 'Hi', transcript: 'X', speakers: const []),
        'Hi\n\nSpeakers: unknown\n\nTranscript:\nX\n\n${SummaryPromptBuilder.outputContract}',
      );
      expect(SummaryPromptBuilder.speakerLine(const []), 'unknown');
      expect(SummaryPromptBuilder.speakerLine(const ['Speaker A', 'Bo']), 'Speaker A, Bo');
    });

    test('TagService: no summary sends the whole transcript; both tag tokens', () async {
      final long = 'a' * 2500;
      final chat = _FakeChat();
      await TagService(chatService: chat).generateTags(
        long,
        model: 'm',
        allowedTags: const ['x', 'y'],
        customPrompt: '{{tags}}|{{allowed_tags}}|{{transcript}}',
      );
      expect(chat.prompt, 'x, y|x, y|$long');
    });

    test('AppDatabase.fullTextOf joins lines with spaces', () {
      expect(AppDatabase.fullTextOf([_seg(0, 'A', 'A', 'one'), _seg(1, 'B', 'B', 'two')]), 'one two');
      expect(AppDatabase.fullTextOf(const []), '');
    });
  });

  group('hold a chip', () {
    TextField field(WidgetTester t) => t.widget<TextField>(find.byType(TextField));

    Future<void> pumpEditor(WidgetTester tester, {List<String> placeholders = PromptPlaceholders.summary}) async {
      await tester.pumpWidget(c3App(PromptEditor(value: 'Summarise.', onSaved: (_) {}, placeholders: placeholders)));
      await tester.pump();
    }

    testWidgets('hold shows the example, release hides it, nothing is inserted', (tester) async {
      await pumpEditor(tester);
      final g = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('prompt-chip-speakers'))));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PlaceholderExampleBubble), findsNothing);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Hannah, Marcus'), findsOneWidget);
      expect(find.text('{speakers}'), findsNWidgets(2)); // chip + bubble title
      expect(find.text(_ex('speakers').description), findsOneWidget);
      await g.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(PlaceholderExampleBubble), findsNothing);
      expect(field(tester).controller!.text, 'Summarise.');
    });

    testWidgets('a tap still inserts the placeholder', (tester) async {
      await pumpEditor(tester);
      await tester.tap(find.byKey(const ValueKey('prompt-chip-transcript')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(field(tester).controller!.text, contains('{transcript}'));
      expect(find.byType(PlaceholderExampleBubble), findsNothing);
    });

    testWidgets('a drag across the chips does not show it', (tester) async {
      await pumpEditor(tester);
      final g = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('prompt-chip-transcript'))));
      await g.moveBy(const Offset(-30, 0));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(PlaceholderExampleBubble), findsNothing);
      await g.up();
    });

    testWidgets('the tagging prompt shows its own {transcript}', (tester) async {
      await pumpEditor(tester, placeholders: PromptPlaceholders.tagging);
      final g = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('prompt-chip-transcript'))));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text(_ex('transcript', tagging: true).description), findsOneWidget);
      await g.up();
      await tester.pumpAndSettle();
    });

    for (final at in [Alignment.topCenter, Alignment.bottomCenter]) {
      testWidgets('fits at 320 dp and 2.0x text (editor at $at)', (tester) async {
        tester.view.physicalSize = const Size(320 * 3, 640 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(c3App(Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
            child: Align(alignment: at, child: PromptEditor(value: 'Summarise.', onSaved: (_) {})),
          ),
        )));
        await tester.pump();
        final g = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('prompt-chip-transcript'))));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
        final r = tester.getRect(find.byType(PlaceholderExampleBubble));
        expect(r.left, greaterThanOrEqualTo(0));
        expect(r.right, lessThanOrEqualTo(320));
        expect(r.top, greaterThanOrEqualTo(0));
        expect(r.bottom, lessThanOrEqualTo(640));
        await g.up();
        await tester.pumpAndSettle();
      });
    }
  });
}
