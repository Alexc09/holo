import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/local_ai/local_model_store.dart' show formatModelSize;
import '../../home/services/audio_import_service.dart';
import '../../home/services/recording_rename.dart';
import 'backup_errors.dart';
import 'backup_zip.dart';
import 'restore_swap.dart';

/// Bytes free where holo keeps its files; null when the phone can't say.
typedef FreeBytes = Future<int?> Function();

/// The audio part of a restore: which files are on the phone already, how
/// much room the rest needs, and the copies.
class RestoreAudio {
  RestoreAudio(this._archive, this._swap, {required this._freeBytes, this._cancelToken, this._onStep});

  final BackupZipReader _archive;
  final RestoreSwap _swap;
  final FreeBytes _freeBytes;
  final BackupCancelToken? _cancelToken;
  final RestoreStepHook? _onStep;

  /// Whether a backup's database may give a recording this [path]: deleting the
  /// recording deletes the file there, so it must be a full path to audio.
  static bool isAudioPath(String path) =>
      p.isAbsolute(path) && !p.split(path).contains('..') && AudioImportService.isSupported(path);

  /// Every audio file in the backup.
  late final entries = [
    for (final f in _archive.files)
      if (f.name.startsWith('audio/') && f.isFile) f,
  ];

  /// The least a restore must write, before the backup's database can say
  /// which files are really needed: [otherBytes] and the audio that can't be
  /// on the phone yet, because no file of the library ([onPhone]) has its size.
  Future<void> checkSpaceForSureCopies(
    int otherBytes,
    Iterable<Recording> onPhone, {
    required String? pickedFolder,
    required bool Function(BackupZipEntry entry) isWanted,
  }) async {
    var needed = otherBytes;
    if (_sharesStorage(pickedFolder)) {
      final sizes = {for (final r in onPhone) await _sizeOf(r.audioFilePath)};
      for (final entry in entries) {
        if (isWanted(entry) && !sizes.contains(entry.size)) needed += entry.size;
      }
    }
    await _checkSpace(needed);
  }

  /// Puts [wanted]'s audio (entry → its recording) in [folder] and returns
  /// each recording's path. A file already on the phone byte for byte
  /// ([before]: the library being replaced, by id) stays where it is. The
  /// room the others need, with [otherBytes], is checked before the first copy.
  /// [taken]: the paths, in lower case, of the backup's recordings without
  /// audio in it; no other recording gets one of them.
  Future<Map<String, String>> restore(
    Map<BackupZipEntry, Recording> wanted, {
    required Map<String, Recording> before,
    required Set<String> taken,
    required String folder,
    required String internalFolder,
    required int otherBytes,
    required void Function(int done) onDone,
  }) async {
    final paths = <String, String>{};
    final toCopy = <BackupZipEntry, Recording>{};
    for (final MapEntry(key: entry, value: recording) in wanted.entries) {
      final old = before[recording.id];
      if (old != null &&
          old.title == recording.title &&
          !taken.contains(old.audioFilePath.toLowerCase()) &&
          await _archive.sameContent(old.audioFilePath, entry)) {
        // Restoring onto the same phone: this recording's file is already
        // here, byte for byte. Keep it (no copy, same name).
        paths[recording.id] = old.audioFilePath;
        onDone(paths.length);
      } else {
        toCopy[entry] = recording;
      }
      _cancelToken?.throwIfCancelled();
    }

    await _checkSpace(
        otherBytes + (_sharesStorage(folder) ? toCopy.keys.fold<int>(0, (sum, entry) => sum + entry.size) : 0));

    for (final MapEntry(key: entry, value: recording) in toCopy.entries) {
      try {
        paths[recording.id] = await _copy(entry, recording.title, folder, taken);
      } catch (_) {
        if (folder == internalFolder || (_cancelToken?.isCancelled ?? false)) rethrow;
        // SAF grant lost (e.g. after reinstall); fall back to internal storage
        paths[recording.id] = await _copy(entry, recording.title, internalFolder, taken);
      }
      _cancelToken?.throwIfCancelled();
      onDone(paths.length);
    }
    return paths;
  }

  /// Copies [entry] under a new name in [folder]: named like every recording
  /// ("Team sync.m4a", "Team sync (1).m4a"), never over a file already there.
  /// An extension holo doesn't know becomes the recorder's own: the audio is
  /// kept whole, the zip's text isn't.
  Future<String> _copy(BackupZipEntry entry, String title, String folder, Set<String> taken) async {
    final ext = AudioImportService.isSupported(entry.name) ? p.extension(entry.name) : '.m4a';
    final path = await freeAudioPath(folder, title, ext, taken: taken);
    final file = File(path);
    await file.create(exclusive: true);
    try {
      await _swap.noteCopied(path, entry.size);
      await _onStep?.call(RestoreStep.copyingAudio);
      await _archive.writeEntry(entry, path);
      if (await file.length() != entry.size) throw FileSystemException('Not written completely', path);
      await _onStep?.call(RestoreStep.audioCopied);
    } catch (_) {
      await file.delete();
      await _swap.noteGone(path);
      rethrow;
    }
    return path;
  }

  Future<void> _checkSpace(int needed) async {
    final free = await _freeBytes();
    if (free == null || free >= needed) return;
    throw Exception(AppText.pickNoSpaceSub(formatModelSize(needed), formatModelSize(free)));
  }

  /// Whether [folder] fills the storage [_freeBytes] measures: all but a
  /// memory card, whose free space holo can't read.
  static bool _sharesStorage(String? folder) =>
      folder == null || !folder.startsWith('/storage/') || folder.startsWith('/storage/emulated/');

  static Future<int?> _sizeOf(String path) async {
    try {
      return await File(path).length();
    } on FileSystemException {
      return null;
    }
  }
}
