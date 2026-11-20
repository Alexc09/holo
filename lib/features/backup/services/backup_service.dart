import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../../../core/config/custom_models.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/document_picker.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/filename_sanitizer.dart';
import '../../home/services/recording_rename.dart';
import '../../recording/services/audio_recorder_service.dart' show RecordingQuality;
import '../../voices/services/voice_archive.dart';
import 'transcript_json.dart';
import '../../../core/services/recordings_folder.dart';

/// Lets the UI stop a running export (N41). An import can only be cancelled
/// before the database file is overwritten; after that it runs to the end so
/// the restore is never left half-done.
class BackupCancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;

  void throwIfCancelled() {
    if (_cancelled) throw BackupCancelledException();
  }
}

class BackupCancelledException implements Exception {
  @override
  String toString() => 'Backup cancelled';
}

/// Saving the finished backup to a folder failed; [message] says why in
/// plain words (shown in the "Backup ready" dialog).
class BackupSaveException implements Exception {
  const BackupSaveException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// "Import settings" refused the file; [message] says why in plain words.
class SettingsImportException implements Exception {
  const SettingsImportException(this.message);
  final String message;

  static const notSettings = 'This isn’t a holo settings file.';

  @override
  String toString() => message;
}

/// A restore that has to wait (recording, importing, transcribing). [title]
/// and [sub] are the toast's two lines.
class RestoreBlockedException implements Exception {
  const RestoreBlockedException(this.title, this.sub);
  final String title;
  final String sub;

  @override
  String toString() => '$title. $sub.';
}

class BackupService {
  /// Zip manifest version. 3 = v1 zips (DB + audio + transcript JSON);
  /// 4 = adds `settings.json` and the v5 transcript JSON fields; 5 = adds
  /// the voice profiles (`voices.json` + `voices/`). Import accepts every
  /// version up to this one.
  static const manifestSchemaVersion = 5;
  static const _settingsEntry = 'settings.json';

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

    await deleteStaleBackups();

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
      _archiveNamesKey: {for (final r in withAudio) names[r.id]!: r.id},
    };
    final manifestBytes = utf8.encode(jsonEncode(manifest));
    zip.addArchiveFile(ArchiveFile('backup_manifest.json', manifestBytes.length, manifestBytes));

    // Add settings (D-S5): the same map as "Export settings"
    final settingsBytes = utf8.encode(const JsonEncoder.withIndent('  ').convert(await buildSettingsMap()));
    zip.addArchiveFile(ArchiveFile(_settingsEntry, settingsBytes.length, settingsBytes));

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
  @visibleForTesting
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
  static const _archiveNamesKey = 'archiveNames';

