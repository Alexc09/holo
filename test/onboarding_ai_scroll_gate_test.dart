// Onboarding "Which AI should holo use?": Continue stays greyed until the
// page has been scrolled to its end (so "Summaries, chat and tags" is seen
// too), or at once when the page fits. Until then a fade and a down-arrow sit
// over the body's bottom edge; the arrow scrolls to the end. Where AI runs =
// Both: one job (summaries and Ask), and the cue says so.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/onboarding/providers/onboarding_provider.dart';
import 'package:holo/features/onboarding/widgets/onboarding_ai_page.dart';
import 'package:holo/features/onboarding/widgets/onboarding_kit.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';

import 'support/app_harness.dart';

class _FakeSettings extends SettingsNotifier {
  @override
  Future<SettingsState> build() async => const SettingsState();
  @override
  Future<void> saveProviderDefaults({required ApiProvider voice, required ApiProvider text}) async {}
}

const _cueLabel = 'Scroll down to see summaries, chat and tags';

Finder get _continue => find.byType(ObPrimaryButton);
Finder get _scroll => find.byType(SingleChildScrollView);
Finder get _cue => find.byKey(const ValueKey('ob-scroll-cue'));
Finder get _arrow => find.byKey(const ValueKey('ob-scroll-cue-arrow'));

