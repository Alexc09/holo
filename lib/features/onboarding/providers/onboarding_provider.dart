import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/services/notification_access.dart';
import 'package:holo/core/utils/model_end.dart' show speechModelEnded;
import 'package:holo/features/settings/providers/settings_provider.dart';

import 'onboarding_state.dart';
import 'phone_setup.dart';

export 'onboarding_state.dart';
export 'phone_setup.dart' show AiPlace;

/// Runtime permissions behind a seam, so tests don't need the plugin.
abstract class OnboardingPermissions {
  Future<PermissionStatus> status(Permission p);
  Future<PermissionStatus> request(Permission p);
  Future<bool> openSettings();
}

class _PluginPermissions implements OnboardingPermissions {
  const _PluginPermissions();
  @override
  Future<PermissionStatus> status(Permission p) => p.status;
  @override
  Future<PermissionStatus> request(Permission p) => p.request();
  @override
  Future<bool> openSettings() => openAppSettings();
}

final onboardingPermissionsProvider = Provider<OnboardingPermissions>((ref) => const _PluginPermissions());

class OnboardingNotifier extends StateNotifier<OnboardingState> {
  OnboardingNotifier(this._ref) : super(OnboardingState(phonePicks: defaultPhonePicks()));

  final Ref _ref;

  /// Reads consent and the saved settings. On a replay, keys, region and
  /// provider picks start from what is saved, so nothing is wiped.
  Future<void> init({required bool replay}) async {
    final prefs = await SharedPreferences.getInstance();
    final agreed = prefs.getBool(PrefKeys.dataUseConsent) == true;
    final at = DateTime.tryParse(prefs.getString(PrefKeys.dataUseConsentAt) ?? '');
    SettingsState? s;
    try {
      s = await _ref.read(settingsProvider.future);
    } catch (_) {
      s = null;
    }
    if (!mounted) return;
    final voice = s != null && s.voiceProvider.speech ? s.voiceProvider : ApiProvider.gemini;
    final text = s != null && s.textProvider.text ? s.textProvider : ApiProvider.gemini;
    // Where AI runs: asked only where the phone can run phone AI. A replay
    // starts on where it runs now; a first run on In the cloud.
    final phoneAi = await _phoneAiSupported();
    final AiPlace? placeNow = phoneAi ? await _ref.read(phoneSetupProvider).loadPlace() : null;
    if (!mounted) return;
    state = state.copyWith(
      phoneAi: phoneAi,
      place: phoneAi ? (replay ? placeNow : AiPlace.cloud) : null,
      initialPlace: placeNow,
      replay: replay,
      consentOnFile: replay && agreed ? (at ?? DateTime.now()) : null,
      voice: replay ? voice : null,
      text: replay ? text : null,
      initialVoice: voice,
      initialText: text,
      bedrockRegion: s?.bedrockRegion,
      keys: replay && s != null
          ? {
              for (final p in ApiProvider.keyed)
                if (s.apiKeyFor(p).isNotEmpty) p: KeyEntry(value: s.apiKeyFor(p)),
            }
          : null,
    );
    await refreshPermissions();
  }

  Future<bool> _phoneAiSupported() async {
    try {
      return await _ref.read(phoneAiSupportProvider.future);
    } catch (e) {
      // Can't tell (no platform answer): setup as without phone AI.
      debugPrint('Onboarding: phone AI support unknown: $e');
      return false;
    }
  }

  void _go(OnboardingStep step, {bool forward = true, int? keyIndex}) {
    state = state.copyWith(step: step, forward: forward, keyIndex: keyIndex);
  }

  /// Primary "continue" of the current step. [from] is the step the caller
  /// belongs to ([keyIndex] its key page); a call from a page that is no
  /// longer current is ignored, so a Continue landing after the auto-advance
  /// can't move two steps. Without [from] it always moves (tests).
  void next({OnboardingStep? from, int? keyIndex}) {
    final s = state;
    if (from != null && (s.step != from || (keyIndex != null && s.keyIndex != keyIndex))) return;
    switch (s.step) {
      case OnboardingStep.intro:
        _go(s.phoneAi ? OnboardingStep.where : OnboardingStep.dataUse);
      case OnboardingStep.where:
        final place = s.place;
        if (place == null) return;
        // Saved now, so a later Skip keeps it.
        state = s.copyWith(placeChosen: true);
        unawaited(_savePlace());
        _go(place == AiPlace.cloud ? OnboardingStep.dataUse : OnboardingStep.download);
      case OnboardingStep.download:
        _go(s.place == AiPlace.phone ? OnboardingStep.mic : OnboardingStep.dataUse);
      case OnboardingStep.dataUse:
        // Replay with consent on file: the step is read-only.
        _go(OnboardingStep.ai);
      case OnboardingStep.ai:
        // Continue saves the defaults shown, so a later Skip keeps them.
        state = s.copyWith(aiChosen: true);
        unawaited(_applyProviders());
        _go(OnboardingStep.key, keyIndex: 0);
      case OnboardingStep.key:
        if (s.keyIndex < s.keyProviders.length - 1) {
          _go(OnboardingStep.key, keyIndex: s.keyIndex + 1);
        } else {
          _go(OnboardingStep.mic);
        }
      case OnboardingStep.mic:
        _go(OnboardingStep.notif);
      case OnboardingStep.notif:
        _go(OnboardingStep.done);
      case OnboardingStep.done:
        break;
    }
  }

