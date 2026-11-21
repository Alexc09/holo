// The prominent data-use disclosure (Play policy): shown from About ›
// "How holo uses your data", and every time Auto-transcribe is turned on
// (Decline / "Agree & turn on").
//
// The bullets come from onboarding's shared `dataUseBulletsFor`, so the two
// screens never disagree; a phone that can run phone AI also gets "Made on
// this phone" first (1.1.8). Onboarding (S5) owns its own consent step.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';
import '../../../core/local_ai/phone_ai_support.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../onboarding/data_use_copy.dart';
import 'holo_dialog.dart';
import 'settings_kit.dart';

/// Shows the disclosure. With [agreeLabel] the buttons are Decline /
/// [agreeLabel] and the result says whether the user agreed (the consent
/// is then saved); without it there is one "Got it" button.
Future<bool> showDataUseDisclosure(BuildContext context, {String? agreeLabel}) async {
  // The phone bullet only where this phone can run phone AI (asked here, so
  // the dialog needs no ProviderScope).
  final phoneAi = await PhoneAiSupport.instance.isAvailable();
  if (!context.mounted) return false;
  final agreed = await showHoloDialog<bool>(
    context,
    builder: (ctx) => HoloDialogPanel(
      alert: true,
      icon: HoloIcons.shield,
      title: 'How holo uses your data',
      message: 'Before anything leaves your phone, here’s what gets sent and where.',
      body: DisclosureList(phoneAi: phoneAi),
      actions: agreeLabel == null
          ? [
              HoloButton(
                label: 'Got it',
                autofocus: true,
                onTap: () => Navigator.of(ctx).pop(false),
              ),
            ]
          : [
              HoloButton(
                label: 'Decline',
                kind: HoloButtonKind.text,
                onTap: () => Navigator.of(ctx).pop(false),
              ),
              HoloButton(label: agreeLabel, onTap: () => Navigator.of(ctx).pop(true)),
            ],
    ),
  );
  if (agreeLabel != null && agreed == true) await saveDataUseConsent();
  return agreed ?? false;
}

/// Whether the user agreed (onboarding, this disclosure). Without it nothing
/// that sends audio or text to an AI provider may run (D-S9).
Future<bool> hasDataUseConsent() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getBool(PrefKeys.dataUseConsent) == true;
}

/// Before a tapped AI action (Transcribe, Summarize, tags, chat): true with
/// consent on file; otherwise shows this disclosure (Decline / "Agree &
/// continue", as in onboarding) and returns the choice. Onboarding's declined
/// view promises this: "holo shows this choice again".
Future<bool> ensureDataUseConsent(BuildContext context) async {
  if (await hasDataUseConsent()) return true;
  if (!context.mounted) return false;
  return showDataUseDisclosure(context, agreeLabel: 'Agree & continue');
}

/// `data_use_consent=true` plus the time it was given.
Future<void> saveDataUseConsent() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool(PrefKeys.dataUseConsent, true);
  await prefs.setString(PrefKeys.dataUseConsentAt, DateTime.now().toIso8601String());
}

/// Settings › About & privacy › "Send data to AI providers" off:
/// `data_use_consent=false` plus the time, as onboarding's Decline stores it.
Future<void> withdrawDataUseConsent() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool(PrefKeys.dataUseConsent, false);
  await prefs.setString(PrefKeys.dataUseConsentAt, DateTime.now().toIso8601String());
}

/// The saved choice for the About & privacy switch: the time agreed, or null
/// when declined or never asked. Invalidate after a change.
final dataUseConsentProvider = FutureProvider.autoDispose<DateTime?>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(PrefKeys.dataUseConsent) != true) return null;
  return DateTime.tryParse(prefs.getString(PrefKeys.dataUseConsentAt) ?? '') ?? DateTime.now();
});

/// `.disclosure-list`: icon + bold lead + 14 textMuted.
/// [phoneAi]: this phone can run phone AI, so the list leads with "Made on
/// this phone".
class DisclosureList extends StatelessWidget {
  const DisclosureList({super.key, this.phoneAi = false});
  final bool phoneAi;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final style = h.textStyles.secondary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (icon, runs) in dataUseBulletsFor(phoneAi: phoneAi))
          Padding(
            padding: const EdgeInsets.only(bottom: HoloSpace.s3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: HoloIcon(icon, size: 20, color: h.text),
                ),
                const SizedBox(width: HoloSpace.s3),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        for (final (text, bold) in runs)
                          TextSpan(
                            text: text,
                            style: bold ? style.copyWith(color: h.text, fontWeight: FontWeight.w600) : null,
                          ),
                      ],
                    ),
                    style: style,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
