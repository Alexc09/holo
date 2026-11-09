// Settings › About & privacy: brand block, data-use disclosure, privacy
// policy (openPrivacyPolicy, shared with onboarding: the in-app page, D27),
// licences (Flutter's licence page, v1), onboarding replay, version/build
// (package_info_plus) and the FFmpeg notice (v1's LGPL-3.0 text).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../widgets/data_use_disclosure.dart';
import '../widgets/privacy_policy.dart';
import '../widgets/settings_kit.dart';
import 'settings_screen.dart';

final _packageInfoProvider = FutureProvider<PackageInfo>((ref) => PackageInfo.fromPlatform());

const ffmpegNotice = 'Includes FFmpeg (https://ffmpeg.org), used under the LGPL-3.0, '
    'linked as separate shared libraries and not modified by holo. '
    'Source: github.com/sk3llo/ffmpeg-kit/tree/android-apple-8.1.2';

class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final info = ref.watch(_packageInfoProvider).valueOrNull;
    final version = info?.version ?? '…';
    final build = info?.buildNumber ?? '…';

    return SettingsSubPageScaffold(
      page: SettingsPage.about,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s1, 0, HoloSpace.s1, HoloSpace.s5),
          child: MergeSemantics(
            child: Row(
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: h.surface,
                    borderRadius: BorderRadius.circular(HoloRadius.sheet),
                    border: Border.all(color: h.line),
                  ),
                  alignment: Alignment.center,
                  child: const HoloHeroLogo(size: 56),
                ),
                const SizedBox(width: HoloSpace.s4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('holo', style: h.textStyles.dialogTitle.copyWith(letterSpacing: -0.22)),
                      const SizedBox(height: 2),
                      Text('Version $version', style: h.textStyles.secondary),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        SettingsGroup(
          children: [
            SettingsRow(
              icon: HoloIcons.shield,
              label: 'How holo uses your data',
              help: 'What gets sent where, and when',
              onTap: () => showDataUseDisclosure(context),
            ),
            SettingsRow(
              icon: HoloIcons.lock,
              label: 'Privacy policy',
              help: 'What holo keeps, and what it shares',
              onTap: () => openPrivacyPolicy(context),
            ),
            SettingsRow(
              icon: HoloIcons.file,
              label: 'Open source licenses',
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'holo',
                applicationVersion: info == null ? null : '$version ($build)',
              ),
            ),
            SettingsRow(
              icon: HoloIcons.refresh,
              label: 'Show onboarding again',
              help: 'Replay the welcome and setup steps',
              onTap: () => context.push(HoloRoutes.onboardingReplay),
            ),
          ],
        ),
        SettingsPanel(
          bottom: HoloSpace.s4,
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s2),
          child: KeyValueList([('Version', version), ('Build', build)]),
        ),
        const LegalText(ffmpegNotice),
      ],
    );
  }
}
