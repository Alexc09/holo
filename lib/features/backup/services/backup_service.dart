import 'dart:io';
import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/filename_sanitizer.dart';
import 'transcript_json.dart';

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

class BackupService {
  /// Zip manifest version. 3 = v1 zips (DB + audio + transcript JSON);
  /// 4 = adds `settings.json` and the v5 transcript JSON fields. Import
  /// accepts every version up to this one.
  static const manifestSchemaVersion = 4;
  static const _settingsEntry = 'settings.json';

  Future<String> exportBackup(
    AppDatabase db, {
    void Function(double, String)? onProgress,
    BackupCancelToken? cancelToken,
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

    final archive = Archive();

    // Add manifest
    final manifest = {
      'schemaVersion': manifestSchemaVersion,
      'createdAt': DateTime.now().toIso8601String(),
      'audioFileCount': allRecordings.length,
    };
    final manifestBytes = utf8.encode(jsonEncode(manifest));
    archive.addFile(ArchiveFile('backup_manifest.json', manifestBytes.length, manifestBytes));

    // Add settings (D-S5): the same map as "Export settings"
    final settingsBytes = utf8.encode(const JsonEncoder.withIndent('  ').convert(await buildSettingsMap()));
    archive.addFile(ArchiveFile(_settingsEntry, settingsBytes.length, settingsBytes));

    // Add database file (entry name stays vesper.sqlite — import looks it up by name)
    onProgress?.call(0.2, 'Adding database...');
    final dbBytes = await dbFile.readAsBytes();
    archive.addFile(ArchiveFile(AppDatabase.fileName, dbBytes.length, dbBytes));

    // Add audio files and transcript JSON files
    final totalFiles = allRecordings.length;
    int addedFiles = 0;

    final usedNames = <String>{};

    for (final recording in allRecordings) {
      cancelToken?.throwIfCancelled();
      final audioFile = File(recording.audioFilePath);
      if (audioFile.existsSync()) {
        final audioBytes = await audioFile.readAsBytes();
        final ext = p.extension(recording.audioFilePath);
        var baseName = _sanitizeFilename(recording.title);
        if (baseName.isEmpty) baseName = 'recording';

        // Deduplicate names
        var exportName = baseName;
        var counter = 1;
        while (usedNames.contains(exportName)) {
          exportName = '${baseName}_$counter';
          counter++;
        }
        usedNames.add(exportName);

        archive.addFile(ArchiveFile('audio/$exportName$ext', audioBytes.length, audioBytes));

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
          archive.addFile(ArchiveFile('transcripts/$exportName.json', jsonBytes.length, jsonBytes));
        }

        addedFiles++;
      }
      final progress = 0.3 + (0.6 * (addedFiles / (totalFiles == 0 ? 1 : totalFiles)));
      onProgress?.call(progress, 'Adding files ($addedFiles/$totalFiles)...');
    }

    cancelToken?.throwIfCancelled();

    // Encode to zip
    onProgress?.call(0.9, 'Compressing...');
    final zipData = ZipEncoder().encode(archive);

    cancelToken?.throwIfCancelled();

    // Write to cache dir
    final cacheDir = await getTemporaryDirectory();
    final dateStr = DateFormat('yyyyMMdd').format(DateTime.now());
    final outputPath = p.join(cacheDir.path, 'holo_backup_$dateStr.zip');
    final outputFile = File(outputPath);
    await outputFile.writeAsBytes(zipData);

    onProgress?.call(1.0, 'Backup complete');
    return outputPath;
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
    // in secure storage like the others and are never exported.
    'voice_provider',
    'text_provider',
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
        'allow_ai_suggested_tags': false,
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
        'voice_provider': 'openai',
        'text_provider': 'openai',
        'folder_last_used': '{}', // JSON map folder → last-used time, pairs with custom_folders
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

    final content = await file.readAsString();
    final Map<String, dynamic> data = jsonDecode(content);
    await applySettingsMap(data);
  }

