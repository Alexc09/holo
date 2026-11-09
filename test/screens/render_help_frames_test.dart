// D26 — Help mini demos, frame by frame, for side-by-side checks against
// the real app (screen recordings of the same flow on a phone).
//
// Each page's demo is drawn at the width it gets on a 384 dp phone (344 dp),
// 2× pixels, light theme, at [_frames] evenly spaced points of its loop plus
// its reduced-motion key frame.
//
// Run: flutter test --tags screens --dart-define=HOLO_SCREENS=1 \
//        --dart-define=HELP_FRAMES_OUT=/abs/dir test/screens/render_help_frames_test.dart
// Out: <dir>/p<page>_f<i>.png (f9 = key frame).
// --dart-define=HELP_FRAMES_AT=1100,1250 also writes p<page>_t<ms>.png at
// those points of the loop (for transitions between the even frames).
// --dart-define=HELP_FRAMES_RTL=1 lays the demos out right to left.
@Tags(['screens'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_theme_ext.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/tutorial/demos/demo_kit.dart';
import 'package:vesper/features/tutorial/help_pages.dart';

import 'harness.dart';

const _out = String.fromEnvironment('HELP_FRAMES_OUT');
const _at = String.fromEnvironment('HELP_FRAMES_AT');
const _rtl = bool.fromEnvironment('HELP_FRAMES_RTL');
const _frames = 9;
const double _width = 344;

Future<void> _write(WidgetTester tester, GlobalKey key, String path) async {
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Widget _app(GlobalKey key, Widget demo, {required bool still}) => ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: Material(
              color: context.holo.background,
              child: Align(
                alignment: Alignment.topLeft,
                child: RepaintBoundary(
                  key: key,
                  child: ColoredBox(
                    color: context.holo.background,
                    child: SizedBox(
                      width: _width,
                      child: Directionality(textDirection: _rtl ? TextDirection.rtl : TextDirection.ltr, child: demo),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

void main() {
  for (final (i, p) in helpPages.indexed) {
    testWidgets('help frames p${i + 1} ${p.title}', skip: !screensEnabled || _out.isEmpty, (tester) async {
      await loadAppFonts();
      debugDisableShadows = false;
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(_width * 2, 1400 * 2);
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(_app(key, p.demo(true), still: false));
      await tester.pump();
      final state = tester.state<DemoLoopState>(find.byType(DemoLoop));
      final period = state.widget.period.inMilliseconds;
      final step = period ~/ _frames;
      for (var f = 0; f < _frames; f++) {
        await tester.pump(Duration(milliseconds: f == 0 ? 1 : step));
        await tester.pump();
        await _write(tester, key, '$_out/p${i + 1}_f$f.png');
      }
      if (_at.isNotEmpty) {
        final at = _at.split(',').map(int.parse).toList()..sort();
        await tester.pumpWidget(const SizedBox());
        final key3 = GlobalKey();
        await tester.pumpWidget(_app(key3, p.demo(true), still: false));
        await tester.pump();
        var now = 0;
        for (final ms in at) {
          await tester.pump(Duration(milliseconds: ms - now));
          await tester.pump();
          now = ms;
          await _write(tester, key3, '$_out/p${i + 1}_t$ms.png');
        }
      }
      // Reduced motion: the key frame.
      final key2 = GlobalKey();
      await tester.pumpWidget(_app(key2, p.demo(true), still: true));
      for (var k = 0; k < 4; k++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await _write(tester, key2, '$_out/p${i + 1}_f$_frames.png');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      debugDisableShadows = true;
    });
  }
}
