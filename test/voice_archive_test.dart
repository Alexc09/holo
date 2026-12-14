// F3: the voice profiles file (Settings › Voice profiles › Export / Import):
// a round trip to another phone, name clashes (Keep both / Replace / Skip),
// Undo, and telling a voices file from a full backup or any other zip.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/services/voice_archive.dart';
import 'package:holo/features/voices/services/voice_clip_store.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'support/app_harness.dart';
import 'support/platform_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late Directory root;
  late Directory cache;
  late AppDatabase db;
  late VoiceProfileRepository repo;
  late VoiceArchive archive;

  setUp(() async {
    (root, _, cache) = await mockAppDirs('voice_archive_');
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase(File(await AppDatabase.databasePath())));
    repo = VoiceProfileRepository(db);
    archive = VoiceArchive(repo);
  });

  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });

  var n = 0;

  /// A clip file with [bytes], ready to be moved into the store.
  Future<String> audio(List<int> bytes) async =>
      (await File(p.join(root.path, 'src_${n++}.m4a')).writeAsBytes(bytes)).path;

  Future<VoicePerson> person(VoiceProfileRepository r, String name, int color, List<List<int>> clips) async {
    final row = await r.createPerson(name, colorIndex: color);
    for (var i = 0; i < clips.length; i++) {
      await r.addClip(
        row.id,
        audioPath: await audio(clips[i]),
        durationMs: 3000 + i,
        source: i == 0 ? VoiceClipSource.recording : VoiceClipSource.file,
        recordingId: i == 0 ? 'rec1' : null,
        sourceTitle: i == 0 ? 'Weekly product sync' : 'sarah-intro.m4a',
        sourceStartMs: i == 0 ? 754000 : null,
      );
    }
    return (await r.getPerson(row.id))!;
  }

  Future<List<List<int>>> bytesOf(VoiceProfileRepository r, VoicePerson x) async =>
      [for (final c in x.clips) File(await r.clipPath(c)).readAsBytesSync()];

  Future<VoicePerson> named(String name) async => (await repo.getPeople()).firstWhere((x) => x.name == name);

  /// A voices file holding one "Sarah" (colour 5, one clip [9, 9, 9]).
  Future<VoiceArchiveContents> sarahFile() async {
    final otherDb = memoryDb();
    final other = VoiceProfileRepository(otherDb,
        store: VoiceClipStore(root: () async => Directory(p.join(root.path, 'other_phone'))));
    final sarah = await person(other, 'Sarah', 5, [
      [9, 9, 9]
    ]);
    final zip = await VoiceArchive(other).exportPeople([sarah.id]);
    final kept = await File(zip).copy(p.join(root.path, 'sarah_${n++}.zip'));
    await otherDb.close();
    return archive.read(kept.path);
  }

  test('export → import on another phone: names, colours, clip details and audio come through', () async {
    final sarah = await person(repo, 'Sarah', 2, [
      [1, 2, 3],
      [4, 5]
    ]);
    final slash = await person(repo, 'Ann/B', 6, [
      [7]
    ]);
    await person(repo, 'Not exported', 1, [
      [8]
    ]);

    final zip = await archive.exportPeople([sarah.id, slash.id]);
    expect(p.basename(zip), matches(RegExp(r'^holo_voices_\d{4}-\d{2}-\d{2}\.zip$')));
    expect(p.dirname(zip), cache.path);
    final entries = ZipDecoder().decodeBytes(File(zip).readAsBytesSync()).files.map((f) => f.name).toSet();
    expect(entries, {'voices.json', 'voices/Sarah/1.m4a', 'voices/Sarah/2.m4a', 'voices/Ann_B/1.m4a'});

    // Another phone: its own database and clip folder.
    final phone2 = memoryDb();
    addTearDown(phone2.close);
    final repo2 = VoiceProfileRepository(phone2, store: VoiceClipStore(root: () async => Directory(p.join(root.path, 'phone2'))));
    final contents = await VoiceArchive(repo2).read(zip);
    expect(contents.people.map((x) => (x.name, x.color, x.totalMs)), [('Sarah', 2, 6001), ('Ann/B', 6, 3000)]);

    final result = await VoiceArchive(repo2).importPeople(contents,
        archiveIds: {for (final x in contents.people) x.archiveId}, clashes: const {});
    expect(result.names, ['Sarah', 'Ann/B']);

    final people = await repo2.getPeople();
    expect(people.map((x) => (x.name, x.profile.colorIndex)), [('Sarah', 2), ('Ann/B', 6)]);
    final s2 = people.first;
    expect(s2.id, sarah.id, reason: 'an id nobody on this phone has is kept (voice_import_keeps_id_test)');
    expect(
      s2.clips.map((c) => (c.durationMs, c.source, c.sourceTitle, c.sourceStartMs, c.recordingId)),
      [
        (3000, VoiceClipSource.recording, 'Weekly product sync', 754000, null),
        (3001, VoiceClipSource.file, 'sarah-intro.m4a', null, null),
      ],
    );
    expect(await bytesOf(repo2, s2), [
      [1, 2, 3],
      [4, 5]
    ]);
    expect(await bytesOf(repo2, people.last), [
      [7]
    ]);
  });

  // The size shown before Export ("about 218 KB") was clip length × 64 kbps,
  // about 5 % under the real file: an m4a carries its own headers and runs a
  // little over its bitrate. Clips here are 5 % over, as real ones are.
  test('the size shown before Export is the real file’s, within 1 %', () async {
    final random = math.Random(7);
    Future<VoicePerson> withClips(String name, List<int> lengthsMs) async {
      final row = await repo.createPerson(name);
      for (final ms in lengthsMs) {
        final bytes = List<int>.generate((ms * 8 * 1.05).round(), (_) => random.nextInt(256));
        await repo.addClip(row.id, audioPath: await audio(bytes), durationMs: ms, source: VoiceClipSource.live);
      }
      return (await repo.getPerson(row.id))!;
    }

    final sarah = await withClips('Sarah', [4200, 9800, 12000]);
    final mike = await withClips('Mike', [2500]);
    final emily = await withClips('Emily', [30000]);
    for (final people in [
      [mike],
      [sarah, mike],
      [sarah, mike, emily],
    ]) {
      final estimate = await archive.exportBytes(people);
      final real = await File(await archive.exportPeople([for (final x in people) x.id])).length();
      expect((estimate - real).abs() / real, lessThan(0.01),
          reason: '${people.map((x) => x.name)}: estimate $estimate, real $real');
    }

    // A clip whose file is gone isn't in the file, nor in the size.
    await File(await repo.clipPath(sarah.clips.first)).delete();
    final estimate = await archive.exportBytes([sarah]);
    final real = await File(await archive.exportPeople([sarah.id])).length();
    expect((estimate - real).abs() / real, lessThan(0.01), reason: 'estimate $estimate, real $real');
  });

  test('Keep both saves the file\'s Sarah as "Sarah 2"; Undo removes only her', () async {
    final mine = await person(repo, 'Sarah', 1, [
      [1]
    ]);
    final file = await sarahFile();

    final result = await archive.importPeople(file,
        archiveIds: {file.people.single.archiveId},
        clashes: {file.people.single.archiveId: VoiceNameClash.keepBoth});
    expect(result.names, ['Sarah 2']);
    expect((await repo.getPeople()).map((x) => x.name), ['Sarah', 'Sarah 2']);
    final two = await named('Sarah 2');
    expect(two.profile.colorIndex, 5);
    expect(await bytesOf(repo, two), [
      [9, 9, 9]
    ]);
    expect(await bytesOf(repo, (await repo.getPerson(mine.id))!), [
      [1]
    ], reason: 'the Sarah already here is untouched');

    await result.undo();
    expect((await repo.getPeople()).map((x) => x.id), [mine.id]);
  });

  test('Replace swaps Sarah\'s clips for the file\'s (name, colour, id stay); others untouched; Undo puts them back', () async {
    final mine = await person(repo, 'sarah', 1, [
      [1],
      [2]
    ]);
    final mike = await person(repo, 'Mike', 3, [
      [3]
    ]);
    final file = await sarahFile();

    final result = await archive.importPeople(file,
        archiveIds: {file.people.single.archiveId},
        clashes: {file.people.single.archiveId: VoiceNameClash.replace});
    expect(result.names, ['sarah']);
    final people = await repo.getPeople();
    expect(people.map((x) => x.id), [mine.id, mike.id], reason: 'nobody added');
    final now = people.first;
    expect((now.name, now.profile.colorIndex), ('sarah', 1));
    expect(await bytesOf(repo, now), [
      [9, 9, 9]
    ]);
    expect(await bytesOf(repo, people.last), [
      [3]
    ], reason: 'Mike is not in the file');

    await result.undo();
    final back = (await repo.getPerson(mine.id))!;
    expect(back.clips.map((c) => c.id), mine.clips.map((c) => c.id));
    expect(await bytesOf(repo, back), [
      [1],
      [2]
    ]);
  });

  test('Skip leaves the saved Sarah alone and adds nobody', () async {
    final mine = await person(repo, 'Sarah', 1, [
      [1]
    ]);
    final file = await sarahFile();
    final result = await archive.importPeople(file,
        archiveIds: {file.people.single.archiveId}, clashes: {file.people.single.archiveId: VoiceNameClash.skip});
    expect(result.names, isEmpty);
    final people = await repo.getPeople();
    expect(people.map((x) => x.id), [mine.id]);
    expect(await bytesOf(repo, people.single), [
      [1]
    ]);
  });

  test('a new name is imported as is; Undo removes the person and their clip files', () async {
    final file = await sarahFile();
    final result = await archive.importPeople(file, archiveIds: {file.people.single.archiveId}, clashes: const {});
    expect(result.names, ['Sarah']);
    final sarah = await named('Sarah');
    final path = await repo.clipPath(sarah.clips.single);
    expect(File(path).existsSync(), isTrue);

    await result.undo();
    expect(await repo.getPeople(), isEmpty);
    expect(File(path).existsSync(), isFalse);
  });

  group('detect', () {
    test('a v5 full backup is a full backup (it carries voices.json too); read refuses it', () async {
      await person(repo, 'Sarah', 1, [
        [1]
      ]);
      final backup = await BackupService().exportBackup(db);
      final names = ZipDecoder().decodeBytes(File(backup).readAsBytesSync()).files.map((f) => f.name).toSet();
      expect(names, containsAll(['backup_manifest.json', 'voices.json']));

      expect(await VoiceArchive.detect(backup), VoiceFileKind.fullBackup);
      await expectLater(
          archive.read(backup), throwsA(isA<VoiceArchiveException>().having((e) => e.kind, 'kind', VoiceFileKind.fullBackup)));
    });

    test('a voices export is voices; a random zip or a non-zip is other', () async {
      final sarah = await person(repo, 'Sarah', 1, [
        [1]
      ]);
      expect(await VoiceArchive.detect(await archive.exportPeople([sarah.id])), VoiceFileKind.voices);

      final random = await File(p.join(root.path, 'photos.zip')).writeAsBytes(ZipEncoder().encode(Archive()
        ..addFile(ArchiveFile.string('a.jpg', 'x'))
        ..addFile(ArchiveFile.string('voices.json', jsonEncode({'kind': 'something-else'})))));
      expect(await VoiceArchive.detect(random.path), VoiceFileKind.other);
      await expectLater(
          archive.read(random.path), throwsA(isA<VoiceArchiveException>().having((e) => e.kind, 'kind', VoiceFileKind.other)));

      final notZip = await File(p.join(root.path, 'notes.zip')).writeAsString('not a zip at all');
      expect(await VoiceArchive.detect(notZip.path), VoiceFileKind.other);
    });
  });
}
