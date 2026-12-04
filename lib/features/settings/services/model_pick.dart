// One way to pick the model a job runs with (1.1.8, user decisions
// 2026-11-22, USER_PREFERENCES › Where AI runs): Settings › Models &
// defaults, the recording page's long-press on Transcribe and "Any known
// speakers?"'s Change model all call [pickJobModel].
// - The pick is saved as the job's default, as the Settings menus always did.
// - In Both every job keeps its own pick: picking one never changes another.
// - A pick the current Where AI runs doesn't allow (a phone model in the
//   cloud, a cloud model on this phone only) first asks "Switch to Both?":
//   only Switch to Both widens the mode and saves the pick; Cancel changes
//   nothing (user decision 2026-11-22; it was a toast with Undo). The mode
//   never narrows by itself. The data-use question still comes before the
//   first cloud job, where that job starts (ensureDataUseConsent).
// - The Summarize tray's pick is for that run only: [allowRunWith] asks the
//   same question without saving a default.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/api_provider.dart';
import '../../../core/config/app_text.dart';
import '../../../core/config/phone_model_facts.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../local_ai/providers/ai_place.dart';
import '../../local_ai/providers/local_ai_settings_provider.dart';
import '../../local_ai/services/local_ai.dart'
    show isLocalSummaryModel, isLocalTagModel, isLocalTranscriptionModel, localTextPackOrDefault;
import '../providers/custom_models_provider.dart';
import '../providers/settings_provider.dart';

/// The jobs with a model pick of their own.
enum ModelJob {
  /// Speech to text (and speakers).
  speech,

  /// Tags and the one-line gist.
  tags,

  /// Summaries.
  summary,

  /// Chat and Ask: always a cloud model.
  chat,
}

/// The Transcription menu's id for phone speech model [asr]
/// ("this-phone#senseVoice"); the saved pick stays "On this phone".
String phoneSpeechMenuId(LocalAsrModel asr) => '${AppConstants.transcriptionModelLocal}#${asr.name}';

/// The phone speech model behind a Transcription menu id, or null.
LocalAsrModel? phoneSpeechOfMenuId(String id) =>
    LocalAsrModel.values.where((a) => phoneSpeechMenuId(a) == id).firstOrNull;

/// Whether [modelId] (a saved id or a menu id) runs [job] on the phone.
bool isPhoneModelFor(ModelJob job, String modelId) {
  final id = AppConstants.menuBaseId(modelId);
  return switch (job) {
    ModelJob.speech => isLocalTranscriptionModel(id),
    ModelJob.tags => isLocalTagModel(id),
    ModelJob.summary => isLocalSummaryModel(id),
    ModelJob.chat => false,
  };
}

/// Where AI runs after picking a [phone] model (or a cloud one) in [now]:
/// [now] when it allows the pick, else Both. Never narrower than [now].
AiPlace placeForPick(AiPlace now, {required bool phone}) => switch (now) {
      AiPlace.both => AiPlace.both,
      AiPlace.cloud => phone ? AiPlace.both : AiPlace.cloud,
      AiPlace.phone => phone ? AiPlace.phone : AiPlace.both,
    };

/// Saves [modelId] (a menu id is fine: "this-phone#senseVoice" also picks
/// that phone speech model) as [job]'s default. When Where AI runs doesn't
/// allow the pick it first asks "Switch to Both?": Switch to Both widens it
/// to Both and saves the pick, Cancel (or closing) changes nothing.
/// Completes with whether the pick was saved; a toast says so.
Future<bool> pickJobModel(BuildContext context, WidgetRef ref,
    {required ModelJob job, required String modelId}) async {
  // The save can end after the screen that picked is gone.
  final c = ProviderScope.containerOf(context, listen: false);
  final id = AppConstants.menuBaseId(modelId);
  final phone = isPhoneModelFor(job, id);
  final placeBefore = c.read(aiPlaceProvider);
  final placeAfter = placeForPick(placeBefore, phone: phone);
  final asr = job == ModelJob.speech ? phoneSpeechOfMenuId(modelId) : null;
  final model = _modelOf(c, job, id, asr: asr ?? c.read(localAiSettingsProvider)?.asrModel);

  if (placeAfter != placeBefore && !await _askSwitchToBoth(context, job, model, phone: phone)) return false;
  await _Pick(id: id, asr: asr).save(c, job);
  if (placeAfter != placeBefore) await c.read(aiPlaceProvider.notifier).set(placeAfter, movePicks: false);
  if (context.mounted) showHoloToast(context, 'Model saved', kind: ToastKind.success, sub: model.line);
  return true;
}

/// A model picked for one run only (the Summarize tray), not saved as a
/// default: when Where AI runs doesn't allow it, the same "Switch to Both?"
/// as [pickJobModel]; Switch to Both widens it to Both (every pick kept),
/// Cancel changes nothing. Completes with whether the run may go ahead.
Future<bool> allowRunWith(BuildContext context, {required ModelJob job, required String modelId}) async {
  final c = ProviderScope.containerOf(context, listen: false);
  final id = AppConstants.menuBaseId(modelId);
  final phone = isPhoneModelFor(job, id);
  final placeBefore = c.read(aiPlaceProvider);
  final placeAfter = placeForPick(placeBefore, phone: phone);
  if (placeAfter == placeBefore) return true;
  final model = _modelOf(c, job, id, asr: c.read(localAiSettingsProvider)?.asrModel);
  if (!await _askSwitchToBoth(context, job, model, phone: phone)) return false;
  await c.read(aiPlaceProvider.notifier).set(placeAfter, movePicks: false);
  return true;
}

