// D23 · renaming a speaker to a name another speaker already has offers to
// merge them ("Same person?"); Merge folds the speaker in, joins the lines
// that now run on in one voice, persists, and Undo puts it all back.
// D24 · long-pressing a speaker's name plays ~5 s of their voice on the
// page's player, then puts the playhead back.
import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/router/holo_routes.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/utils/transcript_context.dart';
import 'package:vesper/core/widgets/confirm_dialog.dart';
import 'package:vesper/core/widgets/glass_toasts.dart';
import 'package:vesper/features/transcription/providers/transcription_provider.dart';
import 'package:vesper/features/transcription/services/background_transcription_manager.dart';
import 'package:vesper/features/transcription/services/export_service.dart';
import 'package:vesper/features/transcription/services/speaker_linker.dart';
import 'package:vesper/features/transcription/services/speaker_match_service.dart';
import 'package:vesper/features/transcription/services/voice_preview.dart';
import 'package:vesper/features/transcription/widgets/recording_player.dart';
import 'package:vesper/features/transcription/widgets/editable_segment_tile.dart';
import 'package:vesper/features/transcription/widgets/recording_trays.dart' show SpeakerAvatar, VoicePlayingDot;
import 'package:vesper/features/transcription/widgets/transcript_tab.dart';

import 'screens/harness.dart';

const _rid = 'r-merge';
const _tid = 't-merge';

/// Ann, Ben, then "B" (really Ben again), Ben, Ann. B's line sits between
/// two of Ben's with short gaps, so after a merge the three join into one.
const _rows = <(String, String, int, int, String)>[
  ('A', 'Ann', 0, 4000, 'Hi all.'),
  ('C', 'Ben', 4000, 8000, 'Morning.'),
  ('B', 'B', 8500, 12000, 'So about the launch,'),
  ('C', 'Ben', 12500, 16000, 'we ship Friday.'),
  ('A', 'Ann', 16000, 20000, 'Great.'),
];

