// Voice profiles in a zip: the "Export" / "Import" file of Settings › Voice
// profiles, and the voices part of a full backup (manifest v5).
//
// voices.json:
// {"kind":"holo-voices","schemaVersion":1,"createdAt":"…","people":[{"id":"…",
//  "name":"Sarah","color":2,"clips":[{"id":"…","file":"voices/Sarah/1.m4a",
//  "source":"recording","recordingId":"…","recordingTitle":"Weekly product sync",
//  "fileName":null,"startMs":754000,"durationMs":8400}]}]}
// plus each clip's audio at its "file" path. Folder names are the people's
// sanitized names, made unique. The "file" path is only ever used to find the
// zip entry; files are written to holo's own paths, never to a name from the zip.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/filename_sanitizer.dart';
import '../../backup/services/backup_zip.dart';
import '../models/voice_models.dart';
import 'voice_clip_store.dart';
import 'voice_repository.dart';

/// What a picked zip is.
enum VoiceFileKind { voices, fullBackup, other }

/// What to do with a person from the file whose name is already saved.
enum VoiceNameClash {
  /// Saved beside the one here, as "Sarah 2".
  keepBoth,

  /// The one here keeps their name and colour; their clips are swapped for
  /// the file's.
  replace,

  /// Not imported.
  skip,
}

class VoiceArchiveClip {
  const VoiceArchiveClip({
    this.id,
    required this.file,
    required this.source,
    this.recordingId,
    this.recordingTitle,
    this.fileName,
    this.startMs,
    required this.durationMs,
  });

  /// The clip's id on the phone it came from (kept by a backup restore).
  final String? id;

  /// The zip entry with the audio ("voices/Sarah/1.m4a").
  final String file;
  final VoiceClipSource source;

  /// The recording it was cut from (kept by a backup restore only).
  final String? recordingId;
  final String? recordingTitle;

  /// The imported audio file's name (source "file").
  final String? fileName;
  final int? startMs;
  final int durationMs;

  /// `ProfileClip.sourceTitle`: the recording's title or the file's name.
  String? get sourceTitle => recordingTitle ?? fileName;
}

class VoiceArchivePerson {
  const VoiceArchivePerson({required this.archiveId, required this.name, required this.color, required this.clips});

  /// The person's id on the phone the file came from.
  final String archiveId;
  final String name;
  final int color;
  final List<VoiceArchiveClip> clips;

  int get totalMs => clips.fold(0, (n, c) => n + c.durationMs);
}

class VoiceArchiveContents {
  const VoiceArchiveContents({required this.zipPath, required this.people});

  final String zipPath;
  final List<VoiceArchivePerson> people;
}

/// What a full backup holds for voice profiles ([VoiceArchive.readBackup]).
sealed class BackupVoices {
  const BackupVoices();
}

/// No voices.json (v4 and older backups): the restore leaves nobody saved.
class NoBackupVoices extends BackupVoices {
  const NoBackupVoices();
}

/// voices.json is there but couldn't be read: the restore keeps the people
/// saved now and says so.
class UnreadableBackupVoices extends BackupVoices {
  const UnreadableBackupVoices();
}

/// The backup's people (with the ids they had), to replace everyone saved.
class BackupPeople extends BackupVoices {
  const BackupPeople(this.people);

  final List<VoiceArchivePerson> people;
}

class VoiceImportResult {
  const VoiceImportResult({required this.names, required this.undo});

  /// The names the imported people have now ("Sarah 2"), replaced ones
  /// included, skipped ones not.
  final List<String> names;

  /// Removes the imported people and gives replaced people their old clips.
  final Future<void> Function() undo;
}

/// [VoiceArchive.read] refused the file; [kind] says what it is instead
/// (a full backup, or something else).
class VoiceArchiveException implements Exception {
  const VoiceArchiveException(this.kind);

  final VoiceFileKind kind;

  @override
  String toString() => kind == VoiceFileKind.fullBackup ? 'This is a full backup' : 'Not a voice profiles file';
}

class VoiceArchive {
  VoiceArchive(this.repo);

  final VoiceProfileRepository repo;

  static const kind = 'holo-voices';
  static const schemaVersion = 1;
  static const jsonEntry = 'voices.json';
  static const _backupManifest = 'backup_manifest.json';
  static const _folder = 'voices';
  static const _uuid = Uuid();

  /// A zip's own bytes: per file a local header (30 + name) and a central
  /// directory entry (46 + name); the end record (22) once.
  static const _localHeader = 30, _centralHeader = 46, _endRecord = 22;

  // ---- Export ----

