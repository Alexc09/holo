import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/voices/voice_limits.dart';
import 'package:holo/features/voices/widgets/voice_trimmer.dart';

import 'support/app_harness.dart';

void main() {
  group('TrimWindow', () {
    test('a short source starts whole; a long one starts with the first 20 s', () {
      final short = TrimWindow.initial(12400);
      expect((short.startMs, short.endMs), (0, 12400));
      expect(short.isWhole, isTrue);
      expect(short.help, 'Keep 2–30 s');

      final long = TrimWindow.initial(48000);
      expect((long.startMs, long.endMs), (0, TrimWindow.defaultMs));
      expect(long.isWhole, isFalse);

      // Exactly 30 s is not "over 30 s": all of it.
      expect(TrimWindow.initial(kVoiceMaxMs).endMs, kVoiceMaxMs);
    });

    test('under 2 s is too short (shown, not forced)', () {
      final w = TrimWindow.initial(10000).moveEnd(1900);
      expect(w.lengthMs, 1900);
      expect(w.tooShort, isTrue);
      expect(w.help, 'Too short · keep at least 2 s');
      expect(w.moveEnd(2000).tooShort, isFalse);
      // A source under 2 s can never be saved.
      expect(TrimWindow.initial(1500).tooShort, isTrue);
    });

    // QA 2026-11-21 V3: a 1.5 s file's header read "0:02" while the trimmer
    // called it too short.
    test('the source length rounds down, so under 2 s never reads 0:02', () {
      expect(trimSourceLength(1500), '0:01');
      expect(trimSourceLength(1999), '0:01');
      expect(trimSourceLength(2000), '0:02');
      expect(trimSourceLength(15600), '0:15');
      expect(trimSourceLength(90400), '1:30');
    });

    test('the handles never get closer than 0.5 s', () {
      final w = TrimWindow.initial(10000);
      expect(w.moveEnd(0).endMs, TrimWindow.minGapMs);
      final a = w.moveEnd(6000).moveStart(9000);
      expect((a.startMs, a.endMs), (5500, 6000));
    });

    test('the window can’t grow past 30 s', () {
      final w = TrimWindow.initial(90000); // 0–20 s
      final end = w.moveEnd(60000);
      expect((end.startMs, end.endMs), (0, kVoiceMaxMs));
      expect(end.atMax, isTrue);
      expect(end.help, '30 s at most for one person');

      final moved = TrimWindow(sourceMs: 90000, startMs: 40000, endMs: 60000);
      expect(moved.moveStart(0).startMs, 60000 - kVoiceMaxMs);
      expect(moved.moveStart(0).lengthMs, kVoiceMaxMs);
      expect(moved.moveEnd(90000).endMs, 40000 + kVoiceMaxMs);
    });

    test('a 30 s source at full length is not flagged as capped', () {
      final w = TrimWindow.initial(kVoiceMaxMs);
      expect(w.atMax, isFalse);
      expect(w.help, 'Keep 2–30 s');
    });

    test('drags clamp to the source and snap to 0.1 s; the end is always reachable', () {
      final w = TrimWindow.initial(8437);
      expect(w.moveStart(-500).startMs, 0);
      expect(w.moveEnd(99999).endMs, 8437);
      expect(w.moveStart(1234).startMs, 1200);
      expect(w.moveStart(1260).startMs, 1300);
      expect(w.moveEnd(8437).endMs, 8437);
    });

    test('the constructor normalises any window', () {
      final w = TrimWindow(sourceMs: 90000, startMs: 10000, endMs: 70000);
      expect((w.startMs, w.endMs), (10000, 10000 + kVoiceMaxMs));
      final tight = TrimWindow(sourceMs: 5000, startMs: 4900, endMs: 4950);
      expect(tight.lengthMs, TrimWindow.minGapMs);
      expect(tight.endMs, lessThanOrEqualTo(5000));
      final empty = TrimWindow(sourceMs: 0);
      expect((empty.startMs, empty.endMs, empty.tooShort), (0, 0, true));
    });

    test('a touch grabs the nearer handle (the end on a tie)', () {
      final w = TrimWindow(sourceMs: 20000, startMs: 4000, endMs: 10000);
      expect(w.nearest(1000), TrimHandle.start);
      expect(w.nearest(6900), TrimHandle.start);
      expect(w.nearest(7000), TrimHandle.end);
      expect(w.nearest(19000), TrimHandle.end);
    });

    test('readout', () {
      expect(trimSeconds(8400), '8.4 s');
      expect(trimSeconds(24000), '24.0 s');
    });
  });

  group('VoiceTrimmer', () {
    Future<List<TrimWindow>> pump(WidgetTester tester, TrimWindow start, {HoloThemeId theme = HoloThemeId.pastel}) async {
      final changes = <TrimWindow>[];
      var window = start;
      await tester.pumpWidget(testApp(
        theme: theme,
        StatefulBuilder(
          builder: (context, setState) => VoiceTrimmer(
            window: window,
            peaks: List.generate(64, (i) => (i % 7) / 7),
            onChanged: (w) => setState(() {
              window = w;
              changes.add(w);
            }),
          ),
        ),
      ));
      return changes;
    }

    testWidgets('dragging the start handle moves the start; the readout follows', (tester) async {
      final changes = await pump(tester, TrimWindow.initial(20000));
      expect(find.text('20.0 s'), findsOneWidget);
      final box = tester.getRect(find.byType(VoiceTrimmer));
      final waveLeft = box.left + VoiceTrimmer.margin;
      final waveW = box.width - 2 * VoiceTrimmer.margin;
      final y = box.top + 100; // inside the wave (readout ~60 dp above it)
      final g = await tester.startGesture(Offset(waveLeft + 2, y));
      await g.moveTo(Offset(waveLeft + waveW / 4, y));
      await g.up();
      await tester.pump();
      expect(changes, isNotEmpty);
      expect(changes.last.startMs, closeTo(5000, 200));
      expect(changes.last.endMs, 20000);
      expect(find.text(trimSeconds(changes.last.lengthMs)), findsOneWidget);
    });

    testWidgets('too short turns the help red-flag copy on', (tester) async {
      await pump(tester, TrimWindow(sourceMs: 20000, startMs: 0, endMs: 1500));
      expect(find.text('Too short · keep at least 2 s'), findsOneWidget);
    });

    testWidgets('a 1.5 s source ends at 0:01 under the waveform, not 0:02', (tester) async {
      await pump(tester, TrimWindow.initial(1500));
      expect(find.text('0:01'), findsOneWidget);
      expect(find.text('0:02'), findsNothing);
      expect(find.text('1.5 s'), findsOneWidget);
      expect(find.text('Too short · keep at least 2 s'), findsOneWidget);
    });

    testWidgets('each handle is a slider for TalkBack', (tester) async {
      final handle = tester.ensureSemantics();
      final changes = await pump(tester, TrimWindow.initial(20000));
      final start = find.bySemanticsLabel('Start');
      final end = find.bySemanticsLabel('End');
      expect(start, findsOneWidget);
      expect(end, findsOneWidget);
      expect(tester.getSemantics(end).value, '0:20, keeps 20.0 s');
      tester.semantics.performAction(find.semantics.byLabel('Start'), SemanticsAction.increase);
      await tester.pump();
      expect(changes.last.startMs, 100);
      handle.dispose();
    });

    testWidgets('paints in every theme', (tester) async {
      for (final t in HoloThemeId.values) {
        await pump(tester, TrimWindow.initial(48000), theme: t);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: t.name);
      }
    });
  });

  testWidgets('loading: flat bars, handles ignore touches', (tester) async {
    final changes = <TrimWindow>[];
    await tester.pumpWidget(testApp(
      VoiceTrimmer(window: TrimWindow.initial(20000), peaks: null, onChanged: changes.add),
    ));
    final box = tester.getRect(find.byType(VoiceTrimmer));
    await tester.tapAt(Offset(box.left + 40, box.top + 100));
    await tester.pump();
    expect(changes, isEmpty);
  });
}