  /// Back one step. False on the intro: the route pops (leaves the app on
  /// first run, back to Settings on a replay), as in v1.
  bool back() {
    final s = state;
    switch (s.step) {
      case OnboardingStep.intro:
        return false;
      case OnboardingStep.dataUse:
        if (s.declined) {
          reviewAgain();
        } else if (s.phoneAi) {
          _go(s.onPhone ? OnboardingStep.download : OnboardingStep.where, forward: false);
        } else {
          _go(OnboardingStep.intro, forward: false);
        }
      case OnboardingStep.where:
        _go(OnboardingStep.intro, forward: false);
      case OnboardingStep.download:
        _go(OnboardingStep.where, forward: false);
      case OnboardingStep.ai:
        _go(OnboardingStep.dataUse, forward: false);
      case OnboardingStep.key:
        if (s.keyIndex > 0) {
          _go(OnboardingStep.key, forward: false, keyIndex: s.keyIndex - 1);
        } else {
          _go(OnboardingStep.ai, forward: false);
        }
      case OnboardingStep.mic:
        if (s.declined) {
          _go(OnboardingStep.dataUse, forward: false);
        } else if (s.place == AiPlace.phone) {
          _go(OnboardingStep.download, forward: false);
        } else {
          _go(OnboardingStep.key, forward: false, keyIndex: s.keyProviders.length - 1);
        }
      case OnboardingStep.notif:
        _go(OnboardingStep.mic, forward: false);
      case OnboardingStep.done:
        _go(OnboardingStep.notif, forward: false);
    }
    return true;
  }

