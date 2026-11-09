// Items I1 (switch on-track) and H2 / H6 / R1
// (contrast inks), plus the H8 / R3 checks (sheet jumps under reduce motion,
// 44 dp composer text box).
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_theme_ext.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/glass_switch.dart';
import 'package:vesper/core/widgets/spring_sheet.dart';
import 'package:vesper/features/chat/widgets/chat_composer.dart';
import 'package:vesper/features/onboarding/widgets/onboarding_kit.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + .05) / (math.min(la, lb) + .05);
}

Color _over(Color top, Color under) => Color.alphaBlend(top, under);

/// OKLab lightness and chroma, written out here so the test does not lean on
/// the code it checks.
(double, double) _oklch(Color c) {
  double lin(double v) => v <= .04045 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
  final r = lin(c.r), g = lin(c.g), b = lin(c.b);
  final l = math.pow(.4122214708 * r + .5363325363 * g + .0514459929 * b, 1 / 3);
  final m = math.pow(.2119034982 * r + .6806995451 * g + .1073969566 * b, 1 / 3);
  final s = math.pow(.0883024619 * r + .2817188376 * g + .6299787005 * b, 1 / 3);
  final lightness = .2104542553 * l + .7936177850 * m - .0040720468 * s;
  final a = 1.9779984951 * l - 2.4285922050 * m + .4505937099 * s;
  final bb = .0259040371 * l + .7827717662 * m - .8086757660 * s;
  return (lightness, math.sqrt(a * a + bb * bb));
}

int _hex(Color c) => c.toARGB32() & 0xFFFFFF;

/// What headless Chrome paints for `oklch(from <stop> min(l, .58) max(c, .12) h)`.
const _chrome = {
  HoloThemeId.pastel: [0x0585B6, 0xB0597D, 0x00906E],
  HoloThemeId.pastelCandy: [0xB1597C, 0x8768B6, 0x0086B3],
  HoloThemeId.opal: [0x427DBF, 0x826AB8, 0xAE6626],
};

/// The page ground where Library's "Edit" sits (top-right, under the glows).
Color _litPage(HoloTheme h, {Size screen = const Size(412, 915), Offset at = const Offset(380, 130)}) {
  var c = h.background;
  for (final g in h.ambient.reversed) {
    final rx = g.widthFactor * screen.width, ry = g.heightFactor * screen.height;
    final cx = (g.alignment.x + 1) / 2 * screen.width, cy = (g.alignment.y + 1) / 2 * screen.height;
    final d = math.sqrt(math.pow((at.dx - cx) / rx, 2) + math.pow((at.dy - cy) / ry, 2));
    c = _over(g.color.withValues(alpha: g.strength * (1 - (d / g.fade).clamp(0.0, 1.0))), c);
  }
  return c;
}

