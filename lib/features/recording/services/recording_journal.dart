import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../../core/audio/audio_tools.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/app_container.dart';
import '../../../core/services/unfinished_audio.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/services/recording_rename.dart';
import 'headless_recording_controller.dart';
import 'recording_pieces.dart';

/// A recording the microphone is writing right now.
@immutable
class InProgressRecording {
  const InProgressRecording({
    required this.path,
    required this.title,
    required this.folder,
    required this.startedAt,
    this.piecesDir,
    this.joining,
  });

  /// The recording's file (its first piece while it records in pieces).
  final String path;
  final String title;
  final String folder;
  final DateTime startedAt;

  /// The folder of its later pieces (recording_pieces.dart); null: one file.
  final String? piecesDir;

  /// The file the pieces are being joined into at Stop: if holo is closed
  /// before the join is done, the next start throws a half-written one away.
  final String? joining;

  Map<String, Object> toJson() => {
        'path': path,
        'title': title,
        'folder': folder,
        'startedAt': startedAt.toIso8601String(),
        'piecesDir': ?piecesDir,
        'joining': ?joining,
      };

  InProgressRecording withFolder(String folder) => InProgressRecording(
        path: path,
        title: title,
        folder: folder,
        startedAt: startedAt,
        piecesDir: piecesDir,
        joining: joining,
      );

  /// With [piecesDir] and [joining] where they are now: on iPhone an update
  /// moves the app's folder. [path] stays, as it names the note.
  Future<InProgressRecording> withMovedPieces() async {
    final (dir, output) = (piecesDir, joining);
    return InProgressRecording(
      path: path,
      title: title,
      folder: folder,
      startedAt: startedAt,
      piecesDir: dir == null ? null : await resolveMovedAppPath(dir),
      joining: output == null ? null : await resolveMovedAppPath(output),
    );
  }

  static InProgressRecording? fromJson(String raw) {
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return InProgressRecording(
        path: m['path'] as String,
        title: m['title'] as String,
        folder: m['folder'] as String,
        startedAt: DateTime.parse(m['startedAt'] as String),
        piecesDir: m['piecesDir'] as String?,
        joining: m['joining'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// The safety net under every recording: holo notes each one in
/// [PrefKeys.recordingsInProgress] when the microphone starts and drops the
/// note once its row is saved or it is discarded. A note still there at the
/// next start means the process died mid-recording (a crash, or Android
/// killing holo despite its foreground service): [recoverInterruptedRecordings]
/// adds that audio to the library instead of leaving an orphan file. Only the
/// exact files holo started are ever added, never anything else in the
/// folder (which may be a shared one such as Music/).
class RecordingJournal {
  RecordingJournal._();

  static List<InProgressRecording> _read(SharedPreferences prefs) => [
        for (final raw in prefs.getStringList(PrefKeys.recordingsInProgress) ?? const <String>[])
          ?InProgressRecording.fromJson(raw),
      ];

  static Future<void> _write(SharedPreferences prefs, List<InProgressRecording> list) =>
      prefs.setStringList(PrefKeys.recordingsInProgress, [for (final r in list) jsonEncode(r.toJson())]);

  /// Never throws: a recording must not fail because its note couldn't be kept.
  static Future<void> add(InProgressRecording r) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await _write(prefs, [..._read(prefs).where((e) => e.path != r.path), r]);
    } catch (e) {
      if (kDebugMode) debugPrint('[RecordingJournal] add: $e');
    }
  }

  static Future<void> remove(String path) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _read(prefs);
      if (list.every((e) => e.path != path)) return;
      await _write(prefs, list.where((e) => e.path != path).toList());
    } catch (e) {
      if (kDebugMode) debugPrint('[RecordingJournal] remove: $e');
    }
  }

  /// The folder [from] was renamed to [to], or deleted ([to] is Default):
  /// every note in it follows, so a recording added back at the next start
  /// doesn't bring the old folder with it.
  static Future<void> moveFolder(String from, String to) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _read(prefs);
      if (list.every((e) => e.folder != from)) return;
      await _write(prefs, [for (final e in list) e.folder == from ? e.withFolder(to) : e]);
    } catch (e) {
      if (kDebugMode) debugPrint('[RecordingJournal] moveFolder: $e');
    }
  }

  @visibleForTesting
  static Future<List<InProgressRecording>> entries() async => _read(await SharedPreferences.getInstance());
}

