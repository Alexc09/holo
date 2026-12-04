// Step 6 · Done: the mark, "You're all set", where new
// recordings go (Default folder, standard summary style; no summary style
// with AI on this phone only, which writes no summaries) and "Start using
// holo", which shows a spinner while the choices are saved; the screen then
// plays the completion reveal.

import 'package:flutter/material.dart';

import '../../../core/config/app_text.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import 'onboarding_kit.dart';

class OnboardingDonePage extends StatelessWidget {
  const OnboardingDonePage({super.key, required this.onFinish, required this.finishing, this.phoneOnly = false});

  final VoidCallback onFinish;

  /// Where AI runs is On this phone: no summaries, so no summary style.
  final bool phoneOnly;

  /// Saving: the button shows a spinner.
  final bool finishing;

  @override
  Widget build(BuildContext context) {
    return ObPage(
      body: [
        const Center(
          child: ExcludeSemantics(
            child: SizedBox(
              width: 168,
              height: 150,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  Positioned(left: -30, top: -30, right: -30, bottom: -30, child: AuraGlow(size: Size(228, 210))),
                  HoloHeroLogo(size: 84),
                ],
              ),
            ),
          ),
        ),
        const ObTitle('You’re all set', center: true),
        const ObLead(
          'Tap Record to capture your first conversation. holo transcribes it when you’re ready.',
          center: true,
        ),
        ObNote(
          icon: HoloIcons.folder,
          child: Builder(builder: (context) {
            final h = context.holo;
            // The ☰ is the real menu icon (fonts have no U+2630 glyph).
            return Text.rich(
              TextSpan(children: [
                const TextSpan(text: 'New recordings are saved to '),
                TextSpan(text: 'Default', style: TextStyle(color: h.text, fontWeight: FontWeight.w600)),
                TextSpan(
                  text: phoneOnly
                      ? '. Change it in Settings, or manage folders from the '
                      : ' with the standard summary style. Change either in Settings, or manage folders from the ',
                ),
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: ExcludeSemantics(child: HoloIcon(HoloIcons.menu, size: 16, color: h.text)),
                ),
                const TextSpan(text: ' menu on Home.'),
              ]),
              // The icon has no words, so the spoken text names the button.
              semanticsLabel: phoneOnly ? AppText.setupDoneFoldersSpoken : AppText.setupDoneFoldersStyleSpoken,
              style: h.textStyles.secondary.copyWith(color: h.textMuted),
            );
          }),
        ),
      ],
      footer: ObPrimaryButton(
        label: 'Start using holo',
        beat: false,
        spinner: finishing,
        onPressed: onFinish,
      ),
    );
  }
}
