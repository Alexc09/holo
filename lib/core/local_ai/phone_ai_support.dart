// Whether this phone can run holo's phone AI at all (user decision
// 2026-11-21, V2_PORT_PLAN §2d): an arm64 app process (the on-phone native
// libraries ship for arm64 only; the other ABIs' copies are excluded in
// android/app/build.gradle.kts) on Android 8 (API 26) or later (LiteRT-LM's
// native library is built for API 26; holo itself still runs from API 24).
// Where this is false, holo offers no phone model, no Local inference page
// and no download: it works exactly as a cloud-only app.

import 'dart:ffi' show Abi;
import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_tuning.dart';
import '../services/android_sdk.dart';

class PhoneAiSupport {
  const PhoneAiSupport({
    this.isAndroid = _isAndroid,
    this.abi = Abi.current,
    this.androidSdk = AndroidSdk.version,
  });

  /// The one holo asks. Tests swap it (or override [phoneAiSupportProvider]).
  static PhoneAiSupport instance = const PhoneAiSupport();

  final bool Function() isAndroid;

  /// The running process's ABI: an arm64 phone running a 32-bit build
  /// can't load the arm64 libraries either.
  final Abi Function() abi;

  /// The Android API level, or null when it can't be read.
  final Future<int?> Function() androidSdk;

  /// True on an arm64 Android phone at `phoneAi.minAndroidApi` (app.json)
  /// or later.
  Future<bool> isAvailable() async {
    if (!isAndroid() || abi() != Abi.androidArm64) return false;
    final sdk = await androidSdk();
    return sdk != null && sdk >= appTuning.phoneAi.minAndroidApi;
  }
}

bool _isAndroid() => Platform.isAndroid;

/// [PhoneAiSupport.isAvailable] for widgets; read once per app run.
final phoneAiSupportProvider = FutureProvider<bool>((ref) => PhoneAiSupport.instance.isAvailable());
