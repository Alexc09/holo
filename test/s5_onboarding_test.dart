// S5 (Onboarding): step flow, consent storage, key verify states, the
// first-run flag on Done, plus a worst-case render (360 dp, text scale 2).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/services/notification_access.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_theme_ext.dart' show HoloSpace;
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/motion/motion.dart' show PressScale;
import 'package:holo/core/widgets/creature.dart' show Creature;
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/features/onboarding/providers/onboarding_provider.dart';
import 'package:holo/features/onboarding/screens/onboarding_screen.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';

import 'support/app_harness.dart';

final _theme = AppTheme.fromMode(HoloThemeId.pastel);

class _FakeSettings extends SettingsNotifier {
  _FakeSettings([this.initial = const SettingsState()]);
  final SettingsState initial;
  final saved = <String, String>{};

  @override
  Future<SettingsState> build() async => initial;
  @override
  Future<void> saveApiKey(String key, String value) async => saved[key] = value;
  @override
  Future<void> saveModel(String key, String value) async => saved[key] = value;
  @override
  Future<void> saveTagModel(String value) async => saved['tag'] = value;
  @override
  Future<void> setTranscriptionModel(String value) async => saved['transcription'] = value;
  @override
  Future<void> setVoiceProvider(ApiProvider p) async => saved['voice'] = p.id;
  @override
  Future<void> setTextProvider(ApiProvider p) async => saved['text'] = p.id;
  @override
  Future<void> saveProviderDefaults({required ApiProvider voice, required ApiProvider text}) async {
    saved['voice'] = voice.id;
    saved['text'] = text.id;
    saved['transcription'] = AppConstants.defaultTranscriptionModelFor(voice);
    saved[PrefKeys.defaultChatModel] = AppConstants.defaultTextModelFor(text);
    saved[PrefKeys.defaultSummaryModel] = AppConstants.defaultTextModelFor(text);
    saved['tag'] = AppConstants.defaultTagModelFor(text);
  }
}

/// Answers each verify with the next queued completer, so a test can look at
/// the "checking" state before the answer arrives.
class _FakeVerifier extends KeyVerifier {
  final pending = <Completer<KeyCheckResult>>[];
  final calls = <(ApiProvider, String, String?)>[];

  @override
  Future<KeyCheckResult> verify(ApiProvider provider, String key, {String? region}) {
    calls.add((provider, key, region));
    final c = Completer<KeyCheckResult>();
    pending.add(c);
    return c.future;
  }

  void answer(KeyCheckStatus status, [String message = '']) {
    final (p, _, _) = calls.last;
    pending.removeAt(0).complete(KeyCheckResult(provider: p, status: status, message: message));
  }
}

class _FakePerms implements OnboardingPermissions {
  PermissionStatus mic = PermissionStatus.denied;
  PermissionStatus notif = PermissionStatus.denied;
  PermissionStatus onRequest = PermissionStatus.granted;
  int settingsOpened = 0;

  @override
  Future<PermissionStatus> status(Permission p) async => p == Permission.microphone ? mic : notif;
  @override
  Future<PermissionStatus> request(Permission p) async {
    if (p == Permission.microphone) {
      mic = onRequest;
    } else {
      notif = onRequest;
    }
    return onRequest;
  }

  @override
  Future<bool> openSettings() async {
    settingsOpened++;
    return true;
  }
}

class _Harness {
  /// [phoneAi]: the phone can run phone AI (PhoneAiSupport); off by
  /// default, as on the test host.
  _Harness({SettingsState settings = const SettingsState(), bool phoneAi = false})
      : settings = _FakeSettings(settings),
        verifier = _FakeVerifier(),
        perms = _FakePerms() {
    container = ProviderContainer(overrides: [
      settingsProvider.overrideWith(() => this.settings),
      keyVerifierProvider.overrideWithValue(verifier),
      onboardingPermissionsProvider.overrideWithValue(perms),
      phoneAiSupportProvider.overrideWith((ref) async => phoneAi),
    ]);
    // Keep the auto-dispose provider alive for the whole test.
    container.listen(onboardingProvider, (_, _) {});
  }

  final _FakeSettings settings;
  final _FakeVerifier verifier;
  final _FakePerms perms;
  late final ProviderContainer container;

  OnboardingNotifier get n => container.read(onboardingProvider.notifier);
  OnboardingState get s => container.read(onboardingProvider);
}