  /// Writes [profileIds]' people (in that order; deleted ones left out) to
  /// `<cache>/holo_voices_YYYY-MM-DD.zip` and returns its path. A clip whose
  /// file is gone is left out.
  Future<String> exportPeople(List<String> profileIds) async {
    final people = await repo.getPeopleByIds(profileIds);
    final cache = await getTemporaryDirectory();
    final path = p.join(cache.path, 'holo_voices_${DateFormat('yyyy-MM-dd').format(DateTime.now())}.zip');
    final old = File(path);
    if (await old.exists()) await old.delete();
    final output = OutputFileStream(path);
    final zip = ZipFileEncoder()..createWithStream(output);
    try {
      await _addPeople(
        people,
        repo.store,
        addAudio: (audio, name) async => _addFromDisk(zip, audio, name),
        // Stored like the audio, so [exportBytes] knows its size exactly.
        addJson: (name, bytes) async => zip.addArchiveFile(ArchiveFile.noCompress(name, bytes.length, bytes)),
      );
      await zip.close();
    } catch (_) {
      await output.close();
      final partial = File(path);
      if (await partial.exists()) await partial.delete();
      rethrow;
    }
    return path;
  }

  /// How big [exportPeople]'s file for [people] will be ("about 218 KB"):
  /// the clip files as they are on disk, voices.json and the zip's headers,
  /// all stored. It was clip length × 64 kbps, about 5 % low: an m4a has its
  /// own headers and the encoder runs a little over its bitrate.
  Future<int> exportBytes(List<VoicePerson> people) async {
    final c = await _contents(people, repo.store);
    int entry(String name, int size) => _localHeader + _centralHeader + 2 * utf8.encode(name).length + size;
    var n = _endRecord + entry(jsonEntry, c.json.length);
    for (final (audio, name) in c.audio) {
      n += entry(name, await audio.length());
    }
    return n;
  }

  /// The voices part of a full backup: voices.json and every clip, for
  /// everyone saved (an empty list when nobody is). Written by the backup's
  /// zip isolate, like the rest of the backup.
  static Future<void> addToBackup(BackupZipWriter zip, AppDatabase db) async {
    final repo = VoiceProfileRepository(db);
    await _addPeople(
      await repo.getPeople(),
      repo.store,
      addAudio: (audio, name) => zip.addFile(audio.path, name, store: true),
      addJson: zip.addBytes,
    );
  }

  /// Adds every clip of [people] with [addAudio] (in order), then voices.json
  /// with [addJson].
  static Future<void> _addPeople(
    List<VoicePerson> people,
    VoiceClipStore store, {
    required Future<void> Function(File audio, String name) addAudio,
    required Future<void> Function(String name, List<int> bytes) addJson,
  }) async {
    final c = await _contents(people, store);
    for (final (audio, name) in c.audio) {
      await addAudio(audio, name);
    }
    await addJson(jsonEntry, c.json);
  }

  /// What a file of [people] holds: each clip's audio file and its name in
  /// the zip (in order; a clip whose file is gone is left out), and
  /// voices.json.
  static Future<({List<(File, String)> audio, List<int> json})> _contents(
      List<VoicePerson> people, VoiceClipStore store) async {
    final audioFiles = <(File, String)>[];
    final usedFolders = <String>{};
    final entries = <Map<String, Object?>>[];
    for (final person in people) {
      final folder = _uniqueFolder(person.name, usedFolders);
      final clips = <Map<String, Object?>>[];
      var n = 0;
      for (final c in person.clips) {
        final audio = File(await store.absolute(c.fileName));
        if (!await audio.exists()) continue;
        final file = '$_folder/$folder/${++n}.m4a';
        audioFiles.add((audio, file));
        clips.add({
          'id': c.id,
          'file': file,
          'source': c.source.name,
          'recordingId': c.recordingId,
          'recordingTitle': c.source == VoiceClipSource.file ? null : c.sourceTitle,
          'fileName': c.source == VoiceClipSource.file ? c.sourceTitle : null,
          'startMs': c.sourceStartMs,
          'durationMs': c.durationMs,
        });
      }
      entries.add({'id': person.id, 'name': person.name, 'color': person.profile.colorIndex, 'clips': clips});
    }
    final json = utf8.encode(const JsonEncoder.withIndent('  ').convert({
      'kind': kind,
      'schemaVersion': schemaVersion,
      'createdAt': DateTime.now().toIso8601String(),
      'people': entries,
    }));
    return (audio: audioFiles, json: json);
  }

  /// The person's sanitized name, "_1", "_2"… when taken (case ignored:
  /// "Sarah" and "sarah" are one folder on some storage).
  static String _uniqueFolder(String name, Set<String> used) {
    var base = sanitizeFilename(name);
    if (base.replaceAll('.', '').isEmpty) base = 'person';
    var folder = base;
    for (var n = 1; used.contains(folder.toLowerCase()); n++) {
      folder = '${base}_$n';
    }
    used.add(folder.toLowerCase());
    return folder;
  }

