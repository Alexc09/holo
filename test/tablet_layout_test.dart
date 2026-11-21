// Tablet / wide-screen layout (1.1.4): on a screen wider than
// HoloLayout.maxContentWidth (640 dp) every page's content sits in one
// centred column while the page's ground (theme background + glow) still
// fills the whole screen. Floating pieces (Record pill, chat composer,
// toasts) stay in the column; sheets, trays and the recorder sheet are as
// wide as it. At 600 dp (a 7" tablet in portrait) nothing changes.
import 'dart:ffi' show Abi;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/content_column.dart';
import 'package:holo/core/widgets/full_screen_overlay.dart' show HoloPanelSurface;
import 'package:holo/core/widgets/glass_surface.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/holo_screen_background.dart';
import 'package:holo/features/chat/widgets/chat_composer.dart';
import 'package:holo/features/home/widgets/record_dock.dart';
import 'package:holo/features/local_ai/providers/local_ai_settings_provider.dart' show LocalCpuInfo, localCpuProvider;
import 'package:holo/features/local_ai/providers/local_gpu.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/onboarding/providers/onboarding_provider.dart';

import 'screens/harness.dart';

/// 7" portrait, 10" portrait, 10" landscape, phone held sideways.
const _sizes = [Size(600, 1024), Size(810, 1440), Size(1280, 800), Size(915, 412)];

/// The content column on a screen [w] wide.
Rect _column(Size s) {
  final w = s.width <= HoloLayout.maxContentWidth ? s.width : HoloLayout.maxContentWidth;
  return Rect.fromLTWH((s.width - w) / 2, 0, w, s.height);
}

