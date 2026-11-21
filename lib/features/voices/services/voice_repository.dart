// Voice profiles: the people, their clips and the clip files. Every change
// that the user can take back returns a [VoiceUndo]; deleted clip files wait
// in the store's trash until then.

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../models/voice_models.dart';
import 'voice_clip_store.dart';

/// A clip handed to [VoiceProfileRepository.insertPersonWithClips] (import,
/// restore). [audioPath] is moved into the store.
typedef VoiceClipInput = ({
  String? id,
  String audioPath,
  int durationMs,
  VoiceClipSource source,
  String? recordingId,
  String? sourceTitle,
  int? sourceStartMs,
});

class VoiceProfileRepository {
  VoiceProfileRepository(this._db, {VoiceClipStore? store}) : store = store ?? VoiceClipStore();

  final AppDatabase _db;
  final VoiceClipStore store;
  static const _uuid = Uuid();

  /// Speaker colours `--spk-0` … `--spk-7`.
  static const colorCount = 8;

  /// id → name, from the last list read and this repository's own writes
  /// (for the synchronous [nameTaken]).
  final Map<String, String> _names = {};

  // ---- Reading ----

  JoinedSelectStatement<HasResultSet, dynamic> _peopleQuery({Iterable<String>? ids}) {
    final vp = _db.voiceProfiles, c = _db.voiceProfileClips;
    final q = _db.select(vp).join([leftOuterJoin(c, c.profileId.equalsExp(vp.id))]);
    if (ids != null) q.where(vp.id.isIn(ids));
    q.orderBy([
      OrderingTerm.asc(vp.sortOrder),
      OrderingTerm.asc(vp.createdAt),
      OrderingTerm.asc(vp.id),
      OrderingTerm.asc(c.orderIndex),
      OrderingTerm.asc(c.createdAt),
      OrderingTerm.asc(c.id),
    ]);
    return q;
  }

  List<VoicePerson> _group(List<TypedResult> rows, {bool remember = true}) {
    final order = <String, VoiceProfile>{};
    final clips = <String, List<ProfileClip>>{};
    for (final r in rows) {
      final profile = r.readTable(_db.voiceProfiles);
      order.putIfAbsent(profile.id, () => profile);
      final clip = r.readTableOrNull(_db.voiceProfileClips);
      final list = clips.putIfAbsent(profile.id, () => []);
      if (clip != null) list.add(clip);
    }
    final people = [for (final p in order.values) VoicePerson(profile: p, clips: clips[p.id] ?? const [])];
    if (remember) {
      _names
        ..clear()
        ..addAll({for (final p in people) p.id: p.name});
    }
    return people;
  }

  /// Everyone, in list order, kept up to date.
  Stream<List<VoicePerson>> watchPeople() => _peopleQuery().watch().map(_group);

  Future<List<VoicePerson>> getPeople() async => _group(await _peopleQuery().get());

  /// The people with [ids], in the order of [ids]; deleted ones are left out.
  Future<List<VoicePerson>> getPeopleByIds(Iterable<String> ids) async {
    final wanted = ids.toList();
    if (wanted.isEmpty) return const [];
    final byId = {for (final p in _group(await _peopleQuery(ids: wanted).get(), remember: false)) p.id: p};
    final seen = <String>{};
    return [
      for (final id in wanted)
        if (byId[id] != null && seen.add(id)) byId[id]!,
    ];
  }

  Future<VoicePerson?> getPerson(String id) async {
    final l = await getPeopleByIds([id]);
    return l.isEmpty ? null : l.first;
  }

  Future<int> countPeople() async {
    final n = _db.voiceProfiles.id.count();
    final row = await (_db.selectOnly(_db.voiceProfiles)..addColumns([n])).getSingle();
    return row.read(n) ?? 0;
  }

  /// The people picked for [recordingId] last time, without deleted ones.
  Future<List<String>> getRecordingPick(String recordingId) async {
    final rec = await _db.getRecording(recordingId);
    final ids = VoicePick.decode(rec?.voicePick);
    return [for (final p in await getPeopleByIds(ids)) p.id];
  }

  /// The clip's file on this phone.
  Future<String> clipPath(ProfileClip c) => store.absolute(c.fileName);

  // ---- Names ----

  static String _key(String name) => name.trim().toLowerCase();

