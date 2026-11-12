import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The phone's Android API level (MainActivity `sdkInt`), read once.
/// Null when it can't be read (tests, desktop): callers then keep the
/// Android 13+ behaviour.
class AndroidSdk {
  AndroidSdk._();

  static const _channel = MethodChannel('holo/hotkey');
  static int? _cached;

  /// Replaced in tests.
  @visibleForTesting
  static Future<int?> Function() read = () async {
    try {
      return await _channel.invokeMethod<int>('sdkInt');
    } catch (e) {
      if (kDebugMode) debugPrint('[AndroidSdk] $e');
      return null;
    }
  };

  static Future<int?> version() async => _cached ??= await read();

  @visibleForTesting
  static void reset() => _cached = null;
}
