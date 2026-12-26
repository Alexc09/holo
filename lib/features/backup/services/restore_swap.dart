// The files of a restore, in one folder of holo's private storage
// (`<app documents>/.holo_restore`), so that a failure or a closed app never
// leaves half a library:
//
// 1. Everything new is prepared there first: the backup's database, its voice
//    clips, and a note of every audio file copied into the recordings folder.
//    The library in use isn't touched.
// 2. [RestoreSwap.swapIn] moves the library's database and voice clips to
//    `old/` and the new ones into their place (renames on one file system).
//    From the `swapping` file on, a restore that stops is undone.
// 3. [RestoreSwap.finish] turns `swapping` into `finished` in one rename: the
//    moment the backup is the library. Nothing is undone after it.
//
// [RestoreSwap.finishInterrupted] runs before anything opens the database at
// the next start: it undoes or cleans up whatever a closed app left here.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';
import '../../../core/database/app_database.dart';
import '../../voices/services/voice_clip_store.dart';
import 'backup_errors.dart';

/// Where a restore is, for a test that stops or fails it there.
enum RestoreStep {
  /// The backup's database is written beside the one in use.
  databasePrepared,

  /// An audio file is about to be written, and is written.
  copyingAudio,
  audioCopied,

  /// Everything is ready; the library is about to change.
  prepared,

  /// The library's own connection is closed: what it is asked to save waits.
  paused,

  /// The library's database, then its voice clips, are set aside.
  databaseSetAside,
  databaseSwapped,
  voicesSetAside,
  voicesSwapped,
  settingsApplied,

  /// The backup is the library; only cleaning up is left.
  finished,

  /// The old library is about to be put back.
  undoing,
}

typedef RestoreStepHook = Future<void> Function(RestoreStep step);

class RestoreSwap {
  RestoreSwap._(this._docs, this._onStep);

  static const folderName = '.holo_restore';

  /// What SQLite keeps next to a database.
  static const _sidecars = ['-wal', '-shm', '-journal'];

  /// An undo at start is tried this often (a plugin can be late).
  static const _startTries = 3;
  static const _startRetryWait = Duration(milliseconds: 200);

  final String _docs;
  final RestoreStepHook? _onStep;

  String get _folder => p.join(_docs, folderName);
  String get _old => p.join(_folder, 'old');
  String get _database => p.join(_docs, AppDatabase.fileName);
  String get _oldDatabase => p.join(_old, AppDatabase.fileName);
  String get _voices => p.join(_docs, VoiceClipStore.folderName);
  String get _oldVoices => p.join(_old, VoiceClipStore.folderName);
  File get _copied => File(p.join(_folder, 'copied_audio.jsonl'));
  File get _replaced => File(p.join(_folder, 'replaced_audio.json'));
  File get _settings => File(p.join(_folder, 'settings_before.json'));
  File get _swapping => File(p.join(_folder, 'swapping'));
  File get _finished => File(p.join(_folder, 'finished'));

  /// The backup's database, while it is prepared.
  String get databasePath => p.join(_folder, AppDatabase.fileName);

  /// The backup's voice clips, while they are prepared.
  Directory get voices => Directory(p.join(_folder, VoiceClipStore.folderName));

  /// An empty folder for a new restore. Throws [RestoreNotUndoneException]
  /// while an earlier one still has to be undone.
  static Future<RestoreSwap> begin({RestoreStepHook? onStep}) async {
    final swap = RestoreSwap._((await getApplicationDocumentsDirectory()).path, onStep);
    if (await swap._swapping.exists()) {
      throw const RestoreNotUndoneException('An earlier restore is not undone yet');
    }
    // What the last start couldn't delete. Its lists of audio files are old by
    // now, so they are not followed.
    await swap._deleteFolder();
    await Directory(swap._old).create(recursive: true);
    return swap;
  }

