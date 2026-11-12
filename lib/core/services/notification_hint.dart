import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/pref_keys.dart';
import '../widgets/glass_toasts.dart';
import 'job_notifications.dart';
import 'notification_access.dart';

/// The one-time hint when a transcription starts while notifications are off
/// (QA B5): "Transcribing · Turn on notifications to know when it's ready"
/// with [Allow]. Shown once ever (pref [PrefKeys.notificationHintShown]),
/// only while holo is on screen (a tap, not the widget or a background
/// hand-over), and never while notifications are allowed.
class NotificationHint {
  NotificationHint._();

  /// Replaced in tests.
  @visibleForTesting
  static Future<PermissionStatus> Function() status = () => Permission.notification.status;

  /// Replaced in tests.
  @visibleForTesting
  static Future<PermissionStatus> Function() request = () => Permission.notification.request();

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

  /// Allow: Android's prompt while it still shows one, else holo's
  /// notification settings ([NotificationAccess.ask]: always before Android 13,
  /// and after "Don't allow" twice).
  static Future<void> allow() async {
    try {
      await NotificationAccess.ask(status: status, request: request);
    } catch (e) {
      if (kDebugMode) debugPrint('[NotificationHint] allow: $e');
    }
  }
}
