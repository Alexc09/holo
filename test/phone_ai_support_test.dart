// Phone AI is offered only on an arm64 Android phone at API 26 or later
// (user decision 2026-11-21) and on an arm64 iPhone (2026-12-02); everywhere
// else holo stays cloud-only.

import 'dart:ffi' show Abi;

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';

Future<bool> _available({bool android = true, Abi abi = Abi.androidArm64, int? sdk = 34}) => PhoneAiSupport(
      isAndroid: () => android,
      abi: () => abi,
      androidSdk: () async => sdk,
    ).isAvailable();

void main() {
  test('an arm64 Android phone at API 26 or later can run phone AI', () async {
    expect(await _available(sdk: 26), isTrue);
    expect(await _available(sdk: 36), isTrue);
  });

  test('Android 7 (API 24 and 25) can not', () async {
    expect(await _available(sdk: 25), isFalse);
    expect(await _available(sdk: 24), isFalse);
  });

  test('a 32-bit or x86 build can not, nor anything but Android', () async {
    expect(await _available(abi: Abi.androidArm), isFalse);
    expect(await _available(abi: Abi.androidX64), isFalse);
    expect(await _available(android: false, abi: Abi.macosArm64), isFalse);
  });

  test('an arm64 iPhone can, an x86 simulator can not', () async {
    Future<bool> ios(Abi abi) =>
        PhoneAiSupport(isAndroid: () => false, isIos: () => true, abi: () => abi, androidSdk: () async => null)
            .isAvailable();
    expect(await ios(Abi.iosArm64), isTrue);
    expect(await ios(Abi.iosX64), isFalse);
  });

  test('an Android version that can not be read counts as no', () async {
    expect(await _available(sdk: null), isFalse);
  });
}
