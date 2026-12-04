// Settings index: a short list of groups with a
// live subtitle per row. Each row pushes its own page (HoloPage, 260 ms in /
// 200 ms back); API usage, Help and onboarding replay are their own routes.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/local_ai/phone_ai_support.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/services/key_health.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/theme_provider.dart';
import '../../../core/utils/constants.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/phone_glyph.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/ai_place.dart';
import '../../local_ai/providers/local_models_provider.dart';
import '../../voices/providers/voice_providers.dart';
import '../../voices/screens/voice_profiles_page.dart';
import '../providers/custom_models_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/key_tray.dart' show savedKey;
import '../widgets/settings_kit.dart';
import 'about_page.dart';
import 'api_keys_page.dart';
import 'appearance_page.dart';
import 'custom_models_page.dart';
import 'models_page.dart';
import 'phone/local_inference_page.dart';
import 'phone/local_model_lines.dart' show localInferenceStatus;
import 'prompts_page.dart';
import 'storage_page.dart';
import 'tags_page.dart';

/// Page names as the index rows and the page titles show them.
String settingsPageLabel(SettingsPage p) => switch (p) {
      SettingsPage.appearance => 'Appearance',
      SettingsPage.keys => 'API keys',
      SettingsPage.models => 'Models & defaults',
      SettingsPage.phone => 'Local inference',
      SettingsPage.tags => 'Tags',
      SettingsPage.custom => 'Custom models',
      SettingsPage.prompts => 'Prompts',
      SettingsPage.voices => 'Voice profiles',
      SettingsPage.storage => 'Storage & backup',
      SettingsPage.about => 'About & privacy',
    };

HoloIcons _iconFor(SettingsPage p) => switch (p) {
      SettingsPage.appearance => HoloIcons.palette,
      SettingsPage.keys => HoloIcons.key,
      SettingsPage.models => HoloIcons.cpu,
      SettingsPage.phone => HoloIcons.cpu,
      SettingsPage.tags => HoloIcons.tag,
      SettingsPage.custom => HoloIcons.sliders,
      SettingsPage.prompts => HoloIcons.prompt,
      SettingsPage.voices => HoloIcons.users,
      SettingsPage.storage => HoloIcons.storage,
      SettingsPage.about => HoloIcons.shield,
    };

/// All-time API spend for the "API usage & costs" row (fresh on each visit),
/// and whether some of it couldn't be priced (an OpenAI-compatible model
/// saved without prices).
final _spentSoFarProvider = FutureProvider.autoDispose<({double usd, bool unknown})>((ref) async {
  final db = ref.watch(databaseProvider);
  return (usd: await db.getTotalCost(), unknown: (await db.getUnknownCostOperations()).isNotEmpty);
});

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider).valueOrNull ?? const SettingsState();
    final theme = ref.watch(themeProvider);
    final custom = ref.watch(customModelsProvider);
    final models = ref.watch(allModelsProvider);
    final spent = ref.watch(_spentSoFarProvider).valueOrNull;
    final people = ref.watch(voicePeopleProvider).valueOrNull?.length ?? 0;

    final connected = ApiProvider.keyed.where((p) => savedKey(s, p).trim().isNotEmpty).length;
    final chat = resolveModel(models, s.defaultChatModel, AppConstants.defaultChatModel);

    // Local inference only where this phone can run phone AI; elsewhere the
    // AI group is 1.1.7's.
    final phoneAi = ref.watch(phoneAiSupportProvider).valueOrNull ?? false;
    // Why Ask can't run, named as its lock card names it: only while AI runs
    // on this phone only (a keyless chat pick is no lock, 2026-11-28).
    final chatLine = phoneAi && ref.watch(cloudAiLockProvider) == CloudAiLock.phoneOnly
        ? AppText.phoneOnlyLockTitle
        : 'Chat: ${chat.displayName}';
    String help(SettingsPage p) => switch (p) {
          SettingsPage.appearance => '${theme.label} theme',
          SettingsPage.keys => '$connected of ${ApiProvider.keyed.length} providers connected',
          SettingsPage.models => '$chatLine · auto-transcribe ${s.autoTranscribe ? 'on' : 'off'}',
          SettingsPage.phone => localAiOnIphone() ? AppText.localInferenceRowIphone : 'Phone models, GPU and CPU',
          SettingsPage.tags =>
            '${plural(s.configuredTags.length, 'allowed tag')} · auto-tag ${s.autoTag ? 'on' : 'off'}',
          SettingsPage.custom => plural(custom.length, 'custom model'),
          SettingsPage.prompts => 'Summary and tagging instructions',
          SettingsPage.voices =>
            people > 0 ? '${plural(people, 'person', 'people')} · voices stay on this phone' : 'Name speakers by their voice',
          SettingsPage.storage => 'Recordings folder, quality, backup and restore',
          SettingsPage.about => 'Data use, privacy policy, licenses',
        };

    Widget row(SettingsPage p) => p == SettingsPage.phone
        ? _LocalInferenceRow(help: help(p))
        : SettingsRow(
            icon: _iconFor(p),
            label: settingsPageLabel(p),
            help: help(p),
            onTap: () => context.push(HoloRoutes.settingsPage(p)),
          );

    return SettingsScaffold(
      barTitle: '',
      title: 'Settings',
      onBack: () => settingsBack(context, fallback: HoloRoutes.home),
      children: [
        SettingsGroup(children: [row(SettingsPage.appearance)]),
        const GroupLabel('AI'),
        SettingsGroup(
          children: [
            for (final p in [
              SettingsPage.keys,
              SettingsPage.models,
              if (phoneAi) SettingsPage.phone,
              SettingsPage.tags,
              SettingsPage.custom,
              SettingsPage.prompts,
            ])
              row(p),
          ],
        ),
        const GroupLabel('People'),
        SettingsGroup(children: [row(SettingsPage.voices)]),
        const GroupLabel('Data'),
        SettingsGroup(
          children: [
            row(SettingsPage.storage),
            SettingsRow(
              icon: HoloIcons.chart,
              label: 'API usage & costs',
              help: spent == null
                  ? 'What each request cost'
                  : spent.unknown && spent.usd <= 0
                      ? 'Cost unknown so far'
                      : '${holoCost(spent.usd, unknown: spent.unknown)} spent so far',
              onTap: () => context.push(HoloRoutes.usage),
            ),
            row(SettingsPage.about),
          ],
        ),
        const GroupLabel('Help'),
        SettingsGroup(
          bottom: 0,
          children: [
            SettingsRow(
              icon: HoloIcons.help,
              label: 'How to use holo',
              help: 'Recording, transcripts, summaries and chat',
              onTap: () => context.push(HoloRoutes.help),
            ),
            SettingsRow(
              icon: HoloIcons.refresh,
              label: 'Show onboarding again',
              help: 'Replay the welcome and setup steps',
              onTap: () => context.push(HoloRoutes.onboardingReplay),
            ),
          ],
        ),
      ],
    );
  }
}

