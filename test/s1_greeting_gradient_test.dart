// D28: the Home greeting ("Good afternoon", "Up late") is ONE continuous
// gradient from the first letter to the last, built from the theme's accent
// gradient tokens. Before, "Good" had its own gradient whose first 30 % was
// the plain text colour, so "Go" painted near-black on light themes.
//
// Golden-free: the line is rendered with the test font (every glyph is a
// solid box) and the centre pixel of each glyph is sampled.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_theme_ext.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/home/widgets/home_greeting.dart';
import 'package:visibility_detector/visibility_detector.dart';

final _boundary = GlobalKey();

Future<void> _pump(
  WidgetTester tester, {
  HoloThemeId theme = HoloThemeId.light,
  int hour = 14,
  double width = 412,
  double textScale = 1,
  TextDirection dir = TextDirection.ltr,
  bool reduceMotion = true,
}) async {
  VisibilityDetectorController.instance.updateInterval = Duration.zero;
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.fromMode(theme),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion, textScaler: TextScaler.linear(textScale)),
      child: Directionality(textDirection: dir, child: child!),
    ),
    home: Scaffold(
      body: RepaintBoundary(
        key: _boundary,
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: double.infinity, // full width, as on Home
            child: HomeGreeting(controller: HomeGreetingController(), subtitle: 'x', now: DateTime(2026, 11, 7, hour)),
          ),
        ),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 400)); // past MaterialApp's theme lerp
}

HoloTheme _holo(WidgetTester tester) => Theme.of(tester.element(find.byType(HomeGreeting))).extension<HoloTheme>()!;

Finder get _mask => find.descendant(of: find.byType(HomeGreeting), matching: find.byType(ShaderMask));

/// Every glyph of the greeting line: (character, its box in global coords).
List<(String, Rect)> _glyphs(WidgetTester tester) {
  final out = <(String, Rect)>[];
  for (final el in find.descendant(of: _mask, matching: find.byType(RichText)).evaluate()) {
    final box = el.renderObject! as RenderParagraph;
    final chars = box.text.toPlainText().characters.toList();
    for (var i = 0; i < chars.length; i++) {
      if (chars[i].trim().isEmpty) continue;
      final r = box.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + 1)).single.toRect();
      out.add((chars[i], Rect.fromPoints(box.localToGlobal(r.topLeft), box.localToGlobal(r.bottomRight))));
    }
  }
  return out;
}

/// Returns a sampler: the ink of a glyph box = its pixel farthest from the
/// page background (test-font glyphs are solid boxes, but "p" sits low).
Future<Color Function(Rect)> _snapshot(WidgetTester tester) async {
  final page = _holo(tester).background;
  late ByteData data;
  late int w;
  await tester.runAsync(() async {
    final image = await (_boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
    w = image.width;
    data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    image.dispose();
  });
  Color at(int x, int y) {
    final o = (y * w + x) * 4;
    return Color.fromARGB(255, data.getUint8(o), data.getUint8(o + 1), data.getUint8(o + 2));
  }

  return (r) {
    var best = at(r.center.dx.floor(), r.center.dy.floor());
    for (var y = r.top.ceil() + 1; y < r.bottom.floor() - 1; y += 2) {
      final c = at(r.center.dx.floor(), y);
      if (_dist(c, page) > _dist(best, page)) best = c;
    }
    return best;
  };
}

double _dist(Color a, Color b) =>
    math.sqrt(math.pow(a.r - b.r, 2) + math.pow(a.g - b.g, 2) + math.pow(a.b - b.b, 2)) * 255;

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + .05) / (math.min(la, lb) + .05);
}

