// "On this phone" on an iPhone: Help shows PhoneDemoIphone (no GPU check on
// the Download step or in Settings › Local inference, Tags, gists and summaries run on the CPU,
// no Detect again); Android keeps PhoneDemo with its GPU check.
//
// PNG frames (light and midnight) for a look by eye:
//   flutter test --no-pub test/help_phone_iphone_demo_test.dart --dart-define=HOLO_SHOTS_DIR=/abs/dir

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
import 'package:holo/features/tutorial/demos/demo_kit.dart';
import 'package:holo/features/tutorial/demos/phone_demo.dart';
import 'package:holo/features/tutorial/help_pages.dart';

import 'support/app_harness.dart';

const _shotsDir = String.fromEnvironment('HOLO_SHOTS_DIR');
final _boundary = GlobalKey();

Widget _app(
  AppDatabase db, {
  required Widget demo,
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
                    child: SizedBox.fromSize(size: DemoLoop.defaultStage, child: demo),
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

final _gpuText = find.byWidgetPredicate((w) {
  final s = w is Text ? (w.data ?? w.textSpan?.toPlainText() ?? '') : (w is RichText ? w.text.toPlainText() : '');
  return s.contains('GPU:') || s.contains('Checking this phone’s GPU') || s.contains('Adreno') || s == 'Detect again';
});

void main() {
  test('Help picks the iPhone demo on an iPhone, Android’s elsewhere', () {
    final saved = helpOnIphone;
    addTearDown(() => helpOnIphone = saved);
    helpOnIphone = () => true;
    expect(helpDemos['on-this-phone']!(false), isA<PhoneDemoIphone>());
    helpOnIphone = () => false;
    expect(helpDemos['on-this-phone']!(false), isA<PhoneDemo>());
  });

  test('the iPhone description leaves out the GPU check', () {
    expect(PhoneDemo.semantics, contains('GPU'));
    expect(PhoneDemoIphone.semantics, isNot(contains('GPU')));
    expect(PhoneDemoIphone.semantics, isNot(contains('Adreno')));
    expect(PhoneDemoIphone.semantics, isNot(contains('Detect again')));
  });

  testWidgets('iPhone: no GPU line on Download, Tags, gists and summaries run on the CPU, no GPU check card', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(411 * 2, 800 * 2);
    addTearDown(tester.view.reset);
    final db = memoryDb();
    await tester.pumpWidget(_app(db, demo: const PhoneDemoIphone()));
    await tester.pump();

    for (final ms in const <double>[3000, 4600, 6500]) {
      await _to(tester, ms);
      expect(_gpuText, findsNothing, reason: 'Download step at $ms ms');
    }
    await _to(tester, 10500);
    expect(find.text('Tags, gists and summaries run on'), findsOneWidget);
    expect(find.text('CPU'), findsOneWidget);
    expect(_gpuText, findsNothing, reason: 'Local inference');
    expect(tester.takeException(), isNull);
    await _teardown(tester, db);
  });

  testWidgets('Android keeps its GPU check', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(411 * 2, 800 * 2);
    addTearDown(tester.view.reset);
    final db = memoryDb();
    await tester.pumpWidget(_app(db, demo: const PhoneDemo()));
    await tester.pump();
    await _to(tester, 4600);
    expect(find.textContaining('GPU: Adreno 740'), findsOneWidget);
    await _to(tester, 11500);
    expect(find.text('Detect again'), findsOneWidget);
    await _teardown(tester, db);
  });

  for (final (theme, scale, width, dir) in [
    (HoloThemeId.light, 1.0, 320.0, TextDirection.ltr),
    (HoloThemeId.midnight, 2.0, 411.0, TextDirection.rtl),
  ]) {
    testWidgets('iPhone builds without overflow (${theme.name}, ${scale}x, $width dp, ${dir.name})', (tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = Size(width * 2, 800 * 2);
      addTearDown(tester.view.reset);
      final db = memoryDb();
      await tester.pumpWidget(_app(db, demo: const PhoneDemoIphone(), theme: theme, textScale: scale, dir: dir));
      await tester.pump();
      for (final ms in const <double>[500, 2500, 4600, 6500, 7500, 9300, 10500, 11500, 13000, 15000, 18000, 21000, 22800]) {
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
      await tester.pumpWidget(_app(db, demo: const PhoneDemoIphone(), theme: theme));
      await tester.pump();
      for (final (name, ms) in [('download', 4600.0), ('downloading', 6800.0), ('tags', 10500.0)]) {
        await _to(tester, ms);
        final boundary = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 3);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final file = File('$_shotsDir/help-phone-iphone-$name-${theme.name}.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
        });
      }
      await _teardown(tester, db);
    }
  });
}
