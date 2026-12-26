// The Transcript tab's phone-AI parts (1.1.8),
// each watching only what it shows:
// - [PhoneTranscribeCard]: the Transcribe card when speech runs on the
//   phone ("Free: runs on this phone"), when AI runs on this phone only and
//   the speech models aren't here (Download), and in Phone and cloud while
//   they aren't, where the cloud model runs (its name and estimate);
// - [PhoneTranscriptNote]: over the transcript, where it was made
//   ("X-ASR · on this phone · Free", plus a line when speaker detection
//   failed there), or the language-miss card.
// In the cloud with nothing made on the phone (every 1.1.7 recording) both
// show what the tab showed before.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/api_provider.dart';
import '../../../core/config/app_text.dart';
import '../../../core/config/phone_model_facts.dart';
import '../../../core/services/key_health.dart' show hasKeyProvider;
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/model_end.dart' show speechModelEnded;
import '../../../core/utils/pricing.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/rich_select.dart' show aboutCostSentence;
import '../../local_ai/providers/local_ai_settings_provider.dart';
import '../../local_ai/providers/local_models_provider.dart';
import '../../local_ai/providers/local_notes.dart';
import '../../local_ai/services/local_ai.dart' show isLocalTranscriptionModel;
import '../../settings/providers/settings_provider.dart';
import '../../settings/screens/phone/local_model_lines.dart'
    show downloadSpeechModels, localPickMissing, localSpeechPacks, openLocalInference;
import '../providers/phone_ai_view.dart';
import '../providers/recording_page_providers.dart';
import '../providers/transcription_provider.dart' show transcriptProvider;
import 'cloud_lock.dart';
import 'local_recording_notes.dart';
import 'transcript_states.dart';

/// "less than $0.01" / "about $0.14" for [durationMs] of audio on [model].
String transcriptionEstimate(int durationMs, String model) {
  final s = aboutCostSentence(ApiPricing.calculateTranscriptionCost(durationMs ~/ 1000, model: model), '').trim();
  return s.isEmpty ? s : s[0].toLowerCase() + s.substring(1);
}

ApiProvider _providerOf(String model) => ApiProvider.fromId(ApiPricing.getProvider(model)) ?? ApiProvider.openai;

/// The Transcribe card of a recording not transcribed yet. [cloud] is the
/// page's own card (the picked cloud model and its estimate).
class PhoneTranscribeCard extends ConsumerWidget {
  const PhoneTranscribeCard({super.key, required this.recordingId, required this.cloud});

  final String recordingId;
  final TranscribeCta cloud;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    switch (ref.watch(speechPlaceProvider)) {
      case JobPlace.phone:
        return TranscribeCta(
          providerLabel: cloud.providerLabel,
          modelLabel: cloud.modelLabel,
          estimate: null,
          onTranscribe: cloud.onTranscribe,
          onPickModel: cloud.onPickModel,
          phoneModel: ref.watch(localSpeechModelNameProvider),
          phoneSpeakers: ref.watch(localAiSettingsProvider.select((s) => s?.speakersOn)) ?? true,
        );
      case JobPlace.none:
        return const _PhoneSpeechMissing();
      case JobPlace.cloud:
        final pick = ref.watch(settingsProvider.select((s) => s.valueOrNull?.defaultTranscriptionModel));
        if (!isLocalTranscriptionModel(pick)) {
          if (pick == null || !speechModelEnded(pick)) return cloud;
          return TranscribeCta(
            providerLabel: cloud.providerLabel,
            modelLabel: cloud.modelLabel,
            estimate: null,
            onTranscribe: cloud.onTranscribe,
            onPickModel: cloud.onPickModel,
            hasEnded: true,
          );
        }
        // A phone pick while AI runs in the cloud (a restored backup): the
        // remembered cloud model runs, so the card names it and its cost.
        final model = ref.watch(cloudSpeechModelProvider).valueOrNull ?? AppConstants.defaultTranscriptionModel;
        final durationMs = ref.watch(recordingProvider(recordingId).select((r) => r.valueOrNull?.durationMs));
        final info = AppConstants.transcriptionModels.where((m) => m.id == model).firstOrNull;
        return TranscribeCta(
          providerLabel: info?.providerLabel ?? _providerOf(model).label,
          modelLabel: info?.displayName ?? model,
          estimate: durationMs == null
              ? null
              : aboutCostSentence(
                  ApiPricing.calculateTranscriptionCost(durationMs ~/ 1000, model: model), 'for this recording'),
          onTranscribe: cloud.onTranscribe,
          onPickModel: cloud.onPickModel,
          hasEnded: speechModelEnded(model),
        );
    }
  }
}

