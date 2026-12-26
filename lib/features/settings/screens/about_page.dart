// Settings › About & privacy: brand block, data-use disclosure, privacy
// policy (openPrivacyPolicy, shared with onboarding: the in-app page, D27),
// licences (Flutter's licence page, v1), onboarding replay, version/build
// (package_info_plus) and the FFmpeg notice (v1's LGPL-3.0 text).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../core/config/app_text.dart';
import '../../../core/config/app_tuning.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../local_ai/providers/ai_place.dart';
import '../../onboarding/data_use_copy.dart';
import '../../transcription/services/background_transcription_manager.dart';
import '../providers/settings_provider.dart';
import '../widgets/data_use_disclosure.dart';
import '../widgets/privacy_policy.dart';
import '../widgets/settings_kit.dart';
import 'settings_screen.dart';

final _packageInfoProvider = FutureProvider<PackageInfo>((ref) => PackageInfo.fromPlatform());

/// On: the same disclosure as onboarding (Decline / Agree & continue).
/// Off: [withdrawDataUse].
Future<void> _setDataUse(BuildContext context, WidgetRef ref, bool on) async {
  if (on) {
    await showDataUseDisclosure(context, agreeLabel: 'Agree & continue');
  } else {
    await withdrawDataUse(ref.read);
  }
  ref.invalidate(dataUseConsentProvider);
}

/// Consent withdrawn at once: waiting transcriptions leave the line and
/// Auto-transcribe turns off, so nothing more is sent.
Future<void> withdrawDataUse(T Function<T>(ProviderListenable<T> provider) read) async {
  await withdrawDataUseConsent();
  await read(backgroundTranscriptionProvider.notifier).cancelAllQueued();
  final s = read(settingsProvider).valueOrNull;
  if (s != null && s.autoTranscribe) await read(settingsProvider.notifier).toggleAutoTranscribe();
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "11 Nov 2026", as onboarding's "You agreed on …".
String _date(DateTime d) {
  final l = d.toLocal();
  return '${l.day} ${_months[l.month - 1]} ${l.year}';
}

/// `ffmpeg.aboutNotice` in assets/config/app.json, links filled in.
String get ffmpegNotice => appTuning.ffmpegAboutNotice;

/// The switch's line while nothing may be sent: what the phone's own models
/// still do with the current picks.
String _declinedHelp(AiRouting ai) {
  final phoneSummary = ai.summaries == JobPlace.phone;
  if (ai.speech == JobPlace.phone) {
    return declinedPhoneSpeechText(tags: ai.tags == JobPlace.phone, summary: phoneSummary);
  }
  if (phoneSummary) return AppText.declinedPhoneSummary;
  return 'Recording still works. Transcripts, summaries and chat stay off.';
}

class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final info = ref.watch(_packageInfoProvider).valueOrNull;
    final version = info?.version ?? '…';
    final build = info?.buildNumber ?? '…';
    final agreedAt = ref.watch(dataUseConsentProvider).valueOrNull;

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
            SwitchRow(
              label: 'Send data to AI providers',
              help: agreedAt == null
                  ? _declinedHelp(ref.watch(aiRoutingProvider))
                  : 'You agreed on ${_date(agreedAt)}. Turn off to stop sending anything.',
              value: agreedAt != null,
              onChanged: (on) => _setDataUse(context, ref, on),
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
        LegalText(ffmpegNotice),
      ],
    );
  }
}
