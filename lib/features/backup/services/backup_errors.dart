import 'dart:async';

/// Lets the UI stop a running export (N41). An import can only be cancelled
/// before the database file is overwritten; after that it runs to the end so
/// the restore is never left half-done.
class BackupCancelToken {
  final _cancelled = Completer<void>();
  bool get isCancelled => _cancelled.isCompleted;

  /// Completes when [cancel] is called (a restore stops a zip read that is
  /// still running: `BackupZipReader.open`).
  Future<void> get whenCancelled => _cancelled.future;

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }

  void throwIfCancelled() {
    if (isCancelled) throw BackupCancelledException();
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