  /// At start, before anything reads the database or the settings: puts the
  /// old library back when holo was closed during the swap, and deletes what
  /// an unfinished restore left. Never throws; an undo that fails is tried
  /// again at the next start.
  static Future<void> finishInterrupted() async {
    for (var attempt = 1; attempt <= _startTries; attempt++) {
      try {
        final swap = RestoreSwap._((await getApplicationDocumentsDirectory()).path, null);
        if (!await Directory(swap._folder).exists()) return;
        if (await swap._finished.exists()) {
          await swap.deleteReplacedAudio();
        } else {
          if (await swap._swapping.exists()) await swap.undo();
          await swap.deleteCopiedAudio();
        }
        await swap._deleteFolder();
        return;
      } catch (e) {
        if (kDebugMode) debugPrint('[Restore] interrupted restore not cleaned up: $e');
        await Future<void>.delayed(_startRetryWait * attempt);
      }
    }
  }

  // ---- Audio files outside the folder ----

  /// Notes that the restore created the file at [path], which will hold at
  /// most [size] bytes. Written before the audio is.
  Future<void> noteCopied(String path, int size) => _note({'path': _stored(path), 'size': size});

  /// The file at [path] is deleted again: the name isn't the restore's any
  /// more.
  Future<void> noteGone(String path) => _note({'path': _stored(path)});

  Future<void> _note(Map<String, Object> line) =>
      _copied.writeAsString('${jsonEncode(line)}\n', mode: FileMode.append, flush: true);

  /// Deletes the audio files this restore created, and only those.
  Future<void> deleteCopiedAudio() async {
    if (!await _copied.exists()) return;
    final sizes = <String, int?>{};
    // The last line can end inside a letter: the others still count.
    for (final line in await _copied.readAsLines(encoding: const Utf8Codec(allowMalformed: true))) {
      try {
        final note = jsonDecode(line) as Map<String, dynamic>;
        sizes[note['path'] as String] = note['size'] as int?;
      } on FormatException {
        // The last line, cut off when holo was closed: its file has no audio yet.
      }
    }
    for (final MapEntry(key: path, value: size) in sizes.entries) {
      if (size != null) await _deleteAudio(_absolute(path), maxSize: size);
    }
    await _copied.delete();
  }

  /// Deletes the audio files of the replaced library that [finish] listed.
  Future<void> deleteReplacedAudio() async {
    if (!await _replaced.exists()) return;
    for (final path in (jsonDecode(await _replaced.readAsString()) as List).cast<String>()) {
      await _deleteAudio(_absolute(path));
    }
    await _replaced.delete();
  }

  static Future<void> _deleteAudio(String path, {int? maxSize}) async {
    try {
      final file = File(path);
      if (!await file.exists()) return;
      if (maxSize != null && await file.length() > maxSize) return;
      await file.delete();
    } on FileSystemException {
      // Best effort: a file that won't delete only stays on disk.
    }
  }

  /// Paths inside holo's own storage are kept relative: an iPhone moves that
  /// folder when holo is updated.
  String _stored(String path) => p.isWithin(_docs, path) ? p.relative(path, from: _docs) : path;
  String _absolute(String stored) => p.isAbsolute(stored) ? stored : p.join(_docs, stored);

  // ---- The swap ----

  Future<void> _step(RestoreStep step) async => _onStep?.call(step);

  /// Keeps what [undo] needs. Nothing of the library has changed yet.
  Future<void> prepareUndo() async {
    final prefs = await SharedPreferences.getInstance();
    await _settings.writeAsString(jsonEncode({for (final key in prefs.getKeys()) key: prefs.get(key)}), flush: true);
    // So "set aside" always has a folder to move, and undo one to put back.
    await Directory(_voices).create(recursive: true);
  }

  /// Puts the prepared database (and voice clips, with [withVoices]) in the
  /// library's place. The app's own connection must be paused. The caller
  /// calls [undo] when this or anything after it fails before [finish].
  Future<void> swapIn({required bool withVoices}) async {
    await _swapping.writeAsString('', flush: true);
    // The database last: without its -wal in place it must not be opened.
    for (final suffix in [..._sidecars, '']) {
      await _moveIfThere('$_database$suffix', '$_oldDatabase$suffix');
    }
    await _step(RestoreStep.databaseSetAside);
    await File(databasePath).rename(_database);
    await _step(RestoreStep.databaseSwapped);
    if (!withVoices) return;
    await Directory(_voices).rename(_oldVoices);
    await _step(RestoreStep.voicesSetAside);
    await voices.rename(_voices);
    await _step(RestoreStep.voicesSwapped);
  }

