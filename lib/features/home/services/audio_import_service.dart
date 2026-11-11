import 'dart:io';
import 'package:holo/core/config/pref_keys.dart';
import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:path/path.dart' as p;
import '../../../core/database/app_database.dart';
import 'recording_rename.dart';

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
  /// (`FileType.custom`) let Android turn each extension into ONE MIME type
  /// (m4a → audio/mpeg), so files the system labels audio/mp4 were greyed out.
  /// The extension is checked after picking instead ([isSupported]).
  static const pickerType = FileType.audio;

  /// Whether [fileName]'s extension is one holo can transcribe.
  static bool isSupported(String fileName) {
    final ext = p.extension(fileName).toLowerCase();
    return ext.length > 1 && allowedExtensions.contains(ext.substring(1));
  }

  /// ".m4a, .mp4, .mp3, …" for the "can't import" message.
  static String get supportedList => allowedExtensions.map((e) => '.$e').join(', ');

  /// No `withData`: the picker would load each file into Java memory, and a
  /// big file crashes the app. [importFile] copies from the picker's cached
  /// copy on disk instead.
  Future<List<PlatformFile>?> pickAudioFiles() async {
    final result = await FilePicker.platform.pickFiles(
      type: pickerType,
      allowMultiple: true,
    );
    return result?.files;
  }

  /// Returns the new recording id. [onProgress] gets 0..1 while copying.
  Future<String> importFile(
    PlatformFile file,
    AppDatabase db, {
    String folder = 'Default',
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
      folder: Value(folder),
      audioFilePath: Value(destPath),
      durationMs: const Value(0),
      fileSize: Value(file.size),
      isTranscribed: const Value(false),
      createdAt: Value(DateTime.now()),
    ));
    await db.markJobRunning(id, JobStatus.importing);

    try {
      final dest = File(destPath);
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

      if (file.bytes != null) {
        final bytes = file.bytes!;
        final sink = dest.openWrite();
        const chunk = 1 << 20;
        for (var off = 0; off < bytes.length; off += chunk) {
          sink.add(bytes.sublist(off, (off + chunk).clamp(0, bytes.length)));
          await report(off + chunk);
        }
        await sink.close();
      } else {
        final source = File(file.path!);
        final sink = dest.openWrite();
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
      onProgress?.call(1);
      return id;
    } catch (e) {
      await db.markJobFailed(id, 'Couldn’t import “${file.name}”. Check the file and try again.');
      rethrow;
    }
  }

  Future<Directory> _getStorageDir() async {
    final prefs = await SharedPreferences.getInstance();
    final customFolder = prefs.getString(PrefKeys.storageFolder);
    if (customFolder != null && customFolder.isNotEmpty) {
      try {
        final dir = Directory(customFolder);
        if (!await dir.exists()) await dir.create(recursive: true);
        final testFile = File(p.join(dir.path, '.write_test'));
        await testFile.writeAsString('');
        await testFile.delete();
        return dir;
      } catch (_) {}
    }
    final docsDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docsDir.path, 'holo'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<int> _getDurationMs(String path) async {
    try {
      final player = AudioPlayer();
      final duration = await player.setFilePath(path);
      await player.dispose();
      return duration?.inMilliseconds ?? 0;
    } catch (_) {}
    return 0;
  }

  static String titleFromFilename(String filename) {
    final withoutExt = p.basenameWithoutExtension(filename);
    return withoutExt.replaceAll('_', ' ').replaceAll('-', ' ').trim();
  }
}
