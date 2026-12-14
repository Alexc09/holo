import 'dart:io';

import 'package:file_picker/file_picker.dart' show PlatformFile;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/app_text.dart';
import '../local_ai/local_model_store.dart' show formatModelSize;

/// A picked file the native side couldn't copy into holo's cache (Android's
/// MainActivity `onDocumentsPicked`, the iPhone's AppDelegate): the phone is
/// full, or the file couldn't be read where it is stored.
class PickCopyFailure {
  const PickCopyFailure({required this.noSpace, this.name, this.neededBytes, this.freeBytes});

  /// From the channel's error: code NO_SPACE or COPY_FAILED, details
  /// {name, needed, free} (Android; each may be missing). Null for any other
  /// error (no picker on the phone, one already open).
  static PickCopyFailure? fromError(PlatformException e) {
    if (e.code != 'NO_SPACE' && e.code != 'COPY_FAILED') return null;
    final d = e.details is Map ? e.details as Map : const {};
    int? bytes(Object? v) => v is num ? v.toInt() : null;
    return PickCopyFailure(
      noSpace: e.code == 'NO_SPACE',
      name: d['name'] as String?,
      neededBytes: bytes(d['needed']),
      freeBytes: bytes(d['free']),
    );
  }

  final bool noSpace;
  final String? name;

  /// What the picked files take (null when a provider didn't say).
  final int? neededBytes;
  final int? freeBytes;

  /// The toast's title.
  String get title => noSpace ? AppText.pickNoSpaceTitle : AppText.pickCopyFailedTitle;

  /// The line under it.
  String get sub {
    if (noSpace) {
      final (needed, free) = (neededBytes, freeBytes);
      return needed != null && free != null
          ? AppText.pickNoSpaceSub(formatModelSize(needed), formatModelSize(free))
          : AppText.pickNoSpaceSubUnknown;
    }
    final n = name;
    return n == null ? AppText.pickCopyFailedSubUnknown : AppText.pickCopyFailedSub(n);
  }
}

/// Android's document picker (ACTION_OPEN_DOCUMENT, MainActivity
/// `pickDocuments`): the picked files are copied into holo's cache
/// (`cache/picked/<n>/<name>`) with both streams closed, and come back as
/// [PlatformFile]s with a [PlatformFile.path] (never bytes).
///
/// Not file_picker's pickFiles: file_picker 8.3.7 never closes the provider's
/// input stream, so holo kept a link to e.g. the Downloads provider and
/// Android killed holo when that provider's process died ("depends on
/// provider … in dying proc android.process.media"), stopping a long import
/// or transcription.
class DocumentPicker {
  DocumentPicker._();

  static const _channel = MethodChannel('holo/hotkey');

  /// The cache folder the copies go in (swept by
  /// `BackupService.deleteStaleBackups`).
  static const folderName = 'picked';

  static int _pending = 0;
  static final _held = <String>{};

  /// True while a [pick] is open or its files are still being copied into
  /// the cache (the native side answers only once every copy is complete,
  /// so a path is never handed out half-copied). Restore waits for it, and
  /// the cache sweep leaves the picked folder alone meanwhile.
  static bool get busy => _pending > 0;

  /// True for a copy [pick] handed out that hasn't been [discard]ed yet (a
  /// restore may be reading it): the cache sweep keeps it.
  static bool holds(String path) => _held.contains(path);

  /// Says a failed copy on screen (the app's toasts, set in app.dart), so
  /// every screen that picks a file tells the user why nothing came in.
  static void Function(PickCopyFailure failure)? onCopyFailed;

  /// Opens the picker for [type] (a MIME type, "audio/*" or "*/*"), narrowed
  /// to [mimeTypes] when given. Null when cancelled, or when the file couldn't
  /// be copied (nothing is left behind then, and [onCopyFailed] says why).
  static Future<List<PlatformFile>?> pick({String type = '*/*', List<String>? mimeTypes, bool multiple = false}) async {
    _pending++;
    try {
      final list = await _channel.invokeListMethod<Map<Object?, Object?>>('pickDocuments', {
        'type': type,
        'mimeTypes': mimeTypes,
        'multiple': multiple,
      });
      if (list == null || list.isEmpty) return null;
      final files = [
        for (final m in list)
          PlatformFile(name: m['name']! as String, size: (m['size']! as num).toInt(), path: m['path']! as String),
      ];
      _held.addAll([for (final f in files) f.path!]);
      return files;
    } on PlatformException catch (e) {
      if (kDebugMode) debugPrint('[DocumentPicker] ${e.code}: ${e.message}');
      final failure = PickCopyFailure.fromError(e);
      if (failure != null) onCopyFailed?.call(failure);
      return null;
    } finally {
      _pending--;
    }
  }

  /// Where file_picker's pickFiles left its copies (full audio files from old
  /// imports). Nothing writes there any more: getDirectoryPath copies nothing.
  static const legacyFolderName = 'file_picker';

  /// Deletes [legacyFolderName] from the cache, whole. Called once at app
  /// start, not awaited; quiet on failure.
  static Future<void> deleteLegacyCache() async {
    try {
      final dir = Directory(p.join((await getTemporaryDirectory()).path, legacyFolderName));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {
      // Best effort, tried again at the next start: a leftover cache folder only takes space.
    }
  }

  /// One file, or null.
  static Future<PlatformFile?> pickOne({String type = '*/*', List<String>? mimeTypes}) async {
    final files = await pick(type: type, mimeTypes: mimeTypes);
    return files == null || files.isEmpty ? null : files.first;
  }

  /// Deletes a copy [pick] made, and its folder once empty. Quiet on failure.
  static Future<void> discard(String? path) async {
    if (path == null) return;
    _held.remove(path);
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
      final dir = file.parent;
      if (p.basename(dir.parent.path) == folderName && await dir.exists() && await dir.list().isEmpty) {
        await dir.delete();
      }
    } on FileSystemException {
      // Best effort: a copy left behind sits in the cache, which Android may clear.
    }
  }
}
