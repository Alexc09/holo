import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/pref_keys.dart';
import '../widgets/glass_toasts.dart';
import 'job_notifications.dart';

/// The one-time hint when a transcription starts while notifications are off
/// (QA B5): "Transcribing · Turn on notifications to know when it's ready"
/// with [Allow]. Shown once ever (pref [PrefKeys.notificationHintShown]),
/// only while holo is on screen (a tap, not the widget or a background
/// hand-over), and never while notifications are allowed.
class NotificationHint {
  NotificationHint._();

  static const _channel = MethodChannel('holo/hotkey');

  /// Replaced in tests.
  @visibleForTesting
  static Future<PermissionStatus> Function() status = () => Permission.notification.status;

  /// Replaced in tests.
  @visibleForTesting
  static Future<PermissionStatus> Function() request = () => Permission.notification.request();

  /// Replaced in tests. holo's notification settings page (Android 8+), else
  /// the app's settings page.
  @visibleForTesting
  static Future<void> Function() openSettings = () async {
    try {
      if (await _channel.invokeMethod<bool>('openNotificationSettings') == true) return;
    } catch (e) {
      if (kDebugMode) debugPrint('[NotificationHint] $e');
    }
    await openAppSettings();
  };

  static Future<void> maybeShow(GlassToasts toasts) async {
    try {
      if (!JobNotifications.onScreen) return;
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(PrefKeys.notificationHintShown) ?? false) return;
      if ((await status()).isGranted) return;
      await prefs.setBool(PrefKeys.notificationHintShown, true);
      toasts.show(
        'Transcribing',
        kind: ToastKind.info,
        sub: 'Turn on notifications to know when it’s ready',
        action: ToastAction('Allow', () => unawaited(allow())),
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[NotificationHint] not shown: $e');
    }
  }

  /// Allow: Android's prompt while it still shows one, else the settings
  /// page (after "Don't allow" twice Android never asks again).
  static Future<void> allow() async {
    try {
      if ((await status()).isPermanentlyDenied) {
        await openSettings();
      } else {
        await request();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[NotificationHint] allow: $e');
    }
  }
}
