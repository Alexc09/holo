import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/audio/audio_tools.dart';
import '../../../core/config/app_text.dart';
import '../../../core/config/app_tuning.dart';
import '../../../core/local_ai/local_model_store.dart' show formatModelSize;
import '../../../core/services/device_storage.dart';
import '../../../core/services/unfinished_audio.dart';
import '../../home/services/recording_rename.dart';

// A recording is saved in pieces: the first goes where the recording belongs
// (as it always did), each later one into a private folder of its own, a new
// file every `recording.pieceMinutes` (assets/config/app.json). At Stop the
// pieces are joined into one m4a without re-encoding. A recording cut off
// when holo is closed keeps every finished piece (RecordingJournal joins
// them at the next start); only the piece being written is lost.

/// Whether this phone records in pieces: Android always, the iPhone only
/// with app.json `recording.piecesOnIphone`. Tests swap it.
bool Function() recordsInPieces = () => Platform.isAndroid || appTuning.recordingPiecesOnIphone;

/// The folder that holds every recording's later pieces (app support, never
/// a shared folder: Android lets apps put only audio files there, and music
/// apps would list the pieces). Tests swap it.
Future<String> Function() recordingPiecesRoot =
    () async => p.join((await getApplicationSupportDirectory()).path, 'recording_pieces');

/// Free bytes where recordings are saved (null: unknown). Tests swap it.
Future<int?> Function() recordingFreeBytes = () async => (await DeviceStorage.query())?.freeBytes;

/// The line under a "couldn't put it together" title: the audio is kept;
/// [freeUpBytes] (the phone lacked that much space for the join) says how
/// much to free.
String piecesKeptLine(int? freeUpBytes) =>
    freeUpBytes == null ? AppText.recordingPiecesKept : AppText.recordingPiecesNoSpace(formatModelSize(freeUpBytes));

/// A new, empty folder name for one recording's later pieces (made at the
/// first new piece, so a short recording leaves nothing behind).
Future<String> newPiecesDir(DateTime startedAt) async =>
    p.join(await recordingPiecesRoot(), '${startedAt.microsecondsSinceEpoch}');

/// The path of piece [number] (2 is the first one in the pieces folder).
String piecePath(String dir, int number) => p.join(dir, 'piece_${number.toString().padLeft(4, '0')}.m4a');

/// The pieces in [dir], in recording order (none when it is null or gone).
List<String> piecesIn(String? dir) {
  if (dir == null) return const [];
  try {
    final d = Directory(dir);
    if (!d.existsSync()) return const [];
    return [
      for (final f in d.listSync().whereType<File>())
        if (p.basename(f.path).startsWith('piece_') && f.path.endsWith('.m4a')) f.path,
    ]..sort();
  } catch (_) {
    return const [];
  }
}

/// A piece that can go into a join: there, not empty, and finished (its
/// index written). The piece being written when holo was closed is not.
bool pieceIsComplete(String path) {
  try {
    final f = File(path);
    return f.existsSync() && f.lengthSync() > 0 && !audioNeverFinished(path);
  } catch (_) {
    return false;
  }
}

/// Deletes [dir] and everything in it; never throws.
Future<void> deletePiecesDir(String? dir) async {
  if (dir == null) return;
  try {
    final d = Directory(dir);
    if (await d.exists()) await d.delete(recursive: true);
  } catch (e) {
    if (kDebugMode) debugPrint('[RecordingPieces] $dir not deleted: $e');
  }
}

Future<void> _deleteFile(String path) async {
  try {
    final f = File(path);
    if (await f.exists()) await f.delete();
  } catch (e) {
    if (kDebugMode) debugPrint('[RecordingPieces] $path not deleted: $e');
  }
}

/// The FFmpeg join: the concat demuxer with `-c copy` (no re-encoding, so it
/// takes a moment even for hours of audio), [list] naming the pieces.
@visibleForTesting
List<String> joinArgs(String list, String output) =>
    ['-y', '-f', 'concat', '-safe', '0', '-i', list, '-c', 'copy', output];

/// The concat demuxer's list: one `file '…'` line per piece.
String _concatList(List<String> pieces) => [for (final f in pieces) "file '${f.replaceAll("'", r"'\''")}'"].join('\n');