class _FrozenModels extends StateNotifier<LocalModelsState> implements LocalModelsNotifier {
  _FrozenModels() : super(LocalModelsState(catalog: phoneModelFacts.packs, loaded: true));

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class _FrozenGpu extends StateNotifier<GpuCheckState> implements LocalGpuNotifier {
  _FrozenGpu() : super(const GpuCheckState(loaded: true));

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

/// A phone that can run phone AI (1.1.8's Local inference page), nothing
/// downloaded.
List<Override> _phoneAi() {
  PhoneAiSupport.instance = PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34);
  addTearDown(() => PhoneAiSupport.instance = const PhoneAiSupport());
  return [
    phoneAiSupportProvider.overrideWith((ref) async => true),
    localModelsProvider.overrideWith((ref) => _FrozenModels()),
    localGpuCheckProvider.overrideWith((ref) => _FrozenGpu()),
    localCpuProvider.overrideWith((ref) async => const LocalCpuInfo(cores: 8, fast: 4)),
  ];
}

String _n(Size s) => '${s.width.toInt()}x${s.height.toInt()}';

Future<ScreenHarness> _pump(WidgetTester tester, Size size,
    {String route = '/', String scenario = 'week', bool onboardingComplete = true, List<Override> overrides = const []}) async {
  await loadAppFonts();
  final h = await ScreenHarness.pump(
    tester,
    theme: HoloThemeId.light,
    route: route,
    scenario: scenario,
    onboardingComplete: onboardingComplete,
    overrides: overrides,
  );
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
  tester.view.padding = const FakeViewPadding(top: 48, bottom: 40);
  tester.view.viewPadding = const FakeViewPadding(top: 48, bottom: 40);
  await h.settle(900);
  return h;
}

/// The page's ground fills the screen; its content (the child laid out in
/// the column) is the column, centred.
void _expectPage(WidgetTester tester, Size size) {
  final ground = find.byType(HoloScreenBackground).first;
  expect(tester.getRect(ground), Offset.zero & size, reason: 'the ground fills the whole screen');
  final content = find.descendant(of: ground, matching: find.byType(HoloContentColumn)).first;
  final inner = find.descendant(of: content, matching: find.byType(Padding)).first;
  final box = tester.getRect(find.descendant(of: inner, matching: find.byWidgetPredicate((_) => true)).first);
  final col = _column(size);
  expect(box.left, moreOrLessEquals(col.left), reason: 'content starts at the column');
  expect(box.width, moreOrLessEquals(col.width), reason: 'content is the column wide');
  expect(box.width, lessThanOrEqualTo(HoloLayout.maxContentWidth));
}

void _within(WidgetTester tester, Finder f, Size size, String what) {
  final r = tester.getRect(f);
  final col = _column(size);
  expect(r.left, greaterThanOrEqualTo(col.left - .5), reason: '$what starts inside the column');
  expect(r.right, lessThanOrEqualTo(col.right + .5), reason: '$what ends inside the column');
}

void main() {
  test('the column is 640 dp; a 7" tablet in portrait keeps the phone layout', () {
    expect(HoloLayout.maxContentWidth, 640);
    expect(HoloLayout.sideInset(411), 0);
    expect(HoloLayout.sideInset(600), 0);
    expect(HoloLayout.sideInset(810), 85);
    expect(HoloLayout.sideInset(1280), 320);
  });

  for (final size in _sizes) {
    group(_n(size), () {
      testWidgets('Home: column content, full ground, Record pill and toasts in the column', (tester) async {
        try {
          final h = await _pump(tester, size);
          _expectPage(tester, size);
          _within(tester, find.byType(RecordDock), size, 'the Record dock');
          final pill = tester.getRect(find.bySemanticsLabel('Record').first);
          expect(pill.center.dx, moreOrLessEquals(size.width / 2, epsilon: 1), reason: 'the pill is centred');

          showHoloToast(h.context, 'Moved to Work', undo: () {});
          await h.settle(700);
          final toast = find.text('Moved to Work');
          expect(toast, findsOneWidget);
          _within(tester, toast, size, 'the toast');
          expect(tester.getCenter(toast).dx, lessThan(size.width / 2 + 1), reason: 'starts in the column, not at the screen edge');
          expect(tester.takeException(), isNull);
        } finally {
          await ScreenHarness.finish(tester);
        }
      });

      testWidgets('Home: the list ⋮ sheet and the New folder tray are column wide', (tester) async {
        try {
          final h = await _pump(tester, size);
          await h.tapLabel('More list options');
          // The sheet's card (Home's "+ New folder" chip has the same label).
          final item = find.text('New folder').last;
          final sheet = find.ancestor(of: item, matching: find.byType(GlassSurface)).first;
          _within(tester, sheet, size, 'the sheet');
          expect(tester.getCenter(sheet).dx, moreOrLessEquals(size.width / 2, epsilon: 1));

          await h.tap(item);
          final tray = find.byType(HoloPanelSurface).last;
          _within(tester, tray, size, 'the tray');
          expect(tester.getCenter(tray).dx, moreOrLessEquals(size.width / 2, epsilon: 1));
          expect(tester.takeException(), isNull);
        } finally {
          await ScreenHarness.finish(tester);
        }
      });

      testWidgets('recorder sheet: column wide at half height, content stays in the column full screen', (tester) async {
        try {
          final h = await _pump(tester, size);
          await h.tapLabel('Record', settleMs: 1500);
          final status = find.text('Keeps recording with the screen off.');
          expect(status, findsOneWidget);
          final surface = find.ancestor(of: status, matching: find.byType(HoloPanelSurface)).first;
          _within(tester, surface, size, 'the half-height sheet');
          if (size.width > HoloLayout.maxContentWidth) {
            expect(tester.getRect(surface).width, moreOrLessEquals(HoloLayout.maxContentWidth));
          }
          _within(tester, find.bySemanticsLabel('Stop and save recording'), size, 'Stop & save');
          await h.tapLabel('Expand recorder to full screen', settleMs: 1200);
          expect(tester.getRect(surface).width, moreOrLessEquals(size.width), reason: 'full screen: the ground is full-bleed');
          _within(tester, find.bySemanticsLabel('Discard recording'), size, 'Discard');
          _within(tester, find.bySemanticsLabel('Stop and save recording'), size, 'Stop & save');
          await h.tapLabel('Discard recording');
          await h.tapText('Discard', settleMs: 2500);
          expect(tester.takeException(), isNull);
        } finally {
          await ScreenHarness.finish(tester);
        }
      });

      testWidgets('recording chat: column content, composer in the column', (tester) async {
        try {
          await _pump(tester, size, route: HoloRoutes.transcript('r1', tab: RecordingTab.chat));
          _expectPage(tester, size);
          _within(tester, find.byType(ChatComposer), size, 'the composer');
          expect(tester.takeException(), isNull);
        } finally {
          await ScreenHarness.finish(tester);
        }
      });

      testWidgets('Ask across recordings: column content, composer in the column', (tester) async {
        try {
          await _pump(tester, size, route: HoloRoutes.askAcross());
          _expectPage(tester, size);
          _within(tester, find.byType(ChatComposer), size, 'the composer');
          expect(tester.takeException(), isNull);
        } finally {
          await ScreenHarness.finish(tester);
        }
      });

      for (final route in [HoloRoutes.settings, HoloRoutes.settingsPage(SettingsPage.keys), HoloRoutes.help, HoloRoutes.library]) {
        testWidgets('$route: column content, full ground, no overflow', (tester) async {
          try {
            await _pump(tester, size, route: route);
            _expectPage(tester, size);
            expect(tester.takeException(), isNull);
          } finally {
            await ScreenHarness.finish(tester);
          }
        });
      }

      testWidgets('Local inference (phone AI): column content, full ground, no overflow', (tester) async {
        try {
          await _pump(tester, size, route: HoloRoutes.settingsPage(SettingsPage.phone), overrides: _phoneAi());
          expect(find.text('Nothing downloaded yet.'), findsOneWidget);
          _expectPage(tester, size);
          expect(tester.takeException(), isNull);
        } finally {
          await ScreenHarness.finish(tester);
        }
      });

      testWidgets('onboarding: intro and the AI step fit, the header sits in the column', (tester) async {
        try {
          final h = await _pump(tester, size, route: HoloRoutes.onboarding, scenario: 'empty', onboardingComplete: false);
          expect(tester.takeException(), isNull);
          _within(tester, find.bySemanticsLabel('Get started'), size, 'Get started');
          final n = h.container.read(onboardingProvider.notifier);
          n.next(); // data use
          await h.settle(900);
          n.next(); // AI
          await h.settle(900);
          expect(find.text('Which AI should holo use?'), findsOneWidget);
          _expectPage(tester, size);
          _within(tester, find.text('Continue'), size, 'Continue');
          expect(tester.takeException(), isNull);
        } finally {
          await ScreenHarness.finish(tester);
        }
      });
    });
  }
}
