// The add-a-clip tray's steps and navigation (P1b). Audio work (ffmpeg,
// just_audio) has no plugin in widget tests, so these stop where real audio
// is needed and check the step, its words, its footer and Back.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/home/providers/recordings_provider.dart' show databaseProvider;
import 'package:holo/features/widgets/services/widget_data_service.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/voices/providers/voice_providers.dart';
import 'package:holo/features/voices/services/voice_clip_store.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'package:holo/features/voices/widgets/add_clip_flow.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/seed.dart' as seed;

class _Recorder extends HeadlessRecordingController {
  _Recorder(AppDatabase db) : super(AudioRecorderService(), db, WidgetDataService(db));
  void seed(HeadlessRecordingState s) => state = s;
}

void main() {
  late Directory tmp;
  late AppDatabase db;
  late VoiceProfileRepository repo;
  late _Recorder recorder;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('voice_flow_test');
    db = memoryDb();
    repo = VoiceProfileRepository(db, store: VoiceClipStore(root: () async => Directory(p.join(tmp.path, 'voices'))));
    recorder = _Recorder(db);
  });

  tearDown(() async {
    await db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> seedRecording() async {
    await seed.seedRecording(db, 'r1', title: 'Weekly product sync', audioPath: p.join(tmp.path, 'missing.m4a'));
    await seed.seedTranscript(db, 'r1', id: 't1', fullText: 'x');
    var i = 0;
    for (final (spk, start, end, text) in [
      ('A', 0, 4000, 'Morning, everyone.'),
      ('B', 4000, 7200, 'Thanks, I have the numbers.'),
      ('A', 7200, 9000, 'Go ahead.'),
      ('B', 9000, 12800, 'Signups are up twelve percent.'),
    ]) {
      await db.into(db.transcriptSegments).insert(TranscriptSegmentsCompanion.insert(
            transcriptId: 't1',
            speakerId: spk,
            speakerLabel: spk,
            startMs: start,
            endMs: end,
            segmentText: text,
            orderIndex: i++,
          ));
    }
  }

  Future<void> open(WidgetTester tester, AddClipStart start) async {
    await tester.pumpWidget(testApp(
      overrides: [
        databaseProvider.overrideWithValue(db),
        voiceRepositoryProvider.overrideWithValue(repo),
        headlessRecordingProvider.overrideWith((ref) => recorder),
      ],
      Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => showAddClipFlow(context, ref, start: start),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('From a recording → speaker → passages → trimmer, and Back keeps each footer', (tester) async {
    await tester.runAsync(seedRecording);
    await open(tester, const AddClipPickSource());

    expect(find.text('Add a voice clip'), findsOneWidget);
    expect(find.text('Where is their voice?'), findsOneWidget);
    expect(find.text('From a recording'), findsOneWidget);
    expect(find.text('Record now'), findsOneWidget);
    expect(find.text('Import a file'), findsOneWidget);

    await tester.tap(find.text('From a recording'));
    await tester.pumpAndSettle();
    expect(find.text('Pick a recording'), findsOneWidget);
    expect(find.textContaining('2 speakers'), findsOneWidget);

    await tester.tap(find.text('Weekly product sync'));
    await tester.pumpAndSettle();
    expect(find.text('Whose voice?'), findsOneWidget);
    expect(find.text('Speaker A'), findsOneWidget);

    await tester.tap(find.text('Speaker B'));
    await tester.pumpAndSettle();
    expect(find.text('Speaker B’s passages'), findsOneWidget);
    // The first passage starts ticked.
    expect(find.text('Next · 3.2 s'), findsOneWidget);
    await tester.tap(find.text('“Signups are up twelve percent.”'));
    await tester.pumpAndSettle();
    expect(find.text('Next · 7 s'), findsOneWidget);

    await tester.tap(find.text('Next · 7 s'));
    await tester.pumpAndSettle();
    expect(find.text('Keep the best part'), findsOneWidget);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Speaker B’s passages'), findsOneWidget);
    expect(find.text('Next · 7 s'), findsOneWidget, reason: 'Back keeps the step’s action row');
  });

  testWidgets('each passage has its own play button, which plays without ticking it', (tester) async {
    await tester.runAsync(seedRecording);
    await open(tester, const AddClipFromSpeaker(recordingId: 'r1', speakerId: 'B'));
    expect(find.text('Speaker B’s passages'), findsOneWidget);
    expect(find.bySemanticsLabel('Play this passage'), findsNWidgets(2));
    expect(find.text('Next · 3.2 s'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Play this passage').last);
    await tester.pump();
    expect(find.text('Next · 3.2 s'), findsOneWidget, reason: 'playing a passage doesn’t pick it');
    expect(find.bySemanticsLabel('Stop'), findsOneWidget, reason: 'only the tapped passage turns to Stop');
    expect(find.bySemanticsLabel('Play this passage'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Stop'));
    await tester.pump();
    expect(find.bySemanticsLabel('Play this passage'), findsNWidgets(2));
  });

  testWidgets('a cut that fails says so and keeps Next off', (tester) async {
    await tester.runAsync(seedRecording);
    await open(tester, const AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: [4]));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.text('Keep the best part'), findsOneWidget);
    expect(find.textContaining('couldn’t read this recording’s audio'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget, reason: 'the first step: Cancel, not Back');
  });

  testWidgets('no transcripts: no "From a recording"; a main recording blocks Record now', (tester) async {
    recorder.seed(const HeadlessRecordingState(status: HeadlessRecordingStatus.recording, title: 'x', folder: 'Default'));
    await open(tester, const AddClipPickSource(newPersonOnly: true));
    expect(find.text('Add a person'), findsOneWidget);
    expect(find.text('From a recording'), findsNothing);
    expect(find.text('Stop the recording you’re making first'), findsOneWidget);
    await tester.tap(find.text('Record now'));
    await tester.pumpAndSettle();
    expect(find.text('Record their voice'), findsNothing);
  });

  testWidgets('a clip for a person: the title names them', (tester) async {
    final sarah = await tester.runAsync(() => repo.createPerson('Sarah'));
    await open(tester, AddClipPickSource(forProfileId: sarah!.id));
    expect(find.text('Add a clip for Sarah'), findsOneWidget);
  });

  testWidgets('Speaker passages start: Cancel closes, nothing saved', (tester) async {
    await tester.runAsync(seedRecording);
    await open(tester, const AddClipFromSpeaker(recordingId: 'r1', speakerId: 'A'));
    expect(find.text('Speaker A’s passages'), findsOneWidget);
    expect(find.text('Next · 4 s'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Speaker A’s passages'), findsNothing);
    expect(await tester.runAsync(repo.countPeople), 0);
  });

  testWidgets('Trim clip: opens on the whole clip; Save with nothing cut just closes', (tester) async {
    final clipId = await tester.runAsync(() async {
      final mike = await repo.createPerson('Mike');
      final src = File(p.join(tmp.path, 'in.m4a'))..writeAsStringSync('audio');
      final c = await repo.addClip(mike.id, audioPath: src.path, durationMs: 12000, source: VoiceClipSource.live);
      return c.id;
    });
    await open(tester, AddClipTrimExisting(clipId: clipId!));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(find.text('Trim clip'), findsOneWidget);
    expect(find.textContaining('Recorded live · 0:12'), findsOneWidget);
    expect(find.text('12.0 s'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Trim clip'), findsNothing);
    final mike = (await tester.runAsync(repo.getPeople))!.single;
    expect(mike.clips.single.durationMs, 12000);
  });
}
