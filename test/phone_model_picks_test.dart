// Saved model picks on the phone (1.1.8): the phone's tag model
// (this-phone-lfm) and speech model (this-phone) stay the saved defaults only
// where phone AI runs (PhoneAiSupport); elsewhere loadSettings moves them to
// the defaults like any unknown id. The phone is never a summary or chat pick.
import 'dart:ffi' show Abi;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';

import 'support/platform_mocks.dart';

const _phone = PhoneAiSupport(isAndroid: _yes, abi: _arm64, androidSdk: _api34);
bool _yes() => true;
Abi _arm64() => Abi.androidArm64;
Future<int?> _api34() async => 34;

void main() {
  tearDown(() => PhoneAiSupport.instance = const PhoneAiSupport());

  test('the phone\'s tag and speech models stay saved picks where phone AI runs', () async {
    PhoneAiSupport.instance = _phone;
    mockStorage(prefs: {
      PrefKeys.defaultTagModel: AppConstants.tagModelLocal,
      PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal,
    });
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final s = await c.read(settingsProvider.future);
    expect(s.defaultTagModel, AppConstants.tagModelLocal);
    expect(s.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);
    // The phone isn't a chat or summary model.
    mockStorage(prefs: {PrefKeys.defaultSummaryModel: AppConstants.tagModelLocal});
    final c2 = ProviderContainer();
    addTearDown(c2.dispose);
    expect((await c2.read(settingsProvider.future)).defaultSummaryModel, AppConstants.defaultSummaryModel);
  });

  test('elsewhere they move to the defaults, as any unknown id', () async {
    mockStorage(prefs: {
      PrefKeys.defaultTagModel: AppConstants.tagModelLocal,
      PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal,
    });
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final s = await c.read(settingsProvider.future);
    expect(s.defaultTagModel, AppConstants.defaultTagModel);
    expect(s.defaultTranscriptionModel, AppConstants.defaultTranscriptionModel);
  });
}
