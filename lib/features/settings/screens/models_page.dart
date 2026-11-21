// Settings › Models & defaults: the notification banner (re-checked on
// resume, v1), SPEECH TO TEXT, SUMMARIES CHAT & TAGS (C3 model menus; hold a
// row for its price; a pick whose provider has no key says so under it),
// AUTOMATION switches and SPEED (Parallel chunks 1–15). On a phone that
// can run phone AI (1.1.8): Where AI runs first and the phone's models in
// the Transcription and Tagging menus (phone/models_phone_parts.dart).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/config/pref_keys.dart';
import '../../../core/local_ai/phone_ai_support.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/services/key_health.dart';
import '../../../core/services/notification_access.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/summary_language.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/number_slider.dart';
import '../../../core/widgets/rich_select.dart';
import '../../local_ai/providers/ai_place.dart';
import '../../local_ai/providers/local_ai_settings_provider.dart';
import '../../local_ai/providers/local_models_provider.dart';
import '../../local_ai/services/local_ai.dart' show isLocalTagModel, isLocalTranscriptionModel;
import '../providers/custom_models_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/data_use_disclosure.dart';
import '../widgets/key_tray.dart';
import '../widgets/model_select.dart';
import '../widgets/settings_kit.dart';
import 'phone/models_phone_parts.dart';
import 'settings_screen.dart';

class ModelsPage extends ConsumerStatefulWidget {
  const ModelsPage({super.key});

  @override
  ConsumerState<ModelsPage> createState() => _ModelsPageState();
}

