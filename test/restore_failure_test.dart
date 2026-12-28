// A restore that fails, is refused or is cut off when holo closes leaves the
// library, its audio, the voice profiles and the settings as they were, and
// usable without a restart; a restore that works leaves only the backup's
// library. Real database files, a backup made by the app's own export, and
// the notifier the Restore dialog shows.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/backup/providers/backup_provider.dart';
import 'package:holo/features/backup/services/backup_restorer.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/backup/services/restore_swap.dart';
import 'package:holo/features/backup/widgets/backup_progress_dialog.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/recording/providers/recording_provider.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/services/recording_host.dart';
import 'package:holo/features/recording/services/recording_journal.dart';
import 'package:holo/features/recording/services/recording_pieces.dart';
import 'package:holo/features/voices/services/voice_repository.dart';

import 'support/app_harness.dart';
import 'support/audio_tools_fakes.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _diskFull = FileSystemException('write failed', '/x', OSError('No space left on device', 28));
const _gb = 1 << 30;
const _newRecording = 'Can’t restore: a new recording was added';

class _Models extends StateNotifier<LocalModelsState> implements LocalModelsNotifier {
  _Models(super.state);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Microphone without hardware: writes a small file.
class _FileAudio extends AudioRecorderService {
  String? _path;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<void> start(String path) async {
    _path = path;
    await File(path).writeAsBytes(List.filled(64, 9));
  }

  @override
  Future<String?> stop() async => _path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late Directory root;
  late Directory docs;
  late Directory audio;
  late AppDatabase db;
  late String zip;

  Future<String> audioFile(String name, List<int> bytes) async =>
      (await File(p.join(audio.path, name)).writeAsBytes(bytes)).path;

  Future<void> savePerson(String name, List<int> clip) async {
    final repo = VoiceProfileRepository(db);
    final person = await repo.createPerson(name);
    final take = await File(p.join(root.path, 'take.m4a')).writeAsBytes(clip);
    await repo.addClip(person.id, audioPath: take.path, durationMs: 2500, source: VoiceClipSource.live);
  }

