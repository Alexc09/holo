// D1 · voice profiles on the recording page: "Save as voice clip" takes one
// speaker's lines only; a rename or merge drops that speaker's voice-profile
// match (or "sounded alike" note) and Undo puts it back; the page shows the
// voice mark, the matched note and the look-alike note, and a rename clears
// them.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/transcription/services/speaker_match_service.dart';
import 'package:holo/features/transcription/widgets/transcript_tab.dart';
import 'package:holo/features/voices/models/voice_matches.dart';

import 'screens/harness.dart';
import 'support/app_harness.dart';
import 'support/seed.dart';

const _rid = 'r-voice';
const _tid = 't-voice';

/// Sarah (matched, id A), Speaker B (Sarah and Mike sounded alike; Sarah is
/// already A, so the note names only Mike, QA2 B9), Sarah.
const _rows = <(String, String, int, int, String)>[
  ('A', 'Sarah', 0, 4000, 'Hi all.'),
  ('B', 'B', 4500, 8000, 'Morning.'),
  ('A', 'Sarah', 8500, 12000, 'So about the launch.'),
];

const _matches = VoiceMatches(
  matched: {'A': VoiceMatch(profileId: 'p-sarah', name: 'Sarah')},
  lookAlike: {
    'B': ['Sarah', 'Mike'],
  },
);

Future<void> _seed(AppDatabase db) async {
  await seedRecording(db, _rid, title: 'Launch chat', audioPath: '/nowhere/r-voice.m4a', durationMs: 12000);
  await db.insertTranscript(TranscriptsCompanion.insert(
    id: _tid,
    recordingId: _rid,
    fullText: _rows.map((r) => r.$5).join(' '),
    voiceMatches: Value(_matches.encode()),
  ));
  await db.insertSegments([
    for (final (i, (id, label, start, end, text)) in _rows.indexed)
      TranscriptSegmentsCompanion.insert(
        transcriptId: _tid,
        speakerId: id,
        speakerLabel: label,
        startMs: start,
        endMs: end,
        segmentText: text,
        orderIndex: i,
      ),
  ]);
}

Future<VoiceMatches> _stored(AppDatabase db) async =>
    VoiceMatches.decode((await db.getTranscriptForRecording(_rid))!.voiceMatches);

TranscriptSegment _seg(int id, String speaker) => TranscriptSegment(
      id: id,
      transcriptId: _tid,
      speakerId: speaker,
      speakerLabel: speaker,
      startMs: id * 1000,
      endMs: id * 1000 + 900,
      segmentText: 'line $id',
      orderIndex: id,
    );

