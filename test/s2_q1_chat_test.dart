// Q1 end-to-end chat bugs (S2): markdown in answers (#6), the "Stopped"
// reply (#7), and the empty chat's suggestions above the composer (#10).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/router/holo_routes.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/chat/widgets/answer_markdown.dart';
import 'package:vesper/features/chat/widgets/chat_bubbles.dart';
import 'package:vesper/features/chat/widgets/chat_composer.dart';
import 'package:vesper/features/chat/widgets/citation_layout.dart';

import 'screens/harness.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child)),
      ),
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

const _cite = CitedLine(
  number: 1,
  segmentId: 11,
  orderIndex: 3,
  startMs: 74000,
  speakerId: 'a',
  speaker: 'Samantha',
  text: 'We keep a backup supplier on standby',
);

void main() {
  group('#6 answers render markdown', () {
    test('line kinds', () {
      expect(MdLine.parse('## Next steps').kind, MdKind.heading);
      expect(MdLine.parse('## Next steps').text, 'Next steps');
      expect(MdLine.parse('- one').kind, MdKind.bullet);
      expect(MdLine.parse('* one').kind, MdKind.bullet);
      expect(MdLine.parse('**Samantha (A):** hi').kind, MdKind.paragraph, reason: 'bold, not a bullet');
      expect(MdLine.parse('2. two').marker, '2.');
      expect(MdLine.parse('  - nested').level, 1);
      expect(MdLine.parse('---').kind, MdKind.rule);
      expect(MdLine.parse('   ').kind, MdKind.blank);
    });

    test('inline spans keep snake_case and unclosed markers as typed', () {
      const base = TextStyle(fontSize: 16);
      String plain(String s) => inlineMarkdown(s, base).map((e) => (e as TextSpan).text).join();
      expect(plain('**bold** and *it* and `code`'), 'bold and it and code');
      expect(plain('call send_email_now today'), 'call send_email_now today');
      expect(plain('streaming **half'), 'streaming **half');
      expect(plain('2 * 3 * 4'), '2 * 3 * 4');
    });

    testWidgets('no asterisks or hashes on screen; bold, lists and markers work', (tester) async {
      CitedLine? opened;
      await _pump(
        tester,
        AiAnswer(
          text: '## Decisions\n**Samantha (A):** we keep a *backup supplier* on standby.\n\n- Launch stays on March 14\n1. Price is \$149',
          sources: const [_cite],
          onCite: (c) => opened = c,
          model: 'Claude Haiku 5.5',
        ),
      );
      final text = _painted(tester);
      expect(text, isNot(contains('**')));
      expect(text, isNot(contains('## ')));
      expect(text, contains('Decisions'));
      expect(text, contains('•'));
      expect(_styleOf(tester, 'Samantha (A):')?.fontWeight, FontWeight.w700);
      expect(_styleOf(tester, 'backup supplier')?.fontStyle, FontStyle.italic);
      // The marker still follows the line it supports, and opens the source.
      final marker = find.bySemanticsLabel(RegExp(r'^Source 1: 1:14'));
      expect(marker, findsWidgets);
      await tester.tap(marker.first);
      expect(opened, _cite);
    });

    testWidgets('a streaming answer renders the same way, caret included', (tester) async {
      await _pump(tester, AiAnswer(text: '**Samantha:** we', sources: const [], onCite: (_) {}, streaming: true));
      expect(_painted(tester), isNot(contains('**')));
      expect(_styleOf(tester, 'Samantha:')?.fontWeight, FontWeight.w700);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('#7 an answer stopped before its first word reads "Stopped"', (tester) async {
    await _pump(tester, AiAnswer(text: '', sources: const [], onCite: (_) {}, model: 'GPT-6 Luna', stopped: true));
    expect(find.text('Stopped'), findsOneWidget);
    expect(find.text('GPT-6 Luna'), findsOneWidget, reason: 'the meta line drops its own "stopped"');
  });

  // #10: the suggestions sat under the composer on an empty chat.
  for (final viaTab in [false, true]) {
    testWidgets('#10 the empty chat shows every suggestion above the composer (via the tab: $viaTab)', (tester) async {
      await loadAppFonts();
      try {
        final h = await ScreenHarness.pump(
          tester,
          theme: HoloThemeId.light,
          reducedMotion: false,
          route: HoloRoutes.transcript('r-emptychat', tab: viaTab ? RecordingTab.summary : RecordingTab.chat),
        );
        await h.settle(800);
        if (viaTab) await h.tapText('Chat', settleMs: 1200);
        final composerTop = tester.getRect(find.byType(ChatComposer)).top;
        final chips = find.bySemanticsLabel(RegExp(r'^Ask: '));
        expect(chips, findsNWidgets(4));
        for (final e in chips.evaluate()) {
          final r = tester.getRect(find.byWidget(e.widget).first);
          expect(r.bottom, lessThanOrEqualTo(composerTop), reason: 'a suggestion is under the composer: $r');
        }
      } finally {
        await ScreenHarness.finish(tester);
      }
    });
  }
}
