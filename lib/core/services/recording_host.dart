import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Tells MainActivity whether work that must outlive the activity is running
/// (keep-alive). While it is, the activity never finishes (Back at the root
/// moves holo to the background, like Home) and, if Android destroys it
/// (swiped from Recents), its Flutter engine keeps running with the work in
/// it; the next MainActivity attaches to that engine. Without this, ending
/// the activity ended the Dart isolate and the work with it (QA: Back twice
/// while recording; 1.1.8 QA Bugs 1 and 2: Back during a transcription or
/// its tagging).
///
/// Kept alive by: a recording ([setActive]) and any BackgroundWorkKeeper
/// job, queued or running ([setBackgroundJobs]).
class RecordingHost {
  RecordingHost._();

  static const _channel = MethodChannel('holo/hotkey');

  /// Replaced in tests. The real one also sends [blocksRestart], read at the
  /// same moment.
  @visibleForTesting
  static Future<void> Function(bool keepAlive) send = (keepAlive) =>
      _channel.invokeMethod('setKeepAlive', {'keepAlive': keepAlive, 'restartBlocked': blocksRestart});

  /// Replaced in tests.
  @visibleForTesting
  static Future<void> Function() toBackground = () => _channel.invokeMethod('moveToBackground');

  // Process-wide like the native flags they feed: MainActivity is told one
  // keep-alive for both, so they can't be kept apart (a recording ending
  // must not drop a running transcription's keep-alive).
  static bool _isRecording = false;
  static bool _hasBackgroundJobs = false;

  /// Whether MainActivity keeps the activity and engine alive.
  @visibleForTesting
  static bool get keepsAlive => blocksRestart || _hasBackgroundJobs;

  /// "Restart holo" (after a restore) would cut off a recording, so
  /// MainActivity refuses it and AppRestart falls back to closing holo. A
  /// background job doesn't block it: the restart is what loads the restored
  /// data, and a job it cuts off is treated like one cut off by the process
  /// dying (as before).
  @visibleForTesting
  static bool get blocksRestart => _isRecording;

  static Future<void> setActive(bool active) {
    _isRecording = active;
    return _send();
  }

  /// BackgroundWorkKeeper has at least one job ([hasJobs]): transcripts,
  /// summaries, tags and imports keep going after Back or a swipe from
  /// Recents, as Help promises ("keep going when you switch apps").
  static Future<void> setBackgroundJobs(bool hasJobs) {
    if (hasJobs == _hasBackgroundJobs) return Future.value();
    _hasBackgroundJobs = hasJobs;
    return _send();
  }

  static Future<void> _send() async {
    try {
      await send(keepsAlive);
    } catch (e) {
      if (kDebugMode) debugPrint('[RecordingHost] $e');
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _isRecording = false;
    _hasBackgroundJobs = false;
  }

  /// Back on Home while recording: holo goes to the background and keeps
  /// recording, the same as pressing Home.
  static Future<void> moveToBackground() async {
    try {
      await toBackground();
    } catch (e) {
      if (kDebugMode) debugPrint('[RecordingHost] $e');
    }
  }
}
