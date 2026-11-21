import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

import '../../../core/audio/audio_tools.dart';
import '../../../core/database/app_database.dart';

/// v1: rows saved with a 0 duration get their length read from the audio
/// file, once per Home screen (the first list it shows).
class DurationRepair {
  DurationRepair(this.db, this.audio);

  final AppDatabase db;
  final AudioTools audio;
  bool _done = false;

  /// The rows to repair: no length saved, and not still being imported
  /// (an import saves its length when it finishes).
  static List<Recording> due(List<Recording> recordings) =>
      recordings.where((r) => r.durationMs <= 0 && r.jobStatus != JobStatus.importing).toList();

  /// The first call only (later calls do nothing and return false): each due
  /// row whose file exists gets the length the player reads within 5 s, when
  /// that is above 0. Unreadable files, timeouts and failed saves are left
  /// as they are. True when any row was saved (Home then reloads its list).
  Future<bool> runOnce(List<Recording> recordings) async {
    if (_done) return false;
    _done = true;
    var any = false;
    for (final r in due(recordings)) {
      if (!await File(r.audioFilePath).exists()) continue;
      try {
        final ms = await audio.durationMs(r.audioFilePath, timeout: const Duration(seconds: 5));
        if (ms != null && ms > 0) {
          await db.updateRecording(RecordingsCompanion(id: Value(r.id), durationMs: Value(ms)));
          any = true;
        }
      } catch (e) {
        // Left as it is (see above); logged so a failing save shows up.
        if (kDebugMode) debugPrint('[DurationRepair] length not saved: $e');
      }
    }
    return any;
  }
}