void main() {
  group('switch on-track (I1)', () {
    for (final id in HoloThemeId.values) {
      final h = HoloTheme.from(id.palette);
      final stops = h.switchTrackGradient.colors;

      if (_chrome.containsKey(id)) {
        test('${id.name}: every stop capped at oklch L .58 / C ≥ .12, as Chrome paints it', () {
          expect(stops.map(_hex).toList(), _chrome[id], reason: 'stops ${stops.map((c) => _hex(c).toRadixString(16))}');
          for (final c in stops) {
            final (l, ch) = _oklch(c);
            expect(l, lessThanOrEqualTo(.58 + .005));
            // Two stops are clipped into sRGB, which costs a little chroma.
            expect(ch, greaterThan(.10));
          }
          // The pale accent was 1.2–1.5:1; now a real ≥ 3:1 graphic.
          for (final c in stops) {
            expect(_contrast(c, h.surface), greaterThanOrEqualTo(3));
            expect(_contrast(c, h.background), greaterThanOrEqualTo(3));
            expect(_contrast(c, const Color(0xFFFFFFFF)), greaterThanOrEqualTo(3), reason: 'vs the white knob');
          }
        });
      } else {
        test('${id.name}: unchanged (the accent gradient as is)', () {
          expect(stops, id.palette.gradientAccent);
          expect(h.switchTrackGradient.stops, h.accentGradient.stops);
        });
      }
    }

    testWidgets('GlassSwitch paints the capped track when on', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.pastel),
        home: Scaffold(body: Center(child: GlassSwitch(value: true, onChanged: (_) {}))),
      ));
      final want = HoloTheme.from(HoloPalette.pastel).switchTrackGradient;
      final boxes = tester.widgetList<DecoratedBox>(
          find.descendant(of: find.byType(GlassSwitch), matching: find.byType(DecoratedBox)));
      final grads = boxes.map((b) => b.decoration).whereType<BoxDecoration>().map((d) => d.gradient).whereType<LinearGradient>();
      expect(grads.any((g) => listEquals(g.colors, want.colors)), isTrue);
    });
  });

  group('contrast inks ≥ 4.5:1 on all 7 themes', () {
    for (final id in HoloThemeId.values) {
      final h = HoloTheme.from(id.palette);
      final bg = h.background;

      test('${id.name}: Home "Fix key" (danger banner button) and the row "Retry" chip (H2)', () {
        final banner = _over(h.danger.withValues(alpha: .07), _over(h.glass.fill, bg));
        final button = _over(h.danger.withValues(alpha: .12), banner);
        expect(_contrast(h.dangerInk, button), greaterThanOrEqualTo(4.5));
        final chip = _over(h.danger.withValues(alpha: .11), bg);
        expect(_contrast(h.dangerInk, chip), greaterThanOrEqualTo(4.5));
      });

      test('${id.name}: Library folders "Edit" (H6), page and All folders card', () {
        expect(_contrast(h.editInk, bg), greaterThanOrEqualTo(4.5));
        expect(_contrast(h.editInk, _litPage(h)), greaterThanOrEqualTo(4.5));
        final card = _over(h.glass.fillStrong, _over(h.overlayScrim, bg));
        expect(_contrast(h.editInk, card), greaterThanOrEqualTo(4.5));
      });

      test('${id.name}: citation numbers (R1), inline and on the source card', () {
        final inline = _over(h.accent.withValues(alpha: .16), bg);
        final card = _over(h.accent.withValues(alpha: .16), h.surface);
        expect(_contrast(h.citeInk, inline), greaterThanOrEqualTo(4.5));
        expect(_contrast(h.citeInk, card), greaterThanOrEqualTo(4.5));
      });
    }

    testWidgets('onboarding "Skip" (ObTextButton) ≥ 4.5:1 on the aurora, every theme', (tester) async {
      for (final id in HoloThemeId.values) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(id), // a fresh app: no theme cross-fade from the last one
            theme: AppTheme.fromMode(id),
            home: Scaffold(body: Center(child: ObTextButton(label: 'Skip', onPressed: () {}))),
          ),
        );
        final h = HoloTheme.from(id.palette);
        final ink = tester.widget<Text>(find.text('Skip')).style!.color!;
        expect(ink, Color.lerp(h.accentText, h.text, .25), reason: '${id.name}: `.ob-skip` mix');
        // The worst spot of the top bar's end, where Skip sits, on a 360 and
        // a 412 dp phone.
        var worst = double.infinity;
        for (final screen in const [Size(360, 800), Size(412, 915)]) {
          for (var x = screen.width - 72; x <= screen.width - 16; x += 8) {
            for (var y = 24.0; y <= 96; y += 8) {
              worst = math.min(worst, _contrast(ink, _litPage(h, screen: screen, at: Offset(x, y))));
            }
          }
        }
        expect(worst, greaterThanOrEqualTo(4.5), reason: '${id.name}: Skip on the aurora');
      }
    });

    test('the inks are the design mixes', () {
      final h = HoloTheme.from(HoloPalette.opal);
      expect(h.dangerInk, Color.lerp(h.danger, h.text, .3));
      expect(h.citeInk, Color.lerp(h.accentText, h.text, .28));
      expect(h.editInk, Color.lerp(h.accentText, h.text, .15));
    });
  });

  testWidgets('H8: under reduce motion a detent change jumps (nothing riding the sheet slides)', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = SpringSheetController();
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.pastel),
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
      home: Scaffold(
        body: SpringSheet(
          controller: c,
          dragFromBody: false,
          header: const SizedBox(height: 48, child: Center(child: Text('Recording'))),
          child: const Center(child: Text('Body')),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(c.expansion.value, 0);
    c.animateTo(1);
    await tester.pump();
    expect(c.offset, moreOrLessEquals(0, epsilon: .5));
    expect(c.expansion.value, 1);
    c.animateTo(0);
    await tester.pump();
    expect(c.offset, moreOrLessEquals(400, epsilon: .5));
    expect(c.expansion.value, 0);
  });

  testWidgets('R3: the composer text box is 44 dp tall at rest', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.pastel),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ChatComposer(
              isSending: false,
              enabled: true,
              onSend: (_) {},
              onStop: () {},
              model: null,
              onModelChanged: (_) {},
              transcriptChars: 0,
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(tester.getSize(find.byType(TextField)).height, greaterThanOrEqualTo(HoloSpace.touchTargetMin));
  });
}