  Future<void> settingsApplied() => _step(RestoreStep.settingsApplied);

  /// The backup is the library from here on. [replacedAudio]: files only the
  /// old one used, for [deleteReplacedAudio].
  Future<void> finish(Iterable<String> replacedAudio) async {
    await _replaced.writeAsString(jsonEncode([for (final path in replacedAudio) _stored(path)]), flush: true);
    await _swapping.rename(_finished.path);
  }

  /// After [finish]: deletes the old library's audio and files.
  Future<void> cleanUp() async {
    try {
      await _step(RestoreStep.finished);
      await deleteReplacedAudio();
      await _deleteFolder();
    } catch (e) {
      // Tried again at the next start; the library doesn't use any of it.
      if (kDebugMode) debugPrint('[Restore] not cleaned up: $e');
    }
  }

  /// Puts the library back as it was before [swapIn]. Safe to run again when
  /// it was itself interrupted.
  Future<void> undo() async {
    await _step(RestoreStep.undoing);
    if (await File(_oldDatabase).exists()) {
      for (final suffix in _sidecars) {
        final file = File('$_database$suffix');
        if (await file.exists()) await file.delete();
      }
    }
    // The database first: once it is back, its own -wal is never taken for
    // the new one's above.
    for (final suffix in ['', ..._sidecars]) {
      await _moveIfThere('$_oldDatabase$suffix', '$_database$suffix');
    }
    if (await Directory(_oldVoices).exists()) {
      if (await Directory(_voices).exists()) {
        if (await voices.exists()) await voices.delete(recursive: true);
        await Directory(_voices).rename(voices.path);
      }
      await Directory(_oldVoices).rename(_voices);
    }
    await _undoSettings();
    await _swapping.delete();
  }

  Future<void> _undoSettings() async {
    final before = jsonDecode(await _settings.readAsString()) as Map<String, dynamic>;
    final prefs = await SharedPreferences.getInstance();
    // The recorder's own notes, not a setting: a recording made since keeps its.
    const notes = PrefKeys.recordingsInProgress;
    before.remove(notes);
    if (prefs.get(notes) case final now?) before[notes] = now;
    for (final key in prefs.getKeys().difference(before.keys.toSet())) {
      _check(await prefs.remove(key));
    }
    for (final MapEntry(:key, :value) in before.entries) {
      if (jsonEncode(prefs.get(key)) == jsonEncode(value)) continue;
      _check(switch (value) {
        final bool v => await prefs.setBool(key, v),
        final int v => await prefs.setInt(key, v),
        final double v => await prefs.setDouble(key, v),
        final String v => await prefs.setString(key, v),
        final List v => await prefs.setStringList(key, v.cast<String>()),
        _ => throw StateError('Unknown kind of setting: $key'),
      });
    }
  }

  static void _check(bool saved) {
    if (!saved) throw const FileSystemException('A setting could not be put back');
  }

  static Future<void> _moveIfThere(String from, String to) async {
    if (await File(from).exists()) await File(from).rename(to);
  }

  // ---- Cleaning up ----

  /// Deletes everything the restore made, before [swapIn] or after [undo].
  Future<void> discard() async {
    try {
      await deleteCopiedAudio();
      await _deleteFolder();
    } catch (e) {
      // Tried again at the next start; the library doesn't use any of it.
      if (kDebugMode) debugPrint('[Restore] not cleaned up: $e');
    }
  }

  Future<void> _deleteFolder() async {
    // `finished` last: the old library's files go only while it says so.
    final folder = Directory(_folder);
    if (!await folder.exists()) return;
    await for (final entry in folder.list(followLinks: false)) {
      if (!p.equals(entry.path, _finished.path)) await entry.delete(recursive: true);
    }
    await folder.delete(recursive: true);
  }
}
