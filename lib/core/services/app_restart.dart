import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'recording_host.dart';

/// "Restart holo" after a restore: on Android, MainActivity `restartApp` ends
/// holo's process and opens holo again on Home with the restored data. On other
/// platforms, while recording, or when that fails, holo just closes
/// (SystemNavigator.pop) and the user opens it again. Never throws.
///
/// iPhone: an app can't open itself again and closing it is not allowed, so
/// holo reloads in place instead ([inPlaceReload], set by main.dart's
/// InPlaceReload): a fresh database connection and fresh app state on the
/// restored data, then Home. Refused (returns false) while recording, as the
/// Android restart is.
class AppRestart {
  AppRestart._();

  static const _channel = MethodChannel('holo/hotkey');

  /// Whether this platform reloads in place (iPhone). Tests run as macOS and
  /// replace it.
  static bool Function() reloadsInPlace = () => Platform.isIOS;

  /// Throws away the app's state and builds it again on the restored data
  /// (main.dart). Null until the app is running.
  static Future<void> Function()? inPlaceReload;

  /// False when holo can't reload now (iPhone, while recording); the caller
  /// says so. True otherwise: Android restarts or closes holo.
  static Future<bool> restart() async {
    if (reloadsInPlace()) {
      final reload = inPlaceReload;
      if (reload == null || RecordingHost.blocksRestart) return false;
      await reload();
      return true;
    }
    var restarting = false;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        restarting = await _channel.invokeMethod<bool>('restartApp') == true;
      } catch (e) {
        if (kDebugMode) debugPrint('[AppRestart] $e');
      }
    }
    if (!restarting) await SystemNavigator.pop();
    return true;
  }
}
