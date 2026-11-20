// Restore waits for a recording in progress and for imports and
// transcriptions (queued ones too): checked when Restore is tapped and again
// right before the database is replaced.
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
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/backup/providers/backup_provider.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/settings/screens/storage_page.dart';

import 'c3_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  const recording = RestoreBlockedException('Can’t restore while recording', 'Stop the recording first');

  Future<void> addRow(AppDatabase db, String id, JobStatus status) async {
    await db.insertRecording(RecordingsCompanion.insert(id: id, title: 'Weekly sync', audioFilePath: '/x/$id.m4a'));
    if (status != JobStatus.idle) await db.markJobRunning(id, status);
  }

  group('what blocks a restore', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
    tearDown(() => db.close());

    test('a recording in progress (or paused)', () async {
      await addRow(db, 'a', JobStatus.idle);
      final b = await BackupService.restoreBlocker(db, recording: true);
      expect((b!.title, b.sub), ('Can’t restore while recording', 'Stop the recording first'));
    });

    test('a transcription, running or queued (queued rows are marked transcribing)', () async {
      await addRow(db, 'a', JobStatus.transcribing);
      final b = await BackupService.restoreBlocker(db, recording: false);
      expect((b!.title, b.sub), ('Can’t restore while holo is transcribing', 'Try again when it’s done'));
    });

    test('an import', () async {
      await addRow(db, 'a', JobStatus.importing);
      final b = await BackupService.restoreBlocker(db, recording: false);
      expect((b!.title, b.sub), ('Can’t restore while holo is importing', 'Try again when it’s done'));
    });

    test('nothing running, or only failed jobs (a closed app\'s leftovers after start-up recovery): go', () async {
      await addRow(db, 'a', JobStatus.idle);
      await addRow(db, 'b', JobStatus.transcribing);
      await db.markInterruptedJobs();
      expect(await BackupService.restoreBlocker(db, recording: false), isNull);
    });
  });

  group('checked again right before the database is replaced', () {
    late Directory root;
    late Directory docs;
    late AppDatabase db;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('restore_guard_');
      docs = await Directory(p.join(root.path, 'docs')).create();
      final cache = await Directory(p.join(root.path, 'cache')).create();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => switch (call.method) {
          'getApplicationDocumentsDirectory' => docs.path,
          'getTemporaryDirectory' => cache.path,
          _ => null,
        },
      );
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase(File(await AppDatabase.databasePath())));
    });

    tearDown(() async {
      await db.close();
      await root.delete(recursive: true);
    });

    test('a recording started after the tap: the restore stops, nothing changes', () async {
      final audio = await Directory(p.join(docs.path, 'holo')).create();
      final file = await File(p.join(audio.path, 'a.m4a')).writeAsBytes([1, 2, 3]);
      await db.insertRecording(RecordingsCompanion.insert(id: 'a', title: 'Weekly sync', audioFilePath: file.path));
      final zip = await File(await BackupService().exportBackup(db)).copy(p.join(root.path, 'backup.zip'));
      await file.writeAsBytes([7]); // differs from the zip: a restore would replace it
      await db.insertRecording(RecordingsCompanion.insert(id: 'new', title: 'Since the backup', audioFilePath: file.path));

      var asked = 0;
      final notifier = BackupNotifier(db, () async {
        asked++;
        return recording;
      });
      await notifier.importBackup(zip.path);
      expect(asked, 1);
      expect(notifier.state.blocked, same(recording));
      expect(notifier.state.error, isNull);
      expect((await db.getAllRecordings()).map((r) => r.id).toSet(), {'a', 'new'}, reason: 'DB not replaced, still open');
      expect(Directory(audio.path).listSync().map((f) => p.basename(f.path)), ['a.m4a']);
      expect(file.readAsBytesSync(), [7]);
    });
  });

  testWidgets('tapping Restore while recording: a toast says why, no confirm, no picker', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final picks = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('holo/hotkey'), (call) async {
      picks.add(call);
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('holo/hotkey'), null));

    await tester.pumpWidget(c3App(
      const StoragePage(),
      overrides: [
        databaseProvider.overrideWithValue(db),
        backupProvider.overrideWith((ref) => BackupNotifier(db, () async => recording)),
        storageStatsProvider.overrideWith((ref) async => const StorageStats(recordingCount: 0, audioBytes: 0, databaseBytes: 0)),
        deviceStorageProvider.overrideWith((ref) async => null),
      ],
    ));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Restore from backup'), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Restore from backup')); // built in the cache extent, not yet on screen
    await tester.pump();
    await tester.tap(find.text('Restore from backup'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final toasts = ProviderScope.containerOf(tester.element(find.byType(StoragePage))).read(glassToastsProvider).toasts;
    expect(toasts.map((t) => (t.message, t.sub)), [('Can’t restore while recording', 'Stop the recording first')]);
    expect(find.text('Restore from a backup?'), findsNothing);
    expect(picks.where((c) => c.method == 'pickDocuments'), isEmpty);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
    await tester.runAsync(db.close);
  });
}
