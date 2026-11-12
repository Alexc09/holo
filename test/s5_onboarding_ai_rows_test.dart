// Onboarding "Which AI should holo use?" (S3):
// every row reads provider · model · "$/hr" (the model-menu anatomy, prices
// from ApiPricing), the button is just "Continue" and the key line sits under
// it as a muted centred line. No overflow at 320 dp with 2.0× text, in light
// and midnight.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/onboarding/providers/onboarding_provider.dart';
import 'package:holo/features/onboarding/widgets/onboarding_ai_page.dart';
import 'package:holo/features/onboarding/widgets/onboarding_kit.dart';

import 'screens/harness.dart';

Future<ScreenHarness> _toAiPage(WidgetTester tester, HoloThemeId theme) async {
  final h = await ScreenHarness.pump(
    tester,
    scenario: 'empty',
    theme: theme,
    route: HoloRoutes.onboarding,
    onboardingComplete: false,
  );
  await h.settle(1200);
  h.container.read(onboardingProvider.notifier).next();
  await h.settle(900);
  unawaited(h.container.read(onboardingProvider.notifier).agree());
  await h.settle(900);
  expect(h.container.read(onboardingProvider).step, OnboardingStep.ai);
  return h;
}

String _modelName(String id) =>
    [...AppConstants.transcriptionModels, ...AppConstants.availableModels].firstWhere((m) => m.id == id).displayName;

Future<void> _run(WidgetTester tester, Future<void> Function() body) async {
  await loadAppFonts();
  try {
    await body();
  } finally {
    await ScreenHarness.finish(tester);
  }
}

Finder get _page => find.byType(OnboardingAiPage);
Finder _in(Finder f) => find.descendant(of: _page, matching: f);

void main() {
  testWidgets('rows read provider · model · \$/hr; "Continue" with the key line under it', (tester) async {
    await _run(tester, () async {
      final h = await _toAiPage(tester, HoloThemeId.light);

      // Speech rows: each provider's default model and its hour price.
      for (final p in voiceProviders) {
        final id = voiceModelFor(p);
        final notice = AppConstants.transcriptionModels.firstWhere((m) => m.id == id).notice;
        final sub = notice == null ? _modelName(id) : '$notice · ${_modelName(id)}';
        expect(_in(find.text(sub)), findsWidgets, reason: '${p.id} model');
        final meta = ApiPricing.formatCostPerHour(id);
        expect(meta, isNotEmpty);
        expect(_in(find.text(meta)), findsWidgets, reason: '${p.id} $meta');
      }
      // GPT-4o Transcribe at $0.006/min, marked as ending; listed after Gemini.
      expect(_in(find.text('\$0.36/hr')), findsWidgets);
      expect(_in(find.text('Ends Feb 2027 · GPT-4o Transcribe')), findsOneWidget);
      expect(tester.getRect(_in(find.text('Gemini 3.5 Transcribe'))).top,
          lessThan(tester.getRect(_in(find.text('Ends Feb 2027 · GPT-4o Transcribe'))).top));
      // Text rows: the summary/chat model and its hour price.
      for (final p in textProviders) {
        final id = textModelsFor(p).chat;
        expect(_in(find.text(_modelName(id))), findsWidgets, reason: '${p.id} model');
        expect(_in(find.text(ApiPricing.formatCostPerHour(id))), findsWidgets, reason: '${p.id} price');
      }
      // The old descriptions are gone.
      for (final old in ['Many models, one key', 'Claude, in your AWS region', 'Claude, direct from Anthropic']) {
        expect(find.text(old), findsNothing, reason: old);
      }
      expect(find.textContaining('per hour'), findsNothing);
      expect(find.textContaining('Continue with'), findsNothing);
      expect(_in(find.byType(ObNote)), findsNothing, reason: 'the key note left the body');

      // The CTA and the muted key line under it, centred.
      final cta = tester.getRect(_in(find.text('Continue')));
      // 1.1.2 defaults: Gemini for everything, one key.
      final line = find.textContaining('One Google Gemini key covers both.', findRichText: true);
      expect(line, findsOneWidget);
      final lineRect = tester.getRect(line);
      expect(lineRect.top, greaterThanOrEqualTo(cta.bottom), reason: 'line $lineRect under the button $cta');
      expect(lineRect.center.dx, closeTo(tester.getRect(_page).center.dx, 1));
      final rich = tester.widget<RichText>(line);
      final h0 = tester.element(_page).holo;
      expect(rich.textAlign, TextAlign.center);
      expect(rich.text.style!.fontSize, HoloFontSize.sm);
      expect(rich.text.style!.color, h0.textMuted);

      // Two providers → two keys, same short button.
      final n = h.container.read(onboardingProvider.notifier);
      n.pickVoice(ApiProvider.gemini);
      n.pickText(ApiProvider.openrouter);
      await h.settle(400);
      expect(find.textContaining('You’ll add two keys next: Google Gemini and OpenRouter.', findRichText: true), findsOneWidget);
      expect(_in(find.text('Continue')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
    testWidgets('320 dp at 2.0× text (${theme.name}): no overflow, prices and key line on screen', (tester) async {
      await _run(tester, () async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final h = await _toAiPage(tester, theme);
        tester.view.physicalSize = Size(320 * kDpr, kPhysical.height);
        await h.settle(600);
        final n = h.container.read(onboardingProvider.notifier);
        n.pickVoice(ApiProvider.gemini);
        n.pickText(ApiProvider.bedrock);
        await h.settle(600);
        expect(tester.takeException(), isNull);

        final screen = Offset.zero & tester.view.physicalSize / kDpr;
        final line = find.textContaining('You’ll add two keys next', findRichText: true);
        expect(screen.contains(tester.getRect(line).bottomRight - const Offset(1, 1)), isTrue);
        expect(screen.contains(tester.getRect(_in(find.text('Continue'))).bottomRight), isTrue);
        // Every price, scrolled through, stays inside the page's side gutters.
        final ids = [for (final p in voiceProviders) voiceModelFor(p), for (final p in textProviders) textModelsFor(p).chat];
        for (final id in ids) {
          final prices = _in(find.text(ApiPricing.formatCostPerHour(id))).evaluate();
          expect(prices, isNotEmpty, reason: id);
          for (final e in prices) {
            final box = e.renderObject! as RenderBox;
            final r = box.localToGlobal(Offset.zero) & box.size;
            expect(r.right, lessThanOrEqualTo(320 - HoloSpace.s5), reason: '$id price $r');
            expect(r.left, greaterThanOrEqualTo(HoloSpace.s5), reason: '$id price $r');
          }
        }
        await h.jumpScroll(100000);
        expect(tester.takeException(), isNull);
      });
    });
  }
}