  /// Writes the known keys of an exported settings map into SharedPreferences.
  /// Unknown keys are ignored; model ids retired since the export are remapped.
  Future<void> applySettingsMap(Map<String, dynamic> data) async {
    final version = data['version'] as int? ?? 0;
    if (version > _settingsFileVersion) {
      throw Exception(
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
  }

  Future<bool> importBackup(
    String zipFilePath, {
    void Function(double, String)? onProgress,
    AppDatabase? db,
    BackupCancelToken? cancelToken,
  }) async {
    onProgress?.call(0.0, 'Reading backup file...');

    final zipFile = File(zipFilePath);
    if (!zipFile.existsSync()) {
      throw Exception('Backup file not found');
    }

    final bytes = await zipFile.readAsBytes();
    cancelToken?.throwIfCancelled();

    onProgress?.call(0.1, 'Extracting archive...');
    final archive = ZipDecoder().decodeBytes(bytes);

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

    // Close existing connection before overwriting the database file
    onProgress?.call(0.3, 'Restoring database...');
    if (db != null) {
      await db.close();
    }

    final docsDir = await getApplicationDocumentsDirectory();
    final dbPath = await AppDatabase.databasePath();

    // Remove WAL/SHM journal files to prevent stale journal corruption
    final walFile = File('$dbPath-wal');
    final shmFile = File('$dbPath-shm');
    if (walFile.existsSync()) await walFile.delete();
    if (shmFile.existsSync()) await shmFile.delete();

    final dbFile = File(dbPath);
    await dbFile.writeAsBytes(dbArchiveFile.content as List<int>);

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

    // Determine target storage folder (prefer custom, fallback to internal)
    final prefs = await SharedPreferences.getInstance();
    final customFolder = prefs.getString('storage_folder');
    String storageDir;
    final internalDir = Directory('${docsDir.path}/Vesper');
    if (!await internalDir.exists()) await internalDir.create(recursive: true);

    if (customFolder != null && customFolder.isNotEmpty) {
      try {
        final dir = Directory(customFolder);
        if (!await dir.exists()) await dir.create(recursive: true);
        final testFile = File(p.join(dir.path, '.write_test'));
        await testFile.writeAsString('');
        await testFile.delete();
        storageDir = customFolder;
      } catch (_) {
        storageDir = internalDir.path;
      }
    } else {
      storageDir = internalDir.path;
    }

    // Open a fresh DB to read recordings and update audio paths
    final audioDb = AppDatabase();
    try {
      final allRecordings = await audioDb.getAllRecordings();

      // Build a map from sanitized export name -> recording
      // This mirrors the export logic that sanitizes titles for archive filenames
      final usedNames = <String>{};
      final exportNameToRecording = <String, Recording>{};
      for (final recording in allRecordings) {
        final ext = p.extension(recording.audioFilePath);
        var baseName = _sanitizeFilename(recording.title);
        if (baseName.isEmpty) baseName = 'recording';
        var exportName = baseName;
        var counter = 1;
        while (usedNames.contains(exportName)) {
          exportName = '${baseName}_$counter';
          counter++;
        }
        usedNames.add(exportName);
        exportNameToRecording['$exportName$ext'] = recording;
      }

      // Extract audio files to storage folder and update DB paths
      final audioArchiveFiles = archive.files.where((f) => f.name.startsWith('audio/') && f.isFile).toList();
      final totalAudio = audioArchiveFiles.length;
      int restoredCount = 0;

      for (final file in audioArchiveFiles) {
        final archiveFilename = p.basename(file.name);
        final recording = exportNameToRecording[archiveFilename];
        if (recording == null) continue;

        var targetPath = p.join(storageDir, archiveFilename);
        try {
          final targetFile = File(targetPath);
          if (await targetFile.exists()) await targetFile.delete();
          await targetFile.writeAsBytes(file.content as List<int>);
        } catch (_) {
          // SAF grant lost (e.g. after reinstall); fall back to internal storage
          targetPath = p.join(internalDir.path, archiveFilename);
          final fallbackFile = File(targetPath);
          if (await fallbackFile.exists()) await fallbackFile.delete();
          await fallbackFile.writeAsBytes(file.content as List<int>);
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

            // Match by title field in JSON, fall back to filename matching
            final title = data[TranscriptJson.title] as String?;
            Recording? recording;
            if (title != null) {
              final byTitle = allRecordings.where((r) => r.title == title);
              if (byTitle.isNotEmpty) recording = byTitle.first;
            }
            if (recording == null) {
              final jsonBaseName = p.basenameWithoutExtension(file.name);
              final byFile = allRecordings.where(
                (r) => p.basenameWithoutExtension(r.audioFilePath) == jsonBaseName ||
                    _sanitizeFilename(r.title) == jsonBaseName,
              );
              if (byFile.isEmpty) continue;
              recording = byFile.first;
            }

            await restoreTranscriptJson(freshDb, recording, data);
          } catch (_) {
            // Skip malformed transcript files
          }
        }
      } finally {
        await freshDb.close();
      }
    }

    onProgress?.call(1.0, 'Restore complete');
    return true;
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