Future<void> _seed(AppDatabase db, {String audio = '/nowhere/r-merge.m4a', String? links}) async {
  await db.insertRecording(RecordingsCompanion.insert(
    id: _rid,
    title: 'Launch chat',
    audioFilePath: audio,
    durationMs: const Value(20000),
  ));
  await db.insertTranscript(TranscriptsCompanion.insert(
    id: _tid,
    recordingId: _rid,
    fullText: _rows.map((r) => r.$5).join(' '),
    speakerLinks: Value(links),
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

Future<List<TranscriptSegment>> _segs(AppDatabase db) => db.getSegments(_tid);
List<String> _ids(List<TranscriptSegment> s) => [for (final x in s) x.speakerId];
List<String> _labels(List<TranscriptSegment> s) => [for (final x in s) x.speakerLabel];

// ------------------------------------------------------------------ page

Future<ScreenHarness> _openPage(WidgetTester tester) async {
  await loadAppFonts();
  final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light, seedExtra: _seed);
  h.router.push(HoloRoutes.transcript(_rid, tab: RecordingTab.transcript));
  await h.settle(1200);
  return h;
}

/// Taps the legend chip [label] and renames that speaker to [name].
Future<void> _renameVia(ScreenHarness h, WidgetTester tester, String chipLabel, String name) async {
  await h.tap(find.bySemanticsLabel(RegExp('^$chipLabel\\. Tap to rename')).first);
  await tester.enterText(find.byType(TextField).last, name);
  await h.settle(200);
  await h.tapText('Rename', settleMs: 900);
}

List<HoloToast> _toasts(ScreenHarness h) => h.container.read(glassToastsProvider).toasts;

Future<void> _page(WidgetTester tester, Future<void> Function(ScreenHarness h) body) async {
  try {
    await body(await _openPage(tester));
  } finally {
    await ScreenHarness.finish(tester);
  }
}

// ---------------------------------------------------------------- preview

/// Records what the preview asks of the player; position moves only on seek.
class _FakePlayer implements PreviewPlayer {
  _FakePlayer({Duration at = Duration.zero, this.neverEndingPlay = false}) : position = ValueNotifier(at);

  /// As just_audio: a seek that starts playback never completes.
  final bool neverEndingPlay;
  @override
  final ValueNotifier<Duration> position;
  @override
  bool playing = false;
  @override
  double speed = 1;
  final calls = <String>[];

  @override
  Future<void> seekTo(Duration target, {bool play = false}) async {
    position.value = target;
    if (play) playing = true;
    calls.add('seek ${target.inMilliseconds}${play ? ' play' : ''}');
    if (play && neverEndingPlay) await Completer<void>().future;
  }

  @override
  Future<void> pause() async {
    playing = false;
    calls.add('pause');
  }
}

TranscriptSegment _seg(int id, String speaker, int start, int end) => TranscriptSegment(
      id: id,
      transcriptId: _tid,
      speakerId: speaker,
      speakerLabel: speaker == 'C' ? 'Ben' : speaker,
      startMs: start,
      endMs: end,
      segmentText: 'line $id',
      orderIndex: id,
    );

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  group('D23 · merge on a duplicate name (page)', () {
    testWidgets('renaming B to an existing name asks; Merge joins the turns, persists; Undo restores', (tester) async {
      await _page(tester, (h) async {
        await _renameVia(h, tester, 'Speaker B', 'Ben');
        expect(find.byType(ConfirmDialog), findsOneWidget);
        expect(find.text('Same person?'), findsOneWidget);
        expect(
          find.text('“Ben” is already a speaker here. Merge Speaker B into Ben so the transcript shows one person?'),
          findsOneWidget,
        );
        expect(find.text('Keep separate'), findsOneWidget);
        await h.tapText('Merge', settleMs: 900);

        // DB round-trip: B is gone, Ben's three lines are one turn.
        final after = await tester.runAsync(() => _segs(h.db));
        expect(_ids(after!), ['A', 'C', 'A']);
        expect(_labels(after), ['Ann', 'Ben', 'Ann']);
        expect(after[1].segmentText, 'Morning. So about the launch, we ship Friday.');
        expect((after[1].startMs, after[1].endMs), (4000, 16000));
        expect([for (final s in after) s.orderIndex], [0, 1, 2]);
        expect(_toasts(h).map((t) => t.message), contains('Speaker B merged into Ben'));
        // The page shows one Ben: two speaker chips, three lines.
        expect(find.bySemanticsLabel(RegExp(r'^Speaker B\.')), findsNothing);
        expect(find.bySemanticsLabel(RegExp(r'^Speaker Ben\. Tap to rename')), findsOneWidget);

        // Undo puts every line back as it was.
        final undo = _toasts(h).firstWhere((t) => t.message == 'Speaker B merged into Ben');
        h.container.read(glassToastsProvider).runUndo(undo.id);
        await h.settle(900);
        final back = await tester.runAsync(() => _segs(h.db));
        expect(_ids(back!), ['A', 'C', 'B', 'C', 'A']);
        expect(_labels(back), ['Ann', 'Ben', 'B', 'Ben', 'Ann']);
        expect([for (final s in back) s.segmentText], [for (final r in _rows) r.$5]);
        expect(find.bySemanticsLabel(RegExp(r'^Speaker B\. Tap to rename')), findsOneWidget);
      });
    });

    testWidgets('Keep separate renames and leaves both speakers', (tester) async {
      await _page(tester, (h) async {
        await _renameVia(h, tester, 'Speaker B', 'Ben');
        await h.tapText('Keep separate', settleMs: 900);
        final after = await tester.runAsync(() => _segs(h.db));
        expect(_ids(after!), ['A', 'C', 'B', 'C', 'A']);
        expect(_labels(after), ['Ann', 'Ben', 'Ben', 'Ben', 'Ann']);
        expect(_toasts(h).map((t) => t.message), contains('“B” is now “Ben”'));
      });
    });

    testWidgets('the match ignores case and outer spaces', (tester) async {
      await _page(tester, (h) async {
        await _renameVia(h, tester, 'Speaker B', '  bEN  ');
        expect(find.text('Same person?'), findsOneWidget);
        await h.tapText('Merge', settleMs: 900);
        final after = await tester.runAsync(() => _segs(h.db));
        expect(_labels(after!), ['Ann', 'Ben', 'Ann'], reason: 'the kept speaker keeps its own spelling');
      });
    });

    testWidgets('a new name asks nothing', (tester) async {
      await _page(tester, (h) async {
        await _renameVia(h, tester, 'Speaker B', 'Bea');
        expect(find.byType(ConfirmDialog), findsNothing);
        final after = await tester.runAsync(() => _segs(h.db));
        expect(_labels(after!), ['Ann', 'Ben', 'Bea', 'Ben', 'Ann']);
      });
    });

    testWidgets('no audio file: a long-press says so and plays nothing', (tester) async {
      await _page(tester, (h) async {
        await tester.longPress(find.bySemanticsLabel(RegExp(r'^Speaker Ben\. Tap to rename')).first);
        await h.settle(400);
        expect(_toasts(h).map((t) => t.message), contains('No audio for this recording'));
        expect(find.byType(VoicePlayingDot), findsNothing);
        expect(find.text('Rename speaker'), findsNothing, reason: 'the hold must not open the rename tray');
      });
    });
  });

  group('D23 · the merge itself', () {
    late AppDatabase db;
    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await _seed(db);
    });
    tearDown(() => db.close());

    test('mergeInto: segments move, adjacent turns join, Undo restores every row', () async {
      final before = await _segs(db);
      final undo = await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      final after = await _segs(db);
      expect(_ids(after), ['A', 'C', 'A']);
      expect(after[1].id, before[1].id, reason: 'the first line keeps its id (chat sources)');
      await undo();
      final back = await _segs(db);
      expect([for (final s in back) s.toJson()], [for (final s in before) s.toJson()]);
    });

    test('a join never crosses a chunk cut; the links record the merge', () async {
      // A cut at 12.5 s: Ben's last line belongs to the later part.
      const links = SpeakerLinks(
        source: 'llm',
        boundaries: [BoundaryLink(chunkIndex: 1, startSec: 12.5, mapping: {'A': 'A', 'C': 'C'}, confidence: 1, uncertain: false, source: 'llm')],
        speakers: ['A', 'B', 'C'],
      );
      await db.saveSpeakerLinks(_tid, links.encode());
      final undo = await SpeakerMatchService(db, _tid).mergeInto(links, from: 'B', to: 'C');
      final after = await _segs(db);
      expect(_ids(after), ['A', 'C', 'C', 'A']);
      expect(after[1].segmentText, 'Morning. So about the launch,');
      final stored = SpeakerLinks.decode((await db.getTranscriptForRecording(_rid))!.speakerLinks)!;
      expect(stored.speakers, ['A', 'C']);
      await undo();
      expect(SpeakerLinks.decode((await db.getTranscriptForRecording(_rid))!.speakerLinks)!.speakers, ['A', 'B', 'C']);
    });

    test('exports and AI context after a merge show one speaker', () async {
      await SpeakerMatchService(db, _tid).mergeInto(null, from: 'B', to: 'C');
      final segs = await _segs(db);
      final txt = ExportService().generateTxt(title: 'Launch chat', segments: segs);
      expect(txt, contains('[Ben]'));
      expect(txt, isNot(contains('[B]')));
      expect('[Ben]'.allMatches(txt), hasLength(1));
      expect(TranscriptContext.speakers(segs), ['Ann', 'Ben']);
      expect(TranscriptContext.speakerLabeledText(segs), 'Ann: Hi all.\nBen: Morning. So about the launch, we ship Friday.\nAnn: Great.');
    });
  });

  group('D24 · voice preview', () {
    test('the clip: the longest line, from its start, at most 5 s and 0.5 s past its end', () {
      final segs = [_seg(1, 'C', 0, 1500), _seg(2, 'C', 10000, 13000), _seg(3, 'A', 20000, 40000), _seg(4, 'C', 30000, 39000)];
      expect(VoicePreview.clipFor(segs, 'C'), (startMs: 30000, endMs: 35000));
      expect(VoicePreview.clipFor([_seg(2, 'C', 10000, 13000)], 'C'), (startMs: 10000, endMs: 13500));
      // Nothing of 2 s: the longest anyway.
      expect(VoicePreview.clipFor([_seg(1, 'C', 0, 800), _seg(2, 'C', 5000, 6500)], 'C'), (startMs: 5000, endMs: 7000));
      expect(VoicePreview.clipFor(segs, 'nobody'), isNull);
    });

    test('switching speakers keeps the first place; a takeover is left alone', () async {
      final p = _FakePlayer(at: const Duration(seconds: 3));
      final v = VoicePreview(p);
      v.play('A', (startMs: 20000, endMs: 25000));
      v.play('C', (startMs: 30000, endMs: 35000));
      await Future<void>.delayed(Duration.zero);
      await v.stop();
      expect(p.position.value, const Duration(seconds: 3));
      expect(p.playing, isFalse);

      v.play('C', (startMs: 30000, endMs: 35000));
      await Future<void>.delayed(Duration.zero);
      p.position.value = const Duration(seconds: 50); // the user tapped another line
      await v.stop();
      expect(p.position.value, const Duration(seconds: 50));
      expect(v.speaker.value, isNull);
      v.dispose();
    });

    testWidgets('Match speakers ▶ stops by itself at the snippet\'s end, though play() never completes', (tester) async {
      // As just_audio: play()'s future completes only when playback pauses.
      final p = _FakePlayer(neverEndingPlay: true)..speed = 2;
      final s = playSnippetOn(p, 4000, 10000);
      expect(s.lasts, const Duration(seconds: 3), reason: '6 s of audio at 2x');
      await tester.pump();
      expect(p.calls, ['seek 4000 play']);
      expect(p.playing, isTrue);
      await tester.pump(const Duration(milliseconds: 2990));
      expect(p.playing, isTrue, reason: 'still inside the snippet');
      await tester.pump(const Duration(milliseconds: 20));
      expect(p.calls, ['seek 4000 play', 'pause']);
      expect(p.playing, isFalse, reason: 'paused at its end');

      // A cancelled timer (a second ▶ tap, another playback) leaves it playing.
      final again = playSnippetOn(p, 0, 1000);
      again.timer.cancel();
      await tester.pump(const Duration(seconds: 2));
      expect(p.calls.last, 'seek 0 play');
      expect(p.playing, isTrue);
    });

    testWidgets('a long-press on a chip seeks to the clip, plays 5 s, pauses and puts the playhead back', (tester) async {
      installChannelMocks(); // the tab's own RecordingPlayer (inert)
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.runAsync(() => _seed(db));
      final t = (await tester.runAsync(() => db.getTranscriptForRecording(_rid)))!;
      final segs = (await tester.runAsync(() => _segs(db)))!;
      final fake = _FakePlayer(at: const Duration(milliseconds: 1234));
      final preview = VoicePreview(fake);
      // Made in the real zone, so just_audio's position timer isn't a fake one.
      final player = (await tester.runAsync(() async => RecordingPlayer(filePath: '/nowhere.m4a')))!;
      final scroll = ScrollController();
      final modes = TranscriptModes();
      final deep = ValueNotifier<DeepLinkRequest?>(null);
      var renames = 0;

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: TranscriptTab(
            data: TranscriptData(transcript: t, segments: segs),
            status: const TranscriptionStatus(state: TranscriptionState.transcribed),
            task: null,
            controller: scroll,
            padding: EdgeInsets.zero,
            pinnedTop: 0,
            modes: modes,
            player: player,
            deepLink: deep,
            onTranscribe: () {},
            onRetry: () {},
            onDismissFailure: () {},
            onRenameSpeaker: (_, _) => renames++,
            previewing: preview.speaker,
            // As the page's _previewVoice: a second press stops it.
            onPreviewSpeaker: (id) => preview.isPlaying(id) ? preview.stop() : preview.play(id, VoicePreview.clipFor(segs, id)!),
            onEditText: (_, _) {},
            onSplit: (_, _) {},
            onMerge: (_, _) {},
            onCopyAll: () {},
            ctaProviderLabel: 'OpenAI',
            ctaModelLabel: 'x',
            ctaEstimate: null,
          ),
        ),
      ));
      await tester.pump();

      final ben = find.bySemanticsLabel(RegExp(r'^Speaker Ben\. Tap to rename'));
      expect(tester.getSemantics(ben.first).hint, 'Long-press to hear this voice');
      await tester.longPress(ben.first);
      await tester.pump();
      // Ben's lines are 4.0–8.0 s and 12.5–16.0 s: the longer one, 4.0 s to 8.5 s (0.5 s past its end).
      expect(fake.calls, ['seek 4000 play']);
      expect(preview.speaker.value, 'C');
      expect(renames, 0, reason: 'the hold must not rename');
      expect(find.byType(VoicePlayingDot), findsWidgets);

      // (longPress already pumped ~100 ms past the moment the hold fired.)
      await tester.pump(const Duration(milliseconds: 4200));
      expect(fake.playing, isTrue, reason: 'still inside the 4.5 s clip');
      expect(fake.calls, ['seek 4000 play']);
      await tester.pump(const Duration(milliseconds: 300));
      expect(fake.calls, ['seek 4000 play', 'pause', 'seek 1234']);
      expect(fake.position.value, const Duration(milliseconds: 1234));
      expect(fake.playing, isFalse);
      expect(preview.speaker.value, isNull);
      await tester.pump();
      expect(find.byType(VoicePlayingDot), findsNothing);

      // Playing before: it carries on from where it was.
      fake
        ..playing = true
        ..calls.clear();
      await tester.longPress(ben.first);
      await tester.pump();
      // A tap on the playing chip stops it (and doesn't rename).
      await tester.tap(ben.first);
      await tester.pump();
      expect(fake.calls, ['seek 4000 play', 'seek 1234']);
      expect(fake.playing, isTrue);
      expect(renames, 0);

      // At rest a tap still renames.
      await tester.tap(ben.first);
      await tester.pump();
      expect(renames, 1);

      // A line's header: holding the name plays the voice; holding the rest
      // of the row still starts selecting (no preview).
      final firstRow = find.byType(EditableSegmentTile).first;
      await tester.longPress(find.descendant(of: firstRow, matching: find.text('Ann')));
      await tester.pump();
      expect(preview.speaker.value, 'A');
      expect(modes.select, isFalse);
      await preview.stop();
      // (The avatar: the row's own hold. The text's Listener times the hold
      // by the wall clock, which fake time doesn't move.)
      await tester.longPress(find.descendant(of: firstRow, matching: find.byType(SpeakerAvatar)));
      await tester.pump();
      expect(modes.select, isTrue);
      expect(preview.speaker.value, isNull);

      await tester.pumpWidget(const SizedBox());
      preview.dispose();
      await tester.runAsync(() async => player.dispose());
      scroll.dispose();
      modes.dispose();
      deep.dispose();
      await tester.runAsync(db.close);
    });
  });
}
