import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/local_models_provider.dart';
import '../../recording/services/headless_recording_controller.dart';
import '../../transcription/services/background_transcription_manager.dart';
import '../services/backup_service.dart';
import '../services/save_folder.dart';

/// `saving`: the finished backup is being copied to a folder the user picked.
enum BackupOperation { idle, exporting, importing, saving }

class BackupState {
  final BackupOperation operation;
  final double progress;
  final String label;
  final String? error;
  final String? resultPath;
  /// Size of the zip at [resultPath], for "Backup ready" and "Saving".
  final int? resultBytes;
  /// Why the last "Save to phone" failed; shown on "Backup ready".
  final String? saveError;
  /// [resultPath] is a settings-only JSON (Export settings), not a backup zip.
  final bool settingsOnly;
  /// Only a restart goes on: the restore is done, or (with [error]) it failed
  /// and the library from before is put back at the next start.
  final bool requiresRestart;
  /// The last operation was stopped by the user (no error, no result).
  final bool cancelled;
  /// The restore didn't start: a recording or a job began before the
  /// database was replaced. Nothing was changed.
  final RestoreBlockedException? blocked;
  /// Recordings whose audio couldn't be read and isn't in the backup
  /// (Android 10 and older, Storage turned off); "Backup ready" says so.
  final int unreadableAudio;
  /// The restore kept the voice profiles saved before it: the backup's
  /// couldn't be read. "Restore complete" says so.
  final bool voicesNotRestored;

  const BackupState({
    this.operation = BackupOperation.idle,
    this.progress = 0,
    this.label = '',
    this.error,
    this.resultPath,
    this.resultBytes,
    this.saveError,
    this.settingsOnly = false,
    this.requiresRestart = false,
    this.cancelled = false,
    this.blocked,
    this.unreadableAudio = 0,
    this.voicesNotRestored = false,
  });

  bool get isRunning => operation != BackupOperation.idle;

  BackupState copyWith({
    BackupOperation? operation,
    double? progress,
    String? label,
    String? error,
    String? resultPath,
    bool? requiresRestart,
    bool? cancelled,
  }) {
    return BackupState(
      operation: operation ?? this.operation,
      progress: progress ?? this.progress,
      label: label ?? this.label,
      error: error,
      resultPath: resultPath,
      requiresRestart: requiresRestart ?? this.requiresRestart,
      cancelled: cancelled ?? this.cancelled,
    );
  }
}

class BackupNotifier extends StateNotifier<BackupState> {
  final AppDatabase _db;
  final BackupService _service;
  BackupCancelToken? _cancelToken;

  final Future<RestoreBlockedException?> Function()? _restoreBlocker;

  BackupNotifier(this._db, [this._restoreBlocker, this._service = const BackupService()]) : super(const BackupState());

  /// Why a restore must wait right now (recording, importing,
  /// transcribing, a phone model downloading), or null. See [BackupService.restoreBlocker].
  Future<RestoreBlockedException?> restoreBlocker() async => _restoreBlocker?.call();

  Future<void> exportBackup() async {
    if (state.isRunning) return;
    final token = _cancelToken = BackupCancelToken();
    state = const BackupState(operation: BackupOperation.exporting, progress: 0, label: 'Starting...');
    var unreadable = 0;
    try {
      final path = await _service.exportBackup(
        _db,
        onProgress: (progress, label) {
          if (!token.isCancelled) state = state.copyWith(progress: progress, label: label);
        },
        cancelToken: token,
        onUnreadableAudio: (n) => unreadable = n,
      );
      state = BackupState(
        operation: BackupOperation.idle,
        progress: 1.0,
        label: 'Export complete',
        resultPath: path,
        resultBytes: await File(path).length(),
        unreadableAudio: unreadable,
      );
    } on BackupCancelledException {
      state = const BackupState(cancelled: true);
    } catch (e) {
      state = BackupState(
        operation: BackupOperation.idle,
        error: e.toString(),
      );
    } finally {
      _cancelToken = null;
    }
  }

