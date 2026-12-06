// Settings › Models & defaults on a phone that can run phone AI (1.1.8,
// HANDOFF 6.8): Where AI runs at the top, the phone's models first in the
// Transcription, Summaries and Tagging menus in every mode (greyed "Not
// downloaded" until they're on the phone; a pick the mode doesn't allow
// widens it to Both, services/model_pick.dart), the note under a phone pick
// that isn't ready, and "Chat and Ask · AI runs on this phone only" with
// Switch to Both in place of the Chat menu On this phone only. On other
// phones Models & defaults is 1.1.7's and none of this is built.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/config/api_provider.dart';
import '../../../../core/config/app_text.dart';
import '../../../../core/config/phone_model_facts.dart';
import '../../../../core/theme/holo_theme_ext.dart';
import '../../../../core/utils/constants.dart';
import '../../../../core/widgets/glass_toasts.dart';
import '../../../../core/widgets/holo_icon.dart';
import '../../../../core/widgets/rich_select.dart';
import '../../../local_ai/providers/ai_place.dart';
import '../../../local_ai/providers/local_ai_settings_provider.dart';
import '../../../local_ai/providers/local_models_provider.dart';
import '../../../local_ai/services/local_ai.dart'
    show isLocalTextModel, localSummaryModelOf, localTagModelOf, localTextPackFor, localTextPackOrDefault;
import '../../services/model_pick.dart' show phoneSpeechMenuId, switchToBoth;
import '../../widgets/settings_kit.dart';
import 'local_model_lines.dart';

export '../../services/model_pick.dart' show phoneSpeechMenuId, phoneSpeechOfMenuId;

/// The phone's models for a menu, by their names: Transcription lists each
/// phone speech model ("X-ASR", "SenseVoice"), Tagging each local text model
/// (phone_models.json `textModels`: "Qwen3.5 0.8B (fine-tuned)", the
/// default, then "LFM2.5 1.2B"). Each line says what it's for, or why it
/// can't be picked yet ("Not downloaded", "Downloading 42%";
/// [phoneModelMissing]).
List<AIModel> phoneMenuModels(LocalModelsState state, {required bool speech}) {
  final facts = phoneModelFacts;
  if (speech) {
    return [
      for (final sm in facts.speechModels)
        for (final asr in LocalAsrModel.values)
          if (asr.name == sm.id)
            AIModel(
              id: phoneSpeechMenuId(asr),
              displayName: sm.name,
              provider: ApiProvider.local.id,
              creature: facts.pack(sm.packId)?.creature ?? ModelCreature.parrot,
              strength: phoneModelMissing(state, AppConstants.transcriptionModelLocal, asr: asr) ??
                  facts.pack(sm.packId)?.purpose ??
                  sm.description,
            ),
    ];
  }
  return [
    for (final tm in facts.textModels)
      if (localTagModelOf(tm.id) case final id?) _textMenuModel(state, tm, id, tm.name),
  ];
}

AIModel _textMenuModel(LocalModelsState state, PhoneTextModel tm, String id, String name) {
  final pack = phoneModelFacts.pack(tm.packId);
  return AIModel(
    id: id,
    displayName: name,
    provider: ApiProvider.local.id,
    creature: pack?.creature ?? ModelCreature.hummingbird,
    strength: phoneModelMissing(state, id) ?? (tm.description.isEmpty ? pack?.purpose : tm.description),
  );
}

/// The Summaries menu's local models, one per local text model ("Qwen3.5
/// 0.8B (fine-tuned) · on this phone", AppConstants.roughNotesModelQwen;
/// then LFM2.5 1.2B's): each can be picked once its pack is on the phone.
List<AIModel> phoneSummaryMenuModels(LocalModelsState state) => [
      for (final tm in phoneModelFacts.textModels)
        if (localSummaryModelOf(tm.id) case final id?) _textMenuModel(state, tm, id, '${tm.name} · on this phone'),
    ];

/// The default local text model's line in the Summaries menu
/// ([phoneSummaryMenuModels]' first); null without a text model.
AIModel? phoneSummaryMenuModel(LocalModelsState state) => phoneSummaryMenuModels(state).firstOrNull;

/// Why a phone menu model can't be picked ([localPickMissing]), or null.
/// [asr]: the speech model behind "On this phone". A local tags or summary
/// pick needs its own local text model's pack.
String? phoneModelMissing(LocalModelsState state, String modelId, {LocalAsrModel? asr}) {
  if (isLocalTextModel(modelId)) return localPickMissing(state, [?localTextPackFor(modelId)]);
  return localPickMissing(state, localSpeechPacks(asr ?? LocalAsrModel.xasr));
}

/// Whether a model menu may pick the phone model [modelId]: only once holo
/// has read which models are on the phone and all it needs are there.
/// [phoneModelMissing] says nothing while that read runs (no flash of "Not
/// downloaded"), but a pick then would take a model that may not be there.
bool phoneModelPickable(LocalModelsState state, String modelId, {LocalAsrModel? asr}) =>
    state.loaded && phoneModelMissing(state, modelId, asr: asr) == null;

