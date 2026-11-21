import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/services/notification_access.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';

/// The onboarding flow: the bold intro, then six setup steps
/// that share one progress bar (Data use · AI · Key · Microphone ·
/// Notifications · Done). [key] repeats once per distinct provider.
enum OnboardingStep { intro, dataUse, ai, key, mic, notif, done }

/// Progress-bar labels, one per segment (the intro has no bar).
const onboardingSegments = ['Data use', 'AI', 'Key', 'Microphone', 'Notifications', 'Done'];

/// Where a pasted key stands on its key step.
enum KeyPhase { idle, checking, ok, failed }

@immutable
class KeyEntry {
  final String value;
  final KeyPhase phase;

  /// The verifier's sentence (red reason when [phase] is failed).
  final String? message;

  /// Why it failed; network/unavailable mean the key may still be fine.
  final KeyCheckStatus? status;

  /// Field shows the key in clear text.
  final bool shown;

  const KeyEntry({
    this.value = '',
    this.phase = KeyPhase.idle,
    this.message,
    this.status,
    this.shown = false,
  });

  /// The check failed for a reason that says nothing about the key itself.
  bool get mayStillWork =>
      phase == KeyPhase.failed &&
      (status == KeyCheckStatus.network || status == KeyCheckStatus.unavailable);

  KeyEntry copyWith({
    String? value,
    KeyPhase? phase,
    String? message,
    KeyCheckStatus? status,
    bool? shown,
    bool clearMessage = false,
  }) =>
      KeyEntry(
        value: value ?? this.value,
        phase: phase ?? this.phase,
        message: clearMessage ? null : (message ?? this.message),
        status: clearMessage ? null : (status ?? this.status),
        shown: shown ?? this.shown,
      );
}

/// A runtime permission as the primer pages see it.
@immutable
class PermissionView {
  final bool granted;

  /// The user said no at least once in this flow.
  final bool denied;

  /// Android won't show its dialog again; only app settings can grant it.
  final bool permanentlyDenied;

  const PermissionView({this.granted = false, this.denied = false, this.permanentlyDenied = false});

  static PermissionView fromStatus(PermissionStatus s, {bool asked = false}) => PermissionView(
        granted: s.isGranted || s.isLimited || s.isProvisional,
        denied: asked && !(s.isGranted || s.isLimited || s.isProvisional),
        permanentlyDenied: s.isPermanentlyDenied || s.isRestricted,
      );
}

/// Long display names ("AWS Bedrock", "Google Gemini").
String providerName(ApiProvider p) => p.longLabel;

/// Speech-to-text choices, in the order shown (Google Gemini · OpenAI ·
/// Meta): Gemini first since 1.1.2, OpenAI's transcription ends Feb 2027.
List<ApiProvider> get voiceProviders => [
      ApiProvider.gemini,
      for (final p in ApiProvider.speechProviders)
        if (p != ApiProvider.gemini) p,
    ];

/// Summaries / chat / tags choices (OpenAI · Anthropic · Google Gemini ·
/// OpenRouter · AWS Bedrock · Meta). OpenRouter never does speech to text.
List<ApiProvider> get textProviders => ApiProvider.textProviders;

/// Transcription model saved when [p] does speech to text (P1's defaults).
String voiceModelFor(ApiProvider p) => AppConstants.defaultTranscriptionModelFor(p);

/// Chat/summary and tag models saved when [p] does summaries, chat and tags
/// (P1's defaults: the cheapest tier, D-S11).
({String chat, String tag}) textModelsFor(ApiProvider p) =>
    (chat: AppConstants.defaultTextModelFor(p), tag: AppConstants.defaultTagModelFor(p));

class OnboardingState {
  final OnboardingStep step;

  /// Direction of the last move: true = forward (page pushes in from the
  /// right), false = back.
  final bool forward;

  /// Started again from Settings › Show onboarding again.
  final bool replay;

  /// Tapped Decline on the data-use step (record-only mode, D-S9).
  final bool declined;

  /// Consent already on file when the flow opened (replay: read-only step).
  final DateTime? consentOnFile;

  final ApiProvider voice;
  final ApiProvider text;

  /// The AI step was answered (the shown defaults count as picked).
  final bool aiChosen;
  final int keyIndex;
  final Map<ApiProvider, KeyEntry> keys;
  final String bedrockRegion;
  final PermissionView mic;
  final PermissionView notif;

  /// Providers derived from the saved defaults when the flow opened; on a
  /// replay the defaults are only rewritten when the pick changed.
  final ApiProvider initialVoice;
  final ApiProvider initialText;

  const OnboardingState({
    this.step = OnboardingStep.intro,
    this.forward = true,
    this.replay = false,
    this.declined = false,
    this.consentOnFile,
    this.voice = ApiProvider.gemini,
    this.text = ApiProvider.gemini,
    this.aiChosen = false,
    this.keyIndex = 0,
    this.keys = const {},
    this.bedrockRegion = ApiConfig.defaultBedrockRegion,
    this.mic = const PermissionView(),
    this.notif = const PermissionView(),
    this.initialVoice = ApiProvider.gemini,
    this.initialText = ApiProvider.gemini,
  });

