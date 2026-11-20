// Voice profiles Import / Export (P1a): the Select all tri-state, the live
// "2 people · 54 s of voice · about 218 KB" line, and the 30 s bar layout.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/voices/widgets/voice_bar.dart';
import 'package:holo/features/voices/widgets/voice_io_trays.dart';

void main() {
  group('Select all', () {
    test('state is all / some / none', () {
      expect(selectAllState(4, 4), SelectAllState.all);
      expect(selectAllState(4, 2), SelectAllState.some);
      expect(selectAllState(4, 0), SelectAllState.none);
      expect(selectAllState(0, 0), SelectAllState.none);
    });

    test('Select all ticks everyone from none or some, unticks from all', () {
      final ids = ['a', 'b', 'c'];
      final picked = <String>{'a'};
      togglePick(picked, ids, null);
      expect(picked, {'a', 'b', 'c'});
      togglePick(picked, ids, null);
      expect(picked, isEmpty);
      togglePick(picked, ids, null);
      expect(picked, {'a', 'b', 'c'});
    });

    test('one row toggles only that person', () {
      final picked = <String>{'a', 'b'};
      togglePick(picked, ['a', 'b'], 'a');
      expect(picked, {'b'});
      togglePick(picked, ['a', 'b'], 'a');
      expect(picked, {'a', 'b'});
    });
  });

  group('live line', () {
    test('export: people, seconds of voice, size', () {
      expect(
        voicePickSummary(people: 2, totalMs: 54000, bytes: 218000),
        '2 people · 54 s of voice · about 218 KB',
      );
    });

    test('import has no size; nobody picked asks for one', () {
      expect(voicePickSummary(people: 1, totalMs: 8400), '1 person · 8.4 s of voice');
      expect(voicePickSummary(people: 0, totalMs: 0, bytes: 0), 'Pick at least one person');
    });

    test('sizes', () {
      expect(voiceSizeLabel(0), '1 KB');
      expect(voiceSizeLabel(218400), '218 KB');
      expect(voiceSizeLabel(1400000), '1.4 MB');
    });

    test('button label', () {
      expect(voicePickButton('Export', 2), 'Export 2 people');
      expect(voicePickButton('Import', 1), 'Import 1 person');
      expect(voicePickButton('Export', 0), 'Export');
    });
  });

  group('30 s bar', () {
    test('seconds and use', () {
      expect(voiceSec(24000), '24 s');
      expect(voiceSec(8440), '8.4 s');
      expect(voiceUse(3, 24000), '3 clips · 24 s of 30 s');
      expect(voiceUse(3, 30000), '3 clips · Full');
    });

    test('segments with a 1 s gap each; the pauses sit on top of 30 s', () {
      // 9 + 7 + 8 = 24 s of voice + 2 gaps = 26 s, on a 30 s bar.
      final l = VoiceBarLayout([9000, 7000, 8000]);
      expect(l.segments[0].start, 0);
      expect(l.segments[0].end, closeTo(9 / 30, 1e-9));
      expect(l.segments[1].start, closeTo(10 / 30, 1e-9));
      expect(l.segments[2].end, closeTo(26 / 30, 1e-9));
      // Full (30 s of voice in 3 clips): the bar spans 32 s.
      final full = VoiceBarLayout([12000, 9000, 9000]);
      expect(full.segments.last.end, 1);
      expect(full.segments[1].start, closeTo(13 / 32, 1e-9));
    });
  });

  testWidgets('checklist: Select all reads "2 of 3", then ticks everyone', (tester) async {
    final picked = <String>{'a', 'b'};
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.light),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => VoiceChecklist(
            items: const [
              VoiceCheckItem(id: 'a', name: 'Sarah', colorIndex: 2, help: '3 clips · 24 s of 30 s'),
              VoiceCheckItem(id: 'b', name: 'Mike', colorIndex: 3, help: '1 clip · 12 s of 30 s'),
              VoiceCheckItem(id: 'c', name: 'Emily', colorIndex: 4, help: '3 clips · Full'),
            ],
            picked: picked,
            onToggle: (id) => setState(() => togglePick(picked, ['a', 'b', 'c'], id)),
          ),
        ),
      ),
    ));
    expect(find.text('2 of 3'), findsOneWidget);
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('3 of 3'), findsOneWidget);
    expect(picked, {'a', 'b', 'c'});
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('0 of 3'), findsOneWidget);
    await tester.tap(find.text('Mike'));
    await tester.pumpAndSettle();
    expect(picked, {'b'});
  });
}
