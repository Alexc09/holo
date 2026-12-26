import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/pref_keys.dart';

/// The probe [canSaveRecordingsIn] writes: named like a recording. Android's
/// scoped storage only lets apps put audio files in shared audio folders
/// (Music/, Recordings/…), so an extension-less probe failed there even
/// though recordings save fine.
const recordingsFolderProbe = '.holo_write_test.m4a';

/// Whether holo can save recordings in [path]: creates it if needed, then
/// writes and deletes [recordingsFolderProbe]. Never throws.
Future<bool> canSaveRecordingsIn(String path) async {
  try {
    final dir = Directory(path);
    if (!await dir.exists()) await dir.create(recursive: true);
    final probe = File(p.join(dir.path, recordingsFolderProbe));
    await probe.writeAsBytes(const []);
    await probe.delete();
    return true;
  } catch (_) {
    return false;
  }
}

/// holo's own folder (app documents/holo), created if needed.
Future<String> internalRecordingsPath() async {
  final docs = await getApplicationDocumentsDirectory();
  final dir = Directory(p.join(docs.path, 'holo'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir.path;
}

/// iPhone: recordings always stay in holo's own folder. iOS lets holo into a
/// folder picked in Files only until holo closes (file_picker keeps no
/// bookmark), so a picked folder would quietly stop working. Settings ›
/// Storage & backup shows no folder choice there.
bool Function() recordingsFolderFixed = () => Platform.isIOS;

/// Where new recordings, imports and restored audio go: the folder picked in
/// Settings › Storage & backup when holo can save there, else its own folder
/// (always on iPhone, [recordingsFolderFixed]). The recorder, imports and
/// restore all use this. [picked]: the folder a backup's settings are about to
/// pick, in place of the saved one.
Future<String> recordingsFolderPath({String? picked}) async {
  if (recordingsFolderFixed()) return internalRecordingsPath();
  final custom = picked ?? (await SharedPreferences.getInstance()).getString(PrefKeys.storageFolder);
  if (custom != null && custom.isNotEmpty && await canSaveRecordingsIn(custom)) return custom;
  return internalRecordingsPath();
}