  /// True when someone else (not [exceptId]) already has [name] (case and
  /// outer spaces ignored). Reads the last list loaded ([watchPeople],
  /// [getPeople]) and this repository's own writes.
  bool nameTaken(String name, {String? exceptId}) {
    final k = _key(name);
    return _names.entries.any((e) => e.key != exceptId && _key(e.value) == k);
  }

  /// [base], or "base 2", "base 3" … when it is taken.
  Future<String> freeName(String base) async {
    await getPeople();
    final b = base.trim();
    if (!nameTaken(b)) return b;
    for (var n = 2;; n++) {
      final candidate = '$b $n';
      if (!nameTaken(candidate)) return candidate;
    }
  }

  // ---- People ----

  Future<int> _nextSortOrder() async {
    final m = _db.voiceProfiles.sortOrder.max();
    final row = await (_db.selectOnly(_db.voiceProfiles)..addColumns([m])).getSingle();
    final max = row.read(m);
    return max == null ? 0 : max + 1;
  }

  /// The least used speaker colour (lowest first).
  Future<int> _nextColor() async {
    final rows = await _db.select(_db.voiceProfiles).get();
    final used = List.filled(colorCount, 0);
    for (final r in rows) {
      used[r.colorIndex % colorCount]++;
    }
    var best = 0;
    for (var i = 1; i < colorCount; i++) {
      if (used[i] < used[best]) best = i;
    }
    return best;
  }

  Future<VoiceProfile> createPerson(String name, {int? colorIndex}) async {
    final row = VoiceProfile(
      id: _uuid.v4(),
      name: name.trim(),
      colorIndex: colorIndex ?? await _nextColor(),
      sortOrder: await _nextSortOrder(),
      createdAt: DateTime.now(),
    );
    await _db.into(_db.voiceProfiles).insert(row);
    _names[row.id] = row.name;
    return row;
  }

  Future<VoiceUndo> renamePerson(String id, String name) async {
    final old = await (_db.select(_db.voiceProfiles)..where((t) => t.id.equals(id))).getSingleOrNull();
    Future<void> setName(String n) async {
      await (_db.update(_db.voiceProfiles)..where((t) => t.id.equals(id))).write(VoiceProfilesCompanion(name: Value(n)));
      _names[id] = n;
    }

    await setName(name.trim());
    return VoiceUndo(() async {
      if (old != null) await setName(old.name);
    });
  }

  /// Deletes the person and their clips. The files go to the trash, so Undo
  /// brings back everything (same ids).
  Future<VoiceUndo> deletePerson(String id) async {
    final person = await getPerson(id);
    if (person == null) return VoiceUndo(() async {});
    await _db.transaction(() async {
      await (_db.delete(_db.voiceProfileClips)..where((t) => t.profileId.equals(id))).go();
      await (_db.delete(_db.voiceProfiles)..where((t) => t.id.equals(id))).go();
    });
    _names.remove(id);
    final token = await store.trash(person.clips.map((c) => c.fileName));
    return VoiceUndo(() async {
      await store.restore(token);
      await _db.transaction(() async {
        await _db.into(_db.voiceProfiles).insertOnConflictUpdate(person.profile);
        for (final c in person.clips) {
          await _db.into(_db.voiceProfileClips).insertOnConflictUpdate(c);
        }
      });
      _names[person.id] = person.name;
    });
  }

  /// Removes everyone and every clip file, with no undo (restore, tests).
  Future<void> deleteAll() async {
    await _db.transaction(() async {
      await _db.delete(_db.voiceProfileClips).go();
      await _db.delete(_db.voiceProfiles).go();
    });
    _names.clear();
    await store.wipeAll();
  }

  /// Makes [people] (rows as given, same ids) everyone saved, in one
  /// transaction: either all of them are saved or the old rows stay. Clip
  /// files aren't touched (restoring a backup).
  Future<void> replaceAllRows(List<VoicePerson> people) async {
    await _db.transaction(() async {
      await _db.delete(_db.voiceProfileClips).go();
      await _db.delete(_db.voiceProfiles).go();
      for (final person in people) {
        await _db.into(_db.voiceProfiles).insert(person.profile);
        for (final c in person.clips) {
          await _db.into(_db.voiceProfileClips).insert(c);
        }
      }
    });
    _names
      ..clear()
      ..addAll({for (final x in people) x.id: x.name});
  }

  // ---- Clips ----

