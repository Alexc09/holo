// Onboarding's state: the steps, what each step shows and the answers so
// far. The pages read it; only OnboardingNotifier (onboarding_provider.dart,
// which re-exports this file) changes it.

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/utils/constants.dart';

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
