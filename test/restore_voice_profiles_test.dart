// Restoring a full backup's voice profiles (TODOS "Restoring a backup whose
// voice profiles can't be read", user decision 2026-11-21): the backup's
// voices.json is read and checked before anything changes. Unreadable or not
// a holo voices file: the people saved now are kept untouched, everything
// else is restored, and the result says the voices were skipped. A backup
// without voices.json (v4 and older) still leaves nobody, as before.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/backup/services/backup_zip.dart';
import 'package:holo/features/voices/services/voice_archive.dart';
import 'package:holo/features/voices/services/voice_backup_restore.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'support/seed.dart';
import 'support/platform_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late Directory root;
  late Directory docs;
  late AppDatabase db;
  final service = BackupService();
  var n = 0;

  setUp(() async {
    (root, docs, _) = await mockAppDirs('restore_voices_');
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase(File(await AppDatabase.databasePath())));
    await seedRecording(db, 'a', title: 'Team sync');
  });

  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });

  Future<String> src(List<int> bytes) async => (await File(p.join(root.path, 'clip_${n++}.m4a')).writeAsBytes(bytes)).path;

  /// Every file under <docs>/voices, trash and leftovers included.
  List<String> clipFiles() {
    final dir = Directory(p.join(docs.path, 'voices'));
    if (!dir.existsSync()) return const [];
    return [for (final f in dir.listSync(recursive: true).whereType<File>()) p.relative(f.path, from: dir.path)]..sort();
  }

  Future<ProfileClip> save(VoiceProfileRepository repo, String name, List<int> bytes) async {
    final person = await repo.createPerson(name, colorIndex: 3);
    return repo.addClip(person.id, audioPath: await src(bytes), durationMs: 2500, source: VoiceClipSource.live);
  }

  /// A backup with Sarah in it; then Sarah is deleted and Mike saved, so
  /// Mike is who's saved when the restore starts. [voicesJson] replaces the
  /// zip's voices.json (null: left as exported); [dropVoices] leaves out
  /// voices.json and voices/ (a v4 backup).
  Future<({String zip, ProfileClip sarah, ProfileClip mike})> backupThenSaveMike({
    List<int>? voicesJson,
    bool dropVoices = false,
  }) async {
    final repo = VoiceProfileRepository(db);
    final sarah = await save(repo, 'Sarah', [1, 2, 3]);
    final exported = ZipDecoder().decodeBytes(File(await service.exportBackup(db)).readAsBytesSync());
    final edited = Archive();
    for (final f in exported.files) {
      final isVoices = f.name == 'voices.json' || f.name.startsWith('voices/');
      if (dropVoices && isVoices) continue;
      final bytes = f.name == 'voices.json' && voicesJson != null ? voicesJson : f.readBytes()!;
      edited.addFile(ArchiveFile(f.name, bytes.length, bytes));
    }
    final zip = await File(p.join(root.path, 'backup.zip')).writeAsBytes(ZipEncoder().encode(edited));

    await repo.deleteAll();
    final mike = await save(repo, 'Mike', [7, 8]);
    return (zip: zip.path, sarah: sarah, mike: mike);
  }

  Future<AppDatabase> reopen() async => db = AppDatabase.forTesting(NativeDatabase(File(await AppDatabase.databasePath())));

  for (final (what, bytes) in [
    ('not JSON', utf8.encode('{"kind":"holo-voices", "people": [')),
    ('not a holo voices file', utf8.encode(jsonEncode({'kind': 'something-else', 'people': []}))),
  ]) {
    test('voices.json $what: the people saved now are kept untouched, the rest is restored', () async {
      final b = await backupThenSaveMike(voicesJson: bytes);
      final mikeFile = p.join(docs.path, 'voices', b.mike.fileName);

      final result = await service.importBackup(b.zip, db: db);
      expect(result.voicesSkipped, isTrue, reason: '"Restore complete" says the voices weren’t restored');
      final repo = VoiceProfileRepository(await reopen());

      final people = await repo.getPeople();
      expect(people.map((x) => (x.id, x.name, x.profile.colorIndex)), [(b.mike.profileId, 'Mike', 3)]);
      final c = people.single.clips.single;
      expect((c.id, c.fileName, c.durationMs, c.source), (b.mike.id, b.mike.fileName, 2500, VoiceClipSource.live));
      expect(File(mikeFile).readAsBytesSync(), [7, 8]);
      expect(clipFiles(), [b.mike.fileName], reason: 'no clip file was added, moved or removed');
      expect((await db.getAllRecordings()).map((r) => r.id), ['a'], reason: 'the rest of the restore still happens');
    });
  }

  test('a good backup still replaces the saved people with its own', () async {
    final b = await backupThenSaveMike();

    expect((await service.importBackup(b.zip, db: db)).isComplete, isTrue);
    final repo = VoiceProfileRepository(await reopen());

    final people = await repo.getPeople();
    expect(people.map((x) => (x.id, x.name)), [(b.sarah.profileId, 'Sarah')]);
    expect(people.single.clips.single.id, b.sarah.id);
    expect(File(await repo.clipPath(people.single.clips.single)).readAsBytesSync(), [1, 2, 3]);
    expect(clipFiles(), [b.sarah.fileName], reason: 'Mike\'s clip is gone, and nothing is left over');
  });

  test('ids that would point outside the voices folder: that person is left out, a bad clip id gets a new one', () async {
    final repo = VoiceProfileRepository(db);
    final sarah = await save(repo, 'Sarah', [1, 2, 3]);
    await save(repo, 'Ann', [6]);
    final exported = ZipDecoder().decodeBytes(File(await service.exportBackup(db)).readAsBytesSync());
    final edited = Archive();
    for (final f in exported.files) {
      var bytes = f.readBytes()!;
      if (f.name == 'voices.json') {
        final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        for (final person in (json['people'] as List).cast<Map<String, dynamic>>()) {
          if (person['name'] == 'Ann') person['id'] = '../../escape';
          if (person['name'] == 'Sarah') (person['clips'] as List).cast<Map<String, dynamic>>().single['id'] = '../evil';
        }
        bytes = utf8.encode(jsonEncode(json));
      }
      edited.addFile(ArchiveFile(f.name, bytes.length, bytes));
    }
    final zip = await File(p.join(root.path, 'paths.zip')).writeAsBytes(ZipEncoder().encode(edited));

    expect((await service.importBackup(zip.path, db: db)).isComplete, isTrue);
    final people = await VoiceProfileRepository(await reopen()).getPeople();
    expect(people.map((x) => (x.id, x.name)), [(sarah.profileId, 'Sarah')]);
    final clip = people.single.clips.single;
    expect(clip.id, isNot('../evil'));
    expect(p.isWithin(p.join(docs.path, 'voices'), p.normalize(p.join(docs.path, 'voices', clip.fileName))), isTrue);
    final outside = [
      for (final f in root.listSync(recursive: true).whereType<File>())
        if (p.basename(f.path).contains('evil') || f.path.contains('escape')) f.path,
    ];
    expect(outside, isEmpty, reason: 'nothing was written outside the voices folder');
  });

  test('a backup without voices.json (v4 and older) leaves nobody, as before', () async {
    final b = await backupThenSaveMike(dropVoices: true);

    expect((await service.importBackup(b.zip, db: db)).isComplete, isTrue);

    expect(await VoiceProfileRepository(await reopen()).getPeople(), isEmpty);
    expect(clipFiles(), isEmpty);
  });

  test('a clip that fails to write halfway: nobody is half-deleted, the saved people stay', () async {
    final repo = VoiceProfileRepository(db);
    final sarah = await save(repo, 'Sarah', [1, 2, 3]);
    await repo.addClip(sarah.profileId, audioPath: await src([4, 5]), durationMs: 1500, source: VoiceClipSource.live);
    await save(repo, 'Ann', [6]);
    final zip = await File(await service.exportBackup(db)).copy(p.join(root.path, 'two.zip'));
    await repo.deleteAll();
    final mike = await save(repo, 'Mike', [7, 8]);
    final saved = await repo.getPeople();

    final reader = _FailingSecondWrite(await BackupZipReader.open(zip.path));
    addTearDown(reader.close);
    final voices = await VoiceArchive.readBackup(reader);
    expect(voices, isA<BackupPeople>());

    expect(await VoiceBackupRestore.apply(reader, db, voices: voices, saved: saved), isFalse);
    expect(reader.writes, 2, reason: 'the first clip was written, the second failed');

    final people = await VoiceProfileRepository(db).getPeople();
    expect(people.map((x) => (x.id, x.name)), [(mike.profileId, 'Mike')]);
    expect(people.single.clips.map((c) => c.id), [mike.id]);
    expect(File(p.join(docs.path, 'voices', mike.fileName)).readAsBytesSync(), [7, 8]);
    expect(clipFiles(), [mike.fileName], reason: 'the half-written clips are gone');
  });
}

/// A backup reader whose second clip write fails (a bad entry or a full disk).
class _FailingSecondWrite implements BackupZipReader {
  _FailingSecondWrite(this._inner);

  final BackupZipReader _inner;
  var writes = 0;

  @override
  List<BackupZipEntry> get files => _inner.files;

  @override
  BackupZipEntry? findFile(String name) => _inner.findFile(name);

  @override
  Future<Uint8List> content(BackupZipEntry entry) => _inner.content(entry);

  @override
  Future<void> writeEntry(BackupZipEntry entry, String path) async {
    if (++writes == 2) throw FileSystemException('No space left on device', path);
    await _inner.writeEntry(entry, path);
  }

  @override
  Future<bool> sameContent(String path, BackupZipEntry entry) => _inner.sameContent(path, entry);

  @override
  Future<void> close() => _inner.close();
}