  /// Each recording's archive name without extension: its sanitized title,
  /// then "_1", "_2"… on a clash, numbered over ALL [recordings] in the order
  /// given (newest first, as [AppDatabase.getAllRecordings] returns them),
  /// whether or not their audio file exists. Export and restore both use it,
  /// so a missing audio file can't shift the numbers.
  @visibleForTesting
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
      } catch (_) {}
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
        } catch (_) {}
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
      final picked = Directory(p.join(cache.path, DocumentPicker.folderName));
      if (picked.existsSync()) {
        for (final f in picked.listSync(recursive: true).whereType<File>()) {
          final lower = f.path.toLowerCase();
          if (lower.endsWith('.zip') || lower.endsWith('.json')) await f.delete();
        }
      }
    } catch (_) {
      // Housekeeping only: never fail an export or app start over it.
    }
  }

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

  /// Streams one zip entry to [path] without holding it in memory. Rewinds
  /// first, so a retry after a failed write starts from the entry's start.
  static Future<void> _writeEntry(ArchiveFile entry, String path) async {
    entry.rawContent?.getStream(decompress: false).reset();
    final out = OutputFileStream(path);
    try {
      entry.writeContent(out);
    } finally {
      await out.close();
    }
  }

  // The key strings double as JSON field names in exported settings files, so
  // they are literal here (not PrefKeys) and must never change.
  //
  // F1 ADDS NEW PREF KEYS HERE: one line in `_settingsKeys` and the matching
  // default in `_settingsDefaults` (the default decides the exported type:
  // bool / int / double / String / List<String>).
  static const _settingsKeys = [
    'bedrock_region',
    'default_chat_model',
    'default_summary_model',
    'auto_transcribe',
    'storage_folder',
    'auto_tag',
    'default_tag_model',
    'custom_models',
    'configured_tags',
    'allow_ai_suggested_tags',
    'max_concurrent_chunks',
    'summary_prompt',
    'tag_prompt',
    'app_theme_mode',
    // Added with the holo redesign (N32)
    'default_transcription_model',
    'custom_folders',
    'folder_order',
    'sort_order',
    // holo redesign prefs (F1). Deliberately NOT exported: data_use_consent /
    // data_use_consent_at (per install), recent_searches (device-local),
    // key_status_* (device- and key-specific health from D2).
    'reduce_transparency',
    'auto_summary',
    'folder_last_used',
    // Providers picked in onboarding (P1). The Gemini / OpenRouter / Anthropic keys live
    // in secure storage like the others and are never exported, and so do the
    // keys of OpenAI-compatible custom models (`custom_models` holds their
    // base URL, never a key).
    'voice_provider',
    'text_provider',
    // Settings › Summary language (1.1.3); '' = same as the recording.
    'summary_language',
    // Voice profiles (v9): ask who was in a recording when it stops.
    'ask_who_was_speaking',
    // Storage & backup › Recording quality (E9): 'standard' / 'high'.
    'recording_quality',
  ];

  static Map<String, Object> get _settingsDefaults => {
        'bedrock_region': 'ap-southeast-1',
        'default_chat_model': AppConstants.defaultChatModel,
        'default_summary_model': AppConstants.defaultSummaryModel,
        'auto_transcribe': false,
        'storage_folder': '',
        'auto_tag': true,
        'default_tag_model': AppConstants.defaultTagModel,
        'custom_models': const <String>[],
        'configured_tags': const <String>[],
        'allow_ai_suggested_tags': true, // on unless turned off (2026-11-11)
        'max_concurrent_chunks': 15,
        'summary_prompt': '',
        'tag_prompt': '',
        'app_theme_mode': 'pastel',
        'default_transcription_model': AppConstants.defaultTranscriptionModel,
        'custom_folders': const <String>[],
        'folder_order': const <String>[],
        'sort_order': 'newest',
        'reduce_transparency': false,
        'auto_summary': false,
        'voice_provider': 'gemini',
        'text_provider': 'gemini',
        'folder_last_used': '{}', // JSON map folder → last-used time, pairs with custom_folders
        'summary_language': '',
        'ask_who_was_speaking': true,
        'recording_quality': RecordingQuality.fallback.id,
      };

  static const _settingsFileVersion = 1;

  /// The settings map written by "Export settings" and into `settings.json`
  /// inside a full backup.
  Future<Map<String, dynamic>> buildSettingsMap() async {
    final prefs = await SharedPreferences.getInstance();
    final settings = <String, dynamic>{
      'version': _settingsFileVersion,
      'exported_at': DateTime.now().toIso8601String(),
    };
    for (final key in _settingsKeys) {
      final def = _settingsDefaults[key];
      Object? value;
      if (def is bool) {
        value = prefs.getBool(key);
      } else if (def is int) {
        value = prefs.getInt(key);
      } else if (def is double) {
        value = prefs.getDouble(key);
      } else if (def is List) {
        value = prefs.getStringList(key);
      } else {
        value = prefs.getString(key);
      }
      settings[key] = value ?? def;
    }
    return settings;
  }

  Future<String> exportSettings() async {
    await deleteStaleBackups();
    final settings = await buildSettingsMap();
    final cacheDir = await getTemporaryDirectory();
    final dateStr = DateFormat('yyyyMMdd').format(DateTime.now());
    final outputPath = p.join(cacheDir.path, 'holo_settings_$dateStr.json');
    final file = File(outputPath);
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(settings));
    return outputPath;
  }

  /// Model ids inside a settings file's `custom_models` entries.
  Iterable<String> _customModelIdsFrom(dynamic raw) {
    if (raw is! List) return const [];
    final ids = <String>[];
    for (final entry in raw) {
      if (entry is! String) continue;
      try {
        final decoded = jsonDecode(entry);
        if (decoded is Map<String, dynamic>) {
          final id = (decoded['id'] as String?)?.trim();
          if (id != null && id.isNotEmpty) ids.add(id);
        }
      } catch (_) {
        // Ignore malformed entries.
      }
    }
    return ids;
  }

  Future<void> importSettings(String jsonPath) async {
    final file = File(jsonPath);
    if (!file.existsSync()) {
      throw Exception('Settings file not found');
    }

    // A holo export is a JSON object with at least one known settings key
    // (exports always carry all of them; v1-era files had no `version`).
    // Broken JSON, other JSON, or a binary file is refused before anything
    // is written.
    Object? data;
    try {
      data = jsonDecode(await file.readAsString());
    } on FormatException {
      throw const SettingsImportException(SettingsImportException.notSettings);
    } on FileSystemException {
      // Not UTF-8 text (a binary file renamed .json): the read can't decode it.
      throw const SettingsImportException(SettingsImportException.notSettings);
    }
    if (data is! Map<String, dynamic> || !_settingsKeys.any(data.containsKey)) {
      throw const SettingsImportException(SettingsImportException.notSettings);
    }
    await applySettingsMap(data);
  }

  /// The plain sentence shown under "Couldn’t import settings" for [e].
  static String settingsImportFailureReason(Object e) => switch (e) {
        SettingsImportException(:final message) => message,
        _ => 'The file couldn’t be read. Try again, or pick another file.',
      };

  /// Writes the known keys of an exported settings map into SharedPreferences.
  /// Unknown keys are ignored; model ids retired since the export are remapped.
  Future<void> applySettingsMap(Map<String, dynamic> data) async {
    final version = data['version'] as int? ?? 0;
    if (version > _settingsFileVersion) {
      throw SettingsImportException(
        'This settings file was created by a newer version of the app (v$version). '
        'Please update the app to restore it.',
      );
    }

    final prefs = await SharedPreferences.getInstance();
    // Custom model ids come from the file being imported, not the current
    // store — the imported defaults may reference models this device doesn't
    // have yet, and `custom_models` is restored in the same pass below.
    final validModelIds = {
      ...AppConstants.availableModels.map((m) => m.id),
      ..._customModelIdsFrom(data['custom_models']),
    };
    const modelKeys = {'default_chat_model', 'default_summary_model', 'default_tag_model'};

    for (final key in _settingsKeys) {
      if (!data.containsKey(key)) continue;
      var value = data[key];

      // Files exported before a model-list upgrade carry retired ids.
      if (modelKeys.contains(key) && value is String && !validModelIds.contains(value)) {
        value = AppConstants.replacementModelId(
          value,
          key == 'default_chat_model'
              ? AppConstants.defaultChatModel
              : key == 'default_summary_model'
                  ? AppConstants.defaultSummaryModel
                  : AppConstants.defaultTagModel,
        );
      }

      // Only a quality holo knows is written: anything else (a later
      // build's id, a wrong type that would break the String read) keeps
      // what this phone has, Standard when it has none.
      if (key == 'recording_quality' && !RecordingQuality.values.any((q) => q.id == value)) continue;

      if (value is bool) {
        await prefs.setBool(key, value);
      } else if (value is int) {
        await prefs.setInt(key, value);
      } else if (value is double) {
        await prefs.setDouble(key, value);
      } else if (value is String) {
        await prefs.setString(key, value);
      } else if (value is List) {
        // `cast<String>()` throws lazily on the first non-String entry and
        // would abort the import half-way; drop foreign entries instead.
        await prefs.setStringList(key, value.whereType<String>().toList());
      }
    }
    // Reload the in-memory registry now, before callers invalidate
    // `customModelsProvider` (it reads the registry synchronously, so it would
    // otherwise rebuild with the pre-import list until a restart).
    await CustomModelStore.load();
    // Keys are never in the file: an OpenAI-compatible model whose address
    // has a key on this phone keeps it, any other shows "Needs a key"; keys
    // of addresses no imported model uses are deleted.
    await CustomModelKeys.prune(CustomModelStore.models);
  }

  /// Why a restore must wait right now, or null. A restore replaces the
  /// database and deletes the replaced recordings' audio, so it waits for a
  /// recording in progress ([recording]: started, or paused) and for every
  /// import and transcription, queued ones included: a queued job is already
  /// marked "transcribing" and holds its file's path, and it would start
  /// halfway through the restore.
  static Future<RestoreBlockedException?> restoreBlocker(AppDatabase db, {required bool recording}) async {
    if (recording) return const RestoreBlockedException('Can’t restore while recording', 'Stop the recording first');
    final rows = await db.getAllRecordings();
    if (rows.any((r) => r.jobStatus == JobStatus.importing)) {
      return const RestoreBlockedException('Can’t restore while holo is importing', 'Try again when it’s done');
    }
    if (rows.any((r) => r.jobStatus == JobStatus.transcribing)) {
      return const RestoreBlockedException('Can’t restore while holo is transcribing', 'Try again when it’s done');
    }
    return null;
  }

  /// [blocker] is asked again right before the database is replaced (a
  /// recording may have started since Restore was tapped); when it gives a
  /// reason, that [RestoreBlockedException] is thrown and nothing changes.
  Future<bool> importBackup(
    String zipFilePath, {
    void Function(double, String)? onProgress,
    AppDatabase? db,
    BackupCancelToken? cancelToken,
    Future<RestoreBlockedException?> Function()? blocker,
  }) async {
    onProgress?.call(0.0, 'Reading backup file...');

    final zipFile = File(zipFilePath);
    if (!zipFile.existsSync()) {
      throw Exception('Backup file not found');
    }

    cancelToken?.throwIfCancelled();

    // Read from disk as needed, never the whole zip at once: a 440 MB backup
    // crashed the app with an out-of-memory error.
    final input = InputFileStream(zipFilePath, bufferSize: 1 << 20);
    try {
      onProgress?.call(0.1, 'Extracting archive...');
      final archive = ZipDecoder().decodeStream(input);
      return await _restoreArchive(archive, onProgress, db, cancelToken, blocker);
    } finally {
      await input.close();
    }
  }

  Future<bool> _restoreArchive(
    Archive archive,
    void Function(double, String)? onProgress,
    AppDatabase? db,
    BackupCancelToken? cancelToken,
    Future<RestoreBlockedException?> Function()? blocker,
  ) async {
    // Find and validate manifest
    final manifestFile = archive.findFile('backup_manifest.json');
    if (manifestFile == null) {
      throw Exception('This file isn’t a holo backup.');
    }

    final manifestJson = jsonDecode(utf8.decode(manifestFile.content as List<int>));
    final schemaVersion = manifestJson['schemaVersion'] as int? ?? 0;
    if (schemaVersion > manifestSchemaVersion) {
      throw Exception(
        'This backup was created by a newer version of the app (schema v$schemaVersion). '
        'Please update the app to restore it.',
      );
    }

    // Extract DB file (checked before anything is touched)
    final dbArchiveFile = archive.findFile(AppDatabase.fileName);
    if (dbArchiveFile == null) {
      throw Exception('This backup has no database in it.');
    }

    // Last point where cancelling is safe: nothing has been changed yet.
    cancelToken?.throwIfCancelled();

    // Asked again right before anything changes.
    final blocked = await blocker?.call();
    if (blocked != null) throw blocked;

    // The recordings about to be replaced. Their audio files are deleted
    // only once the restore has fully succeeded, and only when no restored
    // recording uses them (see _deleteReplacedAudio).
    final replaced = await _currentRecordings(db);

    // Close existing connection before overwriting the database file
    onProgress?.call(0.3, 'Restoring database...');
    if (db != null) {
      await db.close();
    }

    final dbPath = await AppDatabase.databasePath();

    // Remove WAL/SHM journal files to prevent stale journal corruption
    final walFile = File('$dbPath-wal');
    final shmFile = File('$dbPath-shm');
    if (walFile.existsSync()) await walFile.delete();
    if (shmFile.existsSync()) await shmFile.delete();

    await _writeEntry(dbArchiveFile, dbPath);

    // Voice profiles: replaced by the backup's, on every version (a v4 zip
    // has none, so it leaves nobody). Past the point of no return, so a bad
    // voices part must not fail the rest of the restore.
    final voiceDb = AppDatabase();
    try {
      await VoiceArchive.replaceAllFromBackup(archive, voiceDb);
    } catch (_) {
    } finally {
      await voiceDb.close();
    }

    // Settings (zips from before v4 have none; the DB restore stands alone)
    final settingsFile = archive.findFile(_settingsEntry);
    if (settingsFile != null) {
      try {
        final data = jsonDecode(utf8.decode(settingsFile.content as List<int>));
        if (data is Map<String, dynamic>) await applySettingsMap(data);
      } catch (_) {
        // A bad settings entry must not fail the whole restore.
      }
    }

    // Target folder: the picked one when holo can save there, else its own
    // (the same test as the recorder and imports: recordings_folder.dart).
    final internalDir = Directory(await internalRecordingsPath());
    final storageDir = await recordingsFolderPath();

    // Archive name without extension ("Team sync_1") -> recording id: from
    // the manifest when the zip has it, else worked out the way export names
    // files ([archiveNames]). The restored audio file is "Team sync (1)".
    final fromManifest = manifestJson[_archiveNamesKey];
    final manifestNames = fromManifest is Map
        ? {for (final e in fromManifest.entries) if (e.key is String && e.value is String) e.key as String: e.value as String}
        : null;
    var nameToId = manifestNames ?? <String, String>{};

    // Open a fresh DB to read recordings and update audio paths
    final audioDb = AppDatabase();
    try {
      final allRecordings = await audioDb.getAllRecordings();
      final byId = {for (final r in allRecordings) r.id: r};
      if (manifestNames == null) {
        nameToId = {for (final e in archiveNames(allRecordings).entries) e.value: e.key};
      }

      // Extract audio files to storage folder and update DB paths
      final audioArchiveFiles = archive.files.where((f) => f.name.startsWith('audio/') && f.isFile).toList();
      final totalAudio = audioArchiveFiles.length;
      int restoredCount = 0;

      for (final file in audioArchiveFiles) {
        final archiveFilename = p.basename(file.name);
        final recording = byId[nameToId[p.basenameWithoutExtension(archiveFilename)]];
        if (recording == null) continue;

        final ext = p.extension(archiveFilename);
        final old = replaced[recording.id];
        String targetPath;
        if (old != null && old.title == recording.title && await _sameContent(old.audioFilePath, file)) {
          // Restoring onto the same phone: this recording's file is already
          // here, byte for byte. Keep it (no copy, same name).
          targetPath = old.audioFilePath;
        } else {
          // Named like every recording ("Team sync.m4a", "Team sync (1).m4a"),
          // never over a file already in the folder.
          targetPath = await freeAudioPath(storageDir, recording.title, ext);
          try {
            await _writeEntry(file, targetPath);
          } catch (_) {
            // SAF grant lost (e.g. after reinstall); fall back to internal storage
            targetPath = await freeAudioPath(internalDir.path, recording.title, ext);
            await _writeEntry(file, targetPath);
          }
        }

        // Update DB path if it differs from the new location
        if (recording.audioFilePath != targetPath) {
          await audioDb.updateRecording(RecordingsCompanion(
            id: Value(recording.id),
            audioFilePath: Value(targetPath),
          ));
        }

        restoredCount++;
        final progress = 0.4 + (0.4 * (restoredCount / (totalAudio == 0 ? 1 : totalAudio)));
        onProgress?.call(progress, 'Restoring audio ($restoredCount/$totalAudio)...');
      }
    } finally {
      await audioDb.close();
    }

    // Restore transcripts from JSON files for recordings missing transcripts
    final transcriptFiles = archive.files.where(
      (f) => f.name.startsWith('transcripts/') && f.name.endsWith('.json'),
    ).toList();

    if (transcriptFiles.isNotEmpty) {
      onProgress?.call(0.85, 'Restoring transcripts...');

      // Open a fresh connection to the newly restored database
      final freshDb = AppDatabase();

      try {
        final allRecordings = await freshDb.getAllRecordings();

        for (final file in transcriptFiles) {
          try {
            final jsonStr = utf8.decode(file.content as List<int>);
            final data = jsonDecode(jsonStr) as Map<String, dynamic>;

            final match = transcriptMatch(
              allRecordings,
              data,
              p.basenameWithoutExtension(file.name),
              nameToId,
              fromManifest: manifestNames != null,
            );
            if (match.exact != null) {
              // Its own recording: if that already has a transcript, done.
              await restoreTranscriptJson(freshDb, match.exact!, data);
            } else {
              // Title only: the first same-titled recording still missing one.
              for (final r in match.candidates) {
                if (await restoreTranscriptJson(freshDb, r, data)) break;
              }
            }
          } catch (_) {
            // Skip malformed transcript files
          }
        }
      } finally {
        await freshDb.close();
      }
    }

    await _deleteReplacedAudio(replaced.values.map((r) => r.audioFilePath));

    onProgress?.call(1.0, 'Restore complete');
    return true;
  }

  /// Every recording in the database the restore is about to replace, by id.
  /// Empty when it can't be read: then nothing is deleted afterwards.
  static Future<Map<String, Recording>> _currentRecordings(AppDatabase? db) async {
    final source = db ?? AppDatabase();
    try {
      return {for (final r in await source.getAllRecordings()) r.id: r};
    } catch (_) {
      return const {};
    } finally {
      if (db == null) await source.close();
    }
  }

  /// Whether the file at [path] holds exactly [entry]'s bytes: same size and
  /// the same CRC-32 (the zip stores it; the file is read once, in chunks).
  static Future<bool> _sameContent(String path, ArchiveFile entry) async {
    try {
      final file = File(path);
      if (entry.crc32 == null || !await file.exists() || await file.length() != entry.size) return false;
      var crc = 0;
      await for (final chunk in file.openRead()) {
        crc = getCrc32(chunk, crc);
      }
      return crc == entry.crc32;
    } catch (_) {
      return false;
    }
  }

  /// After a successful restore: deletes the audio files of the replaced
  /// recordings ([oldPaths]) that no restored recording uses. Nothing else
  /// is ever deleted, so other files in the folder stay. Quiet on failure.
  static Future<void> _deleteReplacedAudio(Iterable<String> oldPaths) async {
    final Set<String> inUse;
    final restored = AppDatabase();
    try {
      // Lower case: on case-insensitive storage "a.m4a" and "A.m4a" are one file.
      inUse = {for (final r in await restored.getAllRecordings()) r.audioFilePath.toLowerCase()};
    } catch (_) {
      return;
    } finally {
      await restored.close();
    }
    for (final path in oldPaths.toSet()) {
      if (path.isEmpty || inUse.contains(path.toLowerCase())) continue;
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  /// Which recording a transcript JSON belongs to, most exact link first:
  /// 1. the manifest's archive name → id (zips with [_archiveNamesKey]);
  /// 2. the JSON's own title AND creation time, when one recording has both;
  /// 3. the archive name worked out by [archiveNames] (older zips);
  /// 4. title only: [candidates], every recording with that title (or whose
  ///    sanitized title is the file name), tried in turn.
  @visibleForTesting
  static ({Recording? exact, List<Recording> candidates}) transcriptMatch(
    List<Recording> recordings,
    Map<String, dynamic> data,
    String jsonBaseName,
    Map<String, String> nameToId, {
    required bool fromManifest,
  }) {
    Recording? byIdOf(String? id) => recordings.where((r) => r.id == id).firstOrNull;
    if (fromManifest) {
      final r = byIdOf(nameToId[jsonBaseName]);
      if (r != null) return (exact: r, candidates: const []);
    }
    final title = data[TranscriptJson.title] as String?;
    final created = DateTime.tryParse(data[TranscriptJson.createdAt] as String? ?? '');
    if (title != null && created != null) {
      final same = recordings.where((r) => r.title == title && r.createdAt.isAtSameMomentAs(created)).toList();
      if (same.length == 1) return (exact: same.single, candidates: const []);
    }
    if (!fromManifest) {
      final r = byIdOf(nameToId[jsonBaseName]);
      if (r != null) return (exact: r, candidates: const []);
    }
    return (
      exact: null,
      candidates: [
        for (final r in recordings)
          if ((title != null && r.title == title) || _sanitizeFilename(r.title) == jsonBaseName) r,
      ],
    );
  }

  /// Restores one transcript JSON file (any version of the contract) for
  /// [recording]. Does nothing when the recording already has a transcript.
  /// Chat history is restored only when the recording has none. Returns true
  /// when a transcript was written.
  Future<bool> restoreTranscriptJson(AppDatabase db, Recording recording, Map<String, dynamic> data) async {
    final existing = await db.getTranscriptForRecording(recording.id);
    if (existing != null) return false;

    const uuid = Uuid();
    final transcriptId = uuid.v4();
    final fullText = data[TranscriptJson.fullText] as String? ?? '';

    await db.insertTranscript(TranscriptsCompanion(
      id: Value(transcriptId),
      recordingId: Value(recording.id),
      fullText: Value(fullText),
      summary: Value(data[TranscriptJson.summary] as String?),
      summaryModel: Value(data[TranscriptJson.summaryModel] as String?),
      summaryJson: Value(data[TranscriptJson.summaryJson] as String?),
      summaryAt: Value(_parseDate(data[TranscriptJson.summaryAt])),
      summaryPreset: Value(data[TranscriptJson.summaryPreset] as String?),
      summaryPrompt: Value(data[TranscriptJson.summaryPrompt] as String?),
      speakerLinks: Value(data[TranscriptJson.speakerLinks] as String?),
      gist: Value(data[TranscriptJson.gist] as String?),
      voiceMatches: Value(data[TranscriptJson.voiceMatches] as String?),
    ));

    // Restore segments
    final segments = data[TranscriptJson.segments] as List<dynamic>? ?? [];
    final segmentEntries = <TranscriptSegmentsCompanion>[];
    for (int i = 0; i < segments.length; i++) {
      final seg = segments[i] as Map<String, dynamic>;
      segmentEntries.add(TranscriptSegmentsCompanion(
        transcriptId: Value(transcriptId),
        speakerId: Value(seg[TranscriptJson.segSpeakerId] as String? ?? 'speaker_0'),
        speakerLabel: Value(seg[TranscriptJson.segSpeakerLabel] as String? ?? 'Speaker 1'),
        startMs: Value(seg[TranscriptJson.segStartMs] as int? ?? 0),
        endMs: Value(seg[TranscriptJson.segEndMs] as int? ?? 0),
        segmentText: Value(seg[TranscriptJson.segText] as String? ?? ''),
        orderIndex: Value(i),
      ));
    }
    if (segmentEntries.isNotEmpty) {
      await db.insertSegments(segmentEntries);
    }

    // Mark recording as transcribed (and not failed / running)
    await db.markJobDone(recording.id);

    // Restore tags: new files say which were manual; old files only list names
    final details = data[TranscriptJson.tagDetails] as List<dynamic>?;
    if (details != null) {
      final auto = <String>[];
      final manual = <String>[];
      for (final d in details) {
        if (d is! Map) continue;
        final name = d[TranscriptJson.tagName] as String?;
        if (name == null || name.isEmpty) continue;
        final isAuto = (d[TranscriptJson.tagAuto] as bool?) ?? true;
        (isAuto ? auto : manual).add(name);
      }
      if (manual.isNotEmpty) await db.insertTagsForRecording(recording.id, manual, isAutoGenerated: false);
      if (auto.isNotEmpty) await db.insertTagsForRecording(recording.id, auto);
    } else {
      final tags = (data[TranscriptJson.tags] as List<dynamic>?)?.cast<String>() ?? [];
      if (tags.isNotEmpty) {
        await db.insertTagsForRecording(recording.id, tags);
      }
    }

    // Restore chat history (v5 files) when the recording has none
    final chat = data[TranscriptJson.chat] as List<dynamic>?;
    if (chat != null && chat.isNotEmpty && (await db.getChatMessages(recording.id)).isEmpty) {
      for (final m in chat) {
        if (m is! Map) continue;
        final role = m[TranscriptJson.chatRole] as String?;
        final content = m[TranscriptJson.chatContent] as String?;
        if (role == null || content == null) continue;
        await db.insertChatMessage(ChatMessagesCompanion(
          id: Value(uuid.v4()),
          recordingId: Value(recording.id),
          role: Value(role),
          content: Value(content),
          model: Value(m[TranscriptJson.chatModel] as String? ?? ''),
          costUsd: Value((m[TranscriptJson.chatCostUsd] as num?)?.toDouble()),
          sources: Value(m[TranscriptJson.chatSources] as String?),
          stopped: Value((m[TranscriptJson.chatStopped] as bool?) ?? false),
          createdAt: Value(_parseDate(m[TranscriptJson.chatCreatedAt]) ?? DateTime.now()),
        ));
      }
    }
    return true;
  }

  static DateTime? _parseDate(dynamic iso) => iso is String ? DateTime.tryParse(iso) : null;

  static String _sanitizeFilename(String name) => sanitizeFilename(name);
}
