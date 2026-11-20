// Test kit: the small app around a widget under test, the app's fonts, and
// an in-memory database with a ProviderContainer over it. The whole app
// (router, every screen) is test/screens/harness.dart's ScreenHarness.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';

/// A themed app around [child]: Scaffold, SafeArea, 16 dp padding.
Widget testApp(
  Widget child, {
  HoloThemeId theme = HoloThemeId.pastel,
  bool reduceMotion = false,
  List<Override> overrides = const [],
}) {
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      theme: AppTheme.fromMode(theme),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: Scaffold(body: SafeArea(child: Padding(padding: const EdgeInsets.all(16), child: child))),
        ),
      ),
    ),
  );
}

/// The Help demo frame: [child] 344 dp wide at the top of a light page, with
/// optional text scale, direction and reduced motion.
Widget helpDemoApp(
  Widget child, {
  HoloThemeId theme = HoloThemeId.light,
  double textScale = 1,
  TextDirection dir = TextDirection.ltr,
  bool reduceMotion = false,
}) =>
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.fromMode(theme),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale), disableAnimations: reduceMotion),
            child: Directionality(
              textDirection: dir,
              child: Scaffold(body: Align(alignment: Alignment.topCenter, child: SizedBox(width: 344, child: child))),
            ),
          ),
        ),
      ),
    );

/// A light page with [child] at the top left, 360 dp wide.
Widget narrowApp(Widget child, {List<Override> overrides = const []}) => ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: 360, child: child))),
      ),
    );

/// A [width] dp wide, 800 dp tall phone at DPR 2 for this test.
void phoneWidth(WidgetTester tester, double width) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, 800 * 2);
  addTearDown(tester.view.reset);
}

/// Lets real async work (the in-memory database, settings loads) finish
/// while frames advance: 12 x (20 ms real wait + one 50 ms frame).
Future<void> settleAsync(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// A fresh in-memory database (a file may open several).
AppDatabase memoryDb() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  return AppDatabase.forTesting(NativeDatabase.memory());
}

/// A ProviderContainer whose database is [db], plus [overrides].
ProviderContainer dbContainer(AppDatabase db, [List<Override> overrides = const []]) =>
    ProviderContainer(overrides: [databaseProvider.overrideWithValue(db), ...overrides]);

bool _fontsLoaded = false;

/// Loads every font in the app's FontManifest (Inter, Figtree, Material
/// icons) so text renders with the real faces instead of Ahem.
Future<void> loadAppFonts() async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List<dynamic>;
  for (final family in manifest.cast<Map<String, dynamic>>()) {
    final name = family['family'] as String;
    final loader = FontLoader(name);
    for (final font in (family['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
  // The app asks for `fontFamily: 'monospace'` (key fields) but bundles no
  // mono face, so the test engine would draw Ahem boxes. Test-only: borrow
  // the first mono face found on this machine under that family name.
  for (final path in const [
    '/System/Library/Fonts/SFNSMono.ttf',
    '/System/Library/Fonts/Supplemental/Courier New.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
  ]) {
    final f = File(path);
    if (!f.existsSync()) continue;
    // Sync read: a real async file read never completes inside the test's
    // fake-async zone.
    final bytes = f.readAsBytesSync();
    await (FontLoader('monospace')..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    break;
  }
}
