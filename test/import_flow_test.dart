// An audio import carries on by itself: it ends the same way when the page
// it was started on has closed, its files follow a folder renamed or deleted
// meanwhile, a full phone is named as the cause, and an audio copy that was
// cut off is never sent.
import 'dart:async';
import 'dart:convert' show Encoding;
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart' show PlatformFile;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/folder_moves.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/services/audio_import_service.dart';
import 'package:holo/features/home/widgets/import_flow.dart';
import 'package:holo/features/library/providers/library_filter_provider.dart';
import 'package:holo/features/library/services/folder_service.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

import 'support/app_harness.dart';
import 'support/audio_tools_fakes.dart';
import 'support/fake_http.dart';
import 'support/fakes.dart';
import 'support/phone_ai_fakes.dart' show FakeServiceBackend;
import 'support/platform_mocks.dart';

const _channel = MethodChannel('holo/hotkey');

/// Only notes what would be transcribed.
class _Transcriptions extends BackgroundTranscriptionManager {
  _Transcriptions(super.ref);
  final started = <String>[];

  @override
  Future<void> startTranscription(String recordingId, {List<String>? voiceProfileIds, String? model}) async =>
      started.add(recordingId);
}

/// Each length read (the last step of an import) waits for its [gates] entry.
class _GatedAudio extends FakeAudioTools {
  final reached = StreamController<String>.broadcast();
  final gates = <String, Completer<void>>{};

  @override
  Future<int?> durationMs(String path, {Duration? timeout}) async {
    reached.add(p.basename(path));
    await gates[p.basename(path)]?.future;
    return 5000;
  }
}

/// The .mp3 files under [dir] take one block, then the phone is full.
final class _FullPhone extends IOOverrides {
  _FullPhone(this.dir);
  final String dir;

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return p.isWithin(dir, path) && p.extension(path) == '.mp3' ? _FullFile(file) : file;
  }
}

/// Runs [work] while holo looks for a free file name, the last step before
/// an import's row is saved.
final class _DuringNameLookup extends IOOverrides {
  _DuringNameLookup(this.work);
  final Future<void> Function() work;

  @override
  Future<FileSystemEntityType> fseGetType(String path, bool followLinks) async {
    await work();
    return super.fseGetType(path, followLinks);
  }
}

class _FullFile implements File {
  _FullFile(this._file);
  final File _file;

  @override
  String get path => _file.path;
  @override
  Future<bool> exists() => _file.exists();
  @override
  Future<int> length() => _file.length();
  @override
  Future<File> delete({bool recursive = false}) async => await _file.delete() as File;
  @override
  IOSink openWrite({FileMode mode = FileMode.write, Encoding? encoding}) => IOSink(_FullDisk(_file));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FullDisk implements StreamConsumer<List<int>> {
  _FullDisk(this._file);
  final File _file;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await _file.writeAsBytes(await stream.first);
    throw FileSystemException('writeFrom failed', _file.path, const OSError('No space left on device', 28));
  }

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final http = useFakeHttp();
  late Directory root;
  late Directory store;
  late AppDatabase db;
  late _GatedAudio audio;
  late void Function() undoAudio;
  late Completer<List<Object?>?> picked;

  setUp(() async {
    root = (await mockAppDirs('import_flow_')).$1;
    store = await Directory(p.join(root.path, 'store')).create();
    http.reset();
    mockStorage(prefs: {
      PrefKeys.storageFolder: store.path,
      PrefKeys.autoTranscribe: true,
      PrefKeys.dataUseConsent: true,
      PrefKeys.customFolders: ['Work'],
    }, keys: {'openai_api_key': 'sk-import'});
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = FakeServiceBackend();
    BackgroundWorkKeeper.stopGrace = Duration.zero;
    db = memoryDb();
    undoAudio = useAudioTools(audio = _GatedAudio());
    picked = Completer();
    messenger.setMockMethodCallHandler(_channel, (call) async => call.method == 'pickDocuments' ? picked.future : null);
  });

