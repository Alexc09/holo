// Step 1 · Data use: where the
// data goes, then Agree & continue or Decline. Agreeing stores
// `data_use_consent` = true with the time; declining stores false and shows
// the record-only view (D-S9). On a replay with consent on file the step is
// read-only (one Continue). Where AI runs = Both: the list leads with what
// stays on the phone, and the declined view says which jobs still run there
// (a replay into Both keeps the picks, so they may be cloud ones).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_text.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/services/model_pick.dart';
import '../../settings/widgets/privacy_policy.dart';
import '../data_use_copy.dart';
import '../providers/onboarding_provider.dart';
import 'onboarding_kit.dart';

class OnboardingDataUsePage extends ConsumerWidget {
  const OnboardingDataUsePage({super.key, required this.declined});

  /// Which view this page is (the stage keeps the old page on screen while
  /// the new one slides in, so it can't read this from the state).
  final bool declined;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return declined ? _Declined(ref: ref) : _Disclosure(ref: ref);
  }
}

class _Disclosure extends StatelessWidget {
  const _Disclosure({required this.ref});
  final WidgetRef ref;

  Future<void> _openPolicy(BuildContext context) =>
      openPrivacyPolicy(context, placeholderSub: 'Everything it covers is on this page.');

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final notifier = ref.read(onboardingProvider.notifier);
    final onFile = ref.watch(onboardingProvider.select((s) => s.consentOnFile));
    final bullets = dataUseBulletsFor(phoneAi: ref.read(onboardingProvider).place == AiPlace.both);

    final Widget footer;
    if (onFile != null) {
      footer = ObPrimaryButton(label: 'Continue', onPressed: () => notifier.next(from: OnboardingStep.dataUse));
    } else {
      footer = ObButtonPair(
        secondaryLabel: 'Decline',
        primaryLabel: 'Agree & continue',
        secondary: ObOutlineButton(label: 'Decline', onPressed: () => notifier.decline()),
        primary: ObPrimaryButton(label: 'Agree & continue', onPressed: () => notifier.agree()),
      );
    }

    return ObPage(
      body: [
        const ObTitle('Before you record'),
        const ObLead('holo has no server. Here’s exactly where your data goes when you use AI features.'),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < bullets.length; i++) ...[
              if (i > 0) const SizedBox(height: HoloSpace.s4),
              MergeSemantics(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: HoloIcon(bullets[i].$1, size: 20, color: h.text),
                    ),
                    const SizedBox(width: HoloSpace.s3),
                    Expanded(child: obRichText(context, bullets[i].$2)),
                  ],
                ),
              ),
            ],
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              onFile != null
                  ? 'You agreed on ${_date(onFile)}. You can read this again any time in Settings → About & privacy.'
                  : 'You can read this again any time in Settings → About & privacy.',
              style: h.textStyles.secondary.copyWith(fontSize: 12, color: h.textSubtle),
            ),
            const SizedBox(height: HoloSpace.s1),
            ObTextButton(label: 'Privacy policy', underline: true, onPressed: () => _openPolicy(context)),
          ],
        ),
      ],
      footer: footer,
    );
  }

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static String _date(DateTime d) {
    final l = d.toLocal();
    return '${l.day} ${_months[l.month - 1]} ${l.year}';
  }
}

/// After Decline (D-S9): recording keeps working, AI features stay off and
/// ask again when used.
class _Declined extends StatelessWidget {
  const _Declined({required this.ref});
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final notifier = ref.read(onboardingProvider.notifier);
    final s = ref.read(onboardingProvider);
    // A first setup into Both starts speech and tags on the phone; a replay
    // keeps the picks the user has, so it reads them.
    final settings = ref.read(settingsProvider).valueOrNull;
    bool onPhone(ModelJob job, String? id) => !s.replay || (id != null && isPhoneModelFor(job, id));
    final phoneSpeech = s.place == AiPlace.both && onPhone(ModelJob.speech, settings?.defaultTranscriptionModel);
    final phoneTags = phoneSpeech && onPhone(ModelJob.tags, settings?.defaultTagModel);
    // Setup never moves the summary pick, so it is read on a first setup too.
    final summaryId = settings?.defaultSummaryModel;
    final phoneSummary = phoneSpeech && summaryId != null && isPhoneModelFor(ModelJob.summary, summaryId);
    return ObPage(
      body: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ExcludeSemantics(
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: h.surface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: h.line),
              ),
              child: Center(child: HoloIcon(HoloIcons.shield, size: 32, color: h.accentText)),
            ),
          ),
        ),
        const ObTitle('Recording still works'),
        // Both with phone speech: what still runs on the phone.
        if (phoneSpeech) ...[
          ObLead(switch ((phoneTags, phoneSummary)) {
            (true, true) => AppText.declinedPhoneSpeechTagsSummary,
            (true, false) => AppText.declinedPhoneSpeechTags,
            (false, true) => AppText.declinedPhoneSpeechSummary,
            (false, false) => AppText.declinedPhoneSpeech,
          }),
          ObNote(
            icon: HoloIcons.info,
            child: obRichText(context, [
              (phoneSummary ? 'When you open ' : 'When you tap ', false),
              (phoneSummary ? 'Ask' : 'Summarize', true),
              (' later, holo shows this choice again.', false),
            ]),
          ),
        ] else ...[
          const ObLead(
            'holo will record and keep everything on this phone. Transcripts, summaries and chat stay off, '
            'because they need to send data to an AI provider.',
          ),
          ObNote(
            icon: HoloIcons.info,
            child: obRichText(context, const [
              ('When you tap ', false),
              ('Transcribe', true),
              (' or ', false),
              ('Summarize', true),
              (' later, holo shows this choice again.', false),
            ]),
          ),
        ],
      ],
      footer: ObButtonPair(
        secondaryLabel: 'Review again',
        primaryLabel: 'Continue without AI',
        secondary: ObOutlineButton(label: 'Review again', onPressed: notifier.reviewAgain),
        primary: ObPrimaryButton(label: 'Continue without AI', onPressed: notifier.continueWithoutAi),
      ),
    );
  }
}