  Future<int> _nextClipOrder(String profileId) async {
    final c = _db.voiceProfileClips;
    final m = c.orderIndex.max();
    final row = await (_db.selectOnly(c)
          ..addColumns([m])
          ..where(c.profileId.equals(profileId)))
        .getSingle();
    final max = row.read(m);
    return max == null ? 0 : max + 1;
  }

  /// Adds a clip at the end of [profileId]'s list. [audioPath] (already cut
  /// and normalized) is moved into the store. The 30 s budget is the
  /// caller's job (Make room).
  Future<ProfileClip> addClip(
    String profileId, {
    required String audioPath,
    required int durationMs,
    required VoiceClipSource source,
    String? recordingId,
    String? sourceTitle,
    int? sourceStartMs,
  }) async {
    final id = _uuid.v4();
    final fileName = await store.adopt(audioPath, profileId: profileId, clipId: id);
    final row = ProfileClip(
      id: id,
      profileId: profileId,
      fileName: fileName,
      durationMs: durationMs,
      source: source,
      recordingId: recordingId,
      sourceTitle: sourceTitle,
      sourceStartMs: sourceStartMs,
      orderIndex: await _nextClipOrder(profileId),
      createdAt: DateTime.now(),
    );
    await _db.into(_db.voiceProfileClips).insert(row);
    return row;
  }

  /// Trim: the clip gets new audio ([audioPath], moved into the store) and
  /// length. Undo puts the old audio back.
  Future<VoiceUndo> replaceClipAudio(String clipId, {required String audioPath, required int durationMs}) async {
    final old = await (_db.select(_db.voiceProfileClips)..where((t) => t.id.equals(clipId))).getSingleOrNull();
    if (old == null) {
      throw StateError('No voice clip $clipId');
    }
    final token = await store.trash([old.fileName]);
    final fileName = await store.adopt(audioPath, profileId: old.profileId, clipId: old.id);
    await (_db.update(_db.voiceProfileClips)..where((t) => t.id.equals(clipId)))
        .write(VoiceProfileClipsCompanion(fileName: Value(fileName), durationMs: Value(durationMs)));
    return VoiceUndo(() async {
      await store.delete(fileName);
      await store.restore(token);
      await (_db.update(_db.voiceProfileClips)..where((t) => t.id.equals(clipId)))
          .write(VoiceProfileClipsCompanion(fileName: Value(old.fileName), durationMs: Value(old.durationMs)));
    });
  }

  /// Removes clips; their files go to the trash so Undo brings them back.
  Future<VoiceUndo> removeClips(List<String> clipIds) async {
    if (clipIds.isEmpty) return VoiceUndo(() async {});
    final rows = await (_db.select(_db.voiceProfileClips)..where((t) => t.id.isIn(clipIds))).get();
    await (_db.delete(_db.voiceProfileClips)..where((t) => t.id.isIn(clipIds))).go();
    final token = await store.trash(rows.map((c) => c.fileName));
    return VoiceUndo(() async {
      await store.restore(token);
      await _db.transaction(() async {
        for (final c in rows) {
          await _db.into(_db.voiceProfileClips).insertOnConflictUpdate(c);
        }
      });
    });
  }

  /// Adds a whole person (import, restore from a backup): [id] kept when
  /// given, else a new one; each clip's file is moved into the store, in
  /// order.
  Future<void> insertPersonWithClips({
    String? id,
    required String name,
    required int colorIndex,
    required List<VoiceClipInput> clips,
  }) async {
    final profile = VoiceProfile(
      id: id ?? _uuid.v4(),
      name: name.trim(),
      colorIndex: colorIndex,
      sortOrder: await _nextSortOrder(),
      createdAt: DateTime.now(),
    );
    final rows = <ProfileClip>[];
    for (var i = 0; i < clips.length; i++) {
      final c = clips[i];
      final clipId = c.id ?? _uuid.v4();
      rows.add(ProfileClip(
        id: clipId,
        profileId: profile.id,
        fileName: await store.adopt(c.audioPath, profileId: profile.id, clipId: clipId),
        durationMs: c.durationMs,
        source: c.source,
        recordingId: c.recordingId,
        sourceTitle: c.sourceTitle,
        sourceStartMs: c.sourceStartMs,
        orderIndex: i,
        createdAt: DateTime.now(),
      ));
    }
    await _db.transaction(() async {
      await _db.into(_db.voiceProfiles).insert(profile);
      for (final r in rows) {
        await _db.into(_db.voiceProfileClips).insert(r);
      }
    });
    _names[profile.id] = profile.name;
  }
}
