import 'dart:io';

import 'package:file_picker/file_picker.dart' show PlatformFile;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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

  /// Opens the picker for [type] (a MIME type, "audio/*" or "*/*"), narrowed
  /// to [mimeTypes] when given. Null when cancelled, or when the file couldn't
  /// be read (nothing is left behind then).
  static Future<List<PlatformFile>?> pick({String type = '*/*', List<String>? mimeTypes, bool multiple = false}) async {
    try {
      final list = await _channel.invokeListMethod<Map<Object?, Object?>>('pickDocuments', {
        'type': type,
        'mimeTypes': mimeTypes,
        'multiple': multiple,
      });
      if (list == null || list.isEmpty) return null;
      return [
        for (final m in list)
          PlatformFile(name: m['name']! as String, size: (m['size']! as num).toInt(), path: m['path']! as String),
      ];
    } on PlatformException catch (e) {
      if (kDebugMode) debugPrint('[DocumentPicker] ${e.code}: ${e.message}');
      return null;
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
