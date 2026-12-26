import 'dart:io';
import 'package:flutter/foundation.dart' show visibleForTesting;
import '../../../core/database/app_database.dart';
import 'backup_errors.dart';
import 'backup_restorer.dart';
import 'backup_saver.dart';
import 'backup_writer.dart';
import 'restore_result.dart';
import 'restore_swap.dart';
import 'settings_transfer.dart';

export 'backup_errors.dart';
export 'restore_result.dart';

/// One door to the backup and settings files. The work is done by
/// [BackupWriter] (the backup zip), [BackupSaver] (saving it to a folder,
/// cache cleanup), [SettingsTransfer] (the settings file) and
/// [BackupRestorer] (restoring a zip).
class BackupService {
  /// [restorer]: a test's own (free space, a step that fails).
  const BackupService({this._restorer = const BackupRestorer()});

  final BackupRestorer _restorer;

  /// See [BackupWriter.manifestSchemaVersion].
  static const manifestSchemaVersion = BackupWriter.manifestSchemaVersion;

  /// [onUnreadableAudio]: how many recordings' audio couldn't be read and
  /// was left out (the rest of the backup, transcripts included, is made).
  Future<String> exportBackup(
    AppDatabase db, {
    void Function(double, String)? onProgress,
    BackupCancelToken? cancelToken,
    void Function(int count)? onUnreadableAudio,
  }) =>
      BackupWriter().exportBackup(db, onProgress: onProgress, cancelToken: cancelToken, onUnreadableAudio: onUnreadableAudio);

  @visibleForTesting
  static bool canReadFile(File f) => BackupWriter.canReadFile(f);

  static String megabytes(int bytes) => BackupWriter.megabytes(bytes);

  Future<String> saveBackupTo(String zipPath, String dir, {void Function(double)? onProgress}) =>
      BackupSaver().saveBackupTo(zipPath, dir, onProgress: onProgress);

  static Future<void> deleteStaleBackups() => BackupSaver.deleteStaleBackups();

  Future<Map<String, dynamic>> buildSettingsMap() => SettingsTransfer().buildSettingsMap();

  Future<String> exportSettings() => SettingsTransfer().exportSettings();

  Future<void> importSettings(String jsonPath) => SettingsTransfer().importSettings(jsonPath);

  static String settingsImportFailureReason(Object e) => SettingsTransfer.settingsImportFailureReason(e);

  Future<void> applySettingsMap(Map<String, dynamic> data) => SettingsTransfer().applySettingsMap(data);

  static Future<RestoreBlockedException?> restoreBlocker(
    AppDatabase db, {
    required bool recording,
    bool downloadingModel = false,
  }) =>
      BackupRestorer.restoreBlocker(db, recording: recording, downloadingModel: downloadingModel);

  /// See [RestoreSwap.finishInterrupted].
  static Future<void> finishInterruptedRestore() => RestoreSwap.finishInterrupted();

  Future<RestoreResult> importBackup(
    String zipFilePath, {
    void Function(double, String)? onProgress,
    AppDatabase? db,
    BackupCancelToken? cancelToken,
    Future<RestoreBlockedException?> Function()? blocker,
  }) =>
      _restorer.importBackup(zipFilePath, onProgress: onProgress, db: db, cancelToken: cancelToken, blocker: blocker);

  Future<bool> restoreTranscriptJson(AppDatabase db, Recording recording, Map<String, dynamic> data) =>
      _restorer.restoreTranscriptJson(db, recording, data);
}
