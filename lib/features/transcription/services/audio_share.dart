import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/config/app_tuning.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/share_sheet.dart';
import '../../../core/utils/filename_sanitizer.dart';
import '../../../core/widgets/glass_toasts.dart';
import 'export_service.dart';

/// Hooks for [shareRecordingAudio] (replaced in tests).
class AudioShare {
  AudioShare._();

  @visibleForTesting
  static Future<Directory> Function() tempDir = getTemporaryDirectory;

  @visibleForTesting
  static Future<void> Function(List<XFile> files, {String? subject, Rect? sharePositionOrigin}) shareFiles =
      (files, {subject, sharePositionOrigin}) =>
          Share.shareXFiles(files, subject: subject, sharePositionOrigin: sharePositionOrigin);
}

/// The audio's extension as the share tray shows it (".m4a"; imports keep
/// their own, e.g. ".mp3").
String audioExtension(Recording r) {
  final ext = p.extension(r.audioFilePath).toLowerCase();
  return ext.isEmpty ? '.m4a' : ext;
}

/// Shares [recording]'s audio file through the system share sheet, named
/// after its title ("Weekly sync.m4a"). Shared by path: share_plus copies the
/// file natively, nothing is read into memory. When the file on disk has
/// another name, a symbolic link with the title's name is shared instead
/// (share_plus copies what it points to). Missing file: a plain toast.
Future<void> shareRecordingAudio(BuildContext context, Recording recording) async {
  final source = File(recording.audioFilePath);
  if (!await source.exists()) {
    if (context.mounted) {
      showHoloToast(context, 'Couldn’t find the audio file', sub: 'It may have been moved or deleted outside holo');
    }
    return;
  }
  final title = recording.title.trim();
  final name = '${title.isEmpty ? 'Recording' : sanitizeFilename(title)}${audioExtension(recording)}';
  var path = source.path;
  if (p.basename(path) != name) {
    final dir = Directory(p.join((await AudioShare.tempDir()).path, 'share_audio'));
    // Only links live here: deleting them never touches the recordings.
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    final link = p.join(dir.path, name);
    try {
      await Link(link).create(source.absolute.path);
    } catch (_) {
      await source.copy(link); // no symlinks here: a native file copy
    }
    path = link;
  }
  if (!context.mounted) return;
  await openShareSheet(
    context,
    (origin) => AudioShare.shareFiles([XFile(path)], subject: recording.title, sharePositionOrigin: origin),
  );
}

/// At app start (not awaited): deletes the share copies earlier runs left in
/// the cache. share_plus copies every shared file into cache/share_plus and
/// only clears that folder when the next share starts, so a shared recording
/// could sit there for good. Files younger than [maxAge] stay: an app that
/// took the share may still be reading one. cache/share_audio holds only the
/// title-named links (or copies) of [shareRecordingAudio]; share_plus copied
/// them before the share sheet opened, so it is cleared whole. Links are
/// deleted, never what they point to. A transcript shared as a file
/// ([ExportService.exportToFile]) sits in the cache itself and goes by age
/// too. Quiet on failure. [maxAge] null: the
/// `keptMinutes` in app.json.
Future<void> sweepShareCaches({Duration? maxAge}) async {
  maxAge ??= appTuning.shareCopiesKept;
  try {
    final cache = (await AudioShare.tempDir()).path;
    final cutoff = DateTime.now().subtract(maxAge);
    Future<void> deleteOld(Stream<FileSystemEntity> found) async {
      await for (final e in found) {
        try {
          if (e is File && (await e.lastModified()).isBefore(cutoff)) await e.delete();
        } on FileSystemException {
          // Best effort: a copy that won't delete is tried again at the next start.
        }
      }
    }

    final copies = Directory(p.join(cache, 'share_plus'));
    if (await copies.exists()) await deleteOld(copies.list(recursive: true, followLinks: false));
    // Plain text is shared as text, never as a file.
    final exported = {
      for (final f in ExportFormat.values)
        if (f != ExportFormat.txt) '.${ExportService.extensionFor(f)}',
    };
    await deleteOld(
        Directory(cache).list(followLinks: false).where((e) => exported.contains(p.extension(e.path))));
    final links = Directory(p.join(cache, 'share_audio'));
    if (await links.exists()) await links.delete(recursive: true);
  } catch (_) {
    // Best effort (see above): the next start sweeps again.
  }
}