  Future<void> importBackup(String zipFilePath) async {
    if (state.isRunning) return;
    final token = _cancelToken = BackupCancelToken();
    state = const BackupState(operation: BackupOperation.importing, progress: 0, label: 'Starting...');
    try {
      final result = await _service.importBackup(
        zipFilePath,
        onProgress: (progress, label) {
          state = state.copyWith(progress: progress, label: label);
        },
        db: _db,
        cancelToken: token,
        blocker: _restoreBlocker,
      );
      state = BackupState(
        operation: BackupOperation.idle,
        progress: 1.0,
        label: 'Restore complete',
        requiresRestart: true,
        voicesNotRestored: result.voicesSkipped,
      );
    } on BackupCancelledException {
      state = const BackupState(cancelled: true);
    } on RestoreBlockedException catch (e) {
      state = BackupState(blocked: e);
    } on RestoreNotUndoneException catch (e) {
      state = BackupState(error: e.toString(), requiresRestart: true);
    } catch (e) {
      state = BackupState(
        operation: BackupOperation.idle,
        error: e.toString(),
      );
    } finally {
      _cancelToken = null;
    }
  }

  /// Stops a running export at the next file boundary. A restore can only be
  /// stopped before the backup takes the library's place; after that the call
  /// is ignored and the restore finishes.
  void cancel() {
    _cancelToken?.cancel();
    if (state.operation == BackupOperation.exporting) {
      state = state.copyWith(label: 'Stopping...');
    }
  }

  /// Copies the finished backup into [dir] with progress, then deletes the
  /// cache copy. Returns the saved path once the file is flushed and closed.
  /// On failure the state goes back to "Backup ready" with [BackupState.saveError]
  /// saying why, and the error is rethrown, so the user can pick another
  /// folder or share instead.
  Future<String> saveBackup(String dir) async {
    final ready = state;
    final path = ready.resultPath!;
    final total = ready.resultBytes ?? 0;
    BackupState saving(double f) => BackupState(
          operation: BackupOperation.saving,
          progress: f,
          label: 'Saved ${BackupService.megabytes((total * f).round())} of ${BackupService.megabytes(total)}',
          resultPath: path,
          resultBytes: total,
          settingsOnly: ready.settingsOnly,
          unreadableAudio: ready.unreadableAudio,
        );
    state = saving(0);
    try {
      final saved = await _service.saveBackupTo(path, dir, onProgress: (f) => state = saving(f));
      state = const BackupState();
      return saved;
    } catch (e) {
      state = BackupState(
        progress: ready.progress,
        label: ready.label,
        resultPath: path,
        resultBytes: ready.resultBytes,
        saveError: e is BackupSaveException ? e.message : 'Couldn’t save there. Pick another folder, or use Share.',
        settingsOnly: ready.settingsOnly,
        unreadableAudio: ready.unreadableAudio,
      );
      rethrow;
    }
  }

  /// Export settings (a small JSON, never API keys): straight to the same
  /// "ready" state as a backup, so it gets the same Share / Save to phone
  /// flow. On failure [BackupState.error] is set.
  Future<void> exportSettings() async {
    if (state.isRunning) return;
    try {
      final path = await _service.exportSettings();
      state = BackupState(
        progress: 1.0,
        label: 'Export complete',
        resultPath: path,
        resultBytes: await File(path).length(),
        settingsOnly: true,
      );
    } catch (e) {
      state = BackupState(error: e.toString());
    }
  }

  /// After a share: deletes the finished backup from holo's cache and clears
  /// the state. share_plus hands the other app its own copy.
  Future<void> discard() async {
    final path = state.resultPath;
    state = const BackupState();
    if (path == null) return;
    try {
      await File(path).delete();
    } on FileSystemException {
      // Best effort: a copy left in holo's cache only takes space.
    }
  }

  void reset() {
    state = const BackupState();
  }
}

final backupProvider = StateNotifierProvider<BackupNotifier, BackupState>((ref) {
  final db = ref.watch(databaseProvider);
  return BackupNotifier(db, () async {
    // Rows a closed app left "transcribing" are failures, not running jobs.
    try {
      await ref.read(interruptedJobsRecoveryProvider.future);
    } catch (_) {
      // Recovery logs its own failure; this only waits for it.
    }
    return BackupService.restoreBlocker(
      db,
      recording: ref.read(headlessRecordingProvider).isActive,
      downloadingModel: ref.read(localModelsProvider).isFetching,
    );
  });
});

/// The folder Save to phone last saved to (Backup ready, Settings file
/// ready), or null. Invalidate after a save.
final saveFolderProvider = FutureProvider.autoDispose<String?>(
  (ref) async => SaveFolderMemory(await SharedPreferences.getInstance()).folder,
);
