// holo 1.1.2 launch blocker (old-Android retest, seen on Android 16): Back on
// Home while recording ended MainActivity, the Flutter engine and the
// recorder; the audio was left out of the library. Now Back moves holo to the
// background, MainActivity is told a recording runs (it keeps its engine), and
// a recording cut off by a dead process is added back at the next start.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/unfinished_audio.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/library/services/folder_service.dart';
import 'package:holo/features/recording/providers/recording_provider.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/services/recording_host.dart';
import 'package:holo/features/recording/services/recording_journal.dart';

import 'screens/harness.dart';
import 'unfinished_audio_test.dart' show unfinishedM4a;
import 'support/app_harness.dart';
import 'support/seed.dart';
import 'support/platform_mocks.dart';

/// Microphone without hardware: writes a small file on stop.
class _FileAudio extends AudioRecorderService {
  String? _path;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<void> start(String path) async {
    _path = path;
    await File(path).writeAsBytes(List.filled(64, 1));
  }

  @override
  Future<String?> stop() async => _path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('the recording note (RecordingJournal) and the activity flag', () {
    late Directory docs;
    late AppDatabase db;
    late ProviderContainer container;
    late List<bool> hostFlags;
    late FakeForegroundTask fgs;

    setUp(() async {
      docs = await Directory.systemTemp.createTemp('rec_survives_');
      SharedPreferences.setMockInitialValues({});
      hostFlags = [];
      RecordingHost.send = (active) async => hostFlags.add(active);
      await BackgroundWorkKeeper.resetForTest();
      BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
      BackgroundWorkKeeper.stopGrace = Duration.zero;
      fgs = FakeForegroundTask()..install();
      messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => docs.path);
      messenger.setMockMethodCallHandler(const MethodChannel('home_widget'), (call) async => true);
      // just_audio (the stop's duration probe): an inert player reporting 5 s.
      mockJustAudio(duration: const Duration(seconds: 5));
      db = memoryDb();
      container = dbContainer(db, [
        audioRecorderServiceProvider.overrideWithValue(_FileAudio()),
      ]);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
      fgs.uninstall();
      for (final c in [justAudioChannel, const MethodChannel('plugins.flutter.io/path_provider'), const MethodChannel('home_widget')]) {
        messenger.setMockMethodCallHandler(c, null);
      }
      await docs.delete(recursive: true);
    });

    test('noted from the start until its row is saved; MainActivity told it runs, then that it ended', () async {
      final rec = container.read(headlessRecordingProvider.notifier);
      expect(await rec.startRecording(), isTrue);
      final path = container.read(headlessRecordingProvider).recordingPath!;
      expect((await RecordingJournal.entries()).single.path, path);
      expect(hostFlags, [true]);

      final id = await rec.stopRecording();
      expect(id, isNotNull);
      expect(await RecordingJournal.entries(), isEmpty, reason: 'saved: nothing left to recover');
      expect(hostFlags, [true, false], reason: 'idle only after the row is saved');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });

    test('discarded: the note goes with the file', () async {
      final rec = container.read(headlessRecordingProvider.notifier);
      await rec.startRecording();
      await rec.cancelRecording();
      expect(await RecordingJournal.entries(), isEmpty);
      expect(hostFlags, [true, false]);
    });

    group('the folder it goes into', () {
      late HeadlessRecordingController rec;
      late FolderNotifier folders;
      String folder() => container.read(headlessRecordingProvider).folder;
      Future<String> noted() async => (await RecordingJournal.entries()).single.folder;

      Future<void> begin() async {
        rec = container.read(headlessRecordingProvider.notifier);
        folders = container.read(folderProvider.notifier);
        await folders.create('Work');
        await rec.startRecording(folder: 'Work');
      }

      test('renamed meanwhile: the recording and its note get the new name', () async {
        await begin();
        await folders.rename('Work', 'Office');
        await pumpEventQueue();
        expect((folder(), await noted()), ('Office', 'Office'));
        final id = await rec.stopRecording();
        expect((await db.getRecording(id!))!.folder, 'Office');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });

      test('deleted meanwhile: Default, but only once the delete can’t be undone', () async {
        await begin();
        final undone = folders.deletePending('Work');
        await pumpEventQueue();
        expect((folder(), await noted()), ('Work', 'Work'));
        undone.undo();
        await pumpEventQueue();
        expect((folder(), await noted()), ('Work', 'Work'));

        await folders.deletePending('Work').commit();
        await pumpEventQueue();
        expect((folder(), await noted()), ('Default', 'Default'));
        final id = await rec.stopRecording();
        expect((await db.getRecording(id!))!.folder, 'Default');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });

      test('another folder renamed: nothing changes', () async {
        await begin();
        await folders.create('Gym');
        await folders.rename('Gym', 'Fitness');
        await pumpEventQueue();
        expect((folder(), await noted()), ('Work', 'Work'));
        await rec.cancelRecording();
      });
    });

    test('a process that died mid-recording: the next start adds its audio as "(recovered)"', () async {
      final rec = container.read(headlessRecordingProvider.notifier);
      await rec.startRecording(folder: 'Work');
      final path = container.read(headlessRecordingProvider).recordingPath!;
      final title = container.read(headlessRecordingProvider).title;

      // The process dies: a new run with an idle recorder and the note left.
      final added = await recoverInterruptedRecordings(db, activePath: () => null, probeDurationMs: (_) async => 0);
      expect(added, 1);
      final rows = await db.select(db.recordings).get();
      final r = rows.single;
      expect((r.title, r.folder, r.audioFilePath, r.fileSize), (recoveredTitle(title), 'Work', path, 64));
      expect(r.durationMs, 0, reason: 'a file cut off without its index: length unknown, kept anyway');
      expect(await RecordingJournal.entries(), isEmpty);

      // Once only.
      expect(await recoverInterruptedRecordings(db, activePath: () => null, probeDurationMs: (_) async => 0), 0);
      expect(await db.select(db.recordings).get(), hasLength(1));
    });

    test('a title typed or a folder picked mid-recording is what the recovered row gets', () async {
      final rec = container.read(headlessRecordingProvider.notifier);
      await rec.startRecording();
      final path = container.read(headlessRecordingProvider).recordingPath!;
      rec.updateTitle('Budget review');
      rec.updateFolder('Work');
      await pumpEventQueue();
      final note = (await RecordingJournal.entries()).single;
      expect((note.path, note.title, note.folder), (path, 'Budget review', 'Work'));

      expect(await recoverInterruptedRecordings(db, activePath: () => null, probeDurationMs: (_) async => 0), 1);
      final r = (await db.select(db.recordings).get()).single;
      expect((r.title, r.folder), ('Budget review (recovered)', 'Work'));
    });
  });

  group('recoverInterruptedRecordings', () {
    late Directory dir;
    late AppDatabase db;

    Future<String> note(String name, {List<int>? bytes}) async {
      final path = '${dir.path}/$name';
      if (bytes != null) await File(path).writeAsBytes(bytes);
      await RecordingJournal.add(
        InProgressRecording(path: path, title: name, folder: 'Default', startedAt: DateTime(2026, 11, 13, 9)),
      );
      return path;
    }

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('rec_recover_');
      SharedPreferences.setMockInitialValues({});
      db = memoryDb();
    });

    tearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });

    Future<int> recover({String? active}) =>
        recoverInterruptedRecordings(db, activePath: () => active, probeDurationMs: (_) async => 4200);

    test('the recording running now (started at launch from the widget) is never taken for a lost one', () async {
      final live = await note('live.m4a', bytes: [1, 2, 3]);
      expect(await recover(active: live), 0);
      expect(await db.select(db.recordings).get(), isEmpty);
      expect((await RecordingJournal.entries()).single.path, live, reason: 'still noted for its own stop');
    });

    test('a file that is gone or empty: dropped, no row', () async {
      await note('gone.m4a');
      await note('empty.m4a', bytes: const []);
      expect(await recover(), 0);
      expect(await db.select(db.recordings).get(), isEmpty);
      expect(await RecordingJournal.entries(), isEmpty);
    });

    test('saved just before the process died (row exists): no duplicate', () async {
      final path = await note('saved.m4a', bytes: [1]);
      await seedRecording(db, 'r1', title: 'Saved', audioPath: path);
      expect(await recover(), 0);
      expect(await db.select(db.recordings).get(), hasLength(1));
      expect(await RecordingJournal.entries(), isEmpty);
    });

    test('only noted files: other audio in the folder (a shared Music/) is never imported', () async {
      await File('${dir.path}/someone_elses_song.m4a').writeAsBytes([9, 9, 9]);
      final mine = await note('mine.m4a', bytes: [1, 2]);
      expect(await recover(), 1);
      final r = (await db.select(db.recordings).get()).single;
      expect((r.audioFilePath, r.durationMs, r.title), (mine, 4200, 'mine.m4a (recovered)'));
    });

    test('cut off before Android wrote its index: kept, shown as failed with the reason, never probed', () async {
      await note('cut.m4a', bytes: unfinishedM4a());
      var probed = false;
      final added = await recoverInterruptedRecordings(db, activePath: () => null, probeDurationMs: (_) async {
        probed = true;
        return 4200;
      });
      expect(added, 1);
      final r = (await db.select(db.recordings).get()).single;
      expect((r.title, r.durationMs, r.jobStatus, r.jobError), ('cut.m4a (recovered)', 0, JobStatus.failed, unfinishedAudioMessage));
      expect(probed, isFalse);
    });

    test('a finished file is recovered as a normal, untranscribed row', () async {
      await note('ok.m4a', bytes: [1, 2, 3]);
      await recover();
      final r = (await db.select(db.recordings).get()).single;
      expect((r.jobStatus, r.jobError), (JobStatus.idle, null));
    });

    test('a broken note in prefs is ignored', () async {
      SharedPreferences.setMockInitialValues({PrefKeys.recordingsInProgress: ['{not json']});
      expect(await recover(), 0);
    });
  });

  group('Back on Home while recording', () {
    late List<String> calls;

    setUp(() {
      calls = [];
      RecordingHost.toBackground = () async => calls.add('background');
    });

    testWidgets('goes to the background, like Home, and keeps recording', (tester) async {
      final h = await ScreenHarness.pump(
        tester,
        theme: HoloThemeId.light,
        recording: const HeadlessRecordingState(status: HeadlessRecordingStatus.recording, title: 'Standup'),
      );
      await h.settle(300);
      final popped = await tester.binding.handlePopRoute();
      await h.settle(300);
      expect(popped, isTrue, reason: 'handled in holo: the activity is not finished');
      expect(calls, ['background']);
      expect(h.recorder.state.isActive, isTrue);
      await ScreenHarness.finish(tester);
    });

    testWidgets('not recording: Back leaves holo as before (no move to the background)', (tester) async {
      final h = await ScreenHarness.pump(tester, theme: HoloThemeId.light);
      await h.settle(300);
      await tester.binding.handlePopRoute();
      await h.settle(300);
      expect(calls, isEmpty);
      await ScreenHarness.finish(tester);
    });
  });
}
