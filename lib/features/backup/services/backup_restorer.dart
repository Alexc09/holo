import 'dart:io';
import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../../../core/config/app_text.dart';
import '../../../core/config/custom_models.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/app_container.dart';
import '../../../core/services/device_storage.dart';
import '../../../core/services/recordings_folder.dart';
import '../../../core/utils/filename_sanitizer.dart';
import '../../voices/models/voice_models.dart';
import '../../voices/services/voice_archive.dart';
import '../../voices/services/voice_backup_restore.dart';
import '../../voices/services/voice_clip_store.dart';
import '../../voices/services/voice_repository.dart';
import 'backup_errors.dart';
import 'backup_writer.dart';
import 'backup_zip.dart';
import 'restore_audio.dart';
import 'restore_result.dart';
import 'restore_swap.dart';
import 'settings_transfer.dart';
import 'transcript_json.dart';

/// Restores a full backup zip, and the transcript JSON inside it.
///
/// Everything that can fail is done beside the library ([RestoreSwap]); then
/// the backup takes its place in a few renames. Until the last of them a
/// failure, or holo being closed, leaves the library as it was.
class BackupRestorer {
  /// [freeBytes] and [onStep]: for tests (the phone's free space; a step to
  /// stop or fail at).
  const BackupRestorer({this._freeBytes = _phoneFreeBytes, @visibleForTesting this._onStep});

  final FreeBytes _freeBytes;
  final RestoreStepHook? _onStep;

  static Future<int?> _phoneFreeBytes() async => (await DeviceStorage.query())?.freeBytes;

  /// Why a restore must wait right now, or null. A restore replaces the
  /// database and deletes the replaced recordings' audio, so it waits for a
  /// recording in progress ([recording]: started, or paused) and for every
  /// import and transcription, queued ones included: a queued job is already
  /// marked "transcribing" and holds its file's path, and it would start
  /// halfway through the restore. A phone model's download
  /// ([downloadingModel]) keeps holo running, so holo couldn't restart on the
  /// restored library.
  static Future<RestoreBlockedException?> restoreBlocker(
    AppDatabase db, {
    required bool recording,
    bool downloadingModel = false,
  }) async {
    if (recording) return const RestoreBlockedException('Can’t restore while recording', 'Stop the recording first');
    // A library that can't be read is a reason to restore, not to wait.
    final rows = await _currentRecordings(db);
    final running = rows == null ? null : _runningJob(rows.values);
    if (running != null) return running;
    if (downloadingModel) {
      return RestoreBlockedException(AppText.restoreWhileModelDownloads, AppText.waitOrPauseModelDownload);
    }
    return null;
  }

  static RestoreBlockedException? _runningJob(Iterable<Recording> rows) {
    if (rows.any((r) => r.jobStatus == JobStatus.importing)) {
      return const RestoreBlockedException('Can’t restore while holo is importing', 'Try again when it’s done');
    }
    if (rows.any((r) => r.jobStatus == JobStatus.transcribing)) {
      return const RestoreBlockedException('Can’t restore while holo is transcribing', 'Try again when it’s done');
    }
    return null;
  }

