// What phone models say outside their rows (1.1.8):
// a model's status line, the Settings index status of Local inference, a
// phone model's line in a model menu while it isn't on the phone, and the
// Download taps other screens offer (they open Local inference to show it).

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/config/app_text.dart';
import '../../../../core/config/phone_model_facts.dart';
import '../../../../core/local_ai/local_model_store.dart' show formatModelSize;
import '../../../../core/router/holo_routes.dart';
import '../../../local_ai/providers/ai_place.dart';
import '../../../local_ai/providers/local_ai_settings_provider.dart';
import '../../../local_ai/providers/local_models_provider.dart';

/// The line under a model: "175 MB · Ready", "175 MB · Downloading 42%"
/// (+ " on mobile data"), "175 MB · Waiting for Wi-Fi", "175 MB · Paused at
/// 86 MB", "175 MB · Not downloaded", or the error. Ready: the size its
/// files really take on the phone ([LocalModelStatus.diskBytes]) when read,
/// and "· Update available" when its file is older than the pinned one.
String localModelLine(PhoneModelPack p, LocalModelStatus s) {
  final size = formatModelSize(p.installedBytes);
  return switch (s.phase) {
    LocalModelPhase.ready => '${s.diskBytes > 0 ? formatModelSize(s.diskBytes) : size} · Ready'
        '${!s.updateAvailable ? '' : ' · ${s.error == null ? AppText.localModelUpdateAvailable : AppText.localModelUpdateFailed(s.error!)}'}',
    LocalModelPhase.waitingForWifi => '$size · Waiting for Wi-Fi',
    LocalModelPhase.downloading => s.totalBytes <= 0
        ? '$size · Downloading…'
        : '$size · Downloading ${(s.fraction * 100).floor()}%${s.onMobileData ? ' on mobile data' : ''}',
    LocalModelPhase.checking => '$size · Checking…',
    LocalModelPhase.paused => '$size · Paused at ${formatModelSize(s.doneBytes)}',
    LocalModelPhase.failed => '$size · ${s.error ?? 'Download failed'}',
    LocalModelPhase.notDownloaded => '$size · Not downloaded',
  };
}

/// Settings index, right of "Local inference": "Off" (Where AI runs is In
/// the cloud), "Downloading 42%", "Waiting for Wi-Fi", "Paused", "Download
/// failed", "Ready · 942 MB" or "Not downloaded"; empty while loading
/// ([state] null: not read, as in the cloud, which never starts the
/// download notifier).
String localInferenceStatus(LocalModelsState? state, AiPlace place) {
  if (place == AiPlace.cloud) return 'Off';
  if (state == null || !state.loaded) return '';
  final all = [for (final p in state.catalog) state.status(p)];
  if (all.any((s) => s.phase == LocalModelPhase.downloading || s.phase == LocalModelPhase.checking)) {
    return 'Downloading ${(state.downloadProgress.fraction * 100).floor()}%';
  }
  if (all.any((s) => s.phase == LocalModelPhase.waitingForWifi)) return 'Waiting for Wi-Fi';
  if (all.any((s) => s.phase == LocalModelPhase.paused)) return 'Paused';
  if (all.any((s) => s.phase == LocalModelPhase.failed)) return 'Download failed';
  return state.usedBytes > 0 ? 'Ready · ${state.usedSize}' : 'Not downloaded';
}

/// A phone model's line in a model menu or field while [packs] aren't all
/// on the phone: "Not downloaded" (also inside a Delete's Undo window),
/// "Downloading 42%", "Waiting for Wi-Fi", "Paused", "Download speaker
/// detection first" when only speaker models are missing and none is on its
/// way, or "Download failed" (Local inference's word for it). Null when
/// they are (or while the states load), so the item can be picked.
String? localPickMissing(LocalModelsState state, Iterable<PhoneModelPack> packs) {
  if (!state.loaded || packs.every(state.isReady)) return null;
  final p = state.progress(packs);
  final onlySpeakers = packs.where((x) => !state.isReady(x)).every((x) => phoneSpeakerPackIds.contains(x.id));
  return switch (p.phase) {
    LocalProgressPhase.downloading => 'Downloading ${(p.fraction * 100).floor()}%',
    LocalProgressPhase.waitingForWifi => 'Waiting for Wi-Fi',
    LocalProgressPhase.paused => 'Paused',
    _ when onlySpeakers => AppText.phoneSpeakersFirst,
    LocalProgressPhase.failed => 'Download failed',
    _ => 'Not downloaded',
  };
}

/// Settings › Local inference › Tags, gists and summaries run on, the CPU line for the local text
/// model [m] (the tags pick's, else the default; phone_models.json `onCpu`):
/// "The default · about 4.5 GB of memory".
String tagsOnCpuLine(PhoneTextModel? m) => m == null || m.onCpu.isEmpty ? 'The default' : 'The default · ${m.onCpu}';

/// The model file of the local text model [m] (the key of a GPU failure,
/// GpuInfo.failedModels); null when [m] or its pack is unknown.
String? localTextModelFile(PhoneTextModel? m) => m == null ? null : phoneModelFacts.pack(m.packId)?.files.firstOrNull?.name;

/// The GPU line for [m] once its GPU check passed (`onGpu`): "About 2 GB of
/// memory · much faster"; null when the file says nothing.
String? tagsOnGpuLine(PhoneTextModel? m) => m == null || m.onGpu.isEmpty ? null : m.onGpu;

/// The packs speech to text on the phone needs with [model]
/// ([phoneSpeechPacks]: Silero VAD, that speech model and both speaker
/// packs), so the menus' lines and Download taps cover all of them.
List<PhoneModelPack> localSpeechPacks(LocalAsrModel model, {PhoneModelFacts? facts}) =>
    phoneSpeechPacks(model, facts: facts);

/// Opens Settings › Local inference.
void openLocalInference(BuildContext context) => unawaited(context.push(HoloRoutes.settingsPage(SettingsPage.phone)));

/// Starts [packs]' downloads (Wi-Fi only unless Use mobile data is on) and
/// opens Settings › Local inference to show them. For a Download tap
/// outside that page.
void downloadLocalModels(BuildContext context, WidgetRef ref, Iterable<PhoneModelPack> packs) {
  unawaited(ref.read(localModelsProvider.notifier).download(packs));
  openLocalInference(context);
}

/// [downloadLocalModels] for speech to text: Silero VAD, the picked speech
/// model (X-ASR unless SenseVoice is picked) and both speaker packs.
void downloadSpeechModels(BuildContext context, WidgetRef ref) {
  final asr = ref.read(localAiSettingsProvider)?.asrModel ?? LocalAsrModel.xasr;
  downloadLocalModels(context, ref, localSpeechPacks(asr));
}