  tearDown(() async {
    undoAudio();
    messenger.setMockMethodCallHandler(_channel, null);
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
    if (await root.exists()) await root.delete(recursive: true);
  });

  /// Picker copies as the native side leaves them.
  List<Object?> copies(List<String> names) => [
        for (final (i, name) in names.indexed)
          () {
            final f = File(p.join(root.path, 'cache', 'picked', '$i', name))
              ..createSync(recursive: true)
              ..writeAsBytesSync([1, 2, 3, 4]);
            return {'path': f.path, 'name': name, 'size': 4};
          }(),
      ];

  late ProviderContainer container;
  late GoRouter router;

  /// Home with the Library page over it; its button imports.
  Future<Future<void> Function()> openLibrary(WidgetTester tester) async {
    late Future<void> Function() import;
    router = GoRouter(initialLocation: '/', routes: [
      GoRoute(path: '/', builder: (_, _) => const Text('Home')),
      GoRoute(
        path: '/library',
        builder: (_, _) => Consumer(builder: (context, ref, _) {
          import = () => runAudioImport(context, ref);
          return const Text('Library');
        }),
      ),
      GoRoute(path: '/transcript/:id', builder: (_, s) => Text('Recording ${s.pathParameters['id']}')),
    ]);
    addTearDown(router.dispose);
    final net = FakeConnectivity();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        connectivitySourceProvider.overrideWithValue(net),
        backgroundTranscriptionProvider.overrideWith(_Transcriptions.new),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    container = ProviderScope.containerOf(tester.element(find.text('Home')));
    await tester.runAsync(() => container.read(settingsProvider.future));
    unawaited(router.push('/library'));
    await tester.pumpAndSettle();
    return import;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
    await tester.runAsync(db.close);
  }

  List<String> transcribed() => (container.read(backgroundTranscriptionProvider.notifier) as _Transcriptions).started;
  List<HoloToast> toasts() => container.read(glassToastsProvider).toasts;

