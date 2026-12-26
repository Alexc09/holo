// Restore while the native side is still copying the picked backup into
// holo's cache (a 440 MB zip takes a while, with nothing on screen yet).
// The picker answers only once the copy is complete, so a restore never
// reads a half-copied file; meanwhile a second tap on Restore says why it
// can't start (it used to open a second picker, and its restore could reset
// and run over the first), and a backup export's cache sweep leaves the copy
// alone (it used to delete every picked .zip, the one being written too).
// A cut-off backup fails to restore and keeps the current data.
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/device_storage.dart';
import 'package:holo/core/services/document_picker.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/backup/providers/backup_provider.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/recording/services/widget_toggle_service.dart';
import 'package:holo/features/settings/screens/storage_page.dart';

import 'support/app_harness.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart';

const _channel = MethodChannel('holo/hotkey');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> picks;
  late Completer<Object?> copy;
  late int cancels;
  // [stopOnCancel]: the native copy stops at Cancel and deletes what it wrote
  // (MainActivity answers CANCELLED); false: it had already finished.
  void mockPicker({bool stopOnCancel = true}) {
    picks = [];
    cancels = 0;
    copy = Completer<Object?>();
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'cancelPickCopy') {
        cancels++;
        if (stopOnCancel && !copy.isCompleted) {
          copy.completeError(PlatformException(code: 'CANCELLED', message: 'The copy was cancelled'));
        }
        return null;
      }
      if (call.method != 'pickDocuments') return null;
      picks.add(call);
      return copy.future;
    });
  }

  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  group('the copy itself', () {
    late Directory root;
    late Directory cache;
    setUp(() async {
      (root, _, cache) = await mockAppDirs('restore_copy_');
      mockPicker();
    });
    tearDown(() => root.delete(recursive: true));

    test('the path is handed out only once the copy is complete; busy until then', () async {
      final zip = File(p.join(cache.path, DocumentPicker.folderName, '1', 'holo_backup.zip'))
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2]); // half written
      var done = false;
      final pick = DocumentPicker.pickOne(mimeTypes: ['application/zip']).then((f) {
        done = true;
        return f;
      });
      await Future<void>.delayed(Duration.zero);
      expect(DocumentPicker.busy, isTrue);
      expect(done, isFalse, reason: 'no path while the copy runs');

      // An export started meanwhile sweeps the cache: the copy being written stays.
      await BackupService.deleteStaleBackups();
      expect(zip.existsSync(), isTrue);

      zip.writeAsBytesSync([1, 2, 3, 4]);
      copy.complete([
        {'path': zip.path, 'name': 'holo_backup.zip', 'size': 4},
      ]);
      final picked = await pick;
      expect(DocumentPicker.busy, isFalse);
      expect(picked!.path, zip.path);
      expect(picked.size, 4);

      // Handed to a restore and not yet discarded: the sweep keeps it too.
      await BackupService.deleteStaleBackups();
      expect(zip.existsSync(), isTrue);
      await DocumentPicker.discard(zip.path);
      expect(zip.existsSync(), isFalse);
    });

    test('a failed copy ends busy and hands out nothing', () async {
      final pick = DocumentPicker.pickOne();
      await Future<void>.delayed(Duration.zero);
      expect(DocumentPicker.busy, isTrue);
      copy.completeError(PlatformException(code: 'COPY_FAILED', message: 'No space left on device'));
      expect(await pick, isNull);
      expect(DocumentPicker.busy, isFalse);
    });

    test('Cancel after the copy had finished: the pick hands out nothing and deletes the copy', () async {
      mockPicker(stopOnCancel: false);
      final zip = File(p.join(cache.path, DocumentPicker.folderName, '2', 'big.zip'))
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      var copying = 0;
      final pick = DocumentPicker.pickOne(mimeTypes: ['application/zip'], onCopying: () => copying++);
      await Future<void>.delayed(Duration.zero);
      DocumentPicker.handleNativeCall(const MethodCall('onPickCopying', {'total': 3}));
      expect(copying, 1);
      expect(DocumentPicker.copying.value, (copied: 0, total: 3));
      await DocumentPicker.cancelCopy();
      copy.complete([
        {'path': zip.path, 'name': 'big.zip', 'size': 3},
      ]);
      expect(await pick, isNull);
      expect(cancels, 1);
      expect(zip.existsSync(), isFalse);
      expect(DocumentPicker.copying.value, isNull);
      expect(DocumentPicker.busy, isFalse);
    });

    test('the native side\'s copy calls reach the picker through the channel\'s one handler', () async {
      WidgetToggleService().registerToggleHandler(() {});
      addTearDown(() => _channel.setMethodCallHandler(null));
      var copying = 0;
      final pick = DocumentPicker.pickOne(onCopying: () => copying++);
      await Future<void>.delayed(Duration.zero);
      Future<void> send(String method, Map<String, Object?> args) => messenger.handlePlatformMessage(
          _channel.name, const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)), (_) {});
      await send('onPickCopying', {'total': 10});
      await send('onPickProgress', {'copied': 4, 'total': 10});
      expect(copying, 1);
      expect(DocumentPicker.copying.value, (copied: 4, total: 10));
      copy.complete(null);
      expect(await pick, isNull);
      expect(DocumentPicker.copying.value, isNull);
    });

    test('with no pick running, the sweep still deletes old picked zips', () async {
      final old = File(p.join(cache.path, DocumentPicker.folderName, '9', 'old.zip'))
        ..createSync(recursive: true)
        ..writeAsBytesSync([1]);
      await BackupService.deleteStaleBackups();
      expect(old.existsSync(), isFalse);
    });
  });

  group('a cut-off backup file', () {
    late Directory root;
    late Directory docs;
    late AppDatabase db;
    setUp(() async {
      (root, docs, _) = await mockAppDirs('restore_cut_');
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase(File(await AppDatabase.databasePath())));
    });
    tearDown(() async {
      await db.close();
      await root.delete(recursive: true);
    });

    test('fails to restore, and the current recordings, audio and database stay', () async {
      final audio = await Directory(p.join(docs.path, 'holo')).create();
      final file = await File(p.join(audio.path, 'a.m4a')).writeAsBytes([1, 2, 3]);
      await seedRecording(db, 'a', title: 'Weekly sync', audioPath: file.path);
      final full = await File(await BackupService().exportBackup(db)).readAsBytes();
      final cut = await File(p.join(root.path, 'cut.zip')).writeAsBytes(full.sublist(0, full.length ~/ 2));
      await seedRecording(db, 'new', title: 'Since the backup', audioPath: file.path);

      final notifier = BackupNotifier(db, () async => null);
      await notifier.importBackup(cut.path);
      expect(notifier.state.error, isNotNull);
      expect(notifier.state.requiresRestart, isFalse);
      expect((await db.getAllRecordings()).map((r) => r.id).toSet(), {'a', 'new'}, reason: 'DB not replaced, still open');
      expect(file.readAsBytesSync(), [1, 2, 3]);
    });
  });

  testWidgets('Restore tapped again while the backup is still copying: a toast says why, no second picker; '
      'the restore runs once, after the copy', (tester) async {
    SharedPreferences.setMockInitialValues({});
    mockPicker();
    final db = memoryDb();
    await tester.pumpWidget(testApp(
      const StoragePage(),
      overrides: [
        databaseProvider.overrideWithValue(db),
        backupProvider.overrideWith((ref) => BackupNotifier(db, () async => null)),
        storageStatsProvider.overrideWith((ref) async => const StorageStats(recordingCount: 0, audioBytes: 0, databaseBytes: 0)),
        deviceStorageProvider.overrideWith((ref) async => null),
      ],
    ));
    await tester.pump();
    Future<void> tapRestore() async {
      await tester.scrollUntilVisible(find.text('Restore from backup'), 200, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.text('Restore from backup'));
      await tester.pump();
      await tester.tap(find.text('Restore from backup'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await tapRestore();
    await tester.tap(find.text('Choose backup file'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(picks, hasLength(1));
    expect(DocumentPicker.busy, isTrue);

    // The copy is still running: the second tap starts nothing.
    await tapRestore();
    final container = ProviderScope.containerOf(tester.element(find.byType(StoragePage)));
    final toasts = container.read(glassToastsProvider).toasts;
    expect(toasts.map((t) => (t.message, t.sub)), [('Still copying the file you picked', 'The restore starts once it’s copied')]);
    expect(find.text('Restore from a backup?'), findsNothing);
    expect(picks, hasLength(1));
    expect(container.read(backupProvider).isRunning, isFalse, reason: 'nothing read before the copy is done');

    // The copy finishes: the one restore starts with the finished file (gone
    // here, so it fails before anything changes).
    copy.complete([
      {'path': '/nowhere/holo_backup.zip', 'name': 'holo_backup.zip', 'size': 1},
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(DocumentPicker.busy, isFalse);
    expect(container.read(backupProvider).error, contains('Backup file not found'));
    expect(picks, hasLength(1));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
    await tester.runAsync(db.close);
  });

  testWidgets('a small file copied before the copy window has drawn: the window still closes', (tester) async {
    SharedPreferences.setMockInitialValues({});
    mockPicker();
    final db = memoryDb();
    await tester.pumpWidget(testApp(
      const StoragePage(),
      overrides: [
        databaseProvider.overrideWithValue(db),
        backupProvider.overrideWith((ref) => BackupNotifier(db, () async => null)),
        storageStatsProvider.overrideWith((ref) async => const StorageStats(recordingCount: 0, audioBytes: 0, databaseBytes: 0)),
        deviceStorageProvider.overrideWith((ref) async => null),
      ],
    ));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Restore from backup'), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Restore from backup'));
    await tester.pump();
    await tester.tap(find.text('Restore from backup'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Choose backup file'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // The copy starts and ends between two frames.
    DocumentPicker.handleNativeCall(const MethodCall('onPickCopying', {'total': 129}));
    copy.complete([
      {'path': '/nowhere/notes.zip', 'name': 'notes.zip', 'size': 129},
    ]);
    await tester.idle();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Copying the file you picked…'), findsNothing);
    final container = ProviderScope.containerOf(tester.element(find.byType(StoragePage)));
    expect(container.read(backupProvider).error, contains('Backup file not found'), reason: 'the restore itself ran');
    expect(find.text('Couldn’t restore'), findsOneWidget, reason: 'its own window is the one left open');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
    await tester.runAsync(db.close);
  });

  // QA 2026-12-14: a 1.2 GB file showed nothing for ~9 s after it was picked
  // (the copy into the cache), with no way to stop it.
  testWidgets('the copy shows from the moment the file is picked, and Cancel stops it with nothing changed',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    mockPicker();
    final db = memoryDb();
    await tester.pumpWidget(testApp(
      const StoragePage(),
      overrides: [
        databaseProvider.overrideWithValue(db),
        backupProvider.overrideWith((ref) => BackupNotifier(db, () async => null)),
        storageStatsProvider.overrideWith((ref) async => const StorageStats(recordingCount: 0, audioBytes: 0, databaseBytes: 0)),
        deviceStorageProvider.overrideWith((ref) async => null),
      ],
    ));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Restore from backup'), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Restore from backup'));
    await tester.pump();
    await tester.tap(find.text('Restore from backup'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Choose backup file'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(picks, hasLength(1));
    expect(find.text('Copying the file you picked…'), findsNothing, reason: 'the picker is still open');

    // Picked: MainActivity starts the copy and reports it.
    const total = 1200000000; // 1.2 GB, as the phone reports it
    DocumentPicker.handleNativeCall(const MethodCall('onPickCopying', {'total': total}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Copying the file you picked…'), findsOneWidget);
    DocumentPicker.handleNativeCall(const MethodCall('onPickProgress', {'copied': 300000000, 'total': total}));
    await tester.pump();
    expect(find.text('300 MB of 1.20 GB'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(cancels, 1);
    expect(find.text('Copying the file you picked…'), findsNothing);
    final container = ProviderScope.containerOf(tester.element(find.byType(StoragePage)));
    expect(container.read(glassToastsProvider).toasts.map((t) => (t.message, t.sub)),
        [('Restore cancelled', 'Nothing was changed')]);
    final backup = container.read(backupProvider);
    expect(backup.isRunning || backup.error != null || backup.requiresRestart, isFalse, reason: 'no restore ran');
    expect(DocumentPicker.busy, isFalse);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
    await tester.runAsync(db.close);
  });
}