/// A join's audio may come out this much shorter per piece than the pieces
/// together (AAC's start-up frames); anything shorter lost audio.
const _joinSlackMsPerPiece = 300;

/// What [joinRecordingPieces] did. [path] null: not joined, every piece
/// kept; then [freeUpBytes] is set when the phone lacked that much space.
typedef PiecesJoin = ({String? path, int durationMs, int? freeUpBytes});

PiecesJoin _notJoined({int? freeUpBytes}) => (path: null, durationMs: 0, freeUpBytes: freeUpBytes);

/// Joins [pieces] into one new m4a in [outputDir] named for [title]
/// ("Title (1).m4a" while the first piece still holds "Title.m4a").
/// [outputDir] is never [piecesDir] or inside it (that folder is deleted).
/// [beforeJoin] hears the output path before FFmpeg writes it, so a note can
/// say which file to throw away if holo is closed mid-join.
///
/// Success: returns the new file and its length; [pieces] and [piecesDir]
/// are deleted, then [afterJoin] re-notes the recording under the new file.
/// Failure (too little free space for the new file, FFmpeg failed, or the
/// file it wrote can't be read or is shorter than the pieces together):
/// deletes only its own output and keeps every piece.
Future<PiecesJoin> joinRecordingPieces({
  required List<String> pieces,
  required String piecesDir,
  required String outputDir,
  required String title,
  Future<void> Function(String output)? beforeJoin,
  Future<void> Function(String output)? afterJoin,
}) async {
  String? output;
  var joined = false;
  var durationMs = 0;
  if (p.equals(outputDir, piecesDir) || p.isWithin(piecesDir, outputDir)) {
    if (kDebugMode) debugPrint('[RecordingPieces] join output $outputDir is inside $piecesDir');
    return _notJoined();
  }
  try {
    // The new file is about as big as the pieces, which stay until it is
    // written: too little space fails the join, so say how much to free.
    var needed = 0;
    for (final piece in pieces) {
      needed += await File(piece).length();
    }
    final free = await recordingFreeBytes();
    if (free != null && free < needed) return _notJoined(freeUpBytes: needed - free);
    output = await freeAudioPath(outputDir, title, '.m4a');
    await beforeJoin?.call(output);
    await Directory(piecesDir).create(recursive: true);
    final list = p.join(piecesDir, 'join.txt');
    await File(list).writeAsString(_concatList(pieces));
    final ok = await AudioTools.instance.ffmpegArgs(joinArgs(list, output));
    durationMs = ok && pieceIsComplete(output)
        ? await AudioTools.instance.durationMs(output, timeout: const Duration(seconds: 10)) ?? 0
        : 0;
    // Every piece's audio must be in the new file before any piece goes.
    final piecesMs = durationMs > 0 ? await _totalMs(pieces) : null;
    final shortBy = piecesMs == null ? null : piecesMs - durationMs;
    if (shortBy == null || shortBy > _joinSlackMsPerPiece * pieces.length) {
      if (kDebugMode) {
        debugPrint('[RecordingPieces] join of ${pieces.length} pieces failed '
            '(ffmpeg ok: $ok, ${durationMs}ms of ${piecesMs}ms)');
      }
      await _deleteFile(output);
      await _deleteFile(list);
      return _notJoined();
    }
    joined = true;
    // Pieces first, the new note after: a note that still names the join
    // output ([beforeJoin]) makes the next start keep that finished file.
    for (final piece in pieces) {
      await _deleteFile(piece);
    }
    await deletePiecesDir(piecesDir);
    await afterJoin?.call(output);
    return (path: output, durationMs: durationMs, freeUpBytes: null);
  } catch (e) {
    if (kDebugMode) debugPrint('[RecordingPieces] join failed: $e');
    // Once joined, the output is the only copy: kept whatever failed after.
    if (joined) return (path: output, durationMs: durationMs, freeUpBytes: null);
    if (output != null) await _deleteFile(output);
    return _notJoined();
  }
}

/// The pieces' lengths together; null when one can't be read (then the
/// join can't be checked, so it isn't trusted).
Future<int?> _totalMs(List<String> pieces) async {
  var total = 0;
  for (final piece in pieces) {
    final ms = await AudioTools.instance.durationMs(piece, timeout: const Duration(seconds: 10));
    if (ms == null || ms <= 0) return null;
    total += ms;
  }
  return total;
}
