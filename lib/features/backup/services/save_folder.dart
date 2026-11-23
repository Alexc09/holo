import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';
import 'backup_errors.dart';

/// Where a Save to phone went: the saved file's path and the folder.
typedef SavedToPhone = ({String path, String folder});

/// Save to phone (a backup, a settings file, a voice profile file): one
/// remembered folder shared by all three, a path like the Recordings folder
/// (file_picker's getDirectoryPath). The first save, and Pick another
/// folder, open Android's folder picker; later saves offer the last folder
/// again. Per install, never in a settings file.
class SaveFolderMemory {
  SaveFolderMemory(this._prefs);

  final SharedPreferences _prefs;

  /// The folder the last save went to, or null.
  String? get folder {
    final dir = _prefs.getString(PrefKeys.saveToPhoneFolder);
    return dir == null || dir.isEmpty ? null : dir;
  }

  /// The name shown for [dir] in "Save to Download again".
  static String displayName(String dir) {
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
}
