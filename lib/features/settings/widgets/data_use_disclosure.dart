// The prominent data-use disclosure (Play policy): shown from About ›
// "How holo uses your data", and every time Auto-transcribe is turned on
// (Decline / "Agree & turn on").
//
// The bullets come from onboarding's shared `dataUseBullets`, so the two
// screens never disagree. Onboarding (S5) owns its own consent step.

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../onboarding/data_use_copy.dart';
import 'holo_dialog.dart';
import 'settings_kit.dart';

/// Shows the disclosure. With [agreeLabel] the buttons are Decline /
/// [agreeLabel] and the result says whether the user agreed (the consent
/// is then saved); without it there is one "Got it" button.
Future<bool> showDataUseDisclosure(BuildContext context, {String? agreeLabel}) async {
  final agreed = await showHoloDialog<bool>(
    context,
    builder: (ctx) => HoloDialogPanel(
      alert: true,
      icon: HoloIcons.shield,
      title: 'How holo uses your data',
      message: 'Before anything leaves your phone, here’s what gets sent and where.',
      body: const DisclosureList(),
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

/// `data_use_consent=true` plus the time it was given.
Future<void> saveDataUseConsent() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool(PrefKeys.dataUseConsent, true);
  await prefs.setString(PrefKeys.dataUseConsentAt, DateTime.now().toIso8601String());
}

/// `.disclosure-list`: icon + bold lead + 14 textMuted.
class DisclosureList extends StatelessWidget {
  const DisclosureList({super.key});

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final style = h.textStyles.secondary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (icon, runs) in dataUseBullets)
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