  OnboardingState copyWith({
    OnboardingStep? step,
    bool? forward,
    bool? replay,
    bool? declined,
    DateTime? consentOnFile,
    ApiProvider? voice,
    ApiProvider? text,
    bool? aiChosen,
    int? keyIndex,
    Map<ApiProvider, KeyEntry>? keys,
    String? bedrockRegion,
    PermissionView? mic,
    PermissionView? notif,
    ApiProvider? initialVoice,
    ApiProvider? initialText,
  }) =>
      OnboardingState(
        step: step ?? this.step,
        forward: forward ?? this.forward,
        replay: replay ?? this.replay,
        declined: declined ?? this.declined,
        consentOnFile: consentOnFile ?? this.consentOnFile,
        voice: voice ?? this.voice,
        text: text ?? this.text,
        aiChosen: aiChosen ?? this.aiChosen,
        keyIndex: keyIndex ?? this.keyIndex,
        keys: keys ?? this.keys,
        bedrockRegion: bedrockRegion ?? this.bedrockRegion,
        mic: mic ?? this.mic,
        notif: notif ?? this.notif,
        initialVoice: initialVoice ?? this.initialVoice,
        initialText: initialText ?? this.initialText,
      );

  /// Keys to ask for, in order: one per distinct provider (OpenAI for both
  /// = one key step).
  List<ApiProvider> get keyProviders => voice == text ? [voice] : [voice, text];

  ApiProvider get keyProvider => keyProviders[keyIndex.clamp(0, keyProviders.length - 1)];

  KeyEntry keyFor(ApiProvider p) => keys[p] ?? const KeyEntry();

  /// "transcripts", "summaries, chat and tags" or both, for a key step.
  String jobsFor(ApiProvider p) => [
        if (voice == p) 'transcripts',
        if (text == p) 'summaries, chat and tags',
      ].join(' and ');

  /// Progress segment (0 = Data use … 5 = Done); -1 on the intro.
  int get segment => switch (step) {
        OnboardingStep.intro => -1,
        OnboardingStep.dataUse => 0,
        OnboardingStep.ai => 1,
        OnboardingStep.key => 2,
        OnboardingStep.mic => 3,
        OnboardingStep.notif => 4,
        OnboardingStep.done => 5,
      };

  /// Filled length of the progress bar in segments: done segments are full,
  /// the current one is empty, except Done, which fills when you reach it.
  double get progress => step == OnboardingStep.done ? 6 : segment.clamp(0, 6).toDouble();

  bool get showHeader => step != OnboardingStep.intro;
  bool get showBack => step != OnboardingStep.intro && !(step == OnboardingStep.dataUse && declined);
  bool get showSkip =>
      step == OnboardingStep.ai ||
      step == OnboardingStep.key ||
      step == OnboardingStep.mic ||
      step == OnboardingStep.notif;

  /// Identity of the visible page, so the stage pushes on every change
  /// (each key step and the declined view are pages of their own).
  String get pageId => switch (step) {
        OnboardingStep.key => 'key-$keyIndex',
        OnboardingStep.dataUse when declined => 'dataUse-declined',
        _ => step.name,
      };
}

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
  OnboardingNotifier(this._ref) : super(const OnboardingState());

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
    state = state.copyWith(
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
        _go(OnboardingStep.dataUse);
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
        } else {
          _go(OnboardingStep.intro, forward: false);
        }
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

  void pickVoice(ApiProvider p) {
    if (!p.speech) return;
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
    await _applyProviders();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(PrefKeys.onboardingComplete, true);
  }

  Future<void> _applyProviders() async {
    final s = state;
    if (!s.aiChosen || s.declined) return;
    final settings = _ref.read(settingsProvider.notifier);
    final voice = s.voice, text = s.text;
    if (!s.replay) {
      if (_appliedVoice == voice && _appliedText == text) return;
      _appliedVoice = voice;
      _appliedText = text;
      await settings.saveProviderDefaults(voice: voice, text: text);
      return;
    }
    // A replay only rewrites a job whose provider changed, so a model
    // picked later in Settings survives.
    if (voice != s.initialVoice && _appliedVoice != voice) {
      _appliedVoice = voice;
      await settings.setVoiceProvider(voice);
      await settings.setTranscriptionModel(voiceModelFor(voice));
    }
    if (text != s.initialText && _appliedText != text) {
      _appliedText = text;
      final m = textModelsFor(text);
      await settings.setTextProvider(text);
      await settings.saveModel(PrefKeys.defaultChatModel, m.chat);
      await settings.saveModel(PrefKeys.defaultSummaryModel, m.chat);
      await settings.saveTagModel(m.tag);
    }
  }

  // What was last written, so Continue → Back → Continue doesn't rewrite.
  ApiProvider? _appliedVoice;
  ApiProvider? _appliedText;
}

final onboardingProvider = StateNotifierProvider.autoDispose<OnboardingNotifier, OnboardingState>(
  (ref) => OnboardingNotifier(ref),
);
