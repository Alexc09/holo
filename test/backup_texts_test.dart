// Old-Android retest B and C: backup errors in plain words, the note for
// audio left out of a backup, and why a picked folder is refused.
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:holo/core/services/storage_access.dart';
import 'package:holo/features/backup/widgets/backup_progress_dialog.dart';
import 'package:holo/features/settings/screens/storage_page.dart';

void main() {
  group('BackupProgressDialog.cleanError: never a raw file-system exception', () {
    test('PathAccessException (Storage off on Android 10 and older)', () {
      const raw = "PathAccessException: Cannot open file, path = '/storage/emulated/0/Download/Recording Nov 13.m4a' "
          '(OS Error: Permission denied, errno = 13)';
      final s = BackupProgressDialog.cleanError(raw);
      expect(s, 'holo isn’t allowed to read or write one of the files. Check Storage for holo in Android settings, then try again.');
      expect(s, isNot(contains('Exception')));
      expect(s, isNot(contains('/storage')));
    });

    test('gone, full, other', () {
      expect(BackupProgressDialog.cleanError("PathNotFoundException: Cannot open file, path = '/x' (OS Error: No such file or directory, errno = 2)"),
          'A file holo needed isn’t there any more. Try again.');
      expect(BackupProgressDialog.cleanError("FileSystemException: Cannot write, path = '/x' (OS Error: No space left on device, errno = 28)"),
          'There isn’t enough free space on this phone. Free up space, then try again.');
      expect(BackupProgressDialog.cleanError("FileSystemException: Cannot open file, path = '/x' (OS Error: I/O error, errno = 5)"),
          'holo couldn’t read or write a file. Try again.');
    });

    test('plain messages keep their words', () {
      expect(BackupProgressDialog.cleanError('Exception: Database file not found'), 'Database file not found');
    });
  });

  test('the note for audio left out of a backup', () {
    expect(BackupProgressDialog.unreadableAudioNote(2),
        '2 recordings’ audio couldn’t be read and wasn’t included. Everything else about them is in the backup.');
    expect(BackupProgressDialog.unreadableAudioNote(1),
        '1 recording’s audio couldn’t be read and wasn’t included. Everything else about it is in the backup.');
  });

  group('recordings folder refused', () {
    const folder = '/storage/emulated/0/Download';

    test('Android 10 and older without Storage: names the permission', () {
      for (final a in [StorageAccessResult.denied, StorageAccessResult.permanentlyDenied]) {
        expect(folderFallbackNote(folder, a),
            'holo needs Storage permission to save in $folder. Until it’s allowed, recordings go to its own storage.');
      }
    });

    test('any other reason: pick another folder (as before)', () {
      for (final a in [null, StorageAccessResult.granted]) {
        expect(folderFallbackNote(folder, a), 'holo can’t save in $folder, so recordings go to its own storage. Pick another folder.');
      }
    });
  });

  group('StorageAccess.current (no prompt)', () {
    test('Android 11+: granted without asking', () async {
      StorageAccess.sdkInt = () async => 33;
      StorageAccess.status = () async => PermissionStatus.denied;
      expect(await StorageAccess.current(), StorageAccessResult.granted);
    });

    test('Android 10 and older: as Android reports it', () async {
      StorageAccess.sdkInt = () async => 29;
      StorageAccess.status = () async => PermissionStatus.denied;
      expect(await StorageAccess.current(), StorageAccessResult.denied);
      StorageAccess.status = () async => PermissionStatus.permanentlyDenied;
      expect(await StorageAccess.current(), StorageAccessResult.permanentlyDenied);
      StorageAccess.status = () async => PermissionStatus.granted;
      expect(await StorageAccess.current(), StorageAccessResult.granted);
    });
  });
}
