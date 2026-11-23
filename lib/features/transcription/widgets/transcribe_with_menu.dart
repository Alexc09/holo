// "Transcribe with…" (1.1.8, user decision 2026-11-22): a long-press on a
// recording's Transcribe or Transcribe again opens the speech-to-text menu
// of Settings › Models & defaults: the same items, groups, greyed keyless
// rows with Add key (model_select.dart), and on a phone that can run phone
// AI the phone's speech models first, greyed with their reason until
// they're ready (models_phone_parts.dart).

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/api_provider.dart';
import '../../../core/config/app_text.dart';
import '../../../core/local_ai/phone_ai_support.dart';
import '../../../core/services/key_health.dart' show hasKeyProvider;
import '../../../core/utils/constants.dart';
import '../../../core/widgets/grow_from.dart';
import '../../../core/widgets/rich_select.dart';
import '../../local_ai/providers/local_ai_settings_provider.dart';
import '../../local_ai/providers/local_models_provider.dart';
import '../../local_ai/services/local_ai.dart' show isLocalTranscriptionModel;
import '../../settings/providers/settings_provider.dart';
import '../../settings/screens/phone/models_phone_parts.dart' show phoneMenuModels, phoneModelMissing;
import '../../settings/services/model_pick.dart' show ModelJob, phoneSpeechMenuId, phoneSpeechOfMenuId, pickJobModel;
import '../../settings/widgets/add_key.dart';
import '../../settings/widgets/model_select.dart';

/// The speech models the menu lists and which can be picked: the phone's
/// first where phone AI can run (a model that isn't ready can't be picked;
/// its line says why), then every cloud model. Also the id of today's pick
/// as the menu names it ("On this phone" is its speech model's menu id).
({List<AIModel> models, bool Function(AIModel) canPick, String current}) speechMenuModels(WidgetRef ref) {
  final settings = ref.read(settingsProvider).valueOrNull ?? const SettingsState();
  final phoneAi = ref.read(phoneAiSupportProvider).valueOrNull ?? false;
  if (!phoneAi) {
    return (models: AppConstants.transcriptionModels, canPick: (_) => true, current: settings.defaultTranscriptionModel);
  }
  final state = ref.read(localModelsProvider);
  final asr = ref.read(localAiSettingsProvider)?.asrModel ?? LocalAsrModel.xasr;
  bool canPick(AIModel m) {
    final id = AppConstants.menuBaseId(m.id);
    if (!isLocalTranscriptionModel(id)) return true;
    return phoneModelMissing(state, id, asr: phoneSpeechOfMenuId(m.id)) == null;
  }

  return (
    models: [...phoneMenuModels(state, speech: true), ...AppConstants.transcriptionModels],
    canPick: canPick,
    current: isLocalTranscriptionModel(settings.defaultTranscriptionModel)
        ? phoneSpeechMenuId(asr)
        : settings.defaultTranscriptionModel,
  );
}

/// Opens "Transcribe with…" at [origin] (the button that was held).
/// Completes with the picked model (today's pick too: it just transcribes),
/// or null when closed or sent to Add key. Saving the pick is the caller's.
Future<AIModel?> showTranscribeWithMenu(BuildContext context, WidgetRef ref, {required BuildContext origin}) async {
  final anchor = GrowFrom.rectOf(origin);
  if (anchor == null) return null;
  final menu = speechMenuModels(ref);
  final keyless = {
    for (final p in ApiProvider.keyed)
      if (!ref.read(hasKeyProvider(p))) p,
  };
  return showRichSelectMenu<AIModel>(
    context,
    anchor: anchor,
    items: modelSelectItems(
      menu.models,
      needsKey: (m) => modelNeedsKey(m, keyless),
      enabled: menu.canPick,
      groups: kSpeechModelGroups,
    ),
    value: matchModel(menu.models, AIModel(id: menu.current, displayName: '', provider: '')),
    title: AppText.transcribeWith,
    semanticLabel: AppText.transcribeWith,
    note: AppText.transcribeWithNote,
    onAddKey: (m) => openAddKey(context, m, origin: context),
  );
}

/// The long-press on Transcribe or Transcribe again: "Transcribe with…",
/// and a pick other than today's becomes the speech-to-text default
/// ([pickJobModel]: when Where AI runs doesn't allow it, it first asks
/// "Switch to Both?"). True when a model was picked and saved: the caller
/// then transcribes this recording as a tap would; false on Cancel.
Future<bool> pickModelToTranscribe(BuildContext context, WidgetRef ref, {required BuildContext origin}) async {
  final current = speechMenuModels(ref).current;
  final picked = await showTranscribeWithMenu(context, ref, origin: origin);
  if (picked == null || !context.mounted) return false;
  if (picked.id != current && !await pickJobModel(context, ref, job: ModelJob.speech, modelId: picked.id)) return false;
  return context.mounted;
}
