// Setup over the real Where AI runs (aiPlaceProvider with Settings' picks,
// aiPlaceSettingsOverrides as main.dart adds them): Both moves speech and
// tags to the phone through aiPlaceProvider.set, setup writes only the text
// provider and the chat and summary models, and neither undoes the other.

import 'dart:ffi' show Abi;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/services/notification_access.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart' show aiPlaceProvider;
import 'package:holo/features/onboarding/providers/onboarding_provider.dart';
import 'package:holo/features/settings/providers/ai_place_settings.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';

/// Settings that keep every write, in order.
class _Settings extends SettingsNotifier {
  final writes = <(String, String)>[];

  Map<String, String> get last => {for (final (k, v) in writes) k: v};

  @override
  Future<SettingsState> build() async => const SettingsState();
  @override
  Future<void> saveModel(String key, String value) async => writes.add((key, value));
  @override
  Future<void> saveTagModel(String value) async => writes.add(('tag', value));
  @override
  Future<void> setTranscriptionModel(String value) async => writes.add(('transcription', value));
  @override
  Future<void> setVoiceProvider(ApiProvider p) async => writes.add(('voice', p.id));
  @override
  Future<void> setTextProvider(ApiProvider p) async => writes.add(('text', p.id));
  @override
  Future<void> saveProviderDefaults({required ApiProvider voice, required ApiProvider text}) async =>
      writes.add(('defaults', '${voice.id}/${text.id}'));
}

class _Perms implements OnboardingPermissions {
  @override
  Future<PermissionStatus> status(Permission p) async => PermissionStatus.denied;
  @override
  Future<PermissionStatus> request(Permission p) async => PermissionStatus.granted;
  @override
  Future<bool> openSettings() async => true;
}

Future<void> _flush() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    NotificationAccess.sdkInt = () async => 34;
    PhoneAiSupport.instance = PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34);
  });
  tearDown(() => PhoneAiSupport.instance = const PhoneAiSupport());

  (ProviderContainer, _Settings) make() {
    final settings = _Settings();
    final c = ProviderContainer(overrides: [
      ...aiPlaceSettingsOverrides,
      settingsProvider.overrideWith(() => settings),
      onboardingPermissionsProvider.overrideWithValue(_Perms()),
      phoneAiSupportProvider.overrideWith((ref) async => true),
    ]);
    c.listen(onboardingProvider, (_, _) {});
    addTearDown(c.dispose);
    return (c, settings);
  }

  test('Both: Where AI runs moves speech and tags to the phone; setup adds only text, chat and summary', () async {
    final (c, settings) = make();
    final n = c.read(onboardingProvider.notifier);
    await n.init(replay: false);
    n.next();
    n.pickPlace(AiPlace.both);
    n.next(from: OnboardingStep.where);
    await _flush();

    expect(c.read(aiPlaceProvider), AiPlace.both);
    expect((await SharedPreferences.getInstance()).getString(PrefKeys.aiPlace), 'both');
    expect(settings.last, {
      'voice': ApiProvider.local.id,
      'transcription': AppConstants.transcriptionModelLocal,
      'tag': AppConstants.tagModelLocal,
    }, reason: 'set() moved the speech and tag picks through Settings');

    n.next(from: OnboardingStep.download);
    await n.agree();
    n.pickText(ApiProvider.anthropic);
    n.next();
    await _flush();
    await n.finish();
    await _flush();

    final chat = AppConstants.defaultTextModelFor(ApiProvider.anthropic);
    expect(settings.last, {
      'voice': ApiProvider.local.id,
      'transcription': AppConstants.transcriptionModelLocal,
      'tag': AppConstants.tagModelLocal,
      'text': 'anthropic',
      PrefKeys.defaultChatModel: chat,
      PrefKeys.defaultSummaryModel: chat,
    }, reason: 'speech and tags stay on the phone; summaries and Ask on Anthropic');
    expect(settings.writes.where((w) => w.$1 == 'defaults'), isEmpty,
        reason: 'Both never writes the cloud speech and tag defaults over the phone');
  });

  test('Both, then back to In the cloud: the cloud is saved and setup writes the cloud defaults last', () async {
    final (c, settings) = make();
    final n = c.read(onboardingProvider.notifier);
    await n.init(replay: false);
    n.next();
    n.pickPlace(AiPlace.both);
    n.next(from: OnboardingStep.where);
    await _flush();
    n.back();
    n.pickPlace(AiPlace.cloud);
    n.next(from: OnboardingStep.where);
    await _flush();

    expect(c.read(aiPlaceProvider), AiPlace.cloud);
    expect((await SharedPreferences.getInstance()).getString(PrefKeys.aiPlace), 'cloud');

    await n.agree();
    n.next();
    await _flush();
    expect(settings.writes.last, ('defaults', 'gemini/gemini'));
  });
}
