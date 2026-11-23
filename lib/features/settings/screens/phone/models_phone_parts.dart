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
import '../../../local_ai/services/local_ai.dart' show isLocalTagModel;
import '../../services/model_pick.dart' show phoneSpeechMenuId, switchToBoth;
import '../../widgets/settings_kit.dart';
import 'local_model_lines.dart';

export '../../services/model_pick.dart' show phoneSpeechMenuId, phoneSpeechOfMenuId;

/// The phone's models for a menu, by their names: Transcription lists each
/// phone speech model ("X-ASR", "SenseVoice"), Tagging the tags model
/// ("LFM2.5 1.2B"). Each line says what it's for, or why it can't be picked
/// yet ("Not downloaded", "Downloading 42%"; [phoneModelMissing]).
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
  final tags = facts.tagsPack;
  if (tags == null) return const [];
  return [
    AIModel(
      id: AppConstants.tagModelLocal,
      displayName: tags.name,
      provider: ApiProvider.local.id,
      creature: tags.creature ?? ModelCreature.hummingbird,
      strength: phoneModelMissing(state, AppConstants.tagModelLocal) ?? tags.purpose,
    ),
  ];
}

/// The Summaries menu's phone model ("LFM2.5 1.2B · on this phone",
/// AppConstants.roughNotesModelLocal): it writes a summary with the tags
/// model, so it can be picked once the tags pack is on the phone. Null
/// without a tags pack in phone_models.json.
AIModel? phoneSummaryMenuModel(LocalModelsState state) {
  final tags = phoneModelFacts.tagsPack;
  if (tags == null) return null;
  return AIModel(
    id: AppConstants.roughNotesModelLocal,
    displayName: '${tags.name} · on this phone',
    provider: ApiProvider.local.id,
    creature: tags.creature ?? ModelCreature.hummingbird,
    strength: phoneModelMissing(state, AppConstants.roughNotesModelLocal) ?? 'Free · offline',
  );
}

/// Why a phone menu model can't be picked ([localPickMissing]), or null.
/// [asr]: the speech model behind "On this phone". The phone summary model
/// needs the tags pack.
String? phoneModelMissing(LocalModelsState state, String modelId, {LocalAsrModel? asr}) {
  if (isLocalTagModel(modelId) || modelId == AppConstants.roughNotesModelLocal) {
    return localPickMissing(state, [?phoneModelFacts.tagsPack]);
  }
  return localPickMissing(state, localSpeechPacks(asr ?? LocalAsrModel.xasr));
}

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
/// "Speech models not downloaded yet" / "Tags model not downloaded yet"
/// [Download], or the download's progress [Show].
class LocalModelsNote extends ConsumerWidget {
  const LocalModelsNote({super.key, this.tags = false});

  /// LFM2.5 1.2B (Tagging) instead of the speech models (Transcription).
  final bool tags;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(localModelsProvider);
    final asr = ref.watch(localAiSettingsProvider.select((s) => s?.asrModel ?? LocalAsrModel.xasr));
    final packs = tags ? [?phoneModelFacts.tagsPack] : localSpeechPacks(asr);
    if (!state.loaded || packs.every(state.isReady)) return const SizedBox.shrink();
    final h = context.holo;
    final p = state.progress(packs);
    final what = tags ? 'tags model' : 'speech models';
    final title = tags ? 'Tags model' : 'Speech models';
    final active = p.phase == LocalProgressPhase.downloading || p.phase == LocalProgressPhase.waitingForWifi;
    final line = switch (p.phase) {
      LocalProgressPhase.waitingForWifi => '$title: waiting for Wi-Fi',
      LocalProgressPhase.downloading => 'Downloading $what · ${(p.fraction * 100).floor()}%',
      LocalProgressPhase.paused => '$title: paused',
      _ => '$title not downloaded yet',
    };
    return Padding(
      padding: const EdgeInsets.only(top: HoloSpace.s1),
      child: Row(
        children: [
          Expanded(child: Text(line, style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400))),
          HoloButton(
            label: active ? 'Show' : 'Download',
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
/// can't run there, key or no key: QA 1.1.8 N1 / B1): "Chat and Ask" · "AI
/// runs on this phone only" [Switch to Both].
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
            Expanded(child: Text(AppText.phoneOnlyLockTitle, style: h.textStyles.body.copyWith(color: h.textMuted))),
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
