// The voices part of restoring a full backup (manifest v5). The backup's
// voices.json is read and checked before the restore changes anything
// ([VoiceArchive.readBackup]); [VoiceBackupRestore.apply] uses it once the
// backup's database is written. When the backup's voices can't be read or
// written, the people saved before the restore are kept as they were (user
// decision, 2026-11-21) and the restore says so.

import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../backup/services/backup_zip.dart';
import '../models/voice_models.dart';
import 'voice_archive.dart';
import 'voice_clip_store.dart';
import 'voice_repository.dart';

class VoiceBackupRestore {
  static const _uuid = Uuid();

  /// After the backup's database is written to [db]: makes [voices] the
  /// saved people. A backup without voices.json leaves nobody (as before).
  /// Returns false when the backup's voices couldn't be read or written:
  /// then [saved] (read before the database was replaced) are saved again
  /// as they were, and their clip files stay where they are.
  static Future<bool> apply(
    BackupZipReader archive,
    AppDatabase db, {
    required BackupVoices voices,
    required List<VoicePerson> saved,
    VoiceClipStore? store,
  }) async {
    final repo = VoiceProfileRepository(db, store: store);
    switch (voices) {
      case NoBackupVoices():
        await repo.deleteAll();
        return true;
      case UnreadableBackupVoices():
        await repo.replaceAllRows(saved);
        return false;
      case BackupPeople(:final people):
        return _replace(archive, repo, people, saved);
    }
  }

  /// Swaps [saved] for [people] so that a failure halfway never leaves
  /// people half-deleted:
  /// 1. every clip is written to the store's staging folder (the slow part,
  ///    where a bad zip entry or a full disk fails); nothing saved changes;
  /// 2. the saved people's clip files move to the trash;
  /// 3. the staged clips move into place, then the rows are replaced in one
  ///    transaction;
  /// 4. only then is everything else in the store (trash, leftovers) deleted.
  /// A failure in 1–3 undoes what was done and saves [saved] again.
  static Future<bool> _replace(
    BackupZipReader archive,
    VoiceProfileRepository repo,
    List<VoiceArchivePerson> people,
    List<VoicePerson> saved,
  ) async {
    final store = repo.store;
    final staging = await store.staging();
    final List<VoicePerson> restored;
    try {
      restored = await _stage(archive, people, staging.path);
    } catch (e) {
      if (kDebugMode) debugPrint('[VoiceBackupRestore] a clip from the backup not written: $e');
      await _deleteStaging(staging);
      await repo.replaceAllRows(saved);
      return false;
    }

    final trashToken = await store.trash([for (final x in saved) for (final c in x.clips) c.fileName]);
    final placed = <String>[];
    try {
      for (final person in restored) {
        for (final c in person.clips) {
          await store.adopt(p.join(staging.path, c.fileName), profileId: c.profileId, clipId: c.id);
          placed.add(c.fileName);
        }
      }
      await repo.replaceAllRows(restored);
    } catch (e) {
      if (kDebugMode) debugPrint('[VoiceBackupRestore] voice profiles not swapped, the saved ones are put back: $e');
      for (final name in placed) {
        await store.delete(name);
      }
      await store.restore(trashToken);
      await repo.replaceAllRows(saved);
      await _deleteStaging(staging);
      return false;
    }

    await store.keepOnly({for (final x in restored) for (final c in x.clips) c.fileName});
    return true;
  }

  /// Writes every clip of [people] to [stagingPath] (at its store name) and
  /// returns the rows to save, with the backup's ids: a recording's last
  /// pick and a transcript's matches point at them. A repeated person is
  /// left out, a repeated clip id gets a new one, and a clip whose audio
  /// isn't in the zip is left out.
  static Future<List<VoicePerson>> _stage(
    BackupZipReader archive,
    List<VoiceArchivePerson> people,
    String stagingPath,
  ) async {
    final now = DateTime.now();
    final seenPeople = <String>{}, seenClips = <String>{};
    final restored = <VoicePerson>[];
    for (final person in people) {
      if (!seenPeople.add(person.archiveId)) continue;
      final clips = <ProfileClip>[];
      for (final clip in person.clips) {
        final entry = archive.findFile(clip.file);
        if (entry == null || !entry.isFile) continue;
        var clipId = clip.id ?? _uuid.v4();
        if (!seenClips.add(clipId)) seenClips.add(clipId = _uuid.v4());
        final fileName = VoiceClipStore.fileNameFor(person.archiveId, clipId);
        final path = p.join(stagingPath, fileName);
        await Directory(p.dirname(path)).create(recursive: true);
        await archive.writeEntry(entry, path);
        clips.add(ProfileClip(
          id: clipId,
          profileId: person.archiveId,
          fileName: fileName,
          durationMs: clip.durationMs,
          source: clip.source,
          recordingId: clip.recordingId,
          sourceTitle: clip.sourceTitle,
          sourceStartMs: clip.startMs,
          orderIndex: clips.length,
          createdAt: now,
        ));
      }
      restored.add(VoicePerson(
        profile: VoiceProfile(
          id: person.archiveId,
          name: person.name,
          colorIndex: person.color,
          sortOrder: restored.length,
          createdAt: now,
        ),
        clips: clips,
      ));
    }
    return restored;
  }

  static Future<void> _deleteStaging(Directory staging) async {
    try {
      if (await staging.exists()) await staging.delete(recursive: true);
    } on FileSystemException {
      // Best effort: the next restore empties the staging folder first.
    }
  }
}
