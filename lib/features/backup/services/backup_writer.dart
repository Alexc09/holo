import 'dart:io';
import 'dart:convert';
import 'package:archive/archive_io.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:intl/intl.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/filename_sanitizer.dart';
import '../../voices/services/voice_archive.dart';
import 'backup_errors.dart';
import 'backup_saver.dart';
import 'settings_transfer.dart';
import 'transcript_json.dart';

/// Makes the full backup zip: manifest, settings, database, audio with its
/// transcript JSON, and the voice profiles.
class BackupWriter {
  /// Zip manifest version. 3 = v1 zips (DB + audio + transcript JSON);
  /// 4 = adds `settings.json` and the v5 transcript JSON fields; 5 = adds
  /// the voice profiles (`voices.json` + `voices/`). Import accepts every
  /// version up to this one.
  static const manifestSchemaVersion = 5;
  static const settingsEntry = 'settings.json';

  /// [onUnreadableAudio]: how many recordings' audio couldn't be read and
  /// was left out (the rest of the backup, transcripts included, is made).
  Future<String> exportBackup(
    AppDatabase db, {
    void Function(double, String)? onProgress,
    BackupCancelToken? cancelToken,
    void Function(int count)? onUnreadableAudio,
  }) async {
    onProgress?.call(0.0, 'Preparing backup...');

    final dbPath = await AppDatabase.databasePath();
    final dbFile = File(dbPath);

    if (!dbFile.existsSync()) {
      throw Exception('Database file not found');
    }

    onProgress?.call(0.1, 'Reading recordings...');
    final allRecordings = await db.getAllRecordings();
    cancelToken?.throwIfCancelled();

    await BackupSaver.deleteStaleBackups();

    // The zip is written straight to disk entry by entry: building it in
    // memory runs out of memory for a backup of a few hundred MB.
    final cacheDir = await getTemporaryDirectory();
    final dateStr = DateFormat('yyyyMMdd').format(DateTime.now());
    final outputPath = p.join(cacheDir.path, 'holo_backup_$dateStr.zip');
    final output = OutputFileStream(outputPath);
    final zip = ZipFileEncoder()..createWithStream(output);
    try {
      final skipped = await _addBackupEntries(zip, db, dbFile, allRecordings, onProgress, cancelToken);
      if (skipped > 0) onUnreadableAudio?.call(skipped);
      cancelToken?.throwIfCancelled();
      onProgress?.call(0.95, 'Finishing backup...');
      await _letUiPaint();
      await zip.close();
    } catch (_) {
      // A cancelled or failed export leaves no half-written zip behind.
      await output.close();
      final partial = File(outputPath);
      if (partial.existsSync()) await partial.delete();
      rethrow;
    }

    onProgress?.call(1.0, 'Backup complete');
    return outputPath;
  }

