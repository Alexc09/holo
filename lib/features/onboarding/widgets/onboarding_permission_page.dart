// Steps 4 and 5 · Microphone and Notifications: a primer
// before Android's own dialog. v1 permission logic (permission_handler):
// status on open and on every return to the app; once Android stops asking,
// the button opens app settings (notifications: holo's notification settings,
// also before Android 13, which has no prompt). A grant draws the check and moves on after
// 720 ms. Both steps can be skipped (D-S10).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/theme/holo_tokens.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../providers/onboarding_provider.dart';
import 'onboarding_kit.dart';

class OnboardingPermissionPage extends ConsumerStatefulWidget {
  const OnboardingPermissionPage({super.key, required this.mic});

  /// Microphone (true) or notifications (false); fixed per page.
  final bool mic;

  @override
  ConsumerState<OnboardingPermissionPage> createState() => _OnboardingPermissionPageState();
}

class _OnboardingPermissionPageState extends ConsumerState<OnboardingPermissionPage> with WidgetsBindingObserver {
  Timer? _advance;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(onboardingProvider.notifier).refreshPermissions();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _advance?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from Android Settings: the user may have allowed it there.
    if (state == AppLifecycleState.resumed) ref.read(onboardingProvider.notifier).refreshPermissions();
  }

  OnboardingStep get _step => widget.mic ? OnboardingStep.mic : OnboardingStep.notif;

  Future<void> _ask() async {
    if (_asking) return;
    setState(() => _asking = true);
    final granted = await ref.read(onboardingProvider.notifier).requestPermission(mic: widget.mic);
    if (!mounted) return;
    setState(() => _asking = false);
    if (granted) _scheduleAdvance();
  }

  void _scheduleAdvance() {
    HoloHaptics.success();
    _advance?.cancel();
    _advance = Timer(const Duration(milliseconds: 720), () {
      if (!mounted) return;
      // Only if the user is still on this step.
      ref.read(onboardingProvider.notifier).next(from: _step);
    });
  }

  @override
  Widget build(BuildContext context) {
    final notifier = ref.read(onboardingProvider.notifier);
    final view = ref.watch(onboardingProvider.select((s) => widget.mic ? s.mic : s.notif));
    // On this phone only: transcribing uploads nothing either. (Both can fall
    // back to the cloud while its speech models aren't downloaded.)
    final phoneOnly = ref.watch(onboardingProvider.select((s) => s.place == AiPlace.phone));
    ref.listen(onboardingProvider.select((s) => widget.mic ? s.mic.granted : s.notif.granted), (prev, next) {
      // Granted in Android Settings while away.
      if (prev == false && next && !_asking && _advance == null) _scheduleAdvance();
    });
    final mic = widget.mic;
    final granted = view.granted;

    final title = mic
        ? (granted ? 'Microphone is on' : 'holo needs your microphone')
        : (granted ? 'Notifications are on' : 'Know when it’s ready');
    // "Android will ask next" only while there is still a system prompt to come
    // (after "Don't allow" twice Android never asks again).
    final asksNext = !granted && !view.permanentlyDenied;
    final lead = mic
        ? (phoneOnly
            ? '${asksNext ? 'Android will ask next. ' : ''}holo only listens while you record. Recordings stay on '
                'this phone: speech to text runs here too.'
            : '${asksNext ? 'Android will ask next. ' : ''}holo only listens while you record, and the audio stays on this phone '
                'until you choose to transcribe it.')
        : 'Notifications show the recording controls and tell you when a transcript or summary is ready.';
    final deniedNote = mic
        ? (view.permanentlyDenied
            ? 'holo can’t record without the microphone, and Android won’t ask again. Turn it on in Settings › Apps › holo › Permissions.'
            : 'holo can’t record without the microphone. You can allow it here, or later in Android Settings → Apps → holo.')
        : (view.permanentlyDenied
            // No prompt to come (before Android 13, or after "Don't allow"
            // twice): the button opens holo's notification settings.
            ? 'Notifications are off for holo. Turn them on in Android settings, then come back here. '
                'Recording still works without them.'
            : 'No problem. Recording still works, but you won’t get its controls in the notification shade or an alert when '
                'a transcript is ready.');
    final allow = mic ? 'Allow microphone' : 'Allow notifications';

    final Widget footer;
    if (granted) {
      footer = ObPrimaryButton(label: 'Continue', onPressed: () => notifier.next(from: _step));
    } else {
      footer = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ObPrimaryButton(
            label: view.permanentlyDenied ? 'Open Android settings' : allow,
            beat: false,
            busy: _asking,
            onPressed: _ask,
          ),
          // The design has "Not now" on Notifications only; the mic step
          // can still be skipped from the header (D-S10).
          if (!mic) ...[
            const SizedBox(height: HoloSpace.s2),
            Center(child: ObTextButton(label: 'Not now', onPressed: _asking ? null : () => notifier.next(from: _step))),
          ],
        ],
      );
    }

    return ObPage(
      body: [
        // `.ob-primer { margin-block: s2 s1 }`.
        Padding(
          padding: const EdgeInsets.only(top: HoloSpace.s2, bottom: HoloSpace.s1),
          child: Center(child: _Primer(mic: mic, granted: granted)),
        ),
        ObTitle(title, center: true),
        ObLead(lead, center: true),
        if (!granted && (view.denied || view.permanentlyDenied))
          ObNote(icon: HoloIcons.info, live: true, child: Text(deniedNote)),
      ],
      footer: footer,
    );
  }
}

