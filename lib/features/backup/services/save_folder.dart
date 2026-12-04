import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_text.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/services/ios_save_folders.dart';
import 'backup_errors.dart';

/// Where a Save to phone went: the saved file's path and the folder.
typedef SavedToPhone = ({String path, String folder});

/// Save to phone (a backup, a settings file, a voice profile file): one
/// remembered folder shared by all three, a path like the Recordings folder
/// (file_picker's getDirectoryPath). The first save, and Pick another
/// folder, open Android's folder picker; later saves offer the last folder
/// again. Per install, never in a settings file.
///
/// iPhone: the folder comes from the Files picker and is opened through
/// [IosSaveFolders] around each save (iOS forgets access otherwise), so
/// "Save to … again" still saves straight into it after a restart.
class SaveFolderMemory {
  SaveFolderMemory(this._prefs, {IosSaveFolders? ios})
      : _ios = ios ?? (Platform.isIOS ? MethodChannelIosSaveFolders() : null) {
    if (_ios != null) {
      _iosShownName = _prefs.getString(PrefKeys.saveToPhoneFolderName);
      _iosFolderPath = _prefs.getString(PrefKeys.saveToPhoneFolder);
    }
  }

  final SharedPreferences _prefs;
  final IosSaveFolders? _ios;

  /// The folder the last save went to, or null.
  String? get folder {
    final dir = _prefs.getString(PrefKeys.saveToPhoneFolder);
    return dir == null || dir.isEmpty ? null : dir;
  }

  /// iPhone: the name Files shows for the remembered folder, which its path
  /// doesn't tell ("On My iPhone" is ".../File Provider Storage").
  static String? _iosShownName;
  static String? _iosFolderPath;

  /// The name shown for [dir] in "Save to Download again".
  static String displayName(String dir) {
    final shown = _iosShownName;
    if (shown != null && dir == _iosFolderPath) return shown;
    final name = p.basename(dir);
    return name.isEmpty ? dir : name;
  }

  /// Saves with [save] into the remembered folder, or into one from
  /// [pickFolder] (always when [pickAnother] or nothing is remembered).
  /// When the remembered folder refuses (deleted, access lost, full),
  /// [onRememberedFailed] gets its name and the reason, the folder is
  /// forgotten and the picker opens. Null when the user backs out of the
  /// picker. A failure in a picked folder throws [BackupSaveException], as
  /// before. Never overwrites: [save] picks a free name.
  Future<SavedToPhone?> save({
    required Future<String> Function(String dir) save,
    required Future<String?> Function() pickFolder,
    bool pickAnother = false,
    void Function(String folderName, String reason)? onRememberedFailed,
  }) async {
    final ios = _ios;
    if (ios != null) {
      return _saveIos(ios, save: save, pickAnother: pickAnother, onRememberedFailed: onRememberedFailed);
    }
    final remembered = pickAnother ? null : folder;
    if (remembered != null) {
      try {
        return (path: await save(remembered), folder: remembered);
      } on BackupSaveException catch (e) {
        await _prefs.remove(PrefKeys.saveToPhoneFolder);
        onRememberedFailed?.call(displayName(remembered), e.message);
      }
    }
    final dir = await pickFolder();
    if (dir == null) return null;
    final saved = await save(dir);
    await _prefs.setString(PrefKeys.saveToPhoneFolder, dir);
    return (path: saved, folder: dir);
  }

  /// [save] on iPhone: the same steps, with the folder opened for the save
  /// and closed after it. [pickFolder] isn't used: the Files picker is.
  Future<SavedToPhone?> _saveIos(
    IosSaveFolders ios, {
    required Future<String> Function(String dir) save,
    required bool pickAnother,
    void Function(String folderName, String reason)? onRememberedFailed,
  }) async {
    final remembered = pickAnother ? null : folder;
    if (remembered != null) {
      final open = await ios.open(remembered);
      if (open == null) {
        await _prefs.remove(PrefKeys.saveToPhoneFolder);
        onRememberedFailed?.call(displayName(remembered), AppText.saveFolderUnreachable);
      } else {
        try {
          return (path: await save(open), folder: remembered);
        } on BackupSaveException catch (e) {
          await _prefs.remove(PrefKeys.saveToPhoneFolder);
          onRememberedFailed?.call(displayName(remembered), e.message);
        } finally {
          await ios.close(remembered);
        }
      }
    }
    final picked = await ios.pick();
    if (picked == null) return null;
    final dir = picked.path;
    final open = await ios.open(dir);
    if (open == null) throw BackupSaveException(AppText.saveFolderUnreachable);
    final String saved;
    try {
      saved = await save(open);
    } finally {
      await ios.close(dir);
    }
    await _prefs.setString(PrefKeys.saveToPhoneFolder, dir);
    await _prefs.setString(PrefKeys.saveToPhoneFolderName, picked.name);
    _iosShownName = picked.name;
    _iosFolderPath = dir;
    return (path: saved, folder: dir);
  }
}
