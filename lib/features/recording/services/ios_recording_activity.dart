import 'package:flutter/services.dart';

import '../../../core/config/app_text.dart';
import '../../../core/utils/duration_formatter.dart';

/// iPhone only: the recording Live Activity (lock screen and Dynamic
/// Island), the iPhone's version of Android's "Taking notes..." notification
/// (ios/Runner/RecordingActivity.swift). Its Pause/Resume, Stop and Delete
/// buttons, and a tap on it, come back through [onAction] with the same ids
/// as Android's notification buttons (recording_notification.dart).
class IosRecordingActivity {
  IosRecordingActivity._();

  static const channel = MethodChannel('holo/recording_activity');

  static void Function(String id)? _onAction;
  static bool _listening = false;

  /// Hands each button id to [handler] (null stops). The first call tells
  /// the iPhone side Dart is ready, so a tap that came earlier arrives now.
  static set onAction(void Function(String id)? handler) {
    _onAction = handler;
    if (_listening || handler == null) return;
    _listening = true;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'action' && call.arguments is String) {
        _onAction?.call(call.arguments as String);
      }
      return null;
    });
    // The labels let the Record widget start the activity itself
    // (RecordingActivity.widgetRecord) before Dart has started recording.
    channel.invokeMethod<void>('ready', startArgs()).ignore();
  }

  /// What a new activity shows: its labels and a zero timer.
  static Map<String, Object> startArgs() => {
        'title': AppText.recordingActivityTitle,
        'stopLabel': AppText.recordingActivityStop,
        'deleteLabel': AppText.recordingActivityDelete,
        ...content(Duration.zero, false),
      };

  /// What the activity shows for [elapsed] and [paused]; the wording is
  /// Android's notification wording, from app_en.arb.
  static Map<String, Object> content(Duration elapsed, bool paused) => {
        'elapsedMs': elapsed.inMilliseconds,
        'paused': paused,
        'pausedText': AppText.recordingActivityPaused(DurationFormat.clock(elapsed, padHours: true)),
        'toggleLabel': paused ? AppText.recordingActivityResume : AppText.recordingActivityPause,
      };

  /// True once iOS shows the activity; false when Live Activities are off
  /// for holo (or the call failed).
  static Future<bool> start() async {
    try {
      return await channel.invokeMethod<bool>('start', startArgs()) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> update(Duration elapsed, bool paused) async {
    try {
      await channel.invokeMethod<void>('update', content(elapsed, paused));
    } on PlatformException {
      // The timer keeps counting on its own; a missed pause shows next time.
    } on MissingPluginException {
      // No iPhone side (tests).
    }
  }

  static Future<void> end() async {
    try {
      await channel.invokeMethod<void>('end');
    } on PlatformException {
      // iOS ends it when holo's process ends.
    } on MissingPluginException {
      // No iPhone side (tests).
    }
  }
}
