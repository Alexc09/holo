// S5 — Onboarding render shots. Steps are driven through the notifier's own
// methods (next / agree / pickVoice / setKey / verify), the same calls the
// buttons make.
@Tags(['screens'])
library;

import 'dart:async';
import 'dart:ffi' show Abi;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/features/onboarding/providers/onboarding_provider.dart';
import 'package:holo/features/onboarding/providers/phone_setup.dart';

import 'harness.dart';

Future<ScreenHarness> _open(WidgetTester tester, theme, {List<Override> overrides = const []}) async {
  final h = await ScreenHarness.pump(
    tester,
    scenario: 'empty',
    theme: theme,
    route: HoloRoutes.onboarding,
    onboardingComplete: false,
    overrides: overrides,
  );
  await h.settle(1200);
  return h;
}

OnboardingNotifier _n(ScreenHarness h) => h.container.read(onboardingProvider.notifier);

Future<void> _step(ScreenHarness h, void Function(OnboardingNotifier n) go) async {
  go(_n(h));
  await h.settle(900);
}

void main() {
  forBothThemes('onboarding-intro', (tester, theme, s) async {
    final h = await _open(tester, theme);
    await h.shot('onboarding-intro-$s');
    await _step(h, (n) => n.next());
    await h.shot('onboarding-1-datause-$s');
    unawaited(_n(h).agree());
    await h.settle(900);
    await h.shot('onboarding-2-provider-$s');
    await h.jumpScroll(100000);
    await h.shot('onboarding-2-provider-scrolled-$s');
    await h.jumpScroll(0);
    // The design's key step shows a pasted key (Verify enabled). The key field seeds its controller from the
    // notifier only when it is created, so the key must be set before the key step builds.
    _n(h).setKey(ApiProvider.openai, 'sk-proj-demo-holo-3f9a');
    await h.settle(100);
    await _step(h, (n) => n.next());
    await h.shot('onboarding-3-key-$s');
    // Verified key.
    h.verifier.answer = (p) => KeyCheckResult(provider: p, status: KeyCheckStatus.ok, message: 'Key works. Connected to OpenAI.');
    unawaited(_n(h).verify(ApiProvider.openai));
    await h.settle(900);
    await h.shot('onboarding-3-key-verified-$s');
    await _step(h, (n) => n.next());
    await h.shot('onboarding-4-mic-$s');
    await _step(h, (n) => n.next());
    await h.shot('onboarding-5-notif-$s');
    await _step(h, (n) => n.next());
    await h.shot('onboarding-6-done-$s');
  });

  forBothThemes('onboarding-two-keys', (tester, theme, s) async {
    final h = await _open(tester, theme);
    await _step(h, (n) => n.next());
    unawaited(_n(h).agree());
    await h.settle(600);
    // Meta voice + Bedrock text → two key steps.
    _n(h).pickVoice(ApiProvider.meta);
    _n(h).pickText(ApiProvider.bedrock);
    await h.settle(400);
    await _step(h, (n) => n.next());
    await h.shot('onboarding-3-key-twokeys-$s');
  });

  forBothThemes('onboarding-gemini-openrouter', (tester, theme, s) async {
    final gemini = ApiProvider.fromId('gemini');
    final openrouter = ApiProvider.fromId('openrouter');
    if (gemini == null || openrouter == null) return; // pending P1
    final h = await _open(tester, theme);
    await _step(h, (n) => n.next());
    unawaited(_n(h).agree());
    await h.settle(600);
    _n(h).pickVoice(gemini);
    _n(h).pickText(openrouter);
    await h.settle(600);
    await h.shot('onboarding-2-provider-gemini-openrouter-$s');
    await h.jumpScroll(100000);
    await h.shot('onboarding-2-provider-gemini-openrouter-scrolled-$s');
    await h.jumpScroll(0);
    await _step(h, (n) => n.next());
    await h.shot('onboarding-3-key-gemini-$s');
    await _step(h, (n) => n.next());
    await h.shot('onboarding-3-key-openrouter-$s');
  });

  // Phone AI (1.1.8): Where AI runs, then the Download step before and after
  // the tap (speech models downloading, the rest waiting for Wi-Fi), with the
  // GPU line. Shown only where PhoneAiSupport says yes.
  forBothThemes('onboarding-phone-ai', (tester, theme, s) async {
    // Saving Both (aiPlaceProvider) asks PhoneAiSupport itself.
    PhoneAiSupport.instance = PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34);
    addTearDown(() => PhoneAiSupport.instance = const PhoneAiSupport());
    PhoneSetupView view({bool started = false}) => PhoneSetupView(
          loaded: true,
          gpu: (phase: GpuCheckPhase.ok, renderer: 'Adreno 740', openClVersion: 'OpenCL 3.0', noGpu: false),
          status: (p) => !started || p.optional
              ? const LocalModelStatus()
              : p.group == PhoneModelGroup.speech
                  ? LocalModelStatus(
                      phase: LocalModelPhase.downloading,
                      doneBytes: p.downloadBytes * 42 ~/ 100,
                      totalBytes: p.downloadBytes,
                    )
                  : LocalModelStatus(phase: LocalModelPhase.waitingForWifi, totalBytes: p.downloadBytes),
        );
    final started = StateProvider<bool>((ref) => false);
    final h = await _open(tester, theme, overrides: [
      phoneAiSupportProvider.overrideWith((ref) async => true),
      phoneSetupViewProvider.overrideWith((ref) => view(started: ref.watch(started))),
    ]);
    await _step(h, (n) => n.next());
    await h.shot('onboarding-0-where-$s');
    _n(h).pickPlace(AiPlace.both);
    await h.settle(400);
    await h.shot('onboarding-0-where-both-$s');
    await _step(h, (n) => n.next(from: OnboardingStep.where));
    await h.shot('onboarding-0b-download-$s');
    await h.jumpScroll(100000);
    await h.shot('onboarding-0b-download-scrolled-$s');
    await h.jumpScroll(0);
    _n(h).markDownloadStarted();
    h.container.read(started.notifier).state = true;
    await h.settle(600);
    await h.shot('onboarding-0b-download-started-$s');
    await _step(h, (n) => n.next(from: OnboardingStep.download));
    await h.shot('onboarding-1-datause-both-$s');
  });
}
