import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/app_container.dart';
import 'package:path/path.dart' as p;

/// iPhone: the app's folder (`…/Data/Application/<UUID>/`) gets a new UUID on
/// every reinstall and update, so a saved audio path pointed into the old
/// folder and Transcribe again said "The audio file is missing from this
/// phone". The database rewrites such paths when it opens; Android paths are
/// never touched.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const oldId = '11111111-2222-3333-4444-555555555555';
  const newId = 'AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE';

  group('rebasedIntoContainer', () {
    test('an old app folder moves to the current one, below the UUID unchanged', () {
      expect(
        rebasedIntoContainer('/private/var/mobile/Containers/Data/Application/$oldId/Documents/holo/Team sync.m4a',
            '/var/mobile/Containers/Data/Application/$newId/Documents'),
        '/var/mobile/Containers/Data/Application/$newId/Documents/holo/Team sync.m4a',
      );
    });

    test('already in the current folder, or not in an app folder: null', () {
      const docs = '/var/mobile/Containers/Data/Application/$newId/Documents';
      expect(rebasedIntoContainer('$docs/holo/a.m4a', docs), isNull);
      expect(rebasedIntoContainer('/storage/emulated/0/Music/a.m4a', docs), isNull);
      expect(rebasedIntoContainer('/data/user/0/com.holo.assistant/app_flutter/holo/a.m4a', docs), isNull);
    });
  });

  group('on open', () {
    late Directory tmp;
    late String oldDocs;
    late String newDocs;
    final realMoves = appContainerMoves;

    setUp(() async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      tmp = await Directory.systemTemp.createTemp('app_container_');
      oldDocs = p.join(tmp.path, 'Data', 'Application', oldId, 'Documents');
      newDocs = p.join(tmp.path, 'Data', 'Application', newId, 'Documents');
      await Directory(p.join(newDocs, 'holo')).create(recursive: true);
      await File(p.join(newDocs, 'holo', 'here.m4a')).writeAsBytes([1, 2, 3]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => call.method == 'getApplicationDocumentsDirectory' ? newDocs : null,
      );
    });

    tearDown(() async {
      appContainerMoves = realMoves;
      await tmp.delete(recursive: true);
    });

    RecordingsCompanion rec(String id, String path) =>
        RecordingsCompanion.insert(id: id, title: 'Recording $id', audioFilePath: path);

    /// Saves rows into a database file the way the old install left them,
    /// then opens it again as the new install does.
    Future<Map<String, String>> reopen(bool iPhone) async {
      final file = File(p.join(tmp.path, 'holo.sqlite'));
      appContainerMoves = () => false;
      final before = AppDatabase.forTesting(NativeDatabase(file));
      await before.insertRecording(rec('moved', p.join(oldDocs, 'holo', 'here.m4a')));
      await before.insertRecording(rec('gone', p.join(oldDocs, 'holo', 'deleted.m4a')));
      await before.insertRecording(rec('elsewhere', '/storage/emulated/0/Music/a.m4a'));
      await before.close();

      appContainerMoves = () => iPhone;
      final after = AppDatabase.forTesting(NativeDatabase(file));
      final paths = {for (final r in await after.getAllRecordings()) r.id: r.audioFilePath};
      await after.close();
      return paths;
    }

    test('iPhone: a path into the old folder follows the file; a missing file is left alone', () async {
      final paths = await reopen(true);
      expect(paths['moved'], p.join(newDocs, 'holo', 'here.m4a'));
      expect(paths['gone'], p.join(oldDocs, 'holo', 'deleted.m4a'));
      expect(paths['elsewhere'], '/storage/emulated/0/Music/a.m4a');
    });

    test('Android: nothing is rewritten, even when the file is at the moved place', () async {
      final paths = await reopen(false);
      expect(paths['moved'], p.join(oldDocs, 'holo', 'here.m4a'));
      expect(paths['gone'], p.join(oldDocs, 'holo', 'deleted.m4a'));
    });

    test('resolveMovedAppPath: moved on iPhone only, and only when the file is there', () async {
      final old = p.join(oldDocs, 'holo', 'here.m4a');
      appContainerMoves = () => true;
      expect(await resolveMovedAppPath(old), p.join(newDocs, 'holo', 'here.m4a'));
      expect(await resolveMovedAppPath(p.join(oldDocs, 'holo', 'deleted.m4a')), p.join(oldDocs, 'holo', 'deleted.m4a'));
      appContainerMoves = () => false;
      expect(await resolveMovedAppPath(old), old);
    });
  });
}
