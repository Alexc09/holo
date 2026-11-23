// The "Transcribed again" line in a recording's chat (Transcribe again keeps
// the chat), its exact words, the Transcribe again confirm text and the Help
// tip. The line must fit at 2.0× text, 320 dp wide, right to left, in light
// and midnight.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/chat/widgets/chat_bubbles.dart';
import 'package:holo/features/tutorial/help_pages.dart';

void main() {
  test('the words: "Transcribed again · Nov 21", the year only in another year, no date while transcribing', () {
    final now = DateTime(2026, 11, 21, 15);
    expect(TranscribedAgainLine.label(DateTime(2026, 11, 21, 9), now: now), 'Transcribed again · Nov 21');
    expect(TranscribedAgainLine.label(DateTime(2025, 3, 4), now: now), 'Transcribed again · Mar 4, 2025');
    expect(TranscribedAgainLine.label(null, now: now), 'Transcribed again');
    expect(TranscribedAgainLine.note, 'Answers above used the old transcript. New questions won’t see them.');
  });

  for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
    for (final scale in [1.0, 2.0]) {
      for (final dir in TextDirection.values) {
        testWidgets('fits: ${theme.name} · $scale× · 320 dp · ${dir.name}', (tester) async {
          tester.view.devicePixelRatio = 2;
          tester.view.physicalSize = const Size(640, 1600);
          addTearDown(tester.view.reset);
          await tester.pumpWidget(MaterialApp(
            theme: AppTheme.fromMode(theme),
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                child: Directionality(
                  textDirection: dir,
                  child: Scaffold(
                    body: Padding(
                      // The chat panel's 20 dp sides.
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(children: [TranscribedAgainLine(date: DateTime(2026, 11, 21))]),
                    ),
                  ),
                ),
              ),
            ),
          ));
          expect(tester.takeException(), isNull);
          expect(find.text('Transcribed again · Nov 21'), findsOneWidget);
          expect(find.text(TranscribedAgainLine.note), findsOneWidget);
        });
      }
    }
  }

  test('Help › Chat has the Transcribe again tip', () {
    final chat = helpPages.firstWhere((p) => p.title == 'Chat');
    final tip = chat.tips.firstWhere((t) => t.title == 'Transcribe again');
    expect(tip.text,
        'Your chat stays. A line marks the answers that used the old transcript; new questions don’t see them and use only the new transcript. If you stop it or it doesn’t finish, your old transcript is kept.');
  });
}
