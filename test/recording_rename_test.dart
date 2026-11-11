// Renaming a recording renames its audio file too (user, 2026-11-11):
// "Title.ext", "Title (1).ext" on a clash, same folder, no date prefix. Every
// rename path (Home's tray, the recording page) goes through
// recording_rename.dart; the recorder (start and Stop) and import name files
// with the same rule. When the file can't follow (missing, not ours, busy with
// a job) the title still changes and the file keeps its name; a busy file
// catches up when the job ends. Transcription finishing writes only its own
// field, so it can't undo a rename that landed while it saved.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/services/audio_import_service.dart';
import 'package:holo/features/home/services/recording_rename.dart';
import 'package:holo/features/home/widgets/home_trays.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';

/// Records every `updateRecording`; [failUpdates] makes them throw.
class _Db extends AppDatabase {
  _Db() : super.forTesting(NativeDatabase.memory());
  final updates = <RecordingsCompanion>[];
  bool failUpdates = false;

  @override
  Future<bool> updateRecording(RecordingsCompanion entry) {
    updates.add(entry);
    if (failUpdates) throw StateError('disk full');
    return super.updateRecording(entry);
  }
}

class _OneShotClient implements TranscriptionClient {
  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async =>
      TranscriptionResult(fullText: 'hi', segments: [TranscriptionSegment(speaker: 'A', start: 0, end: 1, text: 'hi')]);
  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async => PreparedAudio(sourcePath);
  @override
  int get maxChunkSeconds => 600;
  @override
  int get maxConcurrentRequests => 1;
  @override
  int get maxUploadBytes => 1 << 30;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late Directory tmp;
  late _Db db;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('recording_rename');
    db = _Db();
  });
  tearDown(() async {
    await db.close();
    if (tmp.existsSync()) {
      Process.runSync('chmod', ['-R', 'u+w', tmp.path]);
      tmp.deleteSync(recursive: true);
    }
  });

  List<String> names() => (tmp.listSync().map((e) => p.basename(e.path)).toList()..sort());

  File audio(String name, [String body = 'audio']) => File(p.join(tmp.path, name))..writeAsStringSync(body);

  Future<Recording> rec(String title, String fileName, {JobStatus job = JobStatus.idle, bool create = true}) async {
    final path = create ? audio(fileName, title).path : p.join(tmp.path, fileName);
    final id = 'r${title.hashCode}';
    await db.insertRecording(RecordingsCompanion.insert(id: id, title: title, audioFilePath: path));
    if (job != JobStatus.idle) await db.markJobRunning(id, job);
    return (await db.getRecording(id))!;
  }

  group('audioFileBaseName', () {
    test('sanitises like before, and guards dots, spaces and control characters', () {
      expect(audioFileBaseName('Recording Nov 11, 8:47 AM'), 'Recording Nov 11, 8_47 AM');
      expect(audioFileBaseName('Budget / Q3?'), 'Budget _ Q3_');
      expect(audioFileBaseName('...hidden'), 'hidden', reason: 'no hidden files');
      expect(audioFileBaseName('Notes. . '), 'Notes', reason: 'SD cards refuse trailing dots and spaces');
      expect(audioFileBaseName('Two\nlines\ttab'), 'Two lines tab');
      expect(audioFileBaseName('  ...  '), 'Recording');
      expect(audioFileBaseName(''), 'Recording');
      expect(audioFileBaseName('Hannah’s 1:1 — “plan”'), 'Hannah’s 1_1 — “plan”', reason: 'curly quotes are fine on disk');
    });

    test('cut to 200 UTF-8 bytes on a character boundary', () {
      final cjk = '会议记录' * 40; // 160 characters, 480 bytes
      final out = audioFileBaseName(cjk);
      expect(utf8.encode(out).length, lessThanOrEqualTo(audioNameMaxBytes));
      expect(utf8.encode(out).length, greaterThan(audioNameMaxBytes - 3));
      expect(cjk.startsWith(out), isTrue, reason: 'no broken character at the end');
      final emoji = '🎙️ ' * 80;
      final e = audioFileBaseName(emoji);
      expect(utf8.encode(e).length, lessThanOrEqualTo(audioNameMaxBytes));
      expect(() => utf8.decode(utf8.encode(e)), returnsNormally);
      expect(audioFileBaseName('${'a' * 199} .'), 'a' * 199, reason: 'tidied again after the cut');
    });
  });

  group('freeAudioPath', () {
    test('"Title.ext", then "Title (1).ext", "(2)"…', () async {
      expect(p.basename(await freeAudioPath(tmp.path, 'Lecture 4', '.mp3')), 'Lecture 4.mp3');
      audio('Lecture 4.mp3');
      expect(p.basename(await freeAudioPath(tmp.path, 'Lecture 4', '.mp3')), 'Lecture 4 (1).mp3');
      audio('Lecture 4 (1).mp3');
      expect(p.basename(await freeAudioPath(tmp.path, 'Lecture 4', '.mp3')), 'Lecture 4 (2).mp3');
    });

    test('the file being renamed never counts as taken', () async {
      final self = audio('Weekly sync.m4a').path;
      expect(await freeAudioPath(tmp.path, 'Weekly sync', '.m4a', self: self), self);
    });
  });

  group('renameRecording', () {
    test('renames the title and the file together', () async {
      final r = await rec('Recording Nov 11, 8_47 AM', 'Recording Nov 11, 8_47 AM.m4a');
      await renameRecording(db, r.id, 'Weekly sync');
      final after = (await db.getRecording(r.id))!;
      expect(after.title, 'Weekly sync');
      expect(after.audioFilePath, p.join(tmp.path, 'Weekly sync.m4a'));
      expect(names(), ['Weekly sync.m4a']);
      expect(File(after.audioFilePath).readAsStringSync(), 'Recording Nov 11, 8_47 AM', reason: 'the same audio');
    });

    test('a clash gets "(1)"; the other file is untouched', () async {
      audio('Weekly sync.m4a', 'other');
      final r = await rec('Old', 'Old.m4a');
      await renameRecording(db, r.id, 'Weekly sync');
      expect((await db.getRecording(r.id))!.audioFilePath, p.join(tmp.path, 'Weekly sync (1).m4a'));
      expect(File(p.join(tmp.path, 'Weekly sync.m4a')).readAsStringSync(), 'other');
      expect(names(), ['Weekly sync (1).m4a', 'Weekly sync.m4a']);
    });

    test('keeps the extension (imports stay .mp3)', () async {
      final r = await rec('Lecture', 'Lecture.mp3');
      await renameRecording(db, r.id, 'Lecture 4');
      expect(names(), ['Lecture 4.mp3']);
    });

    test('a letter-case-only rename changes the file name too (via a temporary name)', () async {
      final r = await rec('weekly sync', 'weekly sync.m4a');
      await renameRecording(db, r.id, 'Weekly Sync');
      expect((await db.getRecording(r.id))!.audioFilePath, p.join(tmp.path, 'Weekly Sync.m4a'));
      expect(names(), ['Weekly Sync.m4a'], reason: 'no "(1)", no temporary file left');
    });

    test('renaming to the same file name leaves the file alone', () async {
      final r = await rec('Notes?', 'Notes_.m4a');
      await renameRecording(db, r.id, 'Notes*'); // also "Notes_"
      final after = (await db.getRecording(r.id))!;
      expect(after.title, 'Notes*');
      expect(after.audioFilePath, p.join(tmp.path, 'Notes_.m4a'));
    });

    test('a missing file: the title changes, the path stays, nothing throws', () async {
      final r = await rec('Gone', 'Gone.m4a', create: false);
      await renameRecording(db, r.id, 'Still gone');
      final after = (await db.getRecording(r.id))!;
      expect(after.title, 'Still gone');
      expect(after.audioFilePath, r.audioFilePath);
    });

    test('a file that can’t be renamed (folder not writable): title only, file kept', () async {
      final r = await rec('Locked', 'Locked.m4a');
      Process.runSync('chmod', ['a-w', tmp.path]);
      await renameRecording(db, r.id, 'Unlocked');
      Process.runSync('chmod', ['u+w', tmp.path]);
      final after = (await db.getRecording(r.id))!;
      expect(after.title, 'Unlocked');
      expect(after.audioFilePath, r.audioFilePath);
      expect(names(), ['Locked.m4a']);
    });

    test('the database write fails: the file gets its old name back', () async {
      final r = await rec('Before', 'Before.m4a');
      db.failUpdates = true;
      await expectLater(renameRecording(db, r.id, 'After'), throwsStateError);
      db.failUpdates = false;
      expect(names(), ['Before.m4a']);
      expect((await db.getRecording(r.id))!.title, 'Before');
    });

    for (final job in [JobStatus.transcribing, JobStatus.importing]) {
      test('while ${job.name} (queued counts): title only; the file catches up when the job ends', () async {
        final r = await rec('Busy', 'Busy.m4a', job: job);
        await renameRecording(db, r.id, 'Interview');
        var after = (await db.getRecording(r.id))!;
        expect(after.title, 'Interview');
        expect(after.audioFilePath, r.audioFilePath, reason: 'the job holds this path');
        expect(names(), ['Busy.m4a']);

        await syncAudioFileName(db, r.id); // still busy: nothing
        expect(names(), ['Busy.m4a']);

        await db.markJobIdle(r.id);
        await syncAudioFileName(db, r.id);
        after = (await db.getRecording(r.id))!;
        expect(after.audioFilePath, p.join(tmp.path, 'Interview.m4a'));
        expect(names(), ['Interview.m4a']);
      });
    }

    test('catch-up after a failed job too, and it never throws', () async {
      final r = await rec('Busy', 'Busy.m4a', job: JobStatus.transcribing);
      await renameRecording(db, r.id, 'Done');
      await db.markJobFailed(r.id, 'x');
      await syncAudioFileName(db, r.id);
      expect(names(), ['Done.m4a']);
      await expectLater(syncAudioFileName(db, 'no-such-id'), completes);
    });
  });

  group('the recorder and import use the same rule', () {
    test('matchAudioFileToTitle (the recorder’s Stop): "(1)" on a clash, null when it already matches', () async {
      audio('Standup.m4a', 'earlier');
      final path = audio('Recording Nov 11, 8_47 AM.m4a').path;
      final moved = await matchAudioFileToTitle(path, 'Standup');
      expect(p.basename(moved!), 'Standup (1).m4a');
      expect(await matchAudioFileToTitle(moved, 'Standup'), isNull);
    });

    test('import names the copy after its title: "Lecture 4.mp3", then "Lecture 4 (1).mp3"', () async {
      final storage = Directory(p.join(tmp.path, 'store'))..createSync();
      SharedPreferences.setMockInitialValues({PrefKeys.storageFolder: storage.path});
      // just_audio (the duration probe): a player that loads 5 s and is ready.
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const player = MethodChannel('com.ryanheise.just_audio.methods');
      messenger.setMockMethodCallHandler(player, (call) async {
        if (call.method == 'init') {
          final id = (call.arguments as Map)['id'] as String;
          MockStreamHandlerEventSink? events;
          messenger.setMockMethodCallHandler(MethodChannel('com.ryanheise.just_audio.methods.$id'), (c) async {
            if (c.method != 'load') return <String, dynamic>{};
            Future<void>.delayed(Duration.zero, () => events?.success({
                  'processingState': 3, // ready
                  'updatePosition': 0,
                  'updateTime': DateTime.now().millisecondsSinceEpoch,
                  'bufferedPosition': 0,
                  'duration': 5000000,
                  'currentIndex': 0,
                }));
            return {'duration': 5000000};
          });
          messenger.setMockStreamHandler(EventChannel('com.ryanheise.just_audio.events.$id'),
              MockStreamHandler.inline(onListen: (_, sink) => events = sink));
          messenger.setMockStreamHandler(
              EventChannel('com.ryanheise.just_audio.data.$id'), MockStreamHandler.inline(onListen: (_, _) {}));
        }
        return <String, dynamic>{};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(player, null));
      final src = audio('Lecture_4.mp3', 'mp3 bytes');
      final file = PlatformFile(name: 'Lecture_4.mp3', size: src.lengthSync(), path: src.path);
      final service = AudioImportService();
      final a = await service.importFile(file, db);
      final b = await service.importFile(file, db);
      final ra = (await db.getRecording(a))!;
      final rb = (await db.getRecording(b))!;
      expect(ra.title, 'Lecture 4');
      expect(ra.audioFilePath, p.join(storage.path, 'Lecture 4.mp3'));
      expect(rb.audioFilePath, p.join(storage.path, 'Lecture 4 (1).mp3'));
      expect(File(rb.audioFilePath).readAsStringSync(), 'mp3 bytes');
      expect(ra.jobStatus, JobStatus.idle);
    });
  });

  test('transcription finishing writes only isTranscribed (never the title or the audio path)', () async {
    final r = await rec('Call', 'Call.m4a');
    db.updates.clear();
    await TranscriptionService().transcribe(r.audioFilePath, _OneShotClient(),
        database: db, recordingId: r.id, durationMs: 30000);
    final writes = db.updates.where((u) => u.isTranscribed.present).toList();
    expect(writes, hasLength(1));
    expect(writes.single.title.present, isFalse);
    expect(writes.single.audioFilePath.present, isFalse);
    expect(writes.single.folder.present, isFalse);
    expect((await db.getRecording(r.id))!.isTranscribed, isTrue);
  });

  testWidgets('Home’s Rename tray renames the file too', (tester) async {
    final r = (await tester.runAsync(() => rec('Old title', 'Old title.m4a')))!;
    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => showRenameRecordingTray(context, ref, r),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'New title');
    await tester.pump();
    await tester.tap(find.text('Save'));
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    final after = (await tester.runAsync(() => db.getRecording(r.id)))!;
    expect(after.title, 'New title');
    expect(after.audioFilePath, p.join(tmp.path, 'New title.m4a'));
    expect(names(), ['New title.m4a']);
    await tester.pumpAndSettle();
  });
}