  /// Audio is stored, not deflated (already compressed).
  static void _addFromDisk(ZipFileEncoder zip, File file, String name) {
    final input = InputFileStream(file.path);
    try {
      zip.addArchiveFile(ArchiveFile.stream(name, input)..compression = CompressionType.none);
    } finally {
      input.closeSync();
    }
  }

  // ---- Reading ----

  /// What [zipPath] is. A full backup is checked first (it carries
  /// voices.json too); a file that isn't a zip is [VoiceFileKind.other].
  static Future<VoiceFileKind> detect(String zipPath) async {
    if (!await File(zipPath).exists()) return VoiceFileKind.other;
    InputFileStream? input;
    try {
      input = InputFileStream(zipPath);
      final archive = ZipDecoder().decodeStream(input);
      if (archive.findFile(_backupManifest) != null) return VoiceFileKind.fullBackup;
      return _decodeJson(archive) == null ? VoiceFileKind.other : VoiceFileKind.voices;
    } catch (_) {
      return VoiceFileKind.other;
    } finally {
      await input?.close();
    }
  }

  /// The people in a voice profiles file. Throws [VoiceArchiveException]
  /// with the file's kind when it isn't one.
  Future<VoiceArchiveContents> read(String zipPath) async {
    final found = await detect(zipPath);
    if (found != VoiceFileKind.voices) throw VoiceArchiveException(found);
    final input = InputFileStream(zipPath);
    try {
      final json = _decodeJson(ZipDecoder().decodeStream(input));
      if (json == null) throw const VoiceArchiveException(VoiceFileKind.other);
      return VoiceArchiveContents(zipPath: zipPath, people: _people(json));
    } finally {
      await input.close();
    }
  }

  /// voices.json when it is a holo voices file, else null.
  static Map<String, dynamic>? _decodeJson(Archive archive) {
    final entry = archive.findFile(jsonEntry);
    if (entry == null) return null;
    try {
      return _voicesJson(entry.content);
    } catch (_) {
      // Unreadable means not a holo voices file: null, and the caller says so.
    }
    return null;
  }

  static Map<String, dynamic>? _voicesJson(List<int> bytes) {
    final data = jsonDecode(utf8.decode(bytes));
    return data is Map<String, dynamic> && data['kind'] == kind ? data : null;
  }

  /// Whether [id] from a voices.json can name a clip file: ids become path
  /// parts (`<person>/<clip>.m4a`), so a hand-made backup's `../x` must
  /// never reach the disk. holo's own ids are UUIDs.
  static bool _isSafeId(Object? id) => id is String && RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(id);

  /// The people in voices.json; broken entries (and ids that aren't safe
  /// file names) are left out.
  static List<VoiceArchivePerson> _people(Map<String, dynamic> json) {
    final people = <VoiceArchivePerson>[];
    final list = json['people'];
    if (list is! List) return people;
    for (final raw in list) {
      if (raw is! Map) continue;
      final id = raw['id'], name = raw['name'];
      if (!_isSafeId(id) || name is! String || name.trim().isEmpty) continue;
      final clips = <VoiceArchiveClip>[];
      final rawClips = raw['clips'];
      if (rawClips is List) {
        for (final c in rawClips) {
          if (c is! Map) continue;
          final file = c['file'], ms = c['durationMs'];
          if (file is! String || ms is! int) continue;
          final source = VoiceClipSource.values.where((s) => s.name == c['source']).firstOrNull ?? VoiceClipSource.file;
          clips.add(VoiceArchiveClip(
            id: _isSafeId(c['id']) ? c['id'] as String : null,
            file: file,
            source: source,
            recordingId: c['recordingId'] is String ? c['recordingId'] as String : null,
            recordingTitle: c['recordingTitle'] is String ? c['recordingTitle'] as String : null,
            fileName: c['fileName'] is String ? c['fileName'] as String : null,
            startMs: c['startMs'] is int ? c['startMs'] as int : null,
            durationMs: ms,
          ));
        }
      }
      final color = raw['color'];
      people.add(VoiceArchivePerson(
        archiveId: id,
        name: name.trim(),
        color: color is int ? color % VoiceProfileRepository.colorCount : 0,
        clips: clips,
      ));
    }
    return people;
  }

  // ---- Import ----

