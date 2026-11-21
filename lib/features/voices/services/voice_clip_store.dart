// The voice clip files: `<app documents>/voices/<profileId>/<clipId>.m4a`.
// A deleted clip is moved to `voices/.trash/<token>/` (same relative path)
// so Undo can bring it back; trash older than an hour is removed the first
// time the store is used in a run.

import 'dart:io';
import 'dart:math';

import 'package:holo/core/config/app_tuning.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class VoiceClipStore {
  /// [root]: the folder for tests; default `<app documents>/voices`.
  VoiceClipStore({Future<Directory> Function()? root}) : _rootOf = root ?? _defaultRoot;

  static const folderName = 'voices';
  static const _trashName = '.trash';

  /// Trash older than this (app.json `keptMinutes`) is removed on first use.
  static Duration get trashKeep => appTuning.voiceClipTrashKept;

  static Future<Directory> _defaultRoot() async =>
      Directory(p.join((await getApplicationDocumentsDirectory()).path, folderName));

  final Future<Directory> Function() _rootOf;
  Future<Directory>? _root;
  static final _random = Random();

  /// The root folder, created (and the old trash purged) the first time.
  Future<Directory> root() => _root ??= _open();

  Future<Directory> _open() async {
    final dir = await _rootOf();
    await dir.create(recursive: true);
    await _purgeTrash(dir);
    return dir;
  }

  /// `<profileId>/<clipId>.m4a`.
  static String fileNameFor(String profileId, String clipId) => '$profileId/$clipId.m4a';

  /// The absolute path of a stored clip ([fileName] is relative to the root).
  Future<String> absolute(String fileName) async => p.join((await root()).path, fileName);

  /// Moves [srcPath] into the store as [profileId]'s clip [clipId] (a rename,
  /// or copy + delete across file systems; replaces a file already there).
  /// The caller must not use [srcPath] afterwards. Returns the relative name.
  Future<String> adopt(String srcPath, {required String profileId, required String clipId}) async {
    final name = fileNameFor(profileId, clipId);
    final dest = File(await absolute(name));
    await dest.parent.create(recursive: true);
    if (p.equals(p.normalize(srcPath), p.normalize(dest.path))) return name;
    await _move(File(srcPath), dest);
    return name;
  }

  /// Deletes a stored clip for good (missing files are fine).
  Future<void> delete(String fileName) async {
    final f = File(await absolute(fileName));
    if (await f.exists()) await f.delete();
    await _dropIfEmpty(f.parent, await root());
  }

  /// Moves [fileNames] to a new trash folder; returns its token for
  /// [restore]. Missing files are skipped.
  Future<String> trash(Iterable<String> fileNames) async {
    final dir = await root();
    final token = '${DateTime.now().millisecondsSinceEpoch}_${_random.nextInt(1 << 32).toRadixString(36)}';
    final bin = p.join(dir.path, _trashName, token);
    for (final name in fileNames) {
      final f = File(p.join(dir.path, name));
      if (!await f.exists()) continue;
      final dest = File(p.join(bin, name));
      await dest.parent.create(recursive: true);
      await _move(f, dest);
      await _dropIfEmpty(f.parent, dir);
    }
    return token;
  }

  /// Moves everything in trash [token] back where it was (replacing files
  /// there) and removes the trash folder.
  Future<void> restore(String token) async {
    final dir = await root();
    final bin = Directory(p.join(dir.path, _trashName, token));
    if (!await bin.exists()) return;
    await for (final e in bin.list(recursive: true)) {
      if (e is! File) continue;
      final dest = File(p.join(dir.path, p.relative(e.path, from: bin.path)));
      await dest.parent.create(recursive: true);
      await _move(e, dest);
    }
    await bin.delete(recursive: true);
  }

  /// Removes every clip and the trash (restore from a backup, delete all).
  Future<void> wipeAll() async {
    final dir = await root();
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
  }

  /// Removes a person's folder once its last clip has left (deleting a
  /// person, or their last clip). Never [root] itself; a folder that isn't
  /// empty, or is in use, is left alone.
  static Future<void> _dropIfEmpty(Directory folder, Directory root) async {
    if (!p.isWithin(root.path, folder.path)) return;
    try {
      if (await folder.list().isEmpty) await folder.delete();
    } on FileSystemException {
      // Gone already, or a clip arrived meanwhile: keep it.
    }
  }

  static Future<void> _move(File from, File to) async {
    if (await to.exists()) await to.delete();
    try {
      await from.rename(to.path);
    } on FileSystemException {
      await from.copy(to.path);
      await from.delete();
    }
  }

  static Future<void> _purgeTrash(Directory dir) async {
    final trash = Directory(p.join(dir.path, _trashName));
    if (!await trash.exists()) return;
    final cutoff = DateTime.now().subtract(trashKeep).millisecondsSinceEpoch;
    await for (final e in trash.list()) {
      final made = int.tryParse(p.basename(e.path).split('_').first);
      if (made == null || made < cutoff) {
        try {
          await e.delete(recursive: true);
        } on FileSystemException {
          // Tried again at the next purge.
        }
      }
    }
  }
}
