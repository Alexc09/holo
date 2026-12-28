import 'dart:convert';

import 'package:intl/intl.dart';

import '../../../core/config/app_tuning.dart';
import '../../../core/services/device_storage.dart';

/// Pure text and decision helpers for the recorder sheet (unit-tested in
/// `test/s2_recorder_test.dart`).

/// Timer face: `mm:ss` under an hour, `h:mm:ss` from an hour on (v1 dropped
/// the hours).
String recorderClock(Duration d) {
  final total = d.isNegative ? 0 : d.inSeconds;
  final h = total ~/ 3600, m = (total % 3600) ~/ 60, s = total % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

/// What TalkBack reads for the timer: "Elapsed 1 hour 4 minutes 12 seconds".
String recorderSpokenClock(Duration d) {
  final total = d.isNegative ? 0 : d.inSeconds;
  final h = total ~/ 3600, m = (total % 3600) ~/ 60, s = total % 60;
  String unit(int v, String one) => '$v ${v == 1 ? one : '${one}s'}';
  return ['Elapsed', if (h > 0) unit(h, 'hour'), unit(m, 'minute'), unit(s, 'second')].join(' ');
}

/// Length in the discard dialog: "4:12", "0:05", "1:04:12".
String recorderShortDuration(Duration d) {
  final total = d.isNegative ? 0 : d.inSeconds;
  final h = total ~/ 3600, m = (total % 3600) ~/ 60, s = total % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

/// Discard dialog body.
String recorderDiscardMessage(Duration elapsed) =>
    'The ${recorderShortDuration(elapsed)} you just recorded will be deleted. This can’t be undone.';

/// Default title for a recording started in the app: "Recording Nov 7, 12:00 PM".
String recorderDefaultTitle(DateTime now) => 'Recording ${DateFormat('MMM d, h:mm a', 'en_US').format(now)}';

/// Title used when the field is cleared.
const String recorderUntitled = 'Untitled recording';

/// Free space below this blocks a new recording (128 kbps AAC is ~58 MB an
/// hour; 200 MB in app.json leaves room for a few hours and for the app).
int get recorderBlockBelowBytes => appTuning.blockRecordingBelowBytes;

/// D2's `DeviceStorage.lowStorageThresholdBytes` (≤ 2 GB = low): one value.
int get recorderLowStorageBytes => DeviceStorage.lowStorageThresholdBytes;

enum RecorderStorage { unknown, ok, low, blocked }

RecorderStorage recorderStorageVerdict(int? freeBytes) {
  if (freeBytes == null) return RecorderStorage.unknown;
  if (freeBytes < recorderBlockBelowBytes) return RecorderStorage.blocked;
  if (freeBytes <= recorderLowStorageBytes) return RecorderStorage.low;
  return RecorderStorage.ok;
}

/// "1.6 GB" / "120 MB" (decimal units, like Android's storage screen).
String formatFreeSpace(int bytes) {
  if (bytes >= 1000 * 1000 * 1000) {
    final gb = bytes / (1000 * 1000 * 1000);
    return '${gb >= 10 ? gb.toStringAsFixed(0) : gb.toStringAsFixed(1)} GB';
  }
  return '${(bytes / (1000 * 1000)).floor()} MB';
}

/// The line under the timer.
String recorderStatusText({required bool paused, bool isWaitingForSound = false, int? freeBytes}) {
  if (paused && isWaitingForSound) return 'Paused while the microphone is in use.';
  if (paused) return 'Paused. Tap Resume to keep recording.';
  if (recorderStorageVerdict(freeBytes) == RecorderStorage.low) {
    return 'Storage almost full · ${formatFreeSpace(freeBytes!)} left';
  }
  return 'Keeps recording with the screen off.';
}

/// Toast after Stop & save: "Saved to Work · transcribing".
String recorderSavedMessage(String folder, {required bool transcribing}) =>
    'Saved to $folder${transcribing ? ' · transcribing' : ''}';

/// Folders offered in the recorder: Default first, then the most recently
/// used, then the rest A→Z. Duplicates and blanks are dropped.
List<String> orderRecorderFolders({
  required Iterable<String> dbFolders,
  required Iterable<String> customFolders,
  Map<String, int> lastUsed = const {},
  String? current,
}) {
  final all =
      <String>{
        for (final f in [...dbFolders, ...customFolders, ?current])
          if (f.trim().isNotEmpty && f != 'Default') f,
      }.toList()..sort((a, b) {
        final ua = lastUsed[a], ub = lastUsed[b];
        if (ua != null || ub != null) {
          if (ua == null) return 1;
          if (ub == null) return -1;
          final c = ub.compareTo(ua);
          if (c != 0) return c;
        }
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
  return ['Default', ...all];
}

/// Parses the `folder_last_used` pref (`{folder: epochMs}`); bad data → empty.
Map<String, int> parseFolderLastUsed(String? json) {
  if (json == null || json.isEmpty) return {};
  try {
    final decoded = jsonDecode(json);
    if (decoded is! Map) return {};
    return {
      for (final e in decoded.entries)
        if (e.key is String && e.value is num) e.key as String: (e.value as num).toInt(),
    };
  } catch (_) {
    return {};
  }
}

/// The pref after recording into [folder] at [nowMs].
String bumpFolderLastUsed(String? json, String folder, int nowMs) {
  final map = parseFolderLastUsed(json)..[folder] = nowMs;
  return jsonEncode(map);
}
