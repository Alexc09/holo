import 'dart:io';
import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/filename_sanitizer.dart';
import '../../home/services/recording_rename.dart';
import '../../voices/models/voice_models.dart';
import '../../voices/services/voice_archive.dart';
import '../../voices/services/voice_backup_restore.dart';
import '../../voices/services/voice_repository.dart';
import 'backup_errors.dart';
import 'backup_writer.dart';
import 'backup_zip.dart';
import 'restore_result.dart';
import 'settings_transfer.dart';
import 'transcript_json.dart';
import '../../../core/services/recordings_folder.dart';

/// Restores a full backup zip, and the transcript JSON inside it.
class BackupRestorer {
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
  Future<RestoreResult> importBackup(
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

    // Read from disk as needed, never the whole zip at once (a 440 MB backup
    // crashed the app with an out-of-memory error), and in a background
    // isolate so the progress dialog keeps painting (E11). Until the last
    // safe point, Cancel stops a read that is still running.
    onProgress?.call(0.1, 'Extracting archive...');
    final archive = await BackupZipReader.open(zipFilePath, cancelToken: cancelToken);
    try {
      return await _restoreArchive(archive, onProgress, db, cancelToken, blocker);
    } finally {
      await archive.close();
    }
  }

  Future<RestoreResult> _restoreArchive(
    BackupZipReader archive,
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

    final manifestJson = jsonDecode(utf8.decode(await archive.content(manifestFile)));
    final schemaVersion = manifestJson['schemaVersion'] as int? ?? 0;
    if (schemaVersion > BackupWriter.manifestSchemaVersion) {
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

    // Read and checked before anything is touched: when they can't be read,
    // the voice profiles saved now are kept.
    final backupVoices = await VoiceArchive.readBackup(archive);

    // Last point where cancelling is safe: nothing has been changed yet.
    cancelToken?.throwIfCancelled();
    archive.keepToEnd();

    // Asked again right before anything changes.
    final blocked = await blocker?.call();
    if (blocked != null) throw blocked;

    // The recordings about to be replaced. Their audio files are deleted
    // only once the restore has fully succeeded, and only when no restored
    // recording uses them (see _deleteReplacedAudio).
    final replaced = await _currentRecordings(db);
    // The voice profiles saved now, put back if the backup's can't be used.
    final savedPeople = await _savedPeople(db);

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

    await archive.writeEntry(dbArchiveFile, dbPath);

    // Voice profiles: replaced by the backup's (a v4 zip has none, so it
    // leaves nobody), or the saved ones kept when the backup's can't be read
    // or written. Past the point of no return, so a bad voices part must not
    // fail the rest of the restore: the result says it was skipped.
    var voicesSkipped = false;
    final voiceDb = AppDatabase();
    try {
      voicesSkipped = !await VoiceBackupRestore.apply(archive, voiceDb, voices: backupVoices, saved: savedPeople);
    } catch (e) {
      voicesSkipped = true;
      if (kDebugMode) debugPrint('[Restore] voice profiles not restored: $e');
    } finally {
      await voiceDb.close();
    }

    // Settings (zips from before v4 have none; the DB restore stands alone)
    final settingsFile = archive.findFile(BackupWriter.settingsEntry);
    if (settingsFile != null) {
      try {
        final data = jsonDecode(utf8.decode(await archive.content(settingsFile)));
        if (data is Map<String, dynamic>) await SettingsTransfer().applySettingsMap(data);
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
    // files ([BackupWriter.archiveNames]). The restored audio file is "Team sync (1)".
    final fromManifest = manifestJson[BackupWriter.archiveNamesKey];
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
        nameToId = {for (final e in BackupWriter.archiveNames(allRecordings).entries) e.value: e.key};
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
        if (old != null && old.title == recording.title && await archive.sameContent(old.audioFilePath, file)) {
          // Restoring onto the same phone: this recording's file is already
          // here, byte for byte. Keep it (no copy, same name).
          targetPath = old.audioFilePath;
        } else {
          // Named like every recording ("Team sync.m4a", "Team sync (1).m4a"),
          // never over a file already in the folder.
          targetPath = await freeAudioPath(storageDir, recording.title, ext);
          try {
            await archive.writeEntry(file, targetPath);
          } catch (_) {
            // SAF grant lost (e.g. after reinstall); fall back to internal storage
            targetPath = await freeAudioPath(internalDir.path, recording.title, ext);
            await archive.writeEntry(file, targetPath);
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
            final jsonStr = utf8.decode(await archive.content(file));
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
    return RestoreResult(voicesSkipped: voicesSkipped);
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

  /// Everyone saved in voice profiles before the restore (rows only; their
  /// clip files stay where they are). Empty when they can't be read.
  static Future<List<VoicePerson>> _savedPeople(AppDatabase? db) async {
    final source = db ?? AppDatabase();
    try {
      return await VoiceProfileRepository(source).getPeople();
    } catch (e) {
      if (kDebugMode) debugPrint('[Restore] saved voice profiles not read: $e');
      return const [];
    } finally {
      if (db == null) await source.close();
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
      } on FileSystemException {
        // Best effort (see above): a file that won't delete only stays on disk.
      }
    }
  }

  /// Which recording a transcript JSON belongs to, most exact link first:
  /// 1. the manifest's archive name → id (zips with [BackupWriter.archiveNamesKey]);
  /// 2. the JSON's own title AND creation time, when one recording has both;
  /// 3. the archive name worked out by [BackupWriter.archiveNames] (older zips);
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
      // Any id that isn't this transcript's marks the summary as earlier.
      summaryTranscriptId:
          Value(data[TranscriptJson.summaryFromEarlier] == true ? TranscriptJson.restoredOldTranscriptId : null),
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
          transcriptId: Value(
              m[TranscriptJson.chatOldTranscript] == true ? TranscriptJson.restoredOldTranscriptId : transcriptId),
        ));
      }
    }
    return true;
  }

  static DateTime? _parseDate(dynamic iso) => iso is String ? DateTime.tryParse(iso) : null;

  static String _sanitizeFilename(String name) => sanitizeFilename(name);
}
