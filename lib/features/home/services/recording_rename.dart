import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../../core/database/app_database.dart';
import '../../../core/utils/filename_sanitizer.dart';

// A recording's audio file is named after its title: "Weekly sync.m4a", then
// "Weekly sync (1).m4a", "(2)"… on a clash, in the same folder, with the
// original extension. The recorder (start and Stop), import and every rename
// (Home's tray, the recording page) use this file, so they all agree.
//
// The file only follows the title when it safely can. Missing, owned by
// another app (an old install's files in Download), a folder that isn't
// writable any more: the title still changes, the file keeps its name, and
// one debug line says why. While the recording is being imported or
// transcribed (queued jobs too: they hold the path they were given) the file
// is left alone, and [syncAudioFileName] catches it up when the job ends.

/// Longest file name base, in UTF-8 bytes (Android allows 255 for the whole
/// name; this leaves room for " (12)" and the extension).
const int audioNameMaxBytes = 200;

/// The file name (without extension) for a recording called [title]:
/// [sanitizeFilename], control characters as spaces, no leading dots (no
/// hidden files) and no trailing dots or spaces (SD cards refuse them), cut to
/// [audioNameMaxBytes] on a character boundary. "Recording" when nothing is
/// left.
String audioFileBaseName(String title) {
  var s = sanitizeFilename(title.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' '));
  s = _tidy(s);
  if (utf8.encode(s).length > audioNameMaxBytes) {
    final out = StringBuffer();
    var bytes = 0;
    for (final rune in s.runes) {
      final n = utf8.encode(String.fromCharCode(rune)).length;
      if (bytes + n > audioNameMaxBytes) break;
      out.writeCharCode(rune);
      bytes += n;
    }
    s = _tidy(out.toString());
  }
  return s.isEmpty ? 'Recording' : s;
}

String _tidy(String s) => s.replaceFirst(RegExp(r'^[.\s]+'), '').replaceFirst(RegExp(r'[.\s]+$'), '');

/// The first free path for [title] in [dir]: "Title.ext", "Title (1).ext"…
/// [self] (the file being renamed) never counts as taken, so a name it
/// already has (in any letter case) comes back as is. [taken]: paths in lower
/// case that are never chosen, file or not.
Future<String> freeAudioPath(String dir, String title, String ext,
    {String? self, Set<String> taken = const {}}) async {
  final base = audioFileBaseName(title);
  for (var n = 0;; n++) {
    final path = p.join(dir, n == 0 ? '$base$ext' : '$base ($n)$ext');
    if (self != null && path == self) return path;
    if (taken.contains(path.toLowerCase())) continue;
    if (await FileSystemEntity.type(path, followLinks: false) == FileSystemEntityType.notFound) return path;
    // Case-insensitive storage (/storage/emulated) finds the file itself under
    // another letter case; case-sensitive storage may hold a different file.
    if (self != null && path.toLowerCase() == self.toLowerCase() && await FileSystemEntity.identical(path, self)) {
      return path;
    }
  }
}

/// Renames the file at [path] so it matches [title]. Returns the new path, or
/// null when the file stays as it is (its name already matches, it is
/// missing, or the rename failed: one debug line, never an error).
Future<String?> matchAudioFileToTitle(String path, String title) async {
  try {
    if (!await File(path).exists()) {
      _log('audio file missing, name kept');
      return null;
    }
    final target = await freeAudioPath(p.dirname(path), title, p.extension(path), self: path);
    if (target == path) return null;
    await _move(path, target);
    return target;
  } catch (e) {
    _log('audio file not renamed (${e.runtimeType}), name kept');
    return null;
  }
}

/// [File.rename], with a case-only change ("a.m4a" → "A.m4a") going through a
/// temporary name: case-insensitive storage can't do it in one step.
Future<void> _move(String from, String to) async {
  if (from.toLowerCase() != to.toLowerCase()) {
    await File(from).rename(to);
    return;
  }
  final tmp = p.join(p.dirname(from), '${p.basenameWithoutExtension(from)} holo-rename-${DateTime.now().microsecondsSinceEpoch}${p.extension(from)}');
  await File(from).rename(tmp);
  try {
    await File(tmp).rename(to);
  } catch (_) {
    await File(tmp).rename(from);
    rethrow;
  }
}

/// Importing or transcribing (queued counts): the job holds the file's path.
bool audioFileBusy(Recording r) => r.jobStatus == JobStatus.importing || r.jobStatus == JobStatus.transcribing;

/// Renames recording [id] to [title], and its audio file to match when it
/// can (see the top of this file). The title and the new path are written
/// together; if that write fails the file gets its old name back.
Future<void> renameRecording(AppDatabase db, String id, String title) async {
  final r = await db.getRecording(id);
  if (r == null) return;
  final newPath = audioFileBusy(r) ? null : await matchAudioFileToTitle(r.audioFilePath, title);
  try {
    await db.updateRecording(RecordingsCompanion(
      id: Value(id),
      title: Value(title),
      audioFilePath: newPath == null ? const Value.absent() : Value(newPath),
    ));
  } catch (_) {
    if (newPath != null) await _undoMove(newPath, r.audioFilePath);
    rethrow;
  }
}

/// After an import or transcription ends: the file catches up with a title
/// changed while the job held it. Silent; never throws.
Future<void> syncAudioFileName(AppDatabase db, String id) async {
  try {
    final r = await db.getRecording(id);
    if (r == null || audioFileBusy(r)) return;
    final newPath = await matchAudioFileToTitle(r.audioFilePath, r.title);
    if (newPath == null) return;
    try {
      await db.updateRecording(RecordingsCompanion(id: Value(id), audioFilePath: Value(newPath)));
    } catch (_) {
      await _undoMove(newPath, r.audioFilePath);
    }
  } catch (e) {
    _log('audio file catch-up skipped (${e.runtimeType})');
  }
}

Future<void> _undoMove(String from, String to) async {
  try {
    await _move(from, to);
  } catch (e) {
    _log('audio file rename not undone (${e.runtimeType})');
  }
}

// Titles stay out of the log (they can be private).
void _log(String message) {
  if (kDebugMode) debugPrint('[Rename] $message');
}
