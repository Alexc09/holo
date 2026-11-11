import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Normal, dismissable notifications for finished background jobs
/// ("Transcript ready", "No speech found", "Couldn't transcribe … · Tap to
/// retry"). Posted natively by MainActivity on the `holo_jobs` channel; a tap
/// opens the recording (OPEN_RECORDING intent, the same path as the widget).
///
/// Only posted while holo is not on screen (in the app the row and toasts
/// already say it), and the native side drops them when notifications are
/// turned off for holo.
class JobNotifications {
  JobNotifications._();

  static const _channel = MethodChannel('holo/hotkey');

  /// Replaced in tests.
  @visibleForTesting
  static Future<void> Function(Map<String, Object?> args) post =
      (args) => _channel.invokeMethod<void>('postJobNotification', args);

  /// Replaced in tests.
  @visibleForTesting
  static bool Function() appVisible =
      () => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  /// holo is on screen (resumed): in-app toasts instead of notifications.
  static bool get onScreen => appVisible();

  /// [note]: what didn't follow on its own, e.g. "Summary skipped: no
  /// Anthropic key yet" (QA A3), after the title.
  static Future<void> transcriptReady(String recordingId, String title, {String? note}) =>
      _send('transcript:$recordingId', recordingId, 'Transcript ready', note == null ? title : '$title · $note');

  /// The transcript came back without a word (silent or too quiet), as the
  /// page's own empty state says it.
  static Future<void> transcriptNoSpeech(String recordingId, String title) =>
      _send('transcript:$recordingId', recordingId, 'No speech found', title);

  static Future<void> transcriptFailed(String recordingId, String title) =>
      _send('transcript:$recordingId', recordingId, 'Couldn’t transcribe ${quote(title)}', 'Tap to retry');

  static Future<void> summaryReady(String recordingId, String title) =>
      _send('summary:$recordingId', recordingId, 'Summary ready', title);

  static Future<void> summaryFailed(String recordingId, String title) =>
      _send('summary:$recordingId', recordingId, 'Couldn’t summarize ${quote(title)}', 'Tap to retry');

  /// “title”, cut to 40 characters.
  static String quote(String title) {
    final t = title.trim().isEmpty ? 'Untitled' : title.trim();
    return '“${t.length > 40 ? '${t.substring(0, 39)}…' : t}”';
  }

  static Future<void> _send(String key, String recordingId, String title, String text) async {
    try {
      if (appVisible()) return;
      await post({
        // Same id for the same recording and kind: "ready" replaces "failed".
        'id': key.hashCode & 0x7fffffff,
        'title': title,
        'text': text,
        'recordingId': recordingId,
      });
    } catch (e) {
      if (kDebugMode) debugPrint('[JobNotifications] $e');
    }
  }
}