/// Where AI runs: On this phone / In the cloud / Both. On this phone and In
/// the cloud move the speech and tag picks with them; Both keeps every pick
/// ([AiPlaceNotifier.set]).
class WhereAiRunsField extends ConsumerWidget {
  const WhereAiRunsField({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final place = ref.watch(aiPlaceProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // No field label: the Where AI runs heading above names it; the
        // screen reader still says it (semanticLabel).
        RichSelect<AiPlace>(
          key: const ValueKey('where-ai-runs'),
          title: 'Where AI runs',
          semanticLabel: 'Where AI runs',
          value: place,
          items: [
            RichSelectItem(
              value: AiPlace.phone,
              label: AiPlace.phone.label,
              sub: AppText.wherePhoneSub,
              icon: HoloIcons.lock,
            ),
            RichSelectItem(
              value: AiPlace.cloud,
              label: AiPlace.cloud.label,
              sub: 'Everything, including summaries and Ask.',
              icon: HoloIcons.globe,
            ),
            RichSelectItem(
              value: AiPlace.both,
              label: AiPlace.both.label,
              sub: AppText.whereBothSub,
              icon: HoloIcons.merge,
            ),
          ],
          onChanged: (p) {
            if (p == place) return;
            unawaited(ref.read(aiPlaceProvider.notifier).set(p, movePicks: p != AiPlace.both));
            showHoloToast(context, 'Saved', kind: ToastKind.success, sub: 'Where AI runs · ${p.label}');
          },
        ),
        const FieldNote('Phone models and their settings are in Settings › Local inference.'),
      ],
    );
  }
}

/// Under a phone model in Models & defaults until it's on the phone:
/// "Speech models not downloaded yet" / "Tags model not downloaded yet" /
/// "Summary model not downloaded yet" [Download], or the download's
/// progress [Show]. A failed or paused download says what its row in Local
/// inference says ("Qwen3.5 0.8B (fine-tuned) · 890 MB · Download failed
/// (…)", [localModelLine]) [Resume], which carries on its partial file
/// (Download when there is none).
class LocalModelsNote extends ConsumerWidget {
  const LocalModelsNote({super.key, this.tags = false, this.summary = false, this.model});

  /// A local text model (Tags and gists) instead of the speech models
  /// (Transcription).
  final bool tags;

  /// With [tags]: the pick whose local text model this is about (a tags or
  /// summary id); null: the default one.
  final String? model;

  /// With [tags]: the same model under the Summaries menu, named as the
  /// summary model there (QA8e, 2026-11-25).
  final bool summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(localModelsProvider);
    final asr = ref.watch(localAiSettingsProvider.select((s) => s?.asrModel ?? LocalAsrModel.xasr));
    final packs = tags ? [?localTextPackOrDefault(model)] : localSpeechPacks(asr);
    if (!state.loaded || packs.every(state.isReady)) return const SizedBox.shrink();
    final h = context.holo;
    final p = state.progress(packs);
    final what = summary ? 'summary model' : (tags ? 'tags model' : 'speech models');
    final title = summary ? 'Summary model' : (tags ? 'Tags model' : 'Speech models');
    final active = p.phase == LocalProgressPhase.downloading || p.phase == LocalProgressPhase.waitingForWifi;
    // One failed or paused model: its own line from Local inference.
    String? stoppedLine(List<PhoneModelPack> stopped) => stopped.length == 1
        ? '${stopped.single.name} · ${localModelLine(stopped.single, state.status(stopped.single))}'
        : null;
    final line = switch (p.phase) {
      LocalProgressPhase.waitingForWifi => '$title: waiting for Wi-Fi',
      LocalProgressPhase.downloading => 'Downloading $what · ${(p.fraction * 100).floor()}%',
      LocalProgressPhase.failed => stoppedLine(p.failed) ?? '$title: download failed',
      LocalProgressPhase.paused => stoppedLine(p.paused) ?? '$title: paused',
      _ => '$title not downloaded yet',
    };
    // Resume, as in Local inference: a paused download, or a failed one
    // with a partial file to carry on.
    final resume = p.phase == LocalProgressPhase.paused ||
        (p.phase == LocalProgressPhase.failed && p.failed.any((x) => state.status(x).doneBytes > 0));
    final failed = p.phase == LocalProgressPhase.failed;
    return Padding(
      padding: const EdgeInsets.only(top: HoloSpace.s1),
      child: Row(
        children: [
          Expanded(
            child: Text(
              line,
              key: const ValueKey('local-models-note-line'),
              style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400, color: failed ? h.danger : null),
            ),
          ),
          HoloButton(
            label: active ? 'Show' : (resume ? 'Resume' : 'Download'),
            kind: HoloButtonKind.text,
            minHeight: HoloSpace.touchTargetMin,
            onTap: active ? () => openLocalInference(context) : () => downloadLocalModels(context, ref, packs),
          ),
        ],
      ),
    );
  }
}

/// In place of the Chat menu while AI runs on this phone only (chat and Ask
/// can't run there, key or no key: QA 1.1.8 N1 / B1): "Chat and Ask" ·
/// "Local models don't support chat." in the notes' font [Switch to Both].
class ChatPhoneOnlyField extends StatelessWidget {
  const ChatPhoneOnlyField({super.key});

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Column(
      key: const ValueKey('chat-phone-only'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const FieldLabel('Chat and Ask'),
        Row(
          children: [
            Expanded(
              child: Text(AppText.phoneOnlyChatNote, style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400)),
            ),
            HoloButton(
              label: AppText.switchToBoth,
              kind: HoloButtonKind.tonal,
              minHeight: HoloSpace.touchTargetMin,
              onTap: () => unawaited(switchToBoth(context)),
            ),
          ],
        ),
      ],
    );
  }
}
