// Screen-reader labels that join a user's or a model's text to a hint: one
// full stop between them, never "nothing.. Open in the transcript".
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/utils/sentence_end.dart';
import 'package:holo/features/chat/widgets/chat_bubbles.dart';
import 'package:holo/features/chat/widgets/citation_layout.dart';

import 'support/app_harness.dart';

void main() {
  test('asSentence adds a full stop only when the text has no end of its own', () {
    for (final (text, want) in [
      ('We decided nothing', 'We decided nothing.'),
      ('We decided nothing.', 'We decided nothing.'),
      ('Really?', 'Really?'),
      ('Stop!', 'Stop!'),
      ('And then…', 'And then…'),
      ('他同意了。', '他同意了。'),
      ('真的吗？', '真的吗？'),
      ('太好了！', '太好了！'),
      ('“Really?”', '“Really?”'),
      ('He said "no."', 'He said "no."'),
      ('「はい。」', '「はい。」'),
      ('“no”', '“no”.'),
      ('Trailing space. ', 'Trailing space.'),
      ('', ''),
    ]) {
      expect(asSentence(text), want, reason: text);
    }
  });

  testWidgets('a source card reads one full stop before "Open in the transcript"', (tester) async {
    final handle = tester.ensureSemantics();
    for (final (text, want) in [
      ('We decided nothing.', 'Source 1: 3:59, Ben: We decided nothing. Open in the transcript'),
      ('We decided nothing', 'Source 1: 3:59, Ben: We decided nothing. Open in the transcript'),
      ('Did we decide?', 'Source 1: 3:59, Ben: Did we decide? Open in the transcript'),
    ]) {
      await tester.pumpWidget(testApp(SourcesList(
        onCite: (_) {},
        sources: [
          CitedLine(number: 1, segmentId: 1, orderIndex: 0, startMs: 239000, speakerId: 'a', speaker: 'Ben', text: text),
        ],
      )));
      expect(find.bySemanticsLabel(want), findsOneWidget, reason: text);
    }
    handle.dispose();
  });
}
