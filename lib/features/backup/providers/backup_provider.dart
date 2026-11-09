import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart';
import '../services/backup_service.dart';

enum BackupOperation { idle, exporting, importing }

class BackupState {
  final BackupOperation operation;
  final double progress;
  final String label;
  final String? error;
  final String? resultPath;
  final bool requiresRestart;
  /// The last operation was stopped by the user (no error, no result).
  final bool cancelled;

  const BackupState({
    this.operation = BackupOperation.idle,
    this.progress = 0,
    this.label = '',
    this.error,
    this.resultPath,
    this.requiresRestart = false,
    this.cancelled = false,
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
  final BackupService _service = BackupService();
  BackupCancelToken? _cancelToken;

  BackupNotifier(this._db) : super(const BackupState());

  Future<void> exportBackup() async {
    if (state.isRunning) return;
    final token = _cancelToken = BackupCancelToken();
    state = const BackupState(operation: BackupOperation.exporting, progress: 0, label: 'Starting...');
    try {
      final path = await _service.exportBackup(
        _db,
        onProgress: (progress, label) {
          if (!token.isCancelled) state = state.copyWith(progress: progress, label: label);
        },
        cancelToken: token,
      );
      state = BackupState(
        operation: BackupOperation.idle,
        progress: 1.0,
        label: 'Export complete',
        resultPath: path,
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
      await _service.importBackup(
        zipFilePath,
        onProgress: (progress, label) {
          state = state.copyWith(progress: progress, label: label);
        },
        db: _db,
        cancelToken: token,
      );
      state = const BackupState(
        operation: BackupOperation.idle,
        progress: 1.0,
        label: 'Restore complete',
        requiresRestart: true,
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

  /// Stops a running export at the next file boundary. A restore can only be
  /// stopped before the database has been overwritten; after that the call
  /// is ignored and the restore finishes.
  void cancel() {
    _cancelToken?.cancel();
    if (state.operation == BackupOperation.exporting) {
      state = state.copyWith(label: 'Stopping...');
    }
  }

  void reset() {
    state = const BackupState();
  }
}

final backupProvider = StateNotifierProvider<BackupNotifier, BackupState>((ref) {
  final db = ref.watch(databaseProvider);
  return BackupNotifier(db);
});