/// AI on this phone only without the speech models: the Transcribe card
/// says so, with the download's progress.
class _PhoneSpeechMissing extends ConsumerWidget {
  const _PhoneSpeechMissing();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asr = ref.watch(localAiSettingsProvider.select((s) => s?.asrModel)) ?? LocalAsrModel.xasr;
    final packs = localSpeechPacks(asr);
    final (line, busy) = ref.watch(localModelsProvider.select((m) {
      // The one still coming (Silero VAD is tiny; the speech model is what waits).
      final speechPack = phoneModelFacts.pack(speechPackIdOf(asr) ?? '');
      final waiting = [
        ?speechPack,
        ...packs.where((p) => p != speechPack),
      ].where((p) => !m.isReady(p)).firstOrNull;
      // Speech is here but speaker detection isn't: phone transcription
      // needs both, so the line says so ("Download speaker detection first").
      final missing = localPickMissing(m, packs) == AppText.phoneSpeakersFirst ? _speakersLine : _missingLine;
      if (waiting == null) return (missing, false);
      final status = m.status(waiting);
      return switch (status.phase) {
        LocalModelPhase.downloading || LocalModelPhase.checking => (
            '${waiting.name} is downloading · ${(status.fraction * 100).floor()}%. $_onceHere',
            true
          ),
        LocalModelPhase.waitingForWifi => ('${waiting.name} is waiting for Wi-Fi. $_onceHere', true),
        LocalModelPhase.paused => ('${waiting.name} is paused. $_onceHere', true),
        _ => (missing, false),
      };
    }));
    return PhoneSpeechMissingCard(
      line: line,
      busy: busy,
      onTap: () => busy ? openLocalInference(context) : downloadSpeechModels(context, ref),
    );
  }

  static const _missingLine =
      'Speech to text on this phone isn’t downloaded yet. Download it once, then every transcript is free.';
  static const _onceHere = 'Transcribe once it’s on this phone: it’s free.';
  static String get _speakersLine => '${AppText.phoneSpeakersFirst}. $_onceHere';
}

/// Over the transcript: where it was made, or (a phone transcript the
/// phone couldn't understand) the language-miss card; under it, why speakers
/// or names are missing. Nothing else for a recording never made on the phone. A transcript with no lines shows
/// No speech found instead (transcript_tab.dart).
class PhoneTranscriptNote extends ConsumerWidget {
  const PhoneTranscriptNote({super.key, required this.recordingId, required this.onCloud});

  final String recordingId;

  /// Re-transcribe in the cloud, from the card's button; null: not now.
  final ValueChanged<BuildContext>? onCloud;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = ref.watch(recordingPhoneWorkProvider(recordingId)).valueOrNull;
    final missed =
        ref.watch(localNotesProvider.select((m) => m[recordingId]?.contains(LocalNote.littleSpeech))) ?? false;
    if (missed && (work?.transcribedOnPhone ?? false)) return _LanguageMiss(recordingId: recordingId, onCloud: onCloud);
    final voicesMissed =
        ref.watch(localNotesProvider.select((m) => m[recordingId]?.contains(LocalNote.voicesMissed))) ?? false;
    Widget? line;
    String? note;
    if (work?.transcribedOnPhone ?? false) {
      line = PhoneSourceLine(text: '${ref.watch(recordingSpeechModelNameProvider(recordingId))} · on this phone', free: true);
      // Speaker detection failed on the phone: say why it's one speaker.
      final noSpeakers =
          ref.watch(localNotesProvider.select((m) => m[recordingId]?.contains(LocalNote.speakersMissed))) ?? false;
      if (noSpeakers) note = AppText.phoneSpeakersMissed;
    } else if (work?.cloudAfterPhone case final after?) {
      line = PhoneSourceLine(
        text: '${transcriptionModelName(after.model)} · ${ApiPricing.formatCost(after.cost)}',
        cloud: true,
      );
    }
    // The picked people couldn't be looked for in all of it: say why names
    // are missing, while any is.
    if (voicesMissed &&
        ref.watch(transcriptProvider(recordingId)
            .select((t) => t.valueOrNull?.segments.any((s) => !TranscriptContext.isNamed(s)) ?? false))) {
      note ??= AppText.voiceNamesMissed;
    }
    if (line == null && note == null) return const SizedBox.shrink();
    final h = context.holo;
    return Padding(
      key: const ValueKey('phone-source-line'),
      padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s1, HoloSpace.s1, 0),
      child: note == null
          ? line
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?line,
                Padding(
                  padding: const EdgeInsets.only(top: HoloSpace.s1),
                  child: Text(
                    note,
                    key: const ValueKey('transcript-missed-note'),
                    style: h.textStyles.caption.copyWith(color: h.textMuted),
                  ),
                ),
              ],
            ),
    );
  }
}

class _LanguageMiss extends ConsumerWidget {
  const _LanguageMiss({required this.recordingId, required this.onCloud});
  final String recordingId;
  final ValueChanged<BuildContext>? onCloud;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final senseVoice = phoneModelFacts.pack(speechPackIdOf(LocalAsrModel.senseVoice) ?? '');
    final hasSenseVoice = senseVoice == null || ref.watch(localModelsProvider.select((m) => m.isReady(senseVoice)));
    final VoidCallback? getSenseVoice = hasSenseVoice ? null : () => openLocalInference(context);
    // AI on this phone only: the cloud is never offered.
    if (ref.watch(aiPlaceProvider) == AiPlace.phone) {
      return LanguageMissCard(onGetSenseVoice: getSenseVoice, onChangePlace: () => changeWhereAiRuns(context));
    }
    final cloud = ref.watch(cloudSpeechModelProvider).valueOrNull ?? AppConstants.defaultTranscriptionModel;
    final durationMs = ref.watch(recordingProvider(recordingId).select((r) => r.valueOrNull?.durationMs)) ?? 0;
    return LanguageMissCard(
      cloudLine: '${transcriptionModelName(cloud)} · ${transcriptionEstimate(durationMs, cloud)}',
      needsKey: !ref.watch(hasKeyProvider(_providerOf(cloud))),
      onCloud: onCloud,
      onGetSenseVoice: getSenseVoice,
    );
  }
}
