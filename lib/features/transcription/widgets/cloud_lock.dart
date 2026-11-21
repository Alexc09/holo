// The lock on summaries, chat and Ask while they can't use a cloud AI
// (1.1.8, HANDOFF 6.13 "Summary, Chat and Ask locked"; from holo v2): no
// cloud key while speech runs on the phone, or Where AI runs = On this
// phone. The card ([CloudLockCard]) and its actions: Add key for the summary
// model's provider, or Change where AI runs. Never shown in the cloud
// (cloudLockProvider is null there).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../settings/widgets/key_tray.dart' show openKeyTray;
import '../providers/phone_ai_view.dart';
import 'transcript_states.dart';

/// The key tray for the summary model's provider (an OpenAI-compatible
/// model: Settings › Custom models).
void addCloudKey(BuildContext context, WidgetRef ref, {BuildContext? origin}) {
  final model = ref.read(cloudKeyModelProvider);
  if (model.apiProvider.perModelKey) {
    unawaited(context.push(HoloRoutes.settingsPage(SettingsPage.custom)));
  } else {
    unawaited(openKeyTray(context, model.apiProvider, origin: origin != null && origin.mounted ? origin : null));
  }
}

/// Where the user changes Where AI runs: the top of Settings › Models &
/// defaults (HANDOFF 6.13 says Local inference; Where AI runs lives in
/// Models & defaults on main, see FOR_DESIGN_AGENT.md 1.1.8 build notes).
void changeWhereAiRuns(BuildContext context) =>
    unawaited(context.push(HoloRoutes.settingsPage(SettingsPage.models)));

/// [CloudLockCard] for [lock], wired to the actions above. [ask]: "Ask needs
/// a cloud key" (Chat, the Ask page), else "Summaries need a cloud key".
Widget cloudLockCard(BuildContext context, WidgetRef ref, CloudAiLock lock, {required bool ask}) => CloudLockCard(
      ask: ask,
      keySaved: lock == CloudAiLock.phoneOnly,
      onAddKey: (button) => addCloudKey(context, ref, origin: button),
      onChangePlace: () => changeWhereAiRuns(context),
    );

/// Where Send was on the switched-off composer: Add key, or Change where AI
/// runs when the key is saved but AI runs on this phone only.
Widget cloudLockComposerAction(BuildContext context, WidgetRef ref, CloudAiLock lock) => lock == CloudAiLock.needsKey
    ? Builder(
        builder: (button) =>
            HoloTextButton(label: CloudLockCard.addKeyLabel, onTap: () => addCloudKey(context, ref, origin: button)))
    : HoloTextButton(label: CloudLockCard.changePlaceLabel, onTap: () => changeWhereAiRuns(context));

/// Summaries, chat and Ask use a cloud AI and there is no key for them, or
/// AI is set to run on this phone only ([keySaved]). [onAddKey] opens the
/// key tray from the button; [onChangePlace] goes to Where AI runs.
class CloudLockCard extends StatelessWidget {
  const CloudLockCard({
    super.key,
    required this.ask,
    required this.keySaved,
    required this.onAddKey,
    required this.onChangePlace,
  });

  final bool ask;
  final bool keySaved;
  final ValueChanged<BuildContext> onAddKey;
  final VoidCallback onChangePlace;

  static const summaryTitle = 'Summaries need a cloud key';
  static const askTitle = 'Ask needs a cloud key';
  static const body = 'Transcripts and tags run on this phone. Summaries and Ask use a cloud AI: '
      'bring your own key and pay the provider only for what you use.';
  static const phoneOnlyBody =
      'AI is set to run on this phone only. Summaries and Ask use a cloud AI: pick Phone and cloud to use your key.';
  static const addKeyLabel = 'Add key';
  static const changePlaceLabel = 'Change where AI runs';

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return StateCard(
      key: const ValueKey('cloud-lock'),
      icon: HoloIcon(HoloIcons.key, size: 22, color: holo.textMuted),
      iconFill: holo.text.withValues(alpha: .07),
      title: ask ? askTitle : summaryTitle,
      body: keySaved ? phoneOnlyBody : body,
      titleStyle: holo.textStyles.barTitle,
      action: keySaved
          ? HoloPrimaryButton(label: changePlaceLabel, onTap: onChangePlace)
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
