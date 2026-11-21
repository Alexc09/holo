// Onboarding: the bold intro, then Data use · AI · Key ·
// Microphone · Notifications · Done under one segmented progress bar (on a
// phone that can run phone AI, Where AI runs first and, for the phone, a
// Download step: OnboardingState.flow). Steps
// push like a native stack; Back (header or system) goes one step back and,
// on the intro, leaves as v1 did (closes the app on first run, back to
// Settings on a replay). Done saves the choices, sets the first-run flag and
// plays the completion reveal into Home.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/motion/motion.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/content_column.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../home/screens/home_screen.dart';
import '../providers/onboarding_provider.dart';
import '../widgets/completion_reveal.dart';
import '../widgets/onboarding_ai_page.dart';
import '../widgets/onboarding_data_use_page.dart';
import '../widgets/onboarding_done_page.dart';
import '../widgets/onboarding_download_page.dart';
import '../widgets/onboarding_intro.dart';
import '../widgets/onboarding_key_page.dart';
import '../widgets/onboarding_kit.dart';
import '../widgets/onboarding_permission_page.dart';
import '../widgets/onboarding_progress.dart';
import '../widgets/onboarding_stage.dart';
import '../widgets/onboarding_where_page.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key, this.replay = false, this.homePreviewBuilder});

  /// Started again from Settings (`/onboarding?replay=1`).
  final bool replay;

  /// The Home rendered under the reveal's black hold and snapshotted.
  /// Tests pass a stand-in.
  final WidgetBuilder? homePreviewBuilder;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  bool _finishing = false;
  bool _revealing = false;
  bool _introFresh = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(onboardingProvider.notifier).init(replay: widget.replay);
    });
  }

  /// Done → save, flag, then the reveal (spinner ≥ 400 ms: real work).
  Future<void> _finish() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    final started = DateTime.now();
    try {
      await ref.read(onboardingProvider.notifier).finish();
    } catch (_) {
      if (!mounted) return;
      setState(() => _finishing = false);
      showHoloToast(context, 'Couldn’t save your setup', kind: ToastKind.error, sub: 'Try again.');
      return;
    }
    final wait = const Duration(milliseconds: 400) - DateTime.now().difference(started);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    if (!mounted) return;
    HoloHaptics.success();
    if (context.reduceMotion) {
      context.go(HoloRoutes.home);
    } else {
      setState(() => _revealing = true);
    }
  }

  /// Skip (AI → Notifications): keep what was chosen so far, go Home.
  Future<void> _skip() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    try {
      await ref.read(onboardingProvider.notifier).finish();
    } catch (_) {
      if (!mounted) return;
      setState(() => _finishing = false);
      showHoloToast(context, 'Couldn’t save your setup', kind: ToastKind.error, sub: 'Try again.');
      return;
    }
    if (mounted) context.go(HoloRoutes.home);
  }

  Widget _pageFor(OnboardingState s, OnboardingNotifier notifier) => switch (s.step) {
        OnboardingStep.intro => OnboardingIntro(onGetStarted: () => notifier.next(from: OnboardingStep.intro), arriveFresh: _introFresh),
        OnboardingStep.dataUse => OnboardingDataUsePage(declined: s.declined),
        OnboardingStep.ai => const OnboardingAiPage(),
        OnboardingStep.key =>
          OnboardingKeyPage(provider: s.keyProvider, index: s.keyIndex, total: s.keyProviders.length),
        OnboardingStep.mic => const OnboardingPermissionPage(mic: true),
        OnboardingStep.notif => const OnboardingPermissionPage(mic: false),
        OnboardingStep.done =>
          OnboardingDonePage(onFinish: _finish, finishing: _finishing, phoneOnly: s.place == AiPlace.phone),
        OnboardingStep.where => const OnboardingWherePage(),
        OnboardingStep.download => const OnboardingDownloadPage(),
      };

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(onboardingProvider);
    final notifier = ref.read(onboardingProvider.notifier);
    // The colour flood plays on the first open only; coming back from Data
    // use, the push carries the intro in.
    if (s.step != OnboardingStep.intro) _introFresh = false;
    final busy = _finishing || _revealing;

    return PopScope(
      canPop: s.step == OnboardingStep.intro && !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || busy) return;
        notifier.back();
      },
      child: Material(
        type: MaterialType.transparency,
        child: CompletionReveal(
          active: _revealing,
          home: widget.homePreviewBuilder ?? (_) => const HomeScreen(),
          onDone: () {
            if (mounted) context.go(HoloRoutes.home);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              OnboardingStage(pageId: s.pageId, forward: s.forward, child: _pageFor(s, notifier)),
              _Header(
                visible: s.showHeader,
                showBack: s.showBack && !busy,
                showSkip: s.showSkip && !busy,
                progress: s.progress,
                segment: s.segment,
                segments: s.segments,
                onBack: notifier.back,
                onSkip: _skip,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Back · segmented progress · Skip, under the status bar. Hidden on the
/// intro; fades in with the first setup step.
class _Header extends StatelessWidget {
  const _Header({
    required this.visible,
    required this.showBack,
    required this.showSkip,
    required this.progress,
    required this.segment,
    required this.segments,
    required this.onBack,
    required this.onSkip,
  });

  final bool visible;
  final bool showBack;
  final bool showSkip;
  final double progress;
  final int segment;
  final List<String> segments;
  final VoidCallback onBack;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final top = MediaQuery.paddingOf(context).top;
    final dur = context.reduceMotion ? HoloMotion.reducedMotionFade : HoloMotion.s;
    // Skip grows with the font (min 56), as `ObTextButton` does.
    final skipText = TextPainter(
      text: TextSpan(text: 'Skip', style: h.textStyles.button.copyWith(fontSize: HoloFontSize.sm)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final skipW = math.max(56.0, skipText.width.ceilToDouble() + 2 * HoloSpace.s3);
    skipText.dispose();
    // Wide screens: in the content column, over the pages' full-bleed ground.
    final side = HoloLayout.sideInset(MediaQuery.sizeOf(context).width);
    return Positioned(
      left: side,
      right: side,
      top: top,
      height: kObHeaderHeight,
      child: IgnorePointer(
        ignoring: !visible,
        child: ExcludeSemantics(
          excluding: !visible,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: dur,
            curve: HoloMotion.out,
            child: Padding(
              padding: const EdgeInsets.only(left: HoloSpace.s1, right: HoloSpace.s2),
              child: Row(
                children: [
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: AnimatedOpacity(
                      opacity: showBack ? 1 : 0,
                      duration: dur,
                      curve: HoloMotion.out,
                      child: IgnorePointer(
                        ignoring: !showBack,
                        child: ExcludeSemantics(
                          excluding: !showBack,
                          child: HoloPressable(
                            onTap: onBack,
                            semanticLabel: 'Back',
                            focusRadius: HoloRadius.pill,
                            child: Center(child: HoloIcon(HoloIcons.back, size: 22, color: h.text)),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: HoloSpace.s2),
                  Expanded(
                    child: OnboardingProgress(
                      progress: visible ? progress : 0,
                      segment: segment < 0 ? 0 : segment,
                      segments: segments,
                    ),
                  ),
                  const SizedBox(width: HoloSpace.s2),
                  // Skip's slot is 56; without Skip it is the 44 `.ob-bar-gap`,
                  // so the bar is 12 wider on those steps.
                  AnimatedContainer(
                    duration: dur,
                    curve: HoloMotion.out,
                    width: showSkip ? skipW : 44,
                    child: OverflowBox(
                      minWidth: skipW,
                      maxWidth: skipW,
                      alignment: AlignmentDirectional.centerEnd,
                      child: AnimatedOpacity(
                        opacity: showSkip ? 1 : 0,
                        duration: dur,
                        curve: HoloMotion.out,
                        child: IgnorePointer(
                          ignoring: !showSkip,
                          child: ExcludeSemantics(
                            excluding: !showSkip,
                            child: ObTextButton(label: 'Skip', onPressed: onSkip),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