  /// Waits for [work] while frames go on: a database write can wait for them
  /// when the folder list watches the recordings.
  Future<void> finish(WidgetTester tester, Future<void> work) async {
    var isDone = false;
    unawaited(work.whenComplete(() => isDone = true));
    for (var i = 0; i < 500 && !isDone; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 2));
    }
    expect(isDone, isTrue);
  }

  Future<void> leaveLibrary(WidgetTester tester) async {
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsNothing);
  }

  testWidgets('the page closes while the file is copied: the toast, Open and the transcription still come',
      (tester) async {
    final import = await openLibrary(tester);
    final gate = audio.gates['Lecture 4.mp3'] = Completer<void>();
    late Future<void> done;
    await tester.runAsync(() async {
      final copying = audio.reached.stream.first;
      done = import();
      picked.complete(copies(['Lecture 4.mp3', 'memo.amr']));
      await copying;
    });
    await leaveLibrary(tester);
    await tester.runAsync(() async {
      gate.complete();
      await done;
    });

    final row = (await tester.runAsync(() => db.select(db.recordings).get()))!.single;
    expect(transcribed(), [row.id]);
    expect(toasts().map((t) => t.message), containsAll(['Imported “Lecture 4.mp3”', 'Can’t import “memo.amr”']));
    toasts().firstWhere((t) => t.action != null).action!.onPressed();
    await tester.pumpAndSettle();
    expect(find.text('Recording ${row.id}'), findsOneWidget);
    await close(tester);
  });

  /// Imports Lecture 4.mp3 and does [meanwhile] with its row while the copy
  /// is being finished.
  Future<Recording> importWhile(WidgetTester tester, Future<void> Function(Recording row) meanwhile) async {
    final import = await openLibrary(tester);
    final gate = audio.gates['Lecture 4.mp3'] = Completer<void>();
    late Future<void> done;
    await tester.runAsync(() async {
      final copying = audio.reached.stream.first;
      done = import();
      picked.complete(copies(['Lecture 4.mp3']));
      await copying;
    });
    late final Recording row;
    await finish(tester, () async {
      row = (await db.select(db.recordings).get()).single;
      await meanwhile(row);
    }());
    gate.complete();
    await finish(tester, done);
    return row;
  }

  testWidgets('deleted while it is copied, Undo still offered: not transcribed, and Undo leaves it so', (tester) async {
    final row = await importWhile(tester, (row) async => container.read(deletesWaitingForUndoProvider).add(row.id));
    expect(transcribed(), isEmpty);
    container.read(deletesWaitingForUndoProvider).remove(row.id);
    final now = (await tester.runAsync(() => db.getRecording(row.id)))!;
    expect((now.jobStatus, now.isTranscribed), (JobStatus.idle, false));
    await close(tester);
  });

  for (final isFileLeft in [true, false]) {
    testWidgets('deleted for good while it is copied (${isFileLeft ? 'the copy is still there' : 'its file too'}): '
        'the copy goes and nothing is said', (tester) async {
      await importWhile(tester, (row) async {
        await db.deleteRecording(row.id);
        if (!isFileLeft) await File(row.audioFilePath).delete();
      });
      expect(store.listSync(), isEmpty);
      expect(toasts(), isEmpty);
      expect(transcribed(), isEmpty);
      expect(await tester.runAsync(() => db.select(db.recordings).get()), isEmpty);
      await close(tester);
    });
  }

  testWidgets('the page closes behind the open picker: the picked files are imported', (tester) async {
    final import = await openLibrary(tester);
    container.read(libraryFilterProvider.notifier).setFolder('Work');
    late Future<void> done;
    await tester.runAsync(() async {
      done = import();
      await Future<void>.delayed(const Duration(milliseconds: 5));
    });
    // The folder is the one open at the tap, not the one shown later.
    container.read(libraryFilterProvider.notifier).setFolder(null);
    await leaveLibrary(tester);
    await tester.runAsync(() async {
      picked.complete(copies(['Lecture 4.mp3']));
      await done;
    });
    final row = (await tester.runAsync(() => db.select(db.recordings).get()))!.single;
    expect((row.title, row.folder, row.jobStatus), ('Lecture 4', 'Work', JobStatus.idle));
    expect(transcribed(), [row.id]);
    await close(tester);
  });

  for (final (what, change, folder) in [
    ('renamed', (FolderNotifier f) => f.rename('Work', 'Office'), 'Office'),
    ('deleted', (FolderNotifier f) => f.delete('Work', moveToDefault: true), 'Default'),
  ]) {
    testWidgets('the folder is $what between two files: both end in $folder', (tester) async {
      final import = await openLibrary(tester);
      container.read(libraryFilterProvider.notifier).setFolder('Work');
      final gate = audio.gates['One.mp3'] = Completer<void>();
      late Future<void> done;
      await tester.runAsync(() async {
        final copying = audio.reached.stream.first;
        done = import();
        picked.complete(copies(['One.mp3', 'Two.mp3']));
        await copying;
      });
      await finish(tester, change(container.read(folderProvider.notifier)));
      gate.complete();
      await finish(tester, done);
      final rows = (await tester.runAsync(() => db.select(db.recordings).get()))!;
      expect({for (final r in rows) r.title: r.folder}, {'One': folder, 'Two': folder});
      await close(tester);
    });
  }

  testWidgets('a full phone: the toast and the row say so, and the half-written copy is gone', (tester) async {
    final import = await openLibrary(tester);
    await tester.runAsync(() => IOOverrides.runWithIOOverrides(() async {
          final done = import();
          picked.complete(copies(['Lecture 4.mp3']));
          await done;
        }, _FullPhone(store.path)));
    final toast = toasts().single;
    expect((toast.message, toast.sub, toast.kind), (
      'Not enough free space on this phone',
      'holo copies a file you pick before using it. Free up space, then pick it again.',
      ToastKind.error,
    ));
    final row = (await tester.runAsync(() => db.select(db.recordings).get()))!.single;
    expect((row.jobStatus, row.jobError), (
      JobStatus.failed,
      'Not enough free space on this phone. '
          'holo copies a file you pick before using it. Free up space, then pick it again.',
    ));
    expect(store.listSync(), isEmpty);
    expect(transcribed(), isEmpty);
    await close(tester);
  });

  for (final when in ['before', 'after']) {
    test('a rename just $when the row is saved: the file ends in the new folder', () async {
      final c = dbContainer(db);
      c.listen(folderProvider, (_, _) {});
      var folder = 'Work';
      c.listen(folderMoveProvider, (_, move) => folder = move!.to);
      late final renaming = c.read(folderProvider.notifier).rename('Work', 'Office');
      final source = File(p.join(root.path, 'source.mp3'))..writeAsBytesSync([1, 2, 3, 4]);
      final file = PlatformFile(name: 'Call.mp3', size: 4, path: source.path);
      final id = await IOOverrides.runWithIOOverrides(
        () => AudioImportService().importFile(file, db, folder: () {
          final now = folder;
          if (when == 'after') unawaited(renaming);
          return now;
        }),
        _DuringNameLookup(() async => when == 'before' ? await renaming : null),
      );
      await renaming;
      expect((await db.getRecording(id))!.folder, 'Office');
      c.dispose();
      await db.close();
    });
  }

  test('another failed copy keeps its own words', () async {
    addTearDown(db.close);
    final gone = PlatformFile(name: 'Call.mp3', size: 4, path: p.join(root.path, 'gone.mp3'));
    await expectLater(AudioImportService().importFile(gone, db), throwsA(isA<FileSystemException>()));
    final row = (await db.select(db.recordings).get()).single;
    expect(row.jobError, 'Couldn’t import “Call.mp3”. Check the file and try again.');
    expect(store.listSync(), isEmpty);
  });

  group('Retry on an import that failed sends nothing', () {
    Future<Recording> retry(Future<void> Function() seed) async {
      final net = FakeConnectivity();
      final c = dbContainer(db, [connectivitySourceProvider.overrideWithValue(net)]);
      await seed();
      final id = (await db.select(db.recordings).get()).single.id;
      final manager = c.read(backgroundTranscriptionProvider.notifier);
      await manager.retryTranscription(id);
      await manager.getTask(id)?.future.timeout(const Duration(seconds: 10));
      await pumpEventQueue();
      final row = (await db.getRecording(id))!;
      expect(http.requests, isEmpty);
      expect(await db.getAllUsageLogs(), isEmpty);
      c.dispose();
      await net.close();
      await db.close();
      return row;
    }

    Future<void> interrupted(List<int>? copied) async {
      final path = p.join(store.path, 'Call.mp3');
      if (copied != null) await File(path).writeAsBytes(copied);
      await db.insertRecording(RecordingsCompanion.insert(
          id: 'a', title: 'Call', audioFilePath: path, fileSize: const Value(4)));
      await db.markJobRunning('a', JobStatus.importing);
      await db.markInterruptedJobs();
    }

    test('holo was closed mid-copy: the cut-off copy is refused, with the reason', () async {
      final row = await retry(() => interrupted([1, 2]));
      expect((row.jobStatus, row.jobError), (
        JobStatus.failed,
        'holo was closed while importing this file, so its audio is cut off. '
            'Delete this recording and import the file again.',
      ));
    });

    test('the copy is gone: the missing file is named', () async {
      final row = await retry(() => interrupted(null));
      expect((row.jobStatus, row.jobError), (JobStatus.failed, 'The audio file is missing from this phone.'));
    });
  });
}
