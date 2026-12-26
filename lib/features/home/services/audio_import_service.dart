import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart' show PlatformFile;
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:uuid/uuid.dart';
import 'package:path/path.dart' as p;
import '../../../core/audio/audio_tools.dart';
import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/device_storage.dart' show isNoSpaceError;
import '../../../core/services/document_picker.dart';
import 'recording_rename.dart';
import '../../../core/services/recordings_folder.dart';

/// The recording was deleted for good while its file was being copied; the
/// copy is gone too.
class ImportDeletedException implements Exception {
  const ImportDeletedException();
}

/// Imports audio files. The row is inserted FIRST with `jobStatus = importing`
/// (N37), so Home shows "Importing · 30%" while the bytes are copied; the
/// duration is read afterwards and the row goes back to idle.
class AudioImportService {
  static const _uuid = Uuid();

  /// Formats every transcription provider takes as-is (OpenAI is the
  /// strictest: flac, mp3, mp4, m4a, ogg, wav, webm) or after the chunker's
  /// ffmpeg re-encode. `.opus`, `.3gp` and `.amr` are left out: OpenAI rejects
  /// them by file name on the single-request path.
  static const allowedExtensions = ['m4a', 'mp4', 'mp3', 'wav', 'aac', 'ogg', 'flac', 'webm'];

  /// The picker shows every audio file (`audio/*`). Filtering by extension
  /// let Android turn each extension into ONE MIME type (m4a → audio/mpeg),
  /// so files the system labels audio/mp4 were greyed out. The extension is
  /// checked after picking instead ([isSupported]).
  static const pickerType = 'audio/*';

  /// Whether [fileName]'s extension is one holo can transcribe.
  static bool isSupported(String fileName) {
    final ext = p.extension(fileName).toLowerCase();
    return ext.length > 1 && allowedExtensions.contains(ext.substring(1));
  }

  /// ".m4a, .mp4, .mp3, …" for the "can't import" message.
  static String get supportedList => allowedExtensions.map((e) => '.$e').join(', ');

  /// Never bytes: a big file in memory crashes the app. The picker copies
  /// each file into the cache ([DocumentPicker]); [importFile] copies from
  /// that copy on disk, and the caller discards it afterwards.
  Future<List<PlatformFile>?> pickAudioFiles() => DocumentPicker.pick(type: pickerType, multiple: true);

  /// What a failed import of [fileName] says: the toast's title and line,
  /// together the failed row's reason.
  static ({String title, String sub}) failureText(Object error, String fileName) => isNoSpaceError(error)
      ? (title: AppText.pickNoSpaceTitle, sub: AppText.pickNoSpaceSubUnknown)
      : (title: 'Couldn’t import “$fileName”', sub: 'Check the file and try again.');

  /// Returns the new recording id. [onProgress] gets 0..1 while copying.
  /// [folder] is asked in the same step as the row is saved: a folder
  /// renamed or deleted before that step gives its new name, and one renamed
  /// after it moves the row with its other recordings. Throws
  /// [ImportDeletedException] when the row was deleted meanwhile.
  Future<String> importFile(
    PlatformFile file,
    AppDatabase db, {
    String Function()? folder,
    void Function(double fraction)? onProgress,
  }) async {
    final storageDir = await _getStorageDir();
    await storageDir.create(recursive: true);

    final id = _uuid.v4();
    final ext = p.extension(file.name);
    final title = titleFromFilename(file.name);
    // Named after its title like every recording: "Lecture 4.mp3",
    // "Lecture 4 (1).mp3" on a clash (recording_rename.dart).
    final destPath = await freeAudioPath(storageDir.path, title, ext);

    await db.insertRecording(RecordingsCompanion(
      id: Value(id),
      title: Value(title),
      folder: Value(folder?.call() ?? 'Default'),
      audioFilePath: Value(destPath),
      durationMs: const Value(0),
      fileSize: Value(file.size),
      isTranscribed: const Value(false),
      createdAt: Value(DateTime.now()),
    ));
    await db.markJobRunning(id, JobStatus.importing);

    final dest = File(destPath);
    IOSink? sink;
    try {
      final total = file.size <= 0 ? null : file.size;
      var lastWritten = DateTime.fromMillisecondsSinceEpoch(0);
      var lastPercent = -1;
      Future<void> report(int copied) async {
        if (total == null) return;
        final f = (copied / total).clamp(0.0, 1.0);
        onProgress?.call(f);
        // Whole-percent changes, ≥ 2 s apart (D1: throttle writes).
        final pct = (f * 100).floor();
        final now = DateTime.now();
        if (pct != lastPercent && now.difference(lastWritten).inSeconds >= 2) {
          lastPercent = pct;
          lastWritten = now;
          await db.updateJobProgress(id, f);
        }
      }

      sink = dest.openWrite();
      // A failed write is reported by close() below.
      sink.done.ignore();
      if (file.bytes != null) {
        final bytes = file.bytes!;
        const chunk = 1 << 20;
        for (var off = 0; off < bytes.length; off += chunk) {
          sink.add(bytes.sublist(off, (off + chunk).clamp(0, bytes.length)));
          await report(off + chunk);
        }
        await sink.close();
      } else {
        final source = File(file.path!);
        var copied = 0;
        await for (final part in source.openRead()) {
          sink.add(part);
          copied += part.length;
          await report(copied);
        }
        await sink.close();
      }

      final fileSize = await dest.length();
      final durationMs = await _getDurationMs(destPath);
      await db.updateRecording(RecordingsCompanion(
        id: Value(id),
        durationMs: Value(durationMs),
        fileSize: Value(fileSize),
      ));
      await db.markJobIdle(id);
      // Renamed while it copied? The file catches up now.
      await syncAudioFileName(db, id);
      if (await db.getRecording(id) == null) throw const ImportDeletedException();
      onProgress?.call(1);
      return id;
    } catch (e) {
      // First: on a full phone the row can only be saved once the space is free.
      await _deleteCopy(dest, sink);
      // Deleted meanwhile: whatever failed, there is no row to say it on.
      if (await db.getRecording(id) == null) throw const ImportDeletedException();
      final why = failureText(e, file.name);
      await db.markJobFailed(id, '${why.title}. ${why.sub}');
      rethrow;
    }
  }

  /// Deletes the half-written copy of a failed import.
  static Future<void> _deleteCopy(File copy, IOSink? sink) async {
    try {
      await sink?.close();
    } catch (_) {
      // The write that failed the import, reported again.
    }
    try {
      if (await copy.exists()) await copy.delete();
    } on FileSystemException catch (e) {
      // The import failed either way; the copy only takes up space.
      if (kDebugMode) debugPrint('[Import] half-written copy left behind: ${e.osError?.message ?? e.message}');
    }
  }

  /// The picked folder when holo can save there, else its own
  /// (recordings_folder.dart, shared with the recorder and restore).
  Future<Directory> _getStorageDir() async => Directory(await recordingsFolderPath());

  Future<int> _getDurationMs(String path) async => await AudioTools.instance.durationMs(path) ?? 0;

  static String titleFromFilename(String filename) {
    final withoutExt = p.basenameWithoutExtension(filename);
    return withoutExt.replaceAll('_', ' ').replaceAll('-', ' ').trim();
  }
}