/// The title a recovered recording gets.
String recoveredTitle(String title) => '$title (recovered)';

/// What the next start says about a recording it put back together from
/// its pieces: [keptMs] of it was saved; [lostEnd] when the piece being
/// written as holo closed couldn't be kept; [joinFailed] when the pieces
/// couldn't be joined (all kept, tried again at the next start).
@immutable
class RecoveredPieces {
  const RecoveredPieces({
    required this.title,
    this.id,
    this.keptMs = 0,
    this.lostEnd = false,
    this.joinFailed = false,
    this.freeUpBytes,
    this.alreadySaved = false,
  });

  /// The recording's own title (without "(recovered)").
  final String title;

  /// Its new row ([joinFailed]: none).
  final String? id;
  final int keptMs;
  final bool lostEnd;
  final bool joinFailed;

  /// With [joinFailed]: the phone lacked this much space for the join.
  final int? freeUpBytes;

  /// Its row was saved before holo was closed (only the note was left):
  /// nothing added, nothing to say.
  final bool alreadySaved;
}

/// Once per app start: every noted recording except the one recording now
/// ([activePath], read in the same step as the notes) is added to the
/// library as "<title> (recovered)", then its note is dropped. Skipped: a
/// file that is gone or empty, and one that already has a row (saved just
/// before the process died). A file cut off by the kill (no index at the
/// end, [audioNeverFinished]) is kept too, so the user knows it happened: it
/// shows as failed with [unfinishedAudioMessage], 0:00, and Play says it
/// can't open it.
///
/// A recording saved in pieces (recording_pieces.dart): its finished pieces
/// are joined into one file and the row is a normal one; [onPieces] hears
/// how much was kept. Pieces that can't be joined are all kept, with the
/// note, for the next start.
/// Returns how many were added.
Future<int> recoverInterruptedRecordings(
  AppDatabase db, {
  required String? Function() activePath,
  Future<int> Function(String path)? probeDurationMs,
  void Function(RecoveredPieces result)? onPieces,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final active = activePath();
  final notes = RecordingJournal._read(prefs).where((e) => e.path != active).toList();
  final probe = probeDurationMs ?? _probeDurationMs;
  var added = 0;
  for (final note in notes) {
    try {
      // iPhone: a note from before an update points into the app's old folder.
      final path = await resolveMovedAppPath(note.path);
      final r = await note.withMovedPieces();
      final pieces = piecesIn(r.piecesDir);
      if (r.joining != null || pieces.isNotEmpty) {
        final outcome = await _recoverPieces(db, r, path, pieces, probe);
        if (outcome != null) {
          if (outcome.alreadySaved) {
            await RecordingJournal.remove(r.path);
            continue;
          }
          if (outcome.id != null) added++;
          onPieces?.call(outcome);
          if (outcome.joinFailed) continue; // Kept, with its note, for the next start.
          await RecordingJournal.remove(r.path);
          continue;
        }
      }
      final file = File(path);
      final size = await file.exists() ? await file.length() : 0;
      if (size > 0 && await db.getRecordingByAudioPath(path) == null) {
        // Cut off before Android wrote its index: kept so the user knows it
        // happened, shown as failed with the reason, never uploaded.
        final unfinished = audioNeverFinished(path);
        final duration = unfinished ? 0 : await probe(path);
        await _insertRecovered(db, r, path, size: size, durationMs: duration, unfinished: unfinished);
        added++;
      }
      await RecordingJournal.remove(r.path);
    } catch (e) {
      // Kept for the next start.
      if (kDebugMode) debugPrint('[RecordingJournal] recover ${note.path}: $e');
    }
  }
  return added;
}

Future<String> _insertRecovered(
  AppDatabase db,
  InProgressRecording r,
  String path, {
  required int size,
  required int durationMs,
  bool unfinished = false,
}) async {
  final id = const Uuid().v4();
  await db.insertRecording(RecordingsCompanion(
    id: Value(id),
    title: Value(recoveredTitle(r.title)),
    folder: Value(r.folder),
    audioFilePath: Value(path),
    durationMs: Value(durationMs),
    fileSize: Value(size),
    isTranscribed: const Value(false),
    createdAt: Value(r.startedAt),
    jobStatus: Value(unfinished ? JobStatus.failed : JobStatus.idle),
    jobError: Value(unfinished ? unfinishedAudioMessage : null),
    jobErrorAt: Value(unfinished ? DateTime.now() : null),
  ));
  return id;
}

/// A recording noted with pieces ([path] is its first). Null: nothing in
/// the pieces can be kept, so [path] is treated like a one-file recording.
Future<RecoveredPieces?> _recoverPieces(
  AppDatabase db,
  InProgressRecording r,
  String path,
  List<String> pieces,
  Future<int> Function(String path) probe,
) async {
  final all = [path, ...pieces];
  final joining = r.joining;
  String? file;
  var durationMs = 0;
  var lostEnd = false;
  // A join that finished as holo closed: its file is the whole recording.
  if (joining != null && await File(joining).exists()) {
    if (pieceIsComplete(joining)) {
      file = joining;
      durationMs = await probe(joining);
    } else {
      await File(joining).delete();
    }
  }
  if (file == null) {
    final parts = all.where(pieceIsComplete).toList();
    if (parts.isEmpty) return null;
    lostEnd = parts.length < all.length;
    if (parts.length == 1 && parts.single == path) {
      file = path;
      durationMs = await probe(path);
    } else {
      final dir = r.piecesDir ?? p.dirname(pieces.first);
      final joined = await joinRecordingPieces(
        pieces: parts,
        piecesDir: dir,
        outputDir: p.dirname(path),
        title: r.title,
        // Closed again mid-join: the next start throws this file away.
        beforeJoin: (out) => RecordingJournal.add(InProgressRecording(
          path: r.path,
          title: r.title,
          folder: r.folder,
          startedAt: r.startedAt,
          piecesDir: r.piecesDir,
          joining: out,
        )),
      );
      final joinedPath = joined.path;
      if (joinedPath == null) {
        return RecoveredPieces(title: r.title, joinFailed: true, freeUpBytes: joined.freeUpBytes);
      }
      file = joinedPath;
      durationMs = joined.durationMs;
    }
  }
  // What's left: the piece cut off by the close (no index, can't be played
  // or joined), and every piece of a join that finished.
  for (final f in all) {
    if (f != file && await File(f).exists()) await File(f).delete();
  }
  await deletePiecesDir(r.piecesDir);
  // Closed after its row was saved but before the note went: one row only.
  if (await db.getRecordingByAudioPath(file) != null) return RecoveredPieces(title: r.title, alreadySaved: true);
  final named = await matchAudioFileToTitle(file, r.title) ?? file;
  final size = await File(named).length();
  final id = await _insertRecovered(db, r, named, size: size, durationMs: durationMs);
  return RecoveredPieces(title: r.title, id: id, keptMs: durationMs, lostEnd: lostEnd);
}

/// One try: a file cut off mid-write fails fast (0 = unknown length).
Future<int> _probeDurationMs(String path) async =>
    await AudioTools.instance.durationMs(path, timeout: const Duration(seconds: 3)) ?? 0;

/// Run once per app start (app.dart). Reads the recorder's state in the same
/// step as the notes, so a recording started at launch (the widget) is never
/// taken for a lost one.
/// Its result: what to say about each recording put back together from
/// pieces (app.dart shows one toast each).
final interruptedRecordingsRecoveryProvider = FutureProvider<List<RecoveredPieces>>((ref) async {
  final said = <RecoveredPieces>[];
  try {
    await recoverInterruptedRecordings(
      ref.read(databaseProvider),
      activePath: () {
        final s = ref.read(headlessRecordingProvider);
        return s.isActive ? s.recordingPath : null;
      },
      onPieces: said.add,
    );
  } catch (e) {
    if (kDebugMode) debugPrint('[RecordingJournal] recovery failed: $e');
  }
  return said;
});