/// "Switch to Both?" for [model] picked for [job]; true on Switch to Both. A
/// cloud model says what [job] sends: speech to text the recording's audio,
/// tags and summaries the transcript.
Future<bool> _askSwitchToBoth(BuildContext context, ModelJob job, ({String name, String? provider, String line}) model,
    {required bool phone}) {
  final provider = model.provider ?? model.name;
  return showConfirmDialog(
    context,
    title: AppText.switchToBothTitle,
    message: phone
        ? AppText.switchToBothPhoneModel(model.name)
        : job == ModelJob.speech
            ? AppText.switchToBothCloudAudio(model.name, provider)
            : AppText.switchToBothCloudTranscript(model.name, provider),
    confirmLabel: AppText.switchToBoth,
  );
}

/// The lock card's "Switch to Both": Where AI runs becomes Both with every
/// pick kept, with the toast "AI mode is now Both…" and an Undo.
Future<void> switchToBoth(BuildContext context) async {
  final c = ProviderScope.containerOf(context, listen: false);
  final before = c.read(aiPlaceProvider);
  if (before == AiPlace.both) return;
  await c.read(aiPlaceProvider.notifier).set(AiPlace.both, movePicks: false);
  if (!context.mounted) return;
  showHoloToast(context, AppText.aiModeNowBoth,
      kind: ToastKind.success,
      undo: () => unawaited(c.read(aiPlaceProvider.notifier).set(before, movePicks: false)));
}

/// One job's pick to save: the model, and the phone speech model behind "On
/// this phone".
class _Pick {
  const _Pick({required this.id, this.asr});

  final String id;
  final LocalAsrModel? asr;

  Future<void> save(ProviderContainer c, ModelJob job) async {
    final n = c.read(settingsProvider.notifier);
    final before = _pickOf(c.read(settingsProvider).valueOrNull, job);
    final asr = this.asr;
    if (asr != null && asr != c.read(localAiSettingsProvider)?.asrModel) {
      await c.read(localAiSettingsProvider.notifier).update((x) => x.copyWith(asrModel: asr));
    }
    switch (job) {
      case ModelJob.speech:
        final provider = isLocalTranscriptionModel(id)
            ? ApiProvider.local
            : ApiProvider.fromId(ApiPricing.getProvider(id)) ?? ApiProvider.gemini;
        await n.setVoiceProvider(provider);
        await n.setTranscriptionModel(id);
      case ModelJob.tags:
        await n.saveTagModel(id);
      case ModelJob.summary:
        await n.saveModel(PrefKeys.defaultSummaryModel, id);
      case ModelJob.chat:
        await n.saveModel(PrefKeys.defaultChatModel, id);
    }
    // The cloud pick a move to the cloud brings back (ai_place.dart): this
    // one, or the cloud pick a phone pick replaces.
    final cloudKey = _cloudKeyOf(job);
    final cloud = !isPhoneModelFor(job, id) ? id : before != null && !isPhoneModelFor(job, before) ? before : null;
    if (cloudKey == null || cloud == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(cloudKey, cloud);
  }

  static String? _cloudKeyOf(ModelJob job) => switch (job) {
        ModelJob.speech => PrefKeys.cloudTranscriptionModel,
        ModelJob.tags => PrefKeys.cloudTagModel,
        ModelJob.summary => PrefKeys.cloudSummaryModel,
        ModelJob.chat => null,
      };

  static String? _pickOf(SettingsState? s, ModelJob job) => s == null
      ? null
      : switch (job) {
          ModelJob.speech => s.defaultTranscriptionModel,
          ModelJob.tags => s.defaultTagModel,
          ModelJob.summary => s.defaultSummaryModel,
          ModelJob.chat => null,
        };
}

/// The picked model as the toast and "Switch to Both?" name it: [name]
/// "X-ASR" (on this phone) or "GPT-6 Luna" with [provider] "OpenAI"; [line]
/// is the toast's, "X-ASR · on this phone · Free" or "GPT-6 Luna · OpenAI".
({String name, String? provider, String line}) _modelOf(ProviderContainer c, ModelJob job, String id,
    {LocalAsrModel? asr}) {
  if (isPhoneModelFor(job, id)) {
    final facts = phoneModelFacts;
    final name = (job == ModelJob.speech
            ? facts.speechModels.where((m) => m.id == (asr ?? LocalAsrModel.xasr).name).firstOrNull?.name
            : localTextPackOrDefault(id, facts: facts)?.name) ??
        'On this phone';
    return (name: name, provider: null, line: '$name · on this phone · Free');
  }
  final models = [...c.read(allModelsProvider), ...AppConstants.transcriptionModels];
  final m = models.where((m) => m.id == id).firstOrNull;
  if (m == null) return (name: id, provider: null, line: id);
  return (name: m.displayName, provider: m.providerLabel, line: '${m.displayName} · ${m.providerLabel}');
}
