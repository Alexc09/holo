import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Free / total bytes on the partition that holds the app's files.
@immutable
class StorageSpace {
  final int freeBytes;
  final int totalBytes;

  const StorageSpace({required this.freeBytes, required this.totalBytes});

  /// Below the low-storage threshold: show the "Storage almost full" banner.
  bool get isLow => DeviceStorage.isLow(freeBytes);

  /// 0..1 share of the partition in use.
  double get usedFraction =>
      totalBytes <= 0 ? 0 : ((totalBytes - freeBytes) / totalBytes).clamp(0.0, 1.0);
}

/// Device free-space query. Android only for now (a `StatFs` call in
/// `MainActivity.kt`, no permission needed); other platforms return null
/// until they get their own implementation.
class DeviceStorage {
  DeviceStorage._();

  // Same channel MainActivity already serves (wire name stays "vesper").
  static const _channel = MethodChannel('vesper/hotkey');

  /// 2 GB, decimal like Android's own storage screen.
  static const lowStorageThresholdBytes = 2 * 1000 * 1000 * 1000;

  static bool isLow(int freeBytes) => freeBytes <= lowStorageThresholdBytes;

  /// Null when the platform can't tell (not Android, or the call failed).
  static Future<StorageSpace?> query() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('getFreeSpace');
      final free = (result?['free'] as num?)?.toInt();
      final total = (result?['total'] as num?)?.toInt();
      if (free == null || total == null) return null;
      return StorageSpace(freeBytes: free, totalBytes: total);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

/// Free space right now. Re-query with `ref.invalidate(deviceStorageProvider)`
/// on app resume and after a recording is saved.
final deviceStorageProvider =
    FutureProvider<StorageSpace?>((ref) => DeviceStorage.query());

/// True when free space is at or under 2 GB. False while unknown.
final lowStorageProvider = Provider<bool>(
  (ref) => ref.watch(deviceStorageProvider).valueOrNull?.isLow ?? false,
);