void main() {
  setUpAll(loadAppFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// The AI step on its own at [size] dp, on the AI step of a live notifier.
  Future<ProviderContainer> pumpPage(WidgetTester tester, Size size,
      {double textScale = 1, bool reduceMotion = false, bool both = false}) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = size * 3;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(overrides: [settingsProvider.overrideWith(_FakeSettings.new)]);
    addTearDown(container.dispose);
    container.listen(onboardingProvider, (_, _) {});
    final n = container.read(onboardingProvider.notifier);
    n.next(); // intro → data use
    n.next(); // data use → AI
    expect(container.read(onboardingProvider).step, OnboardingStep.ai);
    // The AI step reads only the Where answer (the steps before it are
    // onboarding_phone_ai_test's).
    if (both) n.pickPlace(AiPlace.both);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.pastel),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale), disableAnimations: reduceMotion),
              child: const OnboardingAiPage(),
            ),
          ),
        ),
      ),
    );
    // The first layout's metrics arrive just after the frame.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return container;
  }

  bool enabled(WidgetTester tester) => tester.widget<ObPrimaryButton>(_continue).onPressed != null;
  double cueOpacity(WidgetTester tester) => tester.widget<AnimatedOpacity>(_cue).opacity;
  ScrollPosition position(WidgetTester tester) => Scrollable.of(tester.element(find.byType(ObTitle))).position;

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('small screen: greyed until scrolled to the end, then stays on when scrolled back up', (tester) async {
    final sem = tester.ensureSemantics();
    final c = await pumpPage(tester, const Size(360, 640));
    expect(position(tester).maxScrollExtent, greaterThan(0));
    expect(enabled(tester), isFalse);
    expect(cueOpacity(tester), 1, reason: 'the cue shows while the end is hidden');
    expect(find.semantics.byLabel(_cueLabel), findsOne);
    expect(
      tester.getSemantics(find.descendant(of: _continue, matching: find.byType(Semantics)).first),
      isSemantics(label: 'Continue', isButton: true, hasEnabledState: true, isEnabled: false),
    );

    // A tap on the greyed button does nothing.
    await tester.tap(_continue, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(c.read(onboardingProvider).step, OnboardingStep.ai);

    // Part of the way down: still greyed.
    await tester.drag(_scroll, const Offset(0, -100));
    await tester.pump(const Duration(milliseconds: 500));
    expect(position(tester).extentAfter, greaterThan(4));
    expect(enabled(tester), isFalse);

    // To the end: on, and the cue fades out.
    await tester.drag(_scroll, const Offset(0, -3000));
    await tester.pump(const Duration(milliseconds: 600));
    expect(position(tester).extentAfter, lessThanOrEqualTo(4));
    expect(enabled(tester), isTrue);
    expect(cueOpacity(tester), 0);
    expect(find.semantics.byLabel(_cueLabel), findsNothing);
    expect(
      tester.getSemantics(find.descendant(of: _continue, matching: find.byType(Semantics)).first),
      isSemantics(label: 'Continue', isButton: true, hasEnabledState: true, isEnabled: true),
    );

    // Back to the top: still on, no cue.
    await tester.drag(_scroll, const Offset(0, 3000));
    await tester.pump(const Duration(milliseconds: 600));
    expect(position(tester).pixels, 0);
    expect(enabled(tester), isTrue);
    expect(cueOpacity(tester), 0);

    await tester.tap(_continue);
    await tester.pump(const Duration(milliseconds: 400)); // the "•••" beat
    expect(c.read(onboardingProvider).step, OnboardingStep.key);
    sem.dispose();
    await unmount(tester);
  });

  testWidgets('tall screen: the whole page fits, Continue is on at once and no cue', (tester) async {
    final sem = tester.ensureSemantics();
    await pumpPage(tester, const Size(480, 1800));
    expect(position(tester).maxScrollExtent, 0);
    expect(enabled(tester), isTrue);
    expect(cueOpacity(tester), 0);
    expect(find.semantics.byLabel(_cueLabel), findsNothing);
    sem.dispose();
    await unmount(tester);
  });

  testWidgets('text scale 2 on a small screen: greyed until scrolled to the end', (tester) async {
    await pumpPage(tester, const Size(360, 640), textScale: 2);
    expect(enabled(tester), isFalse);
    expect(cueOpacity(tester), 1);
    await tester.drag(_scroll, const Offset(0, -800));
    await tester.pump(const Duration(milliseconds: 500));
    expect(enabled(tester), isFalse, reason: 'big text: 800 dp is not the end yet');
    await tester.drag(_scroll, const Offset(0, -6000));
    await tester.pump(const Duration(milliseconds: 600));
    expect(enabled(tester), isTrue);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('Both at text scale 2 on a small screen: greyed until the end, the cue names summaries and Ask',
      (tester) async {
    final sem = tester.ensureSemantics();
    await pumpPage(tester, const Size(320, 560), textScale: 2, both: true);
    expect(find.text('Which AI for summaries and Ask?'), findsOneWidget);
    expect(position(tester).maxScrollExtent, greaterThan(0));
    expect(enabled(tester), isFalse);
    expect(find.semantics.byLabel('Scroll down to see summaries and Ask'), findsOne);
    await tester.drag(_scroll, const Offset(0, -5000));
    await tester.pump(const Duration(milliseconds: 600));
    expect(enabled(tester), isTrue);
    expect(tester.takeException(), isNull);
    sem.dispose();
    await unmount(tester);
  });

  testWidgets('a layout change that makes the page fit turns Continue on', (tester) async {
    await pumpPage(tester, const Size(360, 640));
    expect(enabled(tester), isFalse);
    tester.view.physicalSize = const Size(480, 1800) * 3;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(enabled(tester), isTrue);
    expect(cueOpacity(tester), 0);

    // Needing a scroll again later doesn't grey it once more.
    tester.view.physicalSize = const Size(360, 640) * 3;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(position(tester).maxScrollExtent, greaterThan(0));
    expect(enabled(tester), isTrue);
    expect(cueOpacity(tester), 0);
    await unmount(tester);
  });

  testWidgets('the arrow has a 48 dp target and scrolls to the end, which turns Continue on', (tester) async {
    await pumpPage(tester, const Size(360, 640));
    final target = tester.getSize(find.ancestor(of: _arrow, matching: find.byType(SizedBox)).first);
    expect(target.width, greaterThanOrEqualTo(48));
    expect(target.height, greaterThanOrEqualTo(48));
    expect(enabled(tester), isFalse);

    await tester.tap(find.bySemanticsLabel(_cueLabel));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 300)); // Continue's colour change
    expect(position(tester).extentAfter, lessThanOrEqualTo(4));
    expect(enabled(tester), isTrue);
    expect(cueOpacity(tester), 0);
    expect(tester.hasRunningAnimations, isFalse, reason: 'the bob stops with the cue');
    await unmount(tester);
  });

  testWidgets('a drag that starts on the arrow scrolls the body (and a fling carries on)', (tester) async {
    await pumpPage(tester, const Size(360, 640));
    expect(position(tester).pixels, 0);
    final arrow = tester.getCenter(find.bySemanticsLabel(_cueLabel));
    // A slow drag: the body follows the finger, no tap is fired (no glide to the end).
    final g = await tester.startGesture(arrow);
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 300));
    final moved = position(tester).pixels;
    expect(moved, greaterThan(60), reason: 'the drag reached the scroll view');
    expect(position(tester).extentAfter, greaterThan(4), reason: 'a drag, not a tap: no jump to the end');
    await g.up();
    await tester.pump(const Duration(milliseconds: 600));
    expect(enabled(tester), isFalse);

    // A fling from the arrow scrolls on to the end.
    await tester.flingFrom(tester.getCenter(find.bySemanticsLabel(_cueLabel)), const Offset(0, -300), 3000);
    await tester.pumpAndSettle();
    expect(position(tester).extentAfter, lessThanOrEqualTo(4));
    expect(enabled(tester), isTrue);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('the arrow bobs now and then; under reduced motion it stays still and nothing ticks', (tester) async {
    await pumpPage(tester, const Size(360, 640));
    expect(tester.hasRunningAnimations, isTrue, reason: 'the bob loop runs');
    final offsets = <double>{};
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      offsets.add(tester.widget<Transform>(_arrow).transform.getTranslation().y);
    }
    expect(offsets.length, greaterThan(1), reason: 'it moved');
    expect(offsets.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(4.01));
    await unmount(tester);

    await pumpPage(tester, const Size(360, 640), reduceMotion: true);
    expect(cueOpacity(tester), 1, reason: 'the cue still shows, just still');
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.widget<Transform>(_arrow).transform.getTranslation().y, 0);
    }
    expect(tester.hasRunningAnimations, isFalse);
    await unmount(tester);
  });
}
