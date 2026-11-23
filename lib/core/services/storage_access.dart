import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import 'android_sdk.dart';

/// Whether holo may write to a shared folder the user picked.
enum StorageAccessResult { granted, denied, permanentlyDenied }

/// Android 10 and older (API ≤ 29) only let holo write into a folder picked
/// in Download & co. (the recordings folder, backup "Save to phone") with
/// READ/WRITE_EXTERNAL_STORAGE, granted at runtime (Android 10 also needs
/// requestLegacyExternalStorage, set in the manifest). Android 11+ never
/// asks: the manifest declares them only up to Android 10 (maxSdkVersion 29).
class StorageAccess {
  StorageAccess._();

  /// Replaced in tests.
  @visibleForTesting
  static Future<int?> Function() sdkInt = AndroidSdk.version;

  /// Replaced in tests. READ + WRITE_EXTERNAL_STORAGE (permission_handler's
  /// storage group); granted at once when already allowed.
  @visibleForTesting
  static Future<PermissionStatus> Function() request = () => Permission.storage.request();

  /// Replaced in tests. The status without asking.
  @visibleForTesting
  static Future<PermissionStatus> Function() status = () => Permission.storage.status;

  /// Where storage access stands now, without asking (granted on Android 11+).
  static Future<StorageAccessResult> current() async {
    if (!await applies()) return StorageAccessResult.granted;
    final s = await status();
    if (s.isGranted || s.isLimited) return StorageAccessResult.granted;
    return s.isPermanentlyDenied || s.isRestricted ? StorageAccessResult.permanentlyDenied : StorageAccessResult.denied;
  }

  /// Whether this phone needs the permission at all (Android 10 and older).
  static Future<bool> applies() async {
    final sdk = await sdkInt();
    return sdk != null && sdk <= 29;
  }

  /// Asks Android for storage access on API ≤ 29; granted right away on
  /// newer Android (or when the API level is unknown).
  static Future<StorageAccessResult> ensure() async {
    if (!await applies()) return StorageAccessResult.granted;
    final status = await request();
    if (status.isGranted || status.isLimited) return StorageAccessResult.granted;
    return status.isPermanentlyDenied || status.isRestricted
        ? StorageAccessResult.permanentlyDenied
        : StorageAccessResult.denied;
  }
}

/// The toast when storage access is refused (recordings folder, Save to phone).
const storageDeniedTitle = 'Storage permission is needed to save in that folder';
const storageBlockedSub = 'Android won’t ask again. Turn on Storage for holo in Android settings.';