class _ModelsPageState extends ConsumerState<ModelsPage> with WidgetsBindingObserver {
  // Assume granted until checked, so the banner never flashes in.
  bool _notifGranted = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkNotifications();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkNotifications();
  }

  Future<void> _checkNotifications() async {
    final status = await Permission.notification.status;
    if (mounted) setState(() => _notifGranted = status.isGranted);
  }

  /// Android's prompt, or holo's notification settings when there is none
  /// (before Android 13, or after "Don't allow" twice); coming back re-checks.
  Future<void> _allowNotifications() async {
    final outcome = await NotificationAccess.ask();
    if (!mounted || outcome == NotificationAsk.openedSettings) return;
    final granted = outcome == NotificationAsk.granted;
    setState(() => _notifGranted = granted);
    if (granted) {
      showHoloToast(
        context,
        'Notifications allowed',
        kind: ToastKind.success,
        sub: 'holo will tell you when a transcript or summary is ready',
      );
    }
  }

  void _modelSaved(AIModel m) => showModelSavedToast(context, m);

  Future<void> _toggleAutoTranscribe(bool on, SettingsState s) async {
    final n = ref.read(settingsProvider.notifier);
    if (!on) {
      if (s.autoTranscribe) await n.toggleAutoTranscribe();
      return;
    }
    // Turning it on uploads every new recording by itself: ask every time
    // (not for "On this phone", which uploads nothing).
    if (!isLocalTranscriptionModel(s.defaultTranscriptionModel)) {
      final agreed = await showDataUseDisclosure(context, agreeLabel: 'Agree & turn on');
      if (!agreed || !mounted) return;
    }
    final now = ref.read(settingsProvider).valueOrNull;
    if (now != null && !now.autoTranscribe) await n.toggleAutoTranscribe();
    if (!mounted) return;
    showHoloToast(
      context,
      'Auto-transcribe is on',
      kind: ToastKind.success,
      sub: 'New recordings are transcribed when you stop',
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final s = ref.watch(settingsProvider).valueOrNull ?? const SettingsState();
    final n = ref.read(settingsProvider.notifier);
    AIModel byId(String id) => AIModel(id: id, displayName: '', provider: '');
    // 1.1.8: only where this phone can run phone AI; elsewhere 1.1.7's page.
    final phoneAi = ref.watch(phoneAiSupportProvider).valueOrNull ?? false;
    final phone = phoneAi ? _phoneMenus(s) : null;
    // On this phone only, no cloud job runs: say so on the cloud-only
    // settings below (QA 1.1.8 Bug 6), as Auto-transcribe's help follows its model.
    final cloudOnlyNote = ref.watch(aiPlaceProvider) == AiPlace.phone ? 'Only when AI runs in the cloud. ' : '';

    Widget picker(String label, String id, ValueChanged<AIModel> onPick,
        {List<AIModel>? models,
        List<String> groups = kModelGroups,
        bool toast = true,
        bool Function(AIModel model)? enabled}) {
      final picked = matchModel(models ?? ref.watch(allModelsProvider), byId(id));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          FieldLabel(label),
          ModelSelect(
            value: byId(id),
            models: models,
            groups: groups,
            enabled: enabled,
            title: '$label model',
            semanticLabel: '$label model',
            onChanged: (m) {
              if (m.id == id) return;
              onPick(m);
              if (toast) _modelSaved(m);
            },
          ),
          if (picked != null) ModelKeyNote(provider: picked.apiProvider, model: picked),
          if (phoneAi && picked != null && isLocalTranscriptionModel(AppConstants.menuBaseId(picked.id)))
            const LocalModelsNote(),
          if (phoneAi && picked != null && isLocalTagModel(picked.id)) const LocalModelsNote(tags: true),
        ],
      );
    }

    return SettingsSubPageScaffold(
      page: SettingsPage.models,
      children: [
        if (!_notifGranted)
          SettingsBanner(
            icon: HoloIcons.bell,
            title: 'Allow notifications',
            body: 'Notifications show the recording controls and tell you when a transcript or summary is ready.',
            action: HoloButton(
              label: 'Allow',
              kind: HoloButtonKind.tonal,
              minHeight: HoloSpace.touchTargetMin,
              onTap: _allowNotifications,
            ),
          ),
        if (phoneAi) ...[
          const GroupLabel('Where AI runs'),
          const SettingsPanel(bottom: HoloSpace.s5, child: WhereAiRunsField()),
        ],
        const GroupLabel('Speech to text'),
        SettingsPanel(
          bottom: HoloSpace.s5,
          child: phone == null
              ? picker(
                  'Transcription',
                  s.defaultTranscriptionModel,
                  (m) => n.setTranscriptionModel(m.id),
                  models: AppConstants.transcriptionModels,
                  groups: kSpeechModelGroups,
                )
              : picker(
                  'Transcription',
                  phone.speechPickId,
                  (m) => unawaited(pickModelWithPlace(context, ref, m, speech: true)),
                  models: [...phone.speech, ...AppConstants.transcriptionModels],
                  groups: kSpeechModelGroups,
                  toast: false,
                  enabled: phone.canPick,
                ),
        ),
        const GroupLabel('Summaries, chat & tags'),
        SettingsPanel(
          bottom: HoloSpace.s5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (phone?.needsCloudKey ?? false)
                NeedsCloudKeyField(
                  summaryModel: resolveModel(
                      ref.watch(allModelsProvider), s.defaultSummaryModel, AppConstants.defaultSummaryModel),
                )
              else
                picker('Summaries', s.defaultSummaryModel, (m) => n.saveModel(PrefKeys.defaultSummaryModel, m.id)),
              const SizedBox(height: HoloSpace.s5),
              const FieldLabel('Summary language'),
              RichSelect<String>(
                key: const ValueKey('summary-language'),
                title: 'Summary language',
                semanticLabel: 'Summary language',
                value: summaryLanguageForPrompt(s.summaryLanguage) == null ? '' : s.summaryLanguage,
                items: summaryLanguageItems(),
                onChanged: (l) {
                  if (l == s.summaryLanguage) return;
                  n.setSummaryLanguage(l);
                  showHoloToast(context, 'Summary language saved', kind: ToastKind.success, sub: summaryLanguageLabel(l));
                },
              ),
              const SizedBox(height: HoloSpace.s5),
              if (!(phone?.needsCloudKey ?? false)) ...[
                picker('Chat', s.defaultChatModel, (m) => n.saveModel(PrefKeys.defaultChatModel, m.id)),
                const SizedBox(height: HoloSpace.s5),
              ],
              if (phone == null)
                picker('Tagging', s.defaultTagModel, (m) => n.saveTagModel(m.id))
              else
                picker(
                  'Tagging',
                  s.defaultTagModel,
                  (m) => unawaited(pickModelWithPlace(context, ref, m, speech: false)),
                  models: [...phone.tags, ...ref.watch(allModelsProvider)],
                  groups: kTagModelGroups,
                  toast: false,
                  enabled: phone.canPick,
                ),
            ],
          ),
        ),
        const GroupLabel('Automation'),
        SettingsGroup(
          children: [
            SwitchRow(
              label: 'Auto-transcribe after recording',
              help: isLocalTranscriptionModel(s.defaultTranscriptionModel)
                  ? 'Transcribes new audio on this phone as soon as you stop recording.'
                  : 'Sends new audio to your transcription provider as soon as you stop recording.',
              value: s.autoTranscribe,
              onChanged: (v) => unawaited(_toggleAutoTranscribe(v, s)),
            ),
            // Voice profiles: only works with Auto-transcribe on; while it is
            // off this shows off and greyed (not hidden).
            SwitchRow(
              label: 'Ask for known speakers',
              help: s.autoTranscribe
                  ? 'Works with Auto-transcribe on. When you stop recording, holo asks which saved people spoke, '
                      'so it can name them. Only asks if you have voice profiles.'
                  : 'Only works with Auto-transcribe on. Turn it on above first.',
              value: s.autoTranscribe && s.askWhoWasSpeaking,
              onChanged: s.autoTranscribe ? (v) => n.setAskWhoWasSpeaking(v) : null,
            ),
            SwitchRow(
              label: 'Auto-summarize after transcription',
              help: '${cloudOnlyNote}Writes a summary with your default summary model.',
              value: s.autoSummary,
              onChanged: (v) => n.setAutoSummary(v),
            ),
            SwitchRow(
              label: 'Auto-tag after transcription',
              help: isLocalTagModel(s.defaultTagModel)
                  ? 'Adds up to 5 tags on this phone.'
                  : 'Adds up to 5 tags using your tagging model.',
              value: s.autoTag,
              onChanged: (_) => n.toggleAutoTag(),
            ),
          ],
        ),
        const GroupLabel('Speed'),
        SettingsPanel(
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Parallel chunks', style: h.textStyles.body.copyWith(fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                Text(
                  '${cloudOnlyNote}Long recordings are split and sent at the same time. More is faster, but some '
                  'providers limit requests. Muse Voice Transcribe caps at 6.',
                  style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400),
                ),
                const SizedBox(height: HoloSpace.s4),
                NumberSlider(
                  value: s.maxConcurrentChunks.clamp(1, 15),
                  min: 1,
                  max: 15,
                  powerUp: true, // easter egg at 15 (not in Help)
                  onChanged: (v) => n.setMaxConcurrentChunks(v),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The phone's side of the menus: its models (greyed until on the phone),
/// the Transcription field's id ("On this phone" shows as the speech model
/// it runs), and whether the Summaries and Chat menus give way to Needs a
/// cloud key.
typedef _PhoneMenus = ({
  List<AIModel> speech,
  List<AIModel> tags,
  String speechPickId,
  bool Function(AIModel model) canPick,
  bool needsCloudKey,
});

extension on _ModelsPageState {
  _PhoneMenus _phoneMenus(SettingsState s) {
    final models = ref.watch(localModelsProvider);
    final asr = ref.watch(localAiSettingsProvider.select((x) => x?.asrModel ?? LocalAsrModel.xasr));
    bool canPick(AIModel m) {
      final id = AppConstants.menuBaseId(m.id);
      if (!isLocalTranscriptionModel(id) && !isLocalTagModel(id)) return true;
      return phoneModelMissing(models, id, asr: phoneSpeechOfMenuId(m.id)) == null;
    }

    return (
      speech: phoneMenuModels(models, speech: true),
      tags: phoneMenuModels(models, speech: false),
      speechPickId:
          isLocalTranscriptionModel(s.defaultTranscriptionModel) ? phoneSpeechMenuId(asr) : s.defaultTranscriptionModel,
      canPick: canPick,
      needsCloudKey: ref.watch(cloudAiLockProvider) == CloudAiLock.needsKey,
    );
  }
}

/// Under a model picker whose pick has no key: "No Anthropic key yet" and
/// [Add key], which opens that provider's key tray. Nothing once a key is
/// saved (or while settings load).
/// The Summary language menu: "Same as the recording", then each language,
/// with its flag in the 36 dp leading slot the model creatures use.
List<RichSelectItem<String>> summaryLanguageItems() => [
  RichSelectItem(
    value: '',
    label: kSameAsRecording,
    sub: 'Summaries and gists follow each recording',
    leading: (_, _) => const _LanguageFlag(''),
  ),
  for (final l in kSummaryLanguages) RichSelectItem(value: l, label: l, leading: (_, _) => _LanguageFlag(l)),
];

/// A flag emoji, not scaled with the text size (like the creatures), and
/// silent for screen readers: the row reads the language name.
class _LanguageFlag extends StatelessWidget {
  const _LanguageFlag(this.value);

  final String value;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Text(
      kSummaryLanguageFlags[value] ?? '',
      textScaler: TextScaler.noScaling,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.visible,
      style: const TextStyle(fontSize: 26, height: 1),
    ),
  );
}

