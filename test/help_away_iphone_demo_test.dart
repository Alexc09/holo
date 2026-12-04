// "While you're away" on an iPhone: Help shows BackgroundDemoIphone (iOS's
// progress banner with its stop button, then "Transcript ready"), never
// Android's notification shade; Android keeps BackgroundDemo.
//
// PNG frames (light and midnight) for a look by eye:
//   flutter test --no-pub test/help_away_iphone_demo_test.dart --dart-define=HOLO_SHOTS_DIR=/abs/dir

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/tutorial/demos/background_demo.dart';
import 'package:holo/features/tutorial/demos/demo_kit.dart';
import 'package:holo/features/tutorial/help_pages.dart';

import 'support/app_harness.dart';

const _shotsDir = String.fromEnvironment('HOLO_SHOTS_DIR');
final _boundary = GlobalKey();

Widget _app(
  AppDatabase db, {
  HoloThemeId theme = HoloThemeId.light,
  double textScale = 1,
  TextDirection dir = TextDirection.ltr,
}) =>
    ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: AppTheme.fromMode(theme),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: Directionality(
              textDirection: dir,
              child: Scaffold(
                body: Center(
                  child: RepaintBoundary(
                    key: _boundary,
                    child: SizedBox.fromSize(size: DemoLoop.defaultStage, child: const BackgroundDemoIphone()),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

/// Pumps until the demo's clock reaches [ms].
Future<void> _to(WidgetTester tester, double ms) async {
  final loop = tester.state<DemoLoopState>(find.byType(DemoLoop));
  final wait = ms - loop.ms;
  if (wait > 0) await tester.pump(Duration(milliseconds: wait.round()));
  await tester.pump();
}

Future<void> _teardown(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
  await tester.runAsync(db.close);
}

void main() {
  test('Help picks the iPhone demo on an iPhone, Android’s elsewhere', () {
    final saved = helpOnIphone;
    addTearDown(() => helpOnIphone = saved);
    helpOnIphone = () => true;
    expect(helpDemos['away']!(false), isA<BackgroundDemoIphone>());
    helpOnIphone = () => false;
    expect(helpDemos['away']!(false), isA<BackgroundDemo>());
  });

  testWidgets('shows iOS progress with a stop button, then Transcript ready; no Android shade', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(411 * 2, 800 * 2);
    addTearDown(tester.view.reset);
    final db = memoryDb();
    await tester.pumpWidget(_app(db));
    await tester.pump();

    await _to(tester, 2200);
    expect(find.text('holo'), findsOneWidget);
    expect(find.textContaining('Transcribing “Weekly sync” · 51%'), findsOneWidget);
    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
    expect(find.text('Transcript ready'), findsNothing);
    // Android-only parts of the old demo.
    for (final android in ['Silent', 'Manage', 'Clear all', 'Stop transcribing', 'Internet']) {
      expect(find.text(android), findsNothing, reason: android);
    }

    await _to(tester, 6000);
    expect(find.text('Transcript ready'), findsOneWidget);
    expect(find.byIcon(Icons.stop_rounded), findsOneWidget, reason: 'the progress stays for stopGrace');
    expect(tester.takeException(), isNull);
    await _teardown(tester, db);
  });

  for (final (theme, scale, width, dir) in [
    (HoloThemeId.light, 1.0, 320.0, TextDirection.ltr),
    (HoloThemeId.midnight, 2.0, 411.0, TextDirection.rtl),
  ]) {
    testWidgets('builds without overflow (${theme.name}, ${scale}x, $width dp, ${dir.name})', (tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = Size(width * 2, 800 * 2);
      addTearDown(tester.view.reset);
      final db = memoryDb();
      await tester.pumpWidget(_app(db, theme: theme, textScale: scale, dir: dir));
      await tester.pump();
      for (final ms in const <double>[300, 1200, 4200, 5400, 6500, 8000, 10400, 10700]) {
        await _to(tester, ms);
        expect(tester.takeException(), isNull, reason: 'at $ms ms');
      }
      await _teardown(tester, db);
    });
  }

  testWidgets('PNG frames', skip: _shotsDir.isEmpty, (tester) async {
    await loadAppFonts();
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(411 * 3, 600 * 3);
    addTearDown(tester.view.reset);
    for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
      final db = memoryDb();
      await tester.pumpWidget(_app(db, theme: theme));
      await tester.pump();
      for (final (name, ms) in [('progress', 3300.0), ('ready', 6300.0), ('open', 8000.0)]) {
        await _to(tester, ms);
        final boundary = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 3);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final file = File('$_shotsDir/help-away-iphone-$name-${theme.name}.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
        });
      }
      await _teardown(tester, db);
    }
  });
}
