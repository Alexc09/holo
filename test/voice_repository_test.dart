import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/features/voices/models/voice_matches.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/services/voice_clip_store.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'package:path/path.dart' as p;
import 'support/app_harness.dart';

void main() {
  late Directory tmp;
  late Directory root;
  late AppDatabase db;
  late VoiceProfileRepository repo;
  var n = 0;

  /// A fresh "cut" clip file holding [text].
  Future<String> clipFile(String text) async {
    final f = File(p.join(tmp.path, 'in', 'clip${n++}.m4a'));
    await f.parent.create(recursive: true);
    await f.writeAsString(text);
    return f.path;
  }

  Future<String> readClip(ProfileClip c) => File(p.join(root.path, c.fileName)).readAsString();
  bool clipExists(ProfileClip c) => File(p.join(root.path, c.fileName)).existsSync();

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('voice_repo_test');
    root = Directory(p.join(tmp.path, 'voices'));
    db = memoryDb();
    repo = VoiceProfileRepository(db, store: VoiceClipStore(root: () async => root));
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  group('VoiceBudget', () {
    test('mustRemoveMs is what goes over 30 s, never below 0', () {
      expect(VoiceBudget.mustRemoveMs([9000, 7000, 8000], 5000), 0); // 29 s
      expect(VoiceBudget.mustRemoveMs([9000, 7000, 8000], 6000), 0); // exactly 30 s
      expect(VoiceBudget.mustRemoveMs([9000, 7000, 8000], 8400), 2400);
      expect(VoiceBudget.mustRemoveMs([], 31000), 1000);
      expect(VoiceBudget.fits([12000], 18000), isTrue);
      expect(VoiceBudget.fits([12000], 18099), isTrue, reason: 'under 0.1 s over reads as the same length');
      expect(VoiceBudget.mustRemoveMs([12000], 18099), 0);
      expect(VoiceBudget.fits([12000], 18100), isFalse);
      expect(VoiceBudget.mustRemoveMs([12000], 18100), 100);
    });
  });

  group('VoiceMatches', () {
    const m = VoiceMatches(
      matched: {'C': VoiceMatch(profileId: 'p-sarah', name: 'Sarah'), 'A': VoiceMatch(profileId: 'p-mike', name: 'Mike')},
      lookAlike: {
        'B': ['Sarah', 'Mike'],
      },
    );

    test('encode → decode round trip', () {
      final back = VoiceMatches.decode(m.encode());
      expect(back.matched, m.matched);
      expect(back.lookAlike, m.lookAlike);
      expect(back.isMatched('C'), isTrue);
      expect(back.isMatched('B'), isFalse);
    });

    test('empty encodes to null; null, blank and junk decode empty', () {
      expect(VoiceMatches.empty.encode(), isNull);
      for (final j in [null, '', '  ', 'not json', '[1,2]', '{"matched":"x"}']) {
        expect(VoiceMatches.decode(j).isEmpty, isTrue, reason: '$j');
      }
    });

    test('withoutSpeaker drops that speaker from both maps only', () {
      final c = m.withoutSpeaker('C');
      expect(c.matched.keys, ['A']);
      expect(c.lookAlike.keys, ['B']);
      final b = m.withoutSpeaker('B');
      expect(b.matched.keys.toSet(), {'A', 'C'});
      expect(b.lookAlike, isEmpty);
      expect(m.withoutSpeaker('A').withoutSpeaker('B').withoutSpeaker('C').encode(), isNull);
    });
  });

  test('VoicePick decodes junk to nothing', () {
    expect(VoicePick.decode(VoicePick.encode(['a', 'b'])), ['a', 'b']);
    expect(VoicePick.decode(null), isEmpty);
    expect(VoicePick.decode('{'), isEmpty);
  });

  test('create, addClip: totals, order and the file in the store', () async {
    final sarah = await repo.createPerson('  Sarah ');
    expect(sarah.name, 'Sarah');
    await repo.addClip(sarah.id, audioPath: await clipFile('one'), durationMs: 9000, source: VoiceClipSource.recording,
        recordingId: 'r1', sourceTitle: 'Weekly product sync', sourceStartMs: 96000);
    final src = await clipFile('two');
    await repo.addClip(sarah.id, audioPath: src, durationMs: 21000, source: VoiceClipSource.live);
    expect(File(src).existsSync(), isFalse, reason: 'adopt moves the file');

    final person = (await repo.getPerson(sarah.id))!;
    expect(person.clips.map((c) => c.durationMs), [9000, 21000]);
    expect(person.clips.map((c) => c.orderIndex), [0, 1]);
    expect(person.clips.first.fileName, '${sarah.id}/${person.clips.first.id}.m4a');
    expect(await readClip(person.clips.first), 'one');
    expect(await repo.clipPath(person.clips.last), p.join(root.path, person.clips.last.fileName));
    expect(person.totalMs, 30000);
    expect(person.leftMs, 0);
    expect(person.isFull, isTrue);
    expect(await repo.countPeople(), 1);
  });

  test('rename, then Undo', () async {
    final s = await repo.createPerson('Sarah');
    final undo = await repo.renamePerson(s.id, 'Sara');
    expect((await repo.getPerson(s.id))!.name, 'Sara');
    await undo.undo();
    expect((await repo.getPerson(s.id))!.name, 'Sarah');
  });

  test('delete a person, then Undo brings the person, clips and files back', () async {
    final s = await repo.createPerson('Sarah');
    final mike = await repo.createPerson('Mike');
    await repo.addClip(s.id, audioPath: await clipFile('a'), durationMs: 5000, source: VoiceClipSource.live);
    await repo.addClip(s.id, audioPath: await clipFile('b'), durationMs: 6000, source: VoiceClipSource.file,
        sourceTitle: 'sarah.m4a');
    final before = (await repo.getPerson(s.id))!;

    final undo = await repo.deletePerson(s.id);
    expect(await repo.getPerson(s.id), isNull);
    expect((await repo.getPeople()).map((x) => x.name), ['Mike']);
    expect(before.clips.any(clipExists), isFalse);
    expect(Directory(p.join(root.path, s.id)).existsSync(), isFalse, reason: 'no empty folder left behind');
    expect(root.existsSync(), isTrue);

    await undo.undo();
    final after = (await repo.getPerson(s.id))!;
    expect(after.name, 'Sarah');
    expect(after.clips.map((c) => c.id), before.clips.map((c) => c.id));
    expect(after.clips.last.sourceTitle, 'sarah.m4a');
    expect(await readClip(after.clips.first), 'a');
    expect(await readClip(after.clips.last), 'b');
    expect((await repo.getPeople()).map((x) => x.id), [s.id, mike.id], reason: 'list order kept');
  });

  test('removeClips, then Undo', () async {
    final s = await repo.createPerson('Sarah');
    final c1 = await repo.addClip(s.id, audioPath: await clipFile('1'), durationMs: 4000, source: VoiceClipSource.live);
    final c2 = await repo.addClip(s.id, audioPath: await clipFile('2'), durationMs: 5000, source: VoiceClipSource.live);
    final c3 = await repo.addClip(s.id, audioPath: await clipFile('3'), durationMs: 6000, source: VoiceClipSource.live);

    final undo = await repo.removeClips([c1.id, c3.id]);
    expect((await repo.getPerson(s.id))!.clips.map((c) => c.id), [c2.id]);
    expect(clipExists(c1) || clipExists(c3), isFalse);
    expect(clipExists(c2), isTrue);

    await undo.undo();
    expect((await repo.getPerson(s.id))!.clips.map((c) => c.id), [c1.id, c2.id, c3.id]);
    expect(await readClip(c3), '3');
  });

  test('replaceClipAudio (Trim), then Undo puts the old audio back', () async {
    final s = await repo.createPerson('Sarah');
    final c = await repo.addClip(s.id, audioPath: await clipFile('long'), durationMs: 12000, source: VoiceClipSource.live);

    final undo = await repo.replaceClipAudio(c.id, audioPath: await clipFile('short'), durationMs: 7000);
    var now = (await repo.getPerson(s.id))!.clips.single;
    expect(now.durationMs, 7000);
    expect(await readClip(now), 'short');

    await undo.undo();
    now = (await repo.getPerson(s.id))!.clips.single;
    expect(now.durationMs, 12000);
    expect(await readClip(now), 'long');
  });

  test('freeName and nameTaken', () async {
    expect(await repo.freeName('Sarah'), 'Sarah');
    final s = await repo.createPerson('Sarah');
    expect(repo.nameTaken('sarah '), isTrue);
    expect(repo.nameTaken('Sarah', exceptId: s.id), isFalse);
    expect(await repo.freeName('Sarah'), 'Sarah 2');
    await repo.createPerson('Sarah 2');
    expect(await repo.freeName('Sarah'), 'Sarah 3');
  });

  test('recording pick round trip drops deleted people and keeps order', () async {
    final a = await repo.createPerson('Sarah');
    final b = await repo.createPerson('Mike');
    final c = await repo.createPerson('Emily');
    await db.into(db.recordings).insert(RecordingsCompanion.insert(id: 'r1', title: 'Sync', audioFilePath: '/a.m4a'));
    expect(await repo.getRecordingPick('r1'), isEmpty);

    await db.setVoicePick('r1', [c.id, a.id, b.id]);
    expect(await repo.getRecordingPick('r1'), [c.id, a.id, b.id]);
    await repo.deletePerson(a.id);
    expect(await repo.getRecordingPick('r1'), [c.id, b.id]);
    expect((await repo.getPeopleByIds([b.id, 'gone', c.id])).map((x) => x.name), ['Mike', 'Emily']);
  });

  test('insertPersonWithClips keeps ids and order; deleteAll empties everything', () async {
    await repo.insertPersonWithClips(id: 'p-1', name: 'Sarah', colorIndex: 2, clips: [
      (id: 'c-1', audioPath: await clipFile('x'), durationMs: 8400, source: VoiceClipSource.recording,
          recordingId: null, sourceTitle: 'Weekly product sync', sourceStartMs: 754000),
      (id: null, audioPath: await clipFile('y'), durationMs: 3000, source: VoiceClipSource.live,
          recordingId: null, sourceTitle: null, sourceStartMs: null),
    ]);
    final s = (await repo.getPerson('p-1'))!;
    expect(s.profile.colorIndex, 2);
    expect(s.clips.first.id, 'c-1');
    expect(s.clips.first.sourceStartMs, 754000);
    expect(await readClip(s.clips.last), 'y');

    await repo.deleteAll();
    expect(await repo.countPeople(), 0);
    expect(await db.select(db.voiceProfileClips).get(), isEmpty);
    expect(root.listSync(), isEmpty);
  });
}
