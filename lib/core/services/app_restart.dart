import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// "Restart holo" after a restore: on Android, MainActivity `restartApp` ends
/// holo's process and opens holo again on Home with the restored data. On other
/// platforms, while recording, or when that fails, holo just closes
/// (SystemNavigator.pop) and the user opens it again. Never throws.
class AppRestart {
  AppRestart._();

  static const _channel = MethodChannel('holo/hotkey');

  static Future<void> restart() async {
    var restarting = false;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        restarting = await _channel.invokeMethod<bool>('restartApp') == true;
      } catch (e) {
        if (kDebugMode) debugPrint('[AppRestart] $e');
      }
    }
    if (!restarting) await SystemNavigator.pop();
  }
}