/// Local inference's index row: a phone glyph and its status on the right
/// ("Ready · 942 MB", "Downloading 42%", "Off", …).
class _LocalInferenceRow extends ConsumerWidget {
  const _LocalInferenceRow({required this.help});
  final String help;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final place = ref.watch(aiPlaceProvider);
    // In the cloud it says "Off" without starting the download notifier.
    final status = localInferenceStatus(place == AiPlace.cloud ? null : ref.watch(localModelsProvider), place);
    // The status wraps within a third of the row, so a narrow screen or
    // large text never pushes the label out.
    return LayoutBuilder(
      builder: (context, box) => SettingsRow(
        key: const ValueKey('settings-row-phone'),
        leading: PhoneGlyph(size: 22, color: h.textMuted),
        label: settingsPageLabel(SettingsPage.phone),
        help: help,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth / 3),
              child: Text(
                status,
                textAlign: TextAlign.end,
                style: HoloType.tabular(h.textStyles.caption.copyWith(fontWeight: FontWeight.w400)),
              ),
            ),
            const SizedBox(width: HoloSpace.s2),
            HoloIcon(HoloIcons.chevRight, size: 20, color: h.textSubtle),
          ],
        ),
        onTap: () => context.push(HoloRoutes.settingsPage(SettingsPage.phone)),
      ),
    );
  }
}

/// `/settings/:page`: one sub-page, pushed over the index.
class SettingsSubPage extends StatelessWidget {
  const SettingsSubPage({super.key, required this.page});
  final SettingsPage page;

  @override
  Widget build(BuildContext context) => switch (page) {
        SettingsPage.appearance => const AppearancePage(),
        SettingsPage.keys => const ApiKeysPage(),
        SettingsPage.models => const ModelsPage(),
        SettingsPage.phone => const LocalInferencePage(),
        SettingsPage.tags => const TagsPage(),
        SettingsPage.custom => const CustomModelsPage(),
        SettingsPage.prompts => const PromptsPage(),
        SettingsPage.voices => const VoiceProfilesPage(),
        SettingsPage.storage => const StoragePage(),
        SettingsPage.about => const AboutPage(),
      };
}

/// The shell every sub-page uses: back bar "Settings" + the page title.
class SettingsSubPageScaffold extends StatelessWidget {
  const SettingsSubPageScaffold({super.key, required this.page, required this.children});
  final SettingsPage page;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      SettingsScaffold(barTitle: 'Settings', title: settingsPageLabel(page), children: children);
}