  /// Returns how many recordings' audio couldn't be read (left out).
  Future<int> _addBackupEntries(
    ZipFileEncoder zip,
    AppDatabase db,
    File dbFile,
    List<Recording> allRecordings,
    void Function(double, String)? onProgress,
    BackupCancelToken? cancelToken,
  ) async {
    // existsSync is true for a file holo may not read (Android 10 and older:
    // audio in Download after Storage was turned off), so each file is opened
    // first; one that can't be is left out and counted, never the whole backup.
    var unreadable = 0;
    final withAudio = <Recording>[];
    for (final r in allRecordings) {
      final f = File(r.audioFilePath);
      if (!f.existsSync()) continue;
      if (canReadFile(f)) {
        withAudio.add(r);
      } else {
        unreadable++;
      }
    }
    final names = archiveNames(allRecordings);

    // Add manifest
    final manifest = {
      'schemaVersion': manifestSchemaVersion,
      'createdAt': DateTime.now().toIso8601String(),
      'audioFileCount': allRecordings.length,
      // Restore finds each audio file and transcript by this, not by title.
      archiveNamesKey: {for (final r in withAudio) names[r.id]!: r.id},
    };
    final manifestBytes = utf8.encode(jsonEncode(manifest));
    zip.addArchiveFile(ArchiveFile('backup_manifest.json', manifestBytes.length, manifestBytes));

    // Add settings (D-S5): the same map as "Export settings"
    final settingsBytes = utf8.encode(const JsonEncoder.withIndent('  ').convert(await SettingsTransfer().buildSettingsMap()));
    zip.addArchiveFile(ArchiveFile(settingsEntry, settingsBytes.length, settingsBytes));

    // Progress follows bytes written (0.2 → 0.95), and each step is announced
    // BEFORE its synchronous zip write, with a pause so the dialog can paint
    // it. The old count ("10/11") stayed on screen through the slowest step.
    final totalBytes = dbFile.lengthSync() + withAudio.fold<int>(0, (sum, r) => sum + File(r.audioFilePath).lengthSync());
    var doneBytes = 0;
    double progressNow() => 0.2 + 0.75 * (totalBytes == 0 ? 1 : doneBytes / totalBytes);

    // Add database file (import looks it up by name)
    onProgress?.call(progressNow(), 'Adding database...');
    await _letUiPaint();
    _addFromDisk(zip, dbFile, AppDatabase.fileName);
    doneBytes += dbFile.lengthSync();

    // Add audio files and transcript JSON files
    final totalFiles = withAudio.length;
    int addedFiles = 0;

    for (final recording in withAudio) {
      cancelToken?.throwIfCancelled();
      final audioFile = File(recording.audioFilePath);
      if (audioFile.existsSync()) {
        final audioBytes = audioFile.lengthSync();
        onProgress?.call(progressNow(), 'Adding recording ${addedFiles + 1} of $totalFiles (${megabytes(audioBytes)})...');
        await _letUiPaint();
        final ext = p.extension(recording.audioFilePath);
        final exportName = names[recording.id]!;

        try {
          _addFromDisk(zip, audioFile, 'audio/$exportName$ext', store: true);
        } on FileSystemException {
          // Opened fine a moment ago; it fails when opened, before anything
          // of it is written, so the zip stays whole.
          unreadable++;
          addedFiles++;
          continue;
        }
        doneBytes += audioBytes;

        // Export transcript as JSON with same base name
        final transcript = await db.getTranscriptForRecording(recording.id);
        if (transcript != null) {
          final segments = await db.getSegments(transcript.id);
          final tags = await db.getTagsForRecording(recording.id);
          final chat = await db.getChatMessages(recording.id);
          final transcriptData = TranscriptJson.build(
            recording: recording,
            transcript: transcript,
            segmentList: segments,
            tagList: tags,
            chatList: chat,
          );
          final jsonBytes = utf8.encode(const JsonEncoder.withIndent('  ').convert(transcriptData));
          zip.addArchiveFile(ArchiveFile('transcripts/$exportName.json', jsonBytes.length, jsonBytes));
        }

        addedFiles++;
      }
    }

    // Voice profiles (v5): every person and clip, restored as a whole.
    cancelToken?.throwIfCancelled();
    await VoiceArchive.addToBackup(zip, db);
    return unreadable;
  }

  /// Whether holo may open [f] for reading (Android 10 and older answer
  /// "exists" for audio in a shared folder holo has lost access to).
  static bool canReadFile(File f) {
    try {
      f.openSync().closeSync();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// Manifest key: archive name without extension ("Team sync_1") → recording
  /// id. Zips from before it have none; restore then uses [archiveNames].
  static const archiveNamesKey = 'archiveNames';

  /// Each recording's archive name without extension: its sanitized title,
  /// then "_1", "_2"… on a clash, numbered over ALL [recordings] in the order
  /// given (newest first, as [AppDatabase.getAllRecordings] returns them),
  /// whether or not their audio file exists. Export and restore both use it,
  /// so a missing audio file can't shift the numbers.
  static Map<String, String> archiveNames(List<Recording> recordings) {
    final used = <String>{};
    final names = <String, String>{};
    for (final r in recordings) {
      var base = _sanitizeFilename(r.title);
      if (base.isEmpty) base = 'recording';
      var name = base;
      for (var n = 1; used.contains(name); n++) {
        name = '${base}_$n';
      }
      used.add(name);
      names[r.id] = name;
    }
    return names;
  }

  /// Gives the UI a frame to show the latest progress before a synchronous
  /// zip write (a few hundred ms per 100 MB) blocks this isolate.
  static Future<void> _letUiPaint() => Future<void>.delayed(const Duration(milliseconds: 20));

  /// "88 MB", "0.4 MB" (MB = 1024², as holoBytes).
  static String megabytes(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(bytes < 10 * 1024 * 1024 ? 1 : 0)} MB';

  /// Adds [file] to [zip], read from disk in chunks. [store] skips deflate:
  /// audio is already compressed, and deflating an entry holds its whole
  /// compressed copy in memory.
  static void _addFromDisk(ZipFileEncoder zip, File file, String name, {bool store = false}) {
    final input = InputFileStream(file.path);
    try {
      zip.addArchiveFile(ArchiveFile.stream(name, input)..compression = store ? CompressionType.none : null);
    } finally {
      input.closeSync();
    }
  }

  static String _sanitizeFilename(String name) => sanitizeFilename(name);
}
