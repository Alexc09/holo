// QA 2026-12-14: a 22.8 s clip ended on "0:22" next to its length "0:23".
// The length is rounded everywhere (Home, the meta line, the player's end
// time); the position counts whole seconds and shows the length at the end.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/duration_formatter.dart';
import 'package:holo/features/transcription/widgets/audio_player_bar.dart';

void main() {
  test('the position counts whole seconds and ends on the length', () {
    const len = Duration(milliseconds: 22800);
    expect(DurationFormat.length(len), '0:23');
    expect(DurationFormat.playhead(Duration.zero, len), '0:00');
    expect(DurationFormat.playhead(const Duration(milliseconds: 14900), len), '0:14');
    expect(DurationFormat.playhead(len, len), '0:23');
    expect(DurationFormat.playhead(const Duration(milliseconds: 22600), len), '0:23', reason: 'a decoder stops short');
    expect(DurationFormat.playhead(const Duration(milliseconds: 3727000), const Duration(hours: 2)), '1:02:07');
  });

  testWidgets('the player card and the mini-player end on the same time as the length', (tester) async {
    tester.view.physicalSize = const Size(412 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    const len = Duration(milliseconds: 22800);
    final position = ValueNotifier(len);
    addTearDown(position.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.light),
      home: Scaffold(
        body: Column(children: [
          PlayerCardView(
            bars: const [.2, .5, .8],
            playing: false,
            position: position,
            duration: len,
            speed: 1,
            onToggle: () {},
            onSeek: (_) {},
            onSkip: (_) {},
            onSpeed: () {},
          ),
          MiniPlayerBar(playing: false, position: position, duration: len, onToggle: () {}, onExpand: () {}),
        ]),
      ),
    ));
    await tester.pump();
    expect(find.text('0:23'), findsNWidgets(2), reason: 'player card: position and length');
    expect(find.text('0:23 / 0:23'), findsOneWidget, reason: 'mini-player');
    expect(find.textContaining('0:22'), findsNothing);
  });
}
