import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Tells MainActivity whether a recording is running. While one is, the
/// activity never finishes (Back at the root moves holo to the background,
/// like Home) and, if Android destroys it (swiped from Recents), its Flutter
/// engine keeps running with the recorder in it; the next MainActivity
/// attaches to that engine. Without this, ending the activity ended the Dart
/// isolate and the recording with it (QA: Back twice while recording).
class RecordingHost {
  RecordingHost._();

  static const _channel = MethodChannel('holo/hotkey');

  /// Replaced in tests.
  @visibleForTesting
  static Future<void> Function(bool active) send = (active) => _channel.invokeMethod('setRecordingActive', active);

  /// Replaced in tests.
  @visibleForTesting
  static Future<void> Function() toBackground = () => _channel.invokeMethod('moveToBackground');

  static Future<void> setActive(bool active) async {
    try {
      await send(active);
    } catch (e) {
      if (kDebugMode) debugPrint('[RecordingHost] $e');
    }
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
