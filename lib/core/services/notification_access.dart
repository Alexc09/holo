import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'android_sdk.dart';

/// What an "Allow notifications" tap did.
enum NotificationAsk { granted, denied, openedSettings }

/// The one "Allow notifications" used by the Transcribe hint, Settings ›
/// Models & defaults and onboarding. Android's prompt only exists from
/// Android 13 (API 33): before that, and once Android stops asking ("Don't
/// allow" twice), only holo's notification settings can turn them on, so
/// Allow opens those instead of a request that shows nothing.
class NotificationAccess {
  NotificationAccess._();

  static const _channel = MethodChannel('holo/hotkey');

  /// Replaced in tests.
  @visibleForTesting
  static Future<PermissionStatus> Function() status = () => Permission.notification.status;

  /// Replaced in tests.
  @visibleForTesting
  static Future<PermissionStatus> Function() request = () => Permission.notification.request();

  /// Replaced in tests.
  @visibleForTesting
  static Future<int?> Function() sdkInt = AndroidSdk.version;

  /// Replaced in tests. holo's notification settings page (Android 8+), else
  /// the app's settings page.
  @visibleForTesting
  static Future<void> Function() openSettings = () async {
    try {
      if (await _channel.invokeMethod<bool>('openNotificationSettings') == true) return;
    } catch (e) {
      if (kDebugMode) debugPrint('[NotificationAccess] $e');
    }
    await openAppSettings();
  };

  /// Whether a request would show Android's prompt for [current]. Unknown
  /// API level: assume Android 13+.
  static Future<bool> canPrompt(PermissionStatus current) async {
    if (current.isPermanentlyDenied || current.isRestricted) return false;
    final sdk = await sdkInt();
    return sdk == null || sdk >= 33;
  }

  /// Allow: Android's prompt while there is one, else holo's notification
  /// settings. [status] / [request] replace the plugin calls (onboarding's
  /// own seam).
  static Future<NotificationAsk> ask({
    Future<PermissionStatus> Function()? status,
    Future<PermissionStatus> Function()? request,
  }) async {
    final current = await (status ?? NotificationAccess.status)();
    if (current.isGranted) return NotificationAsk.granted;
    if (!await canPrompt(current)) {
      await openSettings();
      return NotificationAsk.openedSettings;
    }
    final after = await (request ?? NotificationAccess.request)();
    return after.isGranted ? NotificationAsk.granted : NotificationAsk.denied;
  }
}