void main() {
  testWidgets('one gradient covers the whole line box, prefix included', (tester) async {
    await _pump(tester);
    expect(_mask, findsOneWidget, reason: 'one shader for prefix + word, not one each');
    final maskRect = tester.getRect(_mask);
    final prefix = find.descendant(of: _mask, matching: find.text('Good '));
    expect(prefix, findsOneWidget);
    for (final el in find.descendant(of: _mask, matching: find.byType(RichText)).evaluate()) {
      final box = el.renderObject! as RenderBox;
      final r = box.localToGlobal(Offset.zero) & box.size;
      expect(maskRect.inflate(.5).contains(r.topLeft) && maskRect.inflate(.5).contains(r.bottomRight), isTrue);
    }
    expect(maskRect.left, tester.getRect(prefix).left, reason: 'the gradient starts at "G", not past it');
    expect(_glyphs(tester).map((g) => g.$1).join(), 'Goodafternoon');
  });

  test('accentTextGradient comes from each theme\'s accent gradient and stays legible', () {
    final seen = <String>{};
    for (final id in HoloThemeId.values) {
      final h = HoloTheme.from(id.palette);
      final g = h.accentTextGradient;
      expect(g.length, id.palette.gradientAccent.length);
      for (var i = 0; i < g.length; i++) {
        expect(_contrast(g[i], h.background), greaterThanOrEqualTo(4.0), reason: '${id.name} stop $i');
        // same hue as the token it came from (only lightness moves)
        final a = HSLColor.fromColor(g[i]), b = HSLColor.fromColor(id.palette.gradientAccent[i]);
        expect((a.hue - b.hue).abs() % 360, lessThan(2), reason: '${id.name} stop $i hue');
      }
      seen.add(g.map((c) => c.toARGB32()).join(','));
    }
    expect(seen.length, HoloThemeId.values.length, reason: 'every theme has its own gradient');
    // Stops that already read as text are used untouched.
    expect(HoloTheme.from(HoloThemeId.light.palette).accentTextGradient, HoloThemeId.light.palette.gradientAccent);
  });

  testWidgets('glyph colours follow the theme tokens and differ between themes', (tester) async {
    final first = <HoloThemeId, Color>{};
    for (final id in [HoloThemeId.light, HoloThemeId.pastelCandy]) {
      await _pump(tester, theme: id);
      final px = await _snapshot(tester);
      final g = _glyphs(tester);
      final stops = _holo(tester).accentTextGradient;
      first[id] = px(g.first.$2);
      expect(_dist(px(g.first.$2), stops.first), lessThan(40), reason: '${id.name}: "G" ≈ first accent stop');
      expect(_dist(px(g.last.$2), stops.last), lessThan(40), reason: '${id.name}: last letter ≈ last accent stop');
    }
    expect(_dist(first[HoloThemeId.light]!, first[HoloThemeId.pastelCandy]!), greaterThan(60));
  });

  for (final id in HoloThemeId.values) {
    for (final hour in [8, 14, 19, 2]) {
      testWidgets('every glyph is tinted (${id.name}, $hour:00)', (tester) async {
        await _pump(tester, theme: id, hour: hour);
        final h = _holo(tester);
        final px = await _snapshot(tester);
        final glyphs = _glyphs(tester);
        expect(glyphs.first.$1, hour < 5 ? 'U' : 'G');
        for (final (c, p) in glyphs) {
          final ink = px(p);
          expect(_dist(ink, h.text), greaterThan(40), reason: '"$c" must not be the plain text colour');
          expect(_contrast(ink, h.background), greaterThanOrEqualTo(3.0), reason: '"$c" legible');
        }
      });
    }
  }

  testWidgets('the flowing gradient stays tinted at the far end of its loop', (tester) async {
    await _pump(tester, theme: HoloThemeId.pastel, reduceMotion: false);
    await tester.pump(const Duration(seconds: 8)); // flow 0 → 1
    final h = _holo(tester);
    final px = await _snapshot(tester);
    final glyphs = _glyphs(tester);
    expect(_dist(px(glyphs.first.$2), h.accentTextGradient.last), lessThan(40), reason: 'slid to the last stop');
    for (final (c, p) in glyphs) {
      expect(_dist(px(p), h.text), greaterThan(40), reason: '"$c"');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('2.0× text on a narrow phone, RTL: no overflow, words in reading order', (tester) async {
    for (final dir in TextDirection.values) {
      await _pump(tester, width: 320, textScale: 2, dir: dir);
      expect(tester.takeException(), isNull, reason: '$dir');
      final glyphs = _glyphs(tester);
      expect(glyphs.map((g) => g.$1).join(), 'Goodafternoon');
      final maskRect = tester.getRect(_mask);
      expect(maskRect.right, lessThanOrEqualTo(320));
      final px = await _snapshot(tester);
      final h = _holo(tester);
      // The gradient starts at the first letter read in both directions.
      expect(_dist(px(glyphs.first.$2), h.accentTextGradient.first), lessThan(40), reason: '$dir');
      for (final (c, p) in glyphs) {
        expect(_dist(px(p), h.text), greaterThan(40), reason: '$dir "$c"');
      }
    }
    // Wide enough for one line of the (wide) test font.
    await _pump(tester, dir: TextDirection.rtl, width: 800);
    final a = tester.getRect(find.descendant(of: _mask, matching: find.text('a')));
    expect(tester.getRect(find.text('Good ')).left, lessThan(a.left), reason: 'RTL keeps "Good" before "afternoon"');
    expect(tester.getRect(_mask).right, closeTo(800 - HoloSpace.homeSide, 1), reason: 'RTL: on the start (right) edge');
  });
}