  /// Adds the people of [c] whose archive id is in [archiveIds]. A name
  /// already saved follows [clashes] (keep both when it has no entry).
  /// Nobody who isn't in the file is changed. A clip whose audio is missing
  /// from the zip is left out.
  Future<VoiceImportResult> importPeople(
    VoiceArchiveContents c, {
    required Set<String> archiveIds,
    required Map<String, VoiceNameClash> clashes,
  }) async {
    final chosen = [for (final person in c.people) if (archiveIds.contains(person.archiveId)) person];
    if (chosen.isEmpty) return VoiceImportResult(names: const [], undo: () async {});

    final names = <String>[];
    final undos = <Future<void> Function()>[];
    final work = await Directory((await getTemporaryDirectory()).path).createTemp('voice_import_');
    final input = InputFileStream(c.zipPath);
    try {
      final archive = ZipDecoder().decodeStream(input);
      for (final person in chosen) {
        var name = person.name;
        final here = await _savedNamed(name);
        final clash = here == null ? null : (clashes[person.archiveId] ?? VoiceNameClash.keepBoth);
        if (clash == VoiceNameClash.skip) continue;

        final clips = <({VoiceArchiveClip clip, String path})>[];
        for (final clip in person.clips) {
          final entry = archive.findFile(clip.file);
          if (entry == null || !entry.isFile) continue;
          final path = p.join(work.path, '${_uuid.v4()}.m4a');
          await _writeEntry(entry, path);
          clips.add((clip: clip, path: path));
        }

        if (clash == VoiceNameClash.replace) {
          final removed = await repo.removeClips([for (final old in here!.clips) old.id]);
          final added = <String>[];
          for (final x in clips) {
            final row = await repo.addClip(
              here.id,
              audioPath: x.path,
              durationMs: x.clip.durationMs,
              source: x.clip.source,
              sourceTitle: x.clip.sourceTitle,
              sourceStartMs: x.clip.startMs,
            );
            added.add(row.id);
          }
          names.add(here.name);
          undos.add(() async {
            await repo.removeClips(added);
            await removed.undo();
          });
          continue;
        }

        if (clash == VoiceNameClash.keepBoth) name = await repo.freeName(name);
        final id = await _freeId(person.archiveId);
        await repo.insertPersonWithClips(
          id: id,
          name: name,
          colorIndex: person.color,
          clips: [
            for (final x in clips)
              (
                id: null,
                audioPath: x.path,
                durationMs: x.clip.durationMs,
                source: x.clip.source,
                recordingId: null,
                sourceTitle: x.clip.sourceTitle,
                sourceStartMs: x.clip.startMs,
              ),
          ],
        );
        names.add(name);
        undos.add(() async {
          await repo.deletePerson(id);
        });
      }
    } finally {
      await input.close();
      try {
        await work.delete(recursive: true);
      } on FileSystemException {
        // Best effort: a leftover temp folder only takes space.
      }
    }

    return VoiceImportResult(
      names: names,
      undo: () async {
        for (final undo in undos.reversed) {
          await undo();
        }
      },
    );
  }

  /// The id from the file when nobody on this phone has it, so a person
  /// deleted and imported back is ticked again where they were picked and
  /// their speaker links work (both are stored by id on the recordings).
  /// A taken or unsafe id gets a new one.
  Future<String> _freeId(String archiveId) async {
    if (_isSafeId(archiveId) && await repo.getPerson(archiveId) == null) return archiveId;
    return _uuid.v4();
  }

  /// The saved person called [name] (case and outer spaces ignored), or null.
  Future<VoicePerson?> _savedNamed(String name) async {
    final key = name.trim().toLowerCase();
    return (await repo.getPeople()).where((x) => x.name.trim().toLowerCase() == key).firstOrNull;
  }

  // ---- Full backup restore ----

  /// The voices part of a full backup, read and checked before the restore
  /// changes anything ([VoiceBackupRestore] then applies it). voices.json
  /// that isn't JSON, isn't a holo voices file or has no people list is
  /// [UnreadableBackupVoices]; a broken person or clip inside a good file is
  /// only left out, as in [read].
  static Future<BackupVoices> readBackup(BackupZipReader archive) async {
    final entry = archive.findFile(jsonEntry);
    if (entry == null) return const NoBackupVoices();
    try {
      final json = _voicesJson(await archive.content(entry));
      if (json != null && json['people'] is List) return BackupPeople(_people(json));
      if (kDebugMode) debugPrint('[VoiceArchive] voices.json in the backup is not a holo voices file');
    } catch (e) {
      if (kDebugMode) debugPrint('[VoiceArchive] voices.json in the backup not read: $e');
    }
    return const UnreadableBackupVoices();
  }

  /// Streams one zip entry to [path] (rewound first, as in backup_zip.dart).
  static Future<void> _writeEntry(ArchiveFile entry, String path) async {
    entry.rawContent?.getStream(decompress: false).reset();
    final out = OutputFileStream(path);
    try {
      entry.writeContent(out);
    } finally {
      await out.close();
    }
  }
}
