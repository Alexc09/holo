import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import '../../../core/services/document_picker.dart';
import 'backup_errors.dart';

/// Copies a finished backup into a folder the user picked, and sweeps old
/// exports out of holo's cache.
class BackupSaver {
  /// Copies the finished backup [zipPath] into [dir] in 1 MB chunks, reporting
  /// 0..1 by bytes, and returns only after the copy is flushed and closed (so
  /// "Saved" never shows for a file still being written). Then deletes the
  /// cache copy. A failed copy leaves no partial file behind.
  ///
  /// Never opens an existing file: the name gets " (1)", " (2)"… instead.
  /// Under scoped storage holo can't open another app's file (the old app's
  /// same-day holo_backup_YYYYMMDD.zip in Download/RECORDINGS gave "Permission
  /// to access file … is denied"), and the user's file must not be replaced.
  /// Failures throw [BackupSaveException] with a plain-words reason.
  Future<String> saveBackupTo(String zipPath, String dir, {void Function(double)? onProgress}) async {
    final source = File(zipPath);
    if (!await source.exists()) {
      throw const BackupSaveException('The backup is no longer in holo’s storage. Make a new backup.');
    }
    final total = await source.length();
    final (target, created) = await _createUnderFreeName(dir, p.basename(zipPath));
    final input = await source.open();
    RandomAccessFile? output = created;
    try {
      final buffer = Uint8List(1 << 20);
      var done = 0;
      while (true) {
        final n = await input.readInto(buffer);
        if (n == 0) break;
        await output.writeFrom(buffer, 0, n);
        done += n;
        onProgress?.call(total == 0 ? 1 : done / total);
      }
      await output.flush();
      await output.close();
      output = null;
    } catch (e) {
      // [target] is a file this call created, so removing the partial copy
      // never touches anything else.
      try {
        await output?.close();
        if (await target.exists()) await target.delete();
      } on FileSystemException {
        // Best effort: the error thrown below is the one that matters.
      }
      throw BackupSaveException(_saveFailureReason(e));
    } finally {
      await input.close();
    }
    await source.delete();
    return target.path;
  }

  /// Creates a NEW file in [dir] named [name], or "name (1).ext", "name (2).ext"…
  /// when that name is taken. A name that exists, or that can't be created
  /// (a file another app owns can be invisible to holo), is skipped.
  static Future<(File, RandomAccessFile)> _createUnderFreeName(String dir, String name) async {
    final base = p.basenameWithoutExtension(name);
    final ext = p.extension(name);
    Object? lastError;
    for (var i = 0; i < 20; i++) {
      final file = File(p.join(dir, i == 0 ? name : '$base ($i)$ext'));
      try {
        if (await file.exists()) continue;
        await file.create(exclusive: true);
      } catch (e) {
        lastError = e;
        continue;
      }
      try {
        return (file, await file.open(mode: FileMode.write));
      } catch (e) {
        try {
          await file.delete(); // the empty file this call just created
        } on FileSystemException {
          // Best effort: the error thrown below is the one that matters.
        }
        throw BackupSaveException(_saveFailureReason(e));
      }
    }
    throw BackupSaveException(_saveFailureReason(lastError));
  }

  /// Why a save failed, in words the user can act on.
  static String _saveFailureReason(Object? e) {
    final errno = e is FileSystemException ? e.osError?.errorCode : null;
    return switch (errno) {
      28 || 122 => 'There isn’t enough free space there. Free up space or pick another folder.', // ENOSPC, EDQUOT
      2 || 20 => 'That folder isn’t there any more. Pick another folder.', // ENOENT, ENOTDIR
      1 || 13 || 30 => 'That folder doesn’t allow holo to save files. Pick another folder, or use Share.', // EPERM, EACCES, EROFS
      _ => 'Couldn’t save there. Pick another folder, or use Share.',
    };
  }

  /// Deletes exports left in holo's cache by earlier runs: unsaved or shared
  /// backups (holo_backup_*.zip, hundreds of MB each) and settings files
  /// (holo_settings_*.json), voice profile exports (holo_voices_*.zip), plus
  /// zips and settings files the document picker
  /// cached for a restore or import. Run before a backup or settings export
  /// and at app start.
  static Future<void> deleteStaleBackups() async {
    try {
      final cache = await getTemporaryDirectory();
      if (!cache.existsSync()) return;
      for (final f in cache.listSync().whereType<File>()) {
        final name = p.basename(f.path);
        if ((name.startsWith('holo_backup_') && name.endsWith('.zip')) ||
            (name.startsWith('holo_voices_') && name.endsWith('.zip')) ||
            (name.startsWith('holo_settings_') && name.endsWith('.json'))) {
          await f.delete();
        }
      }
      // Not while a pick is still copying (its half-written file would be
      // deleted under it), nor a copy handed out and not yet discarded (a
      // restore may be reading it).
      final picked = Directory(p.join(cache.path, DocumentPicker.folderName));
      if (picked.existsSync() && !DocumentPicker.busy) {
        for (final f in picked.listSync(recursive: true).whereType<File>()) {
          final lower = f.path.toLowerCase();
          if ((lower.endsWith('.zip') || lower.endsWith('.json')) && !DocumentPicker.holds(f.path)) await f.delete();
        }
      }
    } catch (_) {
      // Housekeeping only: never fail an export or app start over it.
    }
  }
}
