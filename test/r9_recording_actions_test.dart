// R9: the recording page's database work ([RecordingActions]) without
// widgets, on an in-memory database. Pins what the page did before the
// split: what each action writes, which providers it refreshes, and what its
// Undo puts back (and in which order).
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/device_storage.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/transcription/providers/transcription_provider.dart';
import 'package:holo/features/transcription/screens/recording_actions.dart';
import 'package:holo/features/voices/models/voice_matches.dart';

import 'support/app_harness.dart';
import 'support/seed.dart';

const _rid = 'r-act';
const _tid = 't-act';

const _lines = <SeedLine>[
  ('A', 'Sarah', 0, 4000, 'Hi all.'),
  ('B', 'B', 4500, 8000, 'Morning.'),
  ('A', 'Sarah', 8500, 12000, 'So about the launch.'),
];

void main() {
  late AppDatabase db;
  late List<Object> log; // invalidated providers and Undo steps, in order
  late RecordingActions actions;
  late Directory dir;

  setUp(() async {
    db = memoryDb();
    log = [];
    dir = await Directory.systemTemp.createTemp('r9_actions');
    actions = RecordingActions(db, _rid, invalidate: log.add);
    await seedRecording(db, _rid, title: 'Launch chat', audioPath: '${dir.path}/Launch chat.m4a', folder: 'Work');
    await seedTranscript(db, _rid, id: _tid, lines: _lines);
    await db.saveVoiceMatches(
      _tid,
      const VoiceMatches(matched: {'A': VoiceMatch(profileId: 'p-sarah', name: 'Sarah')}).encode(),
    );
  });

  tearDown(() async {
    await db.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<List<(String, String, String)>> rows() async =>
      [for (final s in await db.getSegments(_tid)) (s.speakerId, s.speakerLabel, s.segmentText)];

  test('Transcribe again drops the transcript and refreshes it and the chat', () async {
    await actions.resetTranscription();
    expect(await db.getTranscriptForRecording(_rid), isNull);
    expect(await db.getSegments(_tid), isEmpty);
    expect(log, [transcriptProvider(_rid), chatViewModelProvider(_rid)]);
  });

  test('rename writes the title, the audio file follows it, Home refreshes', () async {
    File('${dir.path}/Launch chat.m4a').writeAsStringSync('audio');
    await actions.rename('Kickoff');
    final r = (await db.getRecording(_rid))!;
    expect(r.title, 'Kickoff');
    expect(r.audioFilePath, '${dir.path}/Kickoff.m4a');
    expect(File(r.audioFilePath).existsSync(), isTrue);
    expect(log, [recordingsProvider]);
  });

  test('move to folder writes the folder and refreshes the list and folders', () async {
    await actions.moveToFolder('Personal');
    expect((await db.getRecording(_rid))!.folder, 'Personal');
    expect(log, [recordingsProvider, foldersProvider]);
  });

  test('speaker rename: every line, the voice match goes; Undo puts both back, then the clip', () async {
    final undo = await actions.renameSpeaker(_tid, 'A', from: 'Sarah', to: 'Sally', alsoUndo: () async => log.add('clip'));
    expect(await rows(), [
      ('A', 'Sally', 'Hi all.'),
      ('B', 'B', 'Morning.'),
      ('A', 'Sally', 'So about the launch.'),
    ]);
    expect(VoiceMatches.decode((await db.getTranscriptForRecording(_rid))!.voiceMatches).isMatched('A'), isFalse);
    expect(log, [transcriptProvider(_rid)]);

    log.clear();
    await undo();
    expect(await rows(), [
      ('A', 'Sarah', 'Hi all.'),
      ('B', 'B', 'Morning.'),
      ('A', 'Sarah', 'So about the launch.'),
    ]);
    expect(VoiceMatches.decode((await db.getTranscriptForRecording(_rid))!.voiceMatches).matched['A']?.name, 'Sarah');
    expect(log, ['clip', transcriptProvider(_rid)]);
  });

  test('speaker merge folds B into A (one turn); Undo restores, refreshes only while the page is open', () async {
    var open = true;
    final undo = await actions.mergeSpeakerInto(
      (await db.getTranscriptForRecording(_rid))!,
      from: 'B',
      to: 'A',
      alsoUndo: () async => log.add('clip'),
      stillOpen: () => open,
    );
    expect(await rows(), [('A', 'Sarah', 'Hi all. Morning. So about the launch.')]);
    expect(log, [transcriptProvider(_rid)]);

    log.clear();
    open = false;
    await undo();
    expect(await rows(), [
      ('A', 'Sarah', 'Hi all.'),
      ('B', 'B', 'Morning.'),
      ('A', 'Sarah', 'So about the launch.'),
    ]);
    expect(log, ['clip']);
  });

  test('line edit writes the text and refreshes', () async {
    final seg = (await db.getSegments(_tid))[1];
    await actions.editText(seg, 'Good morning.');
    expect((await rows())[1], ('B', 'B', 'Good morning.'));
    expect(log, [transcriptProvider(_rid)]);
  });

  test('split makes two lines; Undo joins them again', () async {
    final seg = (await db.getSegments(_tid))[2];
    final undo = await actions.split(seg, 'So about'.length);
    expect(await rows(), [
      ('A', 'Sarah', 'Hi all.'),
      ('B', 'B', 'Morning.'),
      ('A', 'Sarah', 'So about'),
      ('A', 'Sarah', 'the launch.'),
    ]);
    expect(log, [transcriptProvider(_rid)]);

    await undo();
    expect(await rows(), [
      ('A', 'Sarah', 'Hi all.'),
      ('B', 'B', 'Morning.'),
      ('A', 'Sarah', 'So about the launch.'),
    ]);
    expect(log, [transcriptProvider(_rid), transcriptProvider(_rid)]);
  });

  test('merge with the next line; Undo splits them back', () async {
    final segs = await db.getSegments(_tid);
    final undo = await actions.merge(segs[0], segs[1]);
    expect(await rows(), [
      ('A', 'Sarah', 'Hi all. Morning.'),
      ('A', 'Sarah', 'So about the launch.'),
    ]);
    await undo();
    expect(await rows(), [
      ('A', 'Sarah', 'Hi all.'),
      ('B', 'B', 'Morning.'),
      ('A', 'Sarah', 'So about the launch.'),
    ]);
    expect(log, [transcriptProvider(_rid), transcriptProvider(_rid)]);
  });

  test('delete removes the audio file and the recording, then Home and storage refresh', () async {
    final audio = File('${dir.path}/Launch chat.m4a')..writeAsStringSync('audio');
    await actions.delete(audio.path);
    expect(audio.existsSync(), isFalse);
    expect(await db.getRecording(_rid), isNull);
    expect(await db.getTranscriptForRecording(_rid), isNull);
    expect(log, [recordingsProvider, storageStatsProvider, deviceStorageProvider]);
  });

  test('delete with no audio file still deletes the recording', () async {
    await actions.delete('${dir.path}/gone.m4a');
    expect(await db.getRecording(_rid), isNull);
  });
}