/// `.ob-primer`: aura, a soft disc with the icon and a badge; granted = a
/// green disc with a drawn check that pops in.
class _Primer extends StatelessWidget {
  const _Primer({required this.mic, required this.granted});
  final bool mic;
  final bool granted;

  static const _pop = Cubic(.34, 1.56, .64, 1);

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final rm = context.reduceMotion;
    final discTop = Color.lerp(h.background, HoloShared.white, h.isDark ? .04 : .08)!;

    final idle = Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        Container(
          width: 112,
          height: 112,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              center: const Alignment(-.4, -.6),
              radius: 1.2,
              colors: [discTop, h.surface.withValues(alpha: .8)],
            ),
            border: Border.all(color: h.line),
            boxShadow: [
              HoloTheme.cssShadow(0, 18, 40, -16, h.palette.gradientAccent.first.withValues(alpha: .6)),
            ],
          ),
          alignment: Alignment.center,
          child: HoloIcon(mic ? HoloIcons.mic : HoloIcons.bell, size: 44, color: h.text),
        ),
        if (mic)
          Positioned(
            right: 18 - 28,
            bottom: 22 - 28,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(shape: BoxShape.circle, gradient: h.accentGradient),
              alignment: Alignment.center,
              child: HoloLogo(size: 26, color: h.onGradient),
            ),
          )
        else
          Positioned(
            right: 30 - 28,
            top: 30 - 28,
            child: Container(
              constraints: const BoxConstraints(minWidth: 28),
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: h.record,
                borderRadius: BorderRadius.circular(HoloRadius.pill),
                border: Border.all(color: h.background, width: 3),
              ),
              alignment: Alignment.center,
              child: Text(
                '1',
                textScaler: TextScaler.noScaling,
                style: h.textStyles.secondary.copyWith(fontSize: 13, fontWeight: FontWeight.w700, color: h.onRecord),
              ),
            ),
          ),
      ],
    );

    final done = Container(
      width: 112,
      height: 112,
      decoration: BoxDecoration(shape: BoxShape.circle, color: h.success),
      alignment: Alignment.center,
      child: DrawnCheck(size: 52, color: HoloShared.white, strokeWidth: 2.2, animate: !rm),
    );

    return ExcludeSemantics(
      child: SizedBox(
        width: 168,
        height: 168,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            const Positioned(left: -30, top: -30, right: -30, bottom: -30, child: AuraGlow(size: Size(228, 228))),
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: rm ? HoloMotion.reducedMotionFade : const Duration(milliseconds: 520),
                // Curves go inside: the pop overshoots past 1, which the
                // fade's Interval must never see.
                transitionBuilder: (child, a) => rm
                    ? FadeTransition(opacity: a, child: child)
                    : FadeTransition(
                        opacity: CurvedAnimation(parent: a, curve: const Interval(0, .4, curve: HoloMotion.out)),
                        child: ScaleTransition(
                          scale: Tween(begin: .86, end: 1.0).animate(CurvedAnimation(parent: a, curve: _pop)),
                          child: child,
                        ),
                      ),
                child: KeyedSubtree(key: ValueKey(granted), child: Center(child: granted ? done : idle)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
