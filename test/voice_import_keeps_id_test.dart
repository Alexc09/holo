// Voice profiles › Import keeps the person's id from the file when nobody on
// the phone has it, so a person deleted and imported back is ticked again
// in "Any known speakers?" (picks are stored by id on the recording). A
// taken id (same file twice, or another person's) gets a new one.
import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/services/voice_archive.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'support/platform_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late Directory root;
  late AppDatabase db;
  late VoiceProfileRepository repo;
  late VoiceArchive archive;

  setUp(() async {
    (root, _, _) = await mockAppDirs('voice_keep_id_');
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

  /// Mike with one clip, saved on this phone.
  Future<VoicePerson> mike() async {
    final row = await repo.createPerson('Mike', colorIndex: 3);
    final src = await File(p.join(root.path, 'src_${n++}.m4a')).writeAsBytes([1, 2, 3]);
    await repo.addClip(row.id, audioPath: src.path, durationMs: 3000, source: VoiceClipSource.file);
    return (await repo.getPerson(row.id))!;
  }

  /// A voices file holding [people], kept outside the cache folder.
  Future<VoiceArchiveContents> fileOf(List<String> ids) async {
    final zip = await archive.exportPeople(ids);
    final kept = await File(zip).copy(p.join(root.path, 'voices_${n++}.zip'));
    return archive.read(kept.path);
  }

  Future<VoiceImportResult> importAll(VoiceArchiveContents c) =>
      archive.importPeople(c, archiveIds: {for (final x in c.people) x.archiveId}, clashes: const {});

  test('delete Mike, import him back: same id, and he is ticked again on his recording', () async {
    final m = await mike();
    await db.insertRecording(RecordingsCompanion.insert(
      id: 'rec1',
      title: 'Weekly sync',
      audioFilePath: '/audio/rec1.m4a',
      durationMs: const Value(60000),
    ));
    await db.setVoicePick('rec1', [m.id]);
    final file = await fileOf([m.id]);

    await repo.deletePerson(m.id);
    expect(await repo.getRecordingPick('rec1'), isEmpty);
    expect((await db.getRecording('rec1'))!.voicePick, contains(m.id), reason: 'the pick outlives the person');

    final result = await importAll(file);
    expect(result.names, ['Mike']);
    expect((await repo.getPeople()).single.id, m.id);
    expect(await repo.getRecordingPick('rec1'), [m.id]);

    await result.undo();
    expect(await repo.getPeople(), isEmpty);
  });

  test('the same file imported twice: the second Mike gets a new id', () async {
    final m = await mike();
    final file = await fileOf([m.id]);
    await repo.deletePerson(m.id);

    await importAll(file);
    final again = await importAll(file);
    expect(again.names, ['Mike 2']);
    final people = await repo.getPeople();
    expect(people.map((x) => x.name), ['Mike', 'Mike 2']);
    expect(people.first.id, m.id);
    expect(people.last.id, isNot(m.id));
  });

  test('an id that belongs to a different person here gets a new id; that person is untouched', () async {
    final m = await mike();
    final file = await fileOf([m.id]);
    await repo.renamePerson(m.id, 'Daniel');

    final result = await importAll(file);
    expect(result.names, ['Mike'], reason: 'no name clash: Daniel is not Mike');
    final people = await repo.getPeople();
    expect(people.map((x) => (x.id == m.id, x.name)), [(true, 'Daniel'), (false, 'Mike')]);
    expect(people.first.clips.map((c) => c.id), m.clips.map((c) => c.id));
  });
}
