// Whether this phone can run holo's phone AI at all (user decision
// 2026-11-21, V2_PORT_PLAN §2d): an arm64 app process (the on-phone native
// libraries ship for arm64 only; the other ABIs' copies are excluded in
// android/app/build.gradle.kts) on Android 8 (API 26) or later (LiteRT-LM's
// native library is built for API 26; holo itself still runs from API 24).
// On iPhone (2026-12-02): an arm64 iOS process (iOS 26+, the app's minimum;
// the simulator on Apple silicon is arm64 too); the text models also check
// the memory iOS still lets holo use before each job (ios/Runner/LocalLlm.swift).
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
    this.isIos = _isIos,
    this.abi = Abi.current,
    this.androidSdk = AndroidSdk.version,
  });

  /// The one holo asks. Tests swap it (or override [phoneAiSupportProvider]).
  static PhoneAiSupport instance = const PhoneAiSupport();

  final bool Function() isAndroid;
  final bool Function() isIos;

  /// The running process's ABI: an arm64 phone running a 32-bit build
  /// can't load the arm64 libraries either.
  final Abi Function() abi;

  /// The Android API level, or null when it can't be read.
  final Future<int?> Function() androidSdk;

  /// True on an arm64 Android phone at `phoneAi.minAndroidApi` (app.json)
  /// or later, and on an arm64 iPhone.
  Future<bool> isAvailable() async {
    if (isIos()) return abi() == Abi.iosArm64;
    if (!isAndroid() || abi() != Abi.androidArm64) return false;
    final sdk = await androidSdk();
    return sdk != null && sdk >= appTuning.phoneAi.minAndroidApi;
  }
}

/// iPhone (2026-12-02): phone AI runs on the CPU only (the GPU waits for a
/// real-iPhone test), and the screens say so. Tests set it; Android's
/// screens stay as they were while it is false.
bool Function() localAiOnIphone = () => Platform.isIOS;

bool _isAndroid() => Platform.isAndroid;
bool _isIos() => Platform.isIOS;

/// [PhoneAiSupport.isAvailable] for widgets; read once per app run.
final phoneAiSupportProvider = FutureProvider<bool>((ref) => PhoneAiSupport.instance.isAvailable());
