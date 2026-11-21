// Settings › Models & defaults on a phone that can run phone AI (1.1.8,
// HANDOFF 6.8): Where AI runs at the top, the phone's models first in the
// Transcription and Tagging menus (greyed "Not downloaded" until they're on
// the phone), the note under a phone pick that isn't ready, and "Summaries
// and Ask · Needs a cloud key" in place of menus nothing can run. On other
// phones Models & defaults is 1.1.7's and none of this is built.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/config/api_provider.dart';
import '../../../../core/config/phone_model_facts.dart';
import '../../../../core/router/holo_routes.dart';
import '../../../../core/theme/holo_theme_ext.dart';
import '../../../../core/utils/constants.dart';
import '../../../../core/widgets/glass_toasts.dart';
import '../../../../core/widgets/holo_icon.dart';
import '../../../../core/widgets/rich_select.dart';
import '../../../local_ai/providers/ai_place.dart';
import '../../../local_ai/providers/local_ai_settings_provider.dart';
import '../../../local_ai/providers/local_models_provider.dart';
import '../../../local_ai/services/local_ai.dart' show isLocalTagModel, isLocalTranscriptionModel;
import '../../widgets/key_tray.dart';
import '../../widgets/settings_kit.dart';
import 'local_model_lines.dart';

/// The Transcription menu's id for phone speech model [asr]
/// ("this-phone#senseVoice"); the saved pick stays "On this phone".
String phoneSpeechMenuId(LocalAsrModel asr) => '${AppConstants.transcriptionModelLocal}#${asr.name}';

/// The phone speech model behind a Transcription menu id, or null.
LocalAsrModel? phoneSpeechOfMenuId(String id) =>
    LocalAsrModel.values.where((a) => phoneSpeechMenuId(a) == id).firstOrNull;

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

/// Why a phone menu model can't be picked ([localPickMissing]), or null.
/// [asr]: the speech model behind "On this phone".
String? phoneModelMissing(LocalModelsState state, String modelId, {LocalAsrModel? asr}) {
  if (isLocalTagModel(modelId)) return localPickMissing(state, [?phoneModelFacts.tagsPack]);
  return localPickMissing(state, localSpeechPacks(asr ?? LocalAsrModel.xasr));
}

/// A pick in Transcription or Tagging on a phone that can run phone AI. A
/// phone model also sets the speech model (as Local inference › Speech
/// model does). Picking a cloud model while AI uses the phone moves AI to
/// the cloud; the phone model while in the cloud turns on Phone and cloud;
/// the toast says so.
Future<void> pickModelWithPlace(BuildContext context, WidgetRef ref, AIModel m, {required bool speech}) async {
  final id = AppConstants.menuBaseId(m.id);
  final local = speech ? isLocalTranscriptionModel(id) : isLocalTagModel(id);
  if (local && speech) {
    final picked = ref.read(localAiSettingsProvider)?.asrModel ?? LocalAsrModel.xasr;
    final asr = phoneSpeechOfMenuId(m.id) ?? picked;
    if (asr != picked) await ref.read(localAiSettingsProvider.notifier).update((x) => x.copyWith(asrModel: asr));
  }
  final place = ref.read(aiPlaceProvider.notifier);
  final moved = speech ? await place.pickSpeechModel(id) : await place.pickTagModel(id);
  if (!context.mounted) return;
  final where = moved ? (local ? ' · AI runs on the phone and in the cloud' : ' · AI now runs in the cloud') : '';
  showHoloToast(
    context,
    'Model saved',
    kind: ToastKind.success,
    sub: local ? '${m.displayName} · on this phone · Free$where' : '${m.displayName} · ${m.providerLabel}$where',
  );
}

/// Where AI runs: On this phone / In the cloud / Phone and cloud. Moves the
/// speech and tag picks with it ([AiPlaceNotifier.set]).
class WhereAiRunsField extends ConsumerWidget {
  const WhereAiRunsField({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final place = ref.watch(aiPlaceProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const FieldLabel('Where AI runs'),
        RichSelect<AiPlace>(
          key: const ValueKey('where-ai-runs'),
          title: 'Where AI runs',
          semanticLabel: 'Where AI runs',
          value: place,
          items: [
            RichSelectItem(
              value: AiPlace.phone,
              label: AiPlace.phone.label,
              sub: 'Transcripts, speakers, tags and Rough notes. Ask needs a cloud key.',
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
              sub: 'Phone for transcripts and tags, cloud for summaries and Ask.',
              icon: HoloIcons.merge,
            ),
          ],
          onChanged: (p) {
            if (p == place) return;
            unawaited(ref.read(aiPlaceProvider.notifier).set(p));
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

/// In place of the Summaries and Chat menus while they can't run
/// ([CloudAiLock.needsKey]): "Summaries and Ask" · "Needs a cloud key"
/// [Add key], for the summary model's provider; with a key the menus come
/// back.
class NeedsCloudKeyField extends StatelessWidget {
  const NeedsCloudKeyField({super.key, required this.summaryModel});
  final AIModel summaryModel;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final custom = summaryModel.apiProvider.perModelKey;
    return Column(
      key: const ValueKey('needs-cloud-key'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const FieldLabel('Summaries and Ask'),
        Row(
          children: [
            Expanded(child: Text('Needs a cloud key', style: h.textStyles.body.copyWith(color: h.textMuted))),
            Builder(
              builder: (button) => HoloButton(
                label: 'Add key',
                kind: HoloButtonKind.tonal,
                minHeight: HoloSpace.touchTargetMin,
                onTap: () => custom
                    ? context.push(HoloRoutes.settingsPage(SettingsPage.custom))
                    : openKeyTray(context, summaryModel.apiProvider, origin: button),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