/// Lets queued futures (prefs, fake verifier) run.
Future<void> _flush() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // holo's notification settings (the shared Allow's fallback).
  var notifSettingsOpened = 0;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    notifSettingsOpened = 0;
    NotificationAccess.openSettings = () async => notifSettingsOpened++;
    NotificationAccess.sdkInt = () async => 34;
  });

  group('step flow', () {
    test('OpenAI for both: intro → data use → AI → one key → mic → notifications → done', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      expect(h.s.step, OnboardingStep.intro);
      expect(h.s.showHeader, isFalse);
      expect(h.n.back(), isFalse, reason: 'Back on the intro leaves the route');

      h.n.next();
      expect(h.s.step, OnboardingStep.dataUse);
      expect(h.s.segment, 0);
      expect(h.s.showSkip, isFalse);
      await h.n.agree();
      expect(h.s.step, OnboardingStep.ai);
      expect(h.s.showSkip, isTrue);
      h.n.pickVoice(ApiProvider.openai);
      h.n.pickText(ApiProvider.openai);
      expect(h.s.keyProviders, [ApiProvider.openai]);

      h.n.next();
      expect(h.s.step, OnboardingStep.key);
      expect(h.s.pageId, 'key-0');
      h.n.next();
      expect(h.s.step, OnboardingStep.mic);
      h.n.next();
      expect(h.s.step, OnboardingStep.notif);
      h.n.next();
      expect(h.s.step, OnboardingStep.done);
      expect(h.s.progress, onboardingSegments.length.toDouble());
      expect(h.s.showSkip, isFalse);

      // And all the way back, one step at a time.
      final back = <OnboardingStep>[];
      while (h.n.back()) {
        back.add(h.s.step);
        expect(h.s.forward, isFalse);
      }
      expect(back, [
        OnboardingStep.notif,
        OnboardingStep.mic,
        OnboardingStep.key,
        OnboardingStep.ai,
        OnboardingStep.dataUse,
        OnboardingStep.intro,
      ]);
    });

    // next(from:) only moves from the step (and key page) it names, so a late
    // Continue from a page that already left can't skip the next one.
    test('a stale next(from:) for an earlier step or key page is ignored', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      h.n.next(from: OnboardingStep.intro);
      await h.n.agree();
      h.n.pickVoice(ApiProvider.meta);
      h.n.pickText(ApiProvider.bedrock);
      h.n.next(from: OnboardingStep.intro);
      expect(h.s.step, OnboardingStep.ai);
      h.n.next(from: OnboardingStep.ai);
      expect((h.s.step, h.s.keyIndex), (OnboardingStep.key, 0));
      h.n.next(from: OnboardingStep.ai);
      expect((h.s.step, h.s.keyIndex), (OnboardingStep.key, 0));
      h.n.next(from: OnboardingStep.key, keyIndex: 0);
      expect((h.s.step, h.s.keyIndex), (OnboardingStep.key, 1));
      h.n.next(from: OnboardingStep.key, keyIndex: 0);
      expect((h.s.step, h.s.keyIndex), (OnboardingStep.key, 1));
      h.n.next(from: OnboardingStep.key, keyIndex: 1);
      expect(h.s.step, OnboardingStep.mic);
      h.n.next(from: OnboardingStep.key, keyIndex: 1);
      expect(h.s.step, OnboardingStep.mic);
      h.n.next(from: OnboardingStep.mic);
      expect(h.s.step, OnboardingStep.notif);
      h.n.next(from: OnboardingStep.mic);
      expect(h.s.step, OnboardingStep.notif);
      h.n.next(from: OnboardingStep.notif);
      expect(h.s.step, OnboardingStep.done);
    });

    test('Meta + Bedrock asks for two keys, in order, and Back walks them back', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      h.n.next();
      await h.n.agree();
      h.n.pickVoice(ApiProvider.meta);
      h.n.pickText(ApiProvider.bedrock);
      // Not offered for that job: ignored.
      h.n.pickVoice(ApiProvider.bedrock);
      h.n.pickText(ApiProvider.deepgram);
      expect(h.s.keyProviders, [ApiProvider.meta, ApiProvider.bedrock]);
      expect(h.s.jobsFor(ApiProvider.meta), 'transcripts');
      expect(h.s.jobsFor(ApiProvider.bedrock), 'summaries, chat and tags');

      h.n.next();
      expect((h.s.step, h.s.keyProvider), (OnboardingStep.key, ApiProvider.meta));
      h.n.next();
      expect((h.s.step, h.s.keyProvider, h.s.pageId), (OnboardingStep.key, ApiProvider.bedrock, 'key-1'));
      h.n.next();
      expect(h.s.step, OnboardingStep.mic);
      h.n.back();
      expect((h.s.step, h.s.keyProvider), (OnboardingStep.key, ApiProvider.bedrock));
      h.n.back();
      expect((h.s.step, h.s.keyProvider), (OnboardingStep.key, ApiProvider.meta));
      h.n.back();
      expect(h.s.step, OnboardingStep.ai);
    });

    test('without phone AI the flow is 1.1.7\'s six steps; with it, Where comes first and In the cloud adds one', () async {
      final without = _Harness();
      await without.n.init(replay: false);
      expect(without.s.segments, onboardingSegments);
      expect(without.s.place, isNull);
      without.n.next();
      expect(without.s.step, OnboardingStep.dataUse);

      final h = _Harness(phoneAi: true);
      await h.n.init(replay: false);
      expect(h.s.place, AiPlace.cloud, reason: 'In the cloud is picked at first (user, 2026-11-21)');
      expect(h.s.segments, ['Where AI runs', ...onboardingSegments]);
      h.n.next();
      expect(h.s.step, OnboardingStep.where);
      expect(h.s.segment, 0);
      h.n.next(from: OnboardingStep.where);
      expect(h.s.step, OnboardingStep.dataUse);
      expect(h.s.segment, 1);
      await h.n.agree();
      h.n.next();
      h.n.next();
      h.n.next();
      h.n.next();
      expect(h.s.step, OnboardingStep.done);
      expect(h.s.progress, 7);
      expect((await SharedPreferences.getInstance()).getString(PrefKeys.aiPlace), 'cloud');
    });

    test('Decline: record-only view, skips AI and keys, Back returns to it', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      h.n.next();
      await h.n.decline();
      expect(h.s.step, OnboardingStep.dataUse);
      expect(h.s.declined, isTrue);
      expect(h.s.pageId, 'dataUse-declined');
      expect(h.s.showBack, isFalse);

      h.n.continueWithoutAi();
      expect(h.s.step, OnboardingStep.mic);
      h.n.back();
      expect(h.s.pageId, 'dataUse-declined');
      h.n.back(); // system Back on the declined view = Review again
      expect(h.s.declined, isFalse);
      expect(h.s.pageId, 'dataUse');
    });
  });

  group('consent', () {
    test('Agree stores data_use_consent = true with the time', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      final before = DateTime.now().subtract(const Duration(seconds: 1));
      await h.n.agree();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.dataUseConsent), isTrue);
      expect(PrefKeys.dataUseConsent, 'data_use_consent');
      expect(PrefKeys.dataUseConsentAt, 'data_use_consent_at');
      final at = DateTime.parse(prefs.getString(PrefKeys.dataUseConsentAt)!);
      expect(at.isAfter(before), isTrue);
    });

    test('Decline stores false with the time', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      await h.n.decline();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.dataUseConsent), isFalse);
      expect(prefs.getString(PrefKeys.dataUseConsentAt), isNotNull);
    });

    test('Replay with consent on file: read-only, keys and picks come from settings', () async {
      SharedPreferences.setMockInitialValues({
        PrefKeys.dataUseConsent: true,
        PrefKeys.dataUseConsentAt: '2026-10-01T09:30:00.000',
      });
      final h = _Harness(
        settings: const SettingsState(
          apiKeys: {ApiProvider.meta: 'meta-key', ApiProvider.bedrock: 'aws-key'},
          voiceProvider: ApiProvider.meta,
          textProvider: ApiProvider.bedrock,
        ),
      );
      await h.n.init(replay: true);
      expect(h.s.consentOnFile, DateTime.parse('2026-10-01T09:30:00.000'));
      expect((h.s.voice, h.s.text), (ApiProvider.meta, ApiProvider.bedrock));
      expect(h.s.keyFor(ApiProvider.meta).value, 'meta-key');
      expect(h.s.keyFor(ApiProvider.bedrock).value, 'aws-key');
    });
  });

  group('key verify', () {
    Future<_Harness> atKey() async {
      final h = _Harness();
      await h.n.init(replay: false);
      h.n.next();
      await h.n.agree();
      h.n.pickVoice(ApiProvider.openai); // OpenAI for both: one key step
      h.n.pickText(ApiProvider.openai);
      h.n.next();
      return h;
    }

    test('checking → ok saves the key', () async {
      final h = await atKey();
      h.n.setKey(ApiProvider.openai, '  sk-test-1234  ');
      final f = h.n.verify(ApiProvider.openai);
      expect(h.s.keyFor(ApiProvider.openai).phase, KeyPhase.checking);
      expect(await h.n.verify(ApiProvider.openai), isNull, reason: 'no second check while one runs');
      h.verifier.answer(KeyCheckStatus.ok, 'Key works');
      final r = await f;
      expect(r!.isOk, isTrue);
      expect(h.verifier.calls.single.$2, 'sk-test-1234');
      expect(h.s.keyFor(ApiProvider.openai).phase, KeyPhase.ok);
      expect(h.settings.saved[ApiProvider.openai.secureStorageKey], 'sk-test-1234');
    });

    test('checking → failed keeps the reason and saves nothing; typing clears it', () async {
      final h = await atKey();
      h.n.setKey(ApiProvider.openai, 'sk-bad');
      final f = h.n.verify(ApiProvider.openai);
      h.verifier.answer(KeyCheckStatus.invalid, 'OpenAI didn’t accept this key.');
      await f;
      final e = h.s.keyFor(ApiProvider.openai);
      expect(e.phase, KeyPhase.failed);
      expect(e.message, 'OpenAI didn’t accept this key.');
      expect(e.mayStillWork, isFalse);
      expect(h.settings.saved.containsKey(ApiProvider.openai.secureStorageKey), isFalse);

      h.n.setKey(ApiProvider.openai, 'sk-bad2');
      expect(h.s.keyFor(ApiProvider.openai).phase, KeyPhase.idle);
      expect(h.s.keyFor(ApiProvider.openai).message, isNull);
    });

    test('offline: may still work, Save without checking saves and moves on', () async {
      final h = await atKey();
      h.n.setKey(ApiProvider.openai, 'sk-offline');
      final f = h.n.verify(ApiProvider.openai);
      h.verifier.answer(KeyCheckStatus.network, 'Couldn’t reach OpenAI.');
      await f;
      expect(h.s.keyFor(ApiProvider.openai).mayStillWork, isTrue);
      await h.n.saveUnchecked(ApiProvider.openai);
      expect(h.settings.saved[ApiProvider.openai.secureStorageKey], 'sk-offline');
      expect(h.s.step, OnboardingStep.mic);
    });

    test('an answer for a key that changed meanwhile is ignored', () async {
      final h = await atKey();
      h.n.setKey(ApiProvider.openai, 'sk-old');
      final f = h.n.verify(ApiProvider.openai);
      h.n.setKey(ApiProvider.openai, 'sk-new');
      h.verifier.answer(KeyCheckStatus.ok);
      expect(await f, isNull);
      expect(h.s.keyFor(ApiProvider.openai).phase, KeyPhase.idle);
      expect(h.settings.saved.containsKey(ApiProvider.openai.secureStorageKey), isFalse);
    });

    test('Bedrock: verified in the chosen region, region saved with the key', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      h.n.next();
      await h.n.agree();
      h.n.pickText(ApiProvider.bedrock);
      h.n.next();
      h.n.next(); // OpenAI key later; now the Bedrock key
      expect(h.s.keyProvider, ApiProvider.bedrock);
      h.n.setRegion('us-west-2');
      h.n.setKey(ApiProvider.bedrock, 'aws-key');
      final f = h.n.verify(ApiProvider.bedrock);
      h.verifier.answer(KeyCheckStatus.ok);
      await f;
      expect(h.verifier.calls.single.$3, 'us-west-2');
      expect(h.settings.saved[ApiProvider.bedrock.secureStorageKey], 'aws-key');
      expect(h.settings.saved[PrefKeys.bedrockRegion], 'us-west-2');
      // A new region means the check no longer holds.
      h.n.setRegion('eu-west-1');
      expect(h.s.keyFor(ApiProvider.bedrock).phase, KeyPhase.idle);
    });
  });

  group('permissions', () {
    test('status read on init, request grants, permanently denied opens settings', () async {
      final h = _Harness();
      h.perms.mic = PermissionStatus.granted;
      await h.n.init(replay: false);
      expect(h.s.mic.granted, isTrue);
      expect(h.s.notif.granted, isFalse);

      h.perms.onRequest = PermissionStatus.permanentlyDenied;
      expect(await h.n.requestPermission(mic: false), isFalse);
      expect(h.s.notif.denied, isTrue);
      expect(h.s.notif.permanentlyDenied, isTrue);
      expect(await h.n.requestPermission(mic: false), isFalse);
      expect(notifSettingsOpened, 1, reason: 'holo’s notification settings, not the app page');

      // Allowed in Android Settings, back in the app.
      h.perms.notif = PermissionStatus.granted;
      await h.n.refreshPermissions();
      expect(h.s.notif.granted, isTrue);
    });

    // Old-Android QA: before Android 13 there is no prompt and the status is
    // a plain "denied", so "Allow notifications" asked again, nothing showed,
    // and the step said "No problem…".
    test('Android 12 and older, notifications off: the step points to settings and Allow opens them', () async {
      NotificationAccess.sdkInt = () async => 29;
      final h = _Harness();
      h.perms.mic = PermissionStatus.granted;
      await h.n.init(replay: false);
      await h.n.refreshPermissions();
      expect(h.s.notif.granted, isFalse);
      expect(h.s.notif.permanentlyDenied, isTrue, reason: 'only settings can turn them on');

      // The fake's request would set notif to onRequest.
      h.perms.onRequest = PermissionStatus.granted;
      expect(await h.n.requestPermission(mic: false), isFalse);
      expect(h.perms.notif, PermissionStatus.denied, reason: 'no request: Android would show nothing');
      expect(notifSettingsOpened, 1);
      expect(h.s.notif.permanentlyDenied, isTrue);

      // Turned on there, back in the app.
      h.perms.notif = PermissionStatus.granted;
      await h.n.refreshPermissions();
      expect(h.s.notif.granted, isTrue);
    });

    test('Android 12 and older, notifications on (the default): granted, nothing to do', () async {
      NotificationAccess.sdkInt = () async => 24;
      final h = _Harness();
      h.perms.notif = PermissionStatus.granted;
      await h.n.init(replay: false);
      await h.n.refreshPermissions();
      expect(h.s.notif.granted, isTrue);
      expect(h.s.notif.permanentlyDenied, isFalse);
      expect(await h.n.requestPermission(mic: false), isTrue);
      expect(notifSettingsOpened, 0);
    });
  });

  group('Done', () {
    test('sets the first-run flag and applies the OpenAI defaults', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      h.n.next();
      await h.n.agree();
      h.n.next(); // AI answered
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.onboardingComplete), isNull);
      await h.n.finish();
      expect(prefs.getBool(PrefKeys.onboardingComplete), isTrue);
      expect(h.settings.saved['transcription'], AppConstants.defaultTranscriptionModel);
      expect(h.settings.saved[PrefKeys.defaultChatModel], AppConstants.defaultChatModel);
      expect(h.settings.saved[PrefKeys.defaultSummaryModel], AppConstants.defaultSummaryModel);
      expect(h.settings.saved['tag'], AppConstants.defaultTagModel);
    });

    test('Continue on the AI step saves the shown defaults at once (Skip later keeps them)', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      h.n.next();
      await h.n.agree();
      h.n.pickVoice(ApiProvider.meta);
      h.n.next();
      await _flush();
      expect(h.settings.saved['transcription'], voiceModelFor(ApiProvider.meta));
      expect(h.settings.saved[PrefKeys.defaultChatModel], textModelsFor(ApiProvider.gemini).chat);
      expect(h.settings.saved['tag'], textModelsFor(ApiProvider.gemini).tag);
    });

    test('job lists follow the design', () {
      // Gemini first since 1.1.2 (OpenAI's transcription ends Feb 2027).
      expect(voiceProviders, [ApiProvider.gemini, ApiProvider.openai, ApiProvider.meta, ApiProvider.deepgram]);
      expect(textProviders, [
        ApiProvider.openai,
        ApiProvider.anthropic,
        ApiProvider.gemini,
        ApiProvider.openrouter,
        ApiProvider.bedrock,
        ApiProvider.meta,
      ]);
      expect(voiceProviders, isNot(contains(ApiProvider.anthropic)), reason: 'Anthropic is text only');
      expect(providerName(ApiProvider.bedrock), 'AWS Bedrock');
      expect(providerName(ApiProvider.gemini), 'Google Gemini');
      // D-S11: the cheapest tier for OpenAI and Bedrock.
      expect(textModelsFor(ApiProvider.openai).chat, 'gpt-6-luna');
      expect(textModelsFor(ApiProvider.bedrock).chat, 'global.anthropic.claude-haiku-5-5');
    });

    test('1.1.2 defaults: Gemini for both jobs, one key; Continue saves the Gemini models', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      h.n.next();
      await h.n.agree();
      expect(h.s.voice, ApiProvider.gemini);
      expect(h.s.text, ApiProvider.gemini);
      expect(h.s.keyProviders, [ApiProvider.gemini]);
      h.n.next();
      await _flush();
      expect(h.settings.saved['voice'], 'gemini');
      expect(h.settings.saved['text'], 'gemini');
      expect(h.settings.saved['transcription'], AppConstants.transcriptionModelGemini);
      expect(h.settings.saved[PrefKeys.defaultChatModel], AppConstants.geminiFlashLite);
      expect(voiceModelFor(ApiProvider.openai), AppConstants.transcriptionModelDiarize);
    });

    test('Gemini + OpenRouter: two keys, P1 defaults saved, OpenRouter not offered for speech', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      h.n.next();
      await h.n.agree();
      h.n.pickVoice(ApiProvider.openrouter); // speech: not offered
      expect(h.s.voice, ApiProvider.gemini);
      h.n.pickVoice(ApiProvider.gemini);
      h.n.pickText(ApiProvider.openrouter);
      expect(h.s.keyProviders, [ApiProvider.gemini, ApiProvider.openrouter]);
      h.n.next();
      await _flush();
      expect(h.s.keyProvider, ApiProvider.gemini);
      expect(h.settings.saved['voice'], 'gemini');
      expect(h.settings.saved['text'], 'openrouter');
      expect(h.settings.saved['transcription'], AppConstants.defaultTranscriptionModelFor(ApiProvider.gemini));
      expect(h.settings.saved[PrefKeys.defaultChatModel], AppConstants.defaultTextModelFor(ApiProvider.openrouter));
    });

    test('Anthropic for text: one Anthropic key step, Claude Haiku 5.5 saved, never offered for speech', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      h.n.next();
      await h.n.agree();
      h.n.pickVoice(ApiProvider.anthropic); // speech: not offered
      expect(h.s.voice, ApiProvider.gemini);
      h.n.pickText(ApiProvider.anthropic);
      expect(h.s.keyProviders, [ApiProvider.gemini, ApiProvider.anthropic]);
      h.n.next();
      await _flush();
      expect(h.settings.saved['text'], 'anthropic');
      expect(h.settings.saved[PrefKeys.defaultChatModel], 'claude-haiku-5-5');
      expect(h.settings.saved['tag'], 'claude-haiku-5-5');
    });

    test('replay changing only the text provider leaves speech to text alone', () async {
      final h = _Harness(settings: const SettingsState(voiceProvider: ApiProvider.meta));
      await h.n.init(replay: true);
      expect(h.s.voice, ApiProvider.meta);
      h.n.next();
      h.n.next();
      h.n.pickText(ApiProvider.anthropic);
      h.n.next();
      await _flush();
      expect(h.settings.saved.containsKey('transcription'), isFalse);
      expect(h.settings.saved['text'], 'anthropic');
      expect(h.settings.saved[PrefKeys.defaultChatModel], AppConstants.defaultTextModelFor(ApiProvider.anthropic));
    });

    test('Meta + Bedrock become Muse and Claude Haiku', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      h.n.next();
      await h.n.agree();
      h.n.pickVoice(ApiProvider.meta);
      h.n.pickText(ApiProvider.bedrock);
      h.n.next();
      await h.n.finish();
      expect(h.settings.saved['transcription'], AppConstants.transcriptionModelMuse);
      expect(h.settings.saved[PrefKeys.defaultChatModel], 'global.anthropic.claude-haiku-5-5');
      expect(h.settings.saved['tag'], 'global.anthropic.claude-haiku-5-5');
    });

    test('declined: flag set, models untouched', () async {
      final h = _Harness();
      await h.n.init(replay: false);
      h.n.next();
      await h.n.decline();
      h.n.continueWithoutAi();
      await h.n.finish();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.onboardingComplete), isTrue);
      expect(h.settings.saved, isEmpty);
    });

    test('replay with unchanged picks leaves the saved models alone', () async {
      final h = _Harness(settings: const SettingsState(defaultChatModel: 'gpt-6.2-astra'));
      await h.n.init(replay: true);
      h.n.next();
      h.n.next(); // consent read-only
      h.n.next(); // AI: same OpenAI pick
      await h.n.finish();
      expect(h.settings.saved, isEmpty, reason: 'a custom OpenAI model is not reset to Luna');
    });
  });

  group('render', () {
    // Real faces (Inter, Figtree), so text sizes and wraps match the phone.
    setUpAll(loadAppFonts);

    Widget app(_Harness h, {double textScale = 1, bool reduceMotion = false}) => UncontrolledProviderScope(
          container: h.container,
          child: MaterialApp(
            theme: _theme,
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(textScale), disableAnimations: reduceMotion),
                child: OnboardingScreen(homePreviewBuilder: (_) => const ColoredBox(color: HoloShared.white)),
              ),
            ),
          ),
        );

    testWidgets('360 dp at text scale 2: intro → data use → AI without overflow', (tester) async {
      VisibilityDetectorController.instance.updateInterval = Duration.zero;
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(360 * 3, 720 * 3);
      addTearDown(tester.view.reset);
      final h = _Harness();

      await tester.pumpWidget(app(h, textScale: 2));
      await tester.runAsync(_flush);
      await tester.pump(const Duration(milliseconds: 1200));
      expect(find.text('Get started'), findsOneWidget);
      expect(find.bySemanticsLabel('Your conversations, remembered.'), findsOneWidget);

      await tester.tap(find.text('Get started'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Before you record'), findsOneWidget);
      expect(find.text('Agree & continue'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);

      await tester.ensureVisible(find.text('Agree & continue'));
      await tester.tap(find.text('Agree & continue'));
      await tester.pump(const Duration(milliseconds: 350)); // the "•••" beat
      await tester.runAsync(_flush);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(h.s.step, OnboardingStep.ai);
      expect(find.text('Which AI should holo use?'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);
      // 1.1.2 defaults: Gemini for everything, one key.
      expect(find.textContaining('One Google Gemini key covers both.', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);

      // System Back goes to the previous step.
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      expect(h.s.step, OnboardingStep.dataUse);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      h.container.dispose();
    });

    // 1.1.2 launch bug: Google's newer "AQ.…" Gemini keys were refused as
    // "Gemini keys start with “AIza”" and Verify stayed off.
    testWidgets('a Gemini "AQ." key: no shape hint, Verify runs and it connects', (tester) async {
      VisibilityDetectorController.instance.updateInterval = Duration.zero;
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(360 * 3, 720 * 3);
      addTearDown(tester.view.reset);
      final h = _Harness();
      final router = GoRouter(
        initialLocation: HoloRoutes.onboarding,
        routes: [
          GoRoute(path: HoloRoutes.home, builder: (_, _) => const Text('HOME', textDirection: TextDirection.ltr)),
          GoRoute(
            path: HoloRoutes.onboarding,
            builder: (_, _) => OnboardingScreen(homePreviewBuilder: (_) => const ColoredBox(color: HoloShared.white)),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: h.container,
        child: MaterialApp.router(theme: _theme, routerConfig: router),
      ));
      await tester.runAsync(_flush);
      await tester.pump(const Duration(milliseconds: 500));
      Future<void> settle() async {
        await tester.runAsync(_flush);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      h.n.next();
      await tester.runAsync(h.n.agree);
      h.n.next(); // Gemini for both (the default): one key step
      await settle();
      expect(find.text('Paste your Google Gemini key'), findsOneWidget);

      final aq = 'AQ.Ab8RN6${'x' * 40}9f3c'; // 53 characters, the user's form
      expect(aq.length, 53);
      await tester.enterText(find.byType(TextField), aq);
      await tester.pump();
      expect(find.textContaining('start with'), findsNothing, reason: 'no "start with AIza" hint');
      await tester.tap(find.text('Verify key'));
      await tester.pump();
      expect(h.verifier.calls.single.$2, aq);
      h.verifier.answer(KeyCheckStatus.ok, 'Key works');
      await settle();
      expect(find.text('Google Gemini · ends ••9f3c'), findsOneWidget, reason: 'only the last four characters');
      expect(find.textContaining(aq), findsNothing);
      expect(h.settings.saved[ApiProvider.gemini.secureStorageKey], aq);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('360 dp at text scale 2: key verify, permissions, Done and the reveal into Home', (tester) async {
      VisibilityDetectorController.instance.updateInterval = Duration.zero;
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(360 * 3, 720 * 3);
      addTearDown(tester.view.reset);
      final h = _Harness();
      final router = GoRouter(
        initialLocation: HoloRoutes.onboarding,
        routes: [
          GoRoute(path: HoloRoutes.home, builder: (_, _) => const Text('HOME', textDirection: TextDirection.ltr)),
          GoRoute(
            path: HoloRoutes.onboarding,
            builder: (_, _) => OnboardingScreen(homePreviewBuilder: (_) => const ColoredBox(color: HoloShared.white)),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: h.container,
        child: MaterialApp.router(
          theme: _theme,
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
        ),
      ));
      await tester.runAsync(_flush);
      await tester.pump(const Duration(milliseconds: 500));

      Future<void> settle() async {
        await tester.runAsync(_flush);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      h.n.next();
      await tester.runAsync(h.n.agree);
      h.n.pickVoice(ApiProvider.openai); // OpenAI for both: one key step
      h.n.pickText(ApiProvider.openai);
      h.n.next();
      await settle();
      expect(find.text('Paste your OpenAI key'), findsOneWidget);
      expect(find.text('I’ll add it later'), findsOneWidget);

      // Too short for an OpenAI key: the shape hint shows and no check runs.
      await tester.enterText(find.byType(TextField), 'sk-short');
      await tester.pump();
      expect(find.text(ApiProvider.openai.keyFormatError('sk-short')!), findsOneWidget);
      await tester.tap(find.text('Verify key'), warnIfMissed: false);
      await tester.pump();
      expect(h.verifier.calls, isEmpty);

      await tester.enterText(find.byType(TextField), 'sk-live-0123456789abcdef9f3a');
      await tester.pump();
      expect(h.s.keyFor(ApiProvider.openai).value, 'sk-live-0123456789abcdef9f3a');
      await tester.tap(find.text('Verify key'));
      await tester.pump();
      expect(h.s.keyFor(ApiProvider.openai).phase, KeyPhase.checking);
      h.verifier.answer(KeyCheckStatus.invalid, ApiProvider.openai.keyRejectedMessage);
      await settle();
      expect(find.text(ApiProvider.openai.keyRejectedMessage), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'sk-live-0123456789abcdef9f3b');
      await tester.tap(find.text('Verify key'));
      await tester.pump();
      h.verifier.answer(KeyCheckStatus.ok, 'Key works');
      await settle();
      expect(find.text('Key works'), findsOneWidget);
      expect(find.text('OpenAI · ends ••9f3b'), findsOneWidget);
      expect(find.text('OpenAI is connected'), findsOneWidget);

      await tester.tap(find.text('Continue'));
      await tester.pump(const Duration(milliseconds: 350));
      await settle();
      expect(find.text('holo needs your microphone'), findsOneWidget);
      await tester.tap(find.text('Allow microphone'));
      await settle();
      expect(find.text('Microphone is on'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 800)); // auto-advance after a grant
      await settle();
      expect(h.s.step, OnboardingStep.notif);
      expect(find.text('Know when it’s ready'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await settle();
      expect(find.text('You’re all set'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Start using holo'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 450)));
      await tester.pump();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.onboardingComplete), isTrue);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await settle();
      expect(find.text('HOME'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      h.container.dispose();
    });

    // The intro cards could flicker during a swap. Pump one swap in
    // 16 ms frames and check, every frame, that each card keeps its own
    // element (no remount or identity swap when the z-order flips at 112 ms,
    // when the next card fades in at 300 ms, or when the swap ends) and that
    // the new front card's glyph is drawn and only ever fades in.
    testWidgets('intro card swap: no card remounts and the front glyph never blinks', (tester) async {
      VisibilityDetectorController.instance.updateInterval = Duration.zero;
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(400 * 3, 860 * 3);
      addTearDown(tester.view.reset);
      final h = _Harness();
      await tester.pumpWidget(app(h));
      await tester.runAsync(_flush);
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 100)); // arrival (the first auto swap is at 2.2 s)
      }
      await tester.runAsync(_flush);
      await tester.pump();

      Finder text(String t) => find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == t);
      Element? card(String t) {
        final f = find.ancestor(of: text(t), matching: find.byType(Positioned));
        return f.evaluate().isEmpty ? null : f.evaluate().first;
      }
      Finder inCard(Element e, Finder m) => find.descendant(of: find.byElementPredicate((x) => x == e), matching: m);
      double glyph(Element e) => tester.renderObject<RenderAnimatedOpacity>(inCard(e, find.byType(FadeTransition))).opacity.value;
      bool drawn(Element e) =>
          inCard(e, find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('_Raw'))).evaluate().isNotEmpty;

      const a = 'five action items', b = 'three decisions, all agreed';
      final aEl = card(a)!, bEl = card(b)!;
      expect(drawn(bEl), isTrue, reason: 'the peek card glyph is loaded before the swap');

      await tester.tap(find.bySemanticsLabel('What a summary gives you. Next card'));
      final trace = <String>[];
      final problems = <String>[];
      var lastGlyph = glyph(bEl);
      for (var f = 0; f <= 40; f++) {
        await tester.pump(const Duration(milliseconds: 16));
        final ms = f * 16;
        final nowA = card(a), nowB = card(b);
        if (nowB != bEl) problems.add('$ms ms: the front card was remounted or swapped with another card');
        if (nowA != null && nowA != aEl) problems.add('$ms ms: the leaving card was remounted or swapped');
        if (nowB == null) {
          problems.add('$ms ms: the front card is missing');
          continue;
        }
        final g = glyph(nowB);
        if (!drawn(nowB)) problems.add('$ms ms: the front card glyph is blank (picture not loaded)');
        if (g < lastGlyph - .01) problems.add('$ms ms: the front card glyph dropped ${lastGlyph.toStringAsFixed(2)} → ${g.toStringAsFixed(2)}');
        trace.add('$ms ms  glyph ${g.toStringAsFixed(2)}  drawn ${drawn(nowB)}');
        lastGlyph = g;
      }
      expect(problems, isEmpty, reason: '${problems.join('\n')}\n--- frames ---\n${trace.join('\n')}');
      expect(lastGlyph, closeTo(1, .01));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      h.container.dispose();
    });

    // Intro card size: the design's 298×149 card with 29.4 px text on the
    // 412×915 reference phone, and at 360 dp with text scale 2 every card's
    // text still fits inside its card and Get started stays on screen.
    Future<void> pumpIntro(WidgetTester tester, _Harness h, Size logical, double textScale,
        {bool reduceMotion = false}) async {
      VisibilityDetectorController.instance.updateInterval = Duration.zero;
      const dpr = 2.625;
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = logical * dpr;
      tester.view.padding = const FakeViewPadding(top: 52 * dpr, bottom: 24 * dpr);
      tester.view.viewPadding = const FakeViewPadding(top: 52 * dpr, bottom: 24 * dpr);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app(h, textScale: textScale, reduceMotion: reduceMotion));
      await tester.runAsync(_flush);
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    const cardTexts = [
      'five action items',
      'three decisions, all agreed',
      'Jack owns the launch plan',
      'Launch moved to May 12',
      'two open questions for Emma',
      'Ask: what did Alex decide?',
    ];
    RenderParagraph para(WidgetTester tester, String t) => tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == t));
    Rect cardRect(WidgetTester tester, String t) => tester.getRect(
        find.ancestor(of: find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == t), matching: find.byType(DecoratedBox)).first);

    testWidgets('intro card: design size at the default text scale', (tester) async {
      final h = _Harness();
      await pumpIntro(tester, h, const Size(1082 / 2.625, 2402 / 2.625), 1);
      final card = cardRect(tester, cardTexts[0]);
      final font = para(tester, cardTexts[0]).text.style!.fontSize!;
      expect(card.width, closeTo(298, 1), reason: 'card $card');
      expect(card.height, closeTo(149, 2), reason: 'card $card');
      expect(font, closeTo(29.4, .2));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      h.container.dispose();
    });

    for (final (w, scale) in [(320.0, 2.0), (360.0, 2.0), (360.0, 1.3), (412.0, 2.0)]) {
      testWidgets('intro cards: ${w.round()} dp at text scale $scale, nothing cut, Get started on screen', (tester) async {
        final h = _Harness();
        const height = 720.0;
        await pumpIntro(tester, h, Size(w, height), scale);
        for (final t in cardTexts) {
          final p = para(tester, t);
          final card = cardRect(tester, t);
          final textTop = tester.getTopLeft(find.byWidgetPredicate((x) => x is RichText && x.text.toPlainText() == t)).dy;
          final full = p.getMaxIntrinsicHeight(p.size.width);
          expect(textTop + full, lessThanOrEqualTo(card.bottom - 4), reason: '"$t" is cut: card $card, text needs $full from $textTop');
        }
        // D25 tagline lines and the supporting line stay inside the screen.
        for (final t in ['Your', 'conversations,', 'remembered.', 'Record, transcribe, then ask it anything.']) {
          final r = tester.getRect(find.text(t));
          expect(r.left, greaterThanOrEqualTo(0), reason: '"$t" $r');
          expect(r.right, lessThanOrEqualTo(w), reason: '"$t" $r');
        }
        final cta = tester.getRect(find.text('Get started'));
        expect(cta.bottom, lessThanOrEqualTo(height - 24), reason: 'Get started $cta');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
        h.container.dispose();
      });
    }

    // D25: the tagline and supporting line, and no pause/play button
    // top-right. With motion on the cards make one pass and rest on the last;
    // with reduce motion they never move on their own and nothing animates.
    for (final rm in [false, true]) {
      testWidgets('intro, reduce motion ${rm ? 'on' : 'off'}: new tagline and line, no pause/play button, '
          '${rm ? 'static cards' : 'one pass then rests'}', (tester) async {
        final h = _Harness();
        await pumpIntro(tester, h, const Size(412, 915), 1, reduceMotion: rm);
        expect(find.bySemanticsLabel('Your conversations, remembered.'), findsOneWidget);
        for (final t in ['Your', 'conversations,', 'remembered.']) {
          expect(find.text(t), findsOneWidget);
        }
        expect(find.text('Record, transcribe, then ask it anything.'), findsOneWidget);
        expect(find.textContaining('Every word'), findsNothing);
        expect(find.textContaining('read it back'), findsNothing);

        bool noPauseButton() =>
            find.bySemanticsLabel(RegExp('pause|play', caseSensitive: false)).evaluate().isEmpty &&
            find
                .byWidgetPredicate((w) => w is HoloIcon && (w.icon == HoloIcons.pause || w.icon == HoloIcons.play))
                .evaluate()
                .isEmpty;
        expect(noPauseButton(), isTrue, reason: 'no pause/play button on open');

        final stack = find.bySemanticsLabel('What a summary gives you. Next card');
        String front() => tester.getSemantics(stack).value;
        expect(front(), '1 of 6: five action items');
        for (var i = 0; i < 120; i++) {
          await tester.pump(const Duration(milliseconds: 100)); // 12 s
        }
        if (rm) {
          expect(front(), '1 of 6: five action items', reason: 'reduce motion: no auto-cycle');
          expect(tester.hasRunningAnimations, isFalse, reason: 'reduce motion: nothing animates on its own');
        } else {
          expect(front(), '6 of 6: Ask: what did Alex decide?', reason: 'one pass, then rests on the last card');
          expect(tester.hasRunningAnimations, isFalse, reason: 'rests after the pass');
        }
        expect(noPauseButton(), isTrue, reason: 'no play button after the pass either');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
        h.container.dispose();
      });
    }

    // Q1 #13: with a permission already granted the primer says it is on and
    // drops "Android will ask next"; the only action is Continue.
    for (final mic in [true, false]) {
      testWidgets('already granted ${mic ? 'microphone' : 'notifications'}: no "Android will ask", just Continue',
          (tester) async {
        VisibilityDetectorController.instance.updateInterval = Duration.zero;
        final h = _Harness();
        h.perms.mic = PermissionStatus.granted;
        h.perms.notif = PermissionStatus.granted;
        await pumpIntro(tester, h, const Size(412, 915), 1);
        h.n.next();
        await tester.runAsync(h.n.decline);
        h.n.continueWithoutAi();
        if (!mic) h.n.next();
        await tester.runAsync(_flush);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(h.s.step, mic ? OnboardingStep.mic : OnboardingStep.notif);
        expect(find.text(mic ? 'Microphone is on' : 'Notifications are on'), findsOneWidget);
        expect(find.textContaining('Android will ask'), findsNothing);
        expect(find.text('Continue'), findsOneWidget);
        expect(find.text(mic ? 'Allow microphone' : 'Allow notifications'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
        h.container.dispose();
      });
    }

    testWidgets('not yet granted microphone still says "Android will ask next"', (tester) async {
      final h = _Harness();
      await pumpIntro(tester, h, const Size(412, 915), 1);
      h.n.next();
      await tester.runAsync(h.n.decline);
      h.n.continueWithoutAi();
      await tester.runAsync(_flush);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining('Android will ask next.'), findsOneWidget);
      expect(find.text('Allow microphone'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      h.container.dispose();
    });

    // QA core #9: after "Don't allow" twice Android won't ask again, so the
    // step must not promise a prompt; it points to Settings instead.
    testWidgets('permanently denied microphone: no "Android will ask", says to turn it on in Settings', (tester) async {
      final h = _Harness();
      h.perms.mic = PermissionStatus.permanentlyDenied;
      await pumpIntro(tester, h, const Size(412, 915), 1);
      h.n.next();
      await tester.runAsync(h.n.decline);
      h.n.continueWithoutAi();
      await tester.runAsync(_flush);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(h.s.mic.permanentlyDenied, isTrue);
      expect(find.textContaining('Android will ask'), findsNothing);
      expect(find.textContaining('Turn it on in Settings › Apps › holo › Permissions.'), findsOneWidget);
      expect(find.text('Open Android settings'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      h.container.dispose();
    });

    // QA A4: recording and background transcription keep running without the
    // permission (Android only hides the service's notification), so the step
    // must not say they pause; it names what is really lost.
    testWidgets('notifications step: says what they are for, and what saying no really costs', (tester) async {
      final h = _Harness();
      h.perms.onRequest = PermissionStatus.denied;
      await pumpIntro(tester, h, const Size(412, 915), 1);
      h.n.next();
      await tester.runAsync(h.n.decline);
      h.n.continueWithoutAi();
      h.n.next();
      await tester.runAsync(_flush);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(h.s.step, OnboardingStep.notif);
      expect(
        find.text('Notifications show the recording controls and tell you when a transcript or summary is ready.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Allow notifications'));
      await tester.runAsync(_flush);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        find.text('No problem. Recording still works, but you won’t get its controls in the notification shade or an '
            'alert when a transcript is ready.'),
        findsOneWidget,
      );
      expect(find.textContaining('screen'), findsNothing, reason: 'nothing pauses with the screen off');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      h.container.dispose();
    });

    // Old-Android QA: Android 7–12 have no notification prompt. With them
    // off, the step says to turn them on in settings, and its button opens them.
    testWidgets('Android 12 and older, notifications off: "Open Android settings" and a note that says why', (tester) async {
      NotificationAccess.sdkInt = () async => 29;
      final h = _Harness();
      await pumpIntro(tester, h, const Size(412, 915), 1);
      h.n.next();
      await tester.runAsync(h.n.decline);
      h.n.continueWithoutAi();
      h.n.next();
      await tester.runAsync(_flush);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(h.s.step, OnboardingStep.notif);
      expect(find.text('Allow notifications'), findsNothing);
      expect(
        find.text('Notifications are off for holo. Turn them on in Android settings, then come back here. '
            'Recording still works without them.'),
        findsOneWidget,
      );
      expect(find.textContaining('No problem'), findsNothing);
      await tester.tap(find.text('Open Android settings'));
      await tester.runAsync(_flush);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(notifSettingsOpened, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      h.container.dispose();
    });

    // Phone bug (2026-11-10): a grant schedules the 720 ms auto-advance and
    // shows Continue, whose "•••" beat runs next() 300 ms after the tap. A tap
    // 420–720 ms after the grant used to land after the auto-advance and move
    // a second step, so Notifications flashed past straight to Done.
    for (final mic in [true, false]) {
      testWidgets('${mic ? 'mic' : 'notifications'} grant: a late Continue after the auto-advance moves only one step',
          (tester) async {
        final h = _Harness();
        await pumpIntro(tester, h, const Size(412, 915), 1);
        h.n.next();
        await tester.runAsync(h.n.decline);
        h.n.continueWithoutAi();
        if (!mic) h.n.next();
        await tester.runAsync(_flush);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final from = mic ? OnboardingStep.mic : OnboardingStep.notif;
        final to = mic ? OnboardingStep.notif : OnboardingStep.done;
        expect(h.s.step, from);

        await tester.tap(find.text(mic ? 'Allow microphone' : 'Allow notifications'));
        await tester.pump();
        expect(find.text('Continue'), findsOneWidget, reason: 'granted: Continue shows');
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tap(find.text('Continue')); // beat → next() at ~800 ms
        await tester.pump(const Duration(milliseconds: 250)); // auto-advance at 720 ms
        expect(h.s.step, to);
        await tester.pump(const Duration(milliseconds: 100)); // the late Continue lands
        expect(h.s.step, to);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(h.s.step, to);
        expect(find.text(mic ? 'Know when it’s ready' : 'You’re all set'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
        h.container.dispose();
      });
    }

    // Q1 #20: every provider row has its own glyph (all default models are the
    // cheapest tier, so their creatures were identical); no creatures, no logos.
    testWidgets('AI picker: each provider row in a job shows a different glyph', (tester) async {
      final h = _Harness();
      await pumpIntro(tester, h, const Size(412, 915), 1);
      h.n.next();
      await tester.runAsync(h.n.agree);
      await tester.runAsync(_flush);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(h.s.step, OnboardingStep.ai);
      HoloIcons glyphOf(String name, int nth) {
        final row = find.ancestor(of: find.text(name), matching: find.byType(PressScale)).at(nth);
        return tester.widget<HoloIcon>(find.descendant(of: row, matching: find.byType(HoloIcon)).first).icon;
      }

      final voice = [for (final p in voiceProviders) glyphOf(providerName(p), 0)];
      final text = [for (final p in textProviders) glyphOf(providerName(p), p.speech ? 1 : 0)];
      expect(voice.toSet().length, voice.length, reason: 'speech rows: $voice');
      expect(text.toSet().length, text.length, reason: 'text rows: $text');
      expect(find.byType(Creature), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      h.container.dispose();
    });

    // Q3 #19: at 320 dp and text scale 2 a rejected key used to leave the
    // field and its reason below the fold, behind the pinned buttons. The
    // reason is announced and scrolled into view above the buttons, and the
    // buttons ride on the keyboard.
    Future<void> toKeyStep(WidgetTester tester, _Harness h) async {
      await pumpIntro(tester, h, const Size(320, 915), 2);
      h.n.next();
      await tester.runAsync(h.n.agree);
      h.n.pickVoice(ApiProvider.openai);
      h.n.pickText(ApiProvider.openai);
      h.n.next(); // AI: OpenAI for both
      await tester.runAsync(_flush);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(h.s.step, OnboardingStep.key);
    }

    testWidgets('key step at 320 dp / 2.0×: a rejected key is scrolled into view and announced', (tester) async {
      final h = _Harness();
      await toKeyStep(tester, h);
      h.n.setKey(ApiProvider.openai, 'sk-proj-${'A1b2C3d4' * 20}');
      await tester.pump();
      tester.takeAnnouncements();
      unawaited(h.n.verify(ApiProvider.openai));
      await tester.pump();
      const reason = 'OpenAI rejected the key (401). It may have been revoked, or it belongs to a project '
          'that was deleted. Check the key on platform.openai.com and try again.';
      h.verifier.answer(KeyCheckStatus.invalid, reason);
      await tester.runAsync(_flush);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final error = tester.getRect(find.text(reason));
      final buttons = tester.getRect(find.text('Verify key'));
      expect(error.bottom, lessThanOrEqualTo(buttons.top - HoloSpace.s3), reason: 'error $error under Verify $buttons');
      expect(error.top, greaterThanOrEqualTo(52 + 64), reason: 'error $error under the header');
      final field = tester.getRect(find.byType(TextField));
      expect(field.top, greaterThanOrEqualTo(52 + 64 - 1), reason: 'field $field');
      expect(tester.takeAnnouncements().map((a) => a.message), contains(reason));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      h.container.dispose();
    });

    testWidgets('key step: the buttons sit above the keyboard', (tester) async {
      final h = _Harness();
      await toKeyStep(tester, h);
      tester.view.viewInsets = const FakeViewPadding(bottom: 320 * 2.625);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final later = tester.getRect(find.text('I’ll add it later'));
      expect(later.bottom, lessThanOrEqualTo(915 - 320), reason: 'I’ll add it later $later');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      h.container.dispose();
    });
  });
}
