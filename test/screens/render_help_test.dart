// D26 — Help mini demos: one contact sheet per theme with every page's key
// frame (the still frame reduced motion shows), plus a strip of in-between
// frames per demo for checking the motion by eye.
//
// Run: flutter test --tags screens --dart-define=HOLO_SCREENS=1 test/screens/render_help_test.dart
// Sheets: <system temp>/holo-screens/help/pages_<theme>.png, frames: help/frames_<theme>.png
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

final _helpDir = '${Directory.systemTemp.path}/holo-screens/help';

const double _cell = 340;

Future<void> _write(WidgetTester tester, GlobalKey key, String path) async {
  await tester.pump();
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

Widget _sheetApp(HoloThemeId theme, GlobalKey key, Widget Function(BuildContext) body, {required bool still, TextDirection dir = TextDirection.ltr}) {
  return ProviderScope(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.fromMode(theme),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: Directionality(
            textDirection: dir,
            child: Material(
              color: context.holo.background,
              child: Align(
                alignment: Alignment.topLeft,
                child: SingleChildScrollView(
                  child: RepaintBoundary(
                    key: key,
                    child: ColoredBox(color: context.holo.background, child: Builder(builder: body)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _labelled(BuildContext context, String label, Widget child) {
  final h = context.holo;
  return SizedBox(
    width: _cell,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        child,
      ],
    ),
  );
}

void main() {
  for (final (theme, name) in const [(HoloThemeId.light, 'light'), (HoloThemeId.midnight, 'midnight'), (HoloThemeId.loom, 'iris')]) {
    testWidgets('help key frames ($name)', skip: !screensEnabled, (tester) async {
      await loadAppFonts();
      debugDisableShadows = false;
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(3 * (_cell + 24) * 2 + 48, 3000 * 2);
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(_sheetApp(theme, key, still: true, (context) {
        return Padding(
          padding: const EdgeInsets.all(24),
          child: Wrap(
            spacing: 24,
            runSpacing: 24,
            children: [
              for (final (i, p) in helpPages.indexed) _labelled(context, '${i + 1}. ${p.title}', p.demo(true)),
            ],
          ),
        );
      }));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await _write(tester, key, '$_helpDir/pages_$name.png');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      debugDisableShadows = true;
    });
  }

  // In-between frames (motion on), 6 per demo, for checking the timelines.
  for (final (theme, name) in const [(HoloThemeId.light, 'light'), (HoloThemeId.midnight, 'midnight')]) {
    testWidgets('help motion frames ($name)', skip: !screensEnabled, (tester) async {
      await loadAppFonts();
      debugDisableShadows = false;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(6 * 220 + 24 * 7, 9 * 240 + 48);
      addTearDown(tester.view.reset);
      for (final (i, p) in helpPages.indexed) {
        final key = GlobalKey();
        await tester.pumpWidget(_sheetApp(theme, key, still: false, (context) => SizedBox(width: 240, child: p.demo(true))));
        await tester.pump();
        final state = tester.state<DemoLoopState>(find.byType(DemoLoop));
        final period = state.widget.period.inMilliseconds;
        for (var f = 0; f < 6; f++) {
          await tester.pump(Duration(milliseconds: period ~/ 6));
          await _write(tester, key, '$_helpDir/frames/${name}_p${i + 1}_f$f.png');
        }
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      debugDisableShadows = true;
    });
  }
}
