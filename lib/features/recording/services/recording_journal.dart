import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../../core/audio/audio_tools.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/app_container.dart';
import '../../../core/services/unfinished_audio.dart';
import '../../home/providers/recordings_provider.dart';
import 'headless_recording_controller.dart';

/// A recording the microphone is writing right now.
@immutable
class InProgressRecording {
  const InProgressRecording({required this.path, required this.title, required this.folder, required this.startedAt});

  final String path;
  final String title;
  final String folder;
  final DateTime startedAt;

  Map<String, Object> toJson() =>
      {'path': path, 'title': title, 'folder': folder, 'startedAt': startedAt.toIso8601String()};

  static InProgressRecording? fromJson(String raw) {
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return InProgressRecording(
        path: m['path'] as String,
        title: m['title'] as String,
        folder: m['folder'] as String,
        startedAt: DateTime.parse(m['startedAt'] as String),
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

  @visibleForTesting
  static Future<List<InProgressRecording>> entries() async => _read(await SharedPreferences.getInstance());
}

/// The title a recovered recording gets.
String recoveredTitle(String title) => '$title (recovered)';

/// Once per app start: every noted recording except the one recording now
/// ([activePath], read in the same step as the notes) is added to the
/// library as "<title> (recovered)", then its note is dropped. Skipped: a
/// file that is gone or empty, and one that already has a row (saved just
/// before the process died). A file cut off by the kill (no index at the
/// end, [audioNeverFinished]) is kept too, so the user knows it happened: it
/// shows as failed with [unfinishedAudioMessage], 0:00, and Play says it
/// can't open it.
/// Returns how many were added.
Future<int> recoverInterruptedRecordings(
  AppDatabase db, {
  required String? Function() activePath,
  Future<int> Function(String path)? probeDurationMs,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final active = activePath();
  final notes = RecordingJournal._read(prefs).where((e) => e.path != active).toList();
  var added = 0;
  for (final r in notes) {
    try {
      // iPhone: a note from before an update points into the app's old folder.
      final path = await resolveMovedAppPath(r.path);
      final file = File(path);
      final size = await file.exists() ? await file.length() : 0;
      if (size > 0 && await db.getRecordingByAudioPath(path) == null) {
        // Cut off before Android wrote its index: kept so the user knows it
        // happened, shown as failed with the reason, never uploaded.
        final unfinished = audioNeverFinished(path);
        final duration = unfinished ? 0 : await (probeDurationMs ?? _probeDurationMs)(path);
        await db.insertRecording(RecordingsCompanion(
          id: Value(const Uuid().v4()),
          title: Value(recoveredTitle(r.title)),
          folder: Value(r.folder),
          audioFilePath: Value(path),
          durationMs: Value(duration),
          fileSize: Value(size),
          isTranscribed: const Value(false),
          createdAt: Value(r.startedAt),
          jobStatus: Value(unfinished ? JobStatus.failed : JobStatus.idle),
          jobError: Value(unfinished ? unfinishedAudioMessage : null),
          jobErrorAt: Value(unfinished ? DateTime.now() : null),
        ));
        added++;
      }
      await RecordingJournal.remove(r.path);
    } catch (e) {
      // Kept for the next start.
      if (kDebugMode) debugPrint('[RecordingJournal] recover ${r.path}: $e');
    }
  }
  return added;
}

/// One try: a file cut off mid-write fails fast (0 = unknown length).
Future<int> _probeDurationMs(String path) async =>
    await AudioTools.instance.durationMs(path, timeout: const Duration(seconds: 3)) ?? 0;

/// Run once per app start (app.dart). Reads the recorder's state in the same
/// step as the notes, so a recording started at launch (the widget) is never
/// taken for a lost one.
final interruptedRecordingsRecoveryProvider = FutureProvider<int>((ref) async {
  try {
    return await recoverInterruptedRecordings(
      ref.read(databaseProvider),
      activePath: () {
        final s = ref.read(headlessRecordingProvider);
        return s.isActive ? s.recordingPath : null;
      },
    );
  } catch (e) {
    if (kDebugMode) debugPrint('[RecordingJournal] recovery failed: $e');
    return 0;
  }
});
