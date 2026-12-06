// Phone AI jobs that keep no "running" row in the database (a tag run, a
// phone summary) note their recording in SharedPreferences while they work
// and remove it when they end, however they end (finished, Stop, failure).
// A process kill skips the removal, so the notes an earlier run of the app
// left are the jobs it was closed in: interruptedJobsRecoveryProvider tells
// the user on each recording, the way it does for transcriptions. Each note
// carries the run that wrote it, so a job of this run is never taken for one.
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';

enum PhoneJobKind {
  tags(PrefKeys.phoneTagRunsRunning),
  summary(PrefKeys.phoneSummariesRunning);

  const PhoneJobKind(this.prefKey);
  final String prefKey;
}

/// This run of the app (each list entry is "`run` `recording id`").
String _run = DateTime.now().microsecondsSinceEpoch.toString();

/// The recordings a [kind] job was working on when an earlier run of the
/// app ended, forgotten as they're read.
Future<Set<String>> takeInterruptedPhoneJobs(PhoneJobKind kind) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final all = prefs.getStringList(kind.prefKey) ?? const [];
    final mine = [for (final e in all) if (e.startsWith('$_run ')) e];
    if (mine.length != all.length) {
      mine.isEmpty ? await prefs.remove(kind.prefKey) : await prefs.setStringList(kind.prefKey, mine);
    }
    return {
      for (final e in all)
        if (!e.startsWith('$_run ') && e.contains(' ')) e.substring(e.indexOf(' ') + 1),
    };
  } catch (e) {
    // Unreadable: nothing to tell.
    if (kDebugMode) debugPrint('[PhoneJobs] leftovers not read: $e');
    return {};
  }
}

/// Notes ([running]) or forgets that a [kind] job works on [recordingId].
Future<void> markPhoneJob(PhoneJobKind kind, String recordingId, {required bool running}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    // Read and write with no await between, so two jobs can't lose a note.
    final entries = {...?prefs.getStringList(kind.prefKey)};
    final entry = '$_run $recordingId';
    if (!(running ? entries.add(entry) : entries.remove(entry))) return;
    entries.isEmpty ? await prefs.remove(kind.prefKey) : await prefs.setStringList(kind.prefKey, entries.toList());
  } catch (e) {
    // Only an app kill during the job would then go unmentioned.
    if (kDebugMode) debugPrint('[PhoneJobs] not marked: $e');
  }
}

/// A fresh app start (tests): notes written so far count as an earlier run's.
@visibleForTesting
void newAppRunForTest() => _run = '${int.parse(_run) + 1}';