class ModelKeyNote extends ConsumerWidget {
  const ModelKeyNote({super.key, required this.provider, this.model});
  final ApiProvider provider;

  /// The picked model: an OpenAI-compatible one has its own key, added in
  /// Settings › Custom models.
  final AIModel? model;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final custom = provider.perModelKey && model != null;
    if (custom) {
      ref.watch(customModelsProvider); // a saved key comes with a saved model
      if (!modelNeedsKey(model!, const {})) return const SizedBox.shrink();
    } else if (ref.watch(hasKeyProvider(provider))) {
      return const SizedBox.shrink();
    }
    final h = context.holo;
    return Padding(
      padding: const EdgeInsets.only(top: HoloSpace.s1),
      child: Row(
        children: [
          Expanded(
            child: Text(
              custom ? 'No key for ${model!.displayName} yet' : 'No ${provider.longLabel} key yet',
              style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w400),
            ),
          ),
          Builder(
            builder: (button) => HoloButton(
              label: 'Add key',
              kind: HoloButtonKind.text,
              minHeight: HoloSpace.touchTargetMin,
              onTap: () => custom
                  ? context.push(HoloRoutes.settingsPage(SettingsPage.custom))
                  : openKeyTray(context, provider, origin: button),
            ),
          ),
        ],
      ),
    );
  }
}
