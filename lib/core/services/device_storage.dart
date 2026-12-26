import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_tuning.dart';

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

/// Device free-space query: a `StatFs` call in `MainActivity.kt` on Android,
/// `volumeAvailableCapacityForImportantUsage` in `AppDelegate.swift` on
/// iPhone (no permission needed); other platforms return null.
class DeviceStorage {
  DeviceStorage._();

  // Same channel MainActivity (and the iPhone's HoloChannel) already serves.
  static const _channel = MethodChannel('holo/hotkey');

  /// 2 GB (app.json `storage`), decimal like Android's own storage screen.
  static int get lowStorageThresholdBytes => appTuning.lowStorageBytes;

  static bool isLow(int freeBytes) => freeBytes <= lowStorageThresholdBytes;

  /// Null when the platform can't tell (not Android or iPhone, or the call
  /// failed).
  static Future<StorageSpace?> query() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return null;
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

/// Whether [error] is a write that failed because the phone is full (ENOSPC)
/// or the app's share of it is (EDQUOT).
bool isNoSpaceError(Object error) =>
    error is FileSystemException && const {28, 122}.contains(error.osError?.errorCode);

/// Free space right now. Re-query with `ref.invalidate(deviceStorageProvider)`
/// on app resume (Home) and after a recording is saved, imported or deleted.
final deviceStorageProvider =
    FutureProvider<StorageSpace?>((ref) => DeviceStorage.query());

/// True when free space is at or under 2 GB. False while unknown.
final lowStorageProvider = Provider<bool>(
  (ref) => ref.watch(deviceStorageProvider).valueOrNull?.isLow ?? false,
);