void main() {

  group('Save as voice clip · one speaker', () {
    final segs = [_seg(1, 'A'), _seg(2, 'B'), _seg(3, 'A'), _seg(4, 'C')];

    test('every picked line is one speaker’s → that speaker', () {
      expect(voiceClipSpeaker(segs, {1}), 'A');
      expect(voiceClipSpeaker(segs, {1, 3}), 'A');
      expect(voiceClipSpeaker(segs, {2}), 'B');
    });

    test('two speakers, nothing picked, or only unknown ids → null', () {
      expect(voiceClipSpeaker(segs, {1, 2}), isNull);
      expect(voiceClipSpeaker(segs, {1, 3, 4}), isNull);
      expect(voiceClipSpeaker(segs, {}), isNull);
      expect(voiceClipSpeaker(segs, {99}), isNull);
    });

    test('look-alike names read as a list', () {
      expect(lookAlikeWho(['Sarah', 'Mike']), 'Sarah and Mike');
      expect(lookAlikeWho(['Sarah', 'Mike', 'Emily']), 'Sarah, Mike and Emily');
      expect(lookAlikeWho(['Sarah']), 'Two people you picked');
    });

    // QA2 B9: "Laura, Rachel and Ryan sounded alike" while Ryan was the
    // other speaker's name on the same page.
    test('the note leaves out people already named on another speaker', () {
      const names = ['Laura', 'Rachel', 'Ryan'];
      expect(lookAlikeNote(names, ['Speaker B']), 'Laura, Rachel and Ryan sounded alike, so one speaker isn’t named');
      expect(lookAlikeNote(names, ['Ryan']), 'Laura and Rachel sounded alike, so one speaker isn’t named');
      expect(lookAlikeNote(names, ['ryan ', 'Laura']), 'One speaker sounded like Rachel, but holo isn’t sure');
      expect(lookAlikeNote(names, ['Ryan', 'Laura'], speaker: 'Speaker A'), 'Speaker A sounded like Rachel, but holo isn’t sure');
      expect(lookAlikeNote(names, ['Ryan', 'Laura', 'Rachel']), isNull, reason: 'nobody left: no note');
    });
  });

  group('a rename or merge drops the match', () {
    late AppDatabase db;
    setUp(() async {
      db = memoryDb();
      await _seed(db);
    });
    tearDown(() => db.close());

    test('dropVoiceMatch: the matched speaker loses its entry; Undo restores it', () async {
      final undo = await SpeakerMatchService(db, _tid).dropVoiceMatch('A');
      expect(undo, isNotNull);
      final after = await _stored(db);
      expect(after.isMatched('A'), isFalse);
      expect(after.lookAlike, {
        'B': ['Sarah', 'Mike'],
      }, reason: 'the other speakers keep theirs');
      await undo!();
      expect((await _stored(db)).encode(), _matches.encode());
    });

    test('the look-alike speaker loses its note; the last entry gone empties the column', () async {
      final service = SpeakerMatchService(db, _tid);
      await service.dropVoiceMatch('B');
      expect((await _stored(db)).lookAlike, isEmpty);
      await service.dropVoiceMatch('A');
      expect((await db.getTranscriptForRecording(_rid))!.voiceMatches, isNull);
    });

    test('a speaker with nothing to drop: no Undo, column untouched', () async {
      expect(await SpeakerMatchService(db, _tid).dropVoiceMatch('C'), isNull);
      expect((await _stored(db)).encode(), _matches.encode());
    });

    test('mergeInto drops the merged-away speaker’s entry; Undo restores it with the lines', () async {
      final undo = await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'A');
      expect((await _stored(db)).lookAlike, isEmpty);
      expect((await _stored(db)).isMatched('A'), isTrue, reason: 'the kept speaker keeps its match');
      await undo();
      expect((await _stored(db)).encode(), _matches.encode());
      expect([for (final s in await db.getSegments(_tid)) s.speakerId], ['A', 'B', 'A']);
    });
  });

  group('the page', () {
    Future<void> page(WidgetTester tester, Future<void> Function(ScreenHarness h) body) async {
      try {
        await loadAppFonts();
        final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: _seed);
        h.router.push(HoloRoutes.transcript(_rid, tab: RecordingTab.transcript));
        await h.settle(1200);
        await body(h);
      } finally {
        await ScreenHarness.finish(tester);
      }
    }

    const matchedNote = 'Matched from voice profiles · wrong? Rename or merge';
    final lookAlike = find.textContaining('One speaker sounded like Mike, but holo isn’t sure · Rename it', findRichText: true);

    testWidgets('matched chip, matched note and look-alike note show', (tester) async {
      await page(tester, (h) async {
        expect(find.bySemanticsLabel(RegExp('^Speaker Sarah, matched from Sarah’s voice profile\\. Tap to rename')), findsOneWidget);
        expect(find.text(matchedNote), findsOneWidget);
        expect(lookAlike, findsOneWidget);
        expect(find.textContaining('Sarah and Mike', findRichText: true), findsNothing, reason: 'Sarah is already Speaker A');
        expect(find.bySemanticsLabel('Speaker B sounded like Mike, but holo isn’t sure. Rename Speaker B'), findsOneWidget);
      });
    });

    testWidgets('renaming the matched speaker drops its mark and note; Undo brings them back', (tester) async {
      await page(tester, (h) async {
        await h.tap(find.bySemanticsLabel(RegExp('^Speaker Sarah, matched from')).first);
        await tester.enterText(find.byType(TextField).last, 'Sara');
        await h.settle(200);
        await h.tapText('Rename', settleMs: 900);
        expect(find.text(matchedNote), findsNothing);
        expect(find.bySemanticsLabel(RegExp(r'^Speaker Sara\. Tap to rename')), findsOneWidget);
        expect((await tester.runAsync(() => _stored(h.db)))!.isMatched('A'), isFalse);

        final toast = h.container.read(glassToastsProvider).toasts.firstWhere((t) => t.message == '“Sarah” is now “Sara”');
        h.container.read(glassToastsProvider).runUndo(toast.id);
        await h.settle(900);
        expect((await tester.runAsync(() => _stored(h.db)))!.isMatched('A'), isTrue);
        expect(find.text(matchedNote), findsOneWidget);
      });
    });

    // Emulator QA 2026-12-14: the typed name was lost on "Save voice to a profile".
    testWidgets('Save voice to a profile carries the typed name into the flow', (tester) async {
      await page(tester, (h) async {
        await h.tap(lookAlike);
        await tester.enterText(find.byType(TextField).last, 'Emily');
        await h.settle(200);
        await h.tapText('Save voice to a profile', settleMs: 900);
        expect(find.text('Emily’s passages'), findsOneWidget);
        expect(find.text('Speaker B’s passages'), findsNothing);
      });
    });

    testWidgets('Save voice to a profile with the field untouched keeps “Speaker B’s passages”', (tester) async {
      await page(tester, (h) async {
        await h.tap(lookAlike);
        await h.tapText('Save voice to a profile', settleMs: 900);
        expect(find.text('Speaker B’s passages'), findsOneWidget);
      });
    });

    testWidgets('“Rename it” opens the look-alike speaker’s rename; renaming clears the note', (tester) async {
      await page(tester, (h) async {
        await h.tap(lookAlike);
        expect(find.text('Rename speaker'), findsOneWidget);
        expect(find.text('Save voice to a profile'), findsOneWidget);
        await tester.enterText(find.byType(TextField).last, 'Mike');
        await h.settle(200);
        await h.tapText('Rename', settleMs: 900);
        expect(lookAlike, findsNothing);
        expect((await tester.runAsync(() => _stored(h.db)))!.lookAlike, isEmpty);
      });
    });
  });
}
