// The lock on summaries, chat and Ask while they can't use a cloud AI
// (1.1.8, HANDOFF 6.13 "Summary, Chat and Ask locked"; from holo v2): no
// key for the job's own model in Both ("… needs a cloud key", Add key
// for the summary model's provider, or the chat model's for chat and Ask), or Where AI runs = On this phone,
// key or not ("AI runs on this phone only", Switch to Both: never "needs a
// cloud key" then, QA 1.1.8 2026-11-22). Never shown in the cloud
// (cloudLockProvider is null there).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_text.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart' show AIModel;
import '../../../core/widgets/holo_icon.dart';
import '../../settings/services/model_pick.dart' show switchToBoth;
import '../../settings/widgets/key_tray.dart' show openKeyTray;
import '../providers/phone_ai_view.dart';
import 'transcript_states.dart';

/// The key tray for the summary model's provider, or with [chat] the chat
/// model's (chat and Ask); an OpenAI-compatible model: Settings › Custom
/// models.
void addCloudKey(BuildContext context, WidgetRef ref, {BuildContext? origin, bool chat = false}) =>
    addKeyFor(context, ref.read(chat ? chatKeyModelProvider : cloudKeyModelProvider), origin: origin);

/// The key tray for [model]'s provider; an OpenAI-compatible model:
/// Settings › Custom models.
void addKeyFor(BuildContext context, AIModel model, {BuildContext? origin}) {
  if (model.apiProvider.perModelKey) {
    unawaited(context.push(HoloRoutes.settingsPage(SettingsPage.custom)));
  } else {
    unawaited(openKeyTray(context, model.apiProvider, origin: origin != null && origin.mounted ? origin : null));
  }
}

/// The key [model] needs, in words: "Gemini key", or "key for Groq Llama"
/// for an OpenAI-compatible custom model.
String keyNameFor(AIModel model) => model.apiProvider.perModelKey
    ? AppText.customModelKeyName(model.displayName)
    : AppText.providerKeyName(model.apiProvider.longLabel);

/// Where the user changes Where AI runs: the top of Settings › Models &
/// defaults (HANDOFF 6.13 says Local inference; Where AI runs lives in
/// Models & defaults on main, see FOR_DESIGN_AGENT.md 1.1.8 build notes).
void changeWhereAiRuns(BuildContext context) =>
    unawaited(context.push(HoloRoutes.settingsPage(SettingsPage.models)));

/// [CloudLockCard] for [lock], wired to the actions above. [ask]: Chat, the
/// Ask page ("Ask needs a cloud key"), else the Summary tab.
Widget cloudLockCard(BuildContext context, WidgetRef ref, CloudAiLock lock, {required bool ask}) => CloudLockCard(
      ask: ask,
      phoneOnly: lock == CloudAiLock.phoneOnly,
      onAddKey: (button) => addCloudKey(context, ref, origin: button, chat: ask),
      onChangePlace: () => changeWhereAiRuns(context),
      onSwitchToBoth: () => unawaited(switchToBoth(context)),
    );

/// Where Send was on the switched-off composer: Switch to Both (chat and
/// Ask lock only while AI runs on this phone only, cloudLockProvider).
Widget cloudLockComposerAction(BuildContext context) =>
    HoloTextButton(label: CloudLockCard.switchToBothLabel, onTap: () => unawaited(switchToBoth(context)));

/// Summaries, chat and Ask use a cloud AI and there is no key for them, or
/// AI is set to run on this phone only ([phoneOnly]: the card says where AI
/// runs, not that a key is needed, key or not). [onAddKey] opens the
/// key tray from the button; [onChangePlace] goes to Where AI runs;
/// [onSwitchToBoth] (when given) is the phone-only card's main button.
class CloudLockCard extends StatelessWidget {
  const CloudLockCard({
    super.key,
    required this.ask,
    required this.phoneOnly,
    required this.onAddKey,
    required this.onChangePlace,
    this.onSwitchToBoth,
  });

  final bool ask;
  final bool phoneOnly;
  final ValueChanged<BuildContext> onAddKey;
  final VoidCallback onChangePlace;
  final VoidCallback? onSwitchToBoth;

  static const summaryTitle = 'Summaries need a cloud key';
  static const askTitle = 'Ask needs a cloud key';
  static const body = 'Transcripts and tags run on this phone. Summaries and Ask use a cloud AI: '
      'bring your own key and pay the provider only for what you use.';
  static String get phoneOnlyTitle => AppText.phoneOnlyLockTitle;
  static String get phoneOnlyBody => AppText.phoneOnlyLockBody;
  static String get phoneOnlyChatBody => AppText.phoneOnlyChatLockBody;
  static const addKeyLabel = 'Add key';
  static const changePlaceLabel = 'Change where AI runs';
  static String get switchToBothLabel => AppText.switchToBoth;

  /// The card's title (and the locked chat box's hint) for [lock]: "… needs
  /// a cloud key" only for [CloudAiLock.needsKey].
  static String titleFor(CloudAiLock lock, {required bool ask}) =>
      lock == CloudAiLock.phoneOnly ? phoneOnlyTitle : (ask ? askTitle : summaryTitle);

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return StateCard(
      key: const ValueKey('cloud-lock'),
      icon: HoloIcon(HoloIcons.key, size: 22, color: holo.textMuted),
      iconFill: holo.text.withValues(alpha: .07),
      title: titleFor(phoneOnly ? CloudAiLock.phoneOnly : CloudAiLock.needsKey, ask: ask),
      body: phoneOnly ? (ask ? phoneOnlyChatBody : phoneOnlyBody) : body,
      titleStyle: holo.textStyles.barTitle,
      action: phoneOnly
          ? onSwitchToBoth == null
              ? HoloPrimaryButton(label: changePlaceLabel, onTap: onChangePlace)
              : Wrap(
                  spacing: HoloSpace.s2,
                  runSpacing: HoloSpace.s2,
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    HoloPrimaryButton(label: switchToBothLabel, onTap: onSwitchToBoth!),
                    HoloTextButton(label: changePlaceLabel, onTap: onChangePlace),
                  ],
                )
          : Wrap(
              spacing: HoloSpace.s2,
              runSpacing: HoloSpace.s2,
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Builder(
                  builder: (button) =>
                      HoloPrimaryButton(label: addKeyLabel, icon: HoloIcons.key, onTap: () => onAddKey(button)),
                ),
                HoloTextButton(label: changePlaceLabel, onTap: onChangePlace),
              ],
            ),
    );
  }
}
