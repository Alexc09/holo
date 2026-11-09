import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../theme/holo_tokens.dart';

/// Tells Android which app theme is active so the next cold-start splash uses
/// that theme's background and mark (`setSplashScreenTheme`, Android 13+;
/// older versions keep the light/night splash and the native side ignores it).
/// Called once at startup and on every theme change. Never throws.
class SplashTheme {
  SplashTheme._();

  static const _channel = MethodChannel('vesper/hotkey');

  /// Replaced in tests.
  @visibleForTesting
  static Future<void> Function(String themeId) send =
      (themeId) => _channel.invokeMethod<bool>('setSplashTheme', themeId);

  static Future<void> apply(HoloThemeId id) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await send(id.name);
    } on MissingPluginException {
      // No native handler (widget tests): nothing to do.
    } catch (e) {
      // A platform error: the splash just keeps its last theme.
      if (kDebugMode) debugPrint('SplashTheme: $e');
    }
  }
}
