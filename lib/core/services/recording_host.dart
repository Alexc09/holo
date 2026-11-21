import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Tells MainActivity whether a recording is running. While one is, the
/// activity never finishes (Back at the root moves holo to the background,
/// like Home) and, if Android destroys it (swiped from Recents), its Flutter
/// engine keeps running with the recorder in it; the next MainActivity
/// attaches to that engine. Without this, ending the activity ended the Dart
/// isolate and the recording with it (QA: Back twice while recording).
/// Phone model downloads hold it the same way ([hold]).
class RecordingHost {
  RecordingHost._();

  static const _channel = MethodChannel('holo/hotkey');

  /// Replaced in tests.
  @visibleForTesting
  static Future<void> Function(bool active) send = (active) => _channel.invokeMethod('setRecordingActive', active);

  /// Replaced in tests.
  @visibleForTesting
  static Future<void> Function() toBackground = () => _channel.invokeMethod('moveToBackground');

  // Process-wide like the native flag they feed: MainActivity is told
  // "active" while a recording or any hold is on, so the two can't be kept
  // apart (a recording ending must not drop a download's hold).
  static bool _isRecording = false;
  static final _holds = <String>{};

  static Future<void> setActive(bool active) {
    _isRecording = active;
    return _send();
  }

  /// Other work that must outlive the activity the same way while it holds
  /// the foreground service (phone model downloads, 1.1.8); [reason] names
  /// it. A swipe from Recents then doesn't stop it.
  static Future<void> hold(String reason, bool on) {
    final changed = on ? _holds.add(reason) : _holds.remove(reason);
    return changed ? _send() : Future.value();
  }

  static Future<void> _send() async {
    try {
      await send(_isRecording || _holds.isNotEmpty);
    } catch (e) {
      if (kDebugMode) debugPrint('[RecordingHost] $e');
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _isRecording = false;
    _holds.clear();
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