  /// [blocker] is asked before the backup is prepared, and again right before
  /// the database is replaced (a recording may have started meanwhile); when
  /// it gives a reason, that [RestoreBlockedException] is thrown and nothing
  /// changes. Any other error leaves the library as it was too, except
  /// [RestoreNotUndoneException].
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
      throw Exception('This file isn’t a holo backup, or it is damaged.');
    }

    final manifestJson = jsonDecode(utf8.decode(await archive.content(manifestFile)));
    final schemaVersion = manifestJson['schemaVersion'] as int? ?? 0;
    if (schemaVersion > BackupWriter.manifestSchemaVersion) {
      throw Exception(
        'This backup was created by a newer version of the app (schema v$schemaVersion). '
        'Please update the app to restore it.',
      );
    }

    final dbEntry = archive.findFile(AppDatabase.fileName);
    if (dbEntry == null) {
      throw Exception('This backup has no database in it.');
    }

    // When they can't be read, the voice profiles saved now are kept.
    final voices = await VoiceArchive.readBackup(archive);
    final settings = await _readSettings(archive);

    cancelToken?.throwIfCancelled();
    final startedAt = DateTime.now();
    await _throwIfBlocked(blocker);

    final swap = await RestoreSwap.begin(onStep: _onStep);
    try {
      final before = await _currentRecordings(db);
      final prepared = await _prepare(
        archive,
        swap,
        _Backup(
          dbEntry: dbEntry,
          voices: voices,
          settings: settings,
          // Archive name without extension ("Team sync_1") -> recording id:
          // from the manifest when the zip has it, else worked out the way
          // export names files ([BackupWriter.archiveNames]).
          names: _manifestNames(manifestJson[BackupWriter.archiveNamesKey]),
        ),
        before: before ?? const {},
        savedPeople: await _savedPeople(db),
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
      await swap.prepareUndo();
      await _onStep?.call(RestoreStep.prepared);

      // Asked again right before anything changes.
      await _throwIfBlocked(blocker);
      cancelToken?.throwIfCancelled();
      final Set<String> replacedAudio;
      // From here the library's own connection saves and deletes nothing:
      // what it is asked to do waits. A recording saved now lands in the
      // library when the restore stops; else its save fails, and the
      // recorder's note adds it at the next start (RecordingJournal).
      try {
        await db?.pause();
        await _onStep?.call(RestoreStep.paused);
        replacedAudio = await _checkUnchanged(before, prepared.reusedAudio, startedAt);
        // Last point where cancelling is safe: nothing has been changed yet.
        cancelToken?.throwIfCancelled();
      } catch (_) {
        db?.resume();
        rethrow;
      }
      archive.keepToEnd();
      await _swapIn(swap, prepared, settings, db, replacedAudio);
      onProgress?.call(1.0, 'Restore complete');
      return RestoreResult(voicesSkipped: !prepared.hasVoices);
    } on RestoreNotUndoneException {
      // Its files are needed to put the library back at the next start.
      rethrow;
    } catch (_) {
      await swap.discard();
      rethrow;
    }
  }

  static Future<void> _throwIfBlocked(Future<RestoreBlockedException?> Function()? blocker) async {
    final blocked = await blocker?.call();
    if (blocked != null) throw blocked;
  }

  /// The library as it is right before the swap, read with a connection of
  /// its own (the app's is paused). Throws when something was added to it, or
  /// audio the backup goes on using ([reused]) was deleted, since [before]
  /// was read. Returns the audio files that may be deleted once the restore
  /// has succeeded: only those of a library that could be read from the start.
  static Future<Set<String>> _checkUnchanged(
      Map<String, Recording>? before, Set<String> reused, DateTime startedAt) async {
    final now = await _currentRecordings(null);
    if (now == null) {
      // Never readable (damaged): the backup may replace it. Readable before:
      // nobody knows what was added since.
      if (before == null) return const {};
      throw const FileSystemException('The library could not be read again');
    }
    final running = _runningJob(now.values);
    if (running != null) throw running;
    // Dates are saved in whole seconds.
    final since = startedAt.subtract(const Duration(seconds: 1));
    if (now.values.any((r) => before == null ? r.createdAt.isAfter(since) : !before.containsKey(r.id))) {
      throw RestoreBlockedException(AppText.restoreNewRecording, AppText.restoreNewRecordingSub);
    }
    if (before == null) return const {};
    final paths = {for (final r in now.values) r.audioFilePath};
    for (final path in reused) {
      // Deleted meanwhile (an Undo toast that ended): the recording goes
      // first, its file right after, and the backup's copy wasn't written.
      if (!paths.contains(path) || !await File(path).exists()) {
        throw PathNotFoundException(path, const OSError('No such file or directory', 2));
      }
    }
    return paths;
  }

  static Map<String, String>? _manifestNames(Object? fromManifest) => fromManifest is Map
      ? {for (final e in fromManifest.entries) if (e.key is String && e.value is String) e.key as String: e.value as String}
      : null;

  /// The backup's settings, or null: zips from before v4 have none, and a bad
  /// or newer settings entry must not fail the whole restore.
  static Future<Map<String, dynamic>?> _readSettings(BackupZipReader archive) async {
    final entry = archive.findFile(BackupWriter.settingsEntry);
    if (entry == null) return null;
    try {
      final data = jsonDecode(utf8.decode(await archive.content(entry)));
      if (data is! Map<String, dynamic>) return null;
      SettingsTransfer.checkVersion(data);
      return data;
    } catch (e) {
      if (kDebugMode) debugPrint('[Restore] settings not used: $e');
      return null;
    }
  }

  /// Everything that takes time, room or a readable zip: the backup's whole
  /// library, ready beside the one in use, which isn't touched.
  Future<_PreparedLibrary> _prepare(
    BackupZipReader archive,
    RestoreSwap swap,
    _Backup backup, {
    required Map<String, Recording> before,
    required List<VoicePerson> savedPeople,
    void Function(double, String)? onProgress,
    BackupCancelToken? cancelToken,
  }) async {
    final manifestNames = backup.names;
    final audio =
        RestoreAudio(archive, swap, freeBytes: _freeBytes, cancelToken: cancelToken, onStep: _onStep);
    final voiceBytes = switch (backup.voices) {
      BackupPeople(:final people) => [
          for (final person in people)
            for (final clip in person.clips) archive.findFile(clip.file)?.size ?? 0,
        ].fold<int>(0, (sum, size) => sum + size),
      _ => 0,
    };
    // The folder the backup's settings pick, when they have one.
    final settingsFolder = backup.settings?[PrefKeys.storageFolder];
    final picked = settingsFolder is String ? settingsFolder : null;
    await audio.checkSpaceForSureCopies(
      backup.dbEntry.size + voiceBytes,
      before.values,
      pickedFolder: picked ?? (await SharedPreferences.getInstance()).getString(PrefKeys.storageFolder),
      isWanted: (entry) => manifestNames?.containsKey(p.basenameWithoutExtension(entry.name)) ?? true,
    );

    onProgress?.call(0.3, 'Restoring database...');
    try {
      await archive.writeEntry(backup.dbEntry, swap.databasePath);
    } on FormatException {
      throw Exception(AppText.restoreDatabaseUnreadable); // damaged in the zip
    }
    if (backup.dbEntry.crc32 != null && !await archive.sameContent(swap.databasePath, backup.dbEntry)) {
      cancelToken?.throwIfCancelled();
      throw Exception(AppText.restoreDatabaseUnreadable);
    }
    await _onStep?.call(RestoreStep.databasePrepared);
    final recordings = await _inPrepared(swap, (db) => db.getAllRecordings());
    final names =
        manifestNames ?? {for (final e in BackupWriter.archiveNames(recordings).entries) e.value: e.key};

    // Target folder: the picked one when holo can save there, else its own
    // (the same test as the recorder and imports: recordings_folder.dart).
    final byId = {for (final r in recordings) r.id: r};
    final total = audio.entries.length;
    final wanted = {for (final entry in audio.entries) entry: ?byId[names[p.basenameWithoutExtension(entry.name)]]};
    final withAudio = {for (final r in wanted.values) r.id};
    final container = await currentContainerPath();
    final paths = await audio.restore(
      wanted,
      before: before,
      taken: {
        for (final r in recordings)
          if (!withAudio.contains(r.id)) (rebasedIntoContainer(r.audioFilePath, container) ?? r.audioFilePath).toLowerCase(),
      },
      folder: await recordingsFolderPath(picked: picked),
      internalFolder: await internalRecordingsPath(),
      otherBytes: voiceBytes,
      onDone: (done) => onProgress?.call(0.4 + 0.4 * done / total, 'Restoring audio ($done/$total)...'),
    );

    final transcripts = [
      for (final f in archive.files)
        if (f.name.startsWith('transcripts/') && f.name.endsWith('.json')) f,
    ];
    if (transcripts.isNotEmpty) onProgress?.call(0.85, 'Restoring transcripts...');
    final (:hasVoices, :audioInUse) = await _inPrepared(swap, (db) async {
      await db.transaction(() async {
        for (final r in recordings) {
          // Without audio in the zip: its file may still be on this phone.
          // Empty: no audio file, as when it is gone.
          final path = paths[r.id] ?? (RestoreAudio.isAudioPath(r.audioFilePath) ? r.audioFilePath : '');
          if (r.audioFilePath == path) continue;
          await db.updateRecording(RecordingsCompanion(id: Value(r.id), audioFilePath: Value(path)));
        }
      });
      await _restoreTranscripts(archive, transcripts, db, names, fromManifest: manifestNames != null);
      // Voice profiles: the backup's (a v4 zip has none, so it leaves
      // nobody), or the saved ones kept when the backup's can't be read or
      // written: the result says they were skipped.
      final hasVoices = await VoiceBackupRestore.apply(archive, db,
          voices: backup.voices, saved: savedPeople, store: VoiceClipStore(root: () async => swap.voices));
      return (
        hasVoices: hasVoices,
        audioInUse: {for (final r in await db.getAllRecordings()) r.audioFilePath},
      );
    });
    cancelToken?.throwIfCancelled();
    return _PreparedLibrary(
      hasVoices: hasVoices,
      audioInUse: audioInUse,
      reusedAudio: {
        for (final MapEntry(key: id, value: path) in paths.entries)
          if (before[id]?.audioFilePath == path) path,
      },
    );
  }

  /// Runs [work] on the backup's database while it is prepared, and leaves it
  /// as one closed file. A database that can't be read says so in plain words.
  static Future<T> _inPrepared<T>(RestoreSwap swap, Future<T> Function(AppDatabase db) work) async {
    final db = AppDatabase.at(swap.databasePath);
    try {
      final result = await work(db);
      await db.customStatement('PRAGMA journal_mode = DELETE');
      return result;
    } on BackupCancelledException {
      rethrow;
    } on FileSystemException {
      rethrow;
    } catch (e) {
      if (kDebugMode) debugPrint('[Restore] the backup’s database: $e');
      if (_isFull(e)) throw FileSystemException('Database not written', swap.databasePath, _noSpace);
      throw Exception(AppText.restoreDatabaseUnreadable);
    } finally {
      await db.close();
    }
  }

  static const _noSpace = OSError('No space left on device', 28);

  /// SQLite's own words for a full disk (SQLITE_FULL), also when the error
  /// comes from its isolate as text.
  static bool _isFull(Object e) => e.toString().contains('disk is full');

  /// The point of no return: the backup takes the library's place, or the
  /// library is put back. [db], the app's own connection, goes on after a
  /// failure and is closed for good after a success. It is paused already.
  static Future<void> _swapIn(
    RestoreSwap swap,
    _PreparedLibrary prepared,
    Map<String, dynamic>? settings,
    AppDatabase? db,
    Iterable<String> replacedAudio,
  ) async {
    try {
      await swap.swapIn(withVoices: prepared.hasVoices);
      if (settings != null) await _applySettings(settings);
      await swap.settingsApplied();
      // Lower case: on case-insensitive storage "a.m4a" and "A.m4a" are one file.
      final inUse = {for (final path in prepared.audioInUse) path.toLowerCase()};
      await swap.finish({
        for (final path in replacedAudio)
          if (path.isNotEmpty && !inUse.contains(path.toLowerCase())) path,
      });
    } catch (e) {
      try {
        await swap.undo();
        await CustomModelStore.load();
        db?.resume();
      } catch (undoError) {
        if (kDebugMode) debugPrint('[Restore] not undone: $undoError');
        throw RestoreNotUndoneException(e);
      }
      rethrow;
    }

    // Nothing below can undo the restore any more, so nothing below fails it.
    try {
      await db?.close();
      if (settings != null) await SettingsTransfer.pruneCustomModelKeys();
    } catch (e) {
      if (kDebugMode) debugPrint('[Restore] after the restore: $e');
    }
    await swap.cleanUp();
  }

  static Future<void> _applySettings(Map<String, dynamic> settings) async {
    try {
      await SettingsTransfer().applySettingsMap(settings, pruneKeys: false);
    } on FileSystemException {
      rethrow; // not saved: the restore is undone
    } on PlatformException {
      rethrow; // the same
    } catch (e) {
      // A bad settings entry must not fail the whole restore.
      if (kDebugMode) debugPrint('[Restore] a bad settings entry: $e');
    }
  }

  /// Restores transcripts from JSON files for recordings missing transcripts.
  Future<void> _restoreTranscripts(
    BackupZipReader archive,
    List<BackupZipEntry> files,
    AppDatabase db,
    Map<String, String> nameToId, {
    required bool fromManifest,
  }) async {
    if (files.isEmpty) return;
    final allRecordings = await db.getAllRecordings();
    for (final file in files) {
      try {
        final jsonStr = utf8.decode(await archive.content(file));
        final data = jsonDecode(jsonStr) as Map<String, dynamic>;

        final match = transcriptMatch(
          allRecordings,
          data,
          p.basenameWithoutExtension(file.name),
          nameToId,
          fromManifest: fromManifest,
        );
        if (match.exact != null) {
          // Its own recording: if that already has a transcript, done.
          await restoreTranscriptJson(db, match.exact!, data);
        } else {
          // Title only: the first same-titled recording still missing one.
          for (final r in match.candidates) {
            if (await restoreTranscriptJson(db, r, data)) break;
          }
        }
      } catch (e) {
        if (_isFull(e) || e is BackupCancelledException) rethrow;
        // Skip malformed transcript files
      }
    }
  }

  /// Every recording in the database the restore is about to replace, by id.
  /// Null when it can't be read, which is not the same as an empty library.
  static Future<Map<String, Recording>?> _currentRecordings(AppDatabase? db) async {
    final source = db ?? AppDatabase();
    try {
      return {for (final r in await source.getAllRecordings()) r.id: r};
    } catch (e) {
      if (kDebugMode) debugPrint('[Restore] the library not read: $e');
      return null;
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

/// What a backup holds, read and checked before anything is written.
class _Backup {
  const _Backup({required this.dbEntry, required this.voices, required this.settings, required this.names});

  final BackupZipEntry dbEntry;
  final BackupVoices voices;
  final Map<String, dynamic>? settings;

  /// The manifest's archive name → recording id; null in older zips.
  final Map<String, String>? names;
}

/// The backup's library, ready to take the place of the one in use.
class _PreparedLibrary {
  const _PreparedLibrary({required this.hasVoices, required this.audioInUse, required this.reusedAudio});

  /// False: the voice profiles saved now stay (the backup's couldn't be used).
  final bool hasVoices;

  /// Every audio path in the backup's database.
  final Set<String> audioInUse;

  /// The files of the library in use that the backup's goes on using.
  final Set<String> reusedAudio;
}