  Future<void> _saveConsent(bool agreed) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(PrefKeys.dataUseConsent, agreed);
    await prefs.setString(PrefKeys.dataUseConsentAt, DateTime.now().toIso8601String());
  }

  /// "Agree & continue": consent on file (`data_use_consent` = true + time).
  Future<void> agree() async {
    await _saveConsent(true);
    if (!mounted) return;
    state = state.copyWith(declined: false);
    _go(OnboardingStep.ai);
  }

  /// "Decline": record-only mode (D-S9). Stored as false, so transcribe,
  /// summarize and chat ask again later.
  Future<void> decline() async {
    await _saveConsent(false);
    if (!mounted) return;
    state = state.copyWith(declined: true, forward: true);
  }

  void reviewAgain() {
    state = state.copyWith(declined: false, forward: false);
  }

  /// From the declined view: skip the AI and key steps.
  void continueWithoutAi() => _go(OnboardingStep.mic);

  /// A Where choice (saved by Continue).
  void pickPlace(AiPlace place) {
    if (place == state.place) return;
    state = state.copyWith(place: place, keyIndex: 0);
  }

  /// Download step: tick or untick an optional model.
  void togglePhoneModel(PhoneModelPack pack) {
    if (pack.needed) return;
    final picks = {...state.phonePicks};
    if (!picks.remove(pack.id)) picks.add(pack.id);
    state = state.copyWith(phonePicks: picks);
  }

  /// "Download all": every box ticked, SenseVoice too.
  void pickAllPhoneModels() {
    state = state.copyWith(phonePicks: {
      for (final p in phoneModelFacts.packs)
        if (!p.needed) p.id,
    });
  }

  /// Download or Download all was tapped: the step shows the downloads.
  void markDownloadStarted() => state = state.copyWith(downloadStarted: true);

  void pickVoice(ApiProvider p) {
    if (!p.speech || speechModelEnded(voiceModelFor(p))) return;
    state = state.copyWith(voice: p, keyIndex: 0);
  }

  void pickText(ApiProvider p) {
    if (!p.text) return;
    state = state.copyWith(text: p, keyIndex: 0);
  }

  void _putKey(ApiProvider p, KeyEntry e) {
    state = state.copyWith(keys: {...state.keys, p: e});
  }

  void setKey(ApiProvider p, String value) {
    final e = state.keyFor(p);
    if (e.value == value && e.phase != KeyPhase.failed) return;
    _putKey(p, e.copyWith(value: value, phase: KeyPhase.idle, clearMessage: true));
  }

  void toggleShown(ApiProvider p) {
    final e = state.keyFor(p);
    _putKey(p, e.copyWith(shown: !e.shown));
  }

  /// "Change" on the Key works card: back to the field, key kept.
  void changeKey(ApiProvider p) {
    _putKey(p, state.keyFor(p).copyWith(phase: KeyPhase.idle, clearMessage: true));
  }

  void setRegion(String region) {
    if (region == state.bedrockRegion) return;
    final e = state.keyFor(ApiProvider.bedrock);
    state = state.copyWith(
      bedrockRegion: region,
      // A check in another region says nothing about this one.
      keys: {...state.keys, ApiProvider.bedrock: e.copyWith(phase: KeyPhase.idle, clearMessage: true)},
    );
  }

  /// "Verify key": checking → ok (the key is saved right away, so Skip or
  /// Back never loses it) or failed with the verifier's reason.
  Future<KeyCheckResult?> verify(ApiProvider p) async {
    final e = state.keyFor(p);
    final key = e.value.trim();
    if (key.isEmpty || e.phase == KeyPhase.checking) return null;
    final region = state.bedrockRegion;
    _putKey(p, e.copyWith(phase: KeyPhase.checking, clearMessage: true));
    final result = await _ref.read(keyVerifierProvider).verify(p, key, region: region);
    if (!mounted) return result;
    final now = state.keyFor(p);
    // The key or region changed while checking: this answer is stale.
    if (now.value.trim() != key || (p == ApiProvider.bedrock && state.bedrockRegion != region)) return null;
    if (result.isOk) {
      await _saveKey(p, key);
      if (!mounted) return result;
      _putKey(p, state.keyFor(p).copyWith(phase: KeyPhase.ok, message: result.message, status: result.status));
    } else {
      _putKey(p, now.copyWith(phase: KeyPhase.failed, message: result.message, status: result.status));
    }
    return result;
  }

  /// Offline or the service is down: keep the key without a check.
  Future<void> saveUnchecked(ApiProvider p) async {
    final key = state.keyFor(p).value.trim();
    if (key.isEmpty) return;
    final from = state.step, keyIndex = state.keyIndex;
    await _saveKey(p, key);
    if (!mounted) return;
    next(from: from, keyIndex: keyIndex);
  }

  Future<void> _saveKey(ApiProvider p, String key) async {
    final settings = _ref.read(settingsProvider.notifier);
    await settings.saveApiKey(p.secureStorageKey, key);
    // v1 bug: onboarding never saved the region.
    if (p == ApiProvider.bedrock) await settings.saveApiKey(PrefKeys.bedrockRegion, state.bedrockRegion);
  }

  Future<void> refreshPermissions() async {
    final perms = _ref.read(onboardingPermissionsProvider);
    try {
      final mic = await perms.status(Permission.microphone);
      final notif = await perms.status(Permission.notification);
      // Before Android 13 there is no prompt: only settings can turn them on.
      final notifPrompt = notif.isGranted || await NotificationAccess.canPrompt(notif);
      if (!mounted) return;
      final notifView = PermissionView.fromStatus(notif, asked: state.notif.denied);
      state = state.copyWith(
        mic: PermissionView.fromStatus(mic, asked: state.mic.denied),
        notif: notifPrompt
            ? notifView
            : PermissionView(granted: notifView.granted, denied: notifView.denied, permanentlyDenied: true),
      );
    } catch (_) {
      // No plugin (desktop / tests without the seam): leave as is.
    }
  }

  /// Shows Android's dialog (or opens app settings once it won't show).
  /// Returns true when granted.
  Future<bool> requestPermission({required bool mic}) async {
    final perms = _ref.read(onboardingPermissionsProvider);
    if (!mic) return _requestNotifications(perms);
    final view = state.mic;
    if (view.permanentlyDenied) {
      await perms.openSettings();
      return false;
    }
    final status = await perms.request(Permission.microphone);
    if (!mounted) return false;
    final v = PermissionView.fromStatus(status, asked: true);
    state = state.copyWith(mic: v);
    return v.granted;
  }

  /// The shared Allow ([NotificationAccess.ask]): Android's prompt, or holo's
  /// notification settings when there is none (before Android 13, or after
  /// "Don't allow" twice). Settings opened: the step says to turn them on
  /// there, and coming back re-reads the status.
  Future<bool> _requestNotifications(OnboardingPermissions perms) async {
    final outcome = await NotificationAccess.ask(
      status: () => perms.status(Permission.notification),
      request: () => perms.request(Permission.notification),
    );
    if (!mounted) return false;
    switch (outcome) {
      case NotificationAsk.granted:
        state = state.copyWith(notif: const PermissionView(granted: true));
        return true;
      case NotificationAsk.openedSettings:
        state = state.copyWith(notif: const PermissionView(denied: true, permanentlyDenied: true));
        return false;
      case NotificationAsk.denied:
        final now = await perms.status(Permission.notification);
        if (!mounted) return false;
        state = state.copyWith(notif: PermissionView.fromStatus(now, asked: true));
        return false;
    }
  }

  /// Done: the AI choice becomes the default models (Default folder and the
  /// standard summary style stay as they are), then the first-run flag.
  Future<void> finish() async {
    await _savePlace();
    await _applyProviders();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(PrefKeys.onboardingComplete, true);
  }

  /// Where AI runs, once Where's Continue was tapped. Saving moves the
  /// speech and tag picks (aiPlaceProvider), so a later answer has the AI
  /// step's picks written again. A replay into Both keeps every pick as it
  /// is (Both never changes the picks you already have);
  /// a first setup into Both still starts speech and tags on the phone, as
  /// its next steps (phone models, then a key for summaries and Ask) expect. Never where phone AI can't run: there
  /// aiPlaceProvider's set throws, and setup has no Where step.
  Future<void> _savePlace() async {
    final s = state;
    final place = s.place;
    if (!s.phoneAi || !s.placeChosen || place == null) return;
    if (_savedPlace != place) {
      _savedPlace = place;
      _appliedVoice = null;
      _appliedText = null;
    }
    await _ref.read(phoneSetupProvider).savePlace(place, movePicks: !(s.replay && place == AiPlace.both));
  }

  Future<void> _applyProviders() async {
    final s = state;
    if (s.placeChosen && s.onPhone) return _applyBothText();
    if (!s.aiChosen || s.declined) return;
    final settings = _ref.read(settingsProvider.notifier);
    final voice = s.voice, text = s.text;
    // Replay from the phone to the cloud: speech and tags are written again
    // even when the cloud providers are the ones saved before (the phone
    // had replaced them).
    final fromPhone = s.replay && s.placeChosen && (s.initialPlace?.usesPhone ?? false);
    if (!s.replay) {
      if (_appliedVoice == voice && _appliedText == text) return;
      _appliedVoice = voice;
      _appliedText = text;
      await settings.saveProviderDefaults(voice: voice, text: text);
      return;
    }
    // A replay only rewrites a job whose provider changed, so a model
    // picked later in Settings survives.
    if ((voice != s.initialVoice || fromPhone) && _appliedVoice != voice) {
      _appliedVoice = voice;
      await settings.setVoiceProvider(voice);
      await settings.setTranscriptionModel(voiceModelFor(voice));
    }
    if ((text != s.initialText || fromPhone) && _appliedText != text) {
      _appliedText = text;
      final m = textModelsFor(text);
      await settings.setTextProvider(text);
      await settings.saveModel(PrefKeys.defaultChatModel, m.chat);
      await settings.saveModel(PrefKeys.defaultSummaryModel, m.chat);
      await settings.saveTagModel(m.tag);
    }
  }

  /// Both, AI step answered: summaries, chat and Ask on its cloud provider;
  /// speech and tags stay on the phone. On this phone has no AI step.
  Future<void> _applyBothText() async {
    final s = state;
    if (s.place != AiPlace.both || !s.aiChosen || s.declined) return;
    final text = s.text;
    final unchangedReplay = s.replay && text == s.initialText && s.initialPlace == AiPlace.both;
    if (_appliedText == text || unchangedReplay) return;
    _appliedText = text;
    final settings = _ref.read(settingsProvider.notifier);
    final m = textModelsFor(text);
    await settings.setTextProvider(text);
    await settings.saveModel(PrefKeys.defaultChatModel, m.chat);
    await settings.saveModel(PrefKeys.defaultSummaryModel, m.chat);
  }

  // What was last written, so Continue → Back → Continue doesn't rewrite.
  ApiProvider? _appliedVoice;
  ApiProvider? _appliedText;
  AiPlace? _savedPlace;
}

final onboardingProvider = StateNotifierProvider.autoDispose<OnboardingNotifier, OnboardingState>(
  (ref) => OnboardingNotifier(ref),
);
