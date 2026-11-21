// Onboarding's state: the steps, what each step shows and the answers so
// far. The pages read it; only OnboardingNotifier (onboarding_provider.dart,
// which re-exports this file) changes it.

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/utils/constants.dart';

import 'phone_setup.dart';

/// The onboarding flow: the bold intro, then six setup steps
/// that share one progress bar (Data use · AI · Key · Microphone ·
/// Notifications · Done). [key] repeats once per distinct provider.
/// On a phone that can run phone AI (PhoneAiSupport) setup asks [where]
/// first, and the phone adds a [download] step (OnboardingState.flow,
/// HANDOFF 6.1 "three branches").
enum OnboardingStep { intro, dataUse, ai, key, mic, notif, done, where, download }

/// Progress-bar labels, one per segment (the intro has no bar), without
/// phone AI.
const onboardingSegments = ['Data use', 'AI', 'Key', 'Microphone', 'Notifications', 'Done'];

/// The Download step's optional models ticked at first: every model the
/// file doesn't mark optional (all but SenseVoice). Needed ones are always
/// in.
Set<String> defaultPhonePicks() => {
      for (final p in phoneModelFacts.packs)
        if (!p.needed && !p.optional) p.id,
    };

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
    this.phoneAi = false,
    this.place,
    this.placeChosen = false,
    this.initialPlace,
    this.phonePicks = const {},
    this.downloadStarted = false,
  });

  /// This phone can run phone AI (PhoneAiSupport): setup asks Where. False
  /// elsewhere, and then setup is exactly 1.1.7's.
  final bool phoneAi;

  /// The Where answer (null without phone AI). In the cloud at first (user
  /// decision 2026-11-21; the design picks Both).
  final AiPlace? place;

  /// Continue was tapped on Where, so the answer is saved even if setup is
  /// skipped after.
  final bool placeChosen;

  /// Replay: where AI ran when the flow opened.
  final AiPlace? initialPlace;

  /// Download step: ids of the optional models ticked.
  final Set<String> phonePicks;

  /// Download or Download all was tapped in this setup.
  final bool downloadStarted;

  /// Speech and tags run on the phone.
  bool get onPhone => place?.usesPhone ?? false;

  /// The models the Download step gets: the needed ones and the ticked
  /// ones, in display order.
  List<PhoneModelPack> get phoneModels => [
        for (final p in phoneModelFacts.packs)
          if (p.needed || phonePicks.contains(p.id)) p,
      ];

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
    bool? phoneAi,
    AiPlace? place,
    bool? placeChosen,
    AiPlace? initialPlace,
    Set<String>? phonePicks,
    bool? downloadStarted,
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
        phoneAi: phoneAi ?? this.phoneAi,
        place: place ?? this.place,
        placeChosen: placeChosen ?? this.placeChosen,
        initialPlace: initialPlace ?? this.initialPlace,
        phonePicks: phonePicks ?? this.phonePicks,
        downloadStarted: downloadStarted ?? this.downloadStarted,
      );

  /// Keys to ask for, in order: one per distinct provider (OpenAI for both
  /// = one key step). Both: speech runs on the phone, so only the
  /// summaries-and-Ask provider's.
  List<ApiProvider> get keyProviders => place == AiPlace.both
      ? [text]
      : voice == text
          ? [voice]
          : [voice, text];

  ApiProvider get keyProvider => keyProviders[keyIndex.clamp(0, keyProviders.length - 1)];

  KeyEntry keyFor(ApiProvider p) => keys[p] ?? const KeyEntry();

  /// "transcripts", "summaries, chat and tags" or both, for a key step
  /// ("summaries and Ask" in Both).
  String jobsFor(ApiProvider p) => place == AiPlace.both
      ? (text == p ? 'summaries and Ask' : '')
      : [
          if (voice == p) 'transcripts',
          if (text == p) 'summaries, chat and tags',
        ].join(' and ');

  /// The setup steps in order, one progress segment each: Data use · AI ·
  /// Key · Microphone · Notifications · Done. With phone AI, Where comes
  /// first; the phone adds Download, and On this phone alone has no Data
  /// use, AI or Key step (nothing leaves the phone): 5, 7 or 8 steps.
  List<OnboardingStep> get flow => [
        if (phoneAi) OnboardingStep.where,
        if (onPhone) OnboardingStep.download,
        if (place != AiPlace.phone) ...[OnboardingStep.dataUse, OnboardingStep.ai, OnboardingStep.key],
        OnboardingStep.mic,
        OnboardingStep.notif,
        OnboardingStep.done,
      ];

  /// Progress-bar labels for [flow].
  List<String> get segments => [
        for (final step in flow)
          switch (step) {
            OnboardingStep.where => 'Where AI runs',
            OnboardingStep.download => 'Download',
            OnboardingStep.dataUse => 'Data use',
            OnboardingStep.ai => 'AI',
            OnboardingStep.key => 'Key',
            OnboardingStep.mic => 'Microphone',
            OnboardingStep.notif => 'Notifications',
            OnboardingStep.done || OnboardingStep.intro => 'Done',
          },
      ];

  /// Progress segment (0 = the first step … the last = Done); -1 on the
  /// intro.
  int get segment => step == OnboardingStep.intro ? -1 : flow.indexOf(step);

  /// Filled length of the progress bar in segments: done segments are full,
  /// the current one is empty, except Done, which fills when you reach it.
  double get progress =>
      step == OnboardingStep.done ? flow.length.toDouble() : segment.clamp(0, flow.length).toDouble();

  bool get showHeader => step != OnboardingStep.intro;
  bool get showBack => step != OnboardingStep.intro && !(step == OnboardingStep.dataUse && declined);
  bool get showSkip =>
      step == OnboardingStep.ai ||
      step == OnboardingStep.key ||
      step == OnboardingStep.mic ||
      step == OnboardingStep.notif ||
      step == OnboardingStep.download;

  /// Identity of the visible page, so the stage pushes on every change
  /// (each key step and the declined view are pages of their own).
  String get pageId => switch (step) {
        OnboardingStep.key => 'key-$keyIndex',
        OnboardingStep.dataUse when declined => 'dataUse-declined',
        _ => step.name,
      };
}