  /// The backup holds Weekly sync, Team call and Budget, and Sarah's voice.
  /// Since then Team call and Budget were deleted, Interview was recorded,
  /// Mike's voice took Sarah's place and a setting changed.
  setUp(() async {
    (root, docs, _) = await mockAppDirs('restore_failure_');
    SharedPreferences.setMockInitialValues({PrefKeys.autoTranscribe: true});
    FlutterSecureStorage.setMockInitialValues({});
    audio = await Directory(p.join(docs.path, 'holo')).create();
    db = AppDatabase();
    await seedRecording(db, 'a', title: 'Weekly sync', audioPath: await audioFile('Weekly sync.m4a', List.filled(500, 1)));
    await seedRecording(db, 'b', title: 'Team call', audioPath: await audioFile('Team call.m4a', List.filled(600, 2)));
    await seedRecording(db, 'c', title: 'Budget', audioPath: await audioFile('Budget.m4a', List.filled(700, 3)));
    await savePerson('Sarah', [1, 2, 3]);
    zip = (await File(await const BackupService().exportBackup(db)).copy(p.join(root.path, 'backup.zip'))).path;

    // A database with files of its own beside it (-wal, -shm).
    await db.customStatement('PRAGMA journal_mode = WAL');
    for (final (id, name) in [('b', 'Team call.m4a'), ('c', 'Budget.m4a')]) {
      await db.deleteRecording(id);
      await File(p.join(audio.path, name)).delete();
    }
    await seedRecording(db, 'new', title: 'Interview', audioPath: await audioFile('Interview.m4a', List.filled(800, 4)));
    await VoiceProfileRepository(db).deleteAll();
    await savePerson('Mike', [7, 8]);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(PrefKeys.autoTranscribe, false);
    await prefs.setStringList(PrefKeys.customFolders, ['Work']);
  });

  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });

  BackupNotifier notifier({
    RestoreStepHook? onStep,
    int? freeBytes = _gb,
    Future<RestoreBlockedException?> Function()? blocker,
  }) =>
      BackupNotifier(db, blocker ?? () async => null,
          BackupService(restorer: BackupRestorer(freeBytes: () async => freeBytes, onStep: onStep)));

  /// Fails at the [nth] time the restore reaches [at].
  RestoreStepHook failAt(RestoreStep at, {int nth = 1, Object error = _diskFull}) {
    var seen = 0;
    return (step) async {
      if (step == at && ++seen == nth) throw error;
    };
  }

  List<String> files(Directory dir) => [
        for (final f in dir.listSync(recursive: true).whereType<File>()) p.relative(f.path, from: dir.path),
      ]..sort();

  /// What the user has: titles, people, the changed settings and audio files.
  Future<String> library(AppDatabase db) async {
    final prefs = await SharedPreferences.getInstance();
    final recordings = await db.getAllRecordings();
    final people = await VoiceProfileRepository(db).getPeople();
    return [
      {for (final r in recordings) r.title: File(r.audioFilePath).readAsBytesSync().length},
      {
        for (final person in people)
          person.name: File(await VoiceProfileRepository(db).clipPath(person.clips.single)).readAsBytesSync(),
      },
      prefs.getBool(PrefKeys.autoTranscribe),
      prefs.getStringList(PrefKeys.customFolders),
      files(audio),
    ].toString();
  }

  final before = [
    {'Weekly sync': 500, 'Interview': 800},
    {'Mike': [7, 8]},
    false,
    ['Work'],
    ['Interview.m4a', 'Weekly sync.m4a'],
  ].toString();
  final restored = [
    {'Weekly sync': 500, 'Team call': 600, 'Budget': 700},
    {'Sarah': [1, 2, 3]},
    true,
    <String>[],
    ['Budget.m4a', 'Team call.m4a', 'Weekly sync.m4a'],
  ].toString();

  /// The order rows come in doesn't matter.
  Future<void> expectLibrary(AppDatabase db, String expected) async {
    String sorted(String s) => (s.split('')..sort()).join();
    final now = await library(db);
    expect(sorted(now), sorted(expected), reason: now);
  }

  void expectNoLeftovers() {
    expect(Directory(p.join(docs.path, RestoreSwap.folderName)).existsSync(), isFalse);
    expect(files(docs).where((f) => !f.startsWith('holo/') && !f.startsWith('voices/')),
        everyElement(startsWith(AppDatabase.fileName)));
  }

  test('a restore that works: the backup’s library, voices and settings, and nothing left over', () async {
    final n = notifier();
    await n.importBackup(zip);
    expect((n.state.error, n.state.requiresRestart, n.state.voicesNotRestored), (null, true, false));
    db = AppDatabase();
    await expectLibrary(db, restored);
    expectNoLeftovers();
  });

  group('a failure changes nothing, and the same database goes on', () {
    for (final (what, step, nth) in [
      ('at the database', RestoreStep.databasePrepared, 1),
      ('in the middle of the audio', RestoreStep.copyingAudio, 3),
      ('after the last audio file', RestoreStep.prepared, 1),
      ('with the old database set aside', RestoreStep.databaseSetAside, 1),
      ('right after the swap', RestoreStep.databaseSwapped, 1),
      ('with the old voices set aside', RestoreStep.voicesSetAside, 1),
      ('after the voices', RestoreStep.voicesSwapped, 1),
      ('after the settings', RestoreStep.settingsApplied, 1),
    ]) {
      test(what, () async {
        // A write that fails in the picked folder is tried again in holo's
        // own; both fail here.
        final hook = step == RestoreStep.copyingAudio
            ? (RestoreStep s) async {
                if (s == step && files(audio).length >= 4) throw _diskFull;
              }
            : failAt(step, nth: nth);
        final n = notifier(onStep: hook);
        await n.importBackup(zip);
        expect(n.state.error, contains('errno = 28'));
        expect(n.state.requiresRestart, isFalse);
        await expectLibrary(db, before);
        expectNoLeftovers();
        // Still the user's to change, and to restore again.
        await db.updateRecording(const RecordingsCompanion(id: Value('new'), title: Value('Interview')));
        final again = notifier();
        await again.importBackup(zip);
        expect(again.state.error, isNull);
        db = AppDatabase();
        await expectLibrary(db, restored);
      });
    }

    for (final (what, entry) in [('database', AppDatabase.fileName), ('audio', 'audio/')]) {
      test('a damaged $what in the zip${what == 'audio' ? ': the rest is restored' : ''}', () async {
        final bytes = File(zip).readAsBytesSync();
        // The data of the entry, right after its local header and name.
        final name = ZipDecoder().decodeBytes(bytes).files.lastWhere((f) => f.name.startsWith(entry)).name.codeUnits;
        var at = 0;
        while (!Iterable<int>.generate(name.length).every((i) => bytes[at + i] == name[i])) {
          at++;
        }
        for (var i = 0; i < 40; i++) {
          bytes[at + name.length + i] ^= 0xFF;
        }
        await File(zip).writeAsBytes(bytes);
        final n = notifier();
        await n.importBackup(zip);
        if (what == 'database') {
          expect(n.state.error, contains(AppText.restoreDatabaseUnreadable));
          await expectLibrary(db, before);
        } else {
          // One bad recording doesn't keep the others from being restored.
          expect(n.state.error, isNull);
          db = AppDatabase();
          await expectLibrary(db, restored);
        }
        expectNoLeftovers();
      });
    }

    test('Cancel in the middle of the audio', () async {
      late final BackupNotifier n;
      n = notifier(onStep: (step) async {
        if (step == RestoreStep.audioCopied) n.cancel();
      });
      await n.importBackup(zip);
      expect((n.state.cancelled, n.state.error), (true, null));
      await expectLibrary(db, before);
      expectNoLeftovers();
    });

    test('a recording added while the backup is prepared: the restore stops and says so', () async {
      final n = notifier(onStep: (step) async {
        if (step == RestoreStep.prepared) await seedRecording(db, 'late', title: 'Late');
      });
      await n.importBackup(zip);
      expect(n.state.blocked?.title, 'Can’t restore: a new recording was added');
      expect((await db.getAllRecordings()).map((r) => r.id).toSet(), {'a', 'new', 'late'});
      expectNoLeftovers();
    });
  });

  group('what changes while the backup is prepared', () {
    Future<void> emptyLibrary() async {
      for (final r in await db.getAllRecordings()) {
        await db.deleteRecording(r.id);
        await File(r.audioFilePath).delete();
      }
    }

    test('a recording added to an empty library: the restore stops, and it stays', () async {
      await emptyLibrary();
      final n = notifier(onStep: (step) async {
        if (step != RestoreStep.prepared) return;
        await seedRecording(db, 'late', title: 'Late', audioPath: await audioFile('Late.m4a', [1]));
      });
      await n.importBackup(zip);
      expect(n.state.blocked?.title, _newRecording);
      expect((await db.getAllRecordings()).single.id, 'late');
      expect(files(audio), ['Late.m4a']);
      expectNoLeftovers();
    });

    test('an empty library is restored', () async {
      await emptyLibrary();
      final n = notifier();
      await n.importBackup(zip);
      expect((n.state.error, n.state.blocked, n.state.requiresRestart), (null, null, true));
      db = AppDatabase();
      await expectLibrary(db, restored);
      expectNoLeftovers();
    });

    test('audio the backup goes on using is deleted at the last moment: nothing changes', () async {
      final kept = File(p.join(audio.path, 'Weekly sync.m4a'));
      final n = notifier(onStep: (step) async {
        if (step == RestoreStep.paused) await kept.delete();
      });
      await n.importBackup(zip);
      expect(n.state.error, contains('PathNotFoundException'));
      expect(n.state.requiresRestart, isFalse);
      expect((await db.getAllRecordings()).map((r) => r.id).toSet(), {'a', 'new'});
      expect(files(audio), ['Interview.m4a']);
      expectNoLeftovers();
    });

    test('its recording is deleted and the file is about to be: nothing changes', () async {
      final n = notifier(onStep: (step) async {
        if (step == RestoreStep.prepared) await db.deleteRecording('a');
      });
      await n.importBackup(zip);
      expect(n.state.error, contains('PathNotFoundException'));
      expect((await db.getAllRecordings()).map((r) => r.id).toSet(), {'new'});
      expectNoLeftovers();
    });

    test('a transcription started at the last moment: the restore stops', () async {
      final n = notifier(onStep: (step) async {
        if (step == RestoreStep.prepared) await db.markJobRunning('a', JobStatus.transcribing);
      });
      await n.importBackup(zip);
      expect(n.state.blocked?.title, 'Can’t restore while holo is transcribing');
      expect((await db.getAllRecordings()).map((r) => r.id).toSet(), {'a', 'new'});
      expectNoLeftovers();
    });

    test('a save asked for just before the library’s connection closes is not lost', () async {
      for (var turns = 0; turns < 12; turns++) {
        final save = seedRecording(db, 'at$turns', title: 'At $turns');
        for (var i = 0; i < turns; i++) {
          await Future<void>.value();
        }
        final paused = db.pause();
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await paused;
        db.resume();
        await save;
      }
      expect((await db.getAllRecordings()).where((r) => r.id.startsWith('at')), hasLength(12));
    });

    group('a recording made while the library is swapped', () {
      late HeadlessRecordingController recorder;
      late FakeForegroundTask service;

      setUp(() async {
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const widget = MethodChannel('home_widget');
        messenger.setMockMethodCallHandler(widget, (call) async => true);
        final send = RecordingHost.send;
        RecordingHost.send = (_) async {};
        final restoreTools = useAudioTools(FakeAudioTools());
        final piecesRoot = recordingPiecesRoot;
        recordingPiecesRoot = () async => p.join(docs.path, 'recording_pieces');
        service = FakeForegroundTask()..install();
        final c = dbContainer(db, [audioRecorderServiceProvider.overrideWithValue(_FileAudio())]);
        recorder = c.read(headlessRecordingProvider.notifier);
        addTearDown(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50)); // the recorder's widget update
          c.dispose();
          service.uninstall();
          restoreTools();
          recordingPiecesRoot = piecesRoot;
          RecordingHost.send = send;
          messenger.setMockMethodCallHandler(widget, null);
        });
      });

      for (final undone in [true, false]) {
        test(undone ? 'the restore is undone: it is saved' : 'the restore works: the next start adds it', () async {
          Object? saved;
          late Future<void> save;
          final n = notifier(onStep: (step) async {
            if (step == RestoreStep.paused) {
              await recorder.startRecording(title: 'Meanwhile');
              save = recorder.stopRecording().then((id) => saved = id, onError: (Object e) => saved = e);
              await Future<void>.delayed(const Duration(seconds: 1));
              expect(saved, isNull, reason: 'the save waits');
            }
            if (undone && step == RestoreStep.voicesSwapped) throw _diskFull;
          });
          await n.importBackup(zip);
          await save;
          final file = File(p.join(audio.path, 'Meanwhile.m4a'));
          expect(file.lengthSync(), 64);
          if (undone) {
            expect(n.state.requiresRestart, isFalse);
            expect((await db.getRecordingByAudioPath(file.path))?.id, saved);
            expect(await RecordingJournal.entries(), isEmpty);
          } else {
            expect((n.state.error, n.state.requiresRestart), (null, true));
            expect(saved, isA<StateError>());
            db = AppDatabase();
            expect(await recoverInterruptedRecordings(db, activePath: () => null, probeDurationMs: (_) async => 1), 1);
            expect((await db.getRecordingByAudioPath(file.path))?.title, recoveredTitle('Meanwhile'));
          }
        });
      }

      test('still running when the restore is undone: its note stays', () async {
        final n = notifier(onStep: (step) async {
          if (step == RestoreStep.paused) await recorder.startRecording(title: 'Meanwhile');
          if (step == RestoreStep.voicesSwapped) throw _diskFull;
        });
        await n.importBackup(zip);
        expect((await RecordingJournal.entries()).single.title, 'Meanwhile');
        await recorder.cancelRecording();
      });
    });
  });

  group('a library that can’t be read', () {
    late List<int> good;
    File file() => File(p.join(docs.path, AppDatabase.fileName));

    Future<void> damage() async {
      good = await file().readAsBytes();
      await file().writeAsBytes(List.filled(8192, 7));
    }

    test('from the start: the backup replaces it, and no audio is deleted', () async {
      await db.close();
      await damage();
      db = AppDatabase();
      final n = notifier(blocker: () => BackupService.restoreBlocker(db, recording: false));
      await n.importBackup(zip);
      expect((n.state.error, n.state.blocked, n.state.requiresRestart), (null, null, true));
      db = AppDatabase();
      expect((await db.getAllRecordings()).map((r) => r.id).toSet(), {'a', 'b', 'c'});
      expect(files(audio), containsAll(['Interview.m4a', 'Weekly sync.m4a']));
      expectNoLeftovers();
    });

    test('only at the end: the restore stops, nothing changes', () async {
      final n = notifier(onStep: (step) async {
        if (step == RestoreStep.paused) await damage();
      });
      await n.importBackup(zip);
      expect(n.state.error, contains('could not be read again'));
      expect(n.state.requiresRestart, isFalse);
      await file().writeAsBytes(good);
      await expectLibrary(db, before);
      expectNoLeftovers();
    });

    group('only at the start', () {
      setUp(() async {
        await db.update(db.recordings).write(RecordingsCompanion(createdAt: Value(DateTime(2026, 11, 2))));
        await db.close();
      });

      test('the backup replaces it, and no audio is deleted', () async {
        final n = notifier();
        await n.importBackup(zip);
        expect((n.state.error, n.state.requiresRestart), (null, true));
        expect(files(audio), contains('Interview.m4a'));
        expectNoLeftovers();
      });

      test('a recording made since: the restore stops', () async {
        final n = notifier(onStep: (step) async {
          if (step != RestoreStep.prepared) return;
          final other = AppDatabase();
          await seedRecording(other, 'late', title: 'Late', createdAt: DateTime.now());
          await other.close();
        });
        await n.importBackup(zip);
        expect(n.state.blocked?.title, _newRecording);
        db = AppDatabase();
        expect((await db.getAllRecordings()).map((r) => r.id).toSet(), {'a', 'new', 'late'});
        expectNoLeftovers();
      });
    });
  });

  test('two recordings of one name, one without audio in the backup: each keeps a file of its own', () async {
    for (final r in await db.getAllRecordings()) {
      await db.deleteRecording(r.id);
    }
    final gone = p.join(audio.path, 'Standup.m4a');
    await seedRecording(db, 'no-audio', title: 'Standup', audioPath: gone);
    await seedRecording(db, 'audio', title: 'standup', audioPath: await audioFile('x.m4a', [5, 5]));
    await db.customStatement('PRAGMA journal_mode = DELETE');
    final own = await File(await const BackupService().exportBackup(db)).copy(p.join(root.path, 'own.zip'));
    await File(p.join(audio.path, 'x.m4a')).delete();
    final n = notifier();
    await n.importBackup(own.path);
    expect((n.state.error, n.state.requiresRestart), (null, true));
    db = AppDatabase();
    expect((await db.getRecording('no-audio'))!.audioFilePath, gone);
    final path = (await db.getRecording('audio'))!.audioFilePath;
    expect(path.toLowerCase(), isNot(gone.toLowerCase()));
    expect(File(path).readAsBytesSync(), [5, 5]);
  });

  test('a note cut off in the middle of a letter: the files noted before it are still deleted', () async {
    final copy = await audioFile('Copy.m4a', [1, 2]);
    final folder = await Directory(p.join(docs.path, RestoreSwap.folderName)).create();
    final cut = utf8.encode('{"path":"holo/é');
    await File(p.join(folder.path, 'copied_audio.jsonl'))
        .writeAsBytes([...utf8.encode('{"path":"holo/Copy.m4a","size":2}\n'), ...cut.take(cut.length - 1)]);
    await BackupService.finishInterruptedRestore();
    expect(File(copy).existsSync(), isFalse);
    await expectLibrary(db, before);
    expectNoLeftovers();
  });

  group('holo is closed in the middle', () {
    for (final step in RestoreStep.values.where((s) => s != RestoreStep.undoing)) {
      test('at ${step.name}: the next start opens a whole library', () async {
        final reached = Completer<void>();
        unawaited(notifier(onStep: (s) {
          if (s != step) return Future.value();
          if (!reached.isCompleted) reached.complete();
          return Completer<void>().future; // never goes on
        }).importBackup(zip));
        await reached.future;
        // Not holo's: a clean-up leaves these alone.
        final foreign = [
          File(p.join(docs.path, 'holo.sqlite.mine')),
          File(p.join(audio.path, 'Team call (7).m4a')),
        ];
        for (final f in foreign) {
          f.writeAsStringSync('mine');
        }

        await BackupService.finishInterruptedRestore();
        for (final f in foreign) {
          expect(f.readAsStringSync(), 'mine');
          f.deleteSync();
        }
        db = AppDatabase();
        await expectLibrary(db, step == RestoreStep.finished ? restored : before);
        expectNoLeftovers();
      });
    }

    test('while the old library is put back: the next start finishes that', () async {
      final reached = Completer<void>();
      unawaited(notifier(onStep: (s) async {
        if (s == RestoreStep.voicesSwapped) throw _diskFull;
        if (s != RestoreStep.undoing) return;
        reached.complete();
        await Completer<void>().future;
      }).importBackup(zip));
      await reached.future;
      await BackupService.finishInterruptedRestore();
      db = AppDatabase();
      await expectLibrary(db, before);
      expectNoLeftovers();
    });

    test('a start with nothing to finish touches nothing', () async {
      await BackupService.finishInterruptedRestore();
      await expectLibrary(db, before);
    });
  });

  test('the old library can’t be put back: the error asks for a restart, and the next start puts it back', () async {
    final n = notifier(onStep: (s) async {
      if (s == RestoreStep.voicesSwapped || s == RestoreStep.undoing) throw _diskFull;
    });
    await n.importBackup(zip);
    expect((n.state.error != null, n.state.requiresRestart), (true, true));

    // Another restore doesn't run over it.
    final second = notifier();
    await second.importBackup(zip);
    expect((second.state.error != null, second.state.requiresRestart), (true, true));

    await BackupService.finishInterruptedRestore();
    db = AppDatabase();
    await expectLibrary(db, before);
    expectNoLeftovers();
  });

  testWidgets('its dialog never says that nothing was changed, and offers Restart holo', (tester) async {
    Future<void> show(BackupState state) =>
        tester.pumpWidget(testApp(Scaffold(body: BackupProgressDialog(state: state, restoring: true, onDismiss: () {}))));
    await show(const BackupState(error: 'x', requiresRestart: true));
    expect(find.text('Couldn’t restore'), findsOneWidget);
    expect(find.text(AppText.restoreNotUndone('Restart holo')), findsOneWidget);
    expect(find.textContaining('Nothing was changed'), findsNothing);
    expect(find.text('Restart holo'), findsOneWidget);
    expect(find.text('OK'), findsNothing);
    await show(const BackupState(error: 'x'));
    expect(find.textContaining('Nothing was changed'), findsOneWidget);
    expect(find.text('OK'), findsOneWidget);
  });

  group('free space', () {
    test('too little: refused before anything is written, with the size it needs', () async {
      final steps = <RestoreStep>[];
      final n = notifier(freeBytes: 1000, onStep: (s) async => steps.add(s));
      await n.importBackup(zip);
      expect(n.state.error, contains('free'));
      expect(BackupProgressDialog.cleanError(n.state.error!), isNot(startsWith('Exception')));
      expect(steps, isEmpty);
      await expectLibrary(db, before);
      expectNoLeftovers();
    });

    test('audio already on the phone isn’t counted: the same library fits in little space', () async {
      await db.deleteRecording('new');
      final big = await audioFile('Long talk.m4a', List.filled(3 << 20, 5));
      await seedRecording(db, 'long', title: 'Long talk', audioPath: big);
      await db.customStatement('PRAGMA journal_mode = DELETE');
      final same = await File(await const BackupService().exportBackup(db)).copy(p.join(root.path, 'same.zip'));
      final n = notifier(freeBytes: 2 << 20);
      await n.importBackup(same.path);
      expect((n.state.error, n.state.requiresRestart), (null, true));
      expect(File(big).lengthSync(), 3 << 20);

      // The same file deleted: now it has to be copied, and doesn't fit.
      db = AppDatabase();
      await File(big).delete();
      final refused = notifier(freeBytes: 2 << 20);
      await refused.importBackup(same.path);
      expect(refused.state.error, isNotNull);
      expect((await db.getAllRecordings()).map((r) => r.id).toSet(), {'a', 'long'});
    });

    test('a phone that can’t say: the restore goes on', () async {
      final n = notifier(freeBytes: null);
      await n.importBackup(zip);
      expect((n.state.error, n.state.requiresRestart), (null, true));
      db = AppDatabase();
      await expectLibrary(db, restored);
    });
  });

  group('a phone model', () {
    LocalModelsState models(LocalModelPhase phase) => LocalModelsState(
          catalog: const <PhoneModelPack>[],
          jobs: {'x': LocalModelStatus(phase: phase)},
        );

    for (final phase in [LocalModelPhase.downloading, LocalModelPhase.checking]) {
      test('${phase.name}: the restore is refused and says what to do', () async {
        final n = notifier(
            blocker: () => BackupService.restoreBlocker(db, recording: false, downloadingModel: models(phase).isFetching));
        await n.importBackup(zip);
        expect((n.state.blocked?.title, n.state.blocked?.sub),
            ('Can’t restore while a phone model downloads', 'Wait until it’s done, or pause it in Settings › Local inference'));
        await expectLibrary(db, before);
      });
    }

    test('the Restore button’s own provider asks about it', () async {
      Future<BackupState> restoreWhile(LocalModelPhase phase) async {
        final c = dbContainer(db, [localModelsProvider.overrideWith((ref) => _Models(models(phase)))]);
        addTearDown(c.dispose);
        await c.read(backupProvider.notifier).importBackup(zip);
        return c.read(backupProvider);
      }

      final blocked = await restoreWhile(LocalModelPhase.downloading);
      expect(blocked.blocked?.title, AppText.restoreWhileModelDownloads);
      final paused = await restoreWhile(LocalModelPhase.paused);
      expect((paused.blocked, paused.error, paused.requiresRestart), (null, null, true));
      db = AppDatabase();
    });

    test('paused, or waiting for Wi-Fi: it doesn’t block', () async {
      for (final phase in [LocalModelPhase.paused, LocalModelPhase.waitingForWifi]) {
        expect(models(phase).isFetching, isFalse);
      }
      expect(await BackupService.restoreBlocker(db, recording: false), isNull);
    });
  });
}
