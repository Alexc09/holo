import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';

/// A folder exports are saved to: its Android SAF tree URI and the name to
/// show ("Documents", "Meetings").
@immutable
class ExportFolder {
  const ExportFolder(this.uri, this.name);
  final String uri;
  final String name;
}

/// One saved export: the file name Android gave it (it adds " (1)" when the
/// name is taken) and the folder it went into.
@immutable
class SavedExport {
  const SavedExport(this.fileName, this.folder);
  final String fileName;
  final String folder;
}

/// The phone's folder access (MainActivity.kt, Storage Access Framework).
abstract class ExportFolderPlatform {
  /// Opens Android's folder picker, starting in [initialUri] when given, and
  /// keeps write access to the picked folder across restarts. Null when the
  /// user backs out.
  Future<ExportFolder?> pick({String? initialUri});

  /// The folder's name while holo can still write there; null when access
  /// was revoked or the folder is gone.
  Future<String?> folderName(String uri);

  /// Writes [bytes] as a new file named [fileName] in [folderUri] and returns
  /// the file name actually used.
  Future<String> write(String folderUri, String fileName, Uint8List bytes);
}

class MethodChannelExportFolderPlatform implements ExportFolderPlatform {
  // Same channel MainActivity already serves (wire name stays "vesper").
  static const _channel = MethodChannel('vesper/hotkey');

  @override
  Future<ExportFolder?> pick({String? initialUri}) async {
    final r = await _channel.invokeMapMethod<String, dynamic>('pickExportFolder', {'initialUri': initialUri});
    if (r == null) return null;
    return ExportFolder(r['uri'] as String, r['name'] as String);
  }

  @override
  Future<String?> folderName(String uri) =>
      _channel.invokeMethod<String>('exportFolderName', {'uri': uri});

  @override
  Future<String> write(String folderUri, String fileName, Uint8List bytes) async =>
      (await _channel.invokeMethod<String>('writeExportFile', {'uri': folderUri, 'name': fileName, 'bytes': bytes}))!;
}

/// "Save to device": the first save asks for a folder, later saves go
/// straight to it (no picker, no "Allow" prompt) until the user picks
/// "Change folder" or access to the folder is lost.
class ExportSaver {
  ExportSaver(this._prefs, {ExportFolderPlatform? platform})
      : _platform = platform ?? MethodChannelExportFolderPlatform();

  final SharedPreferences _prefs;
  final ExportFolderPlatform _platform;

  /// The remembered folder, if holo can still write there.
  Future<ExportFolder?> currentFolder() async {
    final uri = _prefs.getString(PrefKeys.exportFolderUri);
    if (uri == null) return null;
    final name = await _platform.folderName(uri);
    return name == null ? null : ExportFolder(uri, name);
  }

  /// Saves into the remembered folder, or asks for one first (always when
  /// [changeFolder]). The picker opens in the last folder used. Null when
  /// the user backs out of the picker.
  Future<SavedExport?> save(String fileName, Uint8List bytes, {bool changeFolder = false}) async {
    var folder = changeFolder ? null : await currentFolder();
    if (folder == null) {
      folder = await _platform.pick(initialUri: _prefs.getString(PrefKeys.exportFolderUri));
      if (folder == null) return null;
      await _prefs.setString(PrefKeys.exportFolderUri, folder.uri);
    }
    final saved = await _platform.write(folder.uri, fileName, bytes);
    return SavedExport(saved, folder.name);
  }
}
