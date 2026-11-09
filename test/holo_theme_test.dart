import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_colors.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_theme_ext.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/theme/theme_cross_fade.dart';
import 'package:vesper/core/theme/theme_provider.dart';
import 'package:vesper/core/widgets/holo_screen_background.dart';

void main() {
  test('saved theme ids parse with the pastel fallback', () {
    for (final v1 in ['darkGlass', 'light', 'pastel', 'midnight']) {
      expect(parseThemeId(v1).name, v1);
    }
    expect(parseThemeId('dark'), HoloThemeId.darkGlass);
    expect(parseThemeId('opal'), HoloThemeId.opal);
    expect(parseThemeId('nonsense'), HoloThemeId.pastel);
    expect(parseThemeId(null), HoloThemeId.pastel);
  });

  test('every theme builds with both extensions and the shim mapping', () {
    for (final id in HoloThemeId.values) {
      final t = AppTheme.fromMode(id);
      final p = t.extension<HoloPalette>()!;
      final h = t.extension<HoloTheme>()!;
      expect(p.id, id);
      expect(h.id, id);
      expect(t.textSelectionTheme.cursorColor, p.accentText);
      expect(t.appBarTheme.systemOverlayStyle!.statusBarIconBrightness,
          p.isDark ? Brightness.light : Brightness.dark);
      expect(AppColors.textMuted, p.textSubtle);
      expect(AppColors.textSecondary, p.textMuted);
      expect(AppColors.primary, p.accent);
      expect(AppColors.accentText, p.accentText);
      expect(h.glass.solid, isFalse);
      expect(h.glass.fill.a, lessThan(1));
    }
  });

  test('the loom theme is shown as Iris but keeps its saved id', () {
    expect(HoloThemeId.loom.label, 'Iris');
    expect(parseThemeId('loom'), HoloThemeId.loom);
    for (final id in HoloThemeId.values) {
      expect(id.label.toLowerCase(), isNot(contains('loom')));
    }
  });

  test('reduce transparency makes glass solid', () {
    final h = AppTheme.fromMode(HoloThemeId.midnight, reduceTransparency: true).extension<HoloTheme>()!;
    expect(h.solidGlass, isTrue);
    expect(h.glass.fill, HoloPalette.midnight.background);
    expect(h.glass.blur, 0);
    expect(h.glass.inverse, HoloPalette.midnight.inverse);
  });

  test('speakers are coloured by first appearance', () {
    final order = HoloTheme.speakerOrder(['Emma', 'Daniel', 'Emma', 'Sarah', 'Daniel']);
    expect(order, {'Emma': 0, 'Daniel': 1, 'Sarah': 2});
    final h = AppTheme.fromMode(HoloThemeId.light).extension<HoloTheme>()!;
    expect(h.speakerColorAt(order['Emma']!), const Color(0xFF1A5FD6)); // blue
    expect(h.speakerColorAt(order['Daniel']!), const Color(0xFFB3261E)); // red
    expect(h.speakerColorAt(order['Sarah']!), const Color(0xFF1E7A3E)); // green
    expect(h.speakerColorAt(9), h.speakers[1]);
  });

  test('scrims: plain vs tray/context menu', () {
    final light = AppTheme.fromMode(HoloThemeId.light).extension<HoloTheme>()!;
    final midnight = AppTheme.fromMode(HoloThemeId.midnight).extension<HoloTheme>()!;
    expect(light.scrimStrong, const Color(0xFF000000).withValues(alpha: .45));
    expect(midnight.scrimStrong, const Color(0xFF000000).withValues(alpha: .6));
    expect(light.scrim, HoloPalette.light.text.withValues(alpha: .34));
  });

  test('CSS gradient angle transform: 90deg is left to right unchanged', () {
    const bounds = Rect.fromLTWH(0, 0, 200, 50);
    final m = const CssAngleTransform(90).transform(bounds)!;
    final p = MatrixUtils.transformPoint(m, const Offset(0, 25));
    expect(p.dx, closeTo(0, 1e-6));
    expect(p.dy, closeTo(25, 1e-6));
    // 180deg = top to bottom, line length = height.
    final m2 = const CssAngleTransform(180).transform(bounds)!;
    final start = MatrixUtils.transformPoint(m2, const Offset(0, 25));
    expect(start.dx, closeTo(100, 1e-6));
    expect(start.dy, closeTo(0, 1e-6));
  });

  testWidgets('context.holo + background render, high contrast goes solid', (tester) async {
    late HoloTheme seen;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.opal),
      home: MediaQuery(
        data: const MediaQueryData(highContrast: true, size: Size(400, 800)),
        child: HoloScreenBackground(
          child: Builder(builder: (context) {
            seen = context.holo;
            return const SizedBox.expand();
          }),
        ),
      ),
    ));
    expect(seen.id, HoloThemeId.opal);
    expect(seen.solidGlass, isTrue);
    final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find.byType(AnnotatedRegion<SystemUiOverlayStyle>).last);
    expect(region.value.statusBarIconBrightness, Brightness.dark);
  });

  test('aura colours mix the time of day into the theme blobs (55 % light, 45 % dark)', () {
    final light = AppTheme.fromMode(HoloThemeId.opal).extension<HoloTheme>()!;
    final dark = AppTheme.fromMode(HoloThemeId.midnight).extension<HoloTheme>()!;
    final night = HoloShared.timeOfDayGlow['night']!;
    for (var i = 0; i < 3; i++) {
      expect(light.auraColors('night')[i], Color.lerp(light.palette.gradientRecordOrb[i], night[i], .55));
      expect(dark.auraColors('night')[i], Color.lerp(dark.palette.gradientRecordOrb[i], night[i], .45));
      expect(light.auraColors('night')[i], isNot(night[i]));
    }
    expect(light.auraColors('nonsense'), light.auraColors('afternoon'));
  });

  Widget crossFadeApp(ValueNotifier<int> key) => ValueListenableBuilder<int>(
        valueListenable: key,
        builder: (_, k, _) => ThemeCrossFade(
          themeKey: k,
          child: ColoredBox(color: k == 0 ? const Color(0xFFFFFFFF) : const Color(0xFF000000)),
        ),
      );

  testWidgets('theme switch cross-fades a snapshot of the old frame over 260 ms', (tester) async {
    final key = ValueNotifier(0);
    await tester.pumpWidget(crossFadeApp(key));
    expect(find.byType(RawImage), findsNothing);

    key.value = 1;
    await tester.pump();
    expect(find.byType(RawImage), findsOneWidget);
    final fade = tester.widget<FadeTransition>(find.byType(FadeTransition));
    expect(fade.opacity.value, 1);

    await tester.pump(); // the fade starts once the new theme's first frame is up
    await tester.pump(const Duration(milliseconds: 130));
    expect(fade.opacity.value, inExclusiveRange(0, 1));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.byType(RawImage), findsNothing);
  });

  testWidgets('theme switch is instant with Remove animations on', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final key = ValueNotifier(0);
    await tester.pumpWidget(crossFadeApp(key));
    key.value = 1;
    await tester.pump();
    expect(find.byType(RawImage), findsNothing);
  });
}
