// Settings › About & privacy › Privacy policy (D27): the whole policy, in
// the app, no browser. Text from privacy_policy_copy.dart (shared with
// docs/PRIVACY.md); each section is a group label over a panel. The text is
// selectable so a provider's policy address can be copied; Back or a tap
// outside only clears a selection (QA T8).

import 'package:flutter/material.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/clearable_selection_area.dart';
import '../privacy_policy_copy.dart';
import '../widgets/settings_kit.dart';

class PrivacyPolicyPage extends StatelessWidget {
  const PrivacyPolicyPage({super.key});

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return SettingsScaffold(
      barTitle: 'About & privacy',
      title: privacyPolicyTitle,
      // Pushed as a plain route (also from onboarding), so pop that route.
      onBack: () => Navigator.of(context).maybePop(),
      children: [
        ClearableSelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s1),
                child: Text(privacyPolicyUpdated, style: h.textStyles.meta),
              ),
              const SizedBox(height: HoloSpace.s3),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s1),
                child: Text(privacyPolicyIntro, style: h.textStyles.body),
              ),
              const SizedBox(height: HoloSpace.s5),
              for (final s in privacyPolicySections) ...[
                GroupLabel(s.title),
                SettingsPanel(bottom: HoloSpace.s5, child: _SectionBody(s.lines)),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SectionBody extends StatelessWidget {
  const _SectionBody(this.lines);
  final List<PolicyLine> lines;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final style = h.textStyles.secondary;
    Widget text(PolicyLine l) => Text.rich(
          TextSpan(
            children: [
              if (l.lead != null)
                TextSpan(text: l.lead, style: style.copyWith(color: h.text, fontWeight: FontWeight.w600)),
              TextSpan(text: l.text),
            ],
          ),
          style: style,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < lines.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : HoloSpace.s3),
            child: lines[i].bullet
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExcludeSemantics(child: Text('•', style: style.copyWith(color: h.text))),
                      const SizedBox(width: HoloSpace.s2),
                      Expanded(child: text(lines[i])),
                    ],
                  )
                : text(lines[i]),
          ),
      ],
    );
  }
}
